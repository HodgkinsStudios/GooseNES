import core.apu;
namespace audio;

// NTSC 2A03 CPU clock and host sample rate. Audio is sampled from the
// existing emulated APU state, not a second set of oscillators.
let CPU_HZ: u64 = 1789773;
let OUTPUT_HZ: u64 = 48000;

struct Sampler {
    phase: u64 = 0,
    prev_raw: f32 = 0.0,
    highpass: f32 = 0.0,
    samples: f32[4096] = [0.0; 4096],
    count: i32 = 0,
}

fn reset(s: Sampler&) {
    s.phase = 0;
    s.prev_raw = 0.0;
    s.highpass = 0.0;
    s.count = 0;
}

// Called after each CPU instruction with the ACTUAL APU-cycle delta, which
// includes DMC and OAM DMA waits. One mix sample is emitted every 37/38 CPU
// clocks on average. Filters remove the APU's unipolar DC offset.
fn advance(s: Sampler&, state: apu::State&, elapsed: u64) {
    s.phase += elapsed * OUTPUT_HZ;
    while s.phase >= CPU_HZ {
        s.phase -= CPU_HZ;
        let raw = apu::sample(state);
        let hp = raw - s.prev_raw + 0.996 * s.highpass;
        s.prev_raw = raw;
        s.highpass = hp;
        let v = hp * 2.8;
        if s.count < 4096 {
            s.samples[s.count] = max(-0.98, min(0.98, v));
            s.count++;
        }
    }
}

fn flush(s: Sampler&) { s.count = 0; }
