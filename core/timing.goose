import core.machine;
import core.video;
import core.bus;
import core.apu;
import core.mapper;
namespace timing;

// Tick one CPU cycle, synchronized to PPU dots and APU frame/timer clocks.
// OAM DMA already drives one source/destination bus phase per cycle.
fn tick_one(m: machine::State&) {
    // NES controller latch is observed at the CPU PUT->GET transition.
    // With APU frame_counter counting completed CPU clocks, odd counts
    // designate the PUT cycle of an alternating GET/PUT pair.
    if m.controller_strobe && (m.apu_state.frame_counter & 1) != 0 &&
       !m.controller_strobed {
        m.controller_shift1 = m.controller1;
        m.controller_shift2 = m.controller2;
        m.controller_strobed = true;
    }
        if m.dma_active {
            // OAM read/get phases are preemptible by DMC memory DMA. A
            // pending DMC fetch extends OAM DMA instead of being postponed
            // until the whole 256-byte OAM transfer completes. Resume the
            // same OAM source index after the four-cycle DMC transaction.
            if m.dma_dmc_stall == 0 && m.dma_dummy == 0 &&
               m.dma_read_phase && m.apu_state.dmc_dma_request {
                m.dma_dmc_stall = 4;
                m.dma_stall += 4;
            }
            if m.dma_dmc_stall > 0 {
                if m.dma_dmc_stall == 2 {
                    let sample_byte = bus::dmc_fetch(m, m.cpu_state.pc);
                    apu::dmc_complete_fetch(m.apu_state, sample_byte);
                }
                m.dma_dmc_stall--;
                m.dma_stall--;
            } else { bus::dma_tick(m); }
        }
        apu::tick(m.apu_state);
        // APU IRQ is level-sensitive and is sampled at the next CPU
        // instruction boundary independently of the external IRQ line.
        for _ in 3 {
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
        video::dot(m);
        mapper::ppu_tick(m.mapper_state, m.ppu_state.total_dots);
        // The prerender scanline is one dot shorter on odd NTSC frames
        // when background or sprite rendering is active.
        if m.ppu_state.odd_frame && m.ppu_state.scanline == 261 &&
           m.ppu_state.dot == 339 && video::enabled(m) {
            m.ppu_state.dot = 340;
        }
    }
    // The 2A03 tests IRQ at the penultimate bus cycle of an instruction.
    // One tick behind the current line is the value seen at that poll point.
    m.irq_level_previous = m.irq_level_latest;
    m.irq_level_latest = m.cpu_state.irq_pending || m.apu_state.frame_irq_line ||
                         m.apu_state.dmc_irq || m.mapper_state.irq_pending;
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
    if m.apu_state.dmc_dma_request && m.apu_state.dmc_dma_wait == 0 && !m.dma_active {
        m.dmc_halt_in_instruction = true;
        var stalled: u8 = 0;
        // HALT: repeated CPU read, then clock the APU/PPU.
        let halt_read = bus::read(m, address);
        tick_one(m);
        stalled++;
        // DUMMY: still the held CPU address on the external bus.
        let dummy_read = bus::read(m, address);
        tick_one(m);
        stalled++;
        // If the upcoming phase is PUT, stall one more cycle to get the
        // sample fetch onto the next allowed GET phase.
        if (m.apu_state.frame_counter & 1) != 0 {
            let alignment_read = bus::read(m, address);
            tick_one(m);
            stalled++;
        }
        // The sample fetch supersedes the held CPU read and can drive
        // the internal CPU data bus latch through cartridge mapping.
        let sample_byte = bus::dmc_fetch(m, address);
        apu::dmc_complete_fetch(m.apu_state, sample_byte);
        tick_one(m);
        stalled++;
        m.clocked_bus_cycles += stalled as i32;
        m.dmc_extra_cycles += stalled;
    }
    let value = bus::read(m, address);
    tick_one(m);
    m.clocked_bus_cycles++;
    return value;
}
fn cpu_write(m: machine::State&, address: u16, value: u8) {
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
