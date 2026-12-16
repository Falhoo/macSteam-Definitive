// Launch options that start with NAME=value, the way Linux Steam runs them.
//
// Steam's macOS client has no shell for a launch option string: it splits the line
// on spaces and hands the pieces to posix_spawn as an argument vector, so
// `WINEMSYNC=1 CX_GRAPHICS_BACKEND=d3dmetal %command%` leaves "WINEMSYNC=1" as the
// program to run. The spawn fails and the player sees only
//
//     Failed to start process for this game: OS error 260
//
// Linux Steam parses the same string with V_ParseShellCommandLinePOSIX, which knows a
// leading NAME=value is an environment variable. That function is exported by
// steamclient, so it is hooked by address and the whole line is handed to /bin/sh -c
// first: the shell reads the assignments and runs the rest.
//
// Only a line that begins with an assignment is touched. Everything else reaches
// Steam exactly as before, so a launch that works today cannot change shape.
#include <dlfcn.h>
#include <dobby.h>
#include <stdlib.h>
#include <string.h>

#include "../hooks/hooks.h"
#include "../util/log.h"
#include "launch_options_match.h"

// V_ParseShellCommandLinePOSIX(char const*, CUtlVector<CUtlString, CUtlMemory<...>>&,
//                              int, char const**)
#define SX_PARSE_SHELL_SYM \
    "_Z28V_ParseShellCommandLinePOSIXPKcR10CUtlVectorI10CUtlString10CUtlMemoryIS2_EEiPS0_"

typedef int (*sx_parse_shell_fn)(const char *cmd, void *argv, int max, const char **rest);

static sx_parse_shell_fn parse_shell_original;

// Quotes one argument for /bin/sh, escaping any single quote inside it.
static size_t append_quoted(char *out, const char *text) {
    size_t n = 0;

    out[n++] = '\'';
    for (; *text; text++) {
        if (*text == '\'') {
            memcpy(out + n, "'\\''", 4);
            n += 4;
        } else {
            out[n++] = *text;
        }
    }
    out[n++] = '\'';
    return n;
}

static int parse_shell_hook(const char *cmd, void *argv, int max, const char **rest) {
    if (!parse_shell_original) return -1;
    // max and rest mean Steam is parsing something other than a whole command line.
    if (max != -1 || rest || !sx_launch_options_need_shell(cmd))
        return parse_shell_original(cmd, argv, max, rest);

    size_t cap = 4 * strlen(cmd) + 32;
    char  *prepared = malloc(cap);
    if (!prepared) return parse_shell_original(cmd, argv, max, rest);

    // Plain assignments and a command: nothing a shell has to read, so the line goes
    // to `env` as it stands. That keeps Steam's own splitter in charge and survives
    // values with semicolons in them, which a shell would break apart.
    if (sx_launch_options_env_form(prepared, cmd)) {
        SX_LOG("[launch] options handed to env: %s", prepared);
        int rc = parse_shell_original(prepared, argv, max, rest);
        free(prepared);
        return rc;
    }

    // Something else (quotes, $, a pipeline): a shell it is, with the semicolon
    // lists made into one word first.
    sx_launch_options_quote_assignments(prepared, cmd);

    size_t cap2 = 4 * strlen(prepared) + 32;
    char  *wrapped = malloc(cap2);
    if (!wrapped) {
        free(prepared);
        return parse_shell_original(cmd, argv, max, rest);
    }

    memcpy(wrapped, "/bin/sh -c ", 11);
    size_t n = 11 + append_quoted(wrapped + 11, prepared);
    wrapped[n] = 0;

    SX_LOG("[launch] options handed to /bin/sh -c: %s", prepared);
    int rc = parse_shell_original(wrapped, argv, max, rest);
    free(wrapped);
    free(prepared);
    return rc;
}

// Installed with the rest of the hooks, once steamclient is mapped.
int sx_launch_options_install(void) {
    if (parse_shell_original) return 1;
    if (sx_hook_disabled("launch-options")) {
        SX_WARN("[launch] options: DISABLED via MACSTEAM_DISABLE");
        return 0;
    }

    void *target = dlsym(RTLD_DEFAULT, SX_PARSE_SHELL_SYM);
    if (!target) {
        SX_WARN("[launch] options: V_ParseShellCommandLinePOSIX not found, a "
                "NAME=value option will still stop Steam from starting the game");
        return 0;
    }

    int ret = DobbyHook(target, (void *)parse_shell_hook, (void **)&parse_shell_original);
    if (ret != 0) {
        SX_ERR("[launch] options: hook failed (ret=%d) @ %p", ret, target);
        return 0;
    }

    SX_LOG("[launch] options: V_ParseShellCommandLinePOSIX hooked @ %p", target);
    return 1;
}
