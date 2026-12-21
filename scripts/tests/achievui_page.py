#!/usr/bin/env python3
"""Regression test for the achievements view-all page patch.

    python3 scripts/tests/achievui_page.py /path/to/1794536281/steamui/sp.js

The supplied pristine Steam 1794536281 bundle must have SHA-256
4b818cd371388e06c66fe8c0bb592b7dfd4a6fb55eb56844d1b360b64aec3046. The test
copies it into a temporary fake Steam home, runs the real C patcher, and checks
that the method fallback uses the bundle's own minifier aliases and cached vecAll.
"""
import hashlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile

EXPECTED_SHA256 = '4b818cd371388e06c66fe8c0bb592b7dfd4a6fb55eb56844d1b360b64aec3046'
repo = Path(__file__).resolve().parents[2]
if len(sys.argv) != 2:
    sys.exit(__doc__)
original = Path(sys.argv[1]).read_bytes()
digest = hashlib.sha256(original).hexdigest()
assert digest == EXPECTED_SHA256, 'not the hash-verified pristine Steam 1794536281 sp.js: ' + digest

with tempfile.TemporaryDirectory(prefix='macsteam-achievui-test-') as tmp:
    root = Path(tmp)
    harness = root / 'probe.c'
    harness.write_text('''#include "hooks/hooks.h"
int main(void) { sx_achiev_patch_installed_js(); return 0; }
''')
    binary = root / 'probe'
    subprocess.run(['clang', '-std=gnu17', '-Wall', '-Wextra', '-Isrc', str(harness),
                    'src/hooks/hook_achievui.c', 'src/util/file.c', 'src/util/log.c',
                    '-o', str(binary)], cwd=repo, check=True)

    target = root / 'Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamui/sp.js'
    target.parent.mkdir(parents=True)
    target.write_bytes(original)
    env = dict(os.environ, HOME=tmp, MACSTEAM_LOG_LEVEL='1')

    def run():
        return subprocess.run([str(binary)], env=env, capture_output=True, text=True, check=True)

    first_result = run()
    first_log = first_result.stdout + first_result.stderr
    patched = target.read_bytes()
    text = patched.decode('utf-8')
    assert len(patched) == len(original), 'Steam bundle size changed'
    assert 'could not locate the end of the achievements page method' not in first_log
    assert 'page falls back to the cache' in first_log
    assert 'library progress refreshes live after cache writes' in first_log
    assert 'macsteam_achiev_live_ui.json' in text
    assert 'async LoadCacheFile(' in text
    cache_source = (repo / 'src/feats/achiev_cache.c').read_text()
    assert '/appdetails/macsteam_achiev_live.json' in cache_source
    assert '%s/macsteam_achiev_live_ui.json' in cache_source
    assert 'WATCH_MAX = 4096' in cache_source
    assert 'window.appAchievementsStore' in cache_source
    assert 'm_mapMyAchievements' in cache_source
    assert 'm_queryClient' in cache_source
    assert 'q.setData(nextLocal' in cache_source
    assert 'computeSummary(' in cache_source
    assert 'if(!window.appAchievementsStore)return;' not in cache_source
    assert 'async LoadMyAchievements(T){' in text
    assert 'GetCachedDataForApp(T+"","achievements",2))?.vecAll||[]' in text
    assert 'this.m_mapMyAchievements.set(T,{data:h(L.data)})' in text
    assert 'this.m_mapGlobalAchievements.set(T,{data:F(L.data)})' in text
    assert 'window.appAchievementsStore=this;' in text
    assert 'GetGlobalAchievements(T){' in text
    assert 'console.warn(`Failed to GetMyAchievementsForApp:' not in text
    subprocess.run(['node', '--check', str(target)], check=True)

    second_result = run()
    second_log = second_result.stdout + second_result.stderr
    assert target.read_bytes() == patched, 'patch changed on the next launch'
    assert 'page falls back to the cache' not in second_log, 'already-patched method was rewritten'
    assert 'library progress refreshes live after cache writes' not in second_log, 'already-patched live refresh was rewritten'

print('PASS: pristine 1794536281 bundle hash verified; page method patched with build-local aliases, vecAll fallback, unchanged size, valid JS, and idempotent second launch.')
