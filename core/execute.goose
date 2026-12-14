// RP2A03/6502 instruction interpreter in Goose. Includes documented and
// undocumented opcodes and observable dummy reads at selected micro-ops.
// Instruction steps remain batched: the long-term goal is full per-cycle
// CPU/APU/PPU and DMA arbitration.
import core.machine;
import core.bus;
import core.timing;
namespace execute;

struct Decoded { action: i32 = 0, mode: i32 = 0, cycles: u8 = 0, page: bool = false }

fn decode(op: u8) -> Decoded {
    return match op {
        0x00 => Decoded { action: 11, mode: 0, cycles: 7, page: false }, // BRK imp
        0x01 => Decoded { action: 35, mode: 10, cycles: 6, page: false }, // ORA izx
        0x05 => Decoded { action: 35, mode: 3, cycles: 3, page: false }, // ORA zp
        0x06 => Decoded { action: 3, mode: 3, cycles: 5, page: false }, // ASL zp
        0x08 => Decoded { action: 37, mode: 0, cycles: 3, page: false }, // PHP imp
        0x09 => Decoded { action: 35, mode: 2, cycles: 2, page: false }, // ORA imm
        0x0A => Decoded { action: 3, mode: 1, cycles: 2, page: false }, // ASL acc
        0x0D => Decoded { action: 35, mode: 6, cycles: 4, page: false }, // ORA abs
        0x0E => Decoded { action: 3, mode: 6, cycles: 6, page: false }, // ASL abs
        0x10 => Decoded { action: 10, mode: 12, cycles: 2, page: false }, // BPL rel
        0x11 => Decoded { action: 35, mode: 11, cycles: 5, page: true }, // ORA izy
        0x15 => Decoded { action: 35, mode: 4, cycles: 4, page: false }, // ORA zpx
        0x16 => Decoded { action: 3, mode: 4, cycles: 6, page: false }, // ASL zpx
        0x18 => Decoded { action: 14, mode: 0, cycles: 2, page: false }, // CLC imp
        0x19 => Decoded { action: 35, mode: 8, cycles: 4, page: true }, // ORA aby
        0x1D => Decoded { action: 35, mode: 7, cycles: 4, page: true }, // ORA abx
        0x1E => Decoded { action: 3, mode: 7, cycles: 7, page: false }, // ASL abx
        0x20 => Decoded { action: 29, mode: 6, cycles: 6, page: false }, // JSR abs
        0x21 => Decoded { action: 2, mode: 10, cycles: 6, page: false }, // AND izx
        0x24 => Decoded { action: 7, mode: 3, cycles: 3, page: false }, // BIT zp
        0x25 => Decoded { action: 2, mode: 3, cycles: 3, page: false }, // AND zp
        0x26 => Decoded { action: 40, mode: 3, cycles: 5, page: false }, // ROL zp
        0x28 => Decoded { action: 39, mode: 0, cycles: 4, page: false }, // PLP imp
        0x29 => Decoded { action: 2, mode: 2, cycles: 2, page: false }, // AND imm
        0x2A => Decoded { action: 40, mode: 1, cycles: 2, page: false }, // ROL acc
        0x2C => Decoded { action: 7, mode: 6, cycles: 4, page: false }, // BIT abs
        0x2D => Decoded { action: 2, mode: 6, cycles: 4, page: false }, // AND abs
        0x2E => Decoded { action: 40, mode: 6, cycles: 6, page: false }, // ROL abs
        0x30 => Decoded { action: 8, mode: 12, cycles: 2, page: false }, // BMI rel
        0x31 => Decoded { action: 2, mode: 11, cycles: 5, page: true }, // AND izy
        0x35 => Decoded { action: 2, mode: 4, cycles: 4, page: false }, // AND zpx
        0x36 => Decoded { action: 40, mode: 4, cycles: 6, page: false }, // ROL zpx
        0x38 => Decoded { action: 45, mode: 0, cycles: 2, page: false }, // SEC imp
        0x39 => Decoded { action: 2, mode: 8, cycles: 4, page: true }, // AND aby
        0x3D => Decoded { action: 2, mode: 7, cycles: 4, page: true }, // AND abx
        0x3E => Decoded { action: 40, mode: 7, cycles: 7, page: false }, // ROL abx
        0x40 => Decoded { action: 42, mode: 0, cycles: 6, page: false }, // RTI imp
        0x41 => Decoded { action: 24, mode: 10, cycles: 6, page: false }, // EOR izx
        0x45 => Decoded { action: 24, mode: 3, cycles: 3, page: false }, // EOR zp
        0x46 => Decoded { action: 33, mode: 3, cycles: 5, page: false }, // LSR zp
        0x48 => Decoded { action: 36, mode: 0, cycles: 3, page: false }, // PHA imp
        0x49 => Decoded { action: 24, mode: 2, cycles: 2, page: false }, // EOR imm
        0x4A => Decoded { action: 33, mode: 1, cycles: 2, page: false }, // LSR acc
        0x4C => Decoded { action: 28, mode: 6, cycles: 3, page: false }, // JMP abs
        0x4D => Decoded { action: 24, mode: 6, cycles: 4, page: false }, // EOR abs
        0x4E => Decoded { action: 33, mode: 6, cycles: 6, page: false }, // LSR abs
        0x50 => Decoded { action: 12, mode: 12, cycles: 2, page: false }, // BVC rel
        0x51 => Decoded { action: 24, mode: 11, cycles: 5, page: true }, // EOR izy
        0x55 => Decoded { action: 24, mode: 4, cycles: 4, page: false }, // EOR zpx
        0x56 => Decoded { action: 33, mode: 4, cycles: 6, page: false }, // LSR zpx
        0x58 => Decoded { action: 16, mode: 0, cycles: 2, page: false }, // CLI imp
        0x59 => Decoded { action: 24, mode: 8, cycles: 4, page: true }, // EOR aby
        0x5D => Decoded { action: 24, mode: 7, cycles: 4, page: true }, // EOR abx
        0x5E => Decoded { action: 33, mode: 7, cycles: 7, page: false }, // LSR abx
        0x60 => Decoded { action: 43, mode: 0, cycles: 6, page: false }, // RTS imp
        0x61 => Decoded { action: 1, mode: 10, cycles: 6, page: false }, // ADC izx
        0x65 => Decoded { action: 1, mode: 3, cycles: 3, page: false }, // ADC zp
        0x66 => Decoded { action: 41, mode: 3, cycles: 5, page: false }, // ROR zp
        0x68 => Decoded { action: 38, mode: 0, cycles: 4, page: false }, // PLA imp
        0x69 => Decoded { action: 1, mode: 2, cycles: 2, page: false }, // ADC imm
        0x6A => Decoded { action: 41, mode: 1, cycles: 2, page: false }, // ROR acc
        0x6C => Decoded { action: 28, mode: 9, cycles: 5, page: false }, // JMP ind
        0x6D => Decoded { action: 1, mode: 6, cycles: 4, page: false }, // ADC abs
        0x6E => Decoded { action: 41, mode: 6, cycles: 6, page: false }, // ROR abs
        0x70 => Decoded { action: 13, mode: 12, cycles: 2, page: false }, // BVS rel
        0x71 => Decoded { action: 1, mode: 11, cycles: 5, page: true }, // ADC izy
        0x75 => Decoded { action: 1, mode: 4, cycles: 4, page: false }, // ADC zpx
        0x76 => Decoded { action: 41, mode: 4, cycles: 6, page: false }, // ROR zpx
        0x78 => Decoded { action: 47, mode: 0, cycles: 2, page: false }, // SEI imp
        0x79 => Decoded { action: 1, mode: 8, cycles: 4, page: true }, // ADC aby
        0x7D => Decoded { action: 1, mode: 7, cycles: 4, page: true }, // ADC abx
        0x7E => Decoded { action: 41, mode: 7, cycles: 7, page: false }, // ROR abx
        0x81 => Decoded { action: 48, mode: 10, cycles: 6, page: false }, // STA izx
        0x84 => Decoded { action: 50, mode: 3, cycles: 3, page: false }, // STY zp
        0x85 => Decoded { action: 48, mode: 3, cycles: 3, page: false }, // STA zp
        0x86 => Decoded { action: 49, mode: 3, cycles: 3, page: false }, // STX zp
        0x88 => Decoded { action: 23, mode: 0, cycles: 2, page: false }, // DEY imp
        0x8A => Decoded { action: 54, mode: 0, cycles: 2, page: false }, // TXA imp
        0x8C => Decoded { action: 50, mode: 6, cycles: 4, page: false }, // STY abs
        0x8D => Decoded { action: 48, mode: 6, cycles: 4, page: false }, // STA abs
        0x8E => Decoded { action: 49, mode: 6, cycles: 4, page: false }, // STX abs
        0x90 => Decoded { action: 4, mode: 12, cycles: 2, page: false }, // BCC rel
        0x91 => Decoded { action: 48, mode: 11, cycles: 6, page: false }, // STA izy
        0x94 => Decoded { action: 50, mode: 4, cycles: 4, page: false }, // STY zpx
        0x95 => Decoded { action: 48, mode: 4, cycles: 4, page: false }, // STA zpx
        0x96 => Decoded { action: 49, mode: 5, cycles: 4, page: false }, // STX zpy
        0x98 => Decoded { action: 56, mode: 0, cycles: 2, page: false }, // TYA imp
        0x99 => Decoded { action: 48, mode: 8, cycles: 5, page: false }, // STA aby
        0x9A => Decoded { action: 55, mode: 0, cycles: 2, page: false }, // TXS imp
        0x9D => Decoded { action: 48, mode: 7, cycles: 5, page: false }, // STA abx
        0xA0 => Decoded { action: 32, mode: 2, cycles: 2, page: false }, // LDY imm
        0xA1 => Decoded { action: 30, mode: 10, cycles: 6, page: false }, // LDA izx
        0xA2 => Decoded { action: 31, mode: 2, cycles: 2, page: false }, // LDX imm
        0xA4 => Decoded { action: 32, mode: 3, cycles: 3, page: false }, // LDY zp
        0xA5 => Decoded { action: 30, mode: 3, cycles: 3, page: false }, // LDA zp
        0xA6 => Decoded { action: 31, mode: 3, cycles: 3, page: false }, // LDX zp
        0xA8 => Decoded { action: 52, mode: 0, cycles: 2, page: false }, // TAY imp
        0xA9 => Decoded { action: 30, mode: 2, cycles: 2, page: false }, // LDA imm
        0xAA => Decoded { action: 51, mode: 0, cycles: 2, page: false }, // TAX imp
        0xAC => Decoded { action: 32, mode: 6, cycles: 4, page: false }, // LDY abs
        0xAD => Decoded { action: 30, mode: 6, cycles: 4, page: false }, // LDA abs
        0xAE => Decoded { action: 31, mode: 6, cycles: 4, page: false }, // LDX abs
        0xB0 => Decoded { action: 5, mode: 12, cycles: 2, page: false }, // BCS rel
        0xB1 => Decoded { action: 30, mode: 11, cycles: 5, page: true }, // LDA izy
        0xB4 => Decoded { action: 32, mode: 4, cycles: 4, page: false }, // LDY zpx
        0xB5 => Decoded { action: 30, mode: 4, cycles: 4, page: false }, // LDA zpx
        0xB6 => Decoded { action: 31, mode: 5, cycles: 4, page: false }, // LDX zpy
        0xB8 => Decoded { action: 17, mode: 0, cycles: 2, page: false }, // CLV imp
        0xB9 => Decoded { action: 30, mode: 8, cycles: 4, page: true }, // LDA aby
        0xBA => Decoded { action: 53, mode: 0, cycles: 2, page: false }, // TSX imp
        0xBC => Decoded { action: 32, mode: 7, cycles: 4, page: true }, // LDY abx
        0xBD => Decoded { action: 30, mode: 7, cycles: 4, page: true }, // LDA abx
        0xBE => Decoded { action: 31, mode: 8, cycles: 4, page: true }, // LDX aby
        0xC0 => Decoded { action: 20, mode: 2, cycles: 2, page: false }, // CPY imm
        0xC1 => Decoded { action: 18, mode: 10, cycles: 6, page: false }, // CMP izx
        0xC4 => Decoded { action: 20, mode: 3, cycles: 3, page: false }, // CPY zp
        0xC5 => Decoded { action: 18, mode: 3, cycles: 3, page: false }, // CMP zp
        0xC6 => Decoded { action: 21, mode: 3, cycles: 5, page: false }, // DEC zp
        0xC8 => Decoded { action: 27, mode: 0, cycles: 2, page: false }, // INY imp
        0xC9 => Decoded { action: 18, mode: 2, cycles: 2, page: false }, // CMP imm
        0xCA => Decoded { action: 22, mode: 0, cycles: 2, page: false }, // DEX imp
        0xCC => Decoded { action: 20, mode: 6, cycles: 4, page: false }, // CPY abs
        0xCD => Decoded { action: 18, mode: 6, cycles: 4, page: false }, // CMP abs
        0xCE => Decoded { action: 21, mode: 6, cycles: 6, page: false }, // DEC abs
        0xD0 => Decoded { action: 9, mode: 12, cycles: 2, page: false }, // BNE rel
        0xD1 => Decoded { action: 18, mode: 11, cycles: 5, page: true }, // CMP izy
        0xD5 => Decoded { action: 18, mode: 4, cycles: 4, page: false }, // CMP zpx
        0xD6 => Decoded { action: 21, mode: 4, cycles: 6, page: false }, // DEC zpx
        0xD8 => Decoded { action: 15, mode: 0, cycles: 2, page: false }, // CLD imp
        0xD9 => Decoded { action: 18, mode: 8, cycles: 4, page: true }, // CMP aby
        0xDD => Decoded { action: 18, mode: 7, cycles: 4, page: true }, // CMP abx
        0xDE => Decoded { action: 21, mode: 7, cycles: 7, page: false }, // DEC abx
        0xE0 => Decoded { action: 19, mode: 2, cycles: 2, page: false }, // CPX imm
        0xE1 => Decoded { action: 44, mode: 10, cycles: 6, page: false }, // SBC izx
        0xE4 => Decoded { action: 19, mode: 3, cycles: 3, page: false }, // CPX zp
        0xE5 => Decoded { action: 44, mode: 3, cycles: 3, page: false }, // SBC zp
        0xE6 => Decoded { action: 25, mode: 3, cycles: 5, page: false }, // INC zp
        0xE8 => Decoded { action: 26, mode: 0, cycles: 2, page: false }, // INX imp
        0xE9 => Decoded { action: 44, mode: 2, cycles: 2, page: false }, // SBC imm
        0xEA => Decoded { action: 34, mode: 0, cycles: 2, page: false }, // NOP imp
        0xEC => Decoded { action: 19, mode: 6, cycles: 4, page: false }, // CPX abs
        0xED => Decoded { action: 44, mode: 6, cycles: 4, page: false }, // SBC abs
        0xEE => Decoded { action: 25, mode: 6, cycles: 6, page: false }, // INC abs
        0xF0 => Decoded { action: 6, mode: 12, cycles: 2, page: false }, // BEQ rel
        0xF1 => Decoded { action: 44, mode: 11, cycles: 5, page: true }, // SBC izy
        0xF5 => Decoded { action: 44, mode: 4, cycles: 4, page: false }, // SBC zpx
        0xF6 => Decoded { action: 25, mode: 4, cycles: 6, page: false }, // INC zpx
        0xF8 => Decoded { action: 46, mode: 0, cycles: 2, page: false }, // SED imp
        0xF9 => Decoded { action: 44, mode: 8, cycles: 4, page: true }, // SBC aby
        0xFD => Decoded { action: 44, mode: 7, cycles: 4, page: true }, // SBC abx
        0xFE => Decoded { action: 25, mode: 7, cycles: 7, page: false }, // INC abx
        0x03 => Decoded { action: 57, mode: 10, cycles: 8, page: false }, // undocumented
        0x04 => Decoded { action: 34, mode: 3, cycles: 3, page: false }, // undocumented
        0x07 => Decoded { action: 57, mode: 3, cycles: 5, page: false }, // undocumented
        0x0B => Decoded { action: 65, mode: 2, cycles: 2, page: false }, // undocumented
        0x0C => Decoded { action: 34, mode: 6, cycles: 4, page: false }, // undocumented
        0x0F => Decoded { action: 57, mode: 6, cycles: 6, page: false }, // undocumented
        0x13 => Decoded { action: 57, mode: 11, cycles: 8, page: false }, // undocumented
        0x14 => Decoded { action: 34, mode: 4, cycles: 4, page: false }, // undocumented
        0x17 => Decoded { action: 57, mode: 4, cycles: 6, page: false }, // undocumented
        0x1A => Decoded { action: 34, mode: 0, cycles: 2, page: false }, // undocumented
        0x1B => Decoded { action: 57, mode: 8, cycles: 7, page: false }, // undocumented
        0x1C => Decoded { action: 34, mode: 7, cycles: 4, page: true }, // undocumented
        0x1F => Decoded { action: 57, mode: 7, cycles: 7, page: false }, // undocumented
        0x23 => Decoded { action: 58, mode: 10, cycles: 8, page: false }, // undocumented
        0x27 => Decoded { action: 58, mode: 3, cycles: 5, page: false }, // undocumented
        0x2B => Decoded { action: 65, mode: 2, cycles: 2, page: false }, // undocumented
        0x2F => Decoded { action: 58, mode: 6, cycles: 6, page: false }, // undocumented
        0x33 => Decoded { action: 58, mode: 11, cycles: 8, page: false }, // undocumented
        0x34 => Decoded { action: 34, mode: 4, cycles: 4, page: false }, // undocumented
        0x37 => Decoded { action: 58, mode: 4, cycles: 6, page: false }, // undocumented
        0x3A => Decoded { action: 34, mode: 0, cycles: 2, page: false }, // undocumented
        0x3B => Decoded { action: 58, mode: 8, cycles: 7, page: false }, // undocumented
        0x3C => Decoded { action: 34, mode: 7, cycles: 4, page: true }, // undocumented
        0x3F => Decoded { action: 58, mode: 7, cycles: 7, page: false }, // undocumented
        0x43 => Decoded { action: 59, mode: 10, cycles: 8, page: false }, // undocumented
        0x44 => Decoded { action: 34, mode: 3, cycles: 3, page: false }, // undocumented
        0x47 => Decoded { action: 59, mode: 3, cycles: 5, page: false }, // undocumented
        0x4B => Decoded { action: 66, mode: 2, cycles: 2, page: false }, // undocumented
        0x4F => Decoded { action: 59, mode: 6, cycles: 6, page: false }, // undocumented
        0x53 => Decoded { action: 59, mode: 11, cycles: 8, page: false }, // undocumented
        0x54 => Decoded { action: 34, mode: 4, cycles: 4, page: false }, // undocumented
        0x57 => Decoded { action: 59, mode: 4, cycles: 6, page: false }, // undocumented
        0x5A => Decoded { action: 34, mode: 0, cycles: 2, page: false }, // undocumented
        0x5B => Decoded { action: 59, mode: 8, cycles: 7, page: false }, // undocumented
        0x5C => Decoded { action: 34, mode: 7, cycles: 4, page: true }, // undocumented
        0x5F => Decoded { action: 59, mode: 7, cycles: 7, page: false }, // undocumented
        0x63 => Decoded { action: 60, mode: 10, cycles: 8, page: false }, // undocumented
        0x64 => Decoded { action: 34, mode: 3, cycles: 3, page: false }, // undocumented
        0x67 => Decoded { action: 60, mode: 3, cycles: 5, page: false }, // undocumented
        0x6B => Decoded { action: 67, mode: 2, cycles: 2, page: false }, // undocumented
        0x6F => Decoded { action: 60, mode: 6, cycles: 6, page: false }, // undocumented
        0x73 => Decoded { action: 60, mode: 11, cycles: 8, page: false }, // undocumented
        0x74 => Decoded { action: 34, mode: 4, cycles: 4, page: false }, // undocumented
        0x77 => Decoded { action: 60, mode: 4, cycles: 6, page: false }, // undocumented
        0x7A => Decoded { action: 34, mode: 0, cycles: 2, page: false }, // undocumented
        0x7B => Decoded { action: 60, mode: 8, cycles: 7, page: false }, // undocumented
        0x7C => Decoded { action: 34, mode: 7, cycles: 4, page: true }, // undocumented
        0x7F => Decoded { action: 60, mode: 7, cycles: 7, page: false }, // undocumented
        0x80 => Decoded { action: 34, mode: 2, cycles: 2, page: false }, // undocumented
        0x82 => Decoded { action: 34, mode: 2, cycles: 2, page: false }, // undocumented
        0x83 => Decoded { action: 61, mode: 10, cycles: 6, page: false }, // undocumented
        0x87 => Decoded { action: 61, mode: 3, cycles: 3, page: false }, // undocumented
        0x89 => Decoded { action: 34, mode: 2, cycles: 2, page: false }, // undocumented
        0x8B => Decoded { action: 68, mode: 2, cycles: 2, page: false }, // undocumented
        0x8F => Decoded { action: 61, mode: 6, cycles: 4, page: false }, // undocumented
        0x93 => Decoded { action: 71, mode: 11, cycles: 6, page: false }, // undocumented
        0x97 => Decoded { action: 61, mode: 5, cycles: 4, page: false }, // undocumented
        0x9B => Decoded { action: 74, mode: 8, cycles: 5, page: false }, // undocumented
        0x9C => Decoded { action: 73, mode: 7, cycles: 5, page: false }, // undocumented
        0x9E => Decoded { action: 72, mode: 8, cycles: 5, page: false }, // undocumented
        0x9F => Decoded { action: 71, mode: 8, cycles: 5, page: false }, // undocumented
        0xA3 => Decoded { action: 62, mode: 10, cycles: 6, page: false }, // undocumented
        0xA7 => Decoded { action: 62, mode: 3, cycles: 3, page: false }, // undocumented
        0xAB => Decoded { action: 69, mode: 2, cycles: 2, page: false }, // undocumented
        0xAF => Decoded { action: 62, mode: 6, cycles: 4, page: false }, // undocumented
        0xB3 => Decoded { action: 62, mode: 11, cycles: 5, page: true }, // undocumented
        0xB7 => Decoded { action: 62, mode: 5, cycles: 4, page: false }, // undocumented
        0xBB => Decoded { action: 75, mode: 8, cycles: 4, page: true }, // undocumented
        0xBF => Decoded { action: 62, mode: 8, cycles: 4, page: true }, // undocumented
        0xC2 => Decoded { action: 34, mode: 2, cycles: 2, page: false }, // undocumented
        0xC3 => Decoded { action: 63, mode: 10, cycles: 8, page: false }, // undocumented
        0xC7 => Decoded { action: 63, mode: 3, cycles: 5, page: false }, // undocumented
        0xCB => Decoded { action: 70, mode: 2, cycles: 2, page: false }, // undocumented
        0xCF => Decoded { action: 63, mode: 6, cycles: 6, page: false }, // undocumented
        0xD3 => Decoded { action: 63, mode: 11, cycles: 8, page: false }, // undocumented
        0xD4 => Decoded { action: 34, mode: 4, cycles: 4, page: false }, // undocumented
        0xD7 => Decoded { action: 63, mode: 4, cycles: 6, page: false }, // undocumented
        0xDA => Decoded { action: 34, mode: 0, cycles: 2, page: false }, // undocumented
        0xDB => Decoded { action: 63, mode: 8, cycles: 7, page: false }, // undocumented
        0xDC => Decoded { action: 34, mode: 7, cycles: 4, page: true }, // undocumented
        0xDF => Decoded { action: 63, mode: 7, cycles: 7, page: false }, // undocumented
        0xE2 => Decoded { action: 34, mode: 2, cycles: 2, page: false }, // undocumented
        0xE3 => Decoded { action: 64, mode: 10, cycles: 8, page: false }, // undocumented
        0xE7 => Decoded { action: 64, mode: 3, cycles: 5, page: false }, // undocumented
        0xEB => Decoded { action: 44, mode: 2, cycles: 2, page: false }, // undocumented
        0xEF => Decoded { action: 64, mode: 6, cycles: 6, page: false }, // undocumented
        0xF3 => Decoded { action: 64, mode: 11, cycles: 8, page: false }, // undocumented
        0xF4 => Decoded { action: 34, mode: 4, cycles: 4, page: false }, // undocumented
        0xF7 => Decoded { action: 64, mode: 4, cycles: 6, page: false }, // undocumented
        0xFA => Decoded { action: 34, mode: 0, cycles: 2, page: false }, // undocumented
        0xFB => Decoded { action: 64, mode: 8, cycles: 7, page: false }, // undocumented
        0xFC => Decoded { action: 34, mode: 7, cycles: 4, page: true }, // undocumented
        0xFF => Decoded { action: 64, mode: 7, cycles: 7, page: false }, // undocumented
        _ => Decoded {},
    };
}

fn flag(m: machine::State&, mask: u8, enabled: bool) {
    if enabled { m.cpu_state.p |= mask; } else { m.cpu_state.p &= ~mask; }
}
fn has(m: machine::State&, mask: u8) -> bool { (m.cpu_state.p & mask) != 0 }
fn nz(m: machine::State&, value: u8) {
    flag(m, 2, value == 0);
    flag(m, 0x80, (value & 0x80) != 0);
}
fn fetch8(m: machine::State&) -> u8 {
    let value = timing::cpu_read(m, m.cpu_state.pc);
    m.cpu_state.pc++;
    return value;
}
fn fetch16(m: machine::State&) -> u16 {
    let lo = fetch8(m) as u16;
    let hi = fetch8(m) as u16;
    return lo | (hi << 8);
}
fn read16(m: machine::State&, address: u16) -> u16 {
    let lo = timing::cpu_read(m, address) as u16;
    let hi = timing::cpu_read(m, address + 1) as u16;
    return lo | (hi << 8);
}
fn read16_zp(m: machine::State&, address: u8) -> u16 {
    let lo = timing::cpu_read(m, address as u16) as u16;
    let hi = timing::cpu_read(m, (address + 1) as u16) as u16;
    return lo | (hi << 8);
}
fn push(m: machine::State&, value: u8) {
    timing::cpu_write(m, 0x0100 | (m.cpu_state.sp as u16), value);
    m.cpu_state.sp--;
}
fn pop(m: machine::State&) -> u8 {
    m.cpu_state.sp++;
    return timing::cpu_read(m, 0x0100 | (m.cpu_state.sp as u16));
}
fn push16(m: machine::State&, value: u16) {
    push(m, (value >> 8) as u8);
    push(m, value as u8);
}
fn pop16(m: machine::State&) -> u16 {
    let lo = pop(m) as u16;
    let hi = pop(m) as u16;
    return (hi << 8) | lo;
}
fn interrupt(m: machine::State&, vector: u16, is_brk: bool) {
    push16(m, m.cpu_state.pc);
    let status = (m.cpu_state.p | 0x20) | (if is_brk { 0x10 } else { 0 });
    push(m, status);
    flag(m, 4, true);
    // The vector bus address is not committed until the stack-push
    // portion of interrupt entry finishes. An NMI edge arriving while
    // BRK or IRQ is pushing its stack frame hijacks the *vector*, but
    // does not change the already-pushed PC or BRK flag.
    var chosen_vector = vector;
    if vector == 0xFFFE && m.cpu_state.nmi_pending && m.nmi_sync_delay == 0 {
        chosen_vector = 0xFFFA;
        m.cpu_state.nmi_pending = false;
    }
    m.cpu_state.pc = read16(m, chosen_vector);
    // A new edge cannot be polled again during an interrupt
    // vector fetch. The handler executes its first opcode first.
    m.interrupt_poll_inhibit_once = chosen_vector == 0xFFFE && m.cpu_state.nmi_pending;
}
fn reset(m: machine::State&) {
    m.cpu_state.pc = (bus::read(m, 0xFFFC) as u16) | ((bus::read(m, 0xFFFD) as u16) << 8);
    m.clocked_bus_cycles = 0;
    m.cpu_state.halted = false;
    m.cpu_state.illegal_opcode = 0;
    m.cpu_state.irq_mask_sampled = has(m, 4);
}
fn add(m: machine::State&, value: u8) {
    let a = m.cpu_state.a;
    let total = (a as u16) + (value as u16) + (if has(m, 1) { 1 } else { 0 });
    let result = total as u8;
    flag(m, 1, total > 255);
    flag(m, 0x40, (~(a ^ value) & (a ^ result) & 0x80) != 0);
    m.cpu_state.a = result;
    nz(m, result);
}
fn compare(m: machine::State&, lhs: u8, rhs: u8) {
    let result: u8 = lhs - rhs;
    flag(m, 1, lhs >= rhs);
    nz(m, result);
}
fn shift(m: machine::State&, action: i32, value: u8) -> u8 {
    var result = value;
    let old_carry = has(m, 1);
    if action == 3 { flag(m, 1, (value & 0x80) != 0); result = value << 1; }
    if action == 33 { flag(m, 1, (value & 1) != 0); result = value >> 1; }
    if action == 40 {
        flag(m, 1, (value & 0x80) != 0);
        result = (value << 1) | (if old_carry { 1 } else { 0 });
    }
    if action == 41 {
        flag(m, 1, (value & 1) != 0);
        result = (value >> 1) | (if old_carry { 0x80 } else { 0 });
    }
    nz(m, result);
    return result;
}

// Taken branches do a real throwaway read from the PC, then a second
// read at the uncorrected page address if the displacement crosses a page.
// This is externally observable when a branch straddles memory-mapped I/O.
fn branch(m: machine::State&, condition: bool, displacement: u16, opcode_irq_line: bool) -> u8 {
    m.irq_poll_override_valid = true;
    m.irq_poll_override_line = opcode_irq_line;
    if !condition { return 0; }
    let old_pc = m.cpu_state.pc;
    let ignored = timing::cpu_read(m, old_pc);
    let irq_after_branch_dummy = m.irq_level_latest;
    let delta: i32 = if displacement < 128 { displacement as i32 } else { (displacement as i32) - 256 };
    let target: u16 = ((old_pc as i32) + delta) as u16;
    m.cpu_state.pc = target;
    if (old_pc & 0xFF00) != (target & 0xFF00) {
        let ignored_crossing = timing::cpu_read(m, (old_pc & 0xFF00) | (target & 0x00FF));
        // Page-crossing taken branches perform an additional IRQ poll
        // before the final high-byte correction cycle.
        m.irq_poll_override_line = m.irq_poll_override_line || irq_after_branch_dummy;
        return 2;
    }
    return 1;
}

// Executes one opcode or services one pending interrupt.
// Returns scheduled CPU cycles (not a micro-operation trace).
fn step(m: machine::State&) -> u8 {
    if m.cpu_state.halted || !m.loaded { return 0; }
    m.clocked_bus_cycles = 0;
    m.dmc_extra_cycles = 0;
    m.dmc_halt_in_instruction = false;
    if m.dma_pending && !m.dma_active {
        // The 2A03 polls IRQ before the RDY-held opcode read. Preserve
        // that poll through the OAM transfer rather than taking an IRQ
        // which first becomes pending during its stalled bus cycles.
        m.dma_held_irq_level = m.irq_level_previous;
        m.dma_pending = false;
        m.dma_active = true;
        m.dma_index = 0;
        m.dma_read_phase = true;
        m.dma_dmc_stall = 0;
        m.dma_dmc_phase = 0;
        m.dma_oam_finished = false;
        // The next CPU read is held by RDY for a HALT cycle. If that
        // HALT begins on GET, an additional PUT alignment clock is needed
        // before OAM's first source GET; OAM $2004 writes use PUT.
        // This selection applies with or without a pending DMC request.
        m.dma_dummy = if (m.apu_state.frame_counter & 1) == 0 { 2 } else { 1 };
        m.dma_stall = 512 + m.dma_dummy;
    }
    if m.dma_active {
        // DMA performs individual read/write cycles inside timing::advance.
        // Return bounded chunks so callers can tick the whole system.
        let slice: u8 = if m.dma_stall > 255 { 255 } else { m.dma_stall as u8 };
        m.cpu_state.cycles += slice;
        return slice;
    }
    // Resume the opcode fetch that OAM's RDY halt suspended. The IRQ
    // decision was made before DMA; a new IRQ is polled on the next opcode.
    if m.dma_index == 256 && !m.dma_active {
        m.irq_poll_override_valid = true;
        m.irq_poll_override_line = m.dma_held_irq_level;
        m.dma_index = 0;
    }
    // IRQ polling at the instruction boundary uses the previous sample of
    // the I flag. CLI/SEI/PLP/RTI therefore take effect one instruction later
    // for an already pending IRQ (NMI has independent edge priority).
    let skip_interrupt_poll = m.interrupt_poll_inhibit_once;
    m.interrupt_poll_inhibit_once = false;
    let sampled_i = m.cpu_state.irq_mask_sampled;
    m.cpu_state.irq_mask_sampled = has(m, 4);
    let nmi_deferred = m.nmi_defer_after_ctrl_write;
    m.nmi_defer_after_ctrl_write = false;
    let polled_irq_line = if m.irq_poll_override_valid {
        m.irq_poll_override_line
    } else { m.irq_level_previous };
    m.irq_poll_override_valid = false;
    if !skip_interrupt_poll && ((m.cpu_state.nmi_pending && m.nmi_sync_delay == 0 && !nmi_deferred) || (polled_irq_line && !sampled_i)) {
        let nmi = m.cpu_state.nmi_pending && m.nmi_sync_delay == 0 && !nmi_deferred;
        if nmi { m.cpu_state.nmi_pending = false; }
        // IRQ/NMI entry performs two dummy PC reads ahead of its stack pushes.
        let discarded1 = timing::cpu_read(m, m.cpu_state.pc);
        let discarded2 = timing::cpu_read(m, m.cpu_state.pc);
        // APU frame IRQ is a level; don't clear it by taking the IRQ.
        interrupt(m, if nmi { 0xFFFA } else { 0xFFFE }, false);
        m.cpu_state.irq_mask_sampled = true;
        let elapsed = 7 + m.dmc_extra_cycles;
        m.cpu_state.cycles += elapsed;
        return elapsed;
    }
    let opcode = fetch8(m);
    // On a non-page-crossing branch this is the only interrupt poll;
    // do not replace it with the IRQ line sampled after the branch dummy read.
    let irq_line_after_opcode = m.irq_level_latest;
    let d = decode(opcode);
    if d.action == 0 {
        m.cpu_state.halted = true;
        m.cpu_state.illegal_opcode = opcode;
        return 0;
    }
    // Every two-cycle implied and accumulator instruction reads the next
    // byte from PC without incrementing it. This is observable with MMIO
    // and open bus even though the value is discarded by the ALU.
    if d.mode == 0 || d.mode == 1 {
        let discarded = timing::cpu_read(m, m.cpu_state.pc);
    }
    var addr: u16 = 0;
    var index_base: u16 = 0;
    var crossed = false;
    var extra: u8 = 0;
    match d.mode {
        2 => { addr = m.cpu_state.pc; m.cpu_state.pc++; },
        3 => { addr = fetch8(m) as u16; },
        4 => { addr = (fetch8(m) + m.cpu_state.x) as u8; },
        5 => { addr = (fetch8(m) + m.cpu_state.y) as u8; },
        6 => {
            if d.action == 29 { // JSR: fetch low, stack dummy read, push return, then fetch high.
                let lo = fetch8(m) as u16;
                let dummy = timing::cpu_read(m, 0x0100 | (m.cpu_state.sp as u16));
                push16(m, m.cpu_state.pc);
                let hi = fetch8(m) as u16;
                addr = lo | (hi << 8);
            } else { addr = fetch16(m); }
        },
        7 => { let base = fetch16(m); index_base = base; addr = base + (m.cpu_state.x as u16);
               crossed = (base & 0xFF00) != (addr & 0xFF00); },
        8 => { let base = fetch16(m); index_base = base; addr = base + (m.cpu_state.y as u16);
               crossed = (base & 0xFF00) != (addr & 0xFF00); },
        9 => { let ptr = fetch16(m);
               let lo = timing::cpu_read(m, ptr) as u16;
               let hi_ptr = (ptr & 0xFF00) | ((ptr + 1) & 0x00FF); // 6502 JMP indirect bug
               addr = lo | ((timing::cpu_read(m, hi_ptr) as u16) << 8); },
        10 => { let zp = fetch8(m); let discarded=timing::cpu_read(m, zp); addr = read16_zp(m, zp + m.cpu_state.x); },
        11 => { let base = read16_zp(m, fetch8(m));
                index_base = base;
                addr = base + (m.cpu_state.y as u16);
                crossed = (base & 0xFF00) != (addr & 0xFF00); },
        12 => { addr = fetch8(m) as u16; },
        _ => {},
    }
    if d.page && crossed { extra++; }
    // NMOS 6502 indexing does a bus read from the uncarried high-byte
    // address. Stores/RMWs always do this, indexed loads do so on crossing.
    let is_write = d.action == 48 || d.action == 49 || d.action == 50 ||
        d.action == 61 || d.action == 71 || d.action == 72 ||
        d.action == 73 || d.action == 74;
    let is_rmw = d.action == 3 || d.action == 21 || d.action == 25 ||
        d.action == 33 || d.action == 40 || d.action == 41 ||
        d.action == 57 || d.action == 58 || d.action == 59 ||
        d.action == 60 || d.action == 63 || d.action == 64;
    if d.mode == 7 || d.mode == 8 || d.mode == 11 {
        // Indexed stores and RMWs require the dummy read even when no
        // page boundary is crossed; indexed loads require it on crossing.
        if is_write || is_rmw || crossed {
            let dummy = (addr & 0x00FF) | ((addr - (if d.mode==7 {m.cpu_state.x as u16} else {m.cpu_state.y as u16})) & 0xFF00);
            let discarded = timing::cpu_read(m, dummy);
        }
    } else if d.mode == 4 || d.mode == 5 {
        // ZP,X / ZP,Y always perform a discarded read from the unindexed ZP.
        let dummy = (addr as u8) - (if d.mode==4 {m.cpu_state.x} else {m.cpu_state.y});
        let discarded = timing::cpu_read(m, dummy);
    }
    var v: u8 = 0;
    let is_memory = d.mode >= 2 && d.mode <= 11;
    if is_memory && d.action != 48 && d.action != 49 &&
       d.action != 50 && d.action != 61 &&
       d.action != 71 && d.action != 72 && d.action != 73 && d.action != 74 &&
       d.action != 28 && d.action != 29 { v = timing::cpu_read(m, addr); }
    match d.action {
        1 => { add(m, v); }, // ADC
        2 => { m.cpu_state.a &= v; nz(m, m.cpu_state.a); }, // AND
        3 => { if d.mode == 1 { m.cpu_state.a = shift(m, d.action, m.cpu_state.a); } else { timing::cpu_write(m, addr, v); timing::cpu_write(m, addr, shift(m, d.action, v)); } }, // ASL
        4 => { extra += branch(m, !has(m,1), addr, irq_line_after_opcode); }, // BCC
        5 => { extra += branch(m, has(m,1), addr, irq_line_after_opcode); }, // BCS
        6 => { extra += branch(m, has(m,2), addr, irq_line_after_opcode); }, // BEQ
        7 => { flag(m, 2, (m.cpu_state.a & v) == 0); flag(m, 0x40, (v & 0x40) != 0); flag(m, 0x80, (v & 0x80) != 0); }, // BIT
        8 => { extra += branch(m, has(m,0x80), addr, irq_line_after_opcode); }, // BMI
        9 => { extra += branch(m, !has(m,2), addr, irq_line_after_opcode); }, // BNE
        10 => { extra += branch(m, !has(m,0x80), addr, irq_line_after_opcode); }, // BPL
        11 => { m.cpu_state.pc++; interrupt(m, 0xFFFE, true); }, // BRK
        12 => { extra += branch(m, !has(m,0x40), addr, irq_line_after_opcode); }, // BVC
        13 => { extra += branch(m, has(m,0x40), addr, irq_line_after_opcode); }, // BVS
        14 => { flag(m, 1, false); }, // CLC
        15 => { flag(m, 8, false); }, // CLD
        16 => { flag(m, 4, false); }, // CLI
        17 => { flag(m, 0x40, false); }, // CLV
        18 => { compare(m, m.cpu_state.a, v); }, // CMP
        19 => { compare(m, m.cpu_state.x, v); }, // CPX
        20 => { compare(m, m.cpu_state.y, v); }, // CPY
        21 => { timing::cpu_write(m, addr, v); v--; timing::cpu_write(m, addr, v); nz(m, v); }, // DEC
        22 => { m.cpu_state.x--; nz(m, m.cpu_state.x); }, // DEX
        23 => { m.cpu_state.y--; nz(m, m.cpu_state.y); }, // DEY
        24 => { m.cpu_state.a ^= v; nz(m, m.cpu_state.a); }, // EOR
        25 => { timing::cpu_write(m, addr, v); v++; timing::cpu_write(m, addr, v); nz(m, v); }, // INC
        26 => { m.cpu_state.x++; nz(m, m.cpu_state.x); }, // INX
        27 => { m.cpu_state.y++; nz(m, m.cpu_state.y); }, // INY
        28 => { m.cpu_state.pc = addr; }, // JMP
        29 => { m.cpu_state.pc = addr; }, // JSR (stack operations in addressing-mode sequence)
        30 => { m.cpu_state.a = v; nz(m, v); }, // LDA
        31 => { m.cpu_state.x = v; nz(m, v); }, // LDX
        32 => { m.cpu_state.y = v; nz(m, v); }, // LDY
        33 => { if d.mode == 1 { m.cpu_state.a = shift(m, d.action, m.cpu_state.a); } else { timing::cpu_write(m, addr, v); timing::cpu_write(m, addr, shift(m, d.action, v)); } }, // LSR
        34 => {  }, // NOP
        35 => { m.cpu_state.a |= v; nz(m, m.cpu_state.a); }, // ORA
        36 => { push(m, m.cpu_state.a); }, // PHA
        37 => { push(m, m.cpu_state.p | 0x30); }, // PHP
        38 => { let ignored = timing::cpu_read(m, 0x0100 | (m.cpu_state.sp as u16)); m.cpu_state.a = pop(m); nz(m, m.cpu_state.a); }, // PLA
        39 => { let ignored = timing::cpu_read(m, 0x0100 | (m.cpu_state.sp as u16)); m.cpu_state.p = (pop(m) & 0xEF) | 0x20; }, // PLP
        40 => { if d.mode == 1 { m.cpu_state.a = shift(m, d.action, m.cpu_state.a); } else { timing::cpu_write(m, addr, v); timing::cpu_write(m, addr, shift(m, d.action, v)); } }, // ROL
        41 => { if d.mode == 1 { m.cpu_state.a = shift(m, d.action, m.cpu_state.a); } else { timing::cpu_write(m, addr, v); timing::cpu_write(m, addr, shift(m, d.action, v)); } }, // ROR
        42 => { let dummy_stack=timing::cpu_read(m, 0x0100 | (m.cpu_state.sp as u16)); m.cpu_state.p = (pop(m) & 0xEF) | 0x20; m.cpu_state.irq_mask_sampled = has(m, 4); m.cpu_state.pc = pop16(m); }, // RTI: restored I is visible at penultimate cycle poll
        43 => { let ignored = timing::cpu_read(m, 0x0100 | (m.cpu_state.sp as u16)); m.cpu_state.pc = pop16(m); let discarded = timing::cpu_read(m, m.cpu_state.pc); m.cpu_state.pc++; }, // RTS: final dummy read occurs at stacked return address before PC increment
        44 => { add(m, v ^ 0xFF); }, // SBC
        45 => { flag(m, 1, true); }, // SEC
        46 => { flag(m, 8, true); }, // SED
        47 => { flag(m, 4, true); }, // SEI
        48 => { timing::cpu_write(m, addr, m.cpu_state.a); }, // STA
        49 => { timing::cpu_write(m, addr, m.cpu_state.x); }, // STX
        50 => { timing::cpu_write(m, addr, m.cpu_state.y); }, // STY
        51 => { m.cpu_state.x = m.cpu_state.a; nz(m, m.cpu_state.x); }, // TAX
        52 => { m.cpu_state.y = m.cpu_state.a; nz(m, m.cpu_state.y); }, // TAY
        53 => { m.cpu_state.x = m.cpu_state.sp; nz(m, m.cpu_state.x); }, // TSX
        54 => { m.cpu_state.a = m.cpu_state.x; nz(m, m.cpu_state.a); }, // TXA
        55 => { m.cpu_state.sp = m.cpu_state.x; }, // TXS
        56 => { m.cpu_state.a = m.cpu_state.y; nz(m, m.cpu_state.a); }, // TYA
        // Undocumented RP2A03/6502 instruction families. Not game-specific.
        // RMW bus accesses include the original-value dummy write, although
        // opcode bus accesses are still batched rather than cycle-scheduled.
        57 => { let n = shift(m, 3, v); timing::cpu_write(m, addr, v); timing::cpu_write(m, addr, n); m.cpu_state.a |= n; nz(m, m.cpu_state.a); }, // SLO
        58 => { let n = shift(m, 40, v); timing::cpu_write(m, addr, v); timing::cpu_write(m, addr, n); m.cpu_state.a &= n; nz(m, m.cpu_state.a); }, // RLA
        59 => { let n = shift(m, 33, v); timing::cpu_write(m, addr, v); timing::cpu_write(m, addr, n); m.cpu_state.a ^= n; nz(m, m.cpu_state.a); }, // SRE
        60 => { let n = shift(m, 41, v); timing::cpu_write(m, addr, v); timing::cpu_write(m, addr, n); add(m, n); }, // RRA
        61 => { timing::cpu_write(m, addr, m.cpu_state.a & m.cpu_state.x); }, // SAX
        62 => { m.cpu_state.a = v; m.cpu_state.x = v; nz(m, v); }, // LAX
        63 => { let n:u8 = v - 1; timing::cpu_write(m, addr, v); timing::cpu_write(m, addr, n); compare(m, m.cpu_state.a, n); }, // DCP
        64 => { let n:u8 = v + 1; timing::cpu_write(m, addr, v); timing::cpu_write(m, addr, n); add(m, n ^ 0xFF); }, // ISC
        65 => { m.cpu_state.a &= v; nz(m, m.cpu_state.a); flag(m, 1, has(m, 0x80)); }, // ANC
        66 => { m.cpu_state.a &= v; m.cpu_state.a = shift(m, 33, m.cpu_state.a); }, // ASR/ALR
        67 => { // ARR: AND, ROR, carry = result bit 6, overflow = bits 6 XOR 5.
            m.cpu_state.a &= v;
            let carry = has(m, 1);
            m.cpu_state.a = (m.cpu_state.a >> 1) | (if carry { 0x80 } else { 0 });
            nz(m, m.cpu_state.a);
            flag(m, 1, (m.cpu_state.a & 0x40) != 0);
            flag(m, 0x40, (((m.cpu_state.a >> 6) ^ (m.cpu_state.a >> 5)) & 1) != 0);
        },
        68 => { m.cpu_state.a = (m.cpu_state.a | 0xEE) & m.cpu_state.x & v; nz(m, m.cpu_state.a); }, // ANE: revision-dependent analog behavior
        69 => { // ATX/LAX immediate ($AB): stable 2A03 behavior targeted by instruction suites.
            // Unlike XAA ($8B), this immediate load copies the operand to
            // both A and X, with Z/N derived from the loaded value.
            m.cpu_state.a = v; m.cpu_state.x = v; nz(m, v);
        },
        70 => { let old = m.cpu_state.a & m.cpu_state.x; m.cpu_state.x = old - v; flag(m, 1, old >= v); nz(m, m.cpu_state.x); }, // AXS
        71 => { // AHX: a NMOS 2A03 revision-dependent unstable indexed store.
            // This CPU revision drives the X register (rather than the
            // write-data value) onto the crossed address's high lines.
            // Its write-data mask normally combines A, X and high(base)+1;
            // if DMC RDY halts the store's address cycle, it drives A & X.
            let raw = m.cpu_state.a & m.cpu_state.x;
            let hi = (((index_base >> 8) + 1) & 0xFF) as u8;
            let value = if m.dmc_halt_in_instruction { raw } else {
                m.cpu_state.a & (m.cpu_state.x | 0xF5) & hi
            };
            let dest = if crossed {
                (((((addr >> 8) as u8) & m.cpu_state.x) as u16) << 8) | (addr & 0xFF)
            } else { addr };
            timing::cpu_write(m, dest, value);
        },
        72 => { // SHX: normal mask is high(base)+1, unless DMC halt intervenes.
            let hi = (((index_base >> 8) + 1) & 0xFF) as u8;
            let value = if m.dmc_halt_in_instruction { m.cpu_state.x } else { m.cpu_state.x & hi };
            let dest = if crossed {
                (((((addr >> 8) as u8) & m.cpu_state.x) as u16) << 8) | (addr & 0xFF)
            } else { addr };
            timing::cpu_write(m, dest, value);
        },
        73 => { // SHY: address-line mask uses Y on page crossing.
            let hi = (((index_base >> 8) + 1) & 0xFF) as u8;
            let value = if m.dmc_halt_in_instruction { m.cpu_state.y } else { m.cpu_state.y & hi };
            let dest = if crossed {
                (((((addr >> 8) as u8) & m.cpu_state.y) as u16) << 8) | (addr & 0xFF)
            } else { addr };
            timing::cpu_write(m, dest, value);
        },
        74 => { // TAS/SHS also copies A & X to SP.
            m.cpu_state.sp = m.cpu_state.a & m.cpu_state.x;
            let hi = (((index_base >> 8) + 1) & 0xFF) as u8;
            let value = if m.dmc_halt_in_instruction { m.cpu_state.sp } else {
                m.cpu_state.a & (m.cpu_state.x | 0xF5) & hi
            };
            let dest = if crossed {
                (((((addr >> 8) as u8) & m.cpu_state.x) as u16) << 8) | (addr & 0xFF)
            } else { addr };
            timing::cpu_write(m, dest, value);
        },
        75 => { m.cpu_state.sp &= v; m.cpu_state.a=m.cpu_state.sp; m.cpu_state.x=m.cpu_state.sp; nz(m, m.cpu_state.a); }, // LAE/LAS
        _ => {},
    }
    m.cpu_state.p |= 0x20;
    let elapsed = d.cycles + extra + m.dmc_extra_cycles;
    m.cpu_state.cycles += elapsed;
    m.cpu_state.instructions++;
    return elapsed;
}
