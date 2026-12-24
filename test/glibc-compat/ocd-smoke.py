#!/usr/bin/env python3
"""Exercise a glibc 2.28 ocd binary inside unmodified CentOS 8.2 and Rocky Linux 8 containers."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import uuid

ROOT = Path(__file__).resolve().parents[2]
IMAGES = {
    'rockylinux/rockylinux:8': 'sha256:e8a49c5403b687db05d4d67333fa45808fbe74f36e683cec7abb1f7d0f2338c6',
    'centos:8.2': 'sha256:fd84102fc72960dd1b8da0ee3b4c13e3b0c1d2a085de118bc4c97821cd986e02',
}


def docker(*args, check=True, timeout=300):
    result = subprocess.run(['docker', *args], capture_output=True, text=True, timeout=timeout)
    if check and result.returncode != 0:
        raise SystemExit(f'docker {args[0]} failed ({result.returncode}):\n{result.stdout}{result.stderr}')
    return result


def exercise(image: str, digest: str, staging: Path):
    name = 'ocd-glibc228-smoke-' + uuid.uuid4().hex[:12]
    ref = f'{image.split(":")[0]}@{digest}'
    docker(
        'run', '--detach', '--name', name, '--platform', 'linux/amd64',
        '--volume', f'{staging}:/bundle:ro', ref, 'sleep', 'infinity',
    )
    try:
        glibc = docker('exec', name, 'getconf', 'GNU_LIBC_VERSION').stdout.strip()
        if glibc != 'glibc 2.28':
            raise SystemExit(f'{image} reported {glibc}, expected glibc 2.28')
        docker(
            'exec', name, 'sh', '-c',
            'set -eu; id smoke >/dev/null 2>&1 || useradd --create-home smoke; '
            'install -d -m 0755 -o smoke -g smoke /home/smoke/.local/bin; '
            'install -m 0755 -o smoke -g smoke /bundle/ocd /home/smoke/.local/bin/ocd; '
            'install -m 0755 -o smoke -g smoke /bundle/worker.sh /home/smoke/worker.sh',
        )
        version = docker(
            'exec', '--user', 'smoke', name,
            '/home/smoke/.local/bin/ocd', '--no-update-check', '--version',
        ).stdout.strip()
        worker = docker(
            'exec', '--user', 'smoke', '--workdir', '/home/smoke', name,
            'sh', '/home/smoke/worker.sh', check=False,
        )
        if worker.returncode != 0 or worker.stdout.strip() != 'distro-smoke-ok':
            raise SystemExit(f'{image} Worker smoke failed:\n{worker.stdout}{worker.stderr}')
        return {
            'image': image,
            'digest': digest,
            'glibc': glibc,
            'ocd': version,
            'workerResponse': worker.stdout.strip(),
            'passed': True,
        }
    finally:
        docker('rm', '--force', name, check=False)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--binary', type=Path, required=True, help='Linux x64 glibc 2.28 ocd binary')
    parser.add_argument('--evidence', type=Path, help='Write JSON report to this path')
    args = parser.parse_args()
    (ROOT / '.temp').mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='glibc228-ocd-smoke-', dir=ROOT / '.temp') as tmp:
        staging = Path(tmp)
        staging.chmod(0o755)
        shutil.copyfile(args.binary.resolve(), staging / 'ocd')
        (staging / 'ocd').chmod(0o755)
        shutil.copyfile(ROOT / 'test/distro-smoke/worker.sh', staging / 'worker.sh')
        (staging / 'worker.sh').chmod(0o644)
        results = [exercise(image, digest, staging) for image, digest in IMAGES.items()]
    report = {'schemaVersion': 1, 'glibc': '2.28', 'results': results, 'passed': True}
    text = json.dumps(report, indent=2) + '\n'
    if args.evidence:
        args.evidence.parent.mkdir(parents=True, exist_ok=True)
        args.evidence.write_text(text)
    sys.stdout.write(text)


if __name__ == '__main__':
    main()
