// Steam Families, after SLSsteam.
//
// Steam Families gives one running copy per game to the group. A member who
// borrows a game and starts it is playing that copy, so Steam counts the
// group's copy as taken and tells everybody else in the group to stop; on top
// of that the client applies the borrowed-licence timer and closes the game
// after two minutes when the owner starts theirs.
//
// SLSsteam's fix drops Steam Families' running-apps notification at the
// network layer in CCMInterface::RecvPkt, so the client never learns another
// member started a shared copy. This is the same CNetPacket struct SLSsteam
// inspects: body pointer at 0x10, byte size at 0x18, then CNetPacketBody
// {uint32 type; uint32 headerSize;} followed by the protobuf header and body.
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
#define FAMILY_PROTOBUF_MASK   0x80000000u
#define FAMILY_NET_BODY_OFFSET 0x10u
#define FAMILY_NET_SIZE_OFFSET 0x18u
#define FAMILY_NET_HEADER_BYTES 8u

typedef struct {
    uint8_t  pad[FAMILY_NET_BODY_OFFSET];
    const uint8_t *body;
    uint32_t size;
    int32_t  refs;
} sx_family_netpacket_t;

static int family_packet_holds(const uint8_t *p, size_t len, const char *needle) {
    size_t n = strlen(needle);
    if (!p || len < n) return 0;
    for (size_t i = 0; i + n <= len; i++) {
        if (p[i] == (uint8_t)needle[0] && memcmp(p + i, needle, n) == 0) return 1;
    }
    return 0;
}

int sx_family_drop_packet(const void *netPacket) {
    if (!netPacket) return 0;
    const sx_family_netpacket_t *pkt = (const sx_family_netpacket_t *)netPacket;
    if (!pkt->body || pkt->size <= FAMILY_NET_HEADER_BYTES ||
        pkt->size > (1u << 20))
        return 0;

    uint32_t type;
    memcpy(&type, pkt->body, sizeof(type));
    if ((type & FAMILY_PROTOBUF_MASK) == 0) return 0;

    const uint32_t emsg = type & EMSG_MASK;

    // The server starts the 180-second borrowed-licence countdown with
    // CMsgClientSharedLibraryStopPlaying (EMsg 9406). Dropping that message
    // keeps the shared copy playable and removes both the "will close in
    // N minutes" warning and the termination when lender and borrower play
    // the same game at once. It is only sent for a shared copy in use.
    if (emsg == EMSG_CLIENT_SHARED_LIBRARY_STOP_PLAYING) {
        SX_LOG_ONCE_KEY(0xF2, "family: dropped a shared-library stop-playing timer");
        return 1;
    }

    // SLSsteam only suppresses protobuf service-method messages for the
    // group's running-apps notification.
    if (emsg != EMSG_SERVICE_METHOD) return 0;

    const uint8_t *data = pkt->body + FAMILY_NET_HEADER_BYTES;
    size_t len = (size_t)(pkt->size - FAMILY_NET_HEADER_BYTES);
    if (len > FAMILY_PACKET_SCAN_MAX) len = FAMILY_PACKET_SCAN_MAX;

    // Match the complete method name SLSsteam checks in the decoded protobuf
    // header. Scanning the raw header bytes is the same fallback SLSsteam's
    // packet drop relies on, without needing protobuf generation in C.
    if (!family_packet_holds(data, len,
                             "FamilyGroupsClient.NotifyRunningApps#1"))
        return 0;

    SX_LOG_ONCE_KEY(0xF1, "family: dropped a group running-apps notification");
    return 1;
}
