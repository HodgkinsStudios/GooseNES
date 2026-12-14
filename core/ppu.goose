namespace ppu;

// RP2C02 PPU state, with per-dot secondary OAM evaluation and sprite
// fetch/output units. This models scanline pipeline phases, but not every
// transistor-level OAMDATA read or all OAM corruption edge cases.
struct State {
    ctrl: u8 = 0,
    mask: u8 = 0,
    // CPU $2001 writes cross a PPU-dot synchronization pipeline.
    mask_pending: u8 = 0,
    mask_delay: i32 = 0,
    // A rendering disable captures an OAM2 row. Corruption is deferred
    // until the first active rendering dot, not the CPU register write.
    oam_corruption_pending: bool = false,
    oam_corruption_seed: u8 = 0,
    status: u8 = 0,
    open_bus: u8 = 0,
    // Decaying per-bit external PPU IO latch (expiration measured in PPU dots).
    open_bus_expiry: u64[8] = [0; 8],
    total_dots: u64 = 0,
    data_buffer: u8 = 0,
    // PPU /RD remains asserted for adjacent CPU reads of $2007.
    // The second CPU cycle may sample the same port pulse.
    ppudata_last_read_dot: u64 = 0,
    ppudata_last_read_value: u8 = 0,
    ppudata_last_read_valid: bool = false,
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
    // Lower eight PPU-address lines retained by the external octal latch.
    bg_nt_low_latch: u8 = 0,
    // External PPU memory bus: latched address on ALE, data sampled later.
    bg_pending_addr: u16 = 0,
    bg_pending_valid: bool = false,
    bg_pending_kind: u8 = 0,
    // External multiplexed PPU bus and the PPUDATA read-state pulse.
    external_bus_data: u8 = 0,
    port_read_delay: i32 = 0,
    port_read_collision: bool = false,
    // A PPUDATA read updates the internal buffer on the later READ pulse,
    // when the external bus may already be serving the renderer.
    port_read_buffer_pending: bool = false,
    port_read_buffer_address: u16 = 0,
    port_read_increment_pending: bool = false,
    // ALE low-address setup is one dot before sprite dummy NT read.
    sprite_dummy_nt_address: u16 = 0,
    next_tile_attr: u8 = 0,
    next_tile_low: u8 = 0,
    next_tile_high: u8 = 0,
    bg_pattern_low: u16 = 0,
    bg_pattern_high: u16 = 0,
    bg_attr_low: u16 = 0,
    bg_attr_high: u16 = 0,
    frame_ready: bool = false,
    sprite_first_pixel_early: bool = false,
    // Secondary OAM is cleared on dots 1-64, filled on 65-256,
    // and consumed in the 257-320 pattern fetch phase.
    secondary_oam: u8[32] = [0xFF; 32],
    secondary_indices: u8[8] = [0xFF; 8],
    secondary_eval_16: bool[8] = [false; 8],
    eval_n: i32 = 0,
    eval_m: i32 = 0,
    eval_start_offset: i32 = 0,
    eval_count: i32 = 0,
    eval_target: i32 = 0,
    eval_latch: u8 = 0,
    eval_done: bool = false,
    eval_ninth_confirmed: bool = false,
    eval_ninth_tail: i32 = 0,
    eval_primary_wrapped: bool = false,
    sprite_count: i32 = 0,
    sprite_indices: u8[8] = [0xFF; 8],
    sprite_x: u8[8] = [0; 8],
    // Dot 339 controls whether the X counter is armed. A missed strobe
    // can preserve the shifter phase even when the next X latch is nonzero.
    sprite_counter_held: bool[8] = [false; 8],
    next_sprite_counter_held: bool[8] = [false; 8],
    sprite_fetch_interrupted: bool = false,
    sprite_fetch_oam2_addr: u8 = 0,
    sprite_oam2_overflowed: bool = false,
    sprite_fetch_initialized: bool = false,
    render_enable_history: u8 = 0,
    rendered_at_255: bool = false,
    sprite_attr: u8[8] = [0; 8],
    sprite_low: u8[8] = [0; 8],
    sprite_high: u8[8] = [0; 8],
    // CPU-visible sprite-zero flag is delayed by the PPU pixel pipeline.
    sprite_zero_hit_pending: bool = false,
    sprite_zero_hit_pending2: bool = false,
    sprite_overflow_delay: i32 = 0,
    next_sprite_count: i32 = 0,
    next_sprite_indices: u8[8] = [0xFF; 8],
    next_sprite_x: u8[8] = [0; 8],
    next_sprite_attr: u8[8] = [0; 8],
    next_sprite_low: u8[8] = [0; 8],
    next_sprite_high: u8[8] = [0; 8],
}

fn reset(s: State&) {
    s.ctrl = 0; s.mask = 0; s.mask_pending = 0; s.mask_delay = 0; s.oam_corruption_pending = false; s.oam_corruption_seed = 0; s.status = 0;
    s.open_bus = 0; s.data_buffer = 0; s.total_dots = 0;
    s.ppudata_last_read_dot = 0; s.ppudata_last_read_value = 0; s.ppudata_last_read_valid = false;
    for i in 8 { s.open_bus_expiry[i] = 0; }
    s.oam_addr = 0; s.fine_x = 0; s.v = 0; s.t = 0;
    s.write_toggle = false;
    s.scanline = 261; s.dot = 0; s.odd_frame = false;
    s.frame_count = 0;
    s.next_tile_id = 0; s.bg_nt_low_latch = 0;
    s.bg_pending_addr = 0; s.bg_pending_valid = false; s.bg_pending_kind = 0;
    s.external_bus_data = 0; s.port_read_delay = 0; s.port_read_collision = false; s.port_read_buffer_pending = false; s.port_read_buffer_address = 0; s.port_read_increment_pending = false; s.sprite_dummy_nt_address = 0; s.next_tile_attr = 0;
    s.next_tile_low = 0; s.next_tile_high = 0;
    s.bg_pattern_low = 0; s.bg_pattern_high = 0;
    s.bg_attr_low = 0; s.bg_attr_high = 0;
    s.frame_ready = false; s.sprite_first_pixel_early = false;
    s.eval_n = 0; s.eval_m = 0; s.eval_start_offset = 0; s.eval_count = 0;
    s.eval_target = 0; s.eval_latch = 0; s.eval_done = false; s.eval_ninth_confirmed = false; s.eval_ninth_tail = 0; s.eval_primary_wrapped = false;
    s.sprite_count = 0; s.next_sprite_count = 0;
    s.sprite_zero_hit_pending = false; s.sprite_zero_hit_pending2 = false; s.sprite_overflow_delay = 0;
    s.sprite_fetch_interrupted = false; s.sprite_fetch_oam2_addr = 0; s.sprite_oam2_overflowed = false; s.sprite_fetch_initialized = false; s.render_enable_history = 0; s.rendered_at_255 = false;
    for i in 32 { s.secondary_oam[i] = 0xFF; }
    for i in 8 {
        s.secondary_indices[i] = 0xFF; s.secondary_eval_16[i] = false;
        s.sprite_indices[i] = 0xFF;
        s.next_sprite_indices[i] = 0xFF;
        s.sprite_x[i] = 0; s.sprite_attr[i] = 0;
        s.sprite_counter_held[i] = false;
        s.next_sprite_counter_held[i] = false;
        s.sprite_low[i] = 0; s.sprite_high[i] = 0;
        s.next_sprite_x[i] = 0; s.next_sprite_attr[i] = 0;
        s.next_sprite_low[i] = 0; s.next_sprite_high[i] = 0;
    }
}
