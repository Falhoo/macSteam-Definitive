// Achievement schemas for games Steam's own caches do not cover
//
// Steam only writes appcache/stats/UserGameStatsSchema_<appid>.bin after a stats
// exchange has succeeded for the app, so a game the account does not own has no
// schema until its library page has been opened once. That is what used to make
// an imported game need a restart before its achievements could be listed.
//
// The community's achievement page for an app is public and carries the whole
// schema, so macsteam fetches it directly, keeps a copy and hands it to
// feats/achiev_cache.c. With that, the library cache entry can be built as soon
// as the game is added, and the library shows its achievements on the first page
// open.
#ifndef MACSTEAM_FEATS_ACHIEV_SCHEMA_H
#define MACSTEAM_FEATS_ACHIEV_SCHEMA_H

#include <stdint.h>

#define ACHIEV_API_LEN    128
#define ACHIEV_NAME_LEN   192
#define ACHIEV_DESC_LEN   512
#define ACHIEV_ICON_LEN   256

// One achievement, as both the binary schema and this source describe it.
// stat/bit are what the local stats blob keys its unlock state by: the schema's
// internal_key is stat * 256 + bit.
typedef struct {
    uint32_t stat;
    uint32_t bit;
    char     api[ACHIEV_API_LEN];
    char     name[ACHIEV_NAME_LEN];
    char     desc[ACHIEV_DESC_LEN];
    char     icon[ACHIEV_ICON_LEN];
    int      hidden;
} sx_achiev_t;

// The app's achievement list from macsteam's own copy of the schema. When there
// is no usable copy yet and fetching is allowed, it is fetched now (a few hundred
// milliseconds on a good connection). Returns the number of achievements, which
// is 0 when the game has none or the fetch failed.
int sx_achiev_schema_get(int app_id, int allow_fetch, sx_achiev_t *out, int max);

// Whether a copy of the app's schema is on disk at all, whatever it lists: a
// game with no achievements has one too, and its answer is not worth waiting for
// again.
int sx_achiev_schema_have_copy(int app_id);

#endif // MACSTEAM_FEATS_ACHIEV_SCHEMA_H
