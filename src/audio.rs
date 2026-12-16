// The owner passes interleaved Float32 blocks from Core Audio. One encoder per job.
use std::{ffi::c_void, ptr, slice};
type Handle = *mut c_void;
extern "C" {
    fn lame_init() -> Handle;
    fn lame_set_in_samplerate(h: Handle, value: i32) -> i32;
    fn lame_set_out_samplerate(h: Handle, value: i32) -> i32;
    fn lame_set_brate(h: Handle, value: i32) -> i32;
    fn lame_set_bWriteVbrTag(h: Handle, value: i32) -> i32;
    fn lame_init_params(h: Handle) -> i32;
    fn lame_encode_buffer_interleaved_ieee_float(
        h: Handle,
        samples: *const f32,
        frames: i32,
        bytes: *mut u8,
        size: i32,
    ) -> i32;
    fn lame_encode_flush(h: Handle, bytes: *mut u8, size: i32) -> i32;
    fn lame_close(h: Handle) -> i32;
}
pub struct Encoder {
    handle: Handle,
    buffer: [u8; 16384],
}
impl Drop for Encoder {
    fn drop(&mut self) {
        unsafe {
            lame_close(self.handle);
        }
    }
}
#[no_mangle]
pub unsafe extern "C" fn gc_encoder(rate: i32, bitrate: i32) -> *mut Encoder {
    let handle = lame_init();
    if handle.is_null() {
        return ptr::null_mut();
    }
    let enc = Box::new(Encoder {
        handle,
        buffer: [0; 16384],
    });
    if lame_set_in_samplerate(handle, rate) != 0
        || lame_set_out_samplerate(handle, rate) != 0
        || lame_set_brate(handle, bitrate) != 0
        || lame_set_bWriteVbrTag(handle, 0) != 0
        || lame_init_params(handle) < 0
    {
        return ptr::null_mut();
    }
    Box::into_raw(enc)
}
#[no_mangle]
pub unsafe extern "C" fn gc_encode(
    enc: *mut Encoder,
    input: *const f32,
    frames: i32,
    data: *mut *const u8,
) -> i32 {
    if enc.is_null() || data.is_null() || !(0..=4096).contains(&frames) {
        return -1;
    }
    let enc = &mut *enc;
    let size = enc.buffer.len() as i32;
    *data = enc.buffer.as_ptr();
    if frames == 0 {
        return lame_encode_flush(enc.handle, enc.buffer.as_mut_ptr(), size);
    }
    if input.is_null() {
        return -1;
    }
    lame_encode_buffer_interleaved_ieee_float(
        enc.handle,
        input,
        frames,
        enc.buffer.as_mut_ptr(),
        size,
    )
}
#[no_mangle]
pub unsafe extern "C" fn gc_close(enc: *mut Encoder) {
    if !enc.is_null() {
        drop(Box::from_raw(enc));
    }
}

// On dual-source takes the raw playback and the 50/50 master share a sample clock.
// Recover the isolated mono voice and apply independent faders to the stereo mix.
#[no_mangle]
pub unsafe extern "C" fn gc_remix(
    master: *mut f32,
    playback: *const f32,
    frames: usize,
    app: f32,
    mic: f32,
) {
    let mix = slice::from_raw_parts_mut(master, frames * 2);
    let original = slice::from_raw_parts(playback, frames * 2);
    for (out, source) in mix.chunks_exact_mut(2).zip(original.chunks_exact(2)) {
        let voice = (out[0] + out[1]) - (source[0] + source[1]) * 0.5;
        out[0] = source[0] * app + voice * mic;
        out[1] = source[1] * app + voice * mic;
    }
}

mod capture;
mod catalog;
mod pipeline;

mod enhance;
mod loudness;
