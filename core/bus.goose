import core.machine;
import core.ppu_memory;
import core.apu;
import core.mapper;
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
// while rendering is enabled on visible and pre-render scanlines.
fn oam_rendering(m: machine::State&) -> bool {
    let line = m.ppu_state.scanline;
    return (m.ppu_state.mask & 0x18) != 0 &&
           (line < 240 || line == 261) &&
           m.ppu_state.dot >= 1 && m.ppu_state.dot <= 340;
}
fn read(m: machine::State&, address: u16) -> u8 {
    let value = read_raw(m, address);
    // $4015 is read on an internal 2A03 bus; its status bits do not drive
    // the external cartridge/CPU data bus latch.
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
            let value = ((if race { m.ppu_state.status & 0x7F }
                          else { m.ppu_state.status }) & 0xE0) |
                        (ppu_float(m) & 0x1F);
            m.ppu_state.status &= 0x7F;
            // A status read near the start of vblank removes an edge that
            // has not yet reached the CPU interrupt polling stage.
            if m.ppu_state.scanline == 241 && m.ppu_state.dot <= 4 {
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
                if m.ppu_state.dot <= 64 ||
                   (m.ppu_state.dot >= 257 && m.ppu_state.dot <= 320) { 0xFF }
                else { m.ppu_state.eval_latch }
            } else if (m.ppu_state.oam_addr & 3) == 2 { raw & 0xE3 } else { raw };
            ppu_latch(m, value, 0xFF);
            return value;
        }
        if reg == 0x2007 {
            let address_v = m.ppu_state.v & 0x3FFF;
            mapper::ppu_address(m.mapper_state, address_v, m.ppu_state.total_dots);
            let value = ppu_memory::read(m, address_v);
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
            m.ppu_state.data_buffer = ppu_memory::read(m, if palette {
                (address_v - 0x1000) as u16
            } else { address_v });
            m.ppu_state.v += if (m.ppu_state.ctrl & 4) != 0 { 32 } else { 1 };
            // PPUDATA increments the actual PPU address bus; crossing $0FFF
            // to $1000 is a legitimate MMC3 A12 rising edge.
            mapper::ppu_address(m.mapper_state, m.ppu_state.v, m.ppu_state.total_dots);
            ppu_latch(m, returned, if palette { 0x3F } else { 0xFF });
            return returned;
        }
        return ppu_float(m);
    }
    if address == 0x4015 { return (apu::read_status(m.apu_state) & 0xDF) | (m.cpu_open_bus & 0x20); }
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
    if address >= 0x6000 && address < 0x8000 {
        if m.cart.mapper == 4 && !m.mapper_state.prg_ram_enabled { return m.cpu_open_bus; }
        return m.prg_ram[address - 0x6000];
    }
    if address >= 0x8000 && m.prg_banks > 0 {
        if m.cart.mapper == 4 {
            let idx = mapper::prg_index(m.mapper_state, address, m.cart.prg_size);
            if idx >= 0 { return m.prg_rom[idx]; }
            return m.cpu_open_bus;
        }
        let mask: u16 = if m.prg_banks == 1 { 0x3FFF } else { 0x7FFF };
        return m.prg_rom[(address - 0x8000) & mask];
    }
    return m.cpu_open_bus;
}
fn write(m: machine::State&, address: u16, value: u8) {
    m.cpu_open_bus = value;
    if address < 0x2000 {
        m.ram[address & 0x07FF] = value;
    } else if address < 0x4000 {
        let reg = 0x2000 | (address & 7);
        ppu_latch(m, value, 0xFF);
        if reg == 0x2000 {
            let old = m.ppu_state.ctrl;
            m.ppu_state.ctrl = value;
            if (old & 0x80) == 0 && (value & 0x80) != 0 &&
               (m.ppu_state.status & 0x80) != 0 {
                m.cpu_state.nmi_pending = true;
                // Interrupts are polled before the final write cycle of
                // STA $2000. Delay the pending edge by one opcode.
                m.nmi_defer_after_ctrl_write = true;
            } else if m.cpu_state.nmi_pending && (old & 0x80) != 0 {
                // The second write of an RMW operation occurs after the
                // prior write's interrupt-poll point.
                m.nmi_defer_after_ctrl_write = false;
            }
            m.ppu_state.t = (m.ppu_state.t & 0xF3FF) | (((value & 3) as u16) << 10);
        } else if reg == 0x2001 { m.ppu_state.mask = value; }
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
            m.ppu_state.v += if (m.ppu_state.ctrl & 4) != 0 { 32 } else { 1 };
            mapper::ppu_address(m.mapper_state, m.ppu_state.v, m.ppu_state.total_dots);
        }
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
    } else if address >= 0x6000 && address < 0x8000 {
        if m.cart.mapper != 4 || (m.mapper_state.prg_ram_enabled && !m.mapper_state.prg_ram_write_protect) {
            m.prg_ram[address - 0x6000] = value;
        }
    } else if address >= 0x8000 && m.cart.mapper == 4 {
        mapper::cpu_write(m.mapper_state, address, value);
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
    let sample = read(m, sample_address);
    if halted_address >= 0x4000 && halted_address <= 0x401F {
        let internal_reg = 0x4000 | (sample_address & 0x001F);
        if internal_reg == 0x4015 {
            let internal_value = read_raw(m, internal_reg);
            m.cpu_open_bus = (internal_value & 0xDF) | (sample & 0x20);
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
    let external = if source_open { m.cpu_open_bus } else { read(m, address) };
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
    if m.dma_dummy > 0 { m.dma_dummy--; return; }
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
