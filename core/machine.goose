import core.cpu;
import core.ppu;
import core.apu;
import core.cartridge;
import core.mapper;
import core.fds;
import core.nsf;
namespace machine;

// Goose-owned NES main-board, cartridge and banking state.
// Cap MMC3 PRG at 512 KiB and CHR at 256 KiB; never truncate ROMs silently.
struct State {
    cpu_state: cpu::State = cpu::State {},
    ppu_state: ppu::State = ppu::State {},
    apu_state: apu::State = apu::State {},
    ram: u8[2048] = [0; 2048],
    // CPU internal data bus latch; electrically undriven reads retain this value.
    cpu_open_bus: u8 = 0,
    // APU register $4015 reads the CPU-side internal data bus. DMA
    // cartridge fetches drive the external bus, not this internal latch.
    cpu_internal_bus: u8 = 0,
    // Number of CPU cycles already clocked at real bus access positions
    // during the current interpreter instruction; timing::advance clocks
    // only remaining internal cycles.
    clocked_bus_cycles: i32 = 0,
    bus_overrun_count: u32 = 0,
    // Opt-in CPU bus phase instrumentation for cycle-accurate development.
    // Disabled by default: never changes the hardware-visible bus values.
    bus_trace_enabled: bool = false,
    bus_trace_address: u16 = 0,
    bus_trace_is_write: bool = false,
    bus_trace_is_get: bool = false,
    bus_trace_reads: u64 = 0,
    bus_trace_writes: u64 = 0,
    bus_trace_held_reads: u64 = 0,
    bus_trace_dmc_fetches: u64 = 0,
    bus_trace_oam_gets: u64 = 0,
    bus_trace_oam_puts: u64 = 0,
    // IRQ level sampled at the CPU's penultimate instruction cycle.
    // The current/previous tick latches let opcode-boundary polling use
    // the penultimate sample rather than the instantaneous IRQ line.
    irq_level_latest: bool = false,
    irq_level_previous: bool = false,
    // 6502 taken-branch interrupt poll can precede the final bus cycle.
    irq_poll_override_valid: bool = false,
    irq_poll_override_line: bool = false,
    dmc_extra_cycles: u8 = 0,
    // True if a DMC RDY halt occurred while executing this opcode.
    // NMOS unstable stores lose their high-byte write-data mask on that edge.
    dmc_halt_in_instruction: bool = false,
    // DMC CPU-bus owner on reads. Stages: 0 idle, 1 HALT_CLAIMED,
    // 2 DUMMY, 3 ALIGN, 4 FETCH, 5 CANCELLED (ephemeral).
    // These are CPU bus cycles, not an estimated instruction stall.
    dmc_cpu_bus_owner: u8 = 0,
    dmc_last_claim_cycles: u8 = 0,
    dmc_cancelled_claims: u32 = 0,
    dmc_blocked_cpu_writes: u32 = 0,
    // NMI assertion on the final write cycle of an instruction is seen
    // after the *following* instruction's interrupt poll, not immediately.
    // A second $2000 RMW write before instruction end cancels this defer.
    nmi_defer_after_ctrl_write: bool = false,
    nmi_sync_delay: i32 = 0,
    // The 6502 does not poll interrupts on the vector-fetch tail of
    // an interrupt. Its first handler opcode must execute before a
    // newly latched NMI can be accepted.
    interrupt_poll_inhibit_once: bool = false,
    ciram: u8[4096] = [0; 4096],
    palette_ram: u8[32] = [0; 32],
    oam: u8[256] = [0; 256],
    framebuffer: u8[245760] = [0; 245760],
    // CPU $4014 OAM DMA begins after the current instruction finishes.
    // A transfer has 1 or 2 halt/alignment cycles and 256 read/write pairs.
    dma_stall: i32 = 0,
    dma_pending: bool = false,
    // CPU interrupt poll sampled before a stalled opcode fetch.
    // OAM DMA holds that read; its IRQ decision must not be re-sampled
    // from the IRQ level halfway through the 513/514-cycle transfer.
    dma_held_irq_level: bool = false,
    dma_active: bool = false,
    dma_page: u8 = 0,
    dma_index: i32 = 0,
    dma_latch: u8 = 0,
    dma_dummy: i32 = 0,
    dma_read_phase: bool = true,
    // DMC may preempt the OAM DMA GET phase, extending the transfer.
    dma_dmc_stall: i32 = 0,
    // DMC's independent DMA controller overlaps OAM transfers on all
    // non-conflicting cycles. 0=idle, 1=halt, 2=dummy,
    // 3=alignment-or-get, 4=OAM realignment after a stolen GET.
    dma_dmc_phase: u8 = 0,
    dma_oam_finished: bool = false,
    prg_rom: u8[524288] = [0; 524288],
    chr_data: u8[524288] = [0; 524288],
    prg_ram: u8[32768] = [0; 32768],
    prg_banks: u16 = 0,
    chr_is_ram: bool = false,
    cart: cartridge::Info = cartridge::Info {},
    mapper_state: mapper::State = mapper::State {},
    fds_state: fds::State = fds::State {},
    nsf_state: nsf::State = nsf::State {},
    loaded: bool = false,
    paused: bool = false,
    controller1: u8 = 0,
    controller2: u8 = 0,
    controller_strobe: bool = false,
    controller_strobed: bool = false,
    controller_shift1: u8 = 0,
    controller_shift2: u8 = 0,
}

fn reset(m: State&) {
    cpu::reset(m.cpu_state);
    ppu::reset(m.ppu_state);
    apu::reset(m.apu_state);
    mapper::reset(m.mapper_state);
    if m.fds_state.loaded { fds::reset(m.fds_state); }
    m.cpu_open_bus = 0; m.cpu_internal_bus = 0;
    m.irq_level_latest = false; m.irq_level_previous = false;
    m.irq_poll_override_valid = false; m.irq_poll_override_line = false;
    m.clocked_bus_cycles = 0; m.bus_overrun_count = 0; m.dmc_extra_cycles = 0; m.dmc_halt_in_instruction = false;
    m.dmc_cpu_bus_owner = 0; m.dmc_last_claim_cycles = 0;
    m.dmc_cancelled_claims = 0; m.dmc_blocked_cpu_writes = 0;
    m.bus_trace_address = 0; m.bus_trace_is_write = false; m.bus_trace_is_get = false;
    m.bus_trace_reads = 0; m.bus_trace_writes = 0; m.bus_trace_held_reads = 0;
    m.bus_trace_dmc_fetches = 0; m.bus_trace_oam_gets = 0; m.bus_trace_oam_puts = 0;
    m.nmi_defer_after_ctrl_write = false; m.nmi_sync_delay = 0; m.interrupt_poll_inhibit_once = false;
    m.controller1 = 0;
    m.controller2 = 0;
    m.controller_strobe = false;
    m.controller_strobed = false;
    m.controller_shift1 = 0;
    m.controller_shift2 = 0;
    m.paused = false;
    m.dma_stall = 0;
    m.dma_pending = false; m.dma_active = false; m.dma_held_irq_level = false;
    m.dma_page = 0; m.dma_index = 0; m.dma_latch = 0;
    m.dma_dummy = 0; m.dma_read_phase = true; m.dma_dmc_stall = 0; m.dma_dmc_phase = 0; m.dma_oam_finished = false;
    for i in 61440 {
        m.framebuffer[i*4] = 0;
        m.framebuffer[i*4+1] = 0;
        m.framebuffer[i*4+2] = 0;
        m.framebuffer[i*4+3] = 255;
    }
}
// Frontend reset-button path: preserve cartridge/RAM, restore the board
// reset state, and apply the APU's console RESET (distinct from power-off).
fn soft_reset(m: State&) {
    // RESET is not a power cycle. The 2A03 retains A, X, Y and all status
    // bits except that it sets the interrupt-disable bit. Its seven-cycle
    // reset sequence performs three *read* stack cycles while decrementing
    // the stack pointer by three; it does not push a stack frame.
    // Preserve the CPU's existing register contents before resetting board
    // peripherals. In particular, do not synthesize A=X=Y=0 or S=$FD.
    let old_cpu=m.cpu_state;
    var retained_apu=m.apu_state;
    // Action 53 has no hardware RESET input to its bank registers.  The
    // cartridge continues mapping the same banks through console RESET;
    // only a new power-on / cartridge load initializes its register latches.
    let retained_action53=m.mapper_state;
    reset(m);
    if retained_action53.id == 28 { m.mapper_state=retained_action53; }
    m.cpu_state.a=old_cpu.a;
    m.cpu_state.x=old_cpu.x;
    m.cpu_state.y=old_cpu.y;
    m.cpu_state.p=old_cpu.p | 0x04;
    m.cpu_state.sp=old_cpu.sp-3;
    m.cpu_state.irq_mask_sampled=true;
    // Keep the monotonically increasing CPU/APU timeline across reset;
    // reset sequencing begins a new program at the vector, not new power.
    m.cpu_state.cycles=old_cpu.cycles;
    m.cpu_state.instructions=old_cpu.instructions;
    apu::soft_reset(retained_apu);
    m.apu_state=retained_apu;
}
// Legacy metadata-only initializer retained for non-ROM controller tests.
fn load(m: State&, info: cartridge::Info) {
    reset(m);
    m.cart = info;
    mapper::initialize(m.mapper_state, info);
    m.prg_banks = 0;
    m.loaded = true;
}
// Load recognized mapper ROM bytes. Reject unsupported sizes and hardware,
// rather than silently running a false mapping.
fn load_nsf(m: State&, payload: const u8[:]) -> bool {
    reset(m);
    m.fds_state.loaded = false; m.nsf_state.loaded = false;
    m.cart = cartridge::Info {};
    m.cart.mapper = 31;
    mapper::initialize(m.mapper_state, m.cart);
    m.prg_banks = 0;
    if !nsf::load(m.nsf_state, payload, m.prg_rom) { return false; }
    for i in 32768 { m.prg_ram[i] = 0; }
    for i in 2048 { m.ram[i] = 0; }
    m.loaded = true;
    return true;
}
fn load_fds(m: State&, disk: const u8[:], bios: const u8[:]) -> bool {
    reset(m);
    m.fds_state.loaded = false; m.nsf_state.loaded = false;
    if !fds::load(m.fds_state, disk, bios) { return false; }
    m.cart = cartridge::Info {};
    m.cart.mapper = 20;
    m.cart.vertical_mirror = false;
    mapper::initialize(m.mapper_state, m.cart);
    m.chr_is_ram = true;
    m.prg_banks = 0;
    for i in 32768 { m.prg_ram[i] = 0; }
    for i in 8192 { m.chr_data[i] = 0; }
    m.loaded = true;
    return true;
}
fn load_image(m: State&, info: cartridge::Info, data: const u8[:]) -> bool {
    m.fds_state.loaded = false; m.nsf_state.loaded = false;
    if !mapper::supported(info.mapper) ||
       (info.mapper == 5 && info.nes2 &&
        (info.prg_ram_bytes + info.prg_nvram_bytes) > 32768) ||
       (info.mapper == 0 && (info.four_screen || (info.prg_size != 16384 && info.prg_size != 32768 && info.prg_size != 49152) ||
                              (info.chr_size != 0 && info.chr_size != 8192))) ||
       info.prg_size <= 0 || info.prg_size > 524288 || (info.chr_size > 262144 &&
        !((info.mapper == 5 || info.mapper == 21 || info.mapper == 23 || info.mapper == 25) &&
          info.chr_size <= 524288 && (info.submapper == 0 || info.submapper <= 2))) ||
       (info.mapper == 4 && (info.prg_size % 8192) != 0) ||
       (info.mapper == 4 && (info.chr_size % 1024) != 0) ||
       (info.mapper == 9 && info.prg_size < 32768) ||
       (info.mapper == 10 && info.prg_size < 32768) ||
       ((info.mapper == 11 || info.mapper == 34 || info.mapper == 66) && info.prg_size < 32768) ||
       data.len < info.chr_offset + info.chr_size { return false; }
    reset(m);
    m.cart = info;
    mapper::initialize(m.mapper_state, info);
    m.prg_banks = (info.prg_size / 16384) as u16;
    m.chr_is_ram = info.chr_size == 0;
    // Deterministic power-on OAM approximation; real hardware starts with
    // indeterminate OAM contents. Avoid zeroed phantom sprites until DMA.
    for i in 256 { m.oam[i] = 0xFF; }
    for i in info.prg_size { m.prg_rom[i] = data[info.prg_offset + i]; }
    for i in info.chr_size { m.chr_data[i] = data[info.chr_offset + i]; }
    if m.chr_is_ram {
        let chr_ram_bytes = if info.mapper == 13 { 16384 } else if info.mapper == 28 { 32768 } else { 8192 };
        for i in chr_ram_bytes { m.chr_data[i] = 0; }
    }
    for i in 32768 { m.prg_ram[i] = 0; }
    if info.trainer {
        for i in 512 { m.prg_ram[0x1000 + i] = data[16 + i]; }
    }
    m.loaded = true;
    return true;
}
