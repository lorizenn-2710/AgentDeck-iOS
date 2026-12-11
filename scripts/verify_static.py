import ast
import sys
import importlib.util
import json
import plistlib
from pathlib import Path
import re
import ssl
import zipfile


if sys.flags.optimize:
    sys.exit('Run without Python -O to enforce static assertions.')

root = Path(__file__).resolve().parent.parent
for subdir in ('Sources', 'Resources', 'Examples', 'scripts'):
    for file in (root / subdir).rglob('*'):
        if file.suffix == '.json':
            json.loads(file.read_text())
        elif file.suffix in ('.plist', '.xcprivacy'):
            plistlib.loads(file.read_bytes())
        elif file.suffix == '.py':
            ast.parse(file.read_text(), filename=str(file))

info = plistlib.loads((root / 'Resources/Info.plist').read_bytes())
assert info.get('UIBackgroundModes') == ['audio']
assert set(info['NSBonjourServices']) == {'_ssh._tcp', '_http._tcp', '_smb._tcp'}
assert len(info['UISupportedInterfaceOrientations~ipad']) == 4
for req_key in ('NSCameraUsageDescription', 'NSMicrophoneUsageDescription', 'NSSpeechRecognitionUsageDescription', 'NSFaceIDUsageDescription', 'NSLocalNetworkUsageDescription'):
    assert info.get(req_key), f'Missing {req_key}'
assert not info.get('NSAppTransportSecurity', {}).get('NSAllowsArbitraryLoads')
assert not info.get('UIUserInterfaceStyle'), 'Do not force light/dark; follow the system setting'
for swift in (root / 'Sources').rglob('*.swift'):
    assert 'preferredColorScheme(.dark)' not in swift.read_text(), f'Forced dark scheme in {swift}'
assert not list(root.glob('Sources/**/*.entitlements'))
settings = (root / 'project.yml').read_text()
assert 'CODE_SIGN_ENTITLEMENTS' not in settings
assert 'libsqlite3.tbd' in settings
assert 'MARKETING_VERSION: "0.3.0"' in settings

swift_sources = list((root / 'Sources').rglob('*.swift'))
assert swift_sources, 'No Swift sources found'
for file in swift_sources:
    text = file.read_text()
    assert 'private var appearance' not in text, f'Use let for DeckAppearance in {file}'
    assert not re.search(r'\b(TODO|FIXME)\b', text), f'TODO/FIXME left in {file}'
    assert not re.search(r'GOCSPX-[A-Za-z0-9_-]{20,}', text), f'Google client secret committed in {file}'
    assert 'CODE_SIGN_ENTITLEMENTS' not in text
assert not list(root.glob('Sources/**/*.entitlements')), 'Unsigned build must not ship entitlements'
assert not list(root.glob('Sources/**/*.mobileprovision'))

# The Google installed-app client secret is injected at build time, never
# committed (GitHub secret scanning blocks it and it must not live in git).
assert info.get('AgentDeckGoogleClientSecret') == '$(GOOGLE_OAUTH_CLIENT_SECRET)'
assert 'GOOGLE_OAUTH_CLIENT_SECRET' in settings
for key in ('NSCameraUsageDescription', 'NSMicrophoneUsageDescription',
            'NSSpeechRecognitionUsageDescription', 'NSFaceIDUsageDescription',
            'NSLocalNetworkUsageDescription'):
    text = info.get(key, '')
    assert any(ord(ch) > 127 for ch in text), f'{key} must be Vietnamese for the system dialog'

for shell in (root / 'scripts').glob('*.sh'):
    for python in re.findall(r"python3 - <<'PY'\n(.*?)\nPY", shell.read_text(), re.S):
        ast.parse(python, filename=str(shell))
shell_source = (root / 'Sources/Services/TermuxShellEngine.swift').read_text()
for python in re.findall(r'let code = """\n(            (?:import |from ).*?)\n            """', shell_source, re.S):
    source = '\n'.join(line.removeprefix(' ' * 12) for line in python.splitlines())
    ast.parse(source, filename='TermuxShellEngine.swift embedded Python')

ca = root / 'Resources/cacert.pem'
assert ssl.create_default_context(cafile=str(ca)).cert_store_stats()['x509_ca'] > 100
wheel = root / 'Resources/pip.whl'
if wheel.exists():
    with zipfile.ZipFile(wheel) as archive:
        assert archive.testzip() is None
        assert 'pip/_internal/cli/main.py' in archive.namelist()

program = root / 'Resources/agentdeck_python.py'
spec = importlib.util.spec_from_file_location('agentdeck_python', program)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
payload = """import asyncio, os, sqlite3, ssl, sys, urllib.request, zipfile
assert sqlite3.connect(':memory:').execute('select 7').fetchone() == (7,)
assert ssl.create_default_context().verify_mode == ssl.CERT_REQUIRED
assert asyncio.run(asyncio.sleep(0, result=9)) == 9
assert sys.stdin.read() == 'from pipeline'
assert os.environ['AGENTDECK_VERIFY_TEMP'] == 'mapped'
print(zipfile.ZIP_DEFLATED)
"""
request = dict(mode='code', payload=payload, cwd=str(root), argv=['-c'], input='from pipeline',
               env={'AGENTDECK_VERIFY_TEMP': 'mapped'})
stdout, stderr, status = module.execute(json.dumps(request))
assert (stdout, stderr, status) == ('8\n', '', 0), (stdout, stderr, status)
request.update(payload='import os; assert "AGENTDECK_VERIFY_TEMP" not in os.environ', env={})
assert module.execute(json.dumps(request)) == ('', '', 0)
request.update(payload="import sys; sys.stderr.write('START' + 'x' * 750000); raise ValueError('final diagnostic')")
stdout, stderr, status = module.execute(json.dumps(request))
assert status == 1 and not stdout and stderr.startswith('START'), status
assert 'characters omitted' in stderr and stderr.rstrip().endswith('ValueError: final diagnostic')
print('Python AST, embedded Python snippets, host harness smoke test, plist, JSON and CA bundle passed.')
