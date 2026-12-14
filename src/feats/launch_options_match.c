// Kept free of Steam, Dobby and logging, so the rule can be tested on its own.
#include "launch_options_match.h"

#include <stddef.h>
#include <string.h>

int sx_launch_options_need_shell(const char *cmd) {
    if (!cmd) return 0;
    const char *p = cmd;
    while (*p == ' ' || *p == '\t') p++;
    if (!((*p >= 'A' && *p <= 'Z') || (*p >= 'a' && *p <= 'z') || *p == '_')) return 0;
    for (; *p; p++) {
        if (*p == '=') return 1;
        int name_char = (*p >= 'A' && *p <= 'Z') || (*p >= 'a' && *p <= 'z')
                     || (*p >= '0' && *p <= '9') || *p == '_';
        if (!name_char) return 0;
    }
    return 0;
}

// A value that holds a semicolon has to reach the game as one shell word. Steam
// hands the line to /bin/sh as it stands, and the shell splits at every ';': with
// WINEDLLOVERRIDES=a=n;b=n;c=n only a is set, and b and c are run as commands that
// do not exist ("steam_api64.dll=n: command not found"). OnlineFix's installer
// writes its overrides quoted for that reason; a line written by anything else, or
// one a person typed, arrives bare. So the leading NAME=value words are quoted
// here, and a value that already carries quotes is left as it is.
size_t sx_launch_options_quote_assignments(char *out, const char *src) {
    if (!out || !src) return 0;
    size_t n = 0;
    const char *p = src;
    while (*p == ' ' || *p == '\t') out[n++] = *p++;
    while (*p) {
        const char *word = p;
        while (*p && *p != ' ' && *p != '\t') p++;
        size_t len = (size_t)(p - word);
        const char *eq = memchr(word, '=', len);
        size_t name = eq ? (size_t)(eq - word) : 0;

        // NAME= : a letter or underscore first, then letters, digits and underscores.
        int assign = eq != NULL && name > 0;
        for (size_t i = 0; assign && i < name; i++) {
            char c = word[i];
            int ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_'
                  || (i > 0 && c >= '0' && c <= '9');
            if (!ok) assign = 0;
        }
        if (!assign) {
            // The program and everything after it, untouched.
            size_t rest = strlen(p);
            memcpy(out + n, word, len);
            n += len;
            memcpy(out + n, p, rest);
            n += rest;
            out[n] = 0;
            return n;
        }

        const char *val = eq + 1;
        size_t vlen = len - name - 1;
        int quoted = vlen >= 2 && ((val[0] == '\'' && val[vlen - 1] == '\'')
                                || (val[0] == '"' && val[vlen - 1] == '"'));
        int semicolon = memchr(val, ';', vlen) != NULL;
        int dq = memchr(val, '"', vlen) != NULL;
        int sq = memchr(val, '\'', vlen) != NULL;
        int bs = memchr(val, '\\', vlen) != NULL;
        if (!quoted && semicolon) {
            memcpy(out + n, word, name + 1);
            n += name + 1;
            // Double quotes: the whole line is handed to the shell inside single
            // quotes, so they need no escaping, and a backslash in the text is read
            // by Steam's own command-line splitter as an escape and can lose the line.
            if (!dq && !bs) {
                out[n++] = '"';
                memcpy(out + n, val, vlen);
                n += vlen;
                out[n++] = '"';
            } else {
                for (size_t i = 0; i < vlen; i++) {
                    if (val[i] == ';') out[n++] = '\\';
                    out[n++] = val[i];
                }
            }
        } else {
            memcpy(out + n, word, len);
            n += len;
        }
        if (*p == ' ' || *p == '\t') out[n++] = *p++;
    }
    out[n] = 0;
    return n;
}

// The same line as `env NAME=value …<command>`, with nothing for a shell to read.
//
// A shell is only needed when the line holds shell syntax. For the shapes that
// really occur — OnlineFix's and the game fixes' own lines — every word before the
// command is a NAME=value and no value needs quoting by a shell, so handing the
// command line straight to /usr/bin/env keeps Steam's own parser in charge and
// nothing is re-read: "/usr/bin/env WINEDLLOVERRIDES=a;b;c prog" works because a
// word splitter does not treat ';' as anything.
//
// Returns 0 when the line is not all simple assignments (needs the shell).
int sx_launch_options_env_form(char *out, const char *cmd) {
    if (!out || !cmd) return 0;
    const char *p = cmd;
    size_t n = 0;
    memcpy(out + n, "/usr/bin/env", 12);
    n += 12;
    int words = 0;
    while (*p) {
        while (*p == ' ' || *p == '\t') p++;
        if (!*p) break;
        const char *word = p;
        while (*p && *p != ' ' && *p != '\t') p++;
        size_t len = (size_t)(p - word);
        const char *eq = memchr(word, '=', len);
        if (!eq) {
            // The command: it and everything after it, untouched.
            out[n++] = ' ';
            memcpy(out + n, word, len);
            n += len;
            memcpy(out + n, p, strlen(p) + 1);
            return 1;
        }
        for (const char *q = word; q < eq; q++) {
            int ok = (*q >= 'A' && *q <= 'Z') || (*q >= 'a' && *q <= 'z') || *q == '_'
                  || (q > word && *q >= '0' && *q <= '9');
            if (!ok) return 0;
        }
        // A shell would be needed for these.
        for (const char *q = eq + 1; q < word + len; q++)
            if (*q == '\'' || *q == '"' || *q == '$' || *q == '`' || *q == '\\') return 0;
        out[n++] = ' ';
        memcpy(out + n, word, len);
        n += len;
        words = 1;
    }
    (void)words;
    if (!*p) return 0;                        // assignments but no command
    return 0;
}
