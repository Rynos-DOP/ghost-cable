use super::{gc_encoder, Encoder};
use std::{
    fs::File,
    io::{BufWriter, Write},
    os::fd::FromRawFd,
    slice,
};

// The host provides resampled PCM and progress/cancellation on this thread.
// The output descriptor is transferred to Rust even when encoding fails.
#[no_mangle]
pub unsafe extern "C" fn gc_mp3(
    fd: i32,
    rate: i32,
    kbps: i32,
    total: i64,
    ctx: *mut u8,
    read: extern "C" fn(*mut u8, *mut f32, i32) -> i32,
) -> i32 {
    if fd < 0 {
        return 9;
    }
    let mut output = BufWriter::with_capacity(65536, File::from_raw_fd(fd));
    let ptr = gc_encoder(rate, kbps);
    if ptr.is_null() {
        return -1;
    }
    let mut enc: Box<Encoder> = Box::from_raw(ptr);
    let mut pcm = [0f32; 8192];
    let mut remaining = total;
    loop {
        let ask = remaining.clamp(0, 4096) as i32;
        let n = if ask == 0 {
            0
        } else {
            read(ctx, pcm.as_mut_ptr(), ask)
        };
        if n < 0 {
            return -2;
        }
        if n > ask || n == 0 && remaining > 1 {
            return -3;
        }
        let mut data = std::ptr::null();
        let bytes = super::gc_encode(&mut *enc, pcm.as_ptr(), n, &mut data);
        if bytes < 0 || bytes as usize > enc.buffer.len() {
            return -1;
        }
        if let Err(e) = output.write_all(slice::from_raw_parts(data, bytes as usize)) {
            return e.raw_os_error().unwrap_or(5);
        }
        remaining -= n as i64;
        if n == 0 {
            break;
        }
    }
    output
        .flush()
        .err()
        .and_then(|e| e.raw_os_error())
        .unwrap_or(0)
}

// Stages run synchronously on the serial speech queue. No Cocoa pointers escape.
#[no_mangle]
pub extern "C" fn gc_speech(
    ctx: *mut u8,
    dual: bool,
    existing: bool,
    voices: i32,
    step: extern "C" fn(*mut u8, i32, i32, i32, f64, f64) -> i32,
) -> bool {
    let channels = if dual && !existing { 2 } else { 1 };
    let detect = voices != 1;
    let share = if detect { 0.5 } else { 1.0 } / channels as f64;
    let mut lines = existing;
    for i in 0..channels {
        let result = step(
            ctx,
            0,
            i,
            if existing { 0 } else { 1 },
            i as f64 * share,
            share,
        );
        if result < 0 {
            return false;
        }
        lines |= result > 0;
    }
    if detect && lines {
        let start = if existing { 0. } else { 0.5 };
        let num = if voices == 0 { -1 } else { voices };
        let clusters = step(ctx, 1, 0, num, start, 1. - start);
        if clusters < 0 {
            return false;
        }
        if voices == 0 && clusters > 8 {
            step(ctx, 2, 0, 0, 0., 0.);
        }
    }
    true
}

// Resampling and channel conversion remain in Apple's audio adapters.
#[no_mangle]
pub extern "C" fn gc_pcm(
    total: i64,
    ctx: *mut u8,
    transfer: extern "C" fn(*mut u8, *mut f32, i32) -> i32,
) -> bool {
    let mut remaining = total;
    let mut samples = vec![0f32; 2 * 16384];
    while remaining > 0 {
        let requested = remaining.min(16384) as i32;
        let done = transfer(ctx, samples.as_mut_ptr(), requested);
        if done <= 0 || done > requested {
            return false;
        }
        remaining -= done as i64;
    }
    remaining == 0
}

use std::{
    ffi::{CStr, OsStr},
    io::{BufRead, BufReader},
    os::unix::ffi::OsStrExt,
    process::{Command, Stdio},
};

// Keep paths as OS strings. No shell parsing or user text in command flags.
#[no_mangle]
pub unsafe extern "C" fn gc_turns(
    program: *const i8,
    audio: *const i8,
    segments: *const i8,
    model: *const i8,
    count: i32,
    ctx: *mut u8,
    event: extern "C" fn(*mut u8, i32, i32, i32),
) -> bool {
    let path = |ptr| OsStr::from_bytes(CStr::from_ptr(ptr).to_bytes());
    let Ok(mut helper) = Command::new(path(program))
        .args([path(audio), path(segments), path(model)])
        .arg(count.to_string())
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .spawn()
    else {
        return false;
    };
    let mut last = 0;
    let mut ok = true;
    if let Some(stdout) = helper.stdout.take() {
        for line in BufReader::new(stdout).lines() {
            let Ok(line) = line else {
                ok = false;
                break;
            };
            let mut parts = line.split_whitespace();
            let tag = parts.next();
            let mut numbers = parts.map(|s| s.parse::<i32>().ok());
            match (tag, numbers.next(), numbers.next(), numbers.next()) {
                (Some("p"), Some(Some(p)), _, _) if p > last && p <= 100 => {
                    last = p;
                    event(ctx, p, -1, 0)
                }
                (Some("s"), Some(Some(a)), Some(Some(b)), Some(Some(k))) if a >= 0 && b > a => {
                    event(ctx, a, b, k)
                }
                _ => {}
            }
        }
    }
    if !ok {
        let _ = helper.kill();
    }
    helper.wait().is_ok_and(|s| s.success()) && ok
}

#[cfg(test)]
mod tests {
    use super::*;
    type Log = Vec<(i32, i32, i32, f64, f64)>;
    extern "C" fn trace(
        ctx: *mut u8,
        stage: i32,
        track: i32,
        count: i32,
        base: f64,
        span: f64,
    ) -> i32 {
        let steps = unsafe { &mut *ctx.cast::<Log>() };
        steps.push((stage, track, count, base, span));
        if stage == 1 {
            9
        } else {
            1
        }
    }
    fn plan(dual: bool, existing: bool, voices: i32) -> Log {
        let mut log = Log::new();
        assert!(gc_speech(
            (&mut log as *mut Log).cast(),
            dual,
            existing,
            voices,
            trace
        ));
        log
    }
    #[test]
    fn split_recording_detects_only_playback() {
        assert_eq!(
            plan(true, false, 3),
            vec![
                (0, 0, 1, 0., 0.25),
                (0, 1, 1, 0.25, 0.25),
                (1, 0, 3, 0.5, 0.5)
            ]
        );
    }
    #[test]
    fn solo_skips_clustering() {
        assert_eq!(plan(false, false, 1), vec![(0, 0, 1, 0., 1.)]);
    }
    #[test]
    fn redetect_preserves_text_and_rejects_excess_clusters() {
        assert_eq!(
            plan(false, true, 0),
            vec![(0, 0, 0, 0., 0.5), (1, 0, -1, 0., 1.), (2, 0, 0, 0., 0.)]
        );
    }
}
