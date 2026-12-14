// Apps the account already has through Steam Families
#ifndef MACSTEAM_FEATS_FAMILY_H
#define MACSTEAM_FEATS_FAMILY_H

#include <stdint.h>
#include "../steam_types.h"

// True when Steam has told us this app is licensed to the account by a family
// member rather than by a licence the account owns.
int sx_family_is_shared(uint32_t appId);

// True when the app should not be added at all: either it is shared, or Steam
// already answered for it. Reads the same remembered list, so it is cheap.
int sx_family_skip_app(uint32_t appId);

// The Family bypass setting: play a borrowed copy as if the account owned it.
int sx_family_bypass_enabled(void);

// True when this app is borrowed *and* the bypass is on, which is the case where
// Steam's own "somebody else is playing it" bookkeeping has to be stepped around.
int sx_family_bypass_app(uint32_t appId);

// True when this raw packet is the group's running-apps notification and the
// bypass is on: the client is then made to ignore it.
int sx_family_drop_packet(const CNetPacket_t *packet);

// What Steam answered for one app. `result` is CheckAppOwnership's return value,
// `info` its ownership struct (may be NULL when Steam was only asked a yes/no
// question). Learns which apps are borrowed, forgets ones that became owned.
void sx_family_observe(uint32_t appId, const AppOwnershipInfo_t *info,
                       int result, uint32_t accountId);

#endif // MACSTEAM_FEATS_FAMILY_H
