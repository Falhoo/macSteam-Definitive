// Steam keeps its own copy of the compatibility runner, generated from whatever
// NotProton shipped when the tool was installed. Patching the runner inside
// macSteam's payload is not enough: an existing tool keeps the old copy, and that
// copy splits "/…/How to Fish/How to Fish.exe" at the first space. Every repair
// therefore checks the installed tool as well.
import Foundation

public enum CompatibilityRunner {

    /// Makes every installed NotProton tool keep the game executable whole.
    /// Returns true when a runner was changed.
    @discardableResult
    public static func ensure(steamRoot: URL? = nil) -> Bool {
        let support = steamRoot ?? Paths.steamSupport
        let root = support.appendingPathComponent("compatibilitytools.d", isDirectory: true)
        guard let tools = try? Paths.fm.contentsOfDirectory(at: root,
                                                             includingPropertiesForKeys: nil) else {
            return false
        }
        var changed = false
        for tool in tools where tool.lastPathComponent.lowercased().contains("notproton") {
            let runner = tool.appendingPathComponent("run")
            guard let text = try? String(contentsOf: runner, encoding: .utf8),
                  let patched = patched(text) else { continue }
            guard patched != text, (try? patched.write(to: runner, atomically: true,
                                                       encoding: .utf8)) != nil else { continue }
            try? Paths.fm.setAttributes([.posixPermissions: 0o755],
                                        ofItemAtPath: runner.path)
            changed = true
        }
        return changed
    }

    /// The old runner took the first word of the joined arguments. Keep the
    /// executable whole and use it wherever the OnlineFix scan asks for the game.
    /// Also adds the OnlineFix DLL overrides a newer runner (1.3.1) dropped.
    public static func patched(_ text: String) -> String? {
        var result = text
        if !result.contains("np_launch_exe=") {
            let add = """


            np_launch_exe=""
            for np_arg in "$@"; do
              case "$np_arg" in
                *=*) continue ;;
                *.[eE][xX][eE]) np_launch_exe="$np_arg"; break ;;
              esac
            done
            [ -n "$np_launch_exe" ] || np_launch_exe="${1:-}"
            """
            guard let marker = result.range(of: "launch_args=\"$*\"") else { return nil }
            result.insert(contentsOf: add, at: marker.upperBound)

            let oldIf = "if [ -n \"$launch_args\" ]; then"
            if let range = result.range(of: oldIf) {
                result.replaceSubrange(range, with: "if [ -n \"$np_launch_exe\" ]; then")
            }
            let oldAwk = "np_game_exe=$(printf '%s\\n' \"$launch_args\" | awk '{print $1}' | tr -d '\"')"
            if let range = result.range(of: oldAwk) {
                result.replaceSubrange(range, with: "np_game_exe=$(printf '%s' \"$np_launch_exe\" | tr -d '\"')")
            }
            let oldPlain = "np_game_exe=$(printf '%s' \"$launch_args\" | tr -d '\"')"
            if let range = result.range(of: oldPlain) {
                result.replaceSubrange(range, with: "np_game_exe=$(printf '%s' \"$np_launch_exe\" | tr -d '\"')")
            }
        }
        return nestedOnlineFix(result)
    }

    /// Adds the Unreal `Binaries/Win64` search to a runner that already has the
    /// whole-path fix. Older runners get the same scan in place of their single
    /// "beside the launcher" check. A runner that lost the OnlineFix DLL overrides
    /// (NotProton 1.3.1's) gets them back here.
    public static func nestedOnlineFix(_ text: String) -> String {
        var result = text
        if !result.contains("# np_nested_onlinefix") {
            let parentScan = "for np_try in \"$np_game_dir\" \"$np_game_dir/..\" \"$np_game_dir/../..\"; do"
            if let range = result.range(of: parentScan) {
                result.replaceSubrange(range, with: "for np_try in \"$np_game_dir\" \"$np_game_dir/..\" \"$np_game_dir/../..\" \"$np_game_dir\"/*/Binaries/Win64 \"$np_game_dir\"/*/*/Binaries/Win64; do # np_nested_onlinefix")
            } else {
                for oldSingle in [
                    "if [ -f \"$np_game_dir/OnlineFix64.dll\" ]; then",
                    "if [ -f \"$np_game_dir/OnlineFix.dll\" ]; then",
                ] {
                    guard let range = result.range(of: oldSingle) else { continue }
                    let scan = """
                        np_onlinefix_dir=""
                        for np_try in "$np_game_dir" "$np_game_dir"/*/Binaries/Win64 "$np_game_dir"/*/*/Binaries/Win64; do # np_nested_onlinefix
                          if [ -f "$np_try/OnlineFix64.dll" ] || [ -f "$np_try/OnlineFix.dll" ]; then
                            np_onlinefix_dir=$(cd "$np_try" 2>/dev/null && pwd)
                            break
                          fi
                        done
                        if [ -n "$np_onlinefix_dir" ]; then
                    """
                    result.replaceSubrange(range, with: scan)
                    result = result.replacingOccurrences(
                        of: "if [ -f \"$np_game_dir/.macsteam-winelog\" ]; then",
                        with: "if [ -n \"$np_onlinefix_dir\" ] && [ -f \"$np_onlinefix_dir/.macsteam-winelog\" ]; then")
                    break
                }
            }
        }
        return ensureOnlineFixBlock(result)
    }

    /// The OnlineFix block a NotProton runner from 1.3.1 no longer carries: the
    /// game's proxy DLLs (winmm, winhttp, version) and its loader are loaded as
    /// native over Wine's built-in copies, and the prefix registry's overrides
    /// are folded in as well.
    static func ensureOnlineFixBlock(_ text: String) -> String {
        if text.contains("np_onlinefix_dir") { return text }
        let anchor = "export WINEDLLOVERRIDES=\"${vc_overrides}${WINEDLLOVERRIDES:+$WINEDLLOVERRIDES;}steamclient=n;steamclient64=n;lsteamclient=b\""
        guard let range = text.range(of: anchor) else { return text }
        let block = """
          # OnlineFix games ship their own proxy DLLs beside the game (winmm.dll,
          # winhttp.dll, version.dll) and their loader. Wine answers those imports with
          # built-in copies unless asked for the native ones, and this environment value
          # is what it reads at launch, so the prefix registry alone is not enough.
          np_onlinefix_dir=""
          if [ -n "$np_launch_exe" ]; then
            np_game_exe=$(printf '%s' "$np_launch_exe" | tr -d '"')
            np_game_dir=$(dirname "$np_game_exe" 2>/dev/null || printf '.')
            for np_try in "$np_game_dir" "$np_game_dir/.." "$np_game_dir/../.." "$np_game_dir"/*/Binaries/Win64 "$np_game_dir"/*/*/Binaries/Win64; do # np_nested_onlinefix
              if [ -f "$np_try/OnlineFix64.dll" ] || [ -f "$np_try/OnlineFix.dll" ]; then
                np_onlinefix_dir=$(cd "$np_try" 2>/dev/null && pwd)
                break
              fi
            done
          fi
          if [ -n "$np_onlinefix_dir" ]; then
            for np_dll in winmm winhttp version onlinefix64 onlinefix custom stubdrm64 steamoverlay64 steam_api64 steam_api dnet; do
              [ -f "$np_onlinefix_dir/$np_dll.dll" ] || continue
              case "$np_dll" in
                winmm|winhttp|version) np_mode=n,b ;;
                *) np_mode=n ;;
              esac
              export WINEDLLOVERRIDES="$WINEDLLOVERRIDES;$np_dll=$np_mode"
            done
            # The scanner also records its choice in the prefix registry. Wine ignores
            # that file whenever this variable is set, so fold those entries in too.
            np_reg="$WINEPREFIX/user.reg"
            if [ -f "$np_reg" ]; then
              np_reg_overrides=$(awk '
                /^\\[Software/ && /DllOverrides\\]/ { inside=1; next }
                /^\\[/ { inside=0 }
                inside && /^"/ {
                  split($0, a, "\\"")
                  name=a[2]; value=a[4]
                  if (value ~ /native/ && value ~ /builtin/) value="n,b"
                  else if (value ~ /native/) value="n"
                  else if (value ~ /builtin/) value="b"
                  else next
                  printf "%s=%s;", name, value
                }
              ' "$np_reg")
              [ -n "$np_reg_overrides" ] && export WINEDLLOVERRIDES="$WINEDLLOVERRIDES;$np_reg_overrides"
            fi
            printf 'onlinefix overrides: %s\n' "$WINEDLLOVERRIDES" >> "$log" 2>&1 || true
          fi
          # A marker in the game folder asks for Wine's loader trace in this log.
          if [ -n "$np_onlinefix_dir" ] && [ -f "$np_onlinefix_dir/.macsteam-winelog" ]; then
            export WINEDEBUG="+loaddll,err+all,fixme-all"
            printf '=== loader trace on (WINEDEBUG=%s) ===\n' "$WINEDEBUG" >> "$log" 2>&1 || true
          fi

        """
        var out = text
        if let nl = out[range.upperBound...].firstIndex(of: "\n") {
            out.insert(contentsOf: block, at: out.index(after: nl))
        } else {
            out.insert(contentsOf: "\n" + block, at: range.upperBound)
        }
        return out
    }
}
