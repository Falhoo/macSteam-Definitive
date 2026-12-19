#!/usr/bin/env python3
"""Source regression check for the bounded GetUserStats reviewer attempts.

    python3 scripts/tests/stats_owner_limit.py

Checks that preferred owners get first priority, no more than two reviewer
owners are tried per request, and all request attempts share a timeout capped at
5,000 ms. Does not launch Steam or build the hook.
"""
from pathlib import Path
import re

repo = Path(__file__).resolve().parents[2]
source = (repo / 'src/hooks/hook_stats.c').read_text()
owner_header = (repo / 'src/feats/schema_owners.h').read_text()

assert re.search(r'#define\s+MAX_REVIEWER_ATTEMPTS\s+2\b', source), \
    'reviewer attempt limit must be exactly two'
assert re.search(r'#define\s+MAX_STATS_REQUEST_TIMEOUT_MS\s+5000\b', source), \
    'total stats request timeout budget must be 5,000 ms'
assert re.search(r'#define\s+SCHEMA_OWNERS_FETCH_TIMEOUT_SEC\s+2\.0\b', owner_header), \
    'synchronous reviewer discovery timeout must be two seconds'
assert re.search(r'int\s+reviewer_attempts\s*=\s*0\s*;', source)
assert re.search(
    r'uint32_t\s+request_timeout_ms\s*=\s*timeOut\s*>\s*MAX_STATS_REQUEST_TIMEOUT_MS\s*\?\s*'
    r'MAX_STATS_REQUEST_TIMEOUT_MS\s*:\s*timeOut\s*;',
    source,
), 'reviewer timeout must be capped while preserving shorter caller timeouts'

preferred = source.index('uint64_t pref = sx_schema_owners_preferred(appId);')
preferred_attempt = source.index('reviewer_attempts++;', preferred)
preferred_call = source.index('try_owner(', preferred_attempt)
reviewer_fetch = source.index('sx_schema_owners_get(appId, &reviewers);', preferred_call)
assert preferred_attempt < preferred_call < reviewer_fetch, \
    'preferred owner must be attempted before the discovered reviewer list'

loop = re.search(
    r'for\s*\(int\s+i\s*=\s*0;\s*i\s*<\s*reviewers\.count\s*&&\s*'
    r'reviewer_attempts\s*<\s*MAX_REVIEWER_ATTEMPTS;\s*i\+\+\)',
    source,
)
assert loop, 'reviewer loop must stop at the shared two-attempt limit'
loop_body = source[loop.end():source.index('\n        }', loop.end())]
assert re.search(r'reviewers\.ids\[i\]', loop_body), \
    'reviewers must continue to be considered in existing list order'
assert re.search(r'if\s*\(owner\s*==\s*pref\)\s*continue\s*;', loop_body), \
    'the preferred owner must not be retried from the reviewer list'
assert re.search(r'reviewer_attempts\+\+\s*;\s*if\s*\(try_owner\(', loop_body), \
    'count each reviewer before making its request'
assert len(re.findall(
    r'try_owner\(self,\s*send,\s*a2,\s*remaining_ms,\s*recv', source
)) == 2, 'preferred and discovered reviewer requests must share the remaining budget'

fallback = source.index('if (!ret) {', reviewer_fetch)
fallback_end = source.index('\n        }', fallback)
fallback_body = source[fallback:fallback_end]
assert re.search(
    r'\*\(uint64_t\s*\*\)\(send_body\s*\+\s*SEND_STEAMID_OFF\)\s*=\s*original\s*;',
    fallback_body,
), 'failure must restore Steam’s original owner'
assert re.search(r'ret\s*=\s*orig\(self,\s*send,\s*a2,\s*remaining_ms,\s*recv,\s*targetType\)\s*;',
                 fallback_body), 'Steam fallback must use only the time left in the shared budget'
assert 'sx_achiev_cache_sync_app(appId)' not in source, \
    'stats IPC hook must not perform filesystem cache generation synchronously'
assert re.search(r'sx_achiev_cache_sync_later\(appId\)\s*;', source), \
    'achievement cache generation must be queued for the watcher worker'

print('PASS: reviewer attempts capped at two; all stats requests share a 5,000 ms budget; achievement cache generation is queued off the IPC hook.')
