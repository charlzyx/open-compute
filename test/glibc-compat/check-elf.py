"""Inspect ELF64 x86_64 dynamic dependencies and symbol versions against glibc 2.28."""
import hashlib
import json
from pathlib import Path
import sys

from elftools.elf.elffile import ELFFile


def inspect(binary: Path):
    with binary.open('rb') as stream:
        elf = ELFFile(stream)
        if elf['e_machine'] != 'EM_X86_64' or elf.elfclass != 64:
            raise ValueError('Expected a Linux x86-64 executable')
        dynamic = elf.get_section_by_name('.dynamic')
        dependencies = [
            entry.needed
            for entry in dynamic.iter_tags()
            if entry.entry.d_tag == 'DT_NEEDED'
        ] if dynamic else []
        section = elf.get_section_by_name('.gnu.version_r')
        versions = sorted({
            entry.name
            for _, entries in section.iter_versions()
            for entry in entries
        }) if section else []
    violations = []
    max_glibc = None
    numeric_glibc = []
    for name in versions:
        if name.startswith(('GLIBCXX_', 'CXXABI_')):
            violations.append(name)
        elif name.startswith('GLIBC_'):
            suffix = name[len('GLIBC_'):]
            if suffix == 'PRIVATE':
                continue
            if not all(part.isdecimal() for part in suffix.split('.')):
                violations.append(name)
                continue
            version = tuple(map(int, suffix.split('.')))
            numeric_glibc.append(version)
            if version > (2, 28):
                violations.append(name)
    if numeric_glibc:
        max_glibc = '.'.join(map(str, max(numeric_glibc)))
    violations.extend(
        name
        for name in dependencies
        if name.startswith(('libstdc++.', 'libc++.', 'libc++abi.', 'libunwind.'))
    )
    return {
        'binary': binary.name,
        'sha256': hashlib.sha256(binary.read_bytes()).hexdigest(),
        'needed': dependencies,
        'versionNeeds': versions,
        'maxGlibc': max_glibc,
        'violations': violations,
        'passed': not violations,
    }


if __name__ == '__main__':
    result = inspect(Path(sys.argv[1]))
    print(json.dumps(result, indent=2))
    raise SystemExit(0 if result['passed'] else 1)
