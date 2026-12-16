// Offline gated loudness measurement. Keep 100 ms energies instead of audio.
use std::f64::consts::PI;
#[derive(Clone, Copy)]
struct Filter {
    b: [f64; 3],
    a: [f64; 2],
    z: [f64; 2],
}
impl Filter {
    fn new(hz: f64, shelf: bool) -> Self {
        let (f, q) = if shelf {
            (1681.97445, 0.707175)
        } else {
            (38.13547, 0.500327)
        };
        let k = (PI * f / hz).tan();
        let d = 1. + k / q + k * k;
        let a = [2. * (k * k - 1.) / d, (1. - k / q + k * k) / d];
        let b = if shelf {
            let h = 1.5848647;
            let m = 1.2587209;
            [
                (h + m * k / q + k * k) / d,
                2. * (k * k - h) / d,
                (h - m * k / q + k * k) / d,
            ]
        } else {
            [1., -2., 1.]
        };
        Self { b, a, z: [0.; 2] }
    }
    fn sample(&mut self, x: f64) -> f64 {
        let y = self.b[0] * x + self.z[0];
        self.z = [
            self.b[1] * x - self.a[0] * y + self.z[1],
            self.b[2] * x - self.a[1] * y,
        ];
        y
    }
}
pub struct Meter {
    channels: [[Filter; 2]; 2],
    size: usize,
    n: usize,
    sum: f64,
    blocks: Vec<f64>,
    mono: bool,
}
#[no_mangle]
pub extern "C" fn gc_meter(hz: f64, mono: bool) -> *mut Meter {
    Box::into_raw(Box::new(Meter {
        channels: [[Filter::new(hz, true), Filter::new(hz, false)]; 2],
        size: (hz / 10.).round() as usize,
        n: 0,
        sum: 0.,
        blocks: vec![],
        mono,
    }))
}
#[no_mangle]
pub unsafe extern "C" fn gc_measure(m: &mut Meter, p: *const f32, n: usize) {
    for pair in std::slice::from_raw_parts(p, 2 * n).chunks_exact(2) {
        for (c, &s) in m
            .channels
            .iter_mut()
            .zip(pair)
            .take(if m.mono { 1 } else { 2 })
        {
            let y = c[0].sample(s as f64);
            m.sum += c[1].sample(y).powi(2);
        }
        m.n += 1;
        if m.n == m.size {
            m.blocks.push(m.sum / m.n as f64);
            m.n = 0;
            m.sum = 0.;
        }
    }
}
#[no_mangle]
pub unsafe extern "C" fn gc_meter_finish(ptr: *mut Meter) -> f32 {
    let m = Box::from_raw(ptr);
    let gate = |floor: f64| {
        let mut n = 0;
        let mut energy = 0.;
        for block in m.blocks.windows(4) {
            let mean = block.iter().sum::<f64>() / 4.;
            if mean > floor {
                energy += mean;
                n += 1;
            }
        }
        energy / n.max(1) as f64
    };
    let avg = gate((gate(1.17e-7) * 0.1).max(1.17e-7));
    if avg < 1e-6 {
        return 1.;
    }
    let db = -16. + 0.691 - 10. * avg.log10();
    10f64.powf(db.clamp(-16., 12.) / 20.) as f32
}
#[no_mangle]
pub unsafe extern "C" fn gc_master(p: *mut f32, n: usize, scale: f32) {
    for v in std::slice::from_raw_parts_mut(p, n * 2) {
        // Leave reconstruction and lossy-codec headroom on short transients.
        let x = *v * scale;
        *v = if x.abs() <= 0.39 {
            x
        } else {
            x.signum() * (0.39 + 0.10 * ((x.abs() - 0.39) / 0.10).tanh())
        };
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn silence_is_not_boosted_and_stereo_is_linked() {
        unsafe {
            let mut pcm = vec![0f32; 96000];
            let meter = gc_meter(48000., false);
            gc_measure(&mut *meter, pcm.as_ptr(), 48000);
            assert_eq!(gc_meter_finish(meter), 1.);
            for (i, p) in pcm.chunks_exact_mut(2).enumerate() {
                let x = (i as f32 * 0.14).sin() * 0.03;
                p[0] = x;
                p[1] = -x;
            }
            let meter = gc_meter(48000., false);
            gc_measure(&mut *meter, pcm.as_ptr(), 48000);
            let scale = gc_meter_finish(meter);
            assert!(scale > 1. && scale <= 4.);
            gc_master(pcm.as_mut_ptr(), 48000, scale);
            assert!(pcm
                .chunks_exact(2)
                .all(|p| p[0] == -p[1] && p[0].abs() < 0.50));
        }
    }
}
