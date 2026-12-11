"""Validate framework metadata/linkage and CPython loader paths without launching the app."""

import plistlib
import re
import struct
import sys
from pathlib import Path


ARM64 = 0x0100000C
X86_64 = 0x01000007


def macho_slices(path):
    data = path.read_bytes()
    assert len(data) >= 32, f'Truncated Mach-O: {path}'
    magic = struct.unpack_from('>I', data)[0]
    if magic in (0xCAFEBABE, 0xCAFEBABF, 0xBEBAFECA, 0xBFBAFECA):
        endian = '<' if magic in (0xBEBAFECA, 0xBFBAFECA) else '>'
        fat64 = magic in (0xCAFEBABF, 0xBFBAFECA)
        entry_size = 32 if fat64 else 20
        count = struct.unpack_from(endian + 'I', data, 4)[0]
        table_end = 8 + count * entry_size
        assert 0 < count <= 32 and table_end <= len(data), (path, count)
        slices = []
        for index in range(count):
            entry = 8 + index * entry_size
            cpu = struct.unpack_from(endian + 'I', data, entry)[0]
            start, size = struct.unpack_from(endian + ('QQ' if fat64 else 'II'), data, entry + 8)
            assert start >= table_end and size >= 32 and start + size <= len(data), (path, start, size)
            slices.append((start, size, cpu))
        previous = table_end
        for start, size, _ in sorted(slices):
            assert start >= previous, (path, 'overlapping slices')
            previous = start + size
    else:
        slices = [(0, len(data), None)]
    for start, size, cpu in slices:
        magic, arch, _, _, commands, command_bytes, _, _ = struct.unpack_from('<8I', data, start)
        assert magic == 0xFEEDFACF and cpu in (None, arch), f'Unexpected Mach-O format: {path}'
        offset = start + 32
        end = offset + command_bytes
        assert end <= start + size and commands <= command_bytes // 8, (path, 'invalid command area')
        platform = None
        dependencies = []
        for _ in range(commands):
            assert offset + 8 <= end, (path, 'truncated load command')
            command, length = struct.unpack_from('<II', data, offset)
            assert length >= 8 and length % 8 == 0 and offset + length <= end, (path, command, length)
            if command == 0x32:  # LC_BUILD_VERSION
                assert length >= 24 and platform is None, (path, 'invalid LC_BUILD_VERSION')
                platform = struct.unpack_from('<I', data, offset + 8)[0]
            if command in (0xC, 0x20, 0x80000018, 0x8000001F, 0x80000023):
                assert length >= 24, (path, 'invalid dylib command')
                name = struct.unpack_from('<I', data, offset + 8)[0]
                assert 24 <= name < length, (path, 'invalid dylib string offset')
                field = data[offset + name:offset + length]
                assert b'\0' in field and field[0] != 0, (path, 'invalid dylib name')
                dependencies.append(field.split(b'\0', 1)[0].decode())
            offset += length
        assert offset == end, (path, 'load command length mismatch')
        yield arch, platform, dependencies


def verify_macho(path, platform, expected_archs, app=None):
    actual = set()
    for arch, actual_platform, dependencies in macho_slices(path):
        assert arch not in actual, (path, arch, 'duplicate architecture')
        assert actual_platform == platform, (path, platform, actual_platform)
        actual.add(arch)
        for dependency in dependencies:
            if dependency.startswith('@rpath/') and app is not None:
                frameworks = (app / 'Frameworks').resolve()
                target = (frameworks / dependency.removeprefix('@rpath/')).resolve()
                assert target.is_relative_to(frameworks) and target.is_file(), (path, dependency)
            elif dependency.startswith('/'):
                assert dependency.startswith(('/usr/lib/', '/System/Library/')), (path, dependency)
            elif app is not None:
                assert dependency.startswith(('@loader_path/', '@executable_path/', '@rpath/')), (path, dependency)
    assert actual == expected_archs, (path, actual, expected_archs)


def verify_vendor(xc):
    manifest = plistlib.loads((xc / 'Info.plist').read_bytes())
    libraries = {item['LibraryIdentifier']: item for item in manifest['AvailableLibraries']}
    for slice_name, platform, configurations in [
        ('ios-arm64', 2, {'arm64': ARM64}),
        ('ios-arm64_x86_64-simulator', 7, {'arm64': ARM64, 'x86_64': X86_64}),
    ]:
        details = libraries[slice_name]
        assert details['SupportedPlatform'] == 'ios', details
        assert details.get('SupportedPlatformVariant') == ('simulator' if platform == 7 else None), details
        assert set(details['SupportedArchitectures']) == set(configurations), details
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
    for resource in ('pip.whl', 'agentdeck_python.py', 'agentdeck_packages.py', 'agentdeck_shell.py', 'cacert.pem'):
        assert (app / resource).is_file(), resource
    assert b'BEGIN CERTIFICATE' in (app / 'cacert.pem').read_bytes()
    assert not list(lib.rglob('*.so')), 'Unconverted native module'
    markers = list((lib / 'lib-dynload').glob('*.fwork'))
    names = set()
    bundle_ids = set()
    for marker in markers:
        name = marker.name.split('.', 1)[0]
        binary = app / 'Frameworks' / f'{name}.framework' / name
        assert marker.read_text().strip() == binary.relative_to(app).as_posix(), marker
        assert binary.is_file() and binary.resolve().is_relative_to((app / 'Frameworks').resolve()), marker
        origin = binary.with_name(binary.name + '.origin')
        assert origin.read_text().strip() == marker.relative_to(app).as_posix(), origin
        details = plistlib.loads((binary.parent / 'Info.plist').read_bytes())
        assert details['CFBundleExecutable'] == binary.name, details
        assert details['CFBundlePackageType'] == 'FMWK', details
        bundle_id = details.get('CFBundleIdentifier', '')
        assert re.fullmatch(r'[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+', bundle_id), details
        assert bundle_id.startswith(info['CFBundleIdentifier'] + '.py-') and bundle_id not in bundle_ids, details
        assert details['CFBundleSupportedPlatforms'] == ['iPhoneOS' if platform == 2 else 'iPhoneSimulator'], details
        bundle_ids.add(bundle_id)
        verify_macho(binary, platform, architectures, app)
        names.add(binary.name)
    assert {'_ssl', '_sqlite3', 'zlib', '_asyncio', '_hashlib'} <= names, names
    forbidden = {'_testclinic_limited', '_testmultiphase', '_xxtestfuzz', 'xxlimited',
                 'xxlimited_35', '_testcapi', '_testbuffer', '_testinternalcapi'}
    assert not (forbidden & names), forbidden & names
    assert '_posixsubprocess' not in names, 'iOS has no fork/exec; subprocess must stay absent'
    print(f'{sdk}: {len(markers)} extension frameworks verified')


if __name__ == '__main__':
    if sys.flags.optimize:
        sys.exit('Run without Python -O to enforce bundle assertions.')
    if len(sys.argv) != 3:
        sys.exit('Usage: verify_bundle.py --vendor PATH or verify_bundle.py APP iphoneos|iphonesimulator')
    if sys.argv[1] == '--vendor':
        verify_vendor(Path(sys.argv[2]))
    else:
        verify_app(Path(sys.argv[1]), sys.argv[2])
