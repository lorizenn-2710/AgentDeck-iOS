"""Resolve PyPI wheels using bundled pip and publish an entire package update at once."""

import importlib
import importlib.metadata
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile

from pip._internal.cli.main import main as pip
from pip._vendor.packaging.requirements import Requirement
from pip._vendor.packaging.utils import canonicalize_name


def requirements(workspace, arguments):
    result = []
    arguments = iter(arguments)
    for arg in arguments:
        if arg in ('-r', '--requirement'):
            filename = Path(next(arguments, '')).resolve(strict=True)
            if not filename.is_relative_to(workspace) or not filename.is_file():
                raise ValueError('Requirements file must be inside Workspace')
            if filename.stat().st_size > 128 * 1024:
                raise ValueError('Requirements file exceeds 128 KiB')
            entries = filename.read_text(encoding='utf-8-sig').splitlines()
        else:
            entries = [arg]
        for item in entries:
            item = re.split(r'(^|\s)#', item, maxsplit=1)[0].strip()
            if item:
                requirement = Requirement(item)
                if requirement.url:
                    raise ValueError('Use a package name and optional version constraint from PyPI')
                result.append(str(requirement))
    if not result:
        raise ValueError('No package requirements supplied')
    return result


def remove_distribution(root, name, *, required):
    distributions = list(importlib.metadata.distributions(path=[str(root)]))
    matched = [dist for dist in distributions if canonicalize_name(dist.metadata['Name'] or '') == name]
    if required and not matched:
        raise ValueError(f'{name} is not installed')
    shared = {
        (root / path).resolve()
        for dist in distributions if dist not in matched
        for path in dist.files or ()
    }
    for dist in matched:
        if dist.files is None:
            raise ValueError(f'{name} has no installed file inventory')
        for relative in dist.files:
            path = (root / relative).resolve()
            if path not in shared and path.is_relative_to(root) and path.is_file():
                path.unlink()
    return bool(matched)


def discard_stale_modules(site):
    for name, module in list(sys.modules.items()):
        filename = getattr(module, '__file__', None)
        if filename and Path(filename).is_relative_to(site):
            sys.modules.pop(name, None)
    importlib.invalidate_caches()


def doctor(workspace, site):
    """Print one line per layer so a failed install names the broken tier."""
    print('Python:', sys.version.replace('\n', ' '))
    print('Site packages:', site, '| exists =', site.is_dir())
    cert = os.environ.get('SSL_CERT_FILE', '(unset)')
    print('SSL_CERT_FILE:', cert, '| exists =', Path(cert).is_file() if cert != '(unset)' else False)
    try:
        import ssl
        print('OpenSSL:', ssl.OPENSSL_VERSION, '| verify_mode =', ssl.create_default_context().verify_mode)
    except Exception as error:  # noqa: BLE001 - diagnostic surface
        print('SSL import FAILED:', repr(error))
        return 1
    try:
        import pip
        print('pip import: OK |', getattr(pip, '__version__', 'unknown'))
    except Exception as error:  # noqa: BLE001
        print('pip import FAILED:', repr(error))
        return 1
    try:
        import urllib.request
        with urllib.request.urlopen('https://pypi.org/simple/pip/', timeout=12) as response:
            response.read(1)
        print('PyPI HTTPS: reachable')
    except Exception as error:  # noqa: BLE001
        print('PyPI HTTPS FAILED:', repr(error))
        return 1
    return 0


def update(action, workspace, site, args):
    if action == 'doctor':
        return doctor(workspace, site)
    if site.is_symlink():
        raise ValueError('Package directory must be a regular directory')
    backup = site.with_name('.site-packages.previous')
    if backup.exists():
        if site.exists():
            shutil.rmtree(backup)
        else:
            backup.rename(site)
    with tempfile.TemporaryDirectory(prefix='.packages-', dir=site.parent) as temp:
        stage = Path(temp) / 'next'
        if site.exists():
            shutil.copytree(site, stage, symlinks=True)
        else:
            stage.mkdir()
        if any(path.is_symlink() for path in stage.rglob('*')):
            raise ValueError('Package directory contains a symbolic link')
        if action == 'install':
            target = Path(temp) / 'download'
            requested = requirements(workspace, args)
            # Ignore process/user pip settings, including alternate indexes.
            for key in list(os.environ):
                if key.startswith('PIP_'):
                    del os.environ[key]
            os.environ['PIP_CONFIG_FILE'] = os.devnull
            code = pip([
                '--isolated', '--disable-pip-version-check', '--no-input',
                'install', '--only-binary=:all:', '--platform=any', '--no-compile',
                '--no-warn-script-location', '--progress-bar=off', '--no-cache-dir', '--timeout=20',
                '--cert', os.environ['SSL_CERT_FILE'], '--target', str(target), *requested,
            ])
            if code:
                return code
            for file in target.rglob('*'):
                if file.is_symlink() or file.suffix.lower() in ('.so', '.dylib', '.fwork', '.pth', '.pyd'):
                    raise ValueError(f'Unsupported wheel entry: {file.name}')
            for dist in importlib.metadata.distributions(path=[str(target)]):
                remove_distribution(stage, canonicalize_name(dist.metadata['Name']), required=False)
            shutil.copytree(target, stage, dirs_exist_ok=True)
        elif action == 'uninstall':
            for package in args:
                remove_distribution(stage, canonicalize_name(package), required=True)
        else:
            raise ValueError('Unknown package operation')
        try:
            if site.exists():
                site.rename(backup)
            stage.rename(site)
        except BaseException:
            if backup.exists() and not site.exists():
                backup.rename(site)
            raise
        discard_stale_modules(site)
        if backup.exists():
            shutil.rmtree(backup)
    print('Package changes saved.')
    return 0


if __name__ == '__main__':
    try:
        action, workspace, site, *args = sys.argv[1:]
        sys.exit(update(action, Path(workspace).resolve(), Path(site), args))
    except (OSError, ValueError) as error:
        sys.exit(str(error))
