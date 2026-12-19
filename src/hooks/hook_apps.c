// Ownership hooks
#include "hooks.h"
#include "../feats/apps.h"
#include "../config/config.h"
#include "../util/log.h"
#include "../core/reconcile.h"
#include "../core/session.h"
#include "../steam_types.h"
#include <stdint.h>
#include <stdatomic.h>
#include <time.h>

static _Atomic(void *) g_app_mgr = NULL;
static atomic_uint g_slow_app_hook_logs = 0;

static uint64_t hook_clock_ns(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
    return (uint64_t)ts.tv_sec * UINT64_C(1000000000) + (uint64_t)ts.tv_nsec;
}

static void log_slow_app_hook(const char *name, uint64_t start, uint64_t original_done,
                              uint64_t reconcile_done, uint64_t end) {
    if (!start || !original_done || !reconcile_done || !end || end < start ||
        original_done < start || reconcile_done < original_done || end < reconcile_done)
        return;

    const uint64_t original_ns = original_done - start;
    const uint64_t reconcile_ns = reconcile_done - original_done;
    const uint64_t rewrite_ns = end - reconcile_done;
    if (original_ns < UINT64_C(100000000) &&
        reconcile_ns < UINT64_C(100000000) &&
        rewrite_ns < UINT64_C(100000000))
        return;

    unsigned logged = atomic_fetch_add_explicit(&g_slow_app_hook_logs, 1,
                                                memory_order_relaxed);
    if (logged >= 24) return;
    SX_WARN("[family-timing] %s total=%.3fms steam=%.3fms reconcile=%.3fms rewrite=%.3fms",
            name, (double)(end - start) / 1000000.0,
            (double)original_ns / 1000000.0,
            (double)reconcile_ns / 1000000.0,
            (double)rewrite_ns / 1000000.0);
}

static void log_slow_subscribed_hook(uint64_t start, uint64_t original_done,
                                     uint64_t reconcile_done, uint64_t inject_done,
                                     uint64_t publish_done, uint64_t end) {
    if (!start || !original_done || !reconcile_done || !inject_done ||
        !publish_done || !end || original_done < start ||
        reconcile_done < original_done || inject_done < reconcile_done ||
        publish_done < inject_done || end < publish_done)
        return;

    const uint64_t steam_ns = original_done - start;
    const uint64_t reconcile_ns = reconcile_done - original_done;
    const uint64_t inject_ns = inject_done - reconcile_done;
    const uint64_t publish_ns = publish_done - inject_done;
    const uint64_t tail_ns = end - publish_done;
    if (steam_ns < UINT64_C(100000000) &&
        reconcile_ns < UINT64_C(100000000) &&
        inject_ns < UINT64_C(100000000) &&
        publish_ns < UINT64_C(100000000) &&
        tail_ns < UINT64_C(100000000))
        return;

    unsigned logged = atomic_fetch_add_explicit(&g_slow_app_hook_logs, 1,
                                                memory_order_relaxed);
    if (logged >= 24) return;
    SX_WARN("[family-timing] GetSubscribedApps total=%.3fms steam=%.3fms reconcile=%.3fms inject=%.3fms publish=%.3fms tail=%.3fms",
            (double)(end - start) / 1000000.0,
            (double)steam_ns / 1000000.0,
            (double)reconcile_ns / 1000000.0,
            (double)inject_ns / 1000000.0,
            (double)publish_ns / 1000000.0,
            (double)tail_ns / 1000000.0);
}

void sx_hooks_apps_force_ready(void) {
    sx_apps_force_ready();
}

#define CUSER_OWNER_ACCOUNTID 0x27A

static uint32_t read_cuser_account_id(void *cuser) {
    if (!cuser) return 0;
    return *(uint32_t *)((uint8_t *)cuser + CUSER_OWNER_ACCOUNTID);
}


static void *orig_CheckAppOwnership = NULL;
typedef int (*fn_CheckAppOwnership)(void *self, uint32_t appId, void *out);

static int hook_CheckAppOwnership(void *self, uint32_t appId, void *out) {
    fn_CheckAppOwnership orig = (fn_CheckAppOwnership)orig_CheckAppOwnership;
    uint64_t started = hook_clock_ns();
    int result = orig(self, appId, out);
    uint64_t original_done = hook_clock_ns();

    if (sx_hook_passthrough("CheckAppOwnership")) {
        log_slow_app_hook("CheckAppOwnership", started, original_done,
                          original_done, hook_clock_ns());
        return result;
    }

    {
        uint32_t acct = read_cuser_account_id(self);
        if (acct && acct != sx_session_account_id()) {
            sx_session_set_account_id(acct);
            SX_LOG("CheckAppOwnership: captured accountId=%u", acct);
        }
    }

    // No opportunistic store probing from generic ownership calls.
    if (self) g_app_mgr = self;
    sx_reconcile_fire_library_refresh(g_app_mgr);
    uint64_t reconcile_done = hook_clock_ns();

    int answer = sx_apps_spoof_ownership(appId, result, (AppOwnershipInfo_t *)out,
                                         sx_session_account_id());
    log_slow_app_hook("CheckAppOwnership", started, original_done,
                      reconcile_done, hook_clock_ns());
    return answer;
}

static void *orig_BIsAppOwnedForDepot = NULL;
typedef int (*fn_BIsAppOwnedForDepot)(void *self, uint32_t appId, uint32_t depotCtxAppId);

static int hook_BIsAppOwnedForDepot(void *self, uint32_t appId, uint32_t depotCtxAppId) {
    fn_BIsAppOwnedForDepot orig = (fn_BIsAppOwnedForDepot)orig_BIsAppOwnedForDepot;
    uint64_t started = hook_clock_ns();
    int result = orig(self, appId, depotCtxAppId);
    uint64_t original_done = hook_clock_ns();

    if (sx_hook_passthrough("BIsAppOwnedForDepot")) {
        log_slow_app_hook("BIsAppOwnedForDepot", started, original_done,
                          original_done, hook_clock_ns());
        return result;
    }

    int answer = sx_apps_is_owned_for_depot(appId, depotCtxAppId, result);
    log_slow_app_hook("BIsAppOwnedForDepot", started, original_done,
                      original_done, hook_clock_ns());
    return answer;
}


static void *orig_GetSubscribedApps = NULL;
typedef uint32_t (*fn_GetSubscribedApps)(void *self, uint32_t *appids, uint32_t max_apps, uint32_t flags);

static uint32_t hook_GetSubscribedApps(void *self, uint32_t *appids, uint32_t max_apps, uint32_t flags) {
    fn_GetSubscribedApps orig = (fn_GetSubscribedApps)orig_GetSubscribedApps;
    uint64_t started = hook_clock_ns();
    uint32_t count = orig(self, appids, max_apps, flags);
    uint64_t original_done = hook_clock_ns();
    // Do not read the ownership store during subscription enumeration:
    // the Steam 1792618285 lookup crashes on this call path.

    if (self) g_app_mgr = self;
    sx_reconcile_fire_library_refresh(g_app_mgr);
    uint64_t reconcile_done = hook_clock_ns();

    uint32_t result = sx_apps_inject_subscribed(appids, max_apps, count);
    uint64_t inject_done = hook_clock_ns();
    if (sx_apps_subscribed_list_complete())
        sx_reconcile_publish_runtime_state();
    uint64_t publish_done = hook_clock_ns();
    log_slow_subscribed_hook(started, original_done, reconcile_done,
                             inject_done, publish_done, hook_clock_ns());
    return result;
}

static void *orig_BIsSubscribedApp = NULL;
typedef int (*fn_BIsSubscribedApp)(void *self, uint32_t appId);

static int hook_BIsSubscribedApp(void *self, uint32_t appId) {
    fn_BIsSubscribedApp orig = (fn_BIsSubscribedApp)orig_BIsSubscribedApp;
    uint64_t started = hook_clock_ns();
    int result = orig(self, appId);
    uint64_t original_done = hook_clock_ns();

    if (sx_hook_passthrough("BIsSubscribedApp")) {
        log_slow_app_hook("BIsSubscribedApp", started, original_done,
                          original_done, hook_clock_ns());
        return result;
    }
    sx_reconcile_fire_library_refresh(g_app_mgr);
    uint64_t reconcile_done = hook_clock_ns();
    int answer = sx_apps_is_subscribed(appId, result);
    log_slow_app_hook("BIsSubscribedApp", started, original_done,
                      reconcile_done, hook_clock_ns());
    return answer;
}


static sx_hook_def_t g_hooks[] = {
    {
        .name     = "CheckAppOwnership",
        .sig_name = "CUser::CheckAppOwnership",
        .hook_fn  = (void *)hook_CheckAppOwnership,
        .orig_fn  = &orig_CheckAppOwnership,
        .optional = 0,
    },
    {
        .name     = "BIsAppOwnedForDepot",
        .sig_name = "CUser::BIsAppOwnedForDepot",
        .hook_fn  = (void *)hook_BIsAppOwnedForDepot,
        .orig_fn  = &orig_BIsAppOwnedForDepot,
        .optional = 0,
    },
    {
        .name     = "GetSubscribedApps",
        .sig_name = "CUser::GetSubscribedApps",
        .hook_fn  = (void *)hook_GetSubscribedApps,
        .orig_fn  = &orig_GetSubscribedApps,
        .optional = 0,
    },
    {
        .name     = "BIsSubscribedApp",
        .sig_name = "IClientUser::BIsSubscribedApp",
        .hook_fn  = (void *)hook_BIsSubscribedApp,
        .orig_fn  = &orig_BIsSubscribedApp,
        .optional = 1,
    },
};

int sx_hooks_apps_count(void) {
    return (int)(sizeof(g_hooks) / sizeof(g_hooks[0]));
}

sx_hook_def_t *sx_hooks_apps_defs(void) {
    return g_hooks;
}
