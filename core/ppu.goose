namespace ppu;

// RP2C02 PPU state, with per-dot secondary OAM evaluation and sprite
// fetch/output units. This models scanline pipeline phases, but not every
// transistor-level OAMDATA read or all OAM corruption edge cases.
struct State {
    ctrl: u8 = 0,
    mask: u8 = 0,
    status: u8 = 0,
    open_bus: u8 = 0,
    // Decaying per-bit external PPU IO latch (expiration measured in PPU dots).
    open_bus_expiry: u64[8] = [0; 8],
    total_dots: u64 = 0,
    data_buffer: u8 = 0,
    oam_addr: u8 = 0,
    fine_x: u8 = 0,
    v: u16 = 0,
    t: u16 = 0,
    write_toggle: bool = false,
    scanline: i32 = 261,
    dot: i32 = 0,
    odd_frame: bool = false,
    frame_count: u64 = 0,
    next_tile_id: u8 = 0,
    next_tile_attr: u8 = 0,
    next_tile_low: u8 = 0,
    next_tile_high: u8 = 0,
    bg_pattern_low: u16 = 0,
    bg_pattern_high: u16 = 0,
    bg_attr_low: u16 = 0,
    bg_attr_high: u16 = 0,
    frame_ready: bool = false,
    // Secondary OAM is cleared on dots 1-64, filled on 65-256,
    // and consumed in the 257-320 pattern fetch phase.
    secondary_oam: u8[32] = [0xFF; 32],
    secondary_indices: u8[8] = [0xFF; 8],
    eval_n: i32 = 0,
    eval_m: i32 = 0,
    eval_count: i32 = 0,
    eval_target: i32 = 0,
    eval_latch: u8 = 0,
    eval_done: bool = false,
    sprite_count: i32 = 0,
    sprite_indices: u8[8] = [0xFF; 8],
    sprite_x: u8[8] = [0; 8],
    sprite_attr: u8[8] = [0; 8],
    sprite_low: u8[8] = [0; 8],
    sprite_high: u8[8] = [0; 8],
    // CPU-visible sprite-zero flag is delayed by the PPU pixel pipeline.
    sprite_zero_hit_pending: bool = false,
    sprite_zero_hit_pending2: bool = false,
    next_sprite_count: i32 = 0,
    next_sprite_indices: u8[8] = [0xFF; 8],
    next_sprite_x: u8[8] = [0; 8],
    next_sprite_attr: u8[8] = [0; 8],
    next_sprite_low: u8[8] = [0; 8],
    next_sprite_high: u8[8] = [0; 8],
}

fn reset(s: State&) {
    s.ctrl = 0; s.mask = 0; s.status = 0;
    s.open_bus = 0; s.data_buffer = 0; s.total_dots = 0;
    for i in 8 { s.open_bus_expiry[i] = 0; }
    s.oam_addr = 0; s.fine_x = 0; s.v = 0; s.t = 0;
    s.write_toggle = false;
    s.scanline = 261; s.dot = 0; s.odd_frame = false;
    s.frame_count = 0;
    s.next_tile_id = 0; s.next_tile_attr = 0;
    s.next_tile_low = 0; s.next_tile_high = 0;
    s.bg_pattern_low = 0; s.bg_pattern_high = 0;
    s.bg_attr_low = 0; s.bg_attr_high = 0;
    s.frame_ready = false;
    s.eval_n = 0; s.eval_m = 0; s.eval_count = 0;
    s.eval_target = 0; s.eval_latch = 0; s.eval_done = false;
    s.sprite_count = 0; s.next_sprite_count = 0;
    s.sprite_zero_hit_pending = false; s.sprite_zero_hit_pending2 = false;
    for i in 32 { s.secondary_oam[i] = 0xFF; }
    for i in 8 {
        s.secondary_indices[i] = 0xFF;
        s.sprite_indices[i] = 0xFF;
        s.next_sprite_indices[i] = 0xFF;
        s.sprite_x[i] = 0; s.sprite_attr[i] = 0;
        s.sprite_low[i] = 0; s.sprite_high[i] = 0;
        s.next_sprite_x[i] = 0; s.next_sprite_attr[i] = 0;
        s.next_sprite_low[i] = 0; s.next_sprite_high[i] = 0;
    }
}
