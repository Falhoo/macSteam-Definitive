// License injection hooks
#include "hooks.h"
#include "../config/config.h"
#include "../core/reconcile.h"
#include "../feats/family.h"
#include "../feats/license.h"
#include "../constants.h"
#include "../steam_types.h"
#include "../util/log.h"
#include <stdint.h>
#include <stdatomic.h>
#include <time.h>

static atomic_uint g_slow_packet_hook_logs = 0;

static uint64_t packet_hook_clock_ns(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
    return (uint64_t)ts.tv_sec * UINT64_C(1000000000) + (uint64_t)ts.tv_nsec;
}

static void log_slow_packet_hook(uint64_t started, uint64_t parsed,
                                 uint64_t family_checked, uint64_t finished) {
    if (!started || !parsed || !family_checked || !finished || finished < started ||
        parsed < started || family_checked < parsed || finished < family_checked)
        return;

    const uint64_t parse_ns = parsed - started;
    const uint64_t family_ns = family_checked - parsed;
    const uint64_t other_ns = finished - family_checked;
    if (parse_ns < UINT64_C(100000000) && family_ns < UINT64_C(100000000) &&
        other_ns < UINT64_C(100000000))
        return;

    unsigned logged = atomic_fetch_add_explicit(&g_slow_packet_hook_logs, 1,
                                                memory_order_relaxed);
    if (logged >= 12) return;
    SX_WARN("[family-timing] InitFromPacket total=%.3fms parse=%.3fms family-check=%.3fms license-work=%.3fms",
            (double)(finished - started) / 1000000.0,
            (double)parse_ns / 1000000.0,
            (double)family_ns / 1000000.0,
            (double)other_ns / 1000000.0);
}


static void *orig_BLoggedOn = NULL;
typedef int (*fn_BLoggedOn)(void *self);

static int hook_BLoggedOn(void *self) {
    fn_BLoggedOn orig = (fn_BLoggedOn)orig_BLoggedOn;
    int result = orig(self);
    SX_DBG("BLoggedOn: %d", result);
    if (result)
        sx_reconcile_set_login_observed();
    return result;
}

static void *orig_InitFromPacket = NULL;
typedef uint64_t (*fn_InitFromPacket)(void *self, void *packet);

static uint64_t hook_InitFromPacket(void *self, void *packet) {
    fn_InitFromPacket orig = (fn_InitFromPacket)orig_InitFromPacket;
    uint64_t started = packet_hook_clock_ns();
    uint64_t result = orig(self, packet);
    uint64_t parsed = packet_hook_clock_ns();

    if (sx_hook_passthrough("InitFromPacket")) {
        log_slow_packet_hook(started, parsed, parsed, packet_hook_clock_ns());
        return result;
    }

    if (!packet) {
        log_slow_packet_hook(started, parsed, parsed, packet_hook_clock_ns());
        return result;
    }

    sx_license_inject_from_packet((CProtoBufMsg_t *)self);
    log_slow_packet_hook(started, parsed, parsed, packet_hook_clock_ns());
    return result;
}

// SLSsteam drops Steam Families' running-apps notification in
// CCMInterface::RecvPkt, before the packet is parsed into a message and
// dispatched. CProtoBufMsg::InitFromPacket is a void-style helper whose return
// value its callers ignore, so it cannot suppress a message; RecvPkt can simply
// not be called for this one packet.
static void *orig_RecvPkt = NULL;
typedef void (*fn_RecvPkt)(void *self, void *packet);

static void hook_RecvPkt(void *self, void *packet) {
    fn_RecvPkt orig = (fn_RecvPkt)orig_RecvPkt;
    if (!sx_hook_passthrough("RecvPkt") && sx_family_drop_packet(packet))
        return;
    orig(self, packet);
}


static void *orig_HandleLicenseList = NULL;
typedef uint8_t (*fn_HandleLicenseList)(void *cuser, void *body);

static uint8_t hook_HandleLicenseList(void *cuser, void *body) {
    fn_HandleLicenseList orig = (fn_HandleLicenseList)orig_HandleLicenseList;

    if (sx_hook_passthrough("HandleLicenseList"))
        return orig(cuser, body);

    sx_license_handle_list(body);

    return orig(cuser, body);
}


static sx_hook_def_t g_hooks[] = {
    {
        .name     = "BLoggedOn",
        .sig_name = "IClientUser::BLoggedOn",
        .hook_fn  = (void *)hook_BLoggedOn,
        .orig_fn  = &orig_BLoggedOn,
        .optional = 1,
    },
    {
        .name     = "InitFromPacket",
        .sig_name = "CProtoBufMsg::InitFromPacket",
        .hook_fn  = (void *)hook_InitFromPacket,
        .orig_fn  = &orig_InitFromPacket,
        .optional = 0,
    },
    {
        .name     = "RecvPkt",
        .sig_name = "CCMInterface::RecvPkt",
        .hook_fn  = (void *)hook_RecvPkt,
        .orig_fn  = &orig_RecvPkt,
        .optional = 0,
    },
    {
        .name     = "HandleLicenseList",
        .sig_name = "CUser::HandleLicenseList",
        .hook_fn  = (void *)hook_HandleLicenseList,
        .orig_fn  = &orig_HandleLicenseList,
        .optional = 1,
    },
};

int sx_hooks_license_count(void) {
    return (int)(sizeof(g_hooks) / sizeof(g_hooks[0]));
}

sx_hook_def_t *sx_hooks_license_defs(void) {
    return g_hooks;
}
