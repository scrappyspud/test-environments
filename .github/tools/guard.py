#!/usr/bin/env python3
# log-guard: scans a run's unzipped log folder for game names, title IDs and Drive links.
# Prints only kinds and counts, never what matched (this log is public too). Exit 2 = something leaked, 0 = clean.
# Words come from the WORDS env: SCRUB_WORDS and the B_WORDS / B<n>_WORDS secrets joined, separated by |.
import os, re, sys
from pathlib import Path

words = {w.strip().lower() for w in os.environ.get('WORDS', '').split('|') if len(w.strip()) >= 3}
checks = {
    'title ID': re.compile(r'(?<![0-9A-Fa-f])0100[0-9A-Fa-f]{12}(?![0-9A-Fa-f])'),
    'Drive link': re.compile(r'(drive|docs)\.google\.com|drive\.usercontent\.google|googleusercontent\.com/', re.I),
    'built-in name': re.compile(r'[z][e][l][d][a]|[h][y][r][u][l][e]|\b[b][o][t][w]\b', re.I),   # spelled this way so the repo itself stays unsearchable
}
if words:
    checks['secret word'] = re.compile('|'.join(re.escape(w) for w in sorted(words, key=len, reverse=True)), re.I)
print(f'checking {len(checks)} kinds ({len(words)} words from secrets)')
hits = {}
files = [p for p in Path(sys.argv[1]).rglob('*') if p.is_file()]
for p in files:
    t = p.read_text(errors='replace') + '\n' + str(p.relative_to(sys.argv[1]))   # step names are file names
    for kind, rx in checks.items():
        n = len([m for m in rx.findall(t) if m.upper() != '0100ABCD12345000'])   # the scrubber's own self-test value
        if n: hits[kind] = hits.get(kind, 0) + n
print(f'{len(files)} log files')
for kind, n in hits.items(): print(f'LEAK: {n} x {kind}')
sys.exit(2 if hits else 0)
