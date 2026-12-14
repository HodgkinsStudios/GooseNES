namespace apu;

// RP2A03 APU sound-core foundation, fully written in Goose:
// pulse envelopes, duty/timers, length counters and sweep; triangle
// linear counter/sequencer; noise envelope/LFSR and 4/5-step frame clocks.
// DMC sample fetching and playback are modeled; high-fidelity OAM/DMC
// arbitration, per-chip analog filtering refinements remain; native SDL3 audio output is connected.
let LENGTHS: u8[32] = [10,254,20,2,40,4,80,6,160,8,60,10,14,12,26,14,
                        12,16,24,18,48,20,96,22,192,24,72,26,16,28,32,30];
let NOISE_PERIODS: u16[16] = [4,8,16,32,64,96,128,160,202,254,380,508,762,1016,2034,4068];
let DMC_PERIODS: u16[16] = [428,380,340,320,286,254,226,214,190,160,142,128,106,84,72,54];
let DUTY_TABLE: u8[4] = [0x02,0x06,0x1E,0xF9];

struct Pulse {
    enabled: bool = false,
    duty: u8 = 0,
    sequence: u8 = 0,
    period: u16 = 0,
    timer: u16 = 0,
    length: u8 = 0,
    halt: bool = false,
    constant_volume: bool = false,
    volume: u8 = 0,
    envelope_start: bool = false,
    envelope_divider: u8 = 0,
    envelope_decay: u8 = 0,
    sweep_enabled: bool = false,
    sweep_period: u8 = 0,
    sweep_negate: bool = false,
    sweep_shift: u8 = 0,
    sweep_reload: bool = false,
    sweep_divider: u8 = 0,
}
struct Triangle {
    enabled: bool = false,
    control: bool = false,
    length: u8 = 0,
    linear_reload_value: u8 = 0,
    linear: u8 = 0,
    linear_reload_flag: bool = false,
    period: u16 = 0,
    timer: u16 = 0,
    sequence: u8 = 0,
}
struct Noise {
    enabled: bool = false,
    halt: bool = false,
    constant_volume: bool = false,
    volume: u8 = 0,
    envelope_start: bool = false,
    envelope_divider: u8 = 0,
    envelope_decay: u8 = 0,
    length: u8 = 0,
    mode: bool = false,
    period: u16 = 4,
    timer: u16 = 0,
    shift: u16 = 1,
}
struct State {
    frame_counter: u64 = 0,
    // Optional full-CPU-clock DAC integration, enabled only by a host audio
    // consumer. 48-kHz snapshots miss high-frequency LFSR transitions;
    // integrating physical ticks before downsampling prevents noise aliasing.
    analog_capture_enabled: bool = false,
    analog_integral: f64 = 0.0,
    frame_cycle: i32 = 0,
    frame_mode: u8 = 0,
    // Retain the last $4017 register value across a console RESET edge.
    frame_control_latch: u8 = 0,
    frame_irq_inhibit: bool = false,
    frame_irq: bool = false,
    // CPU IRQ output is distinct from the readable $4015.6 flag.
    // The 2A03 briefly exposes the flag at rollover even under IRQ inhibit.
    frame_irq_line: bool = false,
    // Last frame-IRQ assertion can occur on the CPU tick after the
    // 4-step sequencer's 29830-cycle wrap. Distinct from the IRQ line.
    frame_irq_wrap_pulse: bool = false,
    // A $4015 status read only acknowledges frame IRQ at the next
    // CPU GET boundary, not immediately when the register is read.
    frame_irq_clear_delay: i32 = 0,
    frame_reset_delay: i32 = 0,
    pending_frame_mode: u8 = 0,
    // The frame length clock samples the old halt/reload signals if the
    // CPU writes those registers on the same CPU edge. Commit late writes
    // just after that clock, before the next CPU cycle begins.
    deferred_halt_addr: u16 = 0,
    deferred_halt_value: bool = false,
    deferred_reload_addr: u16 = 0,
    deferred_reload_value: u8 = 0,
    status: u8 = 0,
    pulse1: Pulse = Pulse {},
    pulse2: Pulse = Pulse {},
    triangle: Triangle = Triangle {},
    noise: Noise = Noise {},
    dmc_irq: bool = false,
    dmc_control: u8 = 0,
    dmc_level: u8 = 0,
    dmc_address: u8 = 0,
    dmc_length: u8 = 0,
    // DMC output/fetch unit. The sample ROM bus transfer is handled by
    // timing::service_dmc_dma; the APU does not know cartridge memory.
    dmc_current_address: u16 = 0,
    dmc_bytes_remaining: u16 = 0,
    dmc_sample_buffer: u8 = 0,
    dmc_buffer_full: bool = false,
    dmc_shift_register: u8 = 0,
    dmc_bits_remaining: u8 = 8,
    dmc_silent: bool = true,
    dmc_timer: u16 = 0,
    dmc_dma_request: bool = false,
    // DMC load DMA is scheduled for the GET phase in the second following
    // APU cycle. Reload DMA can halt on the first CPU read once requested.
    // Initial-load countdown is two APU PUT phases (four CPU clocks from
    // a GET-phase request, three from a PUT-phase request). A CPU WRITE
    // cannot itself be stalled by the resulting DMA request.
    dmc_dma_wait: i32 = 0,
    // DMC enable/disable register crosses an APU clock-domain gate.
    dmc_4015_enable_wait: i32 = 0,
    // Short-lived refill event from an output-buffer boundary while disabled.
    dmc_disabled_refill_window: i32 = 0,
    dmc_fetches: u32 = 0,
    // Status writes traverse the APU reader-enable domain after the CPU bus edge.
    // DMA can own the CPU bus transiently before a disable reaches the reader.
    // Request is separate from CPU bus arbitration. A CPU bus tick may
    // register a pending claim even if the current CPU operation is a WRITE.
    dmc_arbiter_pending: bool = false,
    dmc_disable_pending: bool = false,
    dmc_disable_delay: i32 = 0,
    implicit_abort_pending: bool = false,
    implicit_abort_active: bool = false,
    dmc_last_fetch_clock: u64 = 0,
    dmc_boundary_blocked: bool = false,
}

fn reset(s: State&) {
    s.frame_counter = 0; s.frame_cycle = 9; s.frame_mode = 0;
    s.analog_capture_enabled = false; s.analog_integral = 0.0;
    s.frame_reset_delay = 0; s.pending_frame_mode = 0; s.frame_control_latch = 0;
    s.deferred_halt_addr = 0; s.deferred_halt_value = false;
    s.deferred_reload_addr = 0; s.deferred_reload_value = 0;
    s.frame_irq = false; s.frame_irq_line = false; s.frame_irq_inhibit = false; s.frame_irq_wrap_pulse = false;
    s.frame_irq_clear_delay = 0;
    s.status = 0;
    s.pulse1 = Pulse {}; s.pulse2 = Pulse {};
    s.triangle = Triangle {}; s.noise = Noise {};
    s.dmc_irq = false; s.dmc_control = 0; s.dmc_level = 0;
    s.dmc_address = 0; s.dmc_length = 0;
    s.dmc_current_address = 0; s.dmc_bytes_remaining = 0;
    s.dmc_sample_buffer = 0; s.dmc_buffer_full = false;
    s.dmc_shift_register = 0; s.dmc_bits_remaining = 8;
    s.dmc_silent = true; s.dmc_timer = 0; s.implicit_abort_pending = false; s.implicit_abort_active = false; s.dmc_last_fetch_clock = 0; s.dmc_boundary_blocked = false;
    s.dmc_dma_request = false; s.dmc_dma_wait = 0; s.dmc_fetches = 0; s.dmc_4015_enable_wait = 0; s.dmc_disabled_refill_window = 0; s.dmc_disable_pending = false; s.dmc_disable_delay = 0; s.dmc_arbiter_pending = false;
}
fn dmc_start_sample(s: State&) {
    s.dmc_current_address = 0xC000 | ((s.dmc_address as u16) << 6);
    s.dmc_bytes_remaining = ((s.dmc_length as u16) << 4) + 1;
}
// This is a request, not a synchronous cartridge read. A real DMA transfer
// waits for CPU read/get cycles; CPU and OAM collision refinements remain.
fn dmc_request(s: State&, initial_load: bool) {
    if s.dmc_bytes_remaining > 0 && !s.dmc_buffer_full && !s.dmc_dma_request && !s.dmc_boundary_blocked &&
       (initial_load || s.dmc_4015_enable_wait == 0) {
        s.dmc_dma_request = true;
        // An initial DMC load waits two APU PUT phases; the CPU/OAM
        // arbiter must observe the complete request window
        // before claiming a CPU read cycle. Steady-state refills have no
        // extra startup wait (their HALT/DUMMY phases are handled by timing).
        s.dmc_dma_wait = if initial_load { 2 } else { 0 };
    }
}
fn dmc_complete_fetch(s: State&, value: u8) {
    if !s.dmc_dma_request || s.dmc_bytes_remaining == 0 { return; }
    s.dmc_sample_buffer = value;
    s.dmc_buffer_full = true;
    s.dmc_dma_request = false;
    s.dmc_dma_wait = 0;
    s.dmc_arbiter_pending = false;
    s.dmc_fetches++;
    s.dmc_last_fetch_clock = s.frame_counter;
    s.dmc_current_address++;
    if s.dmc_current_address == 0 { s.dmc_current_address = 0x8000; }
    s.dmc_bytes_remaining--;
    if s.dmc_bytes_remaining == 0 {
        if (s.dmc_control & 0x40) != 0 { dmc_start_sample(s); }
        else if (s.dmc_control & 0x80) != 0 { s.dmc_irq = true; }
    }
}
fn dmc_tick(s: State&) {
    // Timer output stage steps at the 2A03 CPU clock; DMC rate table is in
    // CPU cycles/bit (not the CPU/2 pulse/noise timer domain).
    if s.dmc_timer > 0 { s.dmc_timer--; }
    else {
        s.dmc_timer = DMC_PERIODS[s.dmc_control & 0x0F] - 1;
        if !s.dmc_silent {
            if (s.dmc_shift_register & 1) != 0 {
                if s.dmc_level <= 125 { s.dmc_level += 2; }
            } else if s.dmc_level >= 2 { s.dmc_level -= 2; }
            s.dmc_shift_register >>= 1;
        }
        s.dmc_bits_remaining--;
        if s.dmc_bits_remaining == 0 {
            s.dmc_bits_remaining = 8;
            if s.implicit_abort_pending { s.implicit_abort_active = true; s.implicit_abort_pending = false; }
            s.dmc_boundary_blocked = s.dmc_fetches > 0 && s.frame_counter - s.dmc_last_fetch_clock <= 1;
            if s.dmc_buffer_full {
                s.dmc_shift_register = s.dmc_sample_buffer;
                s.dmc_buffer_full = false;
                s.dmc_silent = false;
                // The output unit continues clocking even after $4015
                // disables the reader. Record the just-exposed refill edge.
                if (s.status & 0x10) == 0 { s.dmc_disabled_refill_window = 2; }
            } else { s.dmc_silent = true; }
        }
    }
    dmc_request(s, false);
    if s.implicit_abort_active { s.dmc_dma_request = true; s.dmc_dma_wait = 0; }
}
fn envelope_tick_p(p: Pulse&) {
    if p.envelope_start {
        p.envelope_start = false;
        p.envelope_decay = 15;
        p.envelope_divider = p.volume;
    } else if p.envelope_divider > 0 { p.envelope_divider--; }
    else {
        p.envelope_divider = p.volume;
        if p.envelope_decay > 0 { p.envelope_decay--; }
        else if p.halt { p.envelope_decay = 15; }
    }
}
fn envelope_tick_n(n: Noise&) {
    if n.envelope_start {
        n.envelope_start = false;
        n.envelope_decay = 15;
        n.envelope_divider = n.volume;
    } else if n.envelope_divider > 0 { n.envelope_divider--; }
    else {
        n.envelope_divider = n.volume;
        if n.envelope_decay > 0 { n.envelope_decay--; }
        else if n.halt { n.envelope_decay = 15; }
    }
}
fn quarter(s: State&) {
    envelope_tick_p(s.pulse1);
    envelope_tick_p(s.pulse2);
    envelope_tick_n(s.noise);
    if s.triangle.linear_reload_flag { s.triangle.linear = s.triangle.linear_reload_value; }
    else if s.triangle.linear > 0 { s.triangle.linear--; }
    if !s.triangle.control { s.triangle.linear_reload_flag = false; }
}
fn sweep_target(p: Pulse&, first: bool) -> i32 {
    let change = (p.period >> p.sweep_shift) as i32;
    return (p.period as i32) + (if p.sweep_negate {
        -change - (if first { 1 } else { 0 })
    } else { change });
}
fn sweep_tick(p: Pulse&, first: bool) {
    if p.sweep_divider == 0 && p.sweep_enabled && p.sweep_shift != 0 {
        let target = sweep_target(p, first);
        if p.period >= 8 && target <= 0x7FF && target >= 0 { p.period = target as u16; }
    }
    if p.sweep_divider == 0 || p.sweep_reload {
        p.sweep_divider = p.sweep_period;
        p.sweep_reload = false;
    } else { p.sweep_divider--; }
}
fn half(s: State&) {
    if !s.pulse1.halt && s.pulse1.length > 0 { s.pulse1.length--; }
    if !s.pulse2.halt && s.pulse2.length > 0 { s.pulse2.length--; }
    if !s.triangle.control && s.triangle.length > 0 { s.triangle.length--; }
    if !s.noise.halt && s.noise.length > 0 { s.noise.length--; }
    sweep_tick(s.pulse1, true);
    sweep_tick(s.pulse2, false);
}
// A console RESET is not the same as removal of power. It disables
// channels and interrupts but preserves APU programming latches; the last
// $4017 value controls the restarted frame sequencer. The waveform phase
// may be reset while the triangle's control/linear latches remain intact.
fn soft_reset(s: State&) {
    let old=s;
    reset(s);
    // Pulse register banks stay latched after CPU RESET, including the
    // envelope loop/length-halt and sweep configuration.
    s.pulse1.duty=old.pulse1.duty;
    s.pulse1.period=old.pulse1.period;
    s.pulse1.halt=old.pulse1.halt;
    s.pulse1.constant_volume=old.pulse1.constant_volume;
    s.pulse1.volume=old.pulse1.volume;
    s.pulse1.sweep_enabled=old.pulse1.sweep_enabled;
    s.pulse1.sweep_period=old.pulse1.sweep_period;
    s.pulse1.sweep_negate=old.pulse1.sweep_negate;
    s.pulse1.sweep_shift=old.pulse1.sweep_shift;
    s.pulse2.duty=old.pulse2.duty;
    s.pulse2.period=old.pulse2.period;
    s.pulse2.halt=old.pulse2.halt;
    s.pulse2.constant_volume=old.pulse2.constant_volume;
    s.pulse2.volume=old.pulse2.volume;
    s.pulse2.sweep_enabled=old.pulse2.sweep_enabled;
    s.pulse2.sweep_period=old.pulse2.sweep_period;
    s.pulse2.sweep_negate=old.pulse2.sweep_negate;
    s.pulse2.sweep_shift=old.pulse2.sweep_shift;
    s.triangle.control=old.triangle.control;
    s.triangle.linear_reload_value=old.triangle.linear_reload_value;
    s.triangle.period=old.triangle.period;
    s.noise.halt=old.noise.halt;
    s.noise.constant_volume=old.noise.constant_volume;
    s.noise.volume=old.noise.volume;
    s.noise.mode=old.noise.mode;
    s.noise.period=old.noise.period;
    s.dmc_control=old.dmc_control;
    s.dmc_level=old.dmc_level;
    s.dmc_address=old.dmc_address;
    s.dmc_length=old.dmc_length;
    s.frame_control_latch=old.frame_control_latch;
    s.frame_mode=(old.frame_control_latch>>7)&1;
    s.pending_frame_mode=s.frame_mode;
    s.frame_irq_inhibit=(old.frame_control_latch&0x40)!=0;
    // $4015 and all length counters remain cleared on reset. Five-step
    // mode's rewritten $4017 still clocks the quarter/half units.
    if s.frame_mode!=0 {quarter(s);half(s);}
}
fn clock_pulse(p: Pulse&) {
    if p.timer == 0 {
        p.timer = p.period;
        p.sequence = (p.sequence+1)&7;
    } else { p.timer--; }
}
fn clock_triangle(t: Triangle&) {
    if t.timer == 0 {
        t.timer = t.period;
        if t.length > 0 && t.linear > 0 && t.period >= 2 {
            t.sequence = (t.sequence+1)&31;
        }
    } else { t.timer--; }
}
fn clock_noise(n: Noise&) {
    if n.timer == 0 {
        n.timer = n.period;
        let tap: u16 = if n.mode { 6 } else { 1 };
        let feedback = (n.shift & 1) ^ ((n.shift >> tap)&1);
        n.shift = (n.shift >> 1) | (feedback << 14);
    } else { n.timer--; }
}
fn tick(s: State&) {
    if s.dmc_disable_pending {
        if s.dmc_disable_delay > 0 { s.dmc_disable_delay--; }
        if s.dmc_disable_delay == 0 {
            s.dmc_disable_pending = false;
            s.dmc_bytes_remaining = 0;
            s.dmc_dma_request = false;
            s.dmc_dma_wait = 0;
            s.dmc_arbiter_pending = false;
        }
    }
    if s.dmc_disabled_refill_window > 0 { s.dmc_disabled_refill_window--; }
    if s.dmc_dma_wait > 0 && (s.frame_counter & 1) != 0 { s.dmc_dma_wait--; }
    if s.dmc_4015_enable_wait > 0 { s.dmc_4015_enable_wait--; }
    // The pending read acknowledgement takes effect at the next GET
    // phase boundary. Clear before clocking the frame sequencer: the
    // sequencer can immediately set the IRQ again at its assertion edge.
    if s.frame_irq_clear_delay > 0 {
        s.frame_irq_clear_delay--;
        if s.frame_irq_clear_delay == 0 { s.frame_irq = false; s.frame_irq_line = false; }
    }
    s.frame_counter++;
    s.frame_cycle++;
    // The 2A03 applies $4017 frame-sequencer resets after 3/4 CPU cycles.
    // IRQ inhibit is immediate, but the new 4/5-step mode is not.
    if s.frame_reset_delay > 0 {
        s.frame_reset_delay--;
        if s.frame_reset_delay == 0 {
            s.frame_cycle = 0;
            s.frame_irq_wrap_pulse = false;
            s.frame_mode = s.pending_frame_mode;
            if s.frame_mode != 0 { quarter(s); half(s); }
        }
    }
    clock_triangle(s.triangle);
    dmc_tick(s);
    // Pulse and noise timers clock every SECOND CPU cycle.
    if (s.frame_counter & 1) == 0 {
        clock_pulse(s.pulse1);
        clock_pulse(s.pulse2);
        clock_noise(s.noise);
    }
    if s.frame_cycle == 7457 || s.frame_cycle == 14913 ||
       s.frame_cycle == 22371 ||
       (s.frame_mode == 0 && s.frame_cycle == 29829) ||
       (s.frame_mode != 0 && s.frame_cycle == 37281) {
        quarter(s);
        if s.frame_cycle == 14913 || s.frame_cycle == 29829 ||
           s.frame_cycle == 37281 { half(s); }
    }
    // On NTSC 2A03 frame IRQ status is asserted on the last three CPU
    // clocks of the 4-step sequence. The initial two status pulses are
    // readable even with IRQ inhibition; only the line itself is gated.
    if s.frame_mode == 0 && s.frame_cycle >= 29828 {
        if s.frame_cycle <= 29829 { s.frame_irq = true; }
        else { s.frame_irq = !s.frame_irq_inhibit; }
        // The readable $4015.6 flag begins one APU clock before the
        // frame IRQ is presented to the CPU interrupt detector. Keep
        // the physical status pulses independent from CPU IRQ polling.
        s.frame_irq_line = !s.frame_irq_inhibit && s.frame_cycle >= 29829;
        if s.frame_cycle >= 29830 {
            s.frame_cycle = 0;
            s.frame_irq_wrap_pulse = true;
        }
    } else if s.frame_mode == 0 && s.frame_cycle == 1 && s.frame_irq_wrap_pulse {
        // The final status pulse crosses the sequencer wrap boundary.
        // A preceding $4015 read can clear the earlier assertion here;
        // this trailing assertion must still be observable for one tick.
        s.frame_irq_wrap_pulse = false;
        s.frame_irq = !s.frame_irq_inhibit;
        s.frame_irq_line = !s.frame_irq_inhibit;
    } else if s.frame_mode != 0 && s.frame_cycle >= 37282 {
        s.frame_cycle = 0;
    }
    if s.analog_capture_enabled {
        s.analog_integral += sample(s) as f64;
    }
    // The APU length clock precedes register latch updates on a shared
    // CPU edge. Commit these after quarter()/half() has sampled old state.
    if s.deferred_halt_addr==0x4000 {s.pulse1.halt=s.deferred_halt_value;}
    else if s.deferred_halt_addr==0x4004 {s.pulse2.halt=s.deferred_halt_value;}
    else if s.deferred_halt_addr==0x4008 {s.triangle.control=s.deferred_halt_value;}
    else if s.deferred_halt_addr==0x400C {s.noise.halt=s.deferred_halt_value;}
    s.deferred_halt_addr=0;
    if s.deferred_reload_addr==0x4003 {s.pulse1.length=s.deferred_reload_value;}
    else if s.deferred_reload_addr==0x4007 {s.pulse2.length=s.deferred_reload_value;}
    else if s.deferred_reload_addr==0x400B {s.triangle.length=s.deferred_reload_value;}
    else if s.deferred_reload_addr==0x400F {s.noise.length=s.deferred_reload_value;}
    s.deferred_reload_addr=0;
}
// Resolve the only ambiguous register-write phase: a CPU write on the
// same bus edge as the APU half-frame length clock. Other writes retain
// their original immediate timing.
fn half_frame_on_next_cpu_tick(s: const State&) -> bool {
    if s.frame_reset_delay == 1 && s.pending_frame_mode != 0 { return true; }
    let next=s.frame_cycle+1;
    return next==14913 || (s.frame_mode==0 && next==29829) ||
           (s.frame_mode!=0 && next==37281);
}
fn write(s: State&, address: u16, value: u8) {
    match address {
        0x4000 => { s.pulse1.duty=value>>6;
                    if half_frame_on_next_cpu_tick(s) {
                        s.deferred_halt_addr=address; s.deferred_halt_value=(value&0x20)!=0;
                    } else { s.pulse1.halt=(value&0x20)!=0; }
                    s.pulse1.constant_volume=(value&0x10)!=0; s.pulse1.volume=value&15; },
        0x4001 => { s.pulse1.sweep_enabled=(value&0x80)!=0;
                    s.pulse1.sweep_period=(value>>4)&7;
                    s.pulse1.sweep_negate=(value&8)!=0; s.pulse1.sweep_shift=value&7;
                    s.pulse1.sweep_reload=true; },
        0x4002 => { s.pulse1.period=(s.pulse1.period&0x700) | (value as u16); },
        0x4003 => { s.pulse1.period=(s.pulse1.period&0xFF) | (((value&7) as u16)<<8);
                    if half_frame_on_next_cpu_tick(s) {
                        // Ignore a reload into an already running counter
                        // on the simultaneous length-clock edge.
                        if s.pulse1.enabled && s.pulse1.length==0 {
                            s.deferred_reload_addr=address;
                            s.deferred_reload_value=LENGTHS[value>>3];
                        }
                    } else { if s.pulse1.enabled { s.pulse1.length=LENGTHS[value>>3]; } }
                    s.pulse1.sequence=0; s.pulse1.envelope_start=true; },
        0x4004 => { s.pulse2.duty=value>>6;
                    if half_frame_on_next_cpu_tick(s) {
                        s.deferred_halt_addr=address; s.deferred_halt_value=(value&0x20)!=0;
                    } else { s.pulse2.halt=(value&0x20)!=0; }
                    s.pulse2.constant_volume=(value&0x10)!=0; s.pulse2.volume=value&15; },
        0x4005 => { s.pulse2.sweep_enabled=(value&0x80)!=0;
                    s.pulse2.sweep_period=(value>>4)&7;
                    s.pulse2.sweep_negate=(value&8)!=0; s.pulse2.sweep_shift=value&7;
                    s.pulse2.sweep_reload=true; },
        0x4006 => { s.pulse2.period=(s.pulse2.period&0x700) | (value as u16); },
        0x4007 => { s.pulse2.period=(s.pulse2.period&0xFF) | (((value&7) as u16)<<8);
                    if half_frame_on_next_cpu_tick(s) {
                        // Ignore a reload into an already running counter
                        // on the simultaneous length-clock edge.
                        if s.pulse2.enabled && s.pulse2.length==0 {
                            s.deferred_reload_addr=address;
                            s.deferred_reload_value=LENGTHS[value>>3];
                        }
                    } else { if s.pulse2.enabled { s.pulse2.length=LENGTHS[value>>3]; } }
                    s.pulse2.sequence=0; s.pulse2.envelope_start=true; },
        0x4008 => { if half_frame_on_next_cpu_tick(s) {
                        s.deferred_halt_addr=address; s.deferred_halt_value=(value&0x80)!=0;
                    } else { s.triangle.control=(value&0x80)!=0; }
                    s.triangle.linear_reload_value=value&0x7F; },
        0x400A => { s.triangle.period=(s.triangle.period&0x700) | (value as u16); },
        0x400B => { s.triangle.period=(s.triangle.period&0xFF) | (((value&7) as u16)<<8);
                    if half_frame_on_next_cpu_tick(s) {
                        // Ignore a reload into an already running counter
                        // on the simultaneous length-clock edge.
                        if s.triangle.enabled && s.triangle.length==0 {
                            s.deferred_reload_addr=address;
                            s.deferred_reload_value=LENGTHS[value>>3];
                        }
                    } else { if s.triangle.enabled { s.triangle.length=LENGTHS[value>>3]; } }
                    s.triangle.linear_reload_flag=true; },
        0x400C => { if half_frame_on_next_cpu_tick(s) {
                        s.deferred_halt_addr=address; s.deferred_halt_value=(value&0x20)!=0;
                    } else { s.noise.halt=(value&0x20)!=0; }
                    s.noise.constant_volume=(value&0x10)!=0; s.noise.volume=value&15; },
        0x400E => { s.noise.mode=(value&0x80)!=0;
                    s.noise.period=NOISE_PERIODS[value&15]; },
        0x400F => { if half_frame_on_next_cpu_tick(s) {
                        // Ignore a reload into an already running counter
                        // on the simultaneous length-clock edge.
                        if s.noise.enabled && s.noise.length==0 {
                            s.deferred_reload_addr=address;
                            s.deferred_reload_value=LENGTHS[value>>3];
                        }
                    } else { if s.noise.enabled { s.noise.length=LENGTHS[value>>3]; } }
                    s.noise.envelope_start=true; },
        0x4010 => { s.dmc_control=value; if (value&0x80)==0 { s.dmc_irq=false; } },
        0x4011 => { s.dmc_level=value&0x7F; },
        0x4012 => { s.dmc_address=value; },
        0x4013 => { s.dmc_length=value; },
        0x4015 => {
            s.status=value&31;
            s.pulse1.enabled=(value&1)!=0;
            s.pulse2.enabled=(value&2)!=0;
            s.triangle.enabled=(value&4)!=0;
            s.noise.enabled=(value&8)!=0;
            if !s.pulse1.enabled { s.pulse1.length=0; }
            if !s.pulse2.enabled { s.pulse2.length=0; }
            if !s.triangle.enabled { s.triangle.length=0; }
            if !s.noise.enabled { s.noise.length=0; }
            s.dmc_irq=false;
            s.dmc_4015_enable_wait = if (value & 0x10) != 0 { if s.dmc_bytes_remaining == 0 && s.dmc_buffer_full && s.dmc_bits_remaining == 1 && (s.frame_counter & 1) == 0 { 4 } else { 3 } } else { 0 };
            if (value & 0x10) == 0 {
                // Disabling playback stops outstanding bytes but allows the
                // output unit to finish its current shift register.
                if s.dmc_dma_request && !s.dmc_arbiter_pending {
                    // No CPU bus slot has claimed this reader request yet.
                    // The write cancels it rather than delaying the abort.
                    s.dmc_dma_request = false;
                    s.dmc_dma_wait = 0;
                    s.dmc_bytes_remaining = 0;
                    s.dmc_disable_pending = false;
                    s.dmc_disable_delay = 0;
                } else {
                    // A CPU bus slot already claimed the request, or the
                    // reader's output clock may raise one during the pending
                    // disable interval. Cancellation occurs at that gate.
                    s.dmc_disable_pending = true;
                    // The disable strobe is sampled at the next APU gate. If the
                    // output timer is at its terminal two-clock interval,
                    // the reader sees the disable one CPU phase sooner.
                    let early_terminal = ((s.frame_counter & 1) == 0 && s.dmc_timer == 2) ||
                                         ((s.frame_counter & 1) != 0 && s.dmc_timer == 1);
                    s.dmc_disable_delay = (if (s.frame_counter & 1) == 0 { 5 } else { 4 }) -
                                          (if early_terminal { 1 } else { 0 });
                }
            } else if s.dmc_bytes_remaining == 0 || s.dmc_disable_pending {
                if ((s.frame_counter & 1) == 0 && s.dmc_timer == 8) || ((s.frame_counter & 1) != 0 && s.dmc_timer == 7) { s.implicit_abort_pending = true; }
                s.dmc_disable_pending = false;
                s.dmc_disable_delay = 0;
                let reuse_refill = s.dmc_disabled_refill_window > 0;
                s.dmc_disabled_refill_window = 0;
                s.dmc_boundary_blocked = false;
                dmc_start_sample(s);
                // A pending output-unit refill must not restart the load-DMA
                // countdown. The $4015 enable synchronizer still gates it.
                if !reuse_refill { dmc_request(s, true); }
            }
        },
        0x4017 => {
            s.frame_control_latch=value;
            s.pending_frame_mode=(value>>7)&1;
            s.frame_irq_inhibit=(value&0x40)!=0;
            if s.frame_irq_inhibit { s.frame_irq=false; s.frame_irq_line=false; s.frame_irq_clear_delay=0; }
            // A CPU-side $4017 write reaches the sequencer reset 4 clocks
            // after GET, or 3 clocks after PUT, in this bus ordering.
            // The write itself is cycle-located by timing::cpu_write.
            s.frame_reset_delay=if (s.frame_counter&1)==0 { 4 } else { 3 };
        },
        _ => {},
    }
}
fn read_status(s: State&) -> u8 {
    var v: u8 = 0;
    if s.pulse1.length>0 { v|=1; }
    if s.pulse2.length>0 { v|=2; }
    if s.triangle.length>0 { v|=4; }
    if s.noise.length>0 { v|=8; }
    if s.dmc_bytes_remaining > 0 && (s.status & 0x10) != 0 { v|=0x10; }
    if s.frame_irq { v|=0x40; }
    if s.dmc_irq { v|=0x80; }
    // The CPU bus read occurs before its APU tick. With GET on even
    // CPU parity, a GET read clears two ticks later; a PUT read clears
    // one tick later at the transition to GET. This permits double
    // RMW reads of $4015 to observe the phase-dependent flag.
    s.frame_irq_clear_delay = if (s.frame_counter & 1) == 0 || s.frame_irq_wrap_pulse { 2 } else { 1 };
    return v;
}
// Digital unfiltered APU mixer output; core/audio.goose samples and filters it.
fn pulse_level(p: Pulse&, first: bool) -> f32 {
    if p.length == 0 || p.period < 8 || sweep_target(p,first)>0x7FF { return 0.0; }
    if (DUTY_TABLE[p.duty] & ((1 as u8)<<p.sequence)) == 0 { return 0.0; }
    return (if p.constant_volume { p.volume } else { p.envelope_decay }) as f32;
}
fn sample(s: State&) -> f32 {
    let p = pulse_level(s.pulse1,true) + pulse_level(s.pulse2,false);
    var t: f32=0.0;
    if s.triangle.length>0 && s.triangle.linear>0 {
        t = (if s.triangle.sequence<16 { 15-s.triangle.sequence } else { s.triangle.sequence-16 }) as f32;
    }
    let n = if s.noise.length>0 && (s.noise.shift&1)==0 {
        (if s.noise.constant_volume { s.noise.volume } else { s.noise.envelope_decay }) as f32
    } else { 0.0 };
    let pulse_out = if p==0.0 { 0.0 } else { 95.88 / (8128.0/p+100.0) };
    let tnd = t/8227.0 + n/12241.0 + (s.dmc_level as f32)/22638.0;
    let tnd_out = if tnd==0.0 { 0.0 } else { 159.79 / (1.0/tnd+100.0) };
    return pulse_out + tnd_out;
}
