#!/usr/bin/env python3
"""
Elm reads this from $ELM_HOME/<compiler>/packages/registry.dat, which lets the
nix build stay offline.
"""

import json
import struct
import sys


def version_key(version):
    return tuple(int(part) for part in version.split('.'))


def version_bytes(version):
    major, minor, patch = version_key(version)
    if major < 256 and minor < 256 and patch < 256:
        return struct.pack('<BBB', major, minor, patch)
    return struct.pack('<BHHH', 255, major, minor, patch)


def string8(value):
    raw = value.encode('utf-8')
    if len(raw) > 255:
        raise ValueError('too long for a u8 length: %r' % value)
    return struct.pack('<B', len(raw)) + raw


def build(entries):
    packages = {}
    for entry in entries:
        name = (entry['author'], entry['package'])
        packages.setdefault(name, set()).add(entry['version'])

    out = bytearray()
    out += struct.pack('<q', sum(len(versions) for versions in packages.values()))
    out += struct.pack('<I', len(packages))

    for author, package in sorted(packages):
        versions = sorted(packages[(author, package)], key=version_key, reverse=True)
        out += string8(author) + string8(package)
        out += version_bytes(versions[0])
        out += struct.pack('<I', len(versions) - 1)
        for version in versions[1:]:
            out += version_bytes(version)

    return out


def main(argv):
    if len(argv) not in (2, 3):
        sys.exit('usage: %s ELM_LOCK [OUTPUT]' % argv[0])

    with open(argv[1]) as handle:
        entries = json.load(handle)

    with open(argv[2] if len(argv) == 3 else 'registry.dat', 'wb') as handle:
        handle.write(build(entries))


if __name__ == '__main__':
    main(sys.argv)
