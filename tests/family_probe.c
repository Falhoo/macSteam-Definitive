// Family-sharing memory: what the dylib does with a borrowed licence
#include "config/config.h"
#include "feats/family.h"
#include "steam_types.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static const uint32_t myAccount = 1530268740;      // in loginusers.vdf below
static const uint32_t borrowedApp = 1229490;       // preferred owner is a friend
static const uint32_t ownApp = 4704690;            // preferred owner is this account
static const uint32_t observedApp = 1509960;

static void make_dir(const char *path) {
    char buffer[512];
    snprintf(buffer, sizeof(buffer), "%s", path);
    for (char *p = buffer + 1; *p; p++) {
        if (*p != '/') continue;
        *p = '\0';
        mkdir(buffer, 0755);
        *p = '/';
    }
    mkdir(buffer, 0755);
}

static void write_file(const char *path, const char *text) {
    FILE *f = fopen(path, "w");
    assert(f != NULL);
    fputs(text, f);
    fclose(f);
}

static void put_steam_fixture(const char *home) {
    char dir[512];

    snprintf(dir, sizeof(dir), "%s/Library/Application Support/Steam/config", home);
    make_dir(dir);
    char users[640];
    snprintf(users, sizeof(users), "%s/loginusers.vdf", dir);
    write_file(users,
        "\"users\"\n{\n"
        "\t\"76561199490534468\"\n\t{\n"
        "\t\t\"AccountName\"\t\t\"falhoo\"\n"
        "\t\t\"AutoLogin\"\t\t\"1\"\n"
        "\t\t\"timestamp\"\t\t\"1797132067\"\n"
        "\t}\n"
        "}\n");

    snprintf(dir, sizeof(dir), "%s/Library/Application Support/Steam/steamapps", home);
    make_dir(dir);
    char manifest[640];
    snprintf(manifest, sizeof(manifest), "%s/appmanifest_220440.acf", dir);
    write_file(manifest,
        "\"AppState\"\n{\n"
        "\t\"appid\"\t\t\"220440\"\n"
        "\t\"LastOwner\"\t\t\"76561199233342463\"\n"
        "}\n");
    snprintf(manifest, sizeof(manifest), "%s/appmanifest_504230.acf", dir);
    write_file(manifest,
        "\"AppState\"\n{\n"
        "\t\"appid\"\t\t\"504230\"\n"
        "\t\"LastOwner\"\t\t\"76561199490534468\"\n"
        "}\n");

    snprintf(dir, sizeof(dir), "%s/Library/Application Support/Steam/logs", home);
    make_dir(dir);
    char sharing[640];
    snprintf(sharing, sizeof(sharing), "%s/librarysharing_log.txt", dir);
    write_file(sharing,
        "[2026-12-12 22:24:32] Launching shared app 1229490 : using preferred owner 1273076735\n"
        "[2026-12-12 22:24:32] Launching shared app 4704690 : using preferred owner 1530268740\n"
        "[2026-12-12 22:24:32] Shared lock for app 2161700 changed : "
        "available owner 0, preferred owner 1273076735, current player 1273076735\n");
}

static AppOwnershipInfo_t owned(void) {
    AppOwnershipInfo_t info;
    memset(&info, 0, sizeof(info));
    info.owner = myAccount;
    info.ownsLicense = 1;
    return info;
}

static AppOwnershipInfo_t borrowed(void) {
    AppOwnershipInfo_t info;
    memset(&info, 0, sizeof(info));
    info.realOwner = 1273076735;
    info.familyShared = 1;
    return info;
}

int main(void) {
    char home[] = "/tmp/macsteam-family-XXXXXX";
    assert(mkdtemp(home) != NULL);
    setenv("HOME", home, 1);
    put_steam_fixture(home);

    // What Steam's own library-sharing log says: a game another member owns is
    // left alone, one this account owns is not.
    assert(sx_family_is_shared(borrowedApp) == 1);
    assert(sx_family_skip_app(borrowedApp) == 1);
    assert(sx_family_is_shared(ownApp) == 0);
    assert(sx_family_is_shared(2161700) == 1);   // from a shared lock line

    // An installed game whose manifest names another account was installed from
    // that account's licence; one that names this account was not.
    assert(sx_family_is_shared(220440) == 1);
    assert(sx_family_is_shared(504230) == 0);

    // Nothing recorded about this one yet: macSteam adds it as usual.
    assert(sx_family_is_shared(observedApp) == 0);
    assert(sx_family_skip_app(observedApp) == 0);

    // Steam says nobody owns it: not a family copy.
    AppOwnershipInfo_t info;
    memset(&info, 0, sizeof(info));
    sx_family_observe(observedApp, &info, 0, myAccount);
    assert(sx_family_is_shared(observedApp) == 0);

    // Steam says the licence belongs to somebody else: remember it, including in
    // the file the next launch reads.
    info = borrowed();
    sx_family_observe(observedApp, &info, 0, myAccount);
    assert(sx_family_is_shared(observedApp) == 1);
    assert(sx_family_skip_app(observedApp) == 1);

    char list[512];
    snprintf(list, sizeof(list),
             "%s/Library/Application Support/macsteam/family-shared.apps", home);
    char line[64] = {0};
    FILE *saved = fopen(list, "r");
    assert(saved != NULL);
    assert(fgets(line, sizeof(line), saved) != NULL);
    fclose(saved);
    assert(atoi(line) == (int)observedApp);

    // A missing ownership struct is not evidence of anything.
    sx_family_observe(observedApp, NULL, 0, myAccount);
    assert(sx_family_is_shared(observedApp) == 1);

    // Buying it afterwards takes it back out of the family list.
    info = owned();
    sx_family_observe(observedApp, &info, 1, myAccount);
    assert(sx_family_is_shared(observedApp) == 0);

    // App 0 is never anything.
    assert(sx_family_is_shared(0) == 0);

    // The bypass is off until the setting says so, and then only borrowed apps are
    // its business.
    assert(sx_family_bypass_enabled() == 0);
    assert(sx_family_bypass_app(observedApp) == 0);

    sx_config_t *cfg = calloc(1, sizeof(*cfg));
    cfg->family_bypass = 1;
    cfg->app_ids = calloc(1, sizeof(int));
    cfg->app_ids[0] = (int)observedApp;
    cfg->app_count = 1;
    sx_config_current = cfg;

    // The owned answer above forgot the app, so borrow it again first.
    info = borrowed();
    sx_family_observe(observedApp, &info, 0, myAccount);
    assert(sx_family_is_shared(observedApp) == 1);

    assert(sx_family_bypass_enabled() == 1);
    assert(sx_family_bypass_app(observedApp) == 1);   // borrowed, bypassed
    assert(sx_family_bypass_app(ownApp) == 0);        // not borrowed
    assert(sx_family_bypass_app(0) == 0);

    // The group's running-apps notification is recognised by its name in the raw
    // packet, and nothing else is taken for it.
    {
        char wire[] = "\x08\xF1\x01\x12\x26" "FamilyGroupsClient.NotifyRunningApps#1";
        CNetPacket_t packet;
        memset(&packet, 0, sizeof(packet));
        packet.pubData = (uint8_t *)wire;
        packet.cubData = (uint32_t)strlen(wire);
        assert(sx_family_drop_packet(&packet) == 1);

        strcpy(wire, "\x08\xF1\x01\x12\x0B" "FriendInvite#1");
        packet.cubData = (uint32_t)strlen(wire);
        assert(sx_family_drop_packet(&packet) == 0);

        // An empty or absent packet is not a drop, and neither is one when the
        // setting is off.
        packet.cubData = 0;
        assert(sx_family_drop_packet(&packet) == 0);
        assert(sx_family_drop_packet(NULL) == 0);
        cfg->family_bypass = 0;
        packet.cubData = (uint32_t)strlen(wire);
        assert(sx_family_drop_packet(&packet) == 0);
    }

    printf("family probe: ok\n");
    return 0;
}
