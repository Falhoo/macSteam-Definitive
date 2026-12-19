// Steam Families handling, after SLSsteam.
#ifndef MACSTEAM_FEATS_FAMILY_H
#define MACSTEAM_FEATS_FAMILY_H

#include <stdint.h>
#include "../steam_types.h"

// True when this packet is Steam Families' running-apps notification
// ("FamilyGroupsClient.NotifyRunningApps#1"), the one that tells the whole group
// who is playing a shared copy. SLSsteam throws it away at the network layer so
// the group's single-running-copy rule never fires; here it is dropped where the
// client parses it. `netPacket` is the IMsgNetPacket handed to
// CProtoBufMsg::InitFromPacket (an IMsgNetPacket interface, read through its
// vtable).
int sx_family_drop_packet(uint32_t eMsg, const void *netPacket);

#endif // MACSTEAM_FEATS_FAMILY_H
