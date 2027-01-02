// Achievement cache for the library UI
#ifndef MACSTEAM_FEATS_ACHIEV_CACHE_H
#define MACSTEAM_FEATS_ACHIEV_CACHE_H

#include "../config/config.h"

// Build the library's per-app achievements entry from the schema the client has
// on disk, with every achievement locked. Safe to repeat: the file is only
// rewritten when its contents change.
int sx_achiev_cache_sync_app(int app_id);

// Same as above after an explicit local achievement edit: updates the progress
// count in both directions and drops the stale user-achievements querycache.
int sx_achiev_cache_sync_app_edited(int app_id);

// Write the small Steam UI script that watches for cache updates, into the
// current account's librarycache so sp.js can fetch it.
void sx_achiev_cache_install_ui(void);

/// Queue an app for background cache sync. Apps whose schema is not on disk yet
/// remain queued for another attempt.
void sx_achiev_cache_sync_later(int app_id);

// The same for every app in the config.
void sx_achiev_cache_sync(sx_config_t *cfg);

// Keep the config's apps supplied with a list in the background, and re-read the
// config file as it changes so a game imported in the config app is picked up
// without restarting Steam. The client only caches a game's schema once its
// library page has been opened, so an app added just now is retried until it can
// be built.
void sx_achiev_cache_watch(sx_config_t *cfg);

// Drop the progress the stats redirect left in the client's caches for an app,
// once. Returns 1 when something was cleared.
int sx_achiev_purge_borrowed(int app_id);

#endif // MACSTEAM_FEATS_ACHIEV_CACHE_H
