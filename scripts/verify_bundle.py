"""Validate framework metadata/linkage and CPython loader paths without launching the app."""

import plistlib
import struct
import sys
from pathlib import Path


ARM64 = 0x0100000C
X86_64 = 0x01000007


def macho_slices(path):
    data = path.read_bytes()
    magic = struct.unpack_from('>I', data)[0]
    if magic == 0xCAFEBABE:
        size = struct.unpack_from('>I', data, 4)[0]
        offsets = [struct.unpack_from('>I', data, 8 + i * 20 + 8)[0] for i in range(size)]
    else:
        offsets = [0]
    for start in offsets:
        magic, arch, _, _, commands, command_bytes, _, _ = struct.unpack_from('<8I', data, start)
        assert magic == 0xFEEDFACF, f'Unexpected Mach-O format: {path}'
        offset = start + 32
        platform = None
        dependencies = []
        for _ in range(commands):
            command, size = struct.unpack_from('<II', data, offset)
            assert size >= 8 and offset + size <= start + 32 + command_bytes, path
            if command == 0x32:  # LC_BUILD_VERSION
                platform = struct.unpack_from('<I', data, offset + 8)[0]
            if command in (0xC, 0x80000018, 0x8000001F, 0x80000023):  # load dylib
                name = struct.unpack_from('<I', data, offset + 8)[0]
                dependencies.append(data[offset + name:offset + size].split(b'\0', 1)[0].decode())
            offset += size
        yield arch, platform, dependencies


def verify_macho(path, platform, expected_archs, app=None):
    actual = set()
    for arch, actual_platform, dependencies in macho_slices(path):
        assert actual_platform == platform, (path, platform, actual_platform)
        actual.add(arch)
        for dependency in dependencies:
            if dependency.startswith('@rpath/') and app is not None:
                assert (app / 'Frameworks' / dependency.removeprefix('@rpath/')).is_file(), (path, dependency)
            elif dependency.startswith('/'):
                assert dependency.startswith(('/usr/lib/', '/System/Library/')), (path, dependency)
    assert actual == expected_archs, (path, actual, expected_archs)


def verify_vendor(xc):
    for slice_name, platform, configurations in [
        ('ios-arm64', 2, {'arm64': ARM64}),
        ('ios-arm64_x86_64-simulator', 7, {'arm64': ARM64, 'x86_64': X86_64}),
    ]:
        slice_path = xc / slice_name
        verify_macho(slice_path / 'Python.framework/Python', platform, set(configurations.values()))
        for name, arch in configurations.items():
            files = list((slice_path / f'lib-{name}/python3.13/lib-dynload').glob('*.so'))
            assert files, (slice_path, name)
            for file in files:
                verify_macho(file, platform, {arch})
            for name in ('_ssl', '_sqlite3', 'zlib', '_asyncio', '_hashlib'):
                file = next(file for file in files if file.name.startswith(name + '.'))
                with_file = list(macho_slices(file))
                print(f'{slice_name} {with_file[0][0]:x} {name}: {", ".join(with_file[0][2])}')


def verify_app(app, sdk):
    assert sdk in ('iphoneos', 'iphonesimulator')
    platform = 2 if sdk == 'iphoneos' else 7
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    executable = app / info['CFBundleExecutable']
    architectures = {entry[0] for entry in macho_slices(executable)}
    if sdk == 'iphoneos':
        assert architectures == {ARM64}, architectures
    assert architectures and architectures <= {ARM64, X86_64}, architectures
    verify_macho(executable, platform, architectures, app)
    python = app / 'Frameworks/Python.framework/Python'
    compiled_archs = {entry[0] for entry in macho_slices(python)}
    assert architectures <= compiled_archs
    verify_macho(python, platform, compiled_archs, app)
    lib = app / 'python-stdlib'
    assert (lib / 'ssl.py').is_file() and (lib / 'sqlite3/__init__.py').is_file()
    for resource in ('pip.whl', 'agentdeck_python.py', 'agentdeck_packages.py', 'cacert.pem'):
        assert (app / resource).is_file(), resource
    assert b'BEGIN CERTIFICATE' in (app / 'cacert.pem').read_bytes()
    assert not list(lib.rglob('*.so')), 'Unconverted native module'
    markers = list((lib / 'lib-dynload').glob('*.fwork'))
    names = set()
    for marker in markers:
        binary = app / marker.read_text().strip()
        assert binary.is_file() and binary.is_relative_to(app / 'Frameworks'), marker
        origin = binary.with_name(binary.name + '.origin')
        assert origin.read_text().strip() == marker.relative_to(app).as_posix(), origin
        details = plistlib.loads((binary.parent / 'Info.plist').read_bytes())
        assert details['CFBundleExecutable'] == binary.name, details
        assert details['CFBundlePackageType'] == 'FMWK', details
        bundle_id = details.get('CFBundleIdentifier', '')
        assert bundle_id and '.-' not in bundle_id and '-.' not in bundle_id and not bundle_id.endswith('-'), details
        verify_macho(binary, platform, architectures, app)
        names.add(binary.name)
    assert {'_ssl', '_sqlite3', 'zlib', '_asyncio', '_hashlib'} <= names, names
    print(f'{sdk}: {len(markers)} extension frameworks verified')


if __name__ == '__main__':
    if sys.argv[1] == '--vendor':
        verify_vendor(Path(sys.argv[2]))
    else:
        verify_app(Path(sys.argv[1]), sys.argv[2])
