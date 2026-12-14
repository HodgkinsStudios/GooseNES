import core.cartridge;
namespace mapper;

// Cartridge mapper state. Discrete boards, MMC1/MMC2/MMC4 and MMC3.
// 8 KiB PRG / 1 KiB CHR banking with qualified PPU A12 IRQ clocks on MMC3.
// All ROM/CHR data remain owned by machine.State; this contains no C core.
struct State {
    id: u16 = 0,
    submapper: u8 = 0,
    // MMC1 serial port, board registers and write-cycle inhibit.
    mmc1_shift: u8 = 0x10,
    mmc1_control: u8 = 0x0C,
    mmc1_chr0: u8 = 0,
    mmc1_chr1: u8 = 0,
    mmc1_prg: u8 = 0,
    mmc1_last_write: u64 = 0,
    mmc1_has_write: bool = false,
    // SUROM/SXROM: CHR A16 routes to PRG A18 only on 512 KiB PRG / CHR-RAM boards.
    mmc1_outer_prg: bool = false,
    // SNROM routes CHR A16 from the currently selected 4 KiB bank to
    // PRG-RAM /CE. The PPU address bus, not the CPU's $8000 bank value,
    // determines which MMC1 CHR latch currently drives the pin.
    mmc1_snrom: bool = false,
    mmc1_ppu_a12: bool = false,
    mmc1_wram_ce_disabled: bool = false,
    // Discrete bank selection; some boards have independent CHR windows.
    prg_bank: u8 = 0,
    // Action 53 (mapper 28) supervisor and user registers.
    action53_select: u8 = 0,
    action53_mode: u8 = 0x0C,
    action53_outer: u8 = 0xFF,
    action53_inner: u8 = 0,
    action53_chr: u8 = 0,

    chr_bank: u8 = 0,
    chr_bank1: u8 = 0,
    // -1 = header mirroring; 0/1 = single-screen A/B; 2=V; 3=H.
    mirror_mode: i32 = -1,
    // MMC2/MMC4 PPU address latches: FD=0, FE=1; defaults FE.
    latch0: u8 = 1,
    latch1: u8 = 1,
    latch_banks: u8[4] = [0; 4],
    mapper78_hv: bool = false,
    // Sunsoft FME-7 / 5A / 5B register bank and CPU-cycle IRQ counter.
    // Sunsoft 5B expansion audio is not implemented in this pass.
    fme_command: u8 = 0,
    fme_bank6000: u8 = 0,
    fme_prg: u8[3] = [0; 3],
    fme_chr: u8[8] = [0; 8],
    fme_irq_control: u8 = 0,
    fme_irq_count: u16 = 0,
    // MMC5 first-stage hardware register bank. Sprite and background CHR
    // bank arrays are distinct; extended-attribute CHR and scanline IRQ
    // still require dot/fetch-kind refinement before full MMC5 support.
    mmc5_prg_mode: u8 = 3,
    mmc5_chr_mode: u8 = 3,
    mmc5_ram_protect1: u8 = 1,
    mmc5_ram_protect2: u8 = 2,
    mmc5_prg: u8[5] = [0; 5],
    mmc5_chr_spr: u16[8] = [0; 8],
    mmc5_chr_bg: u16[4] = [0; 4],
    mmc5_chr_upper: u8 = 0,
    // Last CHR register bank selected for CPU PPUDATA accesses in 8x16 mode.
    mmc5_chr_last_bg: bool = false,
    mmc5_exram_mode: u8 = 0,
    mmc5_nt_mapping: u8 = 0,
    mmc5_fill_tile: u8 = 0,
    mmc5_fill_attr: u8 = 0,
    mmc5_exram: u8[1024] = [0; 1024],
    mmc5_extattr_latch: u8 = 0,
    mmc5_split_control: u8 = 0,
    mmc5_split_scroll: u8 = 0,
    mmc5_split_bank: u8 = 0,
    // Number of 8 KiB PRG RAM banks physically populated on the board.
    mmc5_ram_banks: i32 = 4,
    mmc5_irq_target: u8 = 0,
    mmc5_irq_counter: u8 = 0,
    mmc5_irq_enabled: bool = false,
    mmc5_irq_pending: bool = false,
    mmc5_in_frame: bool = false,
    mmc5_mul_a: u8 = 0,
    mmc5_mul_b: u8 = 0,
    // Konami VRC2/VRC4 register model. Mapper 22 uses VRC2a wiring;
    // 21/23/25 use NES2 submapper to resolve address-line pin permutations.
    vrc_prg0: u8 = 0,
    vrc_prg1: u8 = 1,
    vrc_chr: u16[8] = [0; 8],
    vrc_swap: bool = false,
    vrc_wram_enabled: bool = false,
    vrc_latch: u8 = 0,
    vrc_irq_latch: u8 = 0,
    vrc_irq_counter: u8 = 0,
    vrc_irq_control: u8 = 0,
    vrc_irq_prescaler: i32 = 341,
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
    s.mmc1_shift = 0x10; s.mmc1_control = 0x0C;
    s.mmc1_chr0 = 0; s.mmc1_chr1 = 0; s.mmc1_prg = 0;
    s.mmc1_last_write = 0; s.mmc1_has_write = false;
    s.mmc1_ppu_a12 = false; s.mmc1_wram_ce_disabled = false;
    s.prg_bank = 0; s.chr_bank = 0; s.chr_bank1 = 0;
    s.action53_select = 0; s.action53_mode = 0x0C;
    s.action53_outer = 0xFF; s.action53_inner = 0; s.action53_chr = 0;

    s.fme_command = 0; s.fme_bank6000 = 0;
    for i in 3 { s.fme_prg[i] = 0; }
    for i in 8 { s.fme_chr[i] = 0; }
    s.fme_irq_control = 0; s.fme_irq_count = 0;
    s.mmc5_prg_mode = 3; s.mmc5_chr_mode = 3;
    // MMC5 reset latches read as 01/10; neither value permits RAM writes.
    s.mmc5_ram_protect1 = 1; s.mmc5_ram_protect2 = 2;
    for i in 5 { s.mmc5_prg[i] = 0; }
    s.mmc5_prg[4] = 0xFF;
    for i in 8 { s.mmc5_chr_spr[i] = 0; }
    for i in 4 { s.mmc5_chr_bg[i] = 0; }
    s.mmc5_chr_upper = 0; s.mmc5_chr_last_bg = false;
    s.mmc5_exram_mode = 0; s.mmc5_nt_mapping = 0;
    s.mmc5_fill_tile = 0; s.mmc5_fill_attr = 0;
    // MMC5's internal 1 KiB EXRAM retains its contents across soft reset.
    s.mmc5_extattr_latch = 0;
    s.mmc5_split_control = 0; s.mmc5_split_scroll = 0; s.mmc5_split_bank = 0;
    s.mmc5_irq_target = 0; s.mmc5_irq_counter = 0;
    s.mmc5_irq_enabled = false; s.mmc5_irq_pending = false;
    s.mmc5_in_frame = false;
    s.mmc5_mul_a = 0; s.mmc5_mul_b = 0;
    s.vrc_prg0 = 0; s.vrc_prg1 = 1;
    for i in 8 { s.vrc_chr[i] = i as u16; }
    s.vrc_swap = false; s.vrc_wram_enabled = false; s.vrc_latch = 0;
    s.vrc_irq_latch = 0; s.vrc_irq_counter = 0;
    s.vrc_irq_control = 0; s.vrc_irq_prescaler = 341;
    s.mirror_mode = -1;
    s.latch0 = 1; s.latch1 = 1;
    for i in 4 { s.latch_banks[i] = 0; }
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
    // A newly inserted cartridge powers on with its own EXRAM contents,
    // independent of the previously loaded MMC5 cartridge.
    for i in 1024 { s.mmc5_exram[i] = 0; }
    if cart.mapper == 5 {
        // Legacy iNES does not report RAM population. Preserve the 32 KiB
        // compatibility default; NES 2.0 supplies an explicit size.
        let bytes = cart.prg_ram_bytes + cart.prg_nvram_bytes;
        s.mmc5_ram_banks = if cart.nes2 { ((bytes + 8191) / 8192) as i32 } else { 4 };
    }
    s.mmc1_outer_prg = cart.mapper == 1 && cart.prg_size > 262144 && cart.chr_size == 0;
    // With legacy iNES CHR-RAM boards the exact PCB is unspecified, but
    // the 8 KiB SNROM /CE circuit is the standard mapping for 8 KiB WRAM.
    // NES 2.0 explicitly distinguishes larger WRAM population and SXROM.
    s.mmc1_snrom = cart.mapper == 1 && cart.chr_size == 0 &&
        cart.prg_size <= 262144 &&
        (!cart.nes2 || cart.prg_ram_bytes + cart.prg_nvram_bytes == 8192);
    // A NES 2.0 mapper-4 submapper 4 cartridge explicitly names the
    // alternate/NEC (MMC3A-style) IRQ circuit.  An ordinary iNES header
    // does not identify the silicon revision and retains the common Sharp
    // MMC3B/C default; the user can still choose the alternate profile.
    s.revision_a = cart.nes2 && cart.mapper == 4 && cart.submapper == 4;
    // The legacy four-screen flag on mapper 78 can identify Holy Diver.
    s.mapper78_hv = cart.mapper == 78 &&
                    (cart.submapper == 3 || (cart.submapper == 0 && cart.four_screen));
}
fn supported(id: u16) -> bool {
    return id == 0 || id == 1 || id == 2 || id == 3 || id == 4 || id == 5 ||
           id == 7 || id == 28 || id == 9 || id == 10 || id == 11 || id == 34 ||
           id == 66 || id == 70 || id == 71 || id == 78 || id == 13 || id == 69 ||
           id == 21 || id == 22 || id == 23 || id == 25;
}
fn is_vrc(id: u16) -> bool { return id == 21 || id == 22 || id == 23 || id == 25; }
fn is_vrc2(s: const State&) -> bool {
    return s.id == 22 || ((s.id == 21 || s.id == 23 || s.id == 25) &&
                                (s.submapper == 3 || s.submapper == 4));
}
// External register A0/A1 lines vary by PCB. The NES 2.0 submapper
// disambiguates the VRC4a-f and VRC2a-c pinouts. Legacy iNES maps both
// nonoverlapping low and high address-line patterns on the chip.
fn vrc_port(s: const State&, address: u16) -> i32 {
    var low: i32 = 0;
    var high: i32 = 0;
    if s.id == 21 {
        low = (if (address & 2) != 0 { 1 } else { 0 }) |
              (if (address & 4) != 0 { 2 } else { 0 });
        high = (if (address & 0x40) != 0 { 1 } else { 0 }) |
               (if (address & 0x80) != 0 { 2 } else { 0 });
    } else if s.id == 23 {
        low = (if (address & 1) != 0 { 1 } else { 0 }) |
              (if (address & 2) != 0 { 2 } else { 0 });
        high = (if (address & 4) != 0 { 1 } else { 0 }) |
               (if (address & 8) != 0 { 2 } else { 0 });
    } else if s.id == 25 {
        low = (if (address & 2) != 0 { 1 } else { 0 }) |
              (if (address & 1) != 0 { 2 } else { 0 });
        high = (if (address & 8) != 0 { 1 } else { 0 }) |
               (if (address & 4) != 0 { 2 } else { 0 });
    } else {
        // VRC2a mapper 22: chip A0=CPU A1, chip A1=CPU A0.
        return (if (address & 2) != 0 { 1 } else { 0 }) |
               (if (address & 1) != 0 { 2 } else { 0 });
    }
    if s.submapper == 1 || s.submapper == 3 { return low; }
    if s.submapper == 2 || s.submapper == 4 { return high; }
    return low | high;
}
fn vrc_write(s: State&, address: u16, data: u8) {
    let port = vrc_port(s, address);
    let group = address & 0xF000;
    let vrc2 = is_vrc2(s);
    if group == 0x8000 { s.vrc_prg0 = data & 0x1F; }
    else if group == 0xA000 { s.vrc_prg1 = data & 0x1F; }
    else if group == 0x9000 {
        if vrc2 || port == 0 {
            let mode = if vrc2 { data & 1 } else { data & 3 };
            s.mirror_mode = if mode == 0 { 2 } else if mode == 1 { 3 }
                            else if mode == 2 { 0 } else { 1 };
        } else if port == 2 {
            s.vrc_swap = (data & 2) != 0;
            s.vrc_wram_enabled = (data & 1) != 0;
        }
    } else if group >= 0xB000 && group <= 0xE000 {
        let bank = (((group - 0xB000) >> 12) as i32)*2 + port/2;
        let old = s.vrc_chr[bank];
        if (port & 1) == 0 { s.vrc_chr[bank] = (old & 0x1F0) | ((data & 15) as u16); }
        else {
            s.vrc_chr[bank] = (old & 0x00F) | (((data & (if vrc2 { 15 } else { 31 })) as u16) << 4);
        }
    } else if group == 0xF000 && !vrc2 {
        if port == 0 { s.vrc_irq_latch = (s.vrc_irq_latch & 0xF0) | (data & 0x0F); }
        else if port == 1 { s.vrc_irq_latch = (s.vrc_irq_latch & 0x0F) | ((data & 0x0F) << 4); }
        else if port == 2 {
            s.vrc_irq_control = data & 7;
            s.irq_pending = false;
            s.vrc_irq_prescaler = 341;
            if (data & 2) != 0 { s.vrc_irq_counter = s.vrc_irq_latch; }
        } else {
            s.irq_pending = false;
            s.vrc_irq_control = (s.vrc_irq_control & 0x05) |
                                (if (s.vrc_irq_control & 1) != 0 { 2 } else { 0 });
        }
    }
}
fn mirror(s: const State&, vertical_header: bool) -> i32 {
    if s.id == 1 {
        return (s.mmc1_control & 3) as i32;
    }
    if s.mirror_mode >= 0 { return s.mirror_mode; }
    return if vertical_header { 2 } else { 3 };
}
// MMC5 maps 8/16/32-KiB ROM or RAM windows via $5114-$5117.
// $5117 is always PRG ROM, including when its high bit is clear.
// Return -1 for RAM windows so the CPU bus never silently reads ROM there.
fn mmc5_prg_register(s: const State&, address: u16) -> u8 {
    let slot = ((address - 0x8000) / 8192) as i32;
    if s.mmc5_prg_mode == 0 { return s.mmc5_prg[4]; }
    if s.mmc5_prg_mode == 1 {
        return if slot < 2 { s.mmc5_prg[2] } else { s.mmc5_prg[4] };
    }
    if s.mmc5_prg_mode == 2 {
        return if slot < 2 { s.mmc5_prg[2] }
               else if slot == 2 { s.mmc5_prg[3] }
               else { s.mmc5_prg[4] };
    }
    return s.mmc5_prg[slot+1];
}
fn mmc5_prg_bank(s: const State&, address: u16) -> i32 {
    let slot = ((address - 0x8000) / 8192) as i32;
    let reg = mmc5_prg_register(s, address);
    let mode = s.mmc5_prg_mode;
    if mode == 0 { return (((reg & 0x7C) as i32) + slot); }
    if mode == 1 { return (((reg & 0x7E) as i32) + (slot & 1)); }
    if mode == 2 && slot < 2 { return (((reg & 0x7E) as i32) + slot); }
    return (reg & 0x7F) as i32;
}
fn mmc5_prg_is_ram(s: const State&, address: u16) -> bool {
    if s.id != 5 || address < 0x8000 { return false; }
    // Only $5114-$5116 may select RAM.  $5117 is hardwired to PRG ROM
    // regardless of D7, including when 32-KiB or 16-KiB banking mirrors
    // its register across the entire upper CPU address window.
    let mode = s.mmc5_prg_mode;
    if mode == 0 { return false; }
    if mode == 1 && address >= 0xC000 { return false; }
    if address >= 0xE000 { return false; }
    return (mmc5_prg_register(s, address) & 0x80) == 0;
}
// Cartridge boards with at most 32 KiB PRG RAM: bank 0..3.
// The board's actual RAM population must eventually be decoded from NES 2.0.
fn mmc5_ram_index(s: const State&, address: u16) -> i32 {
    if s.id != 5 { return -1; }
    let bank: i32 = if address >= 0x6000 && address < 0x8000 {
        (s.mmc5_prg[0] & 3) as i32
    } else if mmc5_prg_is_ram(s, address) {
        mmc5_prg_bank(s, address) & 3
    } else { return -1; };
    if bank >= s.mmc5_ram_banks { return -1; }
    return bank*8192 + ((address & 0x1FFF) as i32);
}
fn mmc5_ram_writable(s: const State&) -> bool {
    return (s.mmc5_ram_protect1 & 3) == 2 &&
           (s.mmc5_ram_protect2 & 3) == 1;
}
// MMC5 split detection is tied to the rendered tile-fetch column, not the
// PPU's horizontally scrolling nametable address. Dot 1 fetches column zero.
fn mmc5_split_active(s: const State&, scanline: i32, dot: i32, rendering: bool) -> bool {
    if s.id != 5 || (s.mmc5_split_control & 0x80) == 0 ||
       s.mmc5_exram_mode >= 2 || !rendering || scanline < 0 || scanline >= 240 ||
       dot < 1 || dot > 256 { return false; }
    let col = (dot-1)/8;
    let threshold = (s.mmc5_split_control & 31) as i32;
    return if (s.mmc5_split_control & 0x40) != 0 { col >= threshold }
           else { col < threshold };
}
fn mmc5_split_y(s: const State&, scanline: i32) -> i32 {
    return (((s.mmc5_split_scroll as i32) + scanline) % 240);
}
fn mmc5_split_tile(s: const State&, scanline: i32, dot: i32) -> i32 {
    let col = (dot-1)/8;
    let row = mmc5_split_y(s, scanline)/8;
    return row*32 + col;
}
fn mmc5_nt_source(s: const State&, table: i32) -> u8 {
    return (s.mmc5_nt_mapping >> (table*2)) & 3;
}
fn mmc5_register_write(s: State&, address: u16, value: u8) {
    if address == 0x5100 { s.mmc5_prg_mode = value & 3; }
    else if address == 0x5101 { s.mmc5_chr_mode = value & 3; }
    else if address == 0x5102 { s.mmc5_ram_protect1 = value & 3; }
    else if address == 0x5103 { s.mmc5_ram_protect2 = value & 3; }
    else if address == 0x5104 { s.mmc5_exram_mode = value & 3; }
    else if address == 0x5105 { s.mmc5_nt_mapping = value; }
    else if address == 0x5106 { s.mmc5_fill_tile = value; }
    else if address == 0x5107 { s.mmc5_fill_attr = value & 3; }
    else if address >= 0x5113 && address <= 0x5117 {
        s.mmc5_prg[address - 0x5113] = value;
    } else if address >= 0x5120 && address <= 0x5127 {
        s.mmc5_chr_spr[address - 0x5120] = ((s.mmc5_chr_upper as u16) << 8) | (value as u16);
        s.mmc5_chr_last_bg = false;
    } else if address >= 0x5128 && address <= 0x512B {
        s.mmc5_chr_bg[address - 0x5128] = ((s.mmc5_chr_upper as u16) << 8) | (value as u16);
        s.mmc5_chr_last_bg = true;
    } else if address == 0x5130 { s.mmc5_chr_upper = value & 3; }
    else if address == 0x5200 { s.mmc5_split_control = value; }
    else if address == 0x5201 { s.mmc5_split_scroll = value; }
    else if address == 0x5202 { s.mmc5_split_bank = value; }
    else if address == 0x5203 { s.mmc5_irq_target = value; }
    else if address == 0x5204 {
        s.mmc5_irq_enabled = (value & 0x80) != 0;
        s.irq_pending = s.mmc5_irq_pending && s.mmc5_irq_enabled;
    }
    else if address == 0x5205 { s.mmc5_mul_a = value; }
    else if address == 0x5206 { s.mmc5_mul_b = value; }
}
// The MMC5 detects scanline boundaries from PPU nametable fetch
// sequences. The current Goose PPU exposes dot positions, so we use the
// equivalent visible-line cycle-4 event. Mid-line PPUMASK changes and the
// three-equal-nametable-read reset edge still require finer modelling.
fn mmc5_render_tick(s: State&, scanline: i32, dot: i32, rendering: bool) {
    if s.id != 5 { return; }
    if !rendering || scanline < 0 || scanline >= 240 {
        s.mmc5_in_frame = false;
        s.mmc5_irq_counter = 0;
        s.mmc5_irq_pending = false;
        s.irq_pending = false;
        return;
    }
    if dot != 4 { return; }
    if !s.mmc5_in_frame {
        s.mmc5_in_frame = true;
        s.mmc5_irq_counter = 0;
    } else {
        s.mmc5_irq_counter++;
        if s.mmc5_irq_target != 0 && s.mmc5_irq_counter == s.mmc5_irq_target {
            s.mmc5_irq_pending = true;
        }
    }
    s.irq_pending = s.mmc5_irq_pending && s.mmc5_irq_enabled;
}
fn mmc5_status_read(s: State&, open_bus: u8) -> u8 {
    let value = (open_bus & 0x3F) |
                (if s.mmc5_in_frame { 0x40 as u8 } else { 0 }) |
                (if s.mmc5_irq_pending { 0x80 as u8 } else { 0 });
    s.mmc5_irq_pending = false;
    s.irq_pending = false;
    return value;
}
fn mmc5_register_read(s: const State&, address: u16, open_bus: u8) -> u8 {
    let product = (s.mmc5_mul_a as u16) * (s.mmc5_mul_b as u16);
    if address == 0x5205 { return product as u8; }
    if address == 0x5206 { return (product >> 8) as u8; }
    return open_bus;
}
fn mmc5_chr_index(s: const State&, address: u16, chr_size: i64, background: bool) -> i32 {
    let count1: i32 = if chr_size > 0 { (chr_size/1024) as i32 } else { 8 };
    if count1 <= 0 { return -1; }
    let slot = (address / 1024) as i32;
    if background && s.mmc5_exram_mode == 1 {
        let bank4 = ((s.mmc5_chr_upper as i32) << 6) |
                    ((s.mmc5_extattr_latch & 0x3F) as i32);
        return ((bank4*4 + (slot & 3)) % count1)*1024 +
               ((address & 0x03FF) as i32);
    }
    let mode = s.mmc5_chr_mode as i32;
    let group: i32 = 8 >> mode;
    // Background four-register set is mirrored across both pattern halves.
    // In 8 KiB mode it still uses register $512B, and the lower three
    // PPU address bits continue to select an individual 1 KiB window.
    var bank: i32 = 0;
    if background {
        let reg: i32 = if group >= 4 { 3 } else {
            ((slot % 4) / group)*group + group - 1
        };
        bank = s.mmc5_chr_bg[reg] as i32;
    } else {
        let reg: i32 = (slot / group)*group + group - 1;
        bank = s.mmc5_chr_spr[reg] as i32;
    }
    return (((bank & (~(group-1))) + (slot & (group-1))) % count1)*1024 +
           ((address & 0x03FF) as i32);
}
// Active CHR bank output reflects the address driven by the RP2C02.
// In 4 KiB mode PPU A12 chooses $A000 or $C000; in 8 KiB mode only
// the even bank at $A000 is wired through. Bit 4 goes to SNROM RAM /CE.
fn mmc1_update_wram_ce(s: State&) {
    if !s.mmc1_snrom { return; }
    let active = if (s.mmc1_control & 0x10) != 0 && s.mmc1_ppu_a12 {
        s.mmc1_chr1
    } else { s.mmc1_chr0 };
    s.mmc1_wram_ce_disabled = (active & 0x10) != 0;
}
fn prg_ram_access(s: const State&) -> bool {
    // FME-7 uses a ROM/RAM select and separate /CE gate at $6000.
    if s.id == 5 { return true; }
    if s.id == 69 { return (s.fme_bank6000 & 0xC0) == 0xC0; }
    if is_vrc(s.id) {
        if is_vrc2(s) { return s.id == 25 && s.submapper == 3; }
        return s.vrc_wram_enabled;
    }
    if s.id == 1 {
        return (s.mmc1_prg & 0x10) == 0 &&
               (!s.mmc1_snrom || !s.mmc1_wram_ce_disabled);
    }
    return s.id != 4 || s.prg_ram_enabled;
}
fn prg_ram_writable(s: const State&) -> bool {
    if s.id == 5 { return mmc5_ram_writable(s); }
    if s.id == 69 { return (s.fme_bank6000 & 0xC0) == 0xC0; }
    if is_vrc(s.id) {
        if is_vrc2(s) { return s.id == 25 && s.submapper == 3; }
        return s.vrc_wram_enabled;
    }
    if s.id == 4 { return s.prg_ram_enabled && !s.prg_ram_write_protect; }
    return s.id != 1 || ((s.mmc1_prg & 0x10) == 0 &&
           (!s.mmc1_snrom || !s.mmc1_wram_ce_disabled));
}
fn prg_index(s: const State&, address: u16, prg_size: i64) -> i32 {
    if prg_size <= 0 || address < 0x8000 { return -1; }
    let count8 = (prg_size / 8192) as i32;
    if count8 <= 0 { return -1; }
    let slot = ((address - 0x8000) / 8192) as i32;
    let offset8 = (address & 0x1FFF) as i32;
    if s.id == 28 {
        // Action 53: outer bank selects the current 32 KiB region, while
        // the selected inner bank supplies 1..4 bits for larger regions.
        let a14 = ((address >> 14) & 1) as i32;
        let mode = (s.action53_mode >> 2) & 3;
        let size = ((s.action53_mode >> 4) & 3) as i32;
        let outer = (s.action53_outer as i32)*2;
        let mask = (2 << size)-1;
        let fixed = mode >= 2 && ((mode ^ (a14 as u8)) & 3) == 2;
        let selected = if fixed { outer | a14 }
                       else if mode < 2 { (s.action53_inner as i32)*2 | a14 }
                       else { s.action53_inner as i32 };
        let real_mask = if fixed { 1 } else { mask };
        let bank16 = (outer & ~real_mask) | (selected & real_mask);
        return (((bank16 % (count8/2))*16384) + ((address & 0x3FFF) as i32)) as i32;
    }
    if s.id == 5 {
        if mmc5_prg_is_ram(s, address) { return -1; }
        return (mmc5_prg_bank(s, address) % count8)*8192 + offset8;
    }
    if is_vrc(s.id) {
        var bank: i32 = 0;
        if slot == 0 { bank = if !is_vrc2(s) && s.vrc_swap { count8-2 } else { s.vrc_prg0 as i32 }; }
        else if slot == 1 { bank = s.vrc_prg1 as i32; }
        else if slot == 2 { bank = if !is_vrc2(s) && s.vrc_swap { s.vrc_prg0 as i32 } else { count8-2 }; }
        else { bank = count8-1; }
        return (bank % count8)*8192 + offset8;
    }
    if s.id == 69 {
        let bank = if slot == 3 { count8 - 1 } else { (s.fme_prg[slot] & 0x3F) as i32 };
        return (bank % count8)*8192 + offset8;
    }
    if s.id == 4 {
        let mode = (s.select & 0x40) != 0;
        var bank: i32 = 0;
        if slot == 3 { bank = count8-1; }
        else if slot == 2 { bank = if mode { s.bank[6] as i32 } else { count8-2 }; }
        else if slot == 1 { bank = s.bank[7] as i32; }
        else { bank = if mode { count8-2 } else { s.bank[6] as i32 }; }
        return (bank % count8)*8192 + offset8;
    }
    if s.id == 9 || s.id == 10 {
        if s.id == 9 {
            let bank = if slot == 0 { s.prg_bank as i32 } else { count8 - 4 + slot };
            return (bank % count8)*8192 + offset8;
        }
        let count16 = count8 / 2;
        let bank16 = if slot < 2 { s.prg_bank as i32 } else { count16 - 1 };
        return (bank16 % count16)*16384 + ((address & 0x3FFF) as i32);
    }
    if s.id == 1 {
        let count16 = count8 / 2;
        let mode = (s.mmc1_control >> 2) & 3;
        let chosen = (s.mmc1_prg & 0x0F) as i32;
        // SUROM/SXROM connect CHR A16 to PRG A18 when 512 KiB of
        // PRG-ROM and CHR-RAM are fitted. The fixed bank stays within
        // the currently selected 256 KiB half, not globally at bank 31.
        let outer: i32 = if s.mmc1_outer_prg && (s.mmc1_chr0 & 0x10) != 0 { 16 } else { 0 };
        var bank16: i32 = 0;
        if mode <= 1 { bank16 = outer + (chosen & ~1) + (slot / 2); }
        else if mode == 2 { bank16 = outer + (if slot < 2 { 0 } else { chosen }); }
        else { bank16 = outer + (if slot < 2 { chosen } else { 15 }); }
        return (bank16 % count16)*16384 + ((address & 0x3FFF) as i32);
    }
    if s.id == 2 || s.id == 70 || s.id == 71 || s.id == 78 {
        let count16 = count8 / 2;
        let bank16 = if slot < 2 { s.prg_bank as i32 } else { count16 - 1 };
        return (bank16 % count16)*16384 + ((address & 0x3FFF) as i32);
    }
    if s.id == 7 || s.id == 11 || s.id == 34 || s.id == 66 {
        // A 16 KiB AxROM test board mirrors its single bank across both
        // CPU windows; avoid modulo zero on this otherwise-valid layout.
        if count8 == 2 { return ((address & 0x3FFF) as i32); }
        let count32 = count8 / 4;
        return ((s.prg_bank as i32) % count32)*32768 + ((address & 0x7FFF) as i32);
    }
    // NROM-368: 2 KiB iNES padding precedes 46 KiB of contiguous ROM,
    // mapped at $4800-$FFFF (the $4800-$7FFF range is handled by bus).
    if s.id == 0 && prg_size == 49152 {
        return (address as i32) - 0x4000;
    }
    let mask: i32 = if count8 == 2 { 0x3FFF } else { 0x7FFF };
    return ((address - 0x8000) as i32) & mask;
}
fn chr_index_fetch(s: const State&, address: u16, chr_size: i64, background: bool) -> i32 {
    if s.id == 5 { return mmc5_chr_index(s, address, chr_size, background); }
    return chr_index(s, address, chr_size);
}
fn chr_index(s: const State&, address: u16, chr_size: i64) -> i32 {
    let count1: i32 = if chr_size == 0 { if s.id == 13 { 16 } else if s.id == 28 { 32 } else { 8 } }
                      else { (chr_size/1024) as i32 };
    if count1 == 0 { return -1; }
    let slot: i32 = (address / 1024) as i32;
    var bank1: i32 = slot;
    if s.id == 28 {
        bank1 = ((s.action53_chr as i32)*8) + slot;
    } else if is_vrc(s.id) {
        bank1 = s.vrc_chr[slot] as i32;
        // VRC2a does not connect CHR A0; its banking is 2-KiB stepped.
        if s.id == 22 { bank1 = bank1 >> 1; }
    } else if s.id == 69 { bank1 = s.fme_chr[slot] as i32; }
    else if s.id == 4 {
        let reverse = (s.select & 0x80) != 0;
        if (!reverse && slot < 4) || (reverse && slot >= 4) {
            let paired_slot: i32 = if reverse { slot-4 } else { slot };
            let reg = if paired_slot < 2 { 0 } else { 1 };
            bank1 = ((s.bank[reg] & 0xFE) as i32) + (paired_slot & 1);
        } else {
            let fine_slot: i32 = if reverse { slot } else { slot-4 };
            bank1 = s.bank[fine_slot+2] as i32;
        }
    } else if s.id == 1 {
        if (s.mmc1_control & 0x10) != 0 {
            let bank4 = if slot < 4 { s.mmc1_chr0 } else { s.mmc1_chr1 };
            bank1 = (bank4 as i32)*4 + (slot & 3);
        } else { bank1 = ((s.mmc1_chr0 & 0x1E) as i32)*4 + slot; }
    } else if s.id == 3 || s.id == 11 || s.id == 66 || s.id == 70 || s.id == 78 {
        bank1 = (s.chr_bank as i32)*8 + slot;
    } else if s.id == 13 {
        bank1 = if slot < 4 { slot } else { (s.chr_bank as i32)*4 + (slot & 3) };
    } else if s.id == 34 && chr_size > 8192 {
        bank1 = (if slot < 4 { s.chr_bank as i32 } else { s.chr_bank1 as i32 })*4 + (slot & 3);
    } else if s.id == 9 || s.id == 10 {
        let chosen = if slot < 4 { s.latch_banks[s.latch0] }
                     else { s.latch_banks[2 + s.latch1] };
        bank1 = (chosen as i32)*4 + (slot & 3);
    }
    return (bank1 % count1)*1024 + ((address & 0x03FF) as i32);
}
// MMC2/MMC4 change the CHR latch *after* the triggering pattern read;
// the triggering byte is fetched with the previous mapping.
fn chr_read_observe(s: State&, address: u16) {
    if s.id != 9 && s.id != 10 { return; }
    if (s.id == 9 && address == 0x0FD8) ||
       (s.id == 10 && (address & 0x1FF8) == 0x0FD8) { s.latch0 = 0; }
    else if (s.id == 9 && address == 0x0FE8) ||
            (s.id == 10 && (address & 0x1FF8) == 0x0FE8) { s.latch0 = 1; }
    else if (address & 0x1FF8) == 0x1FD8 { s.latch1 = 0; }
    else if (address & 0x1FF8) == 0x1FE8 { s.latch1 = 1; }
}
// Called for CPU writes at $8000-$FFFF. Changes to $A000 are ignored by
// four-screen boards at the memory dispatcher.
fn cpu_write(s: State&, address: u16, data: u8, cycle: u64, chr_size: i64) {
    if s.id == 28 {
        let reg = s.action53_select;
        if reg == 0 { s.action53_chr = data & 3; }
        else if reg == 1 { s.action53_inner = data & 15; }
        else if reg == 2 { s.action53_mode = data & 0x3F; }
        else {
            // Preserve all eight bits: A53 hardware supports up to 8 MiB
            // PRG ROM. Smaller media naturally leave high lines unconnected.
            s.action53_outer = data;
        }
        if reg < 2 && (s.action53_mode & 2) == 0 {
            s.action53_mode = (s.action53_mode & 0xFE) | ((data >> 4) & 1);
        }
        s.mirror_mode = (s.action53_mode & 3) as i32;
        return;
    }
    if s.id == 5 { return; } // MMC5 registers are at $5000-$5FFF.
    if s.id == 69 {
        if address < 0xA000 { s.fme_command = data & 15; }
        else if address < 0xC000 {
            let command = s.fme_command;
            if command < 8 { s.fme_chr[command] = data; }
            else if command == 8 { s.fme_bank6000 = data; }
            else if command <= 11 { s.fme_prg[command - 9] = data & 0x3F; }
            else if command == 12 {
                // FME-7 order: 0=horizontal, 1=vertical, 2=1scA, 3=1scB.
                s.mirror_mode = if (data & 3)==0 { 3 } else if (data & 3)==1 { 2 }
                                else if (data & 3)==2 { 0 } else { 1 };
            } else if command == 13 {
                s.fme_irq_control = data;
                s.irq_pending = false;
            } else if command == 14 {
                s.fme_irq_count = (s.fme_irq_count & 0xFF00) | (data as u16);
            } else {
                s.fme_irq_count = (s.fme_irq_count & 0x00FF) | ((data as u16) << 8);
            }
        }
        return;
    }
    if is_vrc(s.id) { vrc_write(s, address, data); return; }
    if s.id == 1 {
        if (data & 0x80) != 0 {
            s.mmc1_shift = 0x10;
            s.mmc1_control |= 0x0C;
            mmc1_update_wram_ce(s);
            s.mmc1_last_write = cycle;
            s.mmc1_has_write = true;
            return;
        }
        if s.mmc1_has_write && cycle == s.mmc1_last_write + 1 { return; }
        s.mmc1_last_write = cycle;
        s.mmc1_has_write = true;
        let final_bit = (s.mmc1_shift & 1) != 0;
        s.mmc1_shift = (s.mmc1_shift >> 1) | ((data & 1) << 4);
        if final_bit {
            let reg = (address >> 13) & 3;
            if reg == 0 { s.mmc1_control = s.mmc1_shift; }
            else if reg == 1 { s.mmc1_chr0 = s.mmc1_shift; }
            else if reg == 2 { s.mmc1_chr1 = s.mmc1_shift; }
            else { s.mmc1_prg = s.mmc1_shift; }
            s.mmc1_shift = 0x10;
            mmc1_update_wram_ce(s);
        }
        return;
    }
    if s.id == 2 { s.prg_bank = data; return; }
    if s.id == 13 { s.chr_bank = data & 3; return; }
    if s.id == 70 { s.prg_bank = data >> 4; s.chr_bank = data & 15; return; }
    if s.id == 78 {
        s.prg_bank = data & 7;
        s.chr_bank = data >> 4;
        s.mirror_mode = if s.mapper78_hv {
            if (data & 8) != 0 { 2 } else { 3 }
        } else { if (data & 8) != 0 { 1 } else { 0 } };
        return;
    }
    if s.id == 3 { s.chr_bank = data; return; }
    if s.id == 7 {
        s.prg_bank = data & 7;
        s.mirror_mode = if (data & 0x10) != 0 { 1 } else { 0 };
        return;
    }
    if s.id == 11 { s.prg_bank = data & 3; s.chr_bank = data >> 4; return; }
    if s.id == 66 { s.prg_bank = data >> 4; s.chr_bank = data & 3; return; }
    if s.id == 34 {
        if chr_size == 0 { s.prg_bank = data; }
        return;
    }
    if s.id == 71 {
        if address >= 0xC000 { s.prg_bank = data & 0x0F; }
        else if address >= 0x9000 && address < 0xA000 && s.submapper == 1 {
            s.mirror_mode = if (data & 0x10) != 0 { 1 } else { 0 };
        }
        return;
    }
    if s.id == 9 || s.id == 10 {
        if address >= 0xA000 && address < 0xB000 { s.prg_bank = data; }
        else if address >= 0xB000 && address < 0xF000 {
            s.latch_banks[(address >> 12) - 0xB] = data & 0x1F;
        } else if address >= 0xF000 { s.mirror_mode = if (data & 1) == 0 { 2 } else { 3 }; }
        return;
    }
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
fn cpu_write_low(s: State&, address: u16, data: u8, chr_size: i64) {
    if s.id == 28 && address >= 0x5000 && address < 0x6000 {
        s.action53_select = (data & 0x80) >> 6 | (data & 1);
    }
    // NINA-001 bank latches are mapped over RAM at $7FFD-$7FFF.
    if is_vrc(s.id) && is_vrc2(s) && address < 0x7000 {
        // The VRC2 serial EEPROM interface became a 1-bit cart latch.
        s.vrc_latch = data & 1;
    }
    if s.id == 34 && chr_size != 0 {
        if address == 0x7FFD { s.prg_bank = data; }
        else if address == 0x7FFE { s.chr_bank = data; }
        else if address == 0x7FFF { s.chr_bank1 = data; }
    }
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
    if s.id == 1 && s.mmc1_snrom {
        // The MMC1 CHR selection logic sees PPU A12 throughout nametable,
        // sprite and background fetches, not only explicit CHR reads.
        s.mmc1_ppu_a12 = (address & 0x1000) != 0;
        mmc1_update_wram_ce(s);
        return;
    }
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

// The Sunsoft FME-7 IRQ is a CPU-cycle counter, independent of PPU A12.
// It can continue running while IRQ output is disabled and sets the level
// when an enabled decrement underflows from $0000 to $FFFF.
fn cpu_tick(s: State&) {
    if is_vrc(s.id) && !is_vrc2(s) && (s.vrc_irq_control & 2) != 0 {
        var clock = (s.vrc_irq_control & 4) != 0;
        if !clock {
            s.vrc_irq_prescaler -= 3;
            if s.vrc_irq_prescaler <= 0 {
                s.vrc_irq_prescaler += 341;
                clock = true;
            }
        }
        if clock {
            if s.vrc_irq_counter == 0xFF {
                s.vrc_irq_counter = s.vrc_irq_latch;
                s.irq_pending = true;
            } else { s.vrc_irq_counter++; }
        }
    }
    if s.id != 69 || (s.fme_irq_control & 0x80) == 0 { return; }
    let expired = s.fme_irq_count == 0;
    s.fme_irq_count = if expired { 0xFFFF } else { s.fme_irq_count - 1 };
    if expired && (s.fme_irq_control & 1) != 0 { s.irq_pending = true; }
}
// FME-7 $6000 window supports banked PRG-ROM or PRG-RAM or an open bus.
fn prg_low_index(s: const State&, address: u16, prg_size: i64) -> i32 {
    if s.id != 69 || address < 0x6000 || address >= 0x8000 ||
       (s.fme_bank6000 & 0x40) != 0 || prg_size <= 0 { return -1; }
    let count8 = (prg_size / 8192) as i32;
    return (((s.fme_bank6000 & 0x3F) as i32) % count8)*8192 + ((address & 0x1FFF) as i32);
}
