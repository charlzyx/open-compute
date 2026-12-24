use super::*;

#[test]
fn packaged_lock_matches_formal_release_pin() {
    let compatibility = option_env!("OPEN_COMPUTE_BUILD_PROFILE") == Some("linux-x64-glibc228");
    let lock_file = if compatibility {
        "../../packages/runtime/workerd-glibc228.lock.json"
    } else {
        "../../packages/runtime/workerd.lock.json"
    };
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join(lock_file);
    let (lock, bytes) = load_runtime_lock(&path.canonicalize().unwrap()).unwrap();
    let (embedded, embedded_bytes) = crate::embedded_runtime_lock().unwrap();
    assert_eq!(lock, embedded);
    assert_eq!(bytes, embedded_bytes);
    let expected: &[&str] = if compatibility {
        &["linux-x64"]
    } else {
        &[
            "darwin-arm64",
            "darwin-x64",
            "linux-arm64",
            "linux-x64",
            "windows-x64",
        ]
    };
    assert_eq!(
        lock.targets.keys().map(String::as_str).collect::<Vec<_>>(),
        expected
    );
}
