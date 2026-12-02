"""Refresh the baseline hashes inside Setup-RxOTG.ps1, Baseline.sha256.txt and SHA256SUMS.txt."""
import hashlib, os, re, sys

root = sys.argv[1]  # .../RxOTG-Setup-v13
sist = os.path.join(root, 'Sistem')
base = os.path.join(sist, 'Baseline')
h = lambda p: hashlib.sha256(open(p, 'rb').read()).hexdigest()

names = sorted(os.listdir(base))
setup = os.path.join(sist, 'Setup-RxOTG.ps1')
raw = open(setup, 'rb').read()
text = raw.decode('utf-8-sig') if raw.startswith(b'\xef\xbb\xbf') else raw.decode('utf-8')
for n in names:
    pat = re.compile(r"('" + re.escape(n) + r"' = ')[0-9a-f]{64}(')")
    text, k = pat.subn(lambda m: m.group(1) + h(os.path.join(base, n)) + m.group(2), text)
    if k != 1:
        sys.exit(f'hash entry for {n}: {k} matches')
open(setup, 'wb').write((b'\xef\xbb\xbf' if raw.startswith(b'\xef\xbb\xbf') else b'') + text.encode('utf-8'))

with open(os.path.join(sist, 'Baseline.sha256.txt'), 'w', newline='\r\n') as f:
    for n in names:
        f.write(f'{h(os.path.join(base, n))}  {n}\n')

files = []
for d, _, fs in os.walk(root):
    for n in fs:
        rel = os.path.relpath(os.path.join(d, n), root).replace(os.sep, '/')
        if rel != 'Sistem/SHA256SUMS.txt':
            files.append(rel)
with open(os.path.join(sist, 'SHA256SUMS.txt'), 'w', newline='\r\n') as f:
    for rel in sorted(files, key=lambda r: (r.count('/'), r.lower()) if False else r):
        f.write(f'{h(os.path.join(root, rel))}  {rel}\n')
print('rehashed', len(names), 'baseline files and', len(files), 'package files')
