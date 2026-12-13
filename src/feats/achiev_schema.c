// Achievement schema from the community
//
// See achiev_schema.h for why this exists. The page it reads
//
//     https://steamcommunity.com/achievements/<appid>?l=english
//
// is the community's public list of a game's achievements, rendered from the
// same schema the client uses. It is an HTML page with the data in a JSON blob
// (<script id="valve-ssr-data"> → renderContext.queryData → queries → a state
// whose data holds `groups`), which is why the parse below walks that shape and
// gives up quietly when Valve redesigns the page: the client's own caches and the
// querycache remain as sources, so a bad parse costs nothing but a missing card.
//
// A copy is kept per app so the page is read once, not on every sync. Unlocks
// still come from the local stats blob (feats/achiev_cache.c); this file only
// says which achievements exist.

#include "achiev_schema.h"

#include "../util/file.h"
#include "../util/log.h"
#include "../../vendor/cJSON.h"

#include <CoreFoundation/CoreFoundation.h>
#include <CFNetwork/CFNetwork.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define SCHEMA_URL_FMT \
    "https://steamcommunity.com/achievements/%d?l=english"

// The biggest pages are the games with hundreds of achievements (Halo's 700 are
// about 1 MB of HTML); 8 MB is far past anything seen, and the read stops there
// instead of growing without bound if the page ever becomes a mistake.
#define SCHEMA_PAGE_MAX   (8 * 1024 * 1024)
#define SCHEMA_FETCH_TIMEOUT 12.0

// How long a copy is trusted. Achievement lists change when a game adds
// achievements, which is not often; a stale card is better than a fetch on every
// launch, and a game that adds achievements still gets its list from the client
// once its page is opened.
#define SCHEMA_TTL_SEC (14 * 24 * 60 * 60)

// After a fetch fails (no network, page unavailable) give up on the network for a
// while instead of stalling the sync of every other app behind a timeout.
#define SCHEMA_DOWN_SEC 300
static time_t g_down_until;

static void copy_str(char *dst, size_t cap, const char *src) {
    if (!dst || cap == 0) return;
    if (!src) { dst[0] = '\0'; return; }
    size_t n = strlen(src);
    if (n >= cap) n = cap - 1;
    memcpy(dst, src, n);
    dst[n] = '\0';
}

static int snapshot_dir(char *buf, size_t cap) {
    const char *home = sx_resolve_home();
    if (!home) return -1;
    // A subdirectory of achievements/: the plain achievements/ directory belongs
    // to the unlock snapshots (core/stats_cache.c and the shape earlier builds
    // wrote), and a schema copy must not be mistaken for one of those.
    char parent[1100];
    sx_macsteam_support_path(parent, sizeof(parent), home, "achievements");
    mkdir(parent, 0755);
    sx_macsteam_support_path(buf, cap, home, "achievements/schema");
    mkdir(buf, 0755);
    return 0;
}

// A GET into a growable buffer. NULL on any failure, including a timeout.
static char *fetch_page(const char *url, size_t *out_len) {
    CFURLRef u = CFURLCreateWithBytes(NULL, (const UInt8 *)url,
                                      (CFIndex)strlen(url),
                                      kCFStringEncodingUTF8, NULL);
    if (!u) return NULL;

    CFHTTPMessageRef req =
        CFHTTPMessageCreateRequest(NULL, CFSTR("GET"), u, kCFHTTPVersion1_1);
    CFRelease(u);
    if (!req) return NULL;

    CFHTTPMessageSetHeaderFieldValue(req, CFSTR("User-Agent"), CFSTR("macsteam"));
    CFHTTPMessageSetHeaderFieldValue(req, CFSTR("Accept"), CFSTR("text/html"));
    CFHTTPMessageSetHeaderFieldValue(req, CFSTR("Accept-Language"), CFSTR("en"));

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    CFReadStreamRef stream = CFReadStreamCreateForHTTPRequest(NULL, req);
#pragma clang diagnostic pop
    CFRelease(req);
    if (!stream) return NULL;

    CFReadStreamScheduleWithRunLoop(stream, CFRunLoopGetCurrent(),
                                    kCFRunLoopDefaultMode);
    if (!CFReadStreamOpen(stream)) {
        CFReadStreamUnscheduleFromRunLoop(stream, CFRunLoopGetCurrent(),
                                          kCFRunLoopDefaultMode);
        CFRelease(stream);
        return NULL;
    }

    size_t cap = 512 * 1024, len = 0;
    char *buf = malloc(cap);
    int timed_out = 0;
    CFAbsoluteTime deadline = CFAbsoluteTimeGetCurrent() + SCHEMA_FETCH_TIMEOUT;

    while (buf) {
        CFStreamStatus st = CFReadStreamGetStatus(stream);
        if (st == kCFStreamStatusAtEnd || st == kCFStreamStatusError) break;

        if (CFReadStreamHasBytesAvailable(stream)) {
            if (len + 1 >= SCHEMA_PAGE_MAX) break;
            if (len + 65536 >= cap) {
                size_t grown = cap * 2;
                if (grown > SCHEMA_PAGE_MAX) grown = SCHEMA_PAGE_MAX;
                char *bigger = realloc(buf, grown);
                if (!bigger) { free(buf); buf = NULL; break; }
                buf = bigger;
                cap = grown;
            }
            CFIndex n = CFReadStreamRead(stream, (UInt8 *)buf + len,
                                         (CFIndex)(cap - len - 1));
            if (n <= 0) break;
            len += (size_t)n;
            continue;
        }

        CFTimeInterval remaining = deadline - CFAbsoluteTimeGetCurrent();
        if (remaining <= 0) { timed_out = 1; break; }
        CFRunLoopRunInMode(kCFRunLoopDefaultMode,
                           remaining < 0.25 ? remaining : 0.25, true);
    }

    CFReadStreamUnscheduleFromRunLoop(stream, CFRunLoopGetCurrent(),
                                      kCFRunLoopDefaultMode);
    CFReadStreamClose(stream);
    CFRelease(stream);

    if (!buf) return NULL;
    if (timed_out || len == 0) { free(buf); return NULL; }
    buf[len] = '\0';
    if (out_len) *out_len = len;
    return buf;
}

// The query the achievements page answers with: the first one carrying a list of
// groups.
static cJSON *pages_groups(cJSON *query_list) {
    cJSON *query;
    cJSON_ArrayForEach(query, query_list) {
        cJSON *state = cJSON_GetObjectItemCaseSensitive(query, "state");
        cJSON *data = cJSON_GetObjectItemCaseSensitive(state, "data");
        if (!cJSON_IsObject(data)) continue;
        if (cJSON_IsArray(cJSON_GetObjectItemCaseSensitive(data, "groups")))
            return data;
    }
    return NULL;
}

// Fills out[] from the page's HTML. Returns the number of achievements, or -1
// when the page is not the one this expects.
static int parse_page(const char *html, sx_achiev_t *out, int max) {
    const char *mark = strstr(html, "id=\"valve-ssr-data\"");
    if (!mark) return -1;
    const char *start = strchr(mark, '>');
    if (!start) return -1;
    start++;
    const char *end = strstr(start, "</script>");
    if (!end || end <= start) return -1;

    size_t len = (size_t)(end - start);
    char *text = malloc(len + 1);
    if (!text) return -1;
    memcpy(text, start, len);
    text[len] = '\0';

    cJSON *doc = cJSON_Parse(text);
    free(text);
    if (!doc) return -1;

    int count = -1;
    cJSON *render = cJSON_GetObjectItemCaseSensitive(doc, "renderContext");
    cJSON *query_data = cJSON_GetObjectItemCaseSensitive(render, "queryData");
    if (cJSON_IsString(query_data)) {
        cJSON *queries = cJSON_Parse(query_data->valuestring);
        if (queries) {
            cJSON *data = pages_groups(cJSON_GetObjectItemCaseSensitive(queries, "queries"));
            cJSON *groups = cJSON_GetObjectItemCaseSensitive(data, "groups");
            if (cJSON_IsArray(groups)) {
                count = 0;
                cJSON *group;
                cJSON_ArrayForEach(group, groups) {
                    cJSON *achievements =
                        cJSON_GetObjectItemCaseSensitive(group, "achievements");
                    if (!cJSON_IsArray(achievements)) continue;
                    cJSON *entry;
                    cJSON_ArrayForEach(entry, achievements) {
                        if (count >= max) break;
                        if (cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(entry, "archived")))
                            continue;

                        sx_achiev_t *a = &out[count];
                        memset(a, 0, sizeof(*a));

                        cJSON *key = cJSON_GetObjectItemCaseSensitive(entry, "internal_key");
                        if (cJSON_IsNumber(key)) {
                            uint32_t k = (uint32_t)key->valuedouble;
                            a->stat = k >> 8;
                            a->bit = k & 0xFF;
                        }

                        cJSON *api = cJSON_GetObjectItemCaseSensitive(entry, "api_name");
                        cJSON *name = cJSON_GetObjectItemCaseSensitive(entry, "name");
                        cJSON *desc = cJSON_GetObjectItemCaseSensitive(entry, "description");
                        cJSON *icon = cJSON_GetObjectItemCaseSensitive(entry, "icon_unachieved");
                        copy_str(a->api, sizeof(a->api),
                                 cJSON_IsString(api) ? api->valuestring : "");
                        copy_str(a->name, sizeof(a->name),
                                 cJSON_IsString(name) ? name->valuestring : "");
                        copy_str(a->desc, sizeof(a->desc),
                                 cJSON_IsString(desc) ? desc->valuestring : "");
                        copy_str(a->icon, sizeof(a->icon),
                                 cJSON_IsString(icon) ? icon->valuestring : "");
                        a->hidden =
                            cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(entry, "hidden"));

                        if (!a->api[0] && !a->name[0]) continue;
                        count++;
                    }
                }
            }
            cJSON_Delete(queries);
        }
    }

    cJSON_Delete(doc);
    return count;
}

static int snapshot_write(int app_id, const sx_achiev_t *list, int count) {
    char dir[1200], path[1400], tmp[1500];
    if (snapshot_dir(dir, sizeof(dir)) != 0) return -1;

    cJSON *doc = cJSON_CreateObject();
    if (!doc) return -1;
    cJSON_AddNumberToObject(doc, "version", 1);
    cJSON_AddNumberToObject(doc, "appid", app_id);
    cJSON_AddNumberToObject(doc, "fetched", (double)time(NULL));
    cJSON *items = cJSON_AddArrayToObject(doc, "achievements");
    if (!items) { cJSON_Delete(doc); return -1; }

    for (int i = 0; i < count; i++) {
        cJSON *item = cJSON_CreateObject();
        if (!item) break;
        cJSON_AddNumberToObject(item, "key", (double)(list[i].stat * 256u + list[i].bit));
        cJSON_AddStringToObject(item, "api", list[i].api);
        cJSON_AddStringToObject(item, "name", list[i].name);
        cJSON_AddStringToObject(item, "desc", list[i].desc);
        cJSON_AddStringToObject(item, "icon", list[i].icon);
        cJSON_AddBoolToObject(item, "hidden", list[i].hidden != 0);
        cJSON_AddItemToArray(items, item);
    }

    char *text = cJSON_PrintUnformatted(doc);
    cJSON_Delete(doc);
    if (!text) return -1;

    snprintf(path, sizeof(path), "%s/%d.json", dir, app_id);
    snprintf(tmp, sizeof(tmp), "%s.macsteam-new", path);

    int rc = -1;
    FILE *f = fopen(tmp, "wb");
    if (f) {
        size_t len = strlen(text);
        int ok = fwrite(text, 1, len, f) == len && fflush(f) == 0;
        if (fclose(f) != 0) ok = 0;
        if (ok) {
            chmod(tmp, 0644);
            if (rename(tmp, path) == 0) rc = 0;
        }
        if (rc != 0) unlink(tmp);
    }
    cJSON_free(text);
    return rc;
}

// Reads the copy. *fetched gets the timestamp it was written with; a missing copy
// returns 0 and leaves *fetched at 0.
static int snapshot_read(int app_id, sx_achiev_t *out, int max, time_t *fetched) {
    char dir[1200], path[1400];
    if (snapshot_dir(dir, sizeof(dir)) != 0) return 0;
    snprintf(path, sizeof(path), "%s/%d.json", dir, app_id);

    size_t len = 0;
    uint8_t *raw = sx_slurp_file(path, &len);
    if (!raw) return 0;
    cJSON *doc = cJSON_Parse((const char *)raw);
    free(raw);
    if (!doc) return 0;

    if (fetched) {
        cJSON *when = cJSON_GetObjectItemCaseSensitive(doc, "fetched");
        *fetched = cJSON_IsNumber(when) ? (time_t)when->valuedouble : 0;
    }

    int count = 0;
    cJSON *items = cJSON_GetObjectItemCaseSensitive(doc, "achievements");
    if (cJSON_IsArray(items)) {
        cJSON *item;
        cJSON_ArrayForEach(item, items) {
            if (count >= max) break;
            sx_achiev_t *a = &out[count];
            memset(a, 0, sizeof(*a));

            cJSON *key = cJSON_GetObjectItemCaseSensitive(item, "key");
            if (cJSON_IsNumber(key)) {
                uint32_t k = (uint32_t)key->valuedouble;
                a->stat = k >> 8;
                a->bit = k & 0xFF;
            }
            cJSON *api = cJSON_GetObjectItemCaseSensitive(item, "api");
            cJSON *name = cJSON_GetObjectItemCaseSensitive(item, "name");
            cJSON *desc = cJSON_GetObjectItemCaseSensitive(item, "desc");
            cJSON *icon = cJSON_GetObjectItemCaseSensitive(item, "icon");
            copy_str(a->api, sizeof(a->api), cJSON_IsString(api) ? api->valuestring : "");
            copy_str(a->name, sizeof(a->name), cJSON_IsString(name) ? name->valuestring : "");
            copy_str(a->desc, sizeof(a->desc), cJSON_IsString(desc) ? desc->valuestring : "");
            copy_str(a->icon, sizeof(a->icon), cJSON_IsString(icon) ? icon->valuestring : "");
            a->hidden = cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(item, "hidden"));
            count++;
        }
    }

    cJSON_Delete(doc);
    return count;
}

static int fetch_and_store(int app_id, sx_achiev_t *out, int max) {
    char url[256];
    snprintf(url, sizeof(url), SCHEMA_URL_FMT, app_id);

    char *html = fetch_page(url, NULL);
    if (!html) {
        g_down_until = time(NULL) + SCHEMA_DOWN_SEC;
        SX_DBG("[achiev-schema] app %d: could not read the community page", app_id);
        return 0;
    }

    int count = parse_page(html, out, max);
    free(html);

    if (count < 0) {
        g_down_until = time(NULL) + SCHEMA_DOWN_SEC;
        SX_WARN("[achiev-schema] app %d: community page did not parse (layout changed?)",
                app_id);
        return 0;
    }

    // Stored even when it is empty: a game with no achievements is a real answer,
    // and re-reading the page for it on every launch is not.
    snapshot_write(app_id, out, count);
    if (count > 0)
        SX_LOG("[achiev-schema] app %d: %d achievement(s) read from the community",
               app_id, count);
    else
        SX_DBG("[achiev-schema] app %d: no achievements on its community page", app_id);
    return count;
}

int sx_achiev_schema_get(int app_id, int allow_fetch, sx_achiev_t *out, int max) {
    if (app_id <= 0 || !out || max <= 0) return 0;

    time_t fetched = 0;
    int count = snapshot_read(app_id, out, max, &fetched);
    if (count > 0 && fetched > 0 && time(NULL) - fetched < SCHEMA_TTL_SEC)
        return count;

    if (!allow_fetch) return count > 0 ? count : 0;

    time_t now = time(NULL);
    if (g_down_until > now) return count > 0 ? count : 0;

    int fresh = fetch_and_store(app_id, out, max);
    if (fresh > 0) return fresh;
    return count > 0 ? count : 0;
}

int sx_achiev_schema_have_copy(int app_id) {
    char dir[1200], path[1400];
    if (app_id <= 0 || snapshot_dir(dir, sizeof(dir)) != 0) return 0;
    snprintf(path, sizeof(path), "%s/%d.json", dir, app_id);
    return access(path, R_OK) == 0;
}
