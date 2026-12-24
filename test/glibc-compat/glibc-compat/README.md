# CentOS 8 / glibc 2.28 Compatibility Pipeline

This branch (`centos8-compat`) keeps a minimal compatibility layer on top of upstream `main` so Linux x64 binaries run on CentOS 8 / Rocky Linux 8 (`glibc 2.28`) without modifying `third_party/workerd` source code.

## Workflows

1. **`.github/workflows/centos8-workerd.yml`**
   - Triggers when `packages/runtime/workerd.lock.json` or the `test/glibc-compat/` builder files change (or via `workflow_dispatch`).
   - Builds the pinned `third_party/workerd` revision inside `manylinux_2_28` (glibc 2.28, LLVM 22.1.8, static `libc++`/`libc++abi`/`libunwind`, Bazel 9.3.3, system malloc, Rust/Tokio I/O).
   - Verifies ELF ABI (`GLIBC <= 2.28`, no `libstdc++`/`GLIBCXX_`/`CXXABI_`), `--version`, container protocol, compatibility catalog SHA-256, and a real Worker inside unmodified CentOS 8.2 (`glibc 2.28`).
   - Publishes `workerd-linux-64.gz`, `SHA256SUMS`, and `workerd-glibc228.lock.json` to a permanent GitHub Release on this fork (`<release>-glibc228`).

2. **`.github/workflows/centos8-ocd.yml`**
   - Runs once `packages/runtime/workerd-glibc228.lock.json` is committed and matches `packages/runtime/workerd.lock.json`'s `revision`.
   - Uses `OPEN_COMPUTE_BUILD_PROFILE=linux-x64-glibc228` and upstream's `cargo-zigbuild` (`x86_64-unknown-linux-gnu.2.28`) to package a self-contained `ocd` executable.
   - Verifies ELF ABI (`GLIBC <= 2.28`, no `libstdc++`) on `workerd`, `caddy`, and `ocd`, then exercises `ocd` end-to-end inside unmodified Rocky Linux 8 and CentOS 8.2 containers.
