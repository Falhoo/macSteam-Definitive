// Ownership spoofing
#include "apps.h"
#include "../config/config.h"
#include "../constants.h"
#include "../util/log.h"
#include <stdatomic.h>
#include <string.h>

static atomic_int g_applist_requested = 0;
static atomic_int g_subscribed_list_complete = 0;

void sx_apps_force_ready(void) {
    if (!atomic_exchange_explicit(&g_applist_requested, 1, memory_order_acq_rel)) {
        SX_LOG("ownership spoofing force-enabled (late injection)");
    }
}

// SLSsteam's Apps::unlockApp: an ownership answer that says this account holds
// the licence outright. A title Steam already knows is family-shared keeps its
// owner fields (the borrowed copy stays visibly borrowed in the Steam client),
// but the licence itself is permanent, unlocked and owned — so the client does
// not run the shared-copy path or the two-minute borrowed-licence timer.
static void app_ownership_unlock(const sx_config_t *cfg, AppOwnershipInfo_t *info,
                                 uint32_t ownerAccountId) {
    if (!info) return;

    const int borrowed = info->familyShared;

    if (!borrowed) {
        info->owner = ownerAccountId ? ownerAccountId : 1;
        info->familyShared = 0;
        info->subId = cfg->pkg_count > 0 ? cfg->package_ids[0] : 0;
        info->purchaseTime = FAKE_PURCHASE_TIME;
    }

    // SLSsteam's Apps::unlockApp, matched field-for-field against the actual
    // CAppOwnershipInfo layout (verified against CUser::CheckAppOwnership in the
    // arm64 steamclient):
    //   permanent = !borrowed, expireTime = 0, expired/recurring/canceled = false,
    //   releaseState = Released, owns = true, lowViolence/regionRestricted = false,
    //   trialTime = 0, freeWeekend = false, freeLicense = borrowed.
    // expireTime before this port actually held what was mislabelled `realOwner`,
    // so borrowed copies kept their native expiry and still hit the timer.
    info->releaseState = RELEASE_STATE_RELEASED;
    info->licensePermanent = borrowed ? 0 : 1;
    info->licenseExpired = 0;
    info->expireTime = 0;
    info->recurring = 0;
    info->canceled = 0;

    info->ownsLicense = 1;
    info->lowViolence = 0;
    info->regionRestricted = 0;

    info->trialTime = 0;
    info->fromFreeWeekend = 0;
    info->freeLicense = borrowed ? 1 : 0;
}

int sx_apps_spoof_ownership(uint32_t appId, int origResult,
                            AppOwnershipInfo_t *info, uint32_t ownerAccountId) {
    sx_config_t *g_cfg = sx_config_current;

    if (!g_cfg || !sx_config_has_app(g_cfg, (int)appId))
        return origResult;

    if (!atomic_load_explicit(&g_applist_requested, memory_order_acquire))
        return origResult;

    // SLSsteam unlocks every added app, whether or not Steam already answered
    // yes: an owned family copy must not have its borrowed flag cleared, and a
    // borrowed copy must not be timed out.
    SX_DBG("CheckAppOwnership: UNLOCKING appid %u (orig=%d, acctId=%u)",
           appId, origResult, ownerAccountId);

    app_ownership_unlock(g_cfg, info, ownerAccountId);
    return 1;
}

int sx_apps_is_owned_for_depot(uint32_t appId, uint32_t depotCtxAppId, int origResult) {
    sx_config_t *g_cfg = sx_config_current;

    if (origResult || !g_cfg || !sx_config_has_app(g_cfg, (int)appId))
        return origResult;

    if (!atomic_load_explicit(&g_applist_requested, memory_order_acquire))
        return origResult;

    SX_DBG("BIsAppOwnedForDepot: SPOOFING owned for appid %u (depotCtx=%u, orig=%d)",
           appId, depotCtxAppId, origResult);
    return 1;
}

uint32_t sx_apps_inject_subscribed(uint32_t *appids, uint32_t max_apps, uint32_t count) {
    atomic_store(&g_subscribed_list_complete, 0);
    sx_config_t *g_cfg = sx_config_current;
    if (!g_cfg || g_cfg->app_count == 0) return count;

    int to_inject = 0;
    int complete = 1;
    for (int i = 0; i < g_cfg->app_count; i++) {
        uint32_t app = (uint32_t)g_cfg->app_ids[i];
        int found = 0;
        if (appids) {
            for (uint32_t j = 0; j < count && j < max_apps; j++) {
                if (appids[j] == app) { found = 1; break; }
            }
        }
        if (!found) to_inject++;
    }

    if (max_apps == 0 || !appids) {
        SX_LOG_ONCE_KEY(count + (uint32_t)to_inject,
                        "GetSubscribedApps: size query -> %u + %d = %u", count, to_inject, count + to_inject);
        return count + (uint32_t)to_inject;
    }

    if (count > max_apps)
        count = max_apps;

    for (int i = 0; i < g_cfg->app_count; i++) {
        uint32_t app = (uint32_t)g_cfg->app_ids[i];
        int found = 0;
        for (uint32_t j = 0; j < count; j++) {
            if (appids[j] == app) { found = 1; break; }
        }
        if (!found && count < max_apps) {
            appids[count] = app;
            count++;
            SX_DBG("GetSubscribedApps: injected appid %u (now %u total)", app, count);
        } else if (!found) complete = 0;
    }
    atomic_store(&g_subscribed_list_complete, complete);

    if (!atomic_exchange_explicit(&g_applist_requested, 1, memory_order_acq_rel)) {
        SX_LOG("GetSubscribedApps: applist populated, ownership spoofing enabled");
    }

    return count;
}

int sx_apps_subscribed_list_complete(void) {
    return atomic_load(&g_subscribed_list_complete);
}

int sx_apps_is_subscribed(uint32_t appId, int origResult) {
    sx_config_t *g_cfg = sx_config_current;

    if (origResult || !g_cfg || !sx_config_has_app(g_cfg, (int)appId))
        return origResult;

    SX_DBG("BIsSubscribedApp: SPOOFING subscribed for appid %u (orig=%d)",
           appId, origResult);
    return 1;
}
