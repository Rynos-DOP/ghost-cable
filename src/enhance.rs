// Linked stereo dynamics. The detector uses RMS and crest factor to avoid
// increasing gain on a room's noise floor or a single contact transient.
#[repr(C)]
pub struct Dynamics {
    pub gain: f32,
    pub envelope: f32,
    pub quiet: f32,
}
pub fn target(rms: f32, peak: f32, elapsed: f32, state: &mut Dynamics, offline: bool) -> f32 {
    let speech = rms > 0.0018 && peak < rms * 12.;
    if speech {
        state.quiet = 0.;
        let tau = if rms > state.envelope { 0.035 } else { 0.19 };
        state.envelope += (rms - state.envelope) * (1. - (-elapsed / tau).exp());
    } else {
        state.quiet += elapsed;
    }
    let goal = if speech {
        let level = state.envelope.max(rms * 0.7);
        let reference = if offline { 0.19 } else { 0.108 };
        (reference / level)
            .powf(0.83)
            .clamp(0.25, if offline { 20. } else { 15.85 })
    } else if state.quiet > 0.40 {
        1.
    } else {
        state.gain
    };
    let tau = if goal < state.gain {
        if speech {
            0.022
        } else {
            0.17
        }
    } else {
        0.27
    };
    state.gain += (goal - state.gain) * (1. - (-elapsed / tau).exp());
    state.gain
}
pub fn limit(x: f32) -> f32 {
    let y = x.abs();
    if y <= 0.68 {
        x
    } else {
        x.signum() * (0.68 + 0.19 * ((y - 0.68) / 0.19).tanh())
    }
}
#[no_mangle]
pub unsafe extern "C" fn gc_enhance(state: &mut Dynamics, data: *mut f32, n: usize, rate: f32) {
    let frames = std::slice::from_raw_parts_mut(data, n * 2);
    let mut peak = 0f32;
    let mut energy = 0f32;
    for &v in frames.iter() {
        peak = peak.max(v.abs());
        energy += v * v
    }
    let before = state.gain;
    let gain = target(
        (energy / frames.len() as f32).sqrt(),
        peak,
        n as f32 / rate,
        state,
        true,
    );
    for (i, frame) in frames.chunks_exact_mut(2).enumerate() {
        let g = before + (gain - before) * (i + 1) as f32 / n as f32;
        for v in frame {
            *v = limit(*v * g)
        }
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn recovers_distance_without_raising_silence() {
        let mut s = Dynamics {
            gain: 1.,
            envelope: 0.,
            quiet: 0.,
        };
        for _ in 0..200 {
            target(0.01, 0.04, 0.01, &mut s, false);
        }
        assert!(s.gain > 6.);
        for _ in 0..200 {
            target(0.0001, 0.0002, 0.01, &mut s, false);
        }
        assert!(s.gain < 1.01);
        assert!(limit(-10.).abs() < 0.88);
    }
}
