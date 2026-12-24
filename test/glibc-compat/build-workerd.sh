#!/usr/bin/env bash
set -euo pipefail

root="$PWD"
evidence="$root/.temp/glibc-compat/evidence"
release_repo="${COMPAT_RELEASE_REPO:-https://github.com/charlzyx/open-compute}"
mkdir -p "$evidence"

uname -sr > "$evidence/build-kernel.txt"
sha256sum test/glibc-compat/Dockerfile > "$evidence/builder.sha256"
sha256sum test/glibc-compat/build-workerd.sh > "$evidence/build-script.sha256"
test "$(getconf GNU_LIBC_VERSION)" = 'glibc 2.28'
getconf GNU_LIBC_VERSION > "$evidence/build-glibc.txt"
clang --version > "$evidence/clang.txt"
bazel --version > "$evidence/bazel.txt"

git config --global --add safe.directory "$root"
git config --global --add safe.directory "$root/third_party/workerd"
git rev-parse HEAD > "$evidence/producer-commit.txt"

revision="$(python -c 'import json; print(json.load(open("packages/runtime/workerd.lock.json"))["revision"])')"
test "$(git -C third_party/workerd rev-parse HEAD)" = "$revision"
test -z "$(git -C third_party/workerd status --porcelain)"
printf '%s\n' "$revision" > "$evidence/source-revision.txt"

cd third_party/workerd
mkdir -p .local
cat > .local/bazelrc <<'CONFIG'
build:linux --repo_env=BAZEL_DO_NOT_DETECT_CPP_TOOLCHAIN=0
build:linux --repo_env=CC=/opt/llvm/bin/clang
build:linux --repo_env=AR=/opt/llvm/bin/llvm-ar
build:linux --repo_env=BAZEL_CXXOPTS=-stdlib=libc++
build:linux --extra_toolchains=@@rules_cc++cc_configure_extension+local_config_cc_toolchains//:cc-toolchain-k8
build:linux --copt=--gcc-toolchain=/opt/rh/gcc-toolset-14/root/usr
build:linux --host_copt=--gcc-toolchain=/opt/rh/gcc-toolset-14/root/usr
build:linux --linkopt=--gcc-toolchain=/opt/rh/gcc-toolset-14/root/usr
build:linux --host_linkopt=--gcc-toolchain=/opt/rh/gcc-toolset-14/root/usr
build:linux --cxxopt=-stdlib=libc++
build:linux --host_cxxopt=-stdlib=libc++
build:linux --cxxopt=-isystem/opt/llvm/include/c++/v1
build:linux --host_cxxopt=-isystem/opt/llvm/include/c++/v1
build:linux --linkopt=-stdlib=libc++
build:linux --host_linkopt=-stdlib=libc++
build:linux --linkopt=-l:libc++.a
build:linux --linkopt=-lm
build:linux --linkopt=-static-libgcc
build:linux --host_linkopt=-lc++
build:linux --host_linkopt=-lm
build:linux --linkopt=-L/opt/llvm/lib
build:linux --host_linkopt=-L/opt/llvm/lib
build:linux --linkopt=-fuse-ld=lld
build:linux --host_linkopt=-fuse-ld=lld
build:linux --linkopt=--ld-path=/opt/llvm/bin/ld.lld
build:linux --host_linkopt=--ld-path=/opt/llvm/bin/ld.lld
CONFIG
cp .local/bazelrc "$evidence/compat.bazelrc"

bazel_flags=(
  --config=release_linux_x64
  --repo_env=BAZEL_DO_NOT_DETECT_CPP_TOOLCHAIN=0
  --extra_toolchains=@@rules_cc++cc_configure_extension+local_config_cc_toolchains//:cc-toolchain-k8
  --strip=always
  --@rules_rust//:extra_exec_rustc_flags=-Cstrip=none
  --//src/workerd/server:use_tcmalloc=false
)

bazel --output_user_root=/var/tmp/open-compute-glibc228/bazel cquery \
  'deps(//src/workerd/server:workerd)' "${bazel_flags[@]}" \
  --output=label > "$evidence/configured-dependencies.txt"

python - "$evidence/configured-dependencies.txt" <<'PYQUERY'
from pathlib import Path
import sys
labels = [line.split()[0] for line in Path(sys.argv[1]).read_text().splitlines() if line.strip()]
if any('sysroot_linux_x86_64' in label for label in labels):
    raise SystemExit('Build fell back to upstream glibc 2.31 sysroot instead of local_config_cc')
if not any('local_config_cc' in label for label in labels):
    raise SystemExit('Build must select @local_config_cc inside manylinux_2_28')
if any(label.partition('//')[2] == 'tcmalloc:tcmalloc' for label in labels):
    raise SystemExit('System malloc build must not depend on tcmalloc')
required = {'//src/workerd/util:setup-async-io', '//src/rust/cxx/kj-rs-io:kj-rs-io'}
if not required.issubset(labels):
    raise SystemExit('The pinned runtime must use its configured Rust/Tokio I/O backend')
if any(label.partition('//')[2] == 'src/kj:kj-async-os' for label in labels):
    raise SystemExit('The Tokio runtime must not link the competing KJ event loop')
PYQUERY

bazel --output_user_root=/var/tmp/open-compute-glibc228/bazel build \
  //src/workerd/server:workerd "${bazel_flags[@]}" \
  --disk_cache=/var/tmp/open-compute-glibc228/action-cache \
  --repository_cache=/var/tmp/open-compute-glibc228/repository-cache \
  --experimental_disk_cache_gc_max_size=6G \
  --jobs=4 --local_resources=memory=10240 2>&1 | tee "$evidence/build.log"

cp bazel-bin/src/workerd/server/workerd "$evidence/workerd"
cd "$root"

python test/glibc-compat/check-elf.py "$evidence/workerd" > "$evidence/elf.json"
python test/glibc-compat/check-allocator.py "$evidence/workerd" > "$evidence/allocator-symbols.json"

"$evidence/workerd" --version > "$evidence/version.txt"
expected_version="$(python -c 'import json; print(json.load(open("packages/runtime/workerd.lock.json"))["expectedVersionOutput"])')"
test "$(cat "$evidence/version.txt")" = "$expected_version"

"$evidence/workerd" container-protocol-version > "$evidence/protocol.txt"
expected_protocol="$(python -c 'import json; print(json.load(open("packages/runtime/workerd.lock.json"))["source"]["buildInputs"]["privateContainerProtocol"])')"
test "$(cat "$evidence/protocol.txt")" = "$expected_protocol"

"$evidence/workerd" compatibility-catalog > "$evidence/catalog.json"
python - "$evidence/catalog.json" <<'PY'
import hashlib, json, pathlib, sys
lock = json.load(open('packages/runtime/workerd.lock.json'))
actual = hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest()
expected = lock['compatibilityCatalog']['sha256']
if actual != expected:
    raise SystemExit(f'compatibility catalog mismatch: {actual} != {expected}')
PY

gzip -9n -c "$evidence/workerd" > "$evidence/workerd-linux-64.gz"
(
  cd "$evidence"
  sha256sum workerd workerd-linux-64.gz > SHA256SUMS
)

python - "$evidence" "$release_repo" <<'PY'
import hashlib, json, pathlib, sys

evidence = pathlib.Path(sys.argv[1])
release_repo = sys.argv[2].rstrip('/')
formal = json.loads(pathlib.Path('packages/runtime/workerd.lock.json').read_text())
compat_release = formal['release'] + '-glibc228'
archive_sha = hashlib.sha256((evidence / 'workerd-linux-64.gz').read_bytes()).hexdigest()
binary_sha = hashlib.sha256((evidence / 'workerd').read_bytes()).hexdigest()
builder_sha = (evidence / 'builder.sha256').read_text().split()[0]
script_sha = (evidence / 'build-script.sha256').read_text().split()[0]
producer = (evidence / 'producer-commit.txt').read_text().strip()

formal_inputs = formal['source']['buildInputs']
compat_lock = {
    'schemaVersion': formal['schemaVersion'],
    'release': compat_release,
    'revision': formal['revision'],
    'expectedVersionOutput': formal['expectedVersionOutput'],
    'systemCompatibilityDate': formal['systemCompatibilityDate'],
    'systemCompatibilityFlags': formal['systemCompatibilityFlags'],
    'binaryMaximumCompatibilityDate': formal['binaryMaximumCompatibilityDate'],
    'compatibilityCatalog': formal['compatibilityCatalog'],
    'processFlags': formal['processFlags'],
    'pyodideBundle': formal['pyodideBundle'],
    'workersTypes': formal['workersTypes'],
    'workersSdk': formal['workersSdk'],
    'targets': {
        'linux-x64': {
            'archiveName': 'workerd-linux-64.gz',
            'archiveUrl': f'{release_repo}/releases/download/{compat_release}/workerd-linux-64.gz',
            'archiveSha256': archive_sha,
            'binarySha256': binary_sha,
        }
    },
    'source': {
        'repository': formal['source']['repository'],
        'upstreamBase': formal['source']['upstreamBase'],
        'buildInputs': {
            'bazel': formal_inputs['bazel'],
            'target': formal_inputs['target'],
            'mode': formal_inputs['mode'],
            'strip': formal_inputs['strip'],
            'macosExecRustStrip': formal_inputs['macosExecRustStrip'],
            'pyodideBundleTarget': formal_inputs['pyodideBundleTarget'],
            'pyodideBundleArchive': formal_inputs['pyodideBundleArchive'],
            'privateContainerProtocol': formal_inputs['privateContainerProtocol'],
            'compatibilityProfile': 'linux-x64-glibc228',
            'compatibilityReleaseRepository': release_repo,
            'compatibilityBuilderSha256': builder_sha,
            'compatibilityBuildScriptSha256': script_sha,
            'compatibilityProducerCommit': producer,
            'originalRelease': formal['release'],
            'allocator': 'system',
            'ioBackend': 'rust-tokio',
        },
    },
}
(evidence / 'workerd-glibc228.lock.json').write_text(json.dumps(compat_lock, indent=2) + '\n')
PY
