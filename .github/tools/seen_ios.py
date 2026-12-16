#!/usr/bin/env python3
# Selected shaders for an iPad build: upstream's --seen-shaders builds only the shaders a profile's playtests used
# (its shader_seen.tsv), but only for the Mac. This lets an iOS build take that partial library too, so a game whose
# whole shader map would take far longer than a runner's 6 hours can still be tried. Shaders outside the list don't
# draw (the app logs each one it misses). Idea reviewed in an nxnative fork; written here for upstream's own code.
# Usage: seen_ios.py <nxnative checkout>
import sys
from pathlib import Path

root = Path(sys.argv[1])


def edit(path, pairs):
    p = root / path
    s = p.read_text()
    for old, new in pairs:
        n = s.count(old)
        assert n == 1, f'{path}: expected one match, found {n}: {old[:90]!r}'
        s = s.replace(old, new)
    p.write_text(s)
    print(f'{path}: {len(pairs)} edits')


edit('scripts/build_ipa_from_nsp.py', [
    # 1. allow --seen-shaders without --platform mac
    ("    if seen_shaders and not mac: raise BuildError('--seen-shaders / SEEN_SHADERS builds a partial library of Mac shaders: it needs --platform mac or mac-app')\n",
     "    if seen_shaders and not mac: say('selected shaders for the iPad: a partial iOS library (the profile\\'s shader_seen.tsv); a shader outside it does not draw')\n"),
    # 2. an iOS partial library goes in sh/partial-ios, leaving any full build's sh/ios alone
    ("    out = sh / 'partial' if seen else sh / 'cache' if mac else ios\n"
     "    libs, kf, kmac = out / f'b-{chain}', ios / f'b-{chain}.key', out / 'key' if seen else sh / f'mac-b-{chain}.key'\n",
     "    ios_seen = bool(seen) and not mac\n"
     "    out = sh / 'partial' if seen else sh / 'cache' if mac else ios\n"
     "    root = sh / 'partial-ios' if ios_seen else out\n"
     "    libs, kf, kmac = root / f'b-{chain}', ios / f'b-{chain}.key', root / 'key' if seen else sh / f'mac-b-{chain}.key'\n"),
    ("            PROG.end(f'{note}, reused (inputs unchanged)'); return out\n",
     "            PROG.end(f'{note}, reused (inputs unchanged)'); return root\n"),
    ("    rmtree(kmac)\n    if not mac: rmtree(kf)\n    if seen: rmtree(out)",
     "    rmtree(kmac)\n    if not mac and not seen: rmtree(kf)\n    if seen: rmtree(out); rmtree(root)"),
    ("    keep_mac = not mac and shader_lib.has_library(sh / 'cache' / f'b-{chain}')\n"
     "    benv = dict(env, XLATE=str(xlate), IOSOUT=str(ios),",
     "    keep_mac = not mac and not seen and shader_lib.has_library(sh / 'cache' / f'b-{chain}')\n"
     "    benv = dict(env, XLATE=str(xlate), IOSOUT=str(root if ios_seen else ios),"),
    ("        for k in (kmac,) if mac else (kf, kmac) if keep_mac else (kf,): k.write_text(f'{key}\\n{note}\\n')\n",
     "        for k in (kmac,) if mac or seen else (kf, kmac) if keep_mac else (kf,): k.write_text(f'{key}\\n{note}\\n')\n"),
    ("    PROG.end(summary)\n    return out\n",
     "    PROG.end(summary)\n    return root\n"),
    # 3. tell the iOS packer the library is partial
    ("    if shader_files: ipa_env['DM_SHADER_FILES'] = '1';",
     "    if seen_shaders: ipa_env['DM_SHADER_SELECTED'] = '1'; say('a partial shader library: shaders outside it do not draw, and the app logs each one')\n"
     "    if shader_files: ipa_env['DM_SHADER_FILES'] = '1';"),
])

edit('dm/ios/tools/build_ipa.sh', [
    # a partial library has no stamp and no c1_full.tsv, on purpose
    ('  STAMP=$(lib_cat "$MSL_IOS/b-$V" inputs.tsv)\n',
     '  if [ "${DM_SHADER_SELECTED:-}" = 1 ]; then t "selected shaders: no library stamp or c1_full.tsv; a shader outside the list does not draw"; else\n'
     '  STAMP=$(lib_cat "$MSL_IOS/b-$V" inputs.tsv)\n'),
    ('a full dmsh_build.py run makes it and cb_extent.tsv"; fi\n',
     'a full dmsh_build.py run makes it and cb_extent.tsv"; fi; fi\n'),
    ('  cp "$GD/shader_map.tsv" "$GD/c1_full.tsv" $TD/ || die "copy shader tables"\n',
     '  cp "$GD/shader_map.tsv" $TD/ || die "copy shader tables"\n'
     '  if [ "${DM_SHADER_SELECTED:-}" != 1 ] || [ -f "$GD/c1_full.tsv" ]; then cp "$GD/c1_full.tsv" $TD/ || die "copy c1_full.tsv"; fi   # a partial library has none\n'),
])
