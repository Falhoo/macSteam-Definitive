// Let the library's achievements card use the cache entry we build.
//
// AppDetailsStore.GetAchievements() loads the achievement list from the app
// details cache only when the details arrived without one:
//
//     C.details?.achievements.vecHighlight === void 0
//
// A game Steam does not own arrives with an empty achievements object — the
// arrays are there, nTotal is 0 — so that test never fires, the cache is never
// read, and every achievements component bails out on `nTotal == 0`. The list
// is in the cache all along (see feats/achiev_cache.c); the store just has to be
// asked for it. Both guards are replaced, because GetAchievements() only calls
// RequestAchievements(), and the second guard decides whether it does anything.
//
// sp.js is minified and its local identifiers are renamed every build, so the
// anchors are the property names only. Each replacement is padded with spaces to
// the length of what it replaces: Steam checks the bundle's size at startup, and
// rewriting the file as text would also invalidate the Cloud-error patcher's
// recovery copy.
#include "hooks.h"
#include "../util/file.h"
#include "../util/log.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    const char *find;
    const char *replace;
    int         required;
} sx_ui_patch_t;

// Padded to the length of the anchor; see the size asserts below.
#define SX_ACHIEV_GET_FIND ".details?.achievements.vecHighlight===void 0"
#define SX_ACHIEV_GET_REPL ".details?.achievements?.nTotal===0          "

#define SX_ACHIEV_REQ_FIND ".details.achievements.vecHighlight===void 0"
#define SX_ACHIEV_REQ_REPL ".details.achievements?.nTotal===0          "

// Older builds also wrote an empty list back into the cache. Newer ones gate on
// nTotal themselves, so this one is optional.
#define SX_ACHIEV_PUT_FIND "achievements.vecHighlight!==void 0"
#define SX_ACHIEV_PUT_REPL "achievements.nTotal>0             "

_Static_assert(sizeof(SX_ACHIEV_GET_FIND) == sizeof(SX_ACHIEV_GET_REPL), "patch 1 size");
_Static_assert(sizeof(SX_ACHIEV_REQ_FIND) == sizeof(SX_ACHIEV_REQ_REPL), "patch 2 size");
_Static_assert(sizeof(SX_ACHIEV_PUT_FIND) == sizeof(SX_ACHIEV_PUT_REPL), "patch 3 size");

static const sx_ui_patch_t kPatches[] = {
    { SX_ACHIEV_GET_FIND, SX_ACHIEV_GET_REPL, 1 },
    { SX_ACHIEV_REQ_FIND, SX_ACHIEV_REQ_REPL, 1 },
    { SX_ACHIEV_PUT_FIND, SX_ACHIEV_PUT_REPL, 0 },
};

#define SX_ACHIEV_PATCHES (sizeof(kPatches) / sizeof(kPatches[0]))

// The game page's "View all achievements" list asks the client for the signed-in
// account's achievements (SteamClient.Apps.GetMyAchievementsForApp), and the
// client only answers that for a game the account owns. For a game Steam does
// not own it comes back as EResult 2 ("Failed to retrieve user stats"), and the
// page shows "Failed to load achievement data".
//
// macsteam already writes the achievement list Steam's own library card reads
// (feats/achiev_cache.c), including the uncapped `vecAll`, so when the native
// call fails the page is pointed at that cache instead. The replacement is
// padded to the length of the method it replaces, since Steam checks sp.js's
// size at startup.
#define SX_ACHIEV_MY_FIND "async LoadMyAchievements("
#define SX_ACHIEV_MY_NEXT "GetGlobalAchievements("
#define SX_ACHIEV_MY_MAX_SPAN 2048

static int is_js_ident(uint8_t c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
           (c >= '0' && c <= '9') || c == '_' || c == '$';
}

static int copy_js_ident(const uint8_t **cursor, const uint8_t *end,
                         char *out, size_t out_size) {
    const uint8_t *p = *cursor;
    const uint8_t *begin = p;
    while (p < end && is_js_ident(*p)) p++;
    size_t len = (size_t)(p - begin);
    if (!len || len >= out_size) return 0;
    memcpy(out, begin, len);
    out[len] = '\0';
    *cursor = p;
    return 1;
}

static int identifier_before(const uint8_t *begin, const uint8_t *at,
                             char *out, size_t out_size) {
    const uint8_t *p = at;
    while (p > begin && (p[-1] == ' ' || p[-1] == '\t')) p--;
    const uint8_t *end = p;
    while (p > begin && is_js_ident(p[-1])) p--;
    size_t len = (size_t)(end - p);
    if (!len || len >= out_size) return 0;
    memcpy(out, p, len);
    out[len] = '\0';
    return 1;
}

static int build_my_achievements_patch(const uint8_t *start, const uint8_t *end,
                                       char *patch, size_t patch_size,
                                       size_t *patch_len) {
    static const char kCall[] = "GetMyAchievementsForApp(";
    static const char kAwait[] = "await";
    static const char kData[] = "data:";
    static const char kScheduler[] = "h5)(()=>";
    char app[32], result[32], transform_my[32], transform_global[32], scheduler[32];
    const uint8_t *p = start + sizeof(SX_ACHIEV_MY_FIND) - 1;
    if (!copy_js_ident(&p, end, app, sizeof(app)) || p >= end || *p != ')') return 0;

    const uint8_t *call = memmem(p, (size_t)(end - p), kCall, sizeof(kCall) - 1);
    if (!call) return 0;
    const uint8_t *await = NULL;
    for (const uint8_t *q = p; q < call; q++) {
        if ((size_t)(call - q) >= sizeof(kAwait) - 1 &&
            memcmp(q, kAwait, sizeof(kAwait) - 1) == 0)
            await = q;
    }
    if (!await) return 0;
    const uint8_t *assign = await;
    while (assign > p && (assign[-1] == ' ' || assign[-1] == '\t')) assign--;
    if (assign == p || assign[-1] != '=') return 0;
    if (!identifier_before(p, assign - 1, result, sizeof(result))) return 0;

    size_t found_transforms = 0;
    const uint8_t *q = p;
    while (q < end && found_transforms < 2) {
        const uint8_t *key = memmem(q, (size_t)(end - q), kData, sizeof(kData) - 1);
        if (!key) break;
        const uint8_t *name = key + sizeof(kData) - 1;
        char candidate[32];
        if (copy_js_ident(&name, end, candidate, sizeof(candidate)) && name < end && *name == '(') {
            name++;
            size_t result_len = strlen(result);
            if ((size_t)(end - name) > result_len + 6 &&
                memcmp(name, result, result_len) == 0 && name[result_len] == '.' &&
                memcmp(name + result_len + 1, "data", 4) == 0 && name[result_len + 5] == ')') {
                char *dest = found_transforms == 0 ? transform_my : transform_global;
                memcpy(dest, candidate, strlen(candidate) + 1);
                found_transforms++;
            }
        }
        q = key + sizeof(kData) - 1;
    }
    if (found_transforms != 2) return 0;

    const uint8_t *sched = memmem(p, (size_t)(end - p), kScheduler, sizeof(kScheduler) - 1);
    if (!sched || sched == p || sched[-1] != '.') return 0;
    const uint8_t *alias_begin = sched - 1;
    while (alias_begin > p && is_js_ident(alias_begin[-1])) alias_begin--;
    size_t alias_len = (size_t)((sched - 1) - alias_begin);
    if (!alias_len || alias_len >= sizeof(scheduler)) return 0;
    memcpy(scheduler, alias_begin, alias_len);
    scheduler[alias_len] = '\0';
    const uint8_t *comma = alias_begin;
    while (comma > p && (comma[-1] == ' ' || comma[-1] == '\t')) comma--;
    if (comma == p || comma[-1] != ',') return 0;
    comma--;
    while (comma > p && (comma[-1] == ' ' || comma[-1] == '\t')) comma--;
    if (comma - p < 2 || comma[-1] != '0' || comma[-2] != '(') return 0;

    int n = snprintf(patch, patch_size,
        "async LoadMyAchievements(%s){"
        "this.m_mapInflightMyAchievementsRequests.set(%s,1);"
        "let %s=await SteamClient.Apps.GetMyAchievementsForApp(%s+\"\");"
        "if(%s.result!==e.R)%s.data={rgAchievements:(await window.appDetailsCache"
        ".GetCachedDataForApp(%s+\"\",\"achievements\",2))?.vecAll||[]};"
        "(0,%s.h5)(()=>{this.m_mapMyAchievements.set(%s,{data:%s(%s.data)}),"
        "this.m_mapGlobalAchievements.set(%s,{data:%s(%s.data)}),"
        "this.m_mapInflightMyAchievementsRequests.delete(%s)})}",
        app, app, result, app, result, result, app, scheduler, app,
        transform_my, result, app, transform_global, result, app);
    if (n < 0 || (size_t)n >= patch_size) return 0;
    *patch_len = (size_t)n;
    return 1;
}

static void patch_my_achievements(const char *path) {
    size_t size = 0;
    uint8_t *buf = sx_slurp_file(path, &size);
    if (!buf) return;

    uint8_t *start = memmem(buf, size, SX_ACHIEV_MY_FIND, sizeof(SX_ACHIEV_MY_FIND) - 1);
    if (!start) {
        SX_DBG("Achievements: no achievements page in sp.js (bundle changed)");
        free(buf);
        return;
    }
    size_t at = (size_t)(start - buf);

    // Already ours: the bundle is patched in place and stays patched until Steam
    // replaces it, so this is the normal case on every start after the first.
    size_t search_size = size - at;
    if (search_size > SX_ACHIEV_MY_MAX_SPAN) search_size = SX_ACHIEV_MY_MAX_SPAN;
    size_t method_prefix = sizeof(SX_ACHIEV_MY_FIND) - 1;
    if (search_size <= method_prefix) {
        SX_WARN("Achievements: achievements page method exceeds the safe search window");
        free(buf);
        return;
    }
    uint8_t *next = memmem(start + method_prefix, search_size - method_prefix,
                           SX_ACHIEV_MY_NEXT, sizeof(SX_ACHIEV_MY_NEXT) - 1);
    if (!next) {
        SX_WARN("Achievements: could not locate the end of the achievements page method");
        free(buf);
        return;
    }
    uint8_t *method_end = next;
    while (method_end > start && (method_end[-1] == ' ' || method_end[-1] == '\t')) method_end--;
    if (method_end == start || method_end[-1] != '}') {
        SX_WARN("Achievements: could not locate the end of the achievements page method");
        free(buf);
        return;
    }
    size_t span = (size_t)(next - buf) - at;
    char patch[1024];
    size_t repl = 0;
    if (!build_my_achievements_patch(start, next, patch, sizeof(patch), &repl)) {
        SX_WARN("Achievements: could not identify the page method locals");
        free(buf);
        return;
    }

    if (repl <= span && memcmp(buf + at, patch, repl) == 0) {
        int padded = 1;
        for (size_t i = repl; i < span; i++) if (buf[at + i] != ' ') { padded = 0; break; }
        if (padded) { free(buf); return; }
    }
    if (repl > span) {
        SX_WARN("Achievements: page patch does not fit (%zu > %zu bytes); leaving the bundle alone",
                repl, span);
        free(buf);
        return;
    }

    char *out = malloc(span);
    if (!out) {
        free(buf);
        return;
    }
    memcpy(out, patch, repl);
    memset(out + repl, ' ', span - repl);

    FILE *f = fopen(path, "r+b");
    if (!f) {
        SX_WARN("Achievements: could not open %s for the page patch", path);
        free(out);
        free(buf);
        return;
    }
    int ok = fseek(f, (long)at, SEEK_SET) == 0 && fwrite(out, 1, span, f) == span;
    if (fclose(f) != 0) ok = 0;
    free(out);
    free(buf);
    if (ok)
        SX_LOG("Achievements: page falls back to the cache when the account does not own the game");
    else
        SX_WARN("Achievements: could not patch the achievements page in %s", path);
}

// Current builds build the achievements card from three queries: the schema, the
// global percentages, and the player's own achievements. The last one is remote
// (`GetUserAchievements`) and for a game the account does not own it never
// answers — the request hangs instead of failing. The card has a local fallback
// (`GetUserAchievements({gameid})` on the stats service, fed by the stats cache)
// that returns the real, correct list, but it only runs when the remote query
// *rejected*:
//
//     O = !!fnLocal && !!steamid && error instanceof ServerUnreachable
//
// A request that never settles is not a rejection, so the fallback is skipped,
// the summary stays empty, and the card's `achievable.total == 0` guard hides it.
// Dropping that third condition runs the local query unconditionally, which is
// what makes the list appear. The names around it are minified per build, so the
// span is located from the stable key `"local_user_achievements"` and blanked
// with spaces rather than rewritten.
#define SX_ACHIEV_LOCAL_KEY "\"local_user_achievements\""
#define SX_ACHIEV_GATE_WINDOW 160

static int blank_span(uint8_t *buf, size_t size, size_t from, size_t to) {
    if (from >= to || to > size) return 0;
    memset(buf + from, ' ', to - from);
    return 1;
}

static void patch_local_fallback(const char *path) {
    size_t size = 0;
    uint8_t *buf = sx_slurp_file(path, &size);
    if (!buf) return;

    uint8_t *key = memmem(buf, size, SX_ACHIEV_LOCAL_KEY, strlen(SX_ACHIEV_LOCAL_KEY));
    if (!key) {
        SX_DBG("Achievements: no local achievements query in sp.js (bundle changed)");
        free(buf);
        return;
    }

    size_t key_at = (size_t)(key - buf);
    size_t window_start = key_at > SX_ACHIEV_GATE_WINDOW ? key_at - SX_ACHIEV_GATE_WINDOW : 0;

    // The gate's `instanceof` is the last one before the key.
    size_t inst = 0;
    int have_inst = 0;
    for (size_t i = key_at; i > window_start; i--) {
        if (i >= 9 && memcmp(buf + i - 9, "instanceof", 9) == 0) { inst = i - 9; have_inst = 1; break; }
    }
    if (!have_inst) {
        SX_DBG("Achievements: local fallback gate already dropped");
        free(buf);
        return;
    }

    // Cut at the `&&` that joins the error check, right before it.
    size_t cut = 0;
    int have_cut = 0;
    for (size_t i = inst; i > window_start; i--) {
        if (i >= 2 && buf[i - 2] == '&' && buf[i - 1] == '&') { cut = i - 2; have_cut = 1; break; }
    }
    // The gate ends at the comma that opens the next statement.
    size_t end = 0;
    for (size_t i = inst + 9; i < key_at; i++) {
        if (buf[i] == ',') { end = i; break; }
    }
    if (!have_cut || !end) {
        SX_WARN("Achievements: could not locate the local fallback gate in sp.js");
        free(buf);
        return;
    }

    if (!blank_span(buf, size, cut, end)) {
        free(buf);
        return;
    }

    FILE *f = fopen(path, "r+b");
    if (!f) {
        SX_WARN("Achievements: could not open %s", path);
        free(buf);
        return;
    }
    int ok = fseek(f, (long)cut, SEEK_SET) == 0 &&
             fwrite(buf + cut, 1, end - cut, f) == end - cut;
    if (fclose(f) != 0) ok = 0;
    free(buf);
    if (ok)
        SX_LOG("Achievements: local achievement lookup enabled (size preserved)");
    else
        SX_WARN("Achievements: could not patch the local fallback in %s", path);
}


// The library UI keeps achievement progress in a MobX store loaded once at
// startup, so files rewritten after an unlock stay invisible until Steam
// restarts. This patch keeps LoadCacheFile's original body, drops its version
// migration debug string to make room, and bootstraps a tiny polling script
// from the account's librarycache. The script reloads the progress cache and
// app-details entry whenever feats/achiev_cache.c updates its marker file.
#define SX_ACHIEV_LIVE_FIND "async LoadCacheFile("
#define SX_ACHIEV_LIVE_NEXT "async SaveCacheFile("
#define SX_ACHIEV_LIVE_MARK "macsteam_achiev_live_ui.json"
#define SX_ACHIEV_LIVE_MAX_SPAN 2048
#define SX_ACHIEV_LIVE_BOOT \
    ";(function f(){fetch(\"/appdetails/macsteam_achiev_live_ui.json\").then(r=>r.ok?r.text():Promise.reject()).then(eval).catch(()=>setTimeout(f,2e3))})()"

static int build_live_refresh_patch(const uint8_t *start, const uint8_t *next,
                                    char *patch, size_t patch_size,
                                    size_t *patch_len) {
    size_t span = (size_t)(next - start);
    char *work = malloc(span + 1);
    if (!work) return 0;
    memcpy(work, start, span);
    work[span] = '\0';
    size_t len = strlen(work);

    char *dbg = strstr(work, "Debug(\"Loaded achievement cache at version ");
    if (!dbg) { free(work); return 0; }
    char *open = dbg;
    while (open > work && open[-1] != '(') open--;
    if (open == work || open[-1] != '(') { free(work); return 0; }
    open--;
    char *tail = strstr(dbg, ",this.m_achievementProgress=void 0)");
    if (!tail) { free(work); return 0; }
    tail += strlen(",this.m_achievementProgress=void 0)");
    static const char kReplacement[] = "this.m_achievementProgress=void 0";
    size_t old_len = (size_t)(tail - open);
    size_t rep_len = sizeof(kReplacement) - 1;
    if (old_len < rep_len) { free(work); return 0; }
    memmove(open + rep_len, tail, (work + len) - tail);
    memcpy(open, kReplacement, rep_len);
    len -= old_len - rep_len;

    // The endpoint is fixed; use it directly and drop redundant assignments so
    // the retrying bootstrap fits inside the original method span.
    char *file = strstr(work, "achievement_progress.json");
    if (!file) { free(work); return 0; }
    char *bt = file;
    while (bt > work && *bt != '`') bt--;
    if (*bt != '`') { free(work); return 0; }
    char *close = strchr(file, '`');
    if (!close) { free(work); return 0; }
    char *arg_end = close + 1;
    static const char kWithCreds[] = ",{withCredentials:!1}";
    if ((size_t)(work + len - arg_end) >= sizeof(kWithCreds) - 1 &&
        memcmp(arg_end, kWithCreds, sizeof(kWithCreds) - 1) == 0)
        arg_end += sizeof(kWithCreds) - 1;
    static const char kFixedPath[] = "`/appdetails/achievement_progress.json`";
    size_t old_path = (size_t)(arg_end - bt);
    size_t new_path = sizeof(kFixedPath) - 1;
    if (new_path >= old_path) { free(work); return 0; }
    memmove(bt + new_path, arg_end, (work + len) - arg_end);
    memcpy(bt, kFixedPath, new_path);
    len -= old_path - new_path;

    static const char kOldVersion[] = ",this.m_achievementProgress.nVersion=j.data.nVersion";
    char *ver = strstr(work, kOldVersion);
    if (ver) {
        size_t vl = sizeof(kOldVersion) - 1;
        memmove(ver, ver + vl, (work + len) - (ver + vl));
        len -= vl;
    }

    if (len == 0 || work[len - 1] != '}') { free(work); return 0; }
    size_t boot_len = strlen(SX_ACHIEV_LIVE_BOOT);
    size_t out_len = len - 1 + boot_len + 1;
    if (out_len > span || out_len >= patch_size) { free(work); return 0; }
    memcpy(patch, work, len - 1);
    memcpy(patch + len - 1, SX_ACHIEV_LIVE_BOOT, boot_len);
    patch[out_len - 1] = '}';
    free(work);
    *patch_len = out_len;
    return 1;
}

static void patch_live_refresh(const char *path) {
    size_t size = 0;
    uint8_t *buf = sx_slurp_file(path, &size);
    if (!buf) return;

    uint8_t *start = memmem(buf, size, SX_ACHIEV_LIVE_FIND,
                            sizeof(SX_ACHIEV_LIVE_FIND) - 1);
    if (!start) {
        SX_DBG("Achievements: no progress cache loader in sp.js (bundle changed)");
        free(buf);
        return;
    }
    size_t at = (size_t)(start - buf);
    size_t search_size = size - at;
    if (search_size > SX_ACHIEV_LIVE_MAX_SPAN) search_size = SX_ACHIEV_LIVE_MAX_SPAN;
    size_t prefix = sizeof(SX_ACHIEV_LIVE_FIND) - 1;
    uint8_t *next = memmem(start + prefix, search_size - prefix,
                           SX_ACHIEV_LIVE_NEXT, sizeof(SX_ACHIEV_LIVE_NEXT) - 1);
    if (!next) {
        SX_WARN("Achievements: could not locate the progress cache loader end");
        free(buf);
        return;
    }
    size_t span = (size_t)(next - buf) - at;
    if (memmem(start, span, SX_ACHIEV_LIVE_MARK, sizeof(SX_ACHIEV_LIVE_MARK) - 1)) {
        free(buf);
        return;
    }

    char patch[SX_ACHIEV_LIVE_MAX_SPAN];
    size_t repl = 0;
    if (!build_live_refresh_patch(start, next, patch, sizeof(patch), &repl)) {
        SX_WARN("Achievements: could not build the live-refresh patch");
        free(buf);
        return;
    }

    char *out = malloc(span);
    if (!out) { free(buf); return; }
    memcpy(out, patch, repl);
    memset(out + repl, ' ', span - repl);

    FILE *f = fopen(path, "r+b");
    if (!f) {
        SX_WARN("Achievements: could not open %s for the live-refresh patch", path);
        free(out); free(buf);
        return;
    }
    int ok = fseek(f, (long)at, SEEK_SET) == 0 && fwrite(out, 1, span, f) == span;
    if (fclose(f) != 0) ok = 0;
    free(out); free(buf);
    if (ok)
        SX_LOG("Achievements: library progress refreshes live after cache writes");
    else
        SX_WARN("Achievements: could not patch live refresh in %s", path);
}

void sx_achiev_patch_installed_js(void) {
    const char *home = sx_resolve_home();
    if (!home) return;

    char path[2048];
    int n = snprintf(path, sizeof(path),
                     "%s/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamui/sp.js",
                     home);
    if (n < 0 || (size_t)n >= sizeof(path)) return;

    patch_my_achievements(path);
    patch_local_fallback(path);
    patch_live_refresh(path);

    size_t size = 0;
    uint8_t *buf = sx_slurp_file(path, &size);
    if (!buf) return;

    size_t offsets[SX_ACHIEV_PATCHES];
    int wanted[SX_ACHIEV_PATCHES];
    size_t count = 0;
    for (size_t k = 0; k < SX_ACHIEV_PATCHES; k++) {
        uint8_t *hit = memmem(buf, size, kPatches[k].find, strlen(kPatches[k].find));
        if (!hit) {
            if (kPatches[k].required) {
                // Already patched, or this bundle lays the store out differently:
                // either way there is nothing safe to do here.
                SX_DBG("Achievements: sp.js anchor %zu not found; leaving the bundle alone", k);
                free(buf);
                return;
            }
            continue;
        }
        offsets[count] = (size_t)(hit - buf);
        wanted[count] = (int)k;
        count++;
    }
    free(buf);
    if (!count) return;

    FILE *f = fopen(path, "r+b");
    if (!f) {
        SX_WARN("Achievements: could not open %s", path);
        return;
    }
    size_t patched = 0;
    for (size_t i = 0; i < count; i++) {
        const sx_ui_patch_t *p = &kPatches[wanted[i]];
        size_t rlen = strlen(p->replace);
        if (fseek(f, (long)offsets[i], SEEK_SET) == 0 &&
            fwrite(p->replace, 1, rlen, f) == rlen)
            patched++;
        else
            SX_WARN("Achievements: write failed at offset %zu in %s", offsets[i], path);
    }
    if (fclose(f) != 0)
        SX_WARN("Achievements: close failed for %s", path);
    if (patched == count)
        SX_LOG("Achievements: library card reads the achievement cache");
}
