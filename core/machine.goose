import core.cpu;
import core.ppu;
import core.apu;
import core.cartridge;
import core.mapper;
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
    // Number of CPU cycles already clocked at real bus access positions
    // during the current interpreter instruction; timing::advance clocks
    // only remaining internal cycles.
    clocked_bus_cycles: i32 = 0,
    bus_overrun_count: u32 = 0,
    // IRQ level sampled at the CPU's penultimate instruction cycle.
    // The current/previous tick latches let opcode-boundary polling use
    // the penultimate sample rather than the instantaneous IRQ line.
    irq_level_latest: bool = false,
    irq_level_previous: bool = false,
    dmc_extra_cycles: u8 = 0,
    // True if a DMC RDY halt occurred while executing this opcode.
    // NMOS unstable stores lose their high-byte write-data mask on that edge.
    dmc_halt_in_instruction: bool = false,
    // NMI assertion on the final write cycle of an instruction is seen
    // after the *following* instruction's interrupt poll, not immediately.
    // A second $2000 RMW write before instruction end cancels this defer.
    nmi_defer_after_ctrl_write: bool = false,
    ciram: u8[4096] = [0; 4096],
    palette_ram: u8[32] = [0; 32],
    oam: u8[256] = [0; 256],
    framebuffer: u8[245760] = [0; 245760],
    // CPU $4014 OAM DMA begins after the current instruction finishes.
    // A transfer has 1 or 2 halt/alignment cycles and 256 read/write pairs.
    dma_stall: i32 = 0,
    dma_pending: bool = false,
    dma_active: bool = false,
    dma_page: u8 = 0,
    dma_index: i32 = 0,
    dma_latch: u8 = 0,
    dma_dummy: i32 = 0,
    dma_read_phase: bool = true,
    // DMC may preempt the OAM DMA GET phase, extending the transfer.
    dma_dmc_stall: i32 = 0,
    prg_rom: u8[524288] = [0; 524288],
    chr_data: u8[262144] = [0; 262144],
    prg_ram: u8[8192] = [0; 8192],
    prg_banks: u16 = 0,
    chr_is_ram: bool = false,
    cart: cartridge::Info = cartridge::Info {},
    mapper_state: mapper::State = mapper::State {},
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
    m.cpu_open_bus = 0;
    m.irq_level_latest = false; m.irq_level_previous = false;
    m.clocked_bus_cycles = 0; m.bus_overrun_count = 0; m.dmc_extra_cycles = 0; m.dmc_halt_in_instruction = false;
    m.nmi_defer_after_ctrl_write = false;
    m.controller1 = 0;
    m.controller2 = 0;
    m.controller_strobe = false;
    m.controller_strobed = false;
    m.controller_shift1 = 0;
    m.controller_shift2 = 0;
    m.paused = false;
    m.dma_stall = 0;
    m.dma_pending = false; m.dma_active = false;
    m.dma_page = 0; m.dma_index = 0; m.dma_latch = 0;
    m.dma_dummy = 0; m.dma_read_phase = true; m.dma_dmc_stall = 0;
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
    var retained_apu=m.apu_state;
    reset(m);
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
// Fully load mapper 0 ROM bytes. Reject unsupported mappers and sizes,
// rather than silently running a false mapping.
fn load_image(m: State&, info: cartridge::Info, data: const u8[:]) -> bool {
    if (info.mapper != 0 && info.mapper != 4) ||
       (info.mapper == 0 && (info.four_screen || (info.prg_size != 16384 && info.prg_size != 32768) ||
                              (info.chr_size != 0 && info.chr_size != 8192))) ||
       info.prg_size <= 0 || info.prg_size > 524288 || info.chr_size > 262144 ||
       (info.mapper == 4 && (info.prg_size % 8192) != 0) ||
       (info.mapper == 4 && (info.chr_size % 1024) != 0) ||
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
    if m.chr_is_ram { for i in 8192 { m.chr_data[i] = 0; } }
    for i in 8192 { m.prg_ram[i] = 0; }
    if info.trainer {
        for i in 512 { m.prg_ram[0x1000 + i] = data[16 + i]; }
    }
    m.loaded = true;
    return true;
}
