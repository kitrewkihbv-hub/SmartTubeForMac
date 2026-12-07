#!/usr/bin/env python3
"""Conservative credential checks, not a guarantee that every secret is detected."""
import argparse
import pathlib
import re
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--history', action='store_true', help='also scan reachable Git blobs')
args = parser.parse_args()

def git(*arguments):
    return subprocess.check_output(['git', *arguments])

blocked = re.compile(
    r'(^|/)(?:Secrets\.xcconfig|GoogleService-Info\.plist|\.env(?:\..+)?|'
    r'cookies\.(?:txt|json)|credentials\.json|service-account[^/]*\.json|'
    r'\.netrc|\.git-credentials|id_rsa|id_ed25519)$|'
    r'\.(?:pem|key|p8|p12|pfx|mobileprovision|keystore|jks|keychain(?:-db)?|binarycookies|har)$', re.I)
patterns = {
    'private key': rb'-----BEGIN (?:RSA |EC |OPENSSH |DSA |ENCRYPTED )?PRIVATE KEY-----',
    'GitHub token': rb'\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{40,})\b',
    'AWS access key': rb'\b(?:AKIA|ASIA)[A-Z0-9]{16}\b',
    'Google OAuth secret': rb'\bGOCSPX-[A-Za-z0-9_-]{20,}\b',
    'Google user access token': rb'\bya29\.[A-Za-z0-9_-]{30,}',
    'Slack token': rb'\bxox[baprs]-[0-9A-Za-z-]{20,}',
}
patterns = {name: re.compile(value) for name, value in patterns.items()}
findings = set()

def check_path(path, scope):
    if not path.endswith(('.example', '.sample')) and blocked.search(path):
        findings.add((scope, path, 'sensitive filename'))

def check_content(data, path, scope):
    if b'\0' in data:
        return
    for label, pattern in patterns.items():
        if pattern.search(data):
            findings.add((scope, path, label))

paths = git('ls-files', '-z').decode().split('\0')
for path in filter(None, paths):
    check_path(path, 'working tree')
    file = pathlib.Path(path)
    if file.is_file() and not file.is_symlink():
        check_content(file.read_bytes(), path, 'working tree')

if args.history:
    # Inspect unique reachable objects, including deleted files. Read via stdin
    # rather than placing any blob contents or credentials in command arguments.
    objects = git('rev-list', '--objects', '--all').decode().splitlines()
    process = subprocess.Popen(['git', 'cat-file', '--batch'], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    for obj in objects:
        oid, _, path = obj.partition(' ')
        check_path(path, 'history')
        process.stdin.write((oid + '\n').encode())
        process.stdin.flush()
        header = process.stdout.readline().split()
        size = int(header[2])
        data = process.stdout.read(size)
        process.stdout.read(1)
        if header[1] == b'blob':
            check_content(data, path or oid[:12], 'history')
    process.stdin.close()
    if process.wait() != 0:
        raise SystemExit('Git history scan failed')

for scope, path, reason in sorted(findings):
    print(f'ERROR: {scope}: {path}: {reason} (value redacted)')
if findings:
    raise SystemExit(1)
print('PASS: no blocked filenames or credential-pattern matches in ' +
      ('tracked files and reachable local Git history.' if args.history else 'tracked working-tree files.'))
print('Scope: known patterns only; public YouTube client constants are not treated as personal credentials.')
