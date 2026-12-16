// Keep the existing plist format. Foundation serializes dictionaries, while
// Rust owns item discovery, path checks and atomic metadata replacement.
use std::{
    ffi::{CStr, CString, OsStr},
    fs,
    io::{self, Write},
    os::unix::{ffi::OsStrExt, fs::OpenOptionsExt},
    path::Path,
    sync::atomic::{AtomicU64, Ordering},
};
static SERIAL: AtomicU64 = AtomicU64::new(0);
fn valid(id: &[u8]) -> bool {
    !id.is_empty()
        && id
            .iter()
            .all(|c| c.is_ascii_alphanumeric() || *c == b'-' || *c == b'_')
}
#[no_mangle]
pub unsafe extern "C" fn gc_catalog(
    root: *const i8,
    ctx: *mut u8,
    visit: extern "C" fn(*mut u8, *const i8, *const u8, usize),
) {
    let root = Path::new(OsStr::from_bytes(CStr::from_ptr(root).to_bytes()));
    let Ok(list) = fs::read_dir(root) else { return };
    for entry in list.flatten() {
        let name = entry.file_name();
        if !valid(name.as_bytes()) || !entry.file_type().is_ok_and(|f| f.is_dir()) {
            continue;
        }
        let path = entry.path().join("item.plist");
        if !path.symlink_metadata().is_ok_and(|m| m.is_file()) {
            continue;
        }
        if let Ok(data) = fs::read(path) {
            if let Ok(id) = CString::new(name.as_bytes()) {
                visit(ctx, id.as_ptr(), data.as_ptr(), data.len())
            }
        }
    }
}
fn save(dir: &Path, bytes: &[u8]) -> io::Result<()> {
    if !dir.symlink_metadata()?.is_dir() {
        return Err(io::ErrorKind::InvalidInput.into());
    }
    let temp = dir.join(format!(
        ".update-{}-{}",
        std::process::id(),
        SERIAL.fetch_add(1, Ordering::Relaxed)
    ));
    let mut f = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&temp)?;
    let result = (|| {
        f.write_all(bytes)?;
        f.sync_data()?;
        fs::rename(&temp, dir.join("item.plist"))
    })();
    if result.is_err() {
        let _ = fs::remove_file(temp);
    }
    result
}
#[no_mangle]
pub unsafe extern "C" fn gc_store(
    root: *const i8,
    key: *const i8,
    data: *const u8,
    n: usize,
) -> bool {
    let id = CStr::from_ptr(key).to_bytes();
    if !valid(id) || data.is_null() || n == 0 {
        return false;
    }
    let dir =
        Path::new(OsStr::from_bytes(CStr::from_ptr(root).to_bytes())).join(OsStr::from_bytes(id));
    save(&dir, std::slice::from_raw_parts(data, n)).is_ok()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reject_unsafe_item_ids() {
        for bad in ["", ".", "..", "a/b", "../audio", "/tmp/x"] {
            assert!(!valid(bad.as_bytes()))
        }
        assert!(valid(b"85374AA6-226D-4DB8-921E-73913C0A0B00"));
    }
}
