namespace cpu;

// RP2A03 6502 CPU state. Decimal flag is stored, but ADC/SBC are always binary.
struct State {
    a: u8 = 0,
    x: u8 = 0,
    y: u8 = 0,
    sp: u8 = 0xFD,
    p: u8 = 0x24,
    pc: u16 = 0,
    cycles: u64 = 0,
    instructions: u64 = 0,
    nmi_pending: bool = false,
    irq_pending: bool = false,
    // IRQ is polled using I from the previous instruction boundary.
    irq_mask_sampled: bool = true,
    halted: bool = false,
    illegal_opcode: u8 = 0,
}

fn reset(s: State&) {
    s.a = 0; s.x = 0; s.y = 0;
    s.sp = 0xFD; s.p = 0x24; s.pc = 0;
    s.cycles = 0; s.instructions = 0;
    s.nmi_pending = false; s.irq_pending = false;
    s.irq_mask_sampled = true;
    s.halted = false; s.illegal_opcode = 0;
}
