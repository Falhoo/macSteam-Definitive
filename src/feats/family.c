// Steam Families, after SLSsteam.
//
// Steam Families gives one running copy per game to the group. A member who
// borrows a game and starts it is playing that copy, so Steam counts the
// group's copy as taken and tells everybody else in the group to stop; on top
// of that the client applies the borrowed-licence timer and closes the game
// after two minutes when the owner starts theirs.
//
// SLSsteam's fix has two halves:
//   1. Every added app is unlocked with an ownership answer that says the
//      account holds the licence (see app_ownership_unlock in apps.c, which
//      mirrors SLSsteam's Apps::unlockApp).
//   2. Steam Families' running-apps notification is dropped, so the client
//      never learns another member started a shared copy. SLSsteam drops it in
//      CCMInterface::RecvPkt; macSteam has no signature for that vtable slot, so
//      the same packet is dropped in CProtoBufMsg::InitFromPacket instead — the
//      point where the client parses every incoming message, before its job is
//      dispatched.
#include "family.h"
#include "../constants.h"
#include "../util/log.h"

#include <stddef.h>
#include <stdint.h>
#include <string.h>

// The message is a protobuf and its type is only resolved after the parse, so
// the job name is looked for in the raw packet instead of decoding it: it is
// specific enough to match nothing else, and a false positive would only mean
// one dropped notification.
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

int sx_family_drop_packet(uint32_t eMsg, const void *netPacket) {
    // SLSsteam only suppresses service-method messages. CProtoBufMsg exposes the
    // parsed EMsg after the original parser returns, so avoid searching unrelated
    // protobuf message bodies for the method name.
    if ((eMsg & EMSG_MASK) != EMSG_SERVICE_METHOD) return 0;

    const uint8_t *data = NULL;
    size_t len = 0;
    if (!family_packet_data(netPacket, &data, &len)) return 0;

    if (len > FAMILY_PACKET_SCAN_MAX) len = FAMILY_PACKET_SCAN_MAX;
    // Match the complete method name SLSsteam checks in the decoded protobuf
    // header. Scanning raw packet bytes is the macOS fallback because this
    // build profile has no validated CCMInterface::RecvPkt hook.
    if (!family_packet_holds(data, len,
                             "FamilyGroupsClient.NotifyRunningApps#1"))
        return 0;

    SX_LOG_ONCE_KEY(0xF1, "family: dropped a group running-apps notification");
    return 1;
}
