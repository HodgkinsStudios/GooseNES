import core.apu;
import core.fds;
namespace audio;

// NTSC 2A03 CPU clock and host sample rate. Audio is sampled from the
// existing emulated APU state, not a second set of oscillators.
let CPU_HZ: u64 = 1789773;
let OUTPUT_HZ: u64 = 48000;

struct Sampler {
    phase: u64 = 0,
    prev_raw: f32 = 0.0,
    highpass: f32 = 0.0,
    // NTSC NES output includes an analog low-pass around 14 kHz.
    lowpass: f32 = 0.0,
    // Full-rate analog integral since the last host output sample.
    previous_integral: f64 = 0.0,
    previous_cpu_clock: u64 = 0,
    samples: f32[4096] = [0.0; 4096],
    count: i32 = 0,
}

fn reset(s: Sampler&) {
    s.phase = 0;
    s.prev_raw = 0.0;
    s.highpass = 0.0;
    s.lowpass = 0.0;
    s.previous_integral = 0.0;
    s.previous_cpu_clock = 0;
    s.count = 0;
}

// Called after each CPU instruction with the ACTUAL APU-cycle delta, including
// DMC/OAM DMA waits. The APU accumulates its mixed DAC output on every CPU
// clock only while sound is consumed; the host takes an averaged sample at
// 48 kHz, preventing noise LFSR aliasing from instruction-end snapshots.
// The RC output stages remove DC and attenuate ultrasonic content.
fn advance(s: Sampler&, state: apu::State&, elapsed: u64) {
    // Pausing, audio-device reset, or loading another ROM may reset the
    // host sampler without resetting the emulated APU clock. Re-anchor
    // the integral instead of averaging across an entire prior session.
    if !state.analog_capture_enabled || s.previous_cpu_clock == 0 ||
       state.frame_counter < s.previous_cpu_clock {
        state.analog_capture_enabled = true;
        s.previous_integral = state.analog_integral;
        s.previous_cpu_clock = state.frame_counter;
    }
    s.phase += elapsed * OUTPUT_HZ;
    while s.phase >= CPU_HZ {
        s.phase -= CPU_HZ;
        let span = state.frame_counter - s.previous_cpu_clock;
        let raw = if span > 0 {
            ((state.analog_integral - s.previous_integral) / (span as f64)) as f32
        } else { apu::sample(state) };
        s.previous_integral = state.analog_integral;
        s.previous_cpu_clock = state.frame_counter;
        let hp = raw - s.prev_raw + 0.996 * s.highpass;
        s.prev_raw = raw;
        s.highpass = hp;
        // Matched 14-kHz RC time constant at the 48-kHz host sample rate.
        // This is a physical output stage, NOT a noise-channel gain change.
        s.lowpass += 0.840 * (hp - s.lowpass);
        let v = s.lowpass * 2.8;
        if s.count < 4096 {
            s.samples[s.count] = max(-0.98, min(0.98, v));
            s.count++;
        }
    }
}

fn flush(s: Sampler&) { s.count = 0; }

fn advance_fds(s: Sampler&, state: apu::State&, disk: fds::State&, elapsed: u64) {
    // Pausing, audio-device reset, or loading another ROM may reset the
    // host sampler without resetting the emulated APU clock. Re-anchor
    // the integral instead of averaging across an entire prior session.
    if !state.analog_capture_enabled || s.previous_cpu_clock == 0 ||
       state.frame_counter < s.previous_cpu_clock {
        state.analog_capture_enabled = true;
        s.previous_integral = state.analog_integral;
        s.previous_cpu_clock = state.frame_counter;
    }
    s.phase += elapsed * OUTPUT_HZ;
    while s.phase >= CPU_HZ {
        s.phase -= CPU_HZ;
        let span = state.frame_counter - s.previous_cpu_clock;
        let apu_raw = if span > 0 {
            ((state.analog_integral - s.previous_integral) / (span as f64)) as f32
        } else { apu::sample(state) };
        s.previous_integral = state.analog_integral;
        s.previous_cpu_clock = state.frame_counter;
        let raw = apu_raw + fds::sample(disk);
        let hp = raw - s.prev_raw + 0.996*s.highpass;
        s.prev_raw = raw; s.highpass = hp;
        s.lowpass += 0.840*(hp-s.lowpass);
        let value = s.lowpass*2.8;
        if s.count < 4096 {
            s.samples[s.count] = max(-0.98, min(0.98, value));
            s.count++;
        }
    }
}
