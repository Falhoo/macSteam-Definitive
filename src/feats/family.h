// Steam Families handling, after SLSsteam.
#ifndef MACSTEAM_FEATS_FAMILY_H
#define MACSTEAM_FEATS_FAMILY_H

#include <stdint.h>

// True when this CNetPacket* (the packet handed to CCMInterface::RecvPkt) is
// Steam Families' running-apps notification
// ("FamilyGroupsClient.NotifyRunningApps#1"), the one that tells the whole group
// who is playing a shared copy. SLSsteam throws it away at the network layer so
// the group's single-running-copy rule never fires; the CNetPacket layout is
// the same on macOS: body at 0x10, size at 0x18, then CNetPacketBody {type,
// headerSize} and the protobuf header + body.
int sx_family_drop_packet(const void *netPacket);

#endif // MACSTEAM_FEATS_FAMILY_H
