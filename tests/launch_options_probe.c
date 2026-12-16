// The rule that decides whether a launch option line needs a shell.
#include "../src/feats/launch_options_match.h"

#include <stdio.h>
#include <string.h>

static int failures;

static void check(const char *cmd, int want, const char *what) {
    int got = sx_launch_options_need_shell(cmd);
    if (got != want) {
        printf("FAIL %s: expected %d, got %d\n", what, want, got);
        failures++;
    } else {
        printf("  ok    %s -> %d\n", what, got);
    }
}

static void check_quote(const char *in, const char *want, const char *what) {
    char out[1024];
    sx_launch_options_quote_assignments(out, in);
    if (strcmp(out, want) != 0) {
        printf("FAIL %s\n  expected: %s\n  got:      %s\n", what, want, out);
        failures++;
    } else {
        printf("  ok    %s\n        %s\n", what, out);
    }
}

static void check_env(const char *in, const char *want, const char *what) {
    char out[1024];
    int got = sx_launch_options_env_form(out, in);
    const char *shown = got ? out : "(shell)";
    if (strcmp(shown, want) != 0) {
        printf("FAIL %s\n  expected: %s\n  got:      %s\n", what, want, shown);
        failures++;
    } else {
        printf("  ok    %s\n        %s\n", what, shown);
    }
}

int main(void) {
    const char *game = "'/x/compatibilitytools.d/notproton-26.3/.'/run waitforexitandrun '/g/a.exe'";
    char line[512];

    printf("== a NAME=value line is handed to the shell ==\n");
    snprintf(line, sizeof line, "WINEMSYNC=1 CX_GRAPHICS_BACKEND=d3dmetal %s", game);
    check(line, 1, "two assignments");
    snprintf(line, sizeof line, "CX_GRAPHICS_BACKEND=dxmt %s", game);
    check(line, 1, "one assignment");
    check("DXVK_HUD=0", 1, "assignment only");
    check("  A=1", 1, "leading spaces");

    printf("== a plain assignment line goes to env, quotes and all ==\n");
    check_env("WINEDLLOVERRIDES=onlinefix64.dll=n;steam_api64.dll=n '/x/run' waitforexitandrun '/g/a.exe'",
              "/usr/bin/env WINEDLLOVERRIDES=onlinefix64.dll=n;steam_api64.dll=n '/x/run' waitforexitandrun '/g/a.exe'",
              "the OnlineFix line");
    check_env("WINEMSYNC=1 CX_GRAPHICS_BACKEND=d3dmetal /x/run waitforexitandrun /g/a.exe",
              "/usr/bin/env WINEMSYNC=1 CX_GRAPHICS_BACKEND=d3dmetal /x/run waitforexitandrun /g/a.exe",
              "two assignments");
    check_env("WINEDLLOVERRIDES='a=n;b=n' %command%", "(shell)", "a quoted value needs the shell");
    check_env("WINEDLLOVERRIDES=\"a=n;b=n\" %command%", "(shell)", "a double-quoted value needs the shell");
    check_env("A=1 sh -c 'x && y'", "/usr/bin/env A=1 sh -c 'x && y'", "sh -c keeps its quoted script");
    check_env("/x/run %command%", "/usr/bin/env /x/run %command%", "a command on its own");
    check_env("WINEDLLOVERRIDES=a=n", "(shell)", "assignment but no command");

    printf("== a semicolon list is quoted so the shell keeps it one word ==\n");
    check_quote("WINEDLLOVERRIDES=onlinefix64.dll=n;steam_api64.dll=n;steamoverlay64.dll=n '/x/run' waitforexitandrun '/g/a.exe'",
                "WINEDLLOVERRIDES=\"onlinefix64.dll=n;steam_api64.dll=n;steamoverlay64.dll=n\" '/x/run' waitforexitandrun '/g/a.exe'",
                "the OnlineFix line");
    check_quote("WINEDLLOVERRIDES='a=n;b=n' %command%", "WINEDLLOVERRIDES='a=n;b=n' %command%",
                "already quoted, left alone");
    check_quote("WINEDLLOVERRIDES=\"a=n;b=n\" %command%", "WINEDLLOVERRIDES=\"a=n;b=n\" %command%",
                "double quoted, left alone");
    check_quote("WINEMSYNC=1 %command%", "WINEMSYNC=1 %command%", "no list, no quotes");
    check_quote("PROTON_LOG=1 WINEDLLOVERRIDES=a=n;b=n %command%",
                "PROTON_LOG=1 WINEDLLOVERRIDES=\"a=n;b=n\" %command%", "after another assignment");
    check_quote("/x/run waitforexitandrun /g/a.exe", "/x/run waitforexitandrun /g/a.exe",
                "a plain command is untouched");

    printf("== anything else is left exactly as it was ==\n");
    check(game, 0, "a plain tool command");
    check("'/x/run' waitforexitandrun '/g/a.exe' res://scenes/menu.tscn", 0, "a tool command with arguments");
    check("", 0, "an empty line");
    check(NULL, 0, "no line at all");
    check("1WINEMSYNC=1", 0, "a name that starts with a digit");
    check("-fullscreen", 0, "a flag first");
    check("C:\\games\\A.exe", 0, "a windows path");
    check("A-B=1", 0, "a name with a dash");
    check("A B=1", 0, "a name with a space");
    check("note=aw=r", 1, "a value containing =");

    if (failures) {
        printf("\n%d assertion(s) failed\n", failures);
        return 1;
    }
    printf("\n==> launch-options: all assertions hold\n");
    return 0;
}
