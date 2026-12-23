// Family-sharing handling (SLSsteam's Apps::unlockApp) and the family packet drop
#include "config/config.h"
#include "constants.h"
#include "core/session.h"
#include "feats/apps.h"
#include "feats/family.h"
#include "steam_types.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static const uint32_t myAccount = 1530268740;
static const uint32_t sharedApp = 1229490;
static const uint32_t bareApp = 220440;
static const uint32_t otherApp = 504230;

// CNetPacket as handed to CCMInterface::RecvPkt: body pointer at 0x10, size at
// 0x18, then CNetPacketBody {uint32 type; uint32 headerSize;} and the protobuf
// header + message body. SLSsteam checks the decoded header's target_job_name.
typedef struct {
    uint8_t pad[0x10];
    const uint8_t *body;
    uint32_t size;
    int32_t refs;
} FakeCNetPacket;

static uint8_t packet_body[256];
static uint32_t packet_len;

static void make_packet(uint32_t eMsg, const char *wire, int protobuf) {
    size_t n = strlen(wire);
    assert(n + 8 <= sizeof(packet_body));
    uint32_t type = eMsg | (protobuf ? 0x80000000u : 0);
    uint32_t header_size = (uint32_t)n;
    memcpy(packet_body, &type, sizeof(type));
    memcpy(packet_body + 4, &header_size, sizeof(header_size));
    memcpy(packet_body + 8, wire, n);
    packet_len = (uint32_t)(n + 8);
}

static void test_drop_packet(void) {
    FakeCNetPacket packet;
    memset(&packet, 0, sizeof(packet));
    packet.body = packet_body;
    packet.size = packet_len;

    char wire[96];
    strcpy(wire, "\x08\xF1\x01\x62\x26" "FamilyGroupsClient.NotifyRunningApps#1");
    make_packet(EMSG_SERVICE_METHOD, wire, 1);
    packet.size = packet_len;
    assert(sx_family_drop_packet(&packet) == 1);

    // Matching text in a different protobuf message type is not a family event.
    make_packet(780, wire, 1);
    packet.size = packet_len;
    assert(sx_family_drop_packet(&packet) == 0);

    // Non-protobuf service-method traffic is left alone.
    make_packet(EMSG_SERVICE_METHOD, wire, 0);
    packet.size = packet_len;
    assert(sx_family_drop_packet(&packet) == 0);

    make_packet(EMSG_SERVICE_METHOD, "\x08\xF1\x01\x62\x11" "NotifyRunningApps", 1);
    packet.size = packet_len;
    assert(sx_family_drop_packet(&packet) == 0);

    make_packet(EMSG_SERVICE_METHOD, "\x08\xF1\x01\x62\x0E" "FriendInvite#1", 1);
    packet.size = packet_len;
    assert(sx_family_drop_packet(&packet) == 0);

    // The server's borrowed-licence countdown (CMsgClientSharedLibraryStopPlaying)
    // is dropped too, so the 2-minute warning and termination never start.
    make_packet(EMSG_CLIENT_SHARED_LIBRARY_STOP_PLAYING, "\x08\x01\x10\x02", 1);
    packet.size = packet_len;
    assert(sx_family_drop_packet(&packet) == 1);

    // A different EMsg with the same protobuf body is left alone.
    make_packet(EMSG_CLIENT_SHARED_LIBRARY_STOP_PLAYING - 1, "\x08\x01\x10\x02", 1);
    packet.size = packet_len;
    assert(sx_family_drop_packet(&packet) == 0);

    make_packet(EMSG_SERVICE_METHOD, wire, 1);
    packet.size = 0;
    assert(sx_family_drop_packet(&packet) == 0);
    packet.size = packet_len;
    packet.body = NULL;
    assert(sx_family_drop_packet(&packet) == 0);
    assert(sx_family_drop_packet(NULL) == 0);
}

static void test_unlock(void) {
    sx_config_t *cfg = calloc(1, sizeof(*cfg));
    assert(cfg != NULL);
    cfg->app_ids = calloc(3, sizeof(int));
    assert(cfg->app_ids != NULL);
    cfg->app_ids[0] = (int)sharedApp;
    cfg->app_ids[1] = (int)bareApp;
    cfg->app_count = 2;
    cfg->pkg_count = 1;
    cfg->package_ids = calloc(1, sizeof(int));
    cfg->package_ids[0] = 20200;
    sx_config_current = cfg;

    // Before the subscribed list has been seen, ownership spoofing is off.
    AppOwnershipInfo_t info;
    memset(&info, 0, sizeof(info));
    assert(sx_apps_spoof_ownership(bareApp, 0, &info, myAccount) == 0);
    assert(info.ownsLicense == 0);

    // Populating the list turns it on, and every configured app is added —
    // family-shared ones too (SLSsteam has no family skip).
    uint32_t list[8] = { 480 };
    assert(sx_apps_inject_subscribed(list, 8, 1) == 3);
    assert(list[1] == sharedApp && list[2] == bareApp);
    assert(sx_apps_inject_subscribed(NULL, 0, 7) == 9);

    // A borrowed family-shared title: keeps borrower provenance, but the
    // borrowed timer/expiry and outage flags are cleared so it plays as owned.
    memset(&info, 0, sizeof(info));
    info.owner = 1;
    info.familyShared = 1;
    info.subId = 77;
    info.purchaseTime = 1234;
    info.expireTime = 4321;   // native borrowed-licence expiry
    info.licenseExpired = 1;
    info.recurring = 1;
    info.canceled = 1;
    info.retailLicense = 1;
    info.lowViolence = 1;
    info.regionRestricted = 1;
    info.autoGrant = 1;
    info.trialTime = 30;
    info.fromFreeWeekend = 1;
    info.freeLicense = 0;
    info.pendingGift = 1;
    info.siteLicense = 1;
    info.ownsLicense = 0;
    info.licensePermanent = 1;
    assert(sx_apps_spoof_ownership(bareApp, 0, &info, myAccount) == 1);
    assert(info.owner == 1 && info.familyShared == 1); // untouched when shared
    assert(info.subId == 77); // preserve the borrowed licence's package provenance
    assert(info.releaseState == RELEASE_STATE_RELEASED);
    assert(info.purchaseTime == 1234); // preserve the borrowed licence's purchase time
    assert(info.ownsLicense == 1);
    assert(info.licensePermanent == 0); // SLSsteam: permanent = !borrowed
    assert(info.expireTime == 0);       // SLSsteam: clears borrowed expiry
    assert(info.freeLicense == 1);
    assert(info.licenseExpired == 0 && info.recurring == 0 && info.canceled == 0);
    assert(info.lowViolence == 0 && info.regionRestricted == 0);
    assert(info.trialTime == 0 && info.fromFreeWeekend == 0);
    // SLSsteam leaves these native fields alone.
    assert(info.retailLicense == 1 && info.autoGrant == 1);
    assert(info.pendingGift == 1 && info.siteLicense == 1);

    // A title Steam does not know: owner becomes this account, permanent.
    memset(&info, 0, sizeof(info));
    info.expireTime = 999;
    assert(sx_apps_spoof_ownership(bareApp, 0, &info, myAccount) == 1);
    assert(info.owner == myAccount);
    assert(info.expireTime == 0);
    assert(info.familyShared == 0);
    assert(info.ownsLicense == 1);
    assert(info.licensePermanent == 1);
    assert(info.freeLicense == 0);

    // Steam already answered yes: the answer is still rewritten, and true.
    info.familyShared = 1;
    assert(sx_apps_spoof_ownership(sharedApp, 1, &info, myAccount) == 1);
    assert(info.ownsLicense == 1);

    // A missing struct does not crash and is still unlocked.
    assert(sx_apps_spoof_ownership(sharedApp, 0, NULL, myAccount) == 1);

    // An app that is not in the config keeps Steam's answer.
    memset(&info, 0, sizeof(info));
    assert(sx_apps_spoof_ownership(otherApp, 0, &info, myAccount) == 0);
    assert(info.ownsLicense == 0);

    // The depot and subscribed answers cover every configured app.
    assert(sx_apps_is_owned_for_depot(sharedApp, 480, 0) == 1);
    assert(sx_apps_is_subscribed(sharedApp, 0) == 1);
    assert(sx_apps_is_owned_for_depot(otherApp, 480, 0) == 0);
    assert(sx_apps_is_subscribed(otherApp, 0) == 0);

    // Steam's own yes answers are left alone.
    assert(sx_apps_is_owned_for_depot(sharedApp, 480, 1) == 1);
    assert(sx_apps_is_subscribed(sharedApp, 1) == 1);
}

static void test_account_id(void) {
    char home[] = "/tmp/macsteam-session-XXXXXX";
    assert(mkdtemp(home) != NULL);
    char dir[512], file[600];
    snprintf(dir, sizeof(dir), "%s/Library/Application Support/Steam/config", home);
    char buf[512];
    strcpy(buf, dir);
    for (char *p = buf + 1; *p; p++) {
        if (*p != '/') continue;
        *p = '\0';
        mkdir(buf, 0755);
        *p = '/';
    }
    mkdir(buf, 0755);
    snprintf(file, sizeof(file), "%s/loginusers.vdf", dir);
    FILE *f = fopen(file, "w");
    assert(f != NULL);
    fputs("\"users\"\n{\n"
          "\t\"76561197960265729\"\n\t{\n\t\t\"MostRecent\"\t\t\"0\"\n\t}\n"
          "\t\"76561199490534468\"\n\t{\n\t\t\"MostRecent\"\t\t\"1\"\n\t}\n"
          "}\n", f);
    fclose(f);
    setenv("HOME", home, 1);
    assert(sx_session_account_id() == myAccount);
}

int main(void) {
    test_drop_packet();
    test_unlock();
    test_account_id();
    printf("family probe: ok\n");
    return 0;
}
