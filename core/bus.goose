import core.machine;
import core.ppu_memory;
import core.apu;
import core.mapper;
import core.fds;
import core.nsf;
namespace bus;

// CPU data bus for mapper 0; PPU data port and controller serial I/O.
// The CPU data latch is driven by both reads and writes; unmapped reads float.
// This is instruction-level bus access, not yet per-dot electrical timing.
// Each driven PPU IO bit decays independently after a deterministic window.
// On physical hardware the decay period is analog, temperature-dependent.
// 12 NTSC frames is a documented approximation, not transistor simulation.
fn ppu_latch(m: machine::State&, value: u8, mask: u8) {
    for i in 8 {
        let bit: u8 = 1 << (i as u8);
        if (mask & bit) != 0 {
            if (value & bit) != 0 {
                m.ppu_state.open_bus |= bit;
                m.ppu_state.open_bus_expiry[i] = m.ppu_state.total_dots + 12*89342;
            } else {
                m.ppu_state.open_bus &= ~bit;
                m.ppu_state.open_bus_expiry[i] = 0;
            }
        }
    }
}
fn ppu_float(m: machine::State&) -> u8 {
    var value: u8 = m.ppu_state.open_bus;
    for i in 8 {
        let bit: u8 = 1 << (i as u8);
        if (value & bit) != 0 && m.ppu_state.total_dots >= m.ppu_state.open_bus_expiry[i] {
            value &= ~bit;
        }
    }
    return value;
}
// Rendering-time OAM register port behavior on the RP2C02.
// OAM address is internally overridden by the sprite evaluation/fetch unit
// while rendering is enabled on visible and pre-render scanlines. Include dot
// zero: $2004 accesses at the scanline boundary still use the rendering OAM
// address path, not the idle sequential increment path.
fn oam_rendering(m: machine::State&) -> bool {
    let line = m.ppu_state.scanline;
    return (m.ppu_state.mask & 0x18) != 0 &&
           (line < 240 || line == 261) &&
           m.ppu_state.dot >= 0 && m.ppu_state.dot <= 340;
}
// On a 2C02, a CPU $2007 access during active rendering clocks both the
// coarse-X and fine/coarse-Y increment circuits (not the PPUCTRL $2007
// increment selector). The same increment applies to reads and writes.
fn ppudata_increment(m: machine::State&) {
    let line = m.ppu_state.scanline;
    if (m.ppu_state.mask & 0x18) != 0 && (line < 240 || line == 261) {
        var v = m.ppu_state.v;
        if (v & 0x001F) == 31 { v = (v & 0xFFE0) ^ 0x0400; }
        else { v++; }
        if (v & 0x7000) != 0x7000 { v += 0x1000; }
        else {
            v &= 0x8FFF;
            let y = (v & 0x03E0) >> 5;
            if y == 29 { v = (v & 0xFC1F) ^ 0x0800; }
            else if y == 31 { v &= 0xFC1F; }
            else { v += 0x20; }
        }
        m.ppu_state.v = v;
    } else {
        m.ppu_state.v += if (m.ppu_state.ctrl & 4) != 0 { 32 } else { 1 };
    }
}
// Finish the late sprite-flag sample on an already acknowledged $2002 read.
// This only updates the value electrically visible on the CPU/PPU latches.
fn complete_ppustatus_read(m: machine::State&, value: u8) {
    ppu_latch(m, value, 0xE0);
    m.cpu_internal_bus = value;
    m.cpu_open_bus = value;
}
fn read(m: machine::State&, address: u16) -> u8 {
    let value = read_raw(m, address);
    // $4015 is read on an internal 2A03 bus; its status bits do not drive
    // the external cartridge/CPU data bus latch.
    // A normal 6502 read updates the CPU's internal data-bus latch.
    // $4015 itself does not drive the cartridge-visible external bus.
    m.cpu_internal_bus = value;
    if address != 0x4015 { m.cpu_open_bus = value; }
    return value;
}
fn read_raw(m: machine::State&, address: u16) -> u8 {
    if address < 0x2000 { return m.ram[address & 0x07FF]; }
    if address < 0x4000 {
        let reg = 0x2000 | (address & 7);
        if reg == 0x2002 {
            // A $2002 read coinciding with the vblank set edge suppresses
            // the newly set V flag and the associated cancellable NMI.
            // CPU reads occur before the following PPU three-dot tick.
            let race = m.ppu_state.scanline == 241 && m.ppu_state.dot == 1;
            let vblank_sample = if race { m.ppu_state.status & 0x7F }
                                else { m.ppu_state.status };
            // CPU M2 asserts near the beginning of the CPU read and
            // deasserts ~two PPU dots later. Sprite flags are not latched
            // until the end of that window, unlike the VBLANK flag.
            // Account for the pre-render dot-1 clear without shifting the
            // PPU's actual flag-clear event or exposing future state to V.
            let sprite_sample = if (m.ppu_state.scanline == 260 &&
                                    m.ppu_state.dot >= 340) ||
                                   (m.ppu_state.scanline == 261 &&
                                    m.ppu_state.dot == 0) {
                m.ppu_state.status & 0x9F
            } else { m.ppu_state.status };
            let value = (vblank_sample & 0x80) | (sprite_sample & 0x60) |
                        (ppu_float(m) & 0x1F);
            m.ppu_state.status &= 0x7F;
            // A status read near the start of vblank removes an edge that
            // has not yet reached the CPU interrupt polling stage.
            if m.ppu_state.scanline == 241 && m.ppu_state.dot <= 3 {
                m.cpu_state.nmi_pending = false;
                m.nmi_defer_after_ctrl_write = false;
            }
            ppu_latch(m, value, 0xE0);
            m.ppu_state.write_toggle = false;
            return value;
        }
        if reg == 0x2004 {
            // During rendering, OAMDATA observes the active OAM bus:
            // $FF during secondary OAM clearing and sprite fetch, the
            // evaluation latch in dots 65–256. Off-render reads select
            // primary OAM via OAMADDR and mask unused attribute bits.
            let raw = m.oam[m.ppu_state.oam_addr];
            let value = if oam_rendering(m) {
                if m.ppu_state.dot == 0 {
                    m.ppu_state.secondary_oam[0]
                } else if m.ppu_state.dot >= 321 {
                    m.ppu_state.secondary_oam[m.ppu_state.sprite_fetch_oam2_addr]
                } else if m.ppu_state.dot <= 64 { 0xFF }
                else if m.ppu_state.dot >= 257 && m.ppu_state.dot <= 320 {
                    let slot = (m.ppu_state.dot - 257) / 8;
                    let phase = (m.ppu_state.dot - 257) & 7;
                    let part = if phase > 3 { 3 } else { phase };
                    m.ppu_state.secondary_oam[(slot * 4 + part) & 31]
                } else if (m.ppu_state.dot & 1) == 0 && m.ppu_state.eval_count == 8 {
                    // When OAM2 is full the even evaluation dot reads the
                    // secondary-OAM bus, while odd dots keep reading primary OAM.
                    m.ppu_state.secondary_oam[0]
                } else { m.ppu_state.eval_latch }
            } else if (m.ppu_state.oam_addr & 3) == 2 { raw & 0xE3 } else { raw };
            ppu_latch(m, value, 0xFF);
            return value;
        }
        if reg == 0x2007 {
            // Consecutive CPU reads can hold the external PPU /RD line low
            // across M2 windows. No new rising edge clocks the PPUDATA
            // fetch/increment FSM until the line is released. A DMC fetch
            // switches ownership, releasing /RD between DMA-related reads.
            if m.ppu_state.ppudata_last_read_valid &&
               m.ppu_state.total_dots >= m.ppu_state.ppudata_last_read_dot &&
               m.ppu_state.total_dots - m.ppu_state.ppudata_last_read_dot <= 3 &&
               m.dmc_cpu_bus_owner == 0 {
                let held = m.ppu_state.ppudata_last_read_value;
                ppu_latch(m, held, 0xFF);
                return held;
            }
            // At M2 falling edge the PPU DATA read FSM starts. Its READ
            // pulse may overlap an external pattern/nametable ALE phase.
            m.ppu_state.port_read_delay = 5;
            let address_v = m.ppu_state.v & 0x3FFF;
            mapper::ppu_address(m.mapper_state, address_v, m.ppu_state.total_dots);
            let value = ppu_memory::read_cpu(m, address_v);
            // Palette read bypasses the delayed buffer. Palette bus drives
            // bits 0–5; 6–7 retain the existing PPU I/O latch. Greyscale
            // masks the returned palette data to $30, never the stored RAM.
            // Unbuffered reads still prefetch the underlying nametable mirror.
            let palette = address_v >= 0x3F00;
            let retained = ppu_float(m);
            let returned = if palette {
                (value & (if (m.ppu_state.mask & 1) != 0 { 0x30 } else { 0x3F })) |
                (retained & 0xC0)
            } else { m.ppu_state.data_buffer };
            let buffer_address = if palette { (address_v - 0x1000) as u16 } else { address_v };
            if oam_rendering(m) && m.ppu_state.scanline < 240 {
                // The CPU read ends before its PPU memory-bus READ pulse.
                // The shared external bus may change during this interval.
                m.ppu_state.port_read_buffer_pending = true;
                m.ppu_state.port_read_buffer_address = buffer_address;
                m.ppu_state.port_read_increment_pending = true;
            } else {
                m.ppu_state.data_buffer = ppu_memory::read_cpu(m, buffer_address);
            }
            // When rendering, the read FSM clocks the V increment at its
            // later buffer pulse, not at the start of the CPU read.
            if !m.ppu_state.port_read_increment_pending {
                ppudata_increment(m);
                // PPUDATA increments the actual PPU address bus; crossing
                // $0FFF is a genuine MMC3 A12 rising edge.
                mapper::ppu_address(m.mapper_state, m.ppu_state.v, m.ppu_state.total_dots);
            }
            ppu_latch(m, returned, if palette { 0x3F } else { 0xFF });
            m.ppu_state.ppudata_last_read_dot = m.ppu_state.total_dots;
            m.ppu_state.ppudata_last_read_value = returned;
            m.ppu_state.ppudata_last_read_valid = true;
            return returned;
        }
        return ppu_float(m);
    }
    if m.nsf_state.loaded && address >= 0x8000 {
        return nsf::read(m.nsf_state, m.prg_rom, address, m.cpu_open_bus);
    }
    if m.nsf_state.loaded && address >= 0x5FF8 && address <= 0x5FFF {
        return m.nsf_state.banks[address - 0x5FF8];
    }
    if m.fds_state.loaded && ((address >= 0x4030 && address <= 0x4033) ||
          (address >= 0x4040 && address <= 0x407F) || (address >= 0x4090 && address <= 0x4097)) {
        return fds::read(m.fds_state, address, m.cpu_open_bus);
    }
    if m.fds_state.loaded && address >= 0x6000 {
        if address < 0xE000 { return m.prg_ram[address - 0x6000]; }
        return m.fds_state.bios[address - 0xE000];
    }
    if m.mapper_state.id == 5 {
        if address >= 0x5C00 && address < 0x6000 {
            if m.mapper_state.mmc5_exram_mode >= 2 {
                return m.mapper_state.mmc5_exram[address - 0x5C00];
            }
            return m.cpu_open_bus;
        }
        if address == 0x5204 {
            return mapper::mmc5_status_read(m.mapper_state, m.cpu_open_bus);
        }
        if address >= 0x5000 && address <= 0x5206 {
            return mapper::mmc5_register_read(m.mapper_state, address, m.cpu_open_bus);
        }
    }
    if address == 0x4015 { return (apu::read_status(m.apu_state) & 0xDF) | (m.cpu_internal_bus & 0x20); }
    if address == 0x4016 || address == 0x4017 {
        let bit = if address == 0x4016 {
            if m.controller_strobe { m.controller1 & 1 } else { m.controller_shift1 & 1 }
        } else { if m.controller_strobe { m.controller2 & 1 } else { m.controller_shift2 & 1 } };
        if !m.controller_strobe {
            if address == 0x4016 { m.controller_shift1 = (m.controller_shift1 >> 1) | 0x80; }
            else { m.controller_shift2 = (m.controller_shift2 >> 1) | 0x80; }
        }
        return bit | (m.cpu_open_bus & 0xE0);
    }
    if m.cart.mapper == 0 && m.cart.prg_size == 49152 && address >= 0x4800 && address < 0x8000 {
        return m.prg_rom[address - 0x4000];
    }
    if address >= 0x6000 && address < 0x8000 {
        if mapper::is_vrc(m.mapper_state.id) && mapper::is_vrc2(m.mapper_state) &&
           address < 0x7000 && !mapper::prg_ram_access(m.mapper_state) {
            return (m.cpu_open_bus & 0xFE) | (m.mapper_state.vrc_latch & 1);
        }
        if m.mapper_state.id == 69 {
            let rom_index = mapper::prg_low_index(m.mapper_state, address, m.cart.prg_size);
            if rom_index >= 0 { return m.prg_rom[rom_index]; }
        }
        if m.mapper_state.id == 5 {
            let index = mapper::mmc5_ram_index(m.mapper_state, address);
            return if index >= 0 { m.prg_ram[index] } else { m.cpu_open_bus };
        }
        if !mapper::prg_ram_access(m.mapper_state) { return m.cpu_open_bus; }
        return m.prg_ram[address - 0x6000];
    }
    if address >= 0x8000 && m.prg_banks > 0 {
        // Metadata-only ROM-free CPU tests retain the original NROM port.
        // Actual loaded cartridges use the explicit mapper size below.
        if m.cart.prg_size == 0 && m.cart.mapper == 0 {
            let mask: u16 = if m.prg_banks == 1 { 0x3FFF } else { 0x7FFF };
            return m.prg_rom[(address - 0x8000) & mask];
        }
        // The fixed-bank NROM CPU map needs no mapper dispatch, division
        // or bank lookup. Keep NROM-368's 48 KiB offset unchanged.
        if m.mapper_state.id == 0 && m.cart.prg_size > 0 {
            let index: i32 = if m.cart.prg_size == 49152 { (address as i32) - 0x4000 }
                             else if m.cart.prg_size == 16384 { ((address - 0x8000) & 0x3FFF) as i32 }
                             else { ((address - 0x8000) & 0x7FFF) as i32 };
            return m.prg_rom[index];
        }
        let idx = mapper::prg_index(m.mapper_state, address, m.cart.prg_size);
        if idx >= 0 { return m.prg_rom[idx]; }
        if m.mapper_state.id == 5 {
            let ram_idx = mapper::mmc5_ram_index(m.mapper_state, address);
            if ram_idx >= 0 { return m.prg_ram[ram_idx]; }
        }
        return m.cpu_open_bus;
    }
    return m.cpu_open_bus;
}
fn write(m: machine::State&, address: u16, value: u8) {
    m.cpu_open_bus = value;
    m.cpu_internal_bus = value;
    if address < 0x2000 {
        m.ram[address & 0x07FF] = value;
    } else if address < 0x4000 {
        let reg = 0x2000 | (address & 7);
        ppu_latch(m, value, 0xFF);
        if reg == 0x2000 {
            let old = m.ppu_state.ctrl;
            m.ppu_state.ctrl = value;
            // A short NMI output pulse that disappears before the 2A03's
            // synchronizer samples its first stage cannot become a CPU NMI.
            // Once synchronized, falling PPUCTRL cannot retract the edge.
            if (old & 0x80) != 0 && (value & 0x80) == 0 &&
               m.cpu_state.nmi_pending && m.nmi_sync_delay >= 2 {
                m.cpu_state.nmi_pending = false;
                m.nmi_sync_delay = 0;
                m.nmi_defer_after_ctrl_write = false;
            }
            if (old & 0x80) == 0 && (value & 0x80) != 0 &&
               (m.ppu_state.status & 0x80) != 0 &&
               !(m.ppu_state.scanline == 261 && m.ppu_state.dot >= 1) {
                m.cpu_state.nmi_pending = true;
                m.nmi_sync_delay = 2;
                // Interrupts are polled before the final write cycle of
                // STA $2000. Delay the pending edge by one opcode.
                m.nmi_defer_after_ctrl_write = true;
            } else if m.cpu_state.nmi_pending && (old & 0x80) != 0 {
                // The second write of an RMW operation occurs after the
                // prior write's interrupt-poll point.
                m.nmi_defer_after_ctrl_write = false;
            }
            m.ppu_state.t = (m.ppu_state.t & 0xF3FF) | (((value & 3) as u16) << 10);
        } else if reg == 0x2001 {
            // Register write is visible on the PPU IO latch now, but
            // rendering control crosses a short three-dot pipeline.
            m.ppu_state.mask_pending = value;
            m.ppu_state.mask_delay = 3;
        }
        else if reg == 0x2003 { m.ppu_state.oam_addr = value; }
        else if reg == 0x2004 {
            if oam_rendering(m) {
                // Primary OAM data write is inhibited during rendering;
                // OAMADDR jumps to the next sprite-aligned address.
                m.ppu_state.oam_addr = (m.ppu_state.oam_addr + 4) & 0xFC;
            } else {
                m.oam[m.ppu_state.oam_addr] = value;
                m.ppu_state.oam_addr++;
            }
        } else if reg == 0x2005 {
            if !m.ppu_state.write_toggle {
                m.ppu_state.fine_x = value & 7;
                m.ppu_state.t = (m.ppu_state.t & 0xFFE0) | ((value >> 3) as u16);
            } else {
                m.ppu_state.t = (m.ppu_state.t & 0x8FFF) | (((value & 7) as u16) << 12);
                m.ppu_state.t = (m.ppu_state.t & 0xFC1F) | (((value >> 3) as u16) << 5);
            }
            m.ppu_state.write_toggle = !m.ppu_state.write_toggle;
        } else if reg == 0x2006 {
            if !m.ppu_state.write_toggle {
                m.ppu_state.t = (m.ppu_state.t & 0x00FF) | (((value & 0x3F) as u16) << 8);
            } else {
                m.ppu_state.t = (m.ppu_state.t & 0xFF00) | (value as u16);
                m.ppu_state.v = m.ppu_state.t;
                mapper::ppu_address(m.mapper_state, m.ppu_state.v, m.ppu_state.total_dots);
            }
            m.ppu_state.write_toggle = !m.ppu_state.write_toggle;
        } else if reg == 0x2007 {
            mapper::ppu_address(m.mapper_state, m.ppu_state.v, m.ppu_state.total_dots);
            ppu_memory::write(m, m.ppu_state.v, value);
            ppudata_increment(m);
            mapper::ppu_address(m.mapper_state, m.ppu_state.v, m.ppu_state.total_dots);
        }
    } else if m.fds_state.loaded && ((address >= 0x4020 && address <= 0x4026) ||
                                    (address >= 0x4040 && address <= 0x408A)) {
        fds::write(m.fds_state, address, value);
        if address == 0x4025 { m.cart.vertical_mirror = (value & 8) == 0; }
    } else if address == 0x4014 {
        // CPU stalls after its current instruction. Reads/writes are executed
        // by dma_tick at CPU-cycle granularity in timing::advance.
        m.dma_pending = true;
        m.dma_page = value;
    } else if (address >= 0x4000 && address <= 0x4013) ||
              address == 0x4015 || address == 0x4017 {
        apu::write(m.apu_state, address, value);
    } else if address == 0x4016 {
        // The output pin changes on any write, but the controller's
        // parallel-to-serial latch is captured at the following M2 phase
        // transition. A short high pulse entirely on a GET half-cycle
        // does not latch the controller.
        m.controller_strobe = (value & 1) != 0;
        if !m.controller_strobe { m.controller_strobed = false; }
    } else if m.mapper_state.id == 5 && address >= 0x5000 && address < 0x6000 {
        if address >= 0x5C00 {
            let render = m.ppu_state.scanline < 240 && (m.ppu_state.mask & 0x18) != 0;
            let mode = m.mapper_state.mmc5_exram_mode;
            if mode == 2 || (mode <= 1 && render) {
                m.mapper_state.mmc5_exram[address - 0x5C00] = value;
            }
        } else {
            mapper::mmc5_register_write(m.mapper_state, address, value);
        }
    } else if m.nsf_state.loaded && address >= 0x5FF8 && address <= 0x5FFF {
        nsf::write(m.nsf_state, address, value);
    } else if m.fds_state.loaded && address >= 0x6000 {
        if address < 0xE000 { m.prg_ram[address - 0x6000] = value; }
    } else if m.mapper_state.id == 28 && address >= 0x5000 && address < 0x6000 {
        mapper::cpu_write_low(m.mapper_state, address, value, m.cart.chr_size);
    } else if address >= 0x6000 && address < 0x8000 {
        if m.mapper_state.id == 5 {
            if mapper::mmc5_ram_writable(m.mapper_state) {
                let idx = mapper::mmc5_ram_index(m.mapper_state, address);
                if idx >= 0 { m.prg_ram[idx] = value; }
            }
            return;
        }
        if mapper::prg_ram_writable(m.mapper_state) {
            m.prg_ram[address - 0x6000] = value;
        }
        mapper::cpu_write_low(m.mapper_state, address, value, m.cart.chr_size);
    } else if address >= 0x8000 && m.prg_banks > 0 && m.cart.mapper != 0 {
        if m.mapper_state.id == 5 {
            if mapper::mmc5_ram_writable(m.mapper_state) {
                let idx = mapper::mmc5_ram_index(m.mapper_state, address);
                if idx >= 0 { m.prg_ram[idx] = value; }
            }
            return;
        }
        // NES 2.0 submapper 2 explicitly identifies AND-type bus conflicts
        // for these discrete boards. Submapper 1 disables them; legacy
        // iNES submapper 0 remains permissive because its wiring is unknown.
        var latched = value;
        if m.mapper_state.submapper == 2 &&
           (m.cart.mapper == 2 || m.cart.mapper == 3 ||
            m.cart.mapper == 7 || m.cart.mapper == 11) {
            let rom_idx = mapper::prg_index(m.mapper_state, address, m.cart.prg_size);
            if rom_idx >= 0 { latched &= m.prg_rom[rom_idx]; }
        }
        mapper::cpu_write(m.mapper_state, address, latched, m.cpu_state.cycles, m.cart.chr_size);
        if (address & 0xE001) == 0xA000 && !m.cart.four_screen {
            m.cart.vertical_mirror = (value & 1) == 0;
        }
    }
}

// A DMC sample read drives the cartridge bus, but its low address lines
// also select an internal 2A03 register if the *halted CPU address* was in
// $4000-$401F. The CPU can see a controller/status read alongside the ROM
// byte. This is shared CPU/APU bus decoding, not a cartridge or test hack.
fn dmc_fetch(m: machine::State&, halted_address: u16) -> u8 {
    let sample_address = m.apu_state.dmc_current_address;
    // The DMC owns the external cartridge address bus for this cycle;
    // its byte cannot overwrite the CPU-internal APU register bus latch.
    let sample = read_raw(m, sample_address);
    m.cpu_open_bus = sample;
    if halted_address >= 0x4000 && halted_address <= 0x401F {
        let internal_reg = 0x4000 | (sample_address & 0x001F);
        if internal_reg == 0x4015 {
            // Both the external sample ROM and the internal APU register
            // decode this DMA clock.  $4015 must acknowledge its IRQ,
            // but it does not drive the cartridge-visible external latch.
            // In particular, the next CPU open-bus read sees the *sample*
            // byte, including bit 6, not the status register's IRQ bit.
            let ignored_status = read_raw(m, internal_reg);
        } else if internal_reg == 0x4016 || internal_reg == 0x4017 {
            let internal_value = read_raw(m, internal_reg);
            m.cpu_open_bus = (sample & 0xE0) | (internal_value & 1);
        }
    }
    return sample;
}
// OAM uses its own source address on the external bus, but does not
// automatically select the 2A03's CPU-side APU/status/controller ports.
// Internal APU registers are selected by the HALTED CPU address, not the
// OAM DMA source address; the normal CPU is never reading $40xx here.
// The implemented bus-conflict behavior mirrors the internal ports whenever
// the CPU-held address selects the $4000-$401F region. Exact CPU RDY
// bus-address tracking remains future work.
fn oam_dma_read(m: machine::State&, address: u16) -> u8 {
    // APU registers are selected by the *halted 6502 address*, while
    // the external address for this read is supplied by the OAM DMA.
    // The internal registers repeat on each $20-byte internal bus window
    // only while the CPU's held address selects the $40xx decoder.
    let source_open = address >= 0x4000 && address <= 0x401F;
    // An OAM DMA cartridge/RAM GET drives the *external* CPU bus. The
    // halted 6502 does not perform an ordinary completed internal CPU
    // read, so do not replace the CPU-internal data latch here.
    let external = if source_open { m.cpu_open_bus } else { read_raw(m, address) };
    if !source_open { m.cpu_open_bus = external; }
    if m.cpu_state.pc >= 0x4000 && m.cpu_state.pc <= 0x401F {
        let r = 0x4000 | (address & 0x001F);
        if r == 0x4015 {
            return (apu::read_status(m.apu_state) & 0xDF) | (external & 0x20);
        }
        if r == 0x4016 || r == 0x4017 {
            let inner = read_raw(m, r);
            return (external & 0xE0) | (inner & 1);
        }
    }
    return external;
}
// One actual OAM DMA CPU cycle. Called by the clock, not by $4014 write.
fn dma_tick(m: machine::State&) {
    if !m.dma_active { return; }
    m.dma_stall--;
    if m.dma_dummy > 0 {
        // RDY holds the CPU's next opcode fetch during OAM HALT/ALIGN.
        // These are genuine repeated external reads, not empty clocks.
        let held = read(m, m.cpu_state.pc);
        m.dma_dummy--;
        return;
    }
    if m.dma_read_phase {
        m.dma_latch = oam_dma_read(m, ((m.dma_page as u16) << 8) | (m.dma_index as u16));
        m.dma_read_phase = false;
    } else {
        // On an OAM DMA PUT cycle the copied byte drives the shared CPU
        // data bus, even though the destination is the PPU's OAM port.
        m.cpu_open_bus = m.dma_latch;
        m.oam[m.ppu_state.oam_addr] = m.dma_latch;
        m.ppu_state.oam_addr++;
        m.dma_index++;
        m.dma_read_phase = true;
        if m.dma_index == 256 { m.dma_active = false; m.dma_stall = 0; }
    }
}
