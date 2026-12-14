import core.machine;
import core.video;
import core.bus;
import core.apu;
import core.mapper;
import core.fds;
namespace timing;

// An opt-in observation of the *actual external* CPU read/write phase.
// GET is even on the current APU CPU clock counter; the access occurs
// before tick_one advances that clock. Count repeated RDY reads separately.
fn observe_read(m: machine::State&, address: u16, held: bool) {
    if !m.bus_trace_enabled { return; }
    m.bus_trace_address = address;
    m.bus_trace_is_write = false;
    m.bus_trace_is_get = (m.apu_state.frame_counter & 1) == 0;
    m.bus_trace_reads++;
    if held { m.bus_trace_held_reads++; }
}
fn observe_write(m: machine::State&, address: u16) {
    if !m.bus_trace_enabled { return; }
    m.bus_trace_address = address;
    m.bus_trace_is_write = true;
    m.bus_trace_is_get = (m.apu_state.frame_counter & 1) == 0;
    m.bus_trace_writes++;
}
fn observe_dmc_fetch(m: machine::State&) {
    if !m.bus_trace_enabled { return; }
    m.bus_trace_address = m.apu_state.dmc_current_address;
    m.bus_trace_is_write = false;
    m.bus_trace_is_get = (m.apu_state.frame_counter & 1) == 0;
    m.bus_trace_dmc_fetches++;
}
fn observe_oam_tick(m: machine::State&) {
    if !m.bus_trace_enabled || m.dma_dummy > 0 { return; }
    m.bus_trace_is_get = (m.apu_state.frame_counter & 1) == 0;
    if m.dma_read_phase {
        m.bus_trace_address = ((m.dma_page as u16) << 8) | (m.dma_index as u16);
        m.bus_trace_is_write = false;
        m.bus_trace_oam_gets++;
    } else {
        m.bus_trace_address = 0x2004;
        m.bus_trace_is_write = true;
        m.bus_trace_oam_puts++;
    }
}

// During the OAM HALT and ALIGN clocks the 2A03's halted CPU repeats
// its pending opcode-fetch read. This is observable for MMIO and open bus.
// Keep these cycles distinct from the DMA's source GET and $2004 PUT.
fn clock_oam_tick(m: machine::State&) {
    if m.dma_dummy > 0 {
        observe_read(m, m.cpu_state.pc, true);
    }
    observe_oam_tick(m);
    bus::dma_tick(m);
}
// Tick one CPU cycle, synchronized to PPU dots and APU frame/timer clocks.
// OAM DMA already drives one source/destination bus phase per cycle.
fn clock_cpu_before_ppu(m: machine::State&) {
    if m.nmi_sync_delay > 0 { m.nmi_sync_delay--; }
    // The controller's strobe-high latch is sampled on the CPU GET
    // phase in this bus ordering. This is distinct from $4016 falling-
    // edge serial-shift initialization.
    if m.controller_strobe && (m.apu_state.frame_counter & 1) == 0 &&
       !m.controller_strobed {
        m.controller_shift1 = m.controller1;
        m.controller_shift2 = m.controller2;
        m.controller_strobed = true;
    }
        if m.dma_active {
            // DMC and OAM are independent engines sharing GET/PUT cycles.
            // The DMC sample GET alone can steal an OAM bus access. Exact
            // CPU RDY/write arbitration remains under development.
            // A pending DMC reader request can disappear while its own
            // DMA engine is in HALT/DUMMY/ALIGN. OAM must then resume the
            // original CPU bus schedule without a phantom DMC fetch.
            if m.dma_dmc_phase >= 1 && m.dma_dmc_phase <= 3 &&
               !m.apu_state.dmc_dma_request {
                m.dma_dmc_phase = 0;
                if m.dma_oam_finished {
                    m.dma_oam_finished = false;
                    m.dma_active = false;
                    m.dma_stall = 0;
                } else { clock_oam_tick(m); }
            } else if m.dma_oam_finished {
                // OAM completed on a DMC HALT/DUMMY phase. Finish the
                // remaining DMC phases while the CPU stays halted. The
                // halted CPU's read address is externally observable.
                if m.dma_dmc_phase == 2 {
                    let discarded = bus::read(m, m.cpu_state.pc);
                    m.dma_stall--;
                    m.dma_dmc_phase = 3;
                } else if m.dma_dmc_phase == 3 {
                    if (m.apu_state.frame_counter & 1) == 0 {
                        observe_dmc_fetch(m);
                        let sample_byte = bus::dmc_fetch(m, m.cpu_state.pc);
                        apu::dmc_complete_fetch(m.apu_state, sample_byte);
                        m.dma_stall = 0;
                        m.dma_dmc_phase = 0;
                        m.dma_oam_finished = false;
                        m.dma_active = false;
                    } else {
                        let discarded = bus::read(m, m.cpu_state.pc);
                        m.dma_stall--;
                    }
                }
            } else {
                if m.dma_dmc_phase == 0 && m.apu_state.dmc_dma_request &&
                   m.apu_state.dmc_dma_wait == 0 {
                    m.dma_dmc_phase = 1;
                }
                if m.dma_dmc_phase == 1 || m.dma_dmc_phase == 2 {
                    // HALT and DUMMY overlap OAM's normal bus phase.
                    let next_phase: u8 = m.dma_dmc_phase + 1;
                    clock_oam_tick(m);
                    m.dma_dmc_phase = next_phase;
                    if !m.dma_active {
                        // The final OAM PUT was consumed concurrently.
                        // Reserve only the DMC cycles still required;
                        // a completed OAM transfer has no re-alignment.
                        m.dma_active = true;
                        m.dma_oam_finished = true;
                        let is_next_get = (m.apu_state.frame_counter & 1) != 0;
                        m.dma_stall = if next_phase == 2 {
                            if is_next_get { 3 } else { 2 }
                        } else { if is_next_get { 1 } else { 2 } };
                    }
                } else if m.dma_dmc_phase == 3 {
                    if (m.apu_state.frame_counter & 1) == 0 {
                        observe_dmc_fetch(m);
                        let sample_byte = bus::dmc_fetch(m, m.cpu_state.pc);
                        apu::dmc_complete_fetch(m.apu_state, sample_byte);
                        // DMC's GET plus OAM's next PUT alignment add
                        // two bus cycles compared with uninterrupted OAM.
                        m.dma_stall += 1;
                        m.dma_dmc_phase = 4;
                    } else {
                        clock_oam_tick(m);
                        // If the final OAM PUT overlaps the DMC's wait-for-GET
                        // phase, retain CPU RDY ownership until the pending
                        // DMC fetch completes. Otherwise the partially halted
                        // DMC is lost and a fresh four-cycle DMA is started.
                        if !m.dma_active {
                            m.dma_active = true;
                            m.dma_oam_finished = true;
                            m.dma_stall = 1;
                        }
                    }
                } else if m.dma_dmc_phase == 4 {
                    // The DMC has just stolen OAM's memory GET. OAM
                    // must realign on this PUT cycle before its next
                    // source read; the RDY-held CPU address is visible.
                    observe_read(m, m.cpu_state.pc, true);
                    let held = bus::read(m, m.cpu_state.pc);
                    m.dma_dmc_phase = 0;
                    m.dma_stall--;
                } else { clock_oam_tick(m); }
            }
        }
        apu::tick(m.apu_state);
        fds::tick(m.fds_state);
        // A DMC reader request is only owned by the CPU bus once a real
        // CPU clock sees it ready. APU-only test writes have no such owner.
        if m.apu_state.dmc_dma_request && m.apu_state.dmc_dma_wait == 0 {
            m.apu_state.dmc_arbiter_pending = true;
        }
        // Mapper CPU IRQ counters exist only on VRC/FME-7 boards.
        if m.mapper_state.id == 69 || m.mapper_state.id == 21 ||
           m.mapper_state.id == 22 || m.mapper_state.id == 23 ||
           m.mapper_state.id == 25 {
            mapper::cpu_tick(m.mapper_state);
        }
    }
// One physical RP2C02 dot, including the odd-frame pre-render skip.
fn clock_ppu_dot(m: machine::State&) {
        m.ppu_state.total_dots++;
        m.ppu_state.dot++;
        if m.ppu_state.dot >= 341 {
            m.ppu_state.dot = 0;
            m.ppu_state.scanline++;
            if m.ppu_state.scanline >= 262 {
                m.ppu_state.scanline = 0;
                m.ppu_state.frame_count++;
                m.ppu_state.odd_frame = !m.ppu_state.odd_frame;
            }
        }
        // $2001 writes cross into the RP2C02 rendering pipeline rather
        // than immediately changing pixel, sprite and fetch circuitry.
        if m.ppu_state.mask_delay > 0 {
            m.ppu_state.mask_delay--;
            if m.ppu_state.mask_delay == 0 { m.ppu_state.mask = m.ppu_state.mask_pending; }
        }
        m.ppu_state.port_read_collision = false;
        if m.ppu_state.port_read_delay > 0 {
            m.ppu_state.port_read_delay--;
            if m.ppu_state.port_read_delay == 0 {
                m.ppu_state.port_read_collision = true;
            }
        }
        // The odd NTSC frame removes the first visible-scanline dot,
        // not the final pre-render fetch. Decide at the frame boundary,
        // after the CPU-visible rendering-control transition has propagated.
        if !m.ppu_state.odd_frame && m.ppu_state.scanline == 0 &&
           m.ppu_state.dot == 0 && video::enabled(m) {
            m.ppu_state.dot = 1;
            m.ppu_state.sprite_first_pixel_early = true;
        }
        video::dot(m);
        if m.ppu_state.port_read_delay == 1 && m.ppu_state.port_read_buffer_pending {
            // The renderer and CPU PPUDATA reader observe one external bus.
            // At an overlap the latest rendering data drives the read buffer.
            m.ppu_state.data_buffer = m.ppu_state.external_bus_data;
            m.ppu_state.port_read_buffer_pending = false;
            if m.ppu_state.port_read_increment_pending {
                bus::ppudata_increment(m);
                mapper::ppu_address(m.mapper_state, m.ppu_state.v, m.ppu_state.total_dots);
                m.ppu_state.port_read_increment_pending = false;
            }
        }
        // Only MMC3 has a delayed dot-based IRQ output latch.
        if m.mapper_state.id == 4 {
            mapper::ppu_tick(m.mapper_state, m.ppu_state.total_dots);
        }
        // The prerender scanline is one dot shorter on odd NTSC frames
        // when background or sprite rendering is active.

}
fn clock_cpu_after_ppu(m: machine::State&) {
    // The 2A03 tests IRQ at the penultimate bus cycle of an instruction.
    // One tick behind the current line is the value seen at that poll point.
    m.irq_level_previous = m.irq_level_latest;
    m.irq_level_latest = m.cpu_state.irq_pending || m.apu_state.frame_irq_line ||
                         m.apu_state.dmc_irq || m.mapper_state.irq_pending || fds::irq(m.fds_state);
}
fn tick_one(m: machine::State&) {
    clock_cpu_before_ppu(m);
    for _ in 3 { clock_ppu_dot(m); }
    clock_cpu_after_ppu(m);
}
// A PPUSTATUS read observes VBLANK near M2 rise and the sprite flags
// near M2 fall (~two RP2C02 dots later). Keep all hardware status
// changes on physical video dots; only the CPU observation is delayed.
fn cpu_read_2002(m: machine::State&, address: u16) -> u8 {
    // The leading sample performs the real $2002 acknowledgement once.
    observe_read(m, address, false);
    // The interpreter enters this bus read at the external M2-falling
    // sample. Sprite flags are not latched at M2 rise: read the live
    // RP2C02 bits before advancing the following three PPU dots.
    let early = bus::read(m, address);
    let sprite_late = m.ppu_state.status & 0x60;
    clock_cpu_before_ppu(m);
    clock_ppu_dot(m);
    clock_ppu_dot(m);
    let observed = (early & 0x9F) | sprite_late;
    bus::complete_ppustatus_read(m, observed);
    clock_ppu_dot(m);
    clock_cpu_after_ppu(m);
    return observed;
}

// OAMDATA is captured at the late M2 sample, after the PPU
// has advanced its internal OAM bus/read latch for the CPU cycle.
fn cpu_read_2004(m: machine::State&, address: u16) -> u8 {
    observe_read(m, address, false);
    clock_cpu_before_ppu(m);
    // CPU $2004 data is sampled on the external bus at this interpreter
    // bus-access boundary (M2 fall). The following PPU dots belong to
    // the remainder of the CPU cycle, not to this read's value.
    let value = bus::read(m, address);
    clock_ppu_dot(m);
    clock_ppu_dot(m);
    clock_ppu_dot(m);
    clock_cpu_after_ppu(m);
    return value;
}

// A standard NES controller is clocked by the rising edge of /OE, not by
// each CPU-internal RDY-held sample. A DMC halt keeps /OE asserted across
// consecutive HALT/DUMMY/ALIGN clocks; the DMC cartridge GET temporarily
// releases the line and the resumed CPU read clocks it again. Other MMIO
// registers retain their ordinary repeated-read side effects.
fn held_dmc_cpu_sample(m: machine::State&, address: u16, contiguous: bool) -> u8 {
    if contiguous && (address == 0x4016 || address == 0x4017) {
        return m.cpu_open_bus;
    }
    return bus::read(m, address);
}
// Cycle-located interpreter bus accesses. Each one clocks the PPU/APU
// BEFORE the following CPU micro-operation, not at an opcode boundary.
// This is an incremental clocked-bus interpreter, not a full RDY state machine.
fn cpu_read(m: machine::State&, address: u16) -> u8 {
    // A real 2A03 DMA can halt the 6502 only on a read operation. The
    // halted CPU keeps its address on the bus and repeats the same read on
    // HALT, DUMMY and optional ALIGNMENT phases. This matters for $2002,
    // $2007, $4015, and controller side-effects, not merely total cycles.
    // The DMC sample fetch itself must occur on an APU GET cycle.
    if m.apu_state.implicit_abort_active && !m.dma_active {
        m.apu_state.implicit_abort_active = false;
        m.apu_state.dmc_dma_request = false;
        m.apu_state.dmc_arbiter_pending = false;
        observe_read(m, address, true);
        let discarded = bus::read(m, address);
        tick_one(m);
        m.clocked_bus_cycles++;
        m.dmc_extra_cycles++;
    }
    if m.apu_state.dmc_dma_request && m.apu_state.dmc_dma_wait == 0 && !m.dma_active {
        m.dmc_halt_in_instruction = true;
        // HALT can only claim a CPU READ, never a WRITE. After claiming,
        // the delayed $4015 disable is evaluated at EACH external bus
        // boundary. A canceled request may consume an odd number of clocks.
        m.dmc_cpu_bus_owner = 1;
        var stalled: u8 = 0;
        while m.dmc_cpu_bus_owner != 0 {
            match m.dmc_cpu_bus_owner {
                1 => { // HALT_CLAIMED: RDY holds the CPU's current read.
                    observe_read(m, address, true);
                    let ignored = held_dmc_cpu_sample(m, address, false);
                    tick_one(m);
                    stalled++;
                    m.dmc_cpu_bus_owner = if m.apu_state.dmc_dma_request { 2 } else { 5 };
                },
                2 => { // DUMMY: CPU retains its address on external bus.
                    observe_read(m, address, true);
                    let ignored = held_dmc_cpu_sample(m, address, true);
                    tick_one(m);
                    stalled++;
                    if !m.apu_state.dmc_dma_request { m.dmc_cpu_bus_owner = 5; }
                    else if (m.apu_state.frame_counter & 1) != 0 { m.dmc_cpu_bus_owner = 3; }
                    else { m.dmc_cpu_bus_owner = 4; }
                },
                3 => { // ALIGN: fetch must happen on APU GET.
                    observe_read(m, address, true);
                    let ignored = held_dmc_cpu_sample(m, address, true);
                    tick_one(m);
                    stalled++;
                    m.dmc_cpu_bus_owner = if m.apu_state.dmc_dma_request { 4 } else { 5 };
                },
                4 => { // FETCH owns cartridge bus instead of held CPU read.
                    if m.apu_state.dmc_dma_request {
                        observe_dmc_fetch(m);
                        let sample_byte = bus::dmc_fetch(m, address);
                        apu::dmc_complete_fetch(m.apu_state, sample_byte);
                        tick_one(m);
                        stalled++;
                    }
                    m.dmc_cpu_bus_owner = 0;
                },
                5 => { // CANCELLED: no read or fetch is manufactured here.
                    m.dmc_cancelled_claims++;
                    m.dmc_cpu_bus_owner = 0;
                },
                _ => { m.dmc_cpu_bus_owner = 0; },
            }
        }
        m.dmc_last_claim_cycles = stalled;
        m.clocked_bus_cycles += stalled as i32;
        m.dmc_extra_cycles += stalled;
    }
    let value = if (address & 0xE007) == 0x2002 {
        cpu_read_2002(m, address)
    } else if (address & 0xE007) == 0x2004 {
        cpu_read_2004(m, address)
    } else {
        observe_read(m, address, false);
        let ordinary = bus::read(m, address);
        tick_one(m);
        ordinary
    };
    m.clocked_bus_cycles++;
    return value;
}
fn cpu_write(m: machine::State&, address: u16, value: u8) {
    // A pending DMA request cannot pull RDY on a WRITE cycle. It must
    // wait until a genuine upcoming CPU read; record these blocked claims.
    if m.apu_state.dmc_dma_request && m.apu_state.dmc_dma_wait == 0 && !m.dma_active {
        m.dmc_blocked_cpu_writes++;
    }
    if m.apu_state.implicit_abort_active && !m.dma_active {
        m.apu_state.implicit_abort_active = false;
        m.apu_state.dmc_dma_request = false;
        m.apu_state.dmc_arbiter_pending = false;
    }
    observe_write(m, address);
    bus::write(m, address, value);
    tick_one(m);
    m.clocked_bus_cycles++;
}
// Called by existing frontend/test runners after execute::step returns.
// Idle/internal CPU phases are clocked here; external bus phases are
// already clocked when the actual read/write took place.
fn advance(m: machine::State&, cpu_cycles: u8) {
    let recorded = m.clocked_bus_cycles;
    m.clocked_bus_cycles = 0;
    if recorded > (cpu_cycles as i32) { m.bus_overrun_count++; }
    var remaining: i32 = (cpu_cycles as i32) - recorded;
    while remaining > 0 { tick_one(m); remaining--; }
}
