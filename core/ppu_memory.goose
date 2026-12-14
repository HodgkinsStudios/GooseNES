import core.machine;
import core.mapper;
namespace ppu_memory;

// Mapper 0 CHR, CIRAM nametable mirroring, and 32-byte palette mirroring.
fn read_bg(m: machine::State&, address: u16) -> u8 {
    if m.mapper_state.id == 5 && (address & 0x3FFF) < 0x2000 {
        let rendering = (m.ppu_state.mask & 0x18) != 0;
        if mapper::mmc5_split_active(m.mapper_state, m.ppu_state.scanline,
                                     m.ppu_state.dot, rendering) {
            let y = mapper::mmc5_split_y(m.mapper_state, m.ppu_state.scanline);
            let bank = (m.mapper_state.mmc5_split_bank as i32)*4096;
            let offset = (((address as i32) & 0x0FF8) | (y & 7));
            let count = if m.cart.chr_size > 0 { m.cart.chr_size as i32 } else { 8192 };
            return m.chr_data[(bank + offset) % count];
        }
        // With 8x8 sprites the MMC5 has only one set of CHR registers;
        // the independent background set is active in 8x16 sprite mode.
        let independent_bg = (m.ppu_state.ctrl & 0x20) != 0 ||
                             m.mapper_state.mmc5_exram_mode == 1;
        let index = mapper::chr_index_fetch(m.mapper_state, address & 0x3FFF,
                                             m.cart.chr_size, independent_bg);
        return m.chr_data[index];
    }
    return read(m, address);
}
fn read_sprite(m: machine::State&, address: u16) -> u8 {
    if m.mapper_state.id == 5 && (address & 0x3FFF) < 0x2000 {
        let index = mapper::chr_index_fetch(m.mapper_state, address & 0x3FFF, m.cart.chr_size, false);
        return m.chr_data[index];
    }
    return read(m, address);
}
fn read(m: machine::State&, address: u16) -> u8 {
    return read_internal(m, address, true);
}
// CPU PPUDATA reads must not masquerade as rendering fetches. In particular,
// $2007 cannot latch the ExRAM attributes for the next rendered tile.
fn read_cpu(m: machine::State&, address: u16) -> u8 {
    return read_internal(m, address, false);
}
fn read_internal(m: machine::State&, address: u16, bg_fetch: bool) -> u8 {
    let a = address & 0x3FFF;
    if m.mapper_state.mmc1_snrom && bg_fetch {
        mapper::ppu_address(m.mapper_state, a, m.ppu_state.total_dots);
    }
    if a < 0x2000 {
        // NROM's fixed 8 KiB CHR map is the PPU address itself, whether
        // backed by ROM or 8 KiB CHR RAM. No MMC2 latch/mapper side effect.
        if m.mapper_state.id == 0 { return m.chr_data[a]; }
        // CPU $2007 pattern-table reads are *not* PPU rendering fetches.
        // MMC5 selects the last written CHR bank set for these reads in
        // 8x16 sprite mode; in 8x8 mode only bank set A is accessible.
        let cpu_chr_bg = m.mapper_state.id == 5 && !bg_fetch &&
                         (m.ppu_state.ctrl & 0x20) != 0 && m.mapper_state.mmc5_chr_last_bg;
        let idx = if m.mapper_state.id == 5 {
            mapper::chr_index_fetch(m.mapper_state, a, m.cart.chr_size, cpu_chr_bg)
        } else { mapper::chr_index(m.mapper_state, a, m.cart.chr_size) };
        let value = m.chr_data[idx];
        mapper::chr_read_observe(m.mapper_state, a);
        return value;
    }
    if a < 0x3F00 {
        let index = (a - 0x2000) & 0x0FFF;
        let splitting = bg_fetch && mapper::mmc5_split_active(m.mapper_state,
            m.ppu_state.scanline, m.ppu_state.dot, (m.ppu_state.mask & 0x18) != 0);
        if splitting {
            let tile = mapper::mmc5_split_tile(m.mapper_state, m.ppu_state.scanline, m.ppu_state.dot);
            if (index & 0x3FF) < 0x3C0 {
                return m.mapper_state.mmc5_exram[tile];
            }
            let x = tile & 31;
            let y = tile / 32;
            let attr = m.mapper_state.mmc5_exram[0x3C0 + (y/4)*8 + x/4];
            let shift = ((y & 2)*2 + (x & 2)) as u8;
            let c = (attr >> shift) & 3;
            return c | (c << 2) | (c << 4) | (c << 6);
        }
        if bg_fetch && m.mapper_state.id == 5 && m.mapper_state.mmc5_exram_mode == 1 &&
           m.ppu_state.scanline >= 0 && m.ppu_state.scanline < 240 &&
           (m.ppu_state.mask & 0x08) != 0 {
            if (index & 0x3FF) < 0x3C0 {
                m.mapper_state.mmc5_extattr_latch = m.mapper_state.mmc5_exram[index & 0x3FF];
            } else {
                let palette = (m.mapper_state.mmc5_extattr_latch >> 6) & 3;
                return palette | (palette << 2) | (palette << 4) | (palette << 6);
            }
        }
        let table = index / 0x400;
        let offset = index & 0x3FF;
        if m.cart.four_screen && m.cart.mapper != 78 {
            // Four-screen cartridges are not mapper 0's 2 KiB CIRAM case.
            let table_index = (index & 0x0FFF) as i32;
            return m.ciram[table_index];
        }
        if m.mapper_state.id == 5 {
            let nt = mapper::mmc5_nt_source(m.mapper_state, table);
            if nt == 3 {
                if offset >= 0x3C0 {
                    let c = m.mapper_state.mmc5_fill_attr;
                    return c | (c << 2) | (c << 4) | (c << 6);
                }
                return m.mapper_state.mmc5_fill_tile;
            }
            if nt == 2 {
                return if m.mapper_state.mmc5_exram_mode <= 1 {
                    m.mapper_state.mmc5_exram[offset]
                } else { 0 as u8 };
            }
            return m.ciram[(nt as i32)*0x400 + offset];
        }
        let mode = mapper::mirror(m.mapper_state, m.cart.vertical_mirror);
        let physical = if mode == 0 { 0 } else if mode == 1 { 1 }
                       else if mode == 2 { table & 1 } else { table >> 1 };
        return m.ciram[physical * 0x400 + offset];
    }
    var index = (a - 0x3F00) & 31;
    if (index & 0x13) == 0x10 { index &= 0x0F; }
    // Palette RAM contains six physical data bits. High bits are supplied
    // by the CPU-visible PPU I/O latch on $2007 reads, not by this RAM.
    return m.palette_ram[index] & 0x3F;
}
fn write(m: machine::State&, address: u16, value: u8) {
    let a = address & 0x3FFF;
    if a < 0x2000 {
        if m.chr_is_ram {
            let idx = mapper::chr_index(m.mapper_state, a, m.cart.chr_size);
            m.chr_data[idx] = value;
        }
    } else if a < 0x3F00 {
        let index = (a - 0x2000) & 0x0FFF;
        let table = index / 0x400;
        if m.mapper_state.id == 5 {
            let nt = mapper::mmc5_nt_source(m.mapper_state, table);
            if nt < 2 { m.ciram[(nt as i32)*0x400 + (index & 0x3FF)] = value; }
            else if nt == 2 && m.mapper_state.mmc5_exram_mode <= 1 {
                m.mapper_state.mmc5_exram[index & 0x3FF] = value;
            }
        } else if m.cart.four_screen && m.cart.mapper != 78 { m.ciram[index] = value; }
        else {
            let mode = mapper::mirror(m.mapper_state, m.cart.vertical_mirror);
        let physical = if mode == 0 { 0 } else if mode == 1 { 1 }
                       else if mode == 2 { table & 1 } else { table >> 1 };
            m.ciram[physical * 0x400 + (index & 0x3FF)] = value;
        }
    } else {
        var index = (a - 0x3F00) & 31;
        if (index & 0x13) == 0x10 { index &= 0x0F; }
        m.palette_ram[index] = value & 0x3F;
    }
}
