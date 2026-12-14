namespace nsf;

// NES Sound Format playback state. The 6502 routines execute in GooseNES's
// ordinary CPU/APU, without a synthetic mapper replacing the sound core.
const RETURN_PC: u16 = 0x5FF0;
struct State {
    loaded: bool = false,
    banked: bool = false,
    banks: u8[8] = [0; 8],
    data_bytes: i32 = 0,
    data_offset: i32 = 0,
    load_address: u16 = 0,
    init_address: u16 = 0,
    play_address: u16 = 0,
    songs: u8 = 0,
    song: u8 = 0,
    speed_us: i32 = 16639,
    region: u8 = 0,
    expansion: u8 = 0,
    initialized: bool = false,
    active_call: bool = false,
    call_is_init: bool = false,
    call_cycles: i32 = 0,
    play_clock: i64 = 0,
    play_calls: u64 = 0,
    init_calls: u64 = 0,
}
fn read16(data: const u8[:], idx: i32) -> u16 {
    return (data[idx] as u16) | ((data[idx+1] as u16) << 8);
}
fn load(s: State&, payload: const u8[:], prg: u8[524288]&) -> bool {
    if payload.len < 129 || payload[0] != 0x4E || payload[1] != 0x45 ||
       payload[2] != 0x53 || payload[3] != 0x4D || payload[4] != 0x1A ||
       payload[5] == 0 || payload[6] == 0 || payload[7] == 0 ||
       payload[7] > payload[6] { return false; }
    let addr = read16(payload, 8);
    let init = read16(payload, 10);
    let play = read16(payload, 12);
    if addr < 0x6000 || init < 0x6000 || play < 0x6000 { return false; }
    let data_bytes = (payload.len - 128) as i32;
    let padding = (addr & 0x0FFF) as i32;
    if data_bytes + padding > 524288 { return false; }
    s.loaded = true;
    s.load_address = addr; s.init_address = init; s.play_address = play;
    s.songs = payload[6]; s.song = payload[7]-1;
    s.data_offset = padding; s.data_bytes = data_bytes;
    s.region = payload[0x7A]; s.expansion = payload[0x7B];
    s.speed_us = read16(payload, 0x6E) as i32;
    if s.speed_us == 0 { s.speed_us = 16639; }
    s.banked = false;
    for i in 8 {
        s.banks[i] = payload[0x70+i];
        if s.banks[i] != 0 { s.banked = true; }
    }
    for i in 524288 { prg[i] = 0; }
    if s.banked {
        for i in data_bytes { prg[padding+i] = payload[128+i]; }
    } else if addr >= 0x8000 {
        if (addr as i32)-0x8000 + data_bytes > 32768 { s.loaded=false; return false; }
        for i in data_bytes { prg[(addr as i32)-0x8000+i] = payload[128+i]; }
    } else {
        // Flat NSF at $6000-$7FFF can still use the 32KiB ROM shadow.
        if (addr as i32)-0x6000 + data_bytes > 40960 { s.loaded=false; return false; }
        for i in data_bytes { prg[(addr as i32)-0x6000+i] = payload[128+i]; }
    }
    s.initialized = false; s.active_call = false;
    s.play_clock = 0; s.play_calls = 0; s.init_calls = 0;
    return true;
}
fn read(s: State&, prg: const u8[:], address: u16, open_bus: u8) -> u8 {
    if address < 0x8000 { return open_bus; }
    if s.banked {
        let slot = ((address-0x8000)/4096) as i32;
        let idx = (s.banks[slot] as i32)*4096 + ((address & 0x0FFF) as i32);
        return if idx < 524288 { prg[idx] } else { open_bus };
    }
    if s.load_address >= 0x8000 { return prg[address-0x8000]; }
    return prg[address-0x6000];
}
fn write(s: State&, address: u16, value: u8) {
    if address >= 0x5FF8 && address <= 0x5FFF && s.banked {
        s.banks[address - 0x5FF8] = value;
    }
}
fn enter_call(s: State&, pc: u16, is_init: bool, ram: u8[2048]&, stack: u8&, a: u8&, x: u8&, y: u8&, cpu_pc: u16&) {
    // A 6502 RTS returns to the address on the stack + 1.
    stack = 0xFB;
    ram[0x01FC] = (RETURN_PC-1) as u8;
    ram[0x01FD] = ((RETURN_PC-1) >> 8) as u8;
    cpu_pc = pc;
    if is_init { a = s.song; x = if (s.region & 1) != 0 && (s.region & 2) == 0 { 1 } else { 0 }; y = 0; }
    s.call_is_init = is_init;
    s.call_cycles = 0;
    s.active_call = true;
}
