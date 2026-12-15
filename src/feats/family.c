// Apps the account already has through Steam Families
//
// Steam Families hands out borrowed licences, and Steam answers for those apps
// itself. macSteam used to spoof ownership for every configured app regardless,
// which turned a game the account merely borrows into one it appears to own: it
// was added to the subscribed list, its family-sharing badge went away, and the
// member who actually owns it saw it as taken.
//
// Steam's own answer says which is which, but only once it is asked, which is
// after the library has been built for that session. So the answer is remembered
// on disk: the first time Steam says an app is borrowed, it is filed here, and
// from the next launch on it is left alone entirely.
#include "family.h"
#include "../util/file.h"
#include "../util/log.h"

#include <dirent.h>
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

#define FAMILY_MAX 512

static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static uint32_t g_shared[FAMILY_MAX];
static int g_shared_count = -1;   // -1 = not loaded yet

// Apps Steam's own library-sharing log calls somebody else's. Separate from the
// list above so an ownership answer cannot clear what Steam already recorded.
static uint32_t g_loaned[FAMILY_MAX];
static int g_loaned_count = -1;

// The account signed in here, from loginusers.vdf.
static uint32_t g_account = 0;
static unsigned long long g_steam_id = 0;
static int g_account_loaded = 0;

static void family_steam_path(char *buf, size_t size, const char *rel) {
    snprintf(buf, size, "%s/Library/Application Support/Steam/%s", sx_resolve_home(), rel);
}

// Steam records the family group and who owns what in its own logs; the account
// is the one that logs in without a password.
static uint32_t family_my_account(void) {
    if (g_account_loaded) return g_account;
    g_account_loaded = 1;

    char path[512];
    family_steam_path(path, sizeof(path), "config/loginusers.vdf");
    FILE *f = fopen(path, "r");
    if (!f) return 0;

    char line[256];
    unsigned long long candidate = 0, autoLogin = 0, latest = 0, latestTime = 0;
    unsigned long long current = 0, currentTime = 0;
    int currentAuto = 0;
    while (fgets(line, sizeof(line), f)) {
        unsigned long long id = 0;
        if (sscanf(line, " \"%llu\"", &id) == 1 && id > 76561197960265728ULL) {
            current = id; currentTime = 0; currentAuto = 0;
            continue;
        }
        unsigned long long stamp = 0;
        if (sscanf(line, " \"timestamp\" \"%llu\"", &stamp) == 1) { currentTime = stamp; continue; }
        if (strstr(line, "\"AutoLogin\"") && strstr(line, "\"1\"")) currentAuto = 1;

        if (strstr(line, "}") && current) {
            if (currentAuto) { candidate = current; autoLogin = 1; }
            if (currentTime > latestTime) { latestTime = currentTime; latest = current; }
            current = 0;
        }
    }
    fclose(f);

    unsigned long long steamId = autoLogin ? candidate : latest;
    if (steamId > 76561197960265728ULL) {
        g_steam_id = steamId;
        g_account = (uint32_t)(steamId - 76561197960265728ULL);
    }
    return g_account;
}

// "Launching shared app 1229490 : using preferred owner 1273076735" and
// "Shared lock for app N changed : available owner 0, preferred owner P, ...".
// A preferred owner other than this account means the copy is borrowed.
static void family_load_shared_log_locked(void) {
    if (g_loaned_count >= 0) return;
    g_loaned_count = 0;

    uint32_t me = family_my_account();
    char path[512];
    family_steam_path(path, sizeof(path), "logs/librarysharing_log.txt");
    FILE *f = fopen(path, "r");
    if (!f) return;

    char line[512];
    while (fgets(line, sizeof(line), f) && g_loaned_count < FAMILY_MAX) {
        const char *at = strstr(line, "shared app ");
        if (!at) at = strstr(line, "Shared lock for app ");
        if (!at) continue;
        const char *digits = at + strlen(strstr(line, "shared app ") ? "shared app " : "Shared lock for app ");
        uint32_t appId = (uint32_t)strtoul(digits, NULL, 10);
        if (appId == 0) continue;

        const char *ownerText = strstr(line, "preferred owner ");
        if (!ownerText) continue;
        uint32_t owner = (uint32_t)strtoul(ownerText + strlen("preferred owner "), NULL, 10);
        if (owner == 0 || (me != 0 && owner == me)) continue;

        int known = 0;
        for (int i = 0; i < g_loaned_count; i++) {
            if (g_loaned[i] == appId) { known = 1; break; }
        }
        if (!known) g_loaned[g_loaned_count++] = appId;
    }
    fclose(f);

    if (g_loaned_count > 0)
        SX_LOG("family: %d app(s) in the library belong to other members; leaving them to Steam",
               g_loaned_count);
}

// Steam writes the account whose licence was used to install a game into its
// manifest, so a game installed from somebody else's library says so on disk.
// That is what an unowned but installed family copy looks like.
static void family_load_manifests_locked(void) {
    static int loaded = 0;
    if (loaded) return;
    loaded = 1;

    if (family_my_account() == 0) return;
    unsigned long long me = g_steam_id ? g_steam_id
        : 76561197960265728ULL + (unsigned long long)g_account;

    char libraries[8][512];
    int library_count = 0;

    char steamapps[512];
    snprintf(steamapps, sizeof(steamapps), "%s/Library/Application Support/Steam/steamapps",
             sx_resolve_home());
    snprintf(libraries[library_count++], sizeof(libraries[0]), "%s", steamapps);

    char folders[512];
    snprintf(folders, sizeof(folders), "%s/libraryfolders.vdf", steamapps);
    FILE *vdf = fopen(folders, "r");
    if (vdf) {
        char line[512];
        while (fgets(line, sizeof(line), vdf) && library_count < 8) {
            char *at = strstr(line, "\"path\"");
            if (!at) continue;
            char *first = strchr(at + 6, '"');
            if (!first) continue;
            char *last = strchr(first + 1, '"');
            if (!last) continue;
            size_t len = (size_t)(last - first - 1);
            if (len == 0 || len > 400) continue;
            snprintf(libraries[library_count], sizeof(libraries[0]), "%.*s/steamapps",
                     (int)len, first + 1);
            library_count++;
        }
        fclose(vdf);
    }

    for (int i = 0; i < library_count; i++) {
        DIR *dir = opendir(libraries[i]);
        if (!dir) continue;
        struct dirent *entry;
        while ((entry = readdir(dir)) != NULL && g_loaned_count < FAMILY_MAX) {
            unsigned int appId = 0;
            if (sscanf(entry->d_name, "appmanifest_%u.acf", &appId) != 1 || appId == 0)
                continue;

            char path[1024];
            snprintf(path, sizeof(path), "%s/%s", libraries[i], entry->d_name);
            FILE *manifest = fopen(path, "r");
            if (!manifest) continue;

            unsigned long long owner = 0;
            char line[256];
            while (fgets(line, sizeof(line), manifest)) {
                if (strstr(line, "\"LastOwner\"") &&
                    sscanf(line, " \"LastOwner\" \"%llu\"", &owner) == 1)
                    break;
            }
            fclose(manifest);

            if (owner == 0 || owner == me) continue;

            int known = 0;
            for (int k = 0; k < g_loaned_count; k++) {
                if (g_loaned[k] == appId) { known = 1; break; }
            }
            if (known) continue;
            g_loaned[g_loaned_count++] = appId;
            SX_LOG("family: appid %u was installed from another account's licence", appId);
        }
        closedir(dir);
    }
}

static int family_path(char *buf, size_t size) {
    const char *home = sx_resolve_home();
    if (!home) return -1;
    sx_macsteam_support_path(buf, size, home, "family-shared.apps");
    return 0;
}

// Caller holds the lock.
static void family_load_locked(void) {
    if (g_shared_count >= 0) return;
    g_shared_count = 0;

    char path[512];
    if (family_path(path, sizeof(path)) != 0) return;

    FILE *f = fopen(path, "r");
    if (!f) return;

    char line[64];
    while (fgets(line, sizeof(line), f) && g_shared_count < FAMILY_MAX) {
        uint32_t id = 0;
        if (sscanf(line, "%u", &id) != 1 || id == 0) continue;
        g_shared[g_shared_count++] = id;
    }
    fclose(f);
}

// The support folder is there once macSteam has run, but a fresh account or a
// test harness may not have it yet.
static void family_ensure_dir(const char *path) {
    char buffer[512];
    size_t len = strlen(path);
    if (len == 0 || len >= sizeof(buffer)) return;
    memcpy(buffer, path, len + 1);

    for (size_t i = 1; i < len; i++) {
        if (buffer[i] != '/') continue;
        char saved = buffer[i];
        buffer[i] = '\0';
        if (mkdir(buffer, 0755) != 0 && errno != EEXIST) { /* keep going */ }
        buffer[i] = saved;
    }
    if (mkdir(buffer, 0755) != 0 && errno != EEXIST) { /* keep going */ }
}

// Caller holds the lock.
static void family_save_locked(void) {
    char path[512];
    if (family_path(path, sizeof(path)) != 0) return;

    char dir[512];
    snprintf(dir, sizeof(dir), "%s/Library/Application Support/macsteam", sx_resolve_home());
    family_ensure_dir(dir);

    FILE *f = fopen(path, "w");
    if (!f) {
        SX_WARN("family: could not write %s", path);
        return;
    }
    for (int i = 0; i < g_shared_count; i++)
        fprintf(f, "%u\n", g_shared[i]);
    fclose(f);
}

// Caller holds the lock.
static int family_index_locked(uint32_t appId) {
    for (int i = 0; i < g_shared_count; i++) {
        if (g_shared[i] == appId) return i;
    }
    return -1;
}

static void family_remember(uint32_t appId) {
    pthread_mutex_lock(&g_lock);
    family_load_locked();
    if (family_index_locked(appId) < 0 && g_shared_count < FAMILY_MAX) {
        g_shared[g_shared_count++] = appId;
        family_save_locked();
        SX_LOG("family: appid %u is borrowed; leaving it to Steam from now on", appId);
    }
    pthread_mutex_unlock(&g_lock);
}

static void family_forget(uint32_t appId) {
    pthread_mutex_lock(&g_lock);
    family_load_locked();
    int index = family_index_locked(appId);
    if (index >= 0) {
        g_shared[index] = g_shared[--g_shared_count];
        family_save_locked();
        SX_LOG("family: appid %u is owned now; adding it again", appId);
    }
    pthread_mutex_unlock(&g_lock);
}

int sx_family_is_shared(uint32_t appId) {
    if (appId == 0) return 0;

    pthread_mutex_lock(&g_lock);
    family_load_locked();
    family_load_shared_log_locked();
    family_load_manifests_locked();
    int shared = family_index_locked(appId) >= 0;
    for (int i = 0; !shared && i < g_loaned_count; i++)
        shared = g_loaned[i] == appId;
    pthread_mutex_unlock(&g_lock);
    return shared;
}

int sx_family_skip_app(uint32_t appId) {
    return sx_family_is_shared(appId);
}

void sx_family_observe(uint32_t appId, const AppOwnershipInfo_t *info,
                       int result, uint32_t accountId) {
    (void)accountId;
    if (appId == 0 || !info) return;

    SX_LOG_ONCE_KEY(appId,
                    "CheckAppOwnership: appid %u orig=%d owner=%u realOwner=%u "
                    "familyShared=%d ownsLicense=%d",
                    appId, result, info->owner, info->realOwner,
                    info->familyShared, info->ownsLicense);

    // The flag Steam sets for a shared licence, or a licence whose real owner is
    // somebody else while Steam itself says the account is not licensed. An
    // app macSteam already added answers yes, so it never counts as borrowed.
    int looksBorrowed = info->familyShared != 0
        || (result == 0 && info->realOwner != 0 && !info->ownsLicense
            && (info->owner == 0 || info->realOwner != info->owner));

    if (looksBorrowed) {
        family_remember(appId);
        return;
    }

    // A licence the account holds itself, bought instead of borrowed, so the
    // remembered entry goes away and the app is added again. Steam's early calls
    // happen before it knows which account it is, so only a yes counts.
    if (result) family_forget(appId);
}

// MARK: - Family bypass

// Steam Families gives one running copy per game to the group. A member who
// borrows a game and starts it is playing *that* copy, so Steam counts the group's
// copy as taken and tells everybody else in the group to stop; on top of that the
// client applies the borrowed-licence timer and closes the game after two minutes
// when the owner starts theirs.
//
// The bypass hands Steam an ownership answer that says the account owns the app
// outright (own licence, no borrowed flags) and keeps it out of the family
// bookkeeping, so the client never runs the shared-copy path. The cost is that the
// game is treated as the account's own in the library, which is exactly what the
// setting says.
//
// The one thing an ownership answer cannot change is the client's own group
// notifications: those come over the wire, which is what sx_family_drop_packet
// below is for.
#include "../config/config.h"

int sx_family_bypass_enabled(void) {
    sx_config_t *cfg = sx_config_current;
    return cfg && cfg->family_bypass;
}

int sx_family_bypass_app(uint32_t appId) {
    return appId != 0 && sx_family_bypass_enabled() && sx_family_is_shared(appId);
}

// The group's running-apps notification, as it arrives. The message is a protobuf
// and its type is only resolved after the parse, so the job name is looked for in
// the raw packet instead of decoding it: it is specific enough to match nothing
// else, and a false positive would only mean one dropped notification.
#define FAMILY_PACKET_SCAN_MAX 4096

static int family_packet_holds(const uint8_t *p, size_t len, const char *needle) {
    size_t n = strlen(needle);
    if (!p || len < n) return 0;
    for (size_t i = 0; i + n <= len; i++) {
        if (p[i] == (uint8_t)needle[0] && memcmp(p + i, needle, n) == 0) return 1;
    }
    return 0;
}

// IMsgNetPacket is a ref-counted C++ interface, not a CNetPacket struct: the
// packet bytes come from its vtable. The client's interface carries more
// entries than the public SDK header, so the accessors sit at slots 11/12
// (steamclient: slot 11 = PubData(), slot 12 = CubData()). Reading the
// object as a CNetPacket_t read a refcount as a pointer and crashed Steam.
typedef uint64_t (*sx_family_vfn_t)(const void *);

static int family_packet_data(const void *netPacket, const uint8_t **data, size_t *len) {
    if (!netPacket) return 0;
    const void *vt0 = *(const void *const *)netPacket;
    if (!vt0) return 0;
    const void *const *vt = (const void *const *)vt0;
    uint64_t p = ((sx_family_vfn_t)(uintptr_t)vt[11])(netPacket);
    uint64_t n = ((sx_family_vfn_t)(uintptr_t)vt[12])(netPacket);
    if (p == 0 || n == 0 || n > (1u << 20)) return 0;
    *data = (const uint8_t *)(uintptr_t)p;
    *len = (size_t)n;
    return 1;
}

int sx_family_drop_packet(const CNetPacket_t *packet) {
    if (!sx_family_bypass_enabled()) return 0;

    const uint8_t *data = NULL;
    size_t len = 0;
    if (!family_packet_data(packet, &data, &len)) return 0;

    if (len > FAMILY_PACKET_SCAN_MAX) len = FAMILY_PACKET_SCAN_MAX;
    if (!family_packet_holds(data, len, "NotifyRunningApps")) return 0;

    SX_LOG_ONCE_KEY(0xF1, "family bypass: dropped a group running-apps notification");
    return 1;
}
