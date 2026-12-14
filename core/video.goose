// NES background and sprite renderer in Goose. Background uses 8-dot
// nametable/attribute/CHR fetches, 16-bit shift registers and loopy v/t scroll.
// Sprite evaluation/fetch runs on PPU dots, with secondary OAM and shift units.
// Electrical OAM corner cases and CPU bus microcycle ordering remain future work.
import core.machine;
import core.ppu_memory;
import core.mapper;
namespace video;

// Balanced NES Classic RGB palette (commonly used 2C02 composite-inspired
// approximation). Previous palette was notably pale in rows 2/3.
// RGB conversion is presentation-only: palette indices, PPU status, fetching,
// timing, APU and CPU bus state are unaffected.
let COLORS: u32[64] = [
    0x666666,0x002A88,0x1412A7,0x3B00A4,0x5C007E,0x6E0040,0x6C0600,0x561D00,
    0x333500,0x0B4800,0x005200,0x004F08,0x00404D,0x000000,0x000000,0x000000,
    0xADADAD,0x155FD9,0x4240FF,0x7527FE,0xA01ACC,0xB71E7B,0xB53120,0x994E00,
    0x6B6D00,0x388700,0x0C9300,0x008F32,0x007C8D,0x000000,0x000000,0x000000,
    0xFFEEFF,0x64B0FF,0x9290FF,0xC676FF,0xF36AFF,0xFE6ECC,0xFE8170,0xEA9E22,
    0xBCC900,0x8DDE00,0x5DEB28,0x3DEB7B,0x4CDBD5,0x525252,0x000000,0x000000,
    0xFFEEFF,0xC0DFFF,0xD3D2FF,0xE8C8FF,0xFBC2FF,0xFEC4EA,0xFECCC5,0xF7D8A5,
    0xE4E594,0xCFEF96,0xBDF4AB,0xB3F3CC,0xB5EBF2,0xB8B8B8,0x000000,0x000000,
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
    // Avoid copying the complete dot-scheduled PPU state once per tile;
    // only the five scalar shifter/latch inputs are needed here.
    m.ppu_state.bg_pattern_low = (m.ppu_state.bg_pattern_low & 0xFF00) | (m.ppu_state.next_tile_low as u16);
    m.ppu_state.bg_pattern_high = (m.ppu_state.bg_pattern_high & 0xFF00) | (m.ppu_state.next_tile_high as u16);
    m.ppu_state.bg_attr_low = (m.ppu_state.bg_attr_low & 0xFF00) | (if (m.ppu_state.next_tile_attr & 1) != 0 { 0xFF as u16 } else { 0 });
    m.ppu_state.bg_attr_high = (m.ppu_state.bg_attr_high & 0xFF00) | (if (m.ppu_state.next_tile_attr & 2) != 0 { 0xFF as u16 } else { 0 });
}
fn fetch_tile(m: machine::State&, phase: i32) {
    let v = m.ppu_state.v;
    // RP2C02 background fetch is a two-dot operation. On odd dots the
    // external latch receives the address; on even dots the data returns.
    if (phase & 1) == 0 {
        var addr: u16 = 0;
        if phase == 0 {
            addr = 0x2000 | (v & 0x0F00) | (m.ppu_state.bg_nt_low_latch as u16);
        } else if phase == 2 {
            addr = 0x23C0 | (v & 0x0C00) | ((v >> 4) & 0x38) | ((v >> 2) & 7);
        } else {
            let base: u16 = if (m.ppu_state.ctrl & 0x10) != 0 { 0x1000 } else { 0 };
            addr = base + (m.ppu_state.next_tile_id as u16)*16 + ((v >> 12) & 7) +
                (if phase == 6 { 8 as u16 } else { 0 as u16 });
        }
        // When a PPUDATA READ and the regular ALE strobe overlap, the
        // external octal latch can receive the previous data-bus value
        // rather than the new low address byte (ALE/READ feedback).
        if m.ppu_state.port_read_collision {
            addr = (addr & 0xFF00) | (m.ppu_state.external_bus_data as u16);
        }
        m.ppu_state.bg_pending_addr = addr;
        m.ppu_state.bg_pending_kind = (phase/2) as u8;
        m.ppu_state.bg_pending_valid = true;
        if m.mapper_state.id == 4 || m.mapper_state.mmc1_snrom {
            mapper::ppu_address(m.mapper_state, addr, m.ppu_state.total_dots+1);
        }
        if phase == 0 { load_shifters(m); }
    } else if m.ppu_state.bg_pending_valid {
        let addr = m.ppu_state.bg_pending_addr;
        let kind = m.ppu_state.bg_pending_kind;
        if kind == 0 {
            // Upper address bits may change while the lower octal latch holds.
            let hybrid_addr: u16 = (addr & 0x00FF) | (v & 0x0F00) | 0x2000;
            let data = ppu_memory::read(m, hybrid_addr);
            m.ppu_state.next_tile_id = data;
            m.ppu_state.external_bus_data = data;
        } else if kind == 1 {
            let attr = ppu_memory::read(m, addr);
            m.ppu_state.external_bus_data = attr;
            let shift = (((v >> 4) & 4) | (v & 2)) as u8;
            m.ppu_state.next_tile_attr = (attr >> shift) & 3;
        } else if kind == 2 {
            let data = ppu_memory::read_bg(m, addr);
            m.ppu_state.next_tile_low = data;
            m.ppu_state.external_bus_data = data;
        } else {
            let data = ppu_memory::read_bg(m, addr);
            m.ppu_state.next_tile_high = data;
            m.ppu_state.external_bus_data = data;
            inc_x(m);
            m.ppu_state.bg_nt_low_latch = m.ppu_state.v as u8;
        }
        m.ppu_state.bg_pending_valid = false;
    }
}

// On the first visible dot, the fetch units prepared on the previous
// scanline become this scanline's 8 sprite shift registers.
fn latch_sprites(m: machine::State&) {
    m.ppu_state.sprite_count = m.ppu_state.next_sprite_count;
    for i in 8 {
        m.ppu_state.sprite_indices[i] = m.ppu_state.next_sprite_indices[i];
        m.ppu_state.sprite_x[i] = m.ppu_state.next_sprite_x[i];
        m.ppu_state.sprite_counter_held[i] = m.ppu_state.next_sprite_counter_held[i];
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
        m.ppu_state.eval_count = 0;
        m.ppu_state.eval_done = false;
        m.ppu_state.eval_ninth_confirmed = false;
        m.ppu_state.eval_ninth_tail = 0;
        m.ppu_state.eval_primary_wrapped = false;
        m.ppu_state.eval_target = target;
        for i in 8 { m.ppu_state.secondary_indices[i] = 0xFF; }
    }
    if cycle <= 64 {
        if (cycle & 1) == 0 { m.ppu_state.secondary_oam[cycle/2-1] = 0xFF; }
        return;
    }
    if cycle == 65 {
        // CPU writes to $2003 during secondary-OAM clearing still affect
        // which primary OAM byte appears at the first evaluation read.
        m.ppu_state.eval_n = (m.ppu_state.oam_addr >> 2) as i32;
        m.ppu_state.eval_start_offset = (m.ppu_state.oam_addr & 3) as i32;
        m.ppu_state.eval_m = 0;
    }
    if cycle > 256 || m.ppu_state.eval_done { return; }
    // Primary OAM's byte address wraps at $FF instead of leaving the last
    // fetched value permanently on the bus. Subsequent reads traverse the
    // first sprite's individual bytes until sprite evaluation ends.
    if m.ppu_state.eval_n >= 64 {
        if !m.ppu_state.eval_ninth_confirmed {
            m.ppu_state.eval_done = true;
            return;
        }
        m.ppu_state.eval_n = 0;
        m.ppu_state.eval_m = 0;
        m.ppu_state.eval_primary_wrapped = true;
    }
    let n = m.ppu_state.eval_n;
    let part = m.ppu_state.eval_m;
    if (cycle & 1) != 0 {
        let address = (n*4 + m.ppu_state.eval_start_offset + part) & 255;
        let sample = m.oam[address];
        m.ppu_state.eval_latch = if (address & 3) == 2 { sample & 0xE3 } else { sample };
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
                m.ppu_state.secondary_eval_16[count] = height == 16;
                m.ppu_state.secondary_indices[count] = if cycle == 66 { 0 } else { 0xFF };
                m.ppu_state.eval_m = 1;
            } else { m.ppu_state.eval_n++; m.ppu_state.eval_start_offset = 0; }
        } else {
            m.ppu_state.secondary_oam[count*4+part] = m.ppu_state.eval_latch;
            if part == 3 {
                m.ppu_state.eval_n++;
                if !in_range(m.ppu_state.eval_latch, target, height) { m.ppu_state.eval_start_offset = 0; }
                m.ppu_state.eval_m = 0;
                m.ppu_state.eval_count++;
                if m.ppu_state.eval_count == 8 { m.ppu_state.sprite_oam2_overflowed = true; }
            } else { m.ppu_state.eval_m++; }
        }
    } else {
        let hit = in_range(m.ppu_state.eval_latch, target, height);
        if m.ppu_state.eval_primary_wrapped {
            // After eight-bit OAM address wrap, evaluation returns to
            // sprite-Y stride (byte addresses $00, $04, $08, ...).
            m.ppu_state.eval_n++;
            m.ppu_state.eval_m = 0;
        } else if m.ppu_state.eval_ninth_confirmed {
            m.ppu_state.eval_n++;
            m.ppu_state.eval_m = 0;
        } else if m.ppu_state.eval_ninth_tail > 0 {
            m.ppu_state.eval_ninth_tail--;
            if m.ppu_state.eval_ninth_tail == 0 {
                m.ppu_state.eval_ninth_confirmed = true;
                m.ppu_state.eval_m = 0;
            } else { m.ppu_state.eval_m++; }
        } else if hit {
            // The ninth-sprite match still completes the three following
            // component reads before restarting the sprite-Y stride.
            // The ninth sprite's match passes through the PPU overflow latch.
            m.ppu_state.sprite_overflow_delay = 1;
            m.ppu_state.eval_ninth_tail = 3;
            if part == 3 { m.ppu_state.eval_n++; m.ppu_state.eval_m = 0; }
            else { m.ppu_state.eval_m++; }
        } else {
            m.ppu_state.eval_n++;
            m.ppu_state.eval_m = (part+1) & 3;
        }
    }
}

fn sprite_pattern_addr(m: machine::State&, slot: i32, target: i32) -> u16 {
    let off = if m.ppu_state.sprite_oam2_overflowed { 0 } else { slot*4 };
    let y = m.ppu_state.secondary_oam[off];
    let tile = m.ppu_state.secondary_oam[if m.ppu_state.sprite_oam2_overflowed { 0 } else { off+1 }];
    let attr = m.ppu_state.secondary_oam[if m.ppu_state.sprite_oam2_overflowed { 0 } else { off+2 }];
    let height: i32 = if (m.ppu_state.ctrl & 0x20) != 0 { 16 } else { 8 };
    var row = target - (y as i32) - 1;
    if (attr & 0x80) != 0 { row = height-1-row; }
    if height == 16 {
        return ((tile & 1) as u16)*0x1000 + ((tile & 0xFE) as u16)*16 +
               ((row/8) as u16)*16 + ((row & 7) as u16);
    }
    return (if (m.ppu_state.ctrl & 8) != 0 { 0x1000 as u16 } else { 0 as u16 }) +
           (tile as u16)*16 +
           (if m.ppu_state.secondary_eval_16[slot] { (row & 7) as u16 }
            else { row as u16 });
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
    if !m.ppu_state.sprite_fetch_initialized {
        m.ppu_state.sprite_fetch_initialized = true;
        m.ppu_state.next_sprite_count = if m.ppu_state.sprite_oam2_overflowed { 8 } else { m.ppu_state.eval_count };
        for i in 8 {
            m.ppu_state.next_sprite_indices[i] = m.ppu_state.secondary_indices[i];
            m.ppu_state.next_sprite_low[i] = 0;
            m.ppu_state.next_sprite_high[i] = 0;
            let off = if m.ppu_state.sprite_oam2_overflowed { 0 } else { i*4 };
            m.ppu_state.next_sprite_x[i] = m.ppu_state.secondary_oam[if m.ppu_state.sprite_oam2_overflowed { 0 } else { off+3 }];
            m.ppu_state.next_sprite_attr[i] = m.ppu_state.secondary_oam[if m.ppu_state.sprite_oam2_overflowed { 0 } else { off+2 }];
        }
    }
    // The PPU continues its CHR fetches even for an empty secondary OAM
    // slot; these dummy fetches still drive A12 and clock MMC3 IRQs.
    let occupied = slot < m.ppu_state.next_sprite_count;
    let attr = if occupied { m.ppu_state.next_sprite_attr[slot] } else { 0 };
    let addr = if occupied { sprite_pattern_addr(m, slot, target) } else {
        (if (m.ppu_state.ctrl & 8) != 0 { 0x1000 as u16 } else { 0 as u16 }) + 0x0FF0
    };
    if phase == 0 || phase == 2 {
        // The dummy nametable fetch selects its address on the ALE dot,
        // before the dot-257 horizontal-v copy can replace the coarse X.
        var nt_addr: u16 = 0x2000 | (m.ppu_state.v & 0x0FFF);
        if m.ppu_state.port_read_collision {
            nt_addr = (nt_addr & 0xFF00) | (m.ppu_state.external_bus_data as u16);
        }
        if slot == 0 && phase == 0 && m.ppu_state.port_read_buffer_pending {
            nt_addr = (nt_addr & 0xFF00) | (m.ppu_state.bg_nt_low_latch as u16);
        }
        m.ppu_state.sprite_dummy_nt_address = nt_addr;
    }
    if phase == 1 || phase == 3 {
        var external_address = m.ppu_state.sprite_dummy_nt_address;
        // A pending PPUDATA increment can overlap the sprite dummy read
        // after its ALE low-byte setup: both masters share the low bus.
        if slot == 0 && phase == 1 && m.ppu_state.port_read_buffer_pending &&
           m.ppu_state.port_read_delay == 1 {
            external_address = (external_address & 0xFF00) |
                               (((external_address + 1) & 0xFF) as u16);
        }
        m.ppu_state.external_bus_data = ppu_memory::read(m, external_address);
    }
    if phase == 4 || phase == 6 {
        let fetch_addr = addr + (if phase == 6 { 8 as u16 } else { 0 as u16 });
        if m.mapper_state.id == 4 || m.mapper_state.mmc1_snrom {
            mapper::ppu_address(m.mapper_state, fetch_addr, m.ppu_state.total_dots+1);
        }
        let b = ppu_memory::read_sprite(m, fetch_addr);
        m.ppu_state.external_bus_data = b;
        if occupied {
            if phase == 4 { m.ppu_state.next_sprite_low[slot] = if (attr & 0x40) != 0 { reverse_bits(b) } else { b }; }
            else { m.ppu_state.next_sprite_high[slot] = if (attr & 0x40) != 0 { reverse_bits(b) } else { b }; }
        }
    }
}

fn pixel(m: machine::State&, x: i32, y: i32) {
    let sprite_early = x == 0 && y == 0 && m.ppu_state.sprite_first_pixel_early;
    var palette_address: u16 = 0x3F00;
    var bg_opaque = false;
    let bg_enabled = (m.ppu_state.mask & 8) != 0 &&
                     (x >= 8 || (m.ppu_state.mask & 2) != 0);
    if bg_enabled {
        // The current pixel mux samples the already-prefetched background
        // pipeline one dot ahead of the point where the low-byte shifters
        // advance below. This bit position aligns opaque/transparent pixels
        // with sprites without altering MMC3-visible PPU fetch timing.
        let bit: u16 = (0x4000 as u16) >> m.ppu_state.fine_x;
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
            if m.ppu_state.sprite_x[j] > 0 &&
               !m.ppu_state.sprite_counter_held[j] && !sprite_early { continue; }
            let pattern = ((m.ppu_state.sprite_low[j] >> 7) & 1) |
                          ((m.ppu_state.sprite_high[j] >> 6) & 2);
            if pattern == 0 { continue; }
            let attr = m.ppu_state.sprite_attr[j];
            if m.ppu_state.sprite_indices[j] == 0 && bg_opaque &&
               !(y == 0 && m.oam[0] >= 239) && x < 255 &&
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
        let ready = m.ppu_state.sprite_x[j] == 0;
        if !ready && !m.ppu_state.sprite_counter_held[j] { m.ppu_state.sprite_x[j]--; }
        if (ready || m.ppu_state.sprite_counter_held[j] || sprite_early) && enabled(m) {
            // During forced blanking the sprite X countdown continues,
            // but the serializer itself is gated. Restoring rendering
            // can expose the unconsumed sprite pattern bits.
            m.ppu_state.sprite_low[j] <<= 1;
            m.ppu_state.sprite_high[j] <<= 1;
        }
    }
    if sprite_early { m.ppu_state.sprite_first_pixel_early = false; }
    // Hot path: palette addresses only access the PPU's local 32-byte RAM.
    // Inline exactly the palette mirror logic from ppu_memory::read_internal;
    // that function has no bus/mapper side effect for $3F00-$3FFF. This
    // avoids its general CHR/nametable/mapper branches for every pixel.
    // During forced blank the PPU drives the backdrop palette address
    // directly from the v register when it points at $3F00-$3FFF.
    // Raster programs intentionally use this to display individual
    // palette entries without rendering sprites or background tiles.
    if !enabled(m) && (m.ppu_state.v & 0x3F00) == 0x3F00 {
        palette_address = 0x3F00 | (m.ppu_state.v & 0x001F);
    }
    var palette_index = (palette_address - 0x3F00) & 31;
    if (palette_index & 0x13) == 0x10 { palette_index &= 0x0F; }
    var index = m.palette_ram[palette_index] & 0x3F;
    if (m.ppu_state.mask & 1) != 0 { index &= 0x30; }
    // PPUMASK bits 5-7 emphasize a color by attenuating the other two
    // channels. This inexpensive RGB approximation supplies distinct
    // display colors; it does not alter PPU palette RAM, pixel priorities,
    // or the CPU/PPU scheduler. Accurate NTSC analog phase decoding is
    // outside the fixed-RGB renderer and remains future work.
    var rgb = COLORS[index];
    let emphasis = (m.ppu_state.mask >> 5) & 7;
    if emphasis != 0 {
        var r: u32 = (rgb >> 16) & 255;
        var g: u32 = (rgb >> 8) & 255;
        var b: u32 = rgb & 255;
        if (emphasis & 2) != 0 { r = r*3/4; b = b*3/4; }
        if (emphasis & 1) != 0 { g = g*3/4; b = b*3/4; }
        if (emphasis & 4) != 0 { r = r*3/4; g = g*3/4; }
        rgb = (r << 16) | (g << 8) | b;
    }
    let offset = (y*256+x)*4;
    m.framebuffer[offset]   = (rgb >> 16) as u8;
    m.framebuffer[offset+1] = (rgb >> 8) as u8;
    m.framebuffer[offset+2] = rgb as u8;
    m.framebuffer[offset+3] = 255;
}

// The RP2C02 stores the secondary OAM address when rendering is disabled.
// On the next *rendering* cycle it copies primary OAM row zero to that row.
// Delaying the copy is important: OAM reads during forced blank must still
// return the old primary memory, and enabling only during VBlank does nothing.
fn capture_oam_corruption_seed(m: machine::State&, cycle: i32) {
    var seed: i32 = 0;
    if cycle <= 64 { seed = cycle / 2; }
    else if cycle <= 256 { seed = (m.ppu_state.eval_count * 4 + m.ppu_state.eval_m + 3) & 31; }
    else if cycle <= 320 { seed = m.ppu_state.sprite_fetch_oam2_addr as i32; }
    m.ppu_state.oam_corruption_seed = (seed & 31) as u8;
    m.ppu_state.oam_corruption_pending = true;
}
fn commit_oam_corruption(m: machine::State&) {
    let row = m.ppu_state.oam_corruption_seed as i32;
    if row != 0 {
        for byte in 8 { m.oam[row*8 + byte] = m.oam[byte]; }
        m.ppu_state.secondary_oam[row] = m.ppu_state.secondary_oam[0];
    }
    m.ppu_state.oam_corruption_pending = false;
}

fn dot(m: machine::State&) {
    if m.ppu_state.sprite_overflow_delay > 0 {
        m.ppu_state.sprite_overflow_delay--;
        if m.ppu_state.sprite_overflow_delay == 0 { m.ppu_state.status |= 0x20; }
    }

    let scanline = m.ppu_state.scanline;
    let cycle = m.ppu_state.dot;
    let render_enabled = enabled(m);
    if (scanline < 240 || scanline == 261) {
        // Pre-render dot zero follows a VBlank dot, not an OAM rendering
        // cycle. An enable-to-disable transition spanning that boundary
        // cannot seed a primary-OAM corruption event.
        if (m.ppu_state.render_enable_history & 1) != 0 && !render_enabled &&
           !(scanline == 261 && cycle == 0) {
            capture_oam_corruption_seed(m, cycle);
        } else if render_enabled && m.ppu_state.oam_corruption_pending {
            commit_oam_corruption(m);
        }
    }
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
        if (m.ppu_state.ctrl & 0x80) != 0 {
            if !m.cpu_state.nmi_pending { m.nmi_sync_delay = 2; }
            m.cpu_state.nmi_pending = true;
        }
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
    // MMC5's scanline IRQ pipeline is irrelevant to the other mappers.
    // Avoid an out-of-line call on every PPU dot for their hot paths.
    if m.mapper_state.id == 5 {
        mapper::mmc5_render_tick(m.mapper_state, scanline, cycle, render_enabled);
    }
    let prerender = scanline == 261;
    // OAM2 evaluation/control signals traverse a short PPU-dot pipeline.
    // Keep their phase separate from the live background/pixel enable.
    let oam_phase_enabled = (m.ppu_state.render_enable_history & 0x10) != 0;
    // If a sprite-pattern fetch is interrupted after the previous line's
    // live shifters have entered output mode, keep their remaining bits.
    // An aborted fetch must not replace valid serial data with empty
    // next-line latches; this applies to any of the eight sprite slots.
    var stale_shifter_active = false;
    if m.ppu_state.sprite_fetch_interrupted {
        for j in m.ppu_state.sprite_count {
            if m.ppu_state.sprite_x[j] == 0 &&
               (m.ppu_state.sprite_low[j] | m.ppu_state.sprite_high[j]) != 0 {
                stale_shifter_active = true;
            }
        }
    }
    if visible && cycle == 1 && !stale_shifter_active {
        latch_sprites(m);
    }
    if (visible || prerender) && cycle == 1 {
        m.ppu_state.sprite_fetch_interrupted = false;
        m.ppu_state.sprite_fetch_initialized = false;
    }
    // The secondary OAM increment-freeze latch clears only while rendering
    // is clocking the OAM2 control strobes.
    if (visible || prerender) && oam_phase_enabled &&
       (cycle == 63 || cycle == 255 || cycle == 339) {
        m.ppu_state.sprite_oam2_overflowed = false;
    }
    if (visible || prerender) && cycle == 255 {
        m.ppu_state.rendered_at_255 = oam_phase_enabled;
    }
    // The sprite fetch sequencer increments the five-bit OAM2 address
    // on even fetch dots.  Disabling rendering pauses this counter;
    // it does not jump to zero when rendering resumes mid-fetch.
    if (visible || prerender) && cycle == 257 && render_enabled {
        m.ppu_state.sprite_fetch_oam2_addr = 0;
    }
    if (visible || prerender) && cycle >= 257 && cycle <= 320 &&
       (cycle & 1) == 0 && render_enabled && !m.ppu_state.sprite_oam2_overflowed {
        m.ppu_state.sprite_fetch_oam2_addr = (m.ppu_state.sprite_fetch_oam2_addr + 1) & 31;
        if m.ppu_state.sprite_fetch_oam2_addr == 0 { m.ppu_state.sprite_oam2_overflowed = true; }
    }
    if (visible || prerender) && cycle >= 257 && cycle <= 320 && !render_enabled {
        // A fetch already clocked on the external bus completes the
        // secondary-OAM pointer increment when rendering is disabled.
        if !m.ppu_state.sprite_fetch_interrupted && !m.ppu_state.sprite_oam2_overflowed &&
           m.ppu_state.sprite_fetch_oam2_addr != 0 {
            m.ppu_state.sprite_fetch_oam2_addr = (m.ppu_state.sprite_fetch_oam2_addr + 1) & 31;
        }
        m.ppu_state.sprite_fetch_interrupted = true;
    }
    if visible && cycle >= 1 && cycle <= 256 && (render_enabled || oam_phase_enabled) {
        let target = scanline+1;
        evaluate_dot(m, cycle, target);
    }
    if visible && cycle >= 1 && cycle <= 256 { pixel(m, cycle-1, scanline); }
    if render_enabled && visible && cycle == 0 {
        m.ppu_state.bg_nt_low_latch = m.ppu_state.v as u8;
        // On visible scanline dot 0 the background pattern-address mux
        // drives the external PPU bus before the dot-1 nametable fetch.
        // For BG pattern table $1000 this shortens the A12-low interval
        // spanning dots 337-5, preventing an erroneous second MMC3 clock.
        let bgbase: u16 = if (m.ppu_state.ctrl & 0x10) != 0 { 0x1000 } else { 0 };
        if m.mapper_state.id == 4 || m.mapper_state.mmc1_snrom {
            mapper::ppu_address(m.mapper_state, bgbase +
                (m.ppu_state.next_tile_id as u16)*16 + ((m.ppu_state.v >> 12)&7),
                m.ppu_state.total_dots+1);
        }
    }
    // A disabled rendering path at dot 339 does not re-arm the sprite
    // X counters. If a counter is already exhausted, its shift mode
    // survives the skipped arm strobe and the following X reload.
    if (visible || prerender) && cycle == 339 {
        for i in 8 {
            m.ppu_state.next_sprite_counter_held[i] =
                !render_enabled || (m.ppu_state.sprite_fetch_interrupted &&
                               m.ppu_state.sprite_x[i] == 0);
        }
    }
    if render_enabled && (visible || prerender) {
        // At dot 257 the PPU's sprite fetch phase resets OAMADDR to zero.
        // Games can observe this via $2004 after rendering is disabled;
        // omitting it leaves a stale address after an earlier OAMDATA write.
        if cycle == 257 { m.ppu_state.oam_addr = 0; }
        // The 8-bit PPU scanline counter reports (261 & 255) == 5 on
        // pre-render, so its pattern-row unit fetches for upcoming row 6.
        let target = if prerender { (scanline & 255)+1 } else { scanline+1 };
        // Pre-render has no fresh secondary-OAM clear/evaluation, but the
        // existing OAM2 bytes from the preceding visible line remain.
        // With rendering re-enabled at unusual dots, sprite 0 can appear
        // on visible scanline 0 rather than always being suppressed.
        // Pre-render performs the same eight dummy sprite pattern fetches
        // as visible lines. MMC3 sees A12 on this line too (241 IRQ clocks).
        if (visible || prerender) && cycle >= 257 && cycle <= 320 { fetch_sprite_dot(m, cycle, target); }

        if (cycle >= 1 && cycle <= 256) || (cycle >= 321 && cycle <= 336) {
            // RP2C02 pattern shifters serially shift in a zero on the
            // low plane and a ONE on the high plane. Normally the next
            // tile reload masks this, but a brief rendering disable can
            // expose the high-plane serial input on the next scanline.
            m.ppu_state.bg_pattern_low <<= 1;
            m.ppu_state.bg_pattern_high = (m.ppu_state.bg_pattern_high << 1) | 1;
            m.ppu_state.bg_attr_low <<= 1;
            m.ppu_state.bg_attr_high <<= 1;
            fetch_tile(m, (cycle-1) & 7);
        }
        // With a full secondary OAM the delayed rendering-control strobe
        // still owns dot-256 Y increment. A late enable that misses dot 255
        // cannot retroactively clock it. Partial evaluation retains the
        // ordinary active-rendering path until the scanline model is finer.
        if cycle == 256 && (m.ppu_state.rendered_at_255 || m.ppu_state.eval_count != 8) { inc_y(m); }
        if cycle == 257 { load_shifters(m); copy_x(m); }
        if cycle == 320 { m.ppu_state.bg_nt_low_latch = m.ppu_state.v as u8; }
        if prerender && cycle >= 280 && cycle <= 304 { copy_y(m); }
        if cycle == 338 || cycle == 340 {
            if m.mapper_state.id == 4 || m.mapper_state.mmc1_snrom {
                mapper::ppu_address(m.mapper_state, 0x2000 | (m.ppu_state.v & 0x0FFF), m.ppu_state.total_dots+1);
            }
            let data = ppu_memory::read(m, 0x2000 | (m.ppu_state.v & 0x0FFF));
            m.ppu_state.next_tile_id = data;
            m.ppu_state.external_bus_data = data;
        }
    }
    m.ppu_state.render_enable_history = (m.ppu_state.render_enable_history << 1) |
                                         (if render_enabled { 1 as u8 } else { 0 as u8 });
}
