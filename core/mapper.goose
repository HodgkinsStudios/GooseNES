import core.cartridge;
namespace mapper;

// Cartridge mapper state. Mapper 0 is hardwired; mapper 4 is MMC3B-style
// 8 KiB PRG / 1 KiB CHR banking with qualified PPU A12 IRQ clocks.
// All ROM/CHR data remain owned by machine.State; this contains no C core.
struct State {
    id: u16 = 0,
    submapper: u8 = 0,
    irq_pending: bool = false,
    select: u8 = 0,
    bank: u8[8] = [0; 8],
    prg_ram_enabled: bool = true,
    prg_ram_write_protect: bool = false,
    irq_latch: u8 = 0,
    irq_counter: u8 = 0,
    irq_reload: bool = false,
    irq_enabled: bool = false,
    // MMC3 silicon revisions have different zero-latch IRQ semantics.
    // The unextended iNES mapper-4 header does not identify the revision.
    revision_a: bool = false,
    // Track *PPU dots*, not CPU instructions. A12 must stay low for at least
    // eight PPU dots; repeated high reads don't clock a second IRQ.
    a12_high: bool = false,
    a12_low_start: u64 = 0,
    a12_last_time: u64 = 0,
    qualified_edges: u64 = 0,
    irq_delay_armed: bool = false,
    irq_due_dot: u64 = 0,
}
fn reset(s: State&) {
    s.irq_pending = false;
    s.select = 0;
    for i in 8 { s.bank[i] = 0; }
    s.prg_ram_enabled = true;
    s.prg_ram_write_protect = false;
    s.irq_latch = 0;
    s.irq_counter = 0;
    s.irq_reload = false;
    s.irq_enabled = false;
    s.a12_high = false;
    s.a12_low_start = 0;
    s.a12_last_time = 0;
    s.qualified_edges = 0;
    s.irq_delay_armed = false;
    s.irq_due_dot = 0;
}
fn initialize(s: State&, cart: cartridge::Info) {
    s.id = cart.mapper;
    s.submapper = cart.submapper;
    reset(s);
    // A freshly loaded iNES ROM defaults to the common B/C revision.
    // Revision A may be explicitly selected after loading.
    s.revision_a = false;
}
fn prg_index(s: State, address: u16, prg_size: i64) -> i32 {
    if s.id != 4 || prg_size == 0 { return -1; }
    let count: i32 = (prg_size / 8192) as i32;
    if count == 0 { return -1; }
    let slot: i32 = ((address-0x8000)/0x2000) as i32;
    let mode = (s.select & 0x40) != 0;
    var bank: i32 = 0;
    if slot == 3 { bank = count-1; }
    else if slot == 2 { bank = if mode { s.bank[6] as i32 } else { count-2 }; }
    else if slot == 1 { bank = s.bank[7] as i32; }
    else { bank = if mode { count-2 } else { s.bank[6] as i32 }; }
    return (bank % count)*8192 + ((address & 0x1FFF) as i32);
}
fn chr_index(s: State, address: u16, chr_size: i64) -> i32 {
    if s.id != 4 { return address as i32; }
    let count: i32 = if chr_size == 0 { 8 } else { (chr_size/1024) as i32 };
    if count == 0 { return -1; }
    let slot: i32 = (address / 1024) as i32;
    let reverse = (s.select & 0x80) != 0;
    var bank: i32 = 0;
    if (!reverse && slot < 4) || (reverse && slot >= 4) {
        let paired_slot: i32 = if reverse { slot-4 } else { slot };
        let reg = if paired_slot < 2 { 0 } else { 1 };
        bank = ((s.bank[reg] & 0xFE) as i32) + (paired_slot & 1);
    } else {
        let fine_slot: i32 = if reverse { slot } else { slot-4 };
        let reg = fine_slot+2;
        bank = s.bank[reg] as i32;
    }
    return (bank % count)*1024 + ((address & 0x03FF) as i32);
}
// Called for CPU writes at $8000-$FFFF. Changes to $A000 are ignored by
// four-screen boards at the memory dispatcher.
fn cpu_write(s: State&, address: u16, data: u8) {
    if s.id != 4 { return; }
    if address < 0xA000 {
        if (address & 1) == 0 { s.select = data; }
        else { s.bank[s.select & 7] = data; }
    } else if address < 0xC000 {
        if (address & 1) != 0 {
            s.prg_ram_enabled = (data & 0x80) != 0;
            s.prg_ram_write_protect = (data & 0x40) != 0;
        }
    } else if address < 0xE000 {
        if (address & 1) == 0 { s.irq_latch = data; }
        else { s.irq_reload = true; s.irq_counter = 0; }
    } else if (address & 1) == 0 {
        s.irq_enabled = false;
        s.irq_pending = false;
        s.irq_delay_armed = false;
    } else { s.irq_enabled = true; }
}
fn irq_clock(s: State&, dot: u64) {
    let was_zero = s.irq_counter == 0;
    let forced_reload = s.irq_reload;
    if was_zero || s.irq_reload {
        s.irq_counter = s.irq_latch;
        s.irq_reload = false;
    } else { s.irq_counter--; }
    // MMC3B/C: assert when the post-clock count is zero, including a
    // zero-latch reload. MMC3A differs, so its test is an expected exception.
    if s.irq_counter == 0 && s.irq_enabled &&
       (!s.revision_a || !was_zero || forced_reload) {
        s.irq_delay_armed = true;
        s.irq_due_dot = dot + 2;
    }
    s.qualified_edges++;
}
fn ppu_address(s: State&, address: u16, dot: u64) {
    if s.id != 4 { return; }
    let high = (address & 0x1000) != 0;
    if !high {
        if s.a12_high { s.a12_low_start = dot; }
    } else if !s.a12_high {
        if dot >= s.a12_low_start && dot - s.a12_low_start >= 8 {
            irq_clock(s, dot);
        }
    }
    s.a12_high = high;
    s.a12_last_time = dot;
}

// IRQ output propagation is not instantaneous: on MMC3B the interrupt
// becomes visible about two PPU dots after the qualified A12 rising edge.
fn ppu_tick(s: State&, dot: u64) {
    if s.id == 4 && s.irq_delay_armed && dot >= s.irq_due_dot {
        s.irq_delay_armed = false;
        if s.irq_enabled { s.irq_pending = true; }
    }
}
