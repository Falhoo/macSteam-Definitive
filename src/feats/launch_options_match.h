// Which launch option lines Steam cannot run by itself.
#ifndef MACSTEAM_FEATS_LAUNCH_OPTIONS_MATCH_H
#define MACSTEAM_FEATS_LAUNCH_OPTIONS_MATCH_H

#include <stddef.h>

// True when the line begins with NAME=value, the one shape Steam's macOS client
// reads as a program path rather than an environment variable.
int sx_launch_options_need_shell(const char *cmd);

#endif

// Copies `src` to `out`, quoting the value of every leading NAME=value word whose
// value holds a semicolon, so the shell keeps it as one word. `out` must hold
// 2 extra bytes per assignment plus the line itself. Returns the length written.
size_t sx_launch_options_quote_assignments(char *out, const char *src);

// The line as `/usr/bin/env NAME=value … <command>`, or 0 when a shell is needed.
int sx_launch_options_env_form(char *out, const char *cmd);
