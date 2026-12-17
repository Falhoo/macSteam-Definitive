#include "session.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// SteamID64 of account id 0: a SteamID64 is a 64-bit account id with this added.
#define SX_STEAMID64_BASE 76561197960265728ULL

static uint32_t g_account_id = 0;
// The id Steam itself reports is authoritative; the one read from loginusers.vdf
// is only a fallback (the file can be stale after switching account).
static int g_account_id_from_steam = 0;

// The account Steam itself last logged in with: loginusers.vdf has one block per
// account, keyed by its SteamID64, and the one this launch uses is marked
// "MostRecent" "1". Without it the first account in the file is taken.
static uint32_t read_account_id(void) {
    const char *home = getenv("HOME");
    if (!home || !*home) return 0;
    char path[1024];
    snprintf(path, sizeof(path), "%s/Library/Application Support/Steam/config/loginusers.vdf", home);
    FILE *f = fopen(path, "r");
    if (!f) return 0;

    unsigned long long most_recent = 0, first = 0, current = 0;
    char line[512];
    while (fgets(line, sizeof(line), f)) {
        // A line that is just a quoted SteamID64 opens an account block.
        const char *q1 = strchr(line, '"');
        if (q1) {
            char *end = NULL;
            unsigned long long id = strtoull(q1 + 1, &end, 10);
            if (end && *end == '"' && end - (q1 + 1) == 17 && id > SX_STEAMID64_BASE) {
                current = id;
                if (!first) first = id;
            }
        }
        if (current && strstr(line, "\"MostRecent\"") && strstr(line, "\"1\""))
            most_recent = current;
    }
    fclose(f);

    unsigned long long id = most_recent ? most_recent : first;
    return id > SX_STEAMID64_BASE ? (uint32_t)(id - SX_STEAMID64_BASE) : 0;
}

uint32_t sx_session_account_id(void) {
    if (!g_account_id) g_account_id = read_account_id();
    return g_account_id;
}

void sx_session_set_account_id(uint32_t account_id) {
    if (!account_id || g_account_id_from_steam) return;
    g_account_id = account_id;
    g_account_id_from_steam = 1;
}
