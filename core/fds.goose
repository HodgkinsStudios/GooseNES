namespace fds;

// Famicom Disk System RAM adapter and disk-drive foundation.
// Disk images are fwNES .fds (16-byte header or raw 65,500-byte sides).
// BIOS bytes must be supplied by the user and are NEVER bundled with releases.
const SIDE_BYTES: i32 = 65500;
const MAX_SIDES: i32 = 8;
const STREAM_SIDE_BYTES: i32 = 90000;
struct State {
    loaded: bool = false,
    bios: u8[8192] = [0; 8192],
    disk: u8[720000] = [0; 720000],
    stream_lengths: i32[8] = [0; 8],
    stream_valid: u8[720000] = [0; 720000],
    sides: i32 = 0,
    side: i32 = 0,
    position: i32 = 0,
    io_enable: u8 = 0,
    control: u8 = 0x06,
    external: u8 = 0x7F,
    timer_reload: u16 = 0,
    timer_counter: u16 = 0,
    timer_enable: bool = false,
    timer_repeat: bool = false,
    timer_irq: bool = false,
    byte_flag: bool = false,
    byte_irq: bool = false,
    read_data: u8 = 0,
    write_data: u8 = 0,
    byte_phase: i32 = 0,
    byte_subphase: i32 = 0,
    motor_delay: i32 = 0,
    // FDS 2C33 expansion sound: 64x6-bit wave, 32x3-bit modulation ROM,
    // independent envelopes, frequency phase and output attenuation.
    wave: u8[64] = [0; 64],
    mod_table: u8[32] = [0; 32],
    wave_freq: u16 = 0,
    mod_freq: u16 = 0,
    wave_phase: u32 = 0,
    mod_phase: u32 = 0,
    mod_counter: i32 = 0,
    wave_control: u8 = 0x80,
    mod_control: u8 = 0x80,
    mod_write_index: i32 = 0,
    wave_master: u8 = 0,
    vol_envelope: u8 = 0x80,
    mod_envelope: u8 = 0x80,
    vol_gain: u8 = 0,
    mod_gain: u8 = 0,
    env_speed: u8 = 0xE8,
    vol_env_timer: i32 = 0,
    mod_env_timer: i32 = 0,
    sound_divider: i32 = 0,

}
// CRC-16/KERMIT for on-disk block, including the 0x80 gap sync marker.
fn crc_byte(crc: u16, value: u8) -> u16 {
    var r: u16 = crc ^ (value as u16);
    for i in 8 {
        if (r & 1) != 0 { r = (r >> 1) ^ 0x8408; }
        else { r >>= 1; }
    }
    return r;
}
fn append_stream(s: State&, side: i32, index: i32&, value: u8) -> bool {
    if index >= STREAM_SIDE_BYTES { return false; }
    s.disk[side*STREAM_SIDE_BYTES+index] = value;
    index++;
    return true;
}
fn load(s: State&, image: const u8[:], bios: const u8[:]) -> bool {
    if bios.len != 8192 { return false; }
    var start: i64 = 0;
    var sides: i32 = 0;
    if image.len >= 16 && image[0] == 0x46 && image[1] == 0x44 &&
       image[2] == 0x53 && image[3] == 0x1A {
        start = 16;
        sides = image[4] as i32;
    } else if (image.len % SIDE_BYTES) == 0 {
        sides = (image.len / SIDE_BYTES) as i32;
    } else { return false; }
    if sides < 1 || sides > MAX_SIDES || image.len != start + sides*SIDE_BYTES { return false; }
    for i in 8192 { s.bios[i] = bios[i]; }
    // fwNES removes physical inter-block gaps and checksums. Rebuild their
    // byte stream once per side; do not insert a cycle delay per cartridge.
    for side in sides {
        // Invalidate previous disk-side transfer flags on image replacement.
        for j in STREAM_SIDE_BYTES { s.stream_valid[side*STREAM_SIDE_BYTES+j] = 0; }
        var raw: i32 = 0;
        var stream: i32 = 0;
        var data_size: i32 = 0;
        // Lead-in: 28,300 bits typical, before the first sync pulse.
        for gap in 3538 {
            if !append_stream(s,side,stream,0) { return false; }
        }
        while raw < SIDE_BYTES {
            let t = image[start + side*SIDE_BYTES + raw];
            if t == 0 { break; }
            var block_size: i32 = 0;
            if t == 1 { block_size = 56; }
            else if t == 2 { block_size = 2; }
            else if t == 3 {
                block_size = 16;
                if raw+16 > SIDE_BYTES { return false; }
                data_size = (image[start+side*SIDE_BYTES+raw+13] as i32) |
                            ((image[start+side*SIDE_BYTES+raw+14] as i32) << 8);
            } else if t == 4 { block_size = 1+data_size; }
            else { return false; }
            if raw+block_size > SIDE_BYTES { return false; }
            // Typical 976 gap bits and one sync marker. The CRC hardware
            // receives the 0x80 marker before each block, too.
            for gap in 122 {
                if !append_stream(s,side,stream,0) { return false; }
            }
            if !append_stream(s,side,stream,0x80) { return false; }
            var crc: u16 = crc_byte(0,0x80);
            for i in block_size {
                let v = image[start+side*SIDE_BYTES+raw+i];
                if !append_stream(s,side,stream,v) { return false; }
                s.stream_valid[side*STREAM_SIDE_BYTES + stream-1] = 1;
                crc = crc_byte(crc,v);
            }
            if !append_stream(s,side,stream,crc as u8) { return false; }
            s.stream_valid[side*STREAM_SIDE_BYTES+stream-1] = 1;
            if !append_stream(s,side,stream,(crc >> 8) as u8) { return false; }
            s.stream_valid[side*STREAM_SIDE_BYTES+stream-1] = 1;
            raw += block_size;
        }
        s.stream_lengths[side] = stream;
    }
    s.loaded = true; s.sides = sides; s.side = 0;
    reset(s);
    return true;
}
fn reset(s: State&) {
    s.position = 0; s.io_enable = 0;
    s.control = 0x06; s.external = 0x7F;
    s.timer_reload = 0; s.timer_counter = 0;
    s.timer_enable = false; s.timer_repeat = false; s.timer_irq = false;
    s.byte_flag = false; s.byte_irq = false;
    s.read_data = 0; s.write_data = 0;
    s.byte_phase = 0; s.byte_subphase = 0; s.motor_delay = 0;
    s.wave_freq = 0; s.mod_freq = 0; s.wave_phase = 0; s.mod_phase = 0;
    s.mod_counter = 0; s.wave_control = 0x80; s.mod_control = 0x80;
    s.mod_write_index = 0; s.wave_master = 0;
    s.vol_envelope = 0x80; s.mod_envelope = 0x80;
    s.vol_gain = 0; s.mod_gain = 0; s.env_speed = 0xE8;
    s.vol_env_timer = 0; s.mod_env_timer = 0; s.sound_divider = 0;
    for i in 64 { s.wave[i] = 0; }
    for i in 32 { s.mod_table[i] = 0; }

}
fn change_side(s: State&, next: i32) -> bool {
    if !s.loaded || next < 0 || next >= s.sides { return false; }
    s.side = next; s.position = 0; s.byte_phase = 0;
    s.byte_flag = false; s.byte_irq = false; s.motor_delay = 25000;
    return true;
}
fn irq(s: State&) -> bool { return s.timer_irq || s.byte_irq; }
fn read(s: State&, address: u16, open_bus: u8) -> u8 {
    if address >= 0x4040 && address <= 0x407F {
        let idx = if (s.wave_master & 0x80) != 0 { (address-0x4040) as i32 }
                  else { ((s.wave_phase >> 18) & 63) as i32 };
        return s.wave[idx];
    }
    if address == 0x4090 { return s.vol_gain | (open_bus & 0xC0); }
    if address == 0x4092 { return s.mod_gain | (open_bus & 0xC0); }
    if address == 0x4091 { return (s.wave_phase >> 12) as u8; }
    if address == 0x4093 { return (s.mod_phase >> 5) as u8; }

    if address == 0x4030 {
        let status = (if s.timer_irq { 1 as u8 } else { 0 as u8 }) |
                     (if s.byte_flag { 0x80 as u8 } else { 0 as u8 }) |
                     (if (s.control & 8) != 0 { 8 as u8 } else { 0 as u8 }) |
                     (if s.position >= s.stream_lengths[s.side] { 0x40 as u8 } else { 0 as u8 });
        s.timer_irq = false;
        return status;
    }
    if address == 0x4031 {
        s.byte_flag = false; s.byte_irq = false;
        return s.read_data;
    }
    if address == 0x4032 {
        if !s.loaded { return 7; }
        let end = s.position >= s.stream_lengths[s.side];
        return if end { 2 } else { 0 };
    }
    if address == 0x4033 {
        return (s.external & 0x7F) | (if (s.control & 2) == 0 { 0x80 as u8 } else { 0 as u8 });
    }
    return open_bus;
}
fn write(s: State&, address: u16, value: u8) {
    if address >= 0x4040 && address <= 0x407F {
        if (s.io_enable & 2) != 0 && (s.wave_master & 0x80) != 0 {
            s.wave[address-0x4040] = value & 0x3F;
        }
        return;
    }
    if address >= 0x4080 && address <= 0x408A {
        if (s.io_enable & 2) == 0 { return; }
        if address == 0x4080 {
            s.vol_envelope = value; s.vol_env_timer = 0;
            if (value & 0x80) != 0 { s.vol_gain = value & 63; }
        } else if address == 0x4082 {
            s.wave_freq = (s.wave_freq & 0xF00) | (value as u16);
        } else if address == 0x4083 {
            s.wave_freq = (s.wave_freq & 0xFF) | (((value & 15) as u16) << 8);
            s.wave_control = value;
            if (value & 0x80) != 0 { s.wave_phase = 0; }
            if (value & 0x40) != 0 { s.vol_env_timer = 0; s.mod_env_timer = 0; }
        } else if address == 0x4084 {
            s.mod_envelope = value; s.mod_env_timer = 0;
            if (value & 0x80) != 0 { s.mod_gain = value & 63; }
        } else if address == 0x4085 { s.mod_counter = (value & 0x7F) as i32; }
        else if address == 0x4086 {
            s.mod_freq = (s.mod_freq & 0xF00) | (value as u16);
        } else if address == 0x4087 {
            s.mod_freq = (s.mod_freq & 0xFF) | (((value & 15) as u16) << 8);
            s.mod_control = value;
            if (value & 0x80) != 0 { s.mod_phase &= 0x3E000; }
        } else if address == 0x4088 {
            if (s.mod_control & 0x80) != 0 {
                s.mod_table[s.mod_write_index] = value & 7;
                s.mod_write_index = (s.mod_write_index+1) & 31;
            }
        } else if address == 0x4089 { s.wave_master = value; }
        else if address == 0x408A { s.env_speed = value; }
        return;
    }

    if address == 0x4020 { s.timer_reload = (s.timer_reload & 0xFF00) | (value as u16); }
    else if address == 0x4021 { s.timer_reload = (s.timer_reload & 0x00FF) | ((value as u16) << 8); }
    else if address == 0x4023 {
        s.io_enable = value;
        if (value & 1) == 0 {
            s.timer_enable = false; s.timer_irq = false;
            s.byte_irq = false; s.byte_flag = false; s.control = 0x06;
        }
    } else if (s.io_enable & 1) != 0 {
        if address == 0x4022 {
            s.timer_enable = (value & 2) != 0;
            s.timer_repeat = (value & 1) != 0;
            if s.timer_enable {
                // Re-enabling reloads the counter, but the pending IRQ
                // remains latched until $4030 read or an explicit disable.
                s.timer_counter = s.timer_reload;
            } else { s.timer_irq = false; }
        } else if address == 0x4024 {
            s.write_data = value;
            s.byte_flag = false; s.byte_irq = false;
        } else if address == 0x4025 {
            let previous = s.control;
            s.control = value;
            s.byte_irq = false;
            if (value & 1) == 0 || ((previous & 2) != 0 && (value & 2) == 0) {
                s.position = 0; s.byte_phase = 0;
                s.motor_delay = 25000;
            }
        } else if address == 0x4026 { s.external = value; }
    }
}
fn tick(s: State&) {
    if !s.loaded { return; }
    if (s.io_enable & 2) != 0 {
        if s.env_speed != 0 && (s.wave_control & 0xC0) == 0 {
            if (s.vol_envelope & 0x80) == 0 {
                s.vol_env_timer++;
                let len = 8*((s.vol_envelope & 63) as i32 + 1)*(s.env_speed as i32 + 1);
                if s.vol_env_timer >= len {
                    s.vol_env_timer -= len;
                    if (s.vol_envelope & 0x40) != 0 {
                        if s.vol_gain < 32 { s.vol_gain++; }
                    } else if s.vol_gain > 0 { s.vol_gain--; }
                }
            }
            if (s.mod_envelope & 0x80) == 0 {
                s.mod_env_timer++;
                let len = 8*((s.mod_envelope & 63) as i32 + 1)*(s.env_speed as i32 + 1);
                if s.mod_env_timer >= len {
                    s.mod_env_timer -= len;
                    if (s.mod_envelope & 0x40) != 0 {
                        if s.mod_gain < 32 { s.mod_gain++; }
                    } else if s.mod_gain > 0 { s.mod_gain--; }
                }
            }
        }
        s.sound_divider++;
        if s.sound_divider >= 16 {
            s.sound_divider = 0;
            if (s.mod_control & 0x80) == 0 && s.mod_freq != 0 {
                let oldpos = (s.mod_phase >> 13) & 31;
                s.mod_phase = (s.mod_phase + (s.mod_freq as u32)) & 0x3FFFF;
                let newpos = (s.mod_phase >> 13) & 31;
                if newpos != oldpos {
                    let data = s.mod_table[(newpos >> 1) as i32];
                    let delta: i32 = if data == 0 { 0 } else if data == 1 { 1 }
                                  else if data == 2 { 2 } else if data == 3 { 4 }
                                  else if data == 4 { -128 } else if data == 5 { -4 }
                                  else if data == 6 { -2 } else { -1 };
                    if delta == -128 { s.mod_counter = 0; }
                    else { s.mod_counter = (s.mod_counter + delta) & 0x7F; }
                }
            }
            if (s.wave_control & 0x80) == 0 && s.wave_freq != 0 {
                let signed_mod: i32 = if s.mod_counter >= 64 { s.mod_counter-128 }
                                      else { s.mod_counter };
                var multiplier = signed_mod * (s.mod_gain as i32);
                if (multiplier & 15) != 0 && multiplier >= 0 { multiplier += 0x20; }
                multiplier = ((multiplier + 0x400) >> 4) & 0xFF;
                let pitch = ((s.wave_freq as i32)*multiplier) & 0xFFFFF;
                s.wave_phase = (s.wave_phase + (pitch as u32)) & 0xFFFFFF;
            }
        }
    }
    if s.timer_enable {
        if s.timer_counter == 0 {
            s.timer_irq = true;
            if s.timer_repeat { s.timer_counter = s.timer_reload; }
            else { s.timer_enable = false; }
        } else { s.timer_counter--; }
    }
    if (s.io_enable & 1) == 0 || (s.control & 3) != 1 { return; }
    if s.motor_delay > 0 { s.motor_delay--; return; }
    // The disk adapter shifts one byte per 1792 master clocks = 149 1/3
    // CPU clocks. Preserve the fractional component instead of 149 flat.
    s.byte_subphase += 3;
    if s.byte_subphase < 448 { return; }
    s.byte_subphase -= 448;
    if s.position >= s.stream_lengths[s.side] { return; }
    let index = s.side*STREAM_SIDE_BYTES + s.position;
    s.read_data = s.disk[index];
    s.position++;
    if s.stream_valid[index] != 0 {
        s.byte_flag = true;
        if (s.control & 0x80) != 0 { s.byte_irq = true; }
    }
}

// Rough analogue expansion-channel level, mixed through the existing
// SDL audio output. Modulation and envelope clocks remain CPU-cycle based.
fn sample(s: State&) -> f32 {
    if !s.loaded || (s.io_enable & 2) == 0 { return 0.0; }
    if (s.wave_master & 0x80) != 0 { return 0.0; }
    let gain = min(32, s.vol_gain as i32) as f32;
    let wave = (s.wave[((s.wave_phase >> 18) & 63) as i32] as f32) - 31.5;
    let master = if (s.wave_master & 3) == 0 { 1.0 }
                 else if (s.wave_master & 3) == 1 { 2.0/3.0 }
                 else if (s.wave_master & 3) == 2 { 0.5 } else { 0.4 };
    return wave * (gain / 32.0) * master / 96.0;
}
