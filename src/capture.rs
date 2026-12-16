// The serial writer owns all buffers. Device callbacks never call file I/O.
use std::{
    fs::File,
    io,
    mem::ManuallyDrop,
    os::{fd::FromRawFd, unix::fs::FileExt},
    slice,
};

const LIMIT: u64 = (u32::MAX as u64 - 36) / 8;
fn header(rate: u32, frames: u64) -> [u8; 44] {
    let mut b = *b"RIFF....WAVEfmt \x10\0\0\0\x03\0\x02\0........\x08\0\x20\0data....";
    let size = (frames * 8) as u32;
    for (at, val) in [(4, 36 + size), (24, rate), (28, rate * 8), (40, size)] {
        b[at..at + 4].copy_from_slice(&val.to_le_bytes());
    }
    b
}
fn status(r: io::Result<()>) -> i32 {
    r.err().map(|e| e.raw_os_error().unwrap_or(5)).unwrap_or(0)
}
// Descriptor lifetime stays with the macOS device owner.
unsafe fn borrow(fd: i32) -> ManuallyDrop<File> {
    ManuallyDrop::new(File::from_raw_fd(fd))
}
#[no_mangle]
pub unsafe extern "C" fn gc_recover(fd: i32) -> i32 {
    if fd < 0 {
        return 9;
    }
    let f = borrow(fd);
    status((|| {
        let mut h = [0; 44];
        f.read_exact_at(&mut h, 0)?;
        let rate = u32::from_le_bytes(h[24..28].try_into().unwrap());
        let len = f.metadata()?.len();
        let n = (len - 44) / 8;
        if !(8000..=768000).contains(&rate) || n > LIMIT {
            return Err(io::Error::from_raw_os_error(22));
        }
        let fixed = header(rate, n);
        if h[..4] != fixed[..4] || h[8..40] != fixed[8..40] {
            return Err(io::Error::from_raw_os_error(22));
        }
        f.write_all_at(&fixed, 0)?;
        f.set_len(44 + n * 8)?;
        f.sync_all()
    })())
}

#[repr(C)]
#[derive(Default, Copy, Clone)]
pub struct Peak {
    l: f32,
    r: f32,
}
impl Peak {
    fn include(&mut self, l: f32, r: f32) {
        self.l = self.l.max(l.abs());
        self.r = self.r.max(r.abs())
    }
}

#[repr(C)]
pub struct Writer {
    fd: i32,
    side: i32,
    rate: u32,
    bins: u32,
    frames: u64,
    checkpoint: u64,
    signal: u64,
    meter_bucket: u64,
    meter: Peak,
    recent: *mut Peak,
    capacity: usize,
}
fn process(w: &mut Writer, pcm: &[f32], original: Option<&[f32]>) -> io::Result<()> {
    let n = (pcm.len() / 2).min((LIMIT - w.frames) as usize);
    let offset = 44 + w.frames * 8;
    let write = |fd: i32, data: &[f32]| unsafe {
        borrow(fd).write_all_at(
            slice::from_raw_parts(data.as_ptr().cast::<u8>(), n * 8),
            offset,
        )
    };
    write(w.fd, pcm)?;
    let extra = if let Some(x) = original.filter(|_| w.side >= 0) {
        write(w.side, x)
    } else {
        Ok(())
    };
    let timeline = unsafe { slice::from_raw_parts_mut(w.recent, w.capacity) };
    let rate = w.rate as u64;
    let bins = w.bins as u64;
    let mut j = 0;
    while j < n {
        let index = w.frames + j as u64;
        let bucket = index * bins / rate;
        let start = |bucket: u64| (bucket * rate).div_ceil(bins);
        let end = n.min((start(bucket + 1) - w.frames) as usize);
        let mut p = Peak::default();
        if let Some(src) = original {
            for k in j..end {
                p.include(
                    src[2 * k].abs().max(src[2 * k + 1].abs()),
                    2. * pcm[2 * k] - src[2 * k],
                )
            }
        } else {
            for pair in pcm[2 * j..2 * end].chunks_exact(2) {
                p.include(pair[0], pair[1])
            }
        }
        let recent = &mut timeline[bucket as usize % w.capacity];
        if index == start(bucket) {
            *recent = Peak::default()
        }
        recent.include(p.l, p.r);
        if w.meter_bucket != bucket / 4 {
            w.meter_bucket = bucket / 4;
            w.meter = Peak::default()
        }
        w.meter.include(p.l, p.r);
        if p.l > 1e-8 || p.r > 1e-8 {
            w.signal = w.frames + end as u64
        }
        j = end;
    }
    w.frames += n as u64;
    extra?;
    if n * 2 != pcm.len() {
        return Err(io::Error::from_raw_os_error(27));
    }
    if w.frames - w.checkpoint >= rate {
        unsafe { borrow(w.fd) }.write_all_at(&header(w.rate, w.frames), 0)?;
        w.checkpoint = w.frames;
    }
    Ok(())
}
#[no_mangle]
pub unsafe extern "C" fn gc_record(w: &mut Writer, p: *const f32, x: *const f32, n: usize) -> i32 {
    if w.fd < 0
        || w.frames > LIMIT
        || w.bins == 0
        || w.rate < w.bins
        || w.capacity == 0
        || p.is_null()
        || n > LIMIT as usize
    {
        return 22;
    }
    status(process(
        w,
        slice::from_raw_parts(p, 2 * n),
        (!x.is_null()).then(|| slice::from_raw_parts(x, 2 * n)),
    ))
}

#[repr(C)]
pub struct Level {
    smooth: f32,
    automatic: f32,
    quiet: f64,
}
#[no_mangle]
pub unsafe extern "C" fn gc_gain(
    s: &mut Level,
    input: *const f32,
    out: *mut f32,
    n: usize,
    auto: bool,
    manual: f32,
) -> f32 {
    let mono = slice::from_raw_parts(input, n);
    let stereo = slice::from_raw_parts_mut(out, n * 2);
    let (mut peak, mut energy) = (0f32, 0f32);
    for &x in mono {
        peak = peak.max(x.abs());
        energy = x.mul_add(x, energy)
    }
    let rms = (energy / n as f32).sqrt();
    let requested = if auto {
        s.quiet = if rms > 0.003 {
            0.
        } else {
            s.quiet + n as f64 / 48000.
        };
        let target = if s.quiet > 0.65 {
            1.
        } else if rms > 0.003 {
            (0.095 / rms).clamp(0.4, 7.94)
        } else {
            s.automatic
        };
        let time = if target < s.automatic { 0.14 } else { 1.1 };
        s.automatic =
            (target - s.automatic).mul_add(1. - (-(n as f32) / (48000. * time)).exp(), s.automatic);
        s.automatic
    } else {
        s.automatic = 1.;
        manual
    };
    let ceiling = if auto || requested > 1. {
        0.94 / peak.max(0.00001)
    } else {
        1.
    };
    s.smooth = s.smooth.min(ceiling);
    let next = requested.min(ceiling);
    let step = (next - s.smooth) / n as f32;
    for (&sample, pair) in mono.iter().zip(stereo.chunks_exact_mut(2)) {
        s.smooth += step;
        pair.fill(sample * s.smooth)
    }
    s.smooth = next;
    20. * next.log10()
}
