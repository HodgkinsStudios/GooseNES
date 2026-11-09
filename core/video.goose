// NES background and sprite renderer in Goose. Background uses 8-dot
// nametable/attribute/CHR fetches, 16-bit shift registers and loopy v/t scroll.
// Sprite evaluation/fetch runs on PPU dots, with secondary OAM and shift units.
// Electrical OAM corner cases and CPU bus microcycle ordering remain future work.
import core.machine;
import core.ppu_memory;
import core.mapper;
namespace video;

let COLORS: u32[64] = [
    0x626262,0x002DAB,0x001DCC,0x1550B9,0x44099F,0x750078,0x8B0013,0x8A2300,
    0x664200,0x345900,0x005F00,0x005A16,0x004E5A,0x000000,0x000000,0x000000,
    0xABABAB,0x0663F2,0x3356FF,0x7540FF,0xB126EA,0xDF1BA9,0xEB2C4B,0xE65B0F,
    0xB88300,0x76A000,0x2BAD00,0x00A735,0x00A39B,0x000000,0x000000,0x000000,
    0xFFFFFF,0x59BBFF,0x849CFF,0xB78AFF,0xF381FF,0xFF78DD,0xFF85A0,0xFFAE67,
    0xFFCF47,0xF3ED4D,0xB4F566,0x75F59A,0x6BF2DF,0x777777,0x000000,0x000000,
    0xFFFFFF,0xB5E7FF,0xC8D8FF,0xE4CEFF,0xF7C8FF,0xFFC8EB,0xFFCFD5,0xFFE0C0,
    0xFFF0B2,0xFAF7B5,0xDEFCBE,0xC6FAD0,0xC5F9F1,0xCCCCCC,0x000000,0x000000,
];

fn enabled(m: machine::State&) -> bool { return (m.ppu_state.mask & 0x18) != 0; }

fn inc_x(m: machine::State&) {
    if (m.ppu_state.v & 0x1F) == 31 { m.ppu_state.v = (m.ppu_state.v & 0xFFE0) ^ 0x0400; }
    else { m.ppu_state.v++; }
}
fn inc_y(m: machine::State&) {
    if (m.ppu_state.v & 0x7000) != 0x7000 { m.ppu_state.v += 0x1000; }
    else {
        m.ppu_state.v &= 0x8FFF;
        let y = (m.ppu_state.v & 0x03E0) >> 5;
        if y == 29 { m.ppu_state.v = (m.ppu_state.v & 0xFC1F) ^ 0x0800; }
        else if y == 31 { m.ppu_state.v &= 0xFC1F; }
        else { m.ppu_state.v += 0x20; }
    }
}
fn copy_x(m: machine::State&) {
    m.ppu_state.v = (m.ppu_state.v & 0xFBE0) | (m.ppu_state.t & 0x041F);
}
fn copy_y(m: machine::State&) {
    m.ppu_state.v = (m.ppu_state.v & 0x841F) | (m.ppu_state.t & 0x7BE0);
}
fn load_shifters(m: machine::State&) {
    let p = m.ppu_state;
    m.ppu_state.bg_pattern_low = (p.bg_pattern_low & 0xFF00) | (p.next_tile_low as u16);
    m.ppu_state.bg_pattern_high = (p.bg_pattern_high & 0xFF00) | (p.next_tile_high as u16);
    m.ppu_state.bg_attr_low = (p.bg_attr_low & 0xFF00) | (if (p.next_tile_attr & 1) != 0 { 0xFF as u16 } else { 0 });
    m.ppu_state.bg_attr_high = (p.bg_attr_high & 0xFF00) | (if (p.next_tile_attr & 2) != 0 { 0xFF as u16 } else { 0 });
}
fn fetch_tile(m: machine::State&, phase: i32) {
    let v = m.ppu_state.v;
    if phase == 0 {
        load_shifters(m);
        mapper::ppu_address(m.mapper_state, 0x2000 | (v & 0x0FFF), m.ppu_state.total_dots+1);
        m.ppu_state.next_tile_id = ppu_memory::read(m, 0x2000 | (v & 0x0FFF));
    } else if phase == 2 {
        let a = 0x23C0 | (v & 0x0C00) | ((v >> 4) & 0x38) | ((v >> 2) & 7);
        mapper::ppu_address(m.mapper_state, a, m.ppu_state.total_dots+1);
        let attr = ppu_memory::read(m, a);
        let shift = (((v >> 4) & 4) | (v & 2)) as u8;
        m.ppu_state.next_tile_attr = (attr >> shift) & 3;
    } else if phase == 4 || phase == 6 {
        let pattern_base: u16 = if (m.ppu_state.ctrl & 0x10) != 0 { 0x1000 } else { 0 };
        let addr = pattern_base + (m.ppu_state.next_tile_id as u16)*16 + ((v >> 12) & 7) +
                   (if phase == 6 { 8 as u16 } else { 0 as u16 });
        mapper::ppu_address(m.mapper_state, addr, m.ppu_state.total_dots+1);
        if phase == 4 { m.ppu_state.next_tile_low = ppu_memory::read(m, addr); }
        else { m.ppu_state.next_tile_high = ppu_memory::read(m, addr); }
    } else if phase == 7 { inc_x(m); }
}

// On the first visible dot, the fetch units prepared on the previous
// scanline become this scanline's 8 sprite shift registers.
fn latch_sprites(m: machine::State&) {
    m.ppu_state.sprite_count = m.ppu_state.next_sprite_count;
    for i in 8 {
        m.ppu_state.sprite_indices[i] = m.ppu_state.next_sprite_indices[i];
        m.ppu_state.sprite_x[i] = m.ppu_state.next_sprite_x[i];
        m.ppu_state.sprite_attr[i] = m.ppu_state.next_sprite_attr[i];
        m.ppu_state.sprite_low[i] = m.ppu_state.next_sprite_low[i];
        m.ppu_state.sprite_high[i] = m.ppu_state.next_sprite_high[i];
    }
}

fn in_range(y: u8, target: i32, height: i32) -> bool {
    // Sprite Y is one scanline above its first visible pixel. NES sprites
    // cannot wrap around the top: $EF-$FF is offscreen, not line zero.
    return target > (y as i32) && target <= (y as i32) + height;
}

// Odd-dot OAM read, even-dot secondary OAM write (or overflow compare).
// A diagonal scan of OAM byte components is used when all eight slots are
// taken; it models the main overflow hardware bug, not all electrical edges.
fn evaluate_dot(m: machine::State&, cycle: i32, target: i32) {
    if cycle == 1 {
        m.ppu_state.eval_n = 0;
        m.ppu_state.eval_m = 0;
        m.ppu_state.eval_count = 0;
        m.ppu_state.eval_done = false;
        m.ppu_state.eval_target = target;
        for i in 8 { m.ppu_state.secondary_indices[i] = 0xFF; }
    }
    if cycle <= 64 {
        if (cycle & 1) == 0 { m.ppu_state.secondary_oam[cycle/2-1] = 0xFF; }
        return;
    }
    if cycle > 256 || m.ppu_state.eval_done { return; }
    let n = m.ppu_state.eval_n;
    let part = m.ppu_state.eval_m;
    if n >= 64 { m.ppu_state.eval_done = true; return; }
    if (cycle & 1) != 0 {
        m.ppu_state.eval_latch = m.oam[n*4+part];
        return;
    }
    let count = m.ppu_state.eval_count;
    let height: i32 = if (m.ppu_state.ctrl & 0x20) != 0 { 16 } else { 8 };
    if count < 8 {
        if part == 0 {
            // Every candidate Y byte is provisionally copied; an
            // out-of-range candidate is overwritten by the next Y.
            m.ppu_state.secondary_oam[count*4] = m.ppu_state.eval_latch;
            if in_range(m.ppu_state.eval_latch, target, height) {
                m.ppu_state.secondary_indices[count] = n as u8;
                m.ppu_state.eval_m = 1;
            } else { m.ppu_state.eval_n++; }
        } else {
            m.ppu_state.secondary_oam[count*4+part] = m.ppu_state.eval_latch;
            if part == 3 {
                m.ppu_state.eval_n++;
                m.ppu_state.eval_m = 0;
                m.ppu_state.eval_count++;
            } else { m.ppu_state.eval_m++; }
        }
    } else {
        let hit = in_range(m.ppu_state.eval_latch, target, height);
        if hit {
            m.ppu_state.status |= 0x20;
            // Continue through the following components, then next sprite.
            if part == 3 { m.ppu_state.eval_n++; m.ppu_state.eval_m = 0; }
            else { m.ppu_state.eval_m++; }
        } else {
            m.ppu_state.eval_n++;
            m.ppu_state.eval_m = (part+1) & 3;
        }
    }
}

fn sprite_pattern_addr(m: machine::State&, slot: i32, target: i32) -> u16 {
    let off = slot*4;
    let y = m.ppu_state.secondary_oam[off];
    let tile = m.ppu_state.secondary_oam[off+1];
    let attr = m.ppu_state.secondary_oam[off+2];
    let height: i32 = if (m.ppu_state.ctrl & 0x20) != 0 { 16 } else { 8 };
    var row = target - (y as i32) - 1;
    if (attr & 0x80) != 0 { row = height-1-row; }
    if height == 16 {
        return ((tile & 1) as u16)*0x1000 + ((tile & 0xFE) as u16)*16 +
               ((row/8) as u16)*16 + ((row & 7) as u16);
    }
    return (if (m.ppu_state.ctrl & 8) != 0 { 0x1000 as u16 } else { 0 as u16 }) +
           (tile as u16)*16 + (row as u16);
}

fn reverse_bits(b: u8) -> u8 {
    var v = b;
    v = ((v & 0x55) << 1) | ((v & 0xAA) >> 1);
    v = ((v & 0x33) << 2) | ((v & 0xCC) >> 2);
    return (v << 4) | (v >> 4);
}

// Dots 257-320: eight 8-dot sprite pattern fetch units. Pattern fetches
// occur at dots 261/263 of each group; OAM attributes were latched from
// secondary OAM, not sampled from live primary OAM in the pixel loop.
fn fetch_sprite_dot(m: machine::State&, cycle: i32, target: i32) {
    let slot = (cycle-257)/8;
    let phase = (cycle-257)&7;
    if cycle == 257 {
        m.ppu_state.next_sprite_count = m.ppu_state.eval_count;
        for i in 8 {
            m.ppu_state.next_sprite_indices[i] = m.ppu_state.secondary_indices[i];
            m.ppu_state.next_sprite_low[i] = 0;
            m.ppu_state.next_sprite_high[i] = 0;
            m.ppu_state.next_sprite_x[i] = m.ppu_state.secondary_oam[i*4+3];
            m.ppu_state.next_sprite_attr[i] = m.ppu_state.secondary_oam[i*4+2];
        }
    }
    // The PPU continues its CHR fetches even for an empty secondary OAM
    // slot; these dummy fetches still drive A12 and clock MMC3 IRQs.
    let occupied = slot < m.ppu_state.next_sprite_count;
    let attr = if occupied { m.ppu_state.next_sprite_attr[slot] } else { 0 };
    let addr = if occupied { sprite_pattern_addr(m, slot, target) } else {
        (if (m.ppu_state.ctrl & 8) != 0 { 0x1000 as u16 } else { 0 as u16 }) + 0x0FF0
    };
    if phase == 4 || phase == 6 {
        let fetch_addr = addr + (if phase == 6 { 8 as u16 } else { 0 as u16 });
        mapper::ppu_address(m.mapper_state, fetch_addr, m.ppu_state.total_dots+1);
        let b = ppu_memory::read(m, fetch_addr);
        if occupied {
            if phase == 4 { m.ppu_state.next_sprite_low[slot] = if (attr & 0x40) != 0 { reverse_bits(b) } else { b }; }
            else { m.ppu_state.next_sprite_high[slot] = if (attr & 0x40) != 0 { reverse_bits(b) } else { b }; }
        }
    }
}

fn pixel(m: machine::State&, x: i32, y: i32) {
    var palette_address: u16 = 0x3F00;
    var bg_opaque = false;
    let bg_enabled = (m.ppu_state.mask & 8) != 0 &&
                     (x >= 8 || (m.ppu_state.mask & 2) != 0);
    if bg_enabled {
        let bit: u16 = (0x8000 as u16) >> m.ppu_state.fine_x;
        let lo: u8 = if (m.ppu_state.bg_pattern_low & bit) != 0 { 1 } else { 0 };
        let hi: u8 = if (m.ppu_state.bg_pattern_high & bit) != 0 { 2 } else { 0 };
        let pattern = lo | hi;
        if pattern != 0 {
            bg_opaque = true;
            let attrlo: u8 = if (m.ppu_state.bg_attr_low & bit) != 0 { 1 } else { 0 };
            let attrhi: u8 = if (m.ppu_state.bg_attr_high & bit) != 0 { 2 } else { 0 };
            palette_address += ((attrlo | attrhi) as u16)*4 + (pattern as u16);
        }
    }
    if (m.ppu_state.mask & 0x10) != 0 &&
       (x >= 8 || (m.ppu_state.mask & 4) != 0) {
        for j in m.ppu_state.sprite_count {
            if m.ppu_state.sprite_x[j] > 0 { continue; }
            let pattern = ((m.ppu_state.sprite_low[j] >> 7) & 1) |
                          ((m.ppu_state.sprite_high[j] >> 6) & 2);
            if pattern == 0 { continue; }
            let attr = m.ppu_state.sprite_attr[j];
            if m.ppu_state.sprite_indices[j] == 0 && bg_opaque && x < 255 &&
               (m.ppu_state.status & 0x40) == 0 &&
               !m.ppu_state.sprite_zero_hit_pending &&
               !m.ppu_state.sprite_zero_hit_pending2 {
                m.ppu_state.sprite_zero_hit_pending = true;
            }
            if !bg_opaque || (attr & 0x20) == 0 {
                palette_address = 0x3F10 + ((attr & 3) as u16)*4 + (pattern as u16);
            }
            break;
        }
    }
    // Sprite counters and shifters clock once per visible pixel dot.
    // They continue clocking when a sprite is masked off in the left 8px.
    for j in m.ppu_state.sprite_count {
        if m.ppu_state.sprite_x[j] > 0 { m.ppu_state.sprite_x[j]--; }
        else {
            m.ppu_state.sprite_low[j] <<= 1;
            m.ppu_state.sprite_high[j] <<= 1;
        }
    }
    var index = ppu_memory::read(m, palette_address) & 0x3F;
    if (m.ppu_state.mask & 1) != 0 { index &= 0x30; }
    let rgb = COLORS[index];
    let offset = (y*256+x)*4;
    m.framebuffer[offset]   = (rgb >> 16) as u8;
    m.framebuffer[offset+1] = (rgb >> 8) as u8;
    m.framebuffer[offset+2] = rgb as u8;
    m.framebuffer[offset+3] = 255;
}

fn dot(m: machine::State&) {
    let scanline = m.ppu_state.scanline;
    let cycle = m.ppu_state.dot;
    // Sprite-zero collision is not immediately CPU-visible; a pair of
    // PPU-dot latches carries the detected overlap into PPUSTATUS.
    if m.ppu_state.sprite_zero_hit_pending2 {
        m.ppu_state.sprite_zero_hit_pending2 = false;
        m.ppu_state.status |= 0x40;
    }
    if m.ppu_state.sprite_zero_hit_pending {
        m.ppu_state.sprite_zero_hit_pending = false;
        m.ppu_state.sprite_zero_hit_pending2 = true;
    }
    if scanline == 241 && cycle == 1 {
        m.ppu_state.status |= 0x80;
        m.ppu_state.frame_ready = true;
        if (m.ppu_state.ctrl & 0x80) != 0 { m.cpu_state.nmi_pending = true; }
    }
    if scanline == 261 && cycle == 1 {
        // Sprite flags clear at the beginning of pre-render; vblank's
        // CPU-visible latch clears on the following PPU dot.
        m.ppu_state.status &= 0x9F;
        m.ppu_state.sprite_zero_hit_pending = false;
        m.ppu_state.sprite_zero_hit_pending2 = false;
    }
    if scanline == 261 && cycle == 2 {
        m.ppu_state.status &= 0x7F;
    }
    let visible = scanline >= 0 && scanline < 240;
    let prerender = scanline == 261;
    if visible && cycle == 1 { latch_sprites(m); }
    if visible && cycle >= 1 && cycle <= 256 { pixel(m, cycle-1, scanline); }
    if enabled(m) && visible && cycle == 0 {
        // On visible scanline dot 0 the background pattern-address mux
        // drives the external PPU bus before the dot-1 nametable fetch.
        // For BG pattern table $1000 this shortens the A12-low interval
        // spanning dots 337-5, preventing an erroneous second MMC3 clock.
        let bgbase: u16 = if (m.ppu_state.ctrl & 0x10) != 0 { 0x1000 } else { 0 };
        mapper::ppu_address(m.mapper_state, bgbase +
            (m.ppu_state.next_tile_id as u16)*16 + ((m.ppu_state.v >> 12)&7),
            m.ppu_state.total_dots+1);
    }
    if enabled(m) && (visible || prerender) {
        // At dot 257 the PPU's sprite fetch phase resets OAMADDR to zero.
        // Games can observe this via $2004 after rendering is disabled;
        // omitting it leaves a stale address after an earlier OAMDATA write.
        if cycle == 257 { m.ppu_state.oam_addr = 0; }
        let target = if prerender { 0 } else { scanline+1 };
        // The pre-render line fetches background but does NOT evaluate sprites.
        // Hardware leaves scanline 0 sprite-free (NESdev PPU sprite evaluation).
        if visible && cycle >= 1 && cycle <= 256 { evaluate_dot(m, cycle, target); }
        if prerender && cycle == 257 { m.ppu_state.next_sprite_count = 0; }
        // Pre-render performs the same eight dummy sprite pattern fetches
        // as visible lines. MMC3 sees A12 on this line too (241 IRQ clocks).
        if (visible || prerender) && cycle >= 257 && cycle <= 320 { fetch_sprite_dot(m, cycle, target); }

        if (cycle >= 1 && cycle <= 256) || (cycle >= 321 && cycle <= 336) {
            m.ppu_state.bg_pattern_low <<= 1;
            m.ppu_state.bg_pattern_high <<= 1;
            m.ppu_state.bg_attr_low <<= 1;
            m.ppu_state.bg_attr_high <<= 1;
            fetch_tile(m, (cycle-1) & 7);
        }
        if cycle == 256 { inc_y(m); }
        if cycle == 257 { load_shifters(m); copy_x(m); }
        if prerender && cycle >= 280 && cycle <= 304 { copy_y(m); }
        if cycle == 338 || cycle == 340 {
            mapper::ppu_address(m.mapper_state, 0x2000 | (m.ppu_state.v & 0x0FFF), m.ppu_state.total_dots+1);
            m.ppu_state.next_tile_id = ppu_memory::read(m, 0x2000 | (m.ppu_state.v & 0x0FFF));
        }
    }
}
