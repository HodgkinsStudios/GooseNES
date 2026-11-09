import core.machine;
import core.mapper;
namespace ppu_memory;

// Mapper 0 CHR, CIRAM nametable mirroring, and 32-byte palette mirroring.
fn read(m: machine::State&, address: u16) -> u8 {
    let a = address & 0x3FFF;
    if a < 0x2000 {
        let idx = mapper::chr_index(m.mapper_state, a, m.cart.chr_size);
        return m.chr_data[idx];
    }
    if a < 0x3F00 {
        let index = (a - 0x2000) & 0x0FFF;
        let table = index / 0x400;
        let offset = index & 0x3FF;
        if m.cart.four_screen {
            // Four-screen cartridges are not mapper 0's 2 KiB CIRAM case.
            let table_index = (index & 0x0FFF) as i32;
            return m.ciram[table_index];
        }
        let physical = if m.cart.vertical_mirror { table & 1 } else { table >> 1 };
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
        if m.cart.four_screen { m.ciram[index] = value; }
        else {
            let physical = if m.cart.vertical_mirror { table & 1 } else { table >> 1 };
            m.ciram[physical * 0x400 + (index & 0x3FF)] = value;
        }
    } else {
        var index = (a - 0x3F00) & 31;
        if (index & 0x13) == 0x10 { index &= 0x0F; }
        m.palette_ram[index] = value & 0x3F;
    }
}
