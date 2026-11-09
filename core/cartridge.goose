namespace cartridge;

// Validates iNES header and the declared ROM size; identifies NES 2.0.
// No mapper memory mapping is implemented during the scaffold pass.
struct Info {
    mapper: u16 = 0,
    submapper: u8 = 0,
    prg_size: i64 = 0,
    chr_size: i64 = 0,
    prg_offset: i64 = 0,
    chr_offset: i64 = 0,
    nes2: bool = false,
    vertical_mirror: bool = false,
    battery: bool = false,
    four_screen: bool = false,
    trainer: bool = false,
}

fn inspect(data: const u8[:]) -> Info, bool {
    var info = Info {};
    if data.len < 16 { return info, false; }
    if data[0] != 0x4E || data[1] != 0x45 || data[2] != 0x53 || data[3] != 0x1A {
        return info, false;
    }
    let f6 = data[6];
    let f7 = data[7];
    info.nes2 = (f7 & 0x0C) == 0x08;
    info.mapper = ((f6 >> 4) as u16) | (f7 & 0xF0);
    info.vertical_mirror = (f6 & 1) != 0;
    info.battery = (f6 & 2) != 0;
    info.trainer = (f6 & 4) != 0;
    info.four_screen = (f6 & 8) != 0;
    info.prg_size = (data[4] as i64) * 16384;
    info.chr_size = (data[5] as i64) * 8192;
    if info.nes2 {
        info.mapper |= ((data[8] & 0x0F) as u16) << 8;
        info.submapper = data[8] >> 4;
        // NES 2.0 exponent/multiplier encoding needs a dedicated decoder.
        // Reject rather than misinterpret or overflow it in this pass.
        if (data[9] & 0x0F) == 0x0F || (data[9] >> 4) == 0x0F { return info, false; }
        info.prg_size = (data[4] | (((data[9] & 15) as i64) << 8)) * 16384;
        info.chr_size = (data[5] | (((data[9] >> 4) as i64) << 8)) * 8192;
    }
    info.prg_offset = 16;
    if info.trainer { info.prg_offset += 512; }
    info.chr_offset = info.prg_offset + info.prg_size;
    if data.len < info.chr_offset + info.chr_size { return info, false; }
    return info, true;
}
