/* Experimental GDK package identity shim for CrossOver/Wine.
 *
 * CrossOver's kernelbase returns APPMODEL_ERROR_NO_PACKAGE for AppModel identity
 * even when AppxManifest.xml sits beside the executable. This DLL patches the
 * kernelbase exports in-process and describes the package tree on disk. It only
 * reports metadata; it makes no entitlement, signature or Store claim.
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <bcrypt.h>
#include <appmodel.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#ifndef APPMODEL_ERROR_NO_PACKAGE
#define APPMODEL_ERROR_NO_PACKAGE 15700
#endif
#ifndef APPMODEL_ERROR_NO_APPLICATION
#define APPMODEL_ERROR_NO_APPLICATION 15703
#endif
#ifndef ERROR_NOT_FOUND
#define ERROR_NOT_FOUND 1168
#endif

#define PATH_LIMIT 32768
#define STR_LIMIT 8192
#define XML_LIMIT (1024 * 1024)

typedef struct {
    WCHAR root[PATH_LIMIT];
    WCHAR name[128];
    WCHAR publisher[STR_LIMIT];
    WCHAR resource[128];
    WCHAR publisher_id[32];
    WCHAR family[256];
    WCHAR full[512];
    WCHAR application[128];
    WCHAR aumid[384];
    PACKAGE_VERSION version;
    UINT32 architecture;
    BOOL valid;
    BOOL from_config;
    WCHAR exe_rel[PATH_LIMIT];
} PackageIdentity;

static PackageIdentity g_identity;
static INIT_ONCE g_identity_once = INIT_ONCE_STATIC_INIT;
static BOOL g_log_enabled;
static WCHAR g_log_path[1024];

static void shim_log(const char *fmt, ...)
{
    if (!g_log_enabled) return;
    HANDLE h = CreateFileW(g_log_path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                           NULL, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) return;
    char buf[2048];
    va_list ap;
    va_start(ap, fmt);
    int n = _vsnprintf(buf, sizeof(buf) - 2, fmt, ap);
    va_end(ap);
    if (n < 0) n = 0;
    if (n > (int)sizeof(buf) - 2) n = sizeof(buf) - 2;
    buf[n++] = '\r'; buf[n++] = '\n';
    DWORD wrote;
    WriteFile(h, buf, n, &wrote, NULL);
    CloseHandle(h);
}

static void shim_log_w(const char *label, const WCHAR *text)
{
    if (!g_log_enabled || !text) return;
    char utf8[STR_LIMIT * 2];
    int n = WideCharToMultiByte(CP_UTF8, 0, text, -1, utf8, sizeof(utf8), NULL, NULL);
    if (n > 0) shim_log("%s=%s", label, utf8);
}

static BOOL is_space_a(char c) { return c == ' ' || c == '\t' || c == '\r' || c == '\n'; }

static UINT32 arch_from_string(const WCHAR *s)
{
    if (!_wcsicmp(s, L"x64") || !_wcsicmp(s, L"amd64")) return PROCESSOR_ARCHITECTURE_AMD64;
    if (!_wcsicmp(s, L"x86")) return PROCESSOR_ARCHITECTURE_INTEL;
    if (!_wcsicmp(s, L"arm")) return PROCESSOR_ARCHITECTURE_ARM;
    if (!_wcsicmp(s, L"arm64")) return PROCESSOR_ARCHITECTURE_ARM64;
    if (!_wcsicmp(s, L"neutral")) return PROCESSOR_ARCHITECTURE_NEUTRAL;
    return 0xffffffffu;
}

static const WCHAR *arch_to_string(UINT32 arch)
{
    switch (arch) {
    case PROCESSOR_ARCHITECTURE_AMD64: return L"x64";
    case PROCESSOR_ARCHITECTURE_INTEL: return L"x86";
    case PROCESSOR_ARCHITECTURE_ARM: return L"arm";
    case PROCESSOR_ARCHITECTURE_ARM64: return L"arm64";
    case PROCESSOR_ARCHITECTURE_NEUTRAL: return L"neutral";
    default: return L"x64";
    }
}

static BOOL read_file_utf8(const WCHAR *path, char **out, DWORD *out_len)
{
    *out = NULL; *out_len = 0;
    HANDLE h = CreateFileW(path, GENERIC_READ,
                           FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) return FALSE;
    LARGE_INTEGER size;
    if (!GetFileSizeEx(h, &size) || size.QuadPart <= 0 || size.QuadPart > XML_LIMIT) {
        CloseHandle(h); return FALSE;
    }
    DWORD n = (DWORD)size.QuadPart;
    BYTE *raw = (BYTE *)malloc(n + 4);
    if (!raw) { CloseHandle(h); return FALSE; }
    DWORD got = 0;
    BOOL ok = ReadFile(h, raw, n, &got, NULL) && got == n;
    CloseHandle(h);
    if (!ok) { free(raw); return FALSE; }
    raw[n] = 0;
    char *utf8 = NULL;
    DWORD utf8_len = 0;
    if (n >= 2 && raw[0] == 0xff && raw[1] == 0xfe) {
        if (n & 1) { free(raw); return FALSE; }
        DWORD chars = (n - 2) / 2;
        int need = WideCharToMultiByte(CP_UTF8, 0, (WCHAR *)(raw + 2), (int)chars, NULL, 0, NULL, NULL);
        if (need <= 0) { free(raw); return FALSE; }
        utf8 = (char *)malloc((size_t)need + 1);
        if (!utf8) { free(raw); return FALSE; }
        WideCharToMultiByte(CP_UTF8, 0, (WCHAR *)(raw + 2), (int)chars, utf8, need, NULL, NULL);
        utf8[need] = 0; utf8_len = (DWORD)need;
    } else {
        DWORD start = (n >= 3 && raw[0] == 0xef && raw[1] == 0xbb && raw[2] == 0xbf) ? 3 : 0;
        utf8_len = n - start;
        utf8 = (char *)malloc((size_t)utf8_len + 1);
        if (!utf8) { free(raw); return FALSE; }
        memcpy(utf8, raw + start, utf8_len);
        utf8[utf8_len] = 0;
    }
    free(raw);
    *out = utf8; *out_len = utf8_len;
    return TRUE;
}

static void decode_entities(const char *src, DWORD len, char *dst, DWORD dst_size)
{
    DWORD i = 0, o = 0;
    while (i < len && o + 1 < dst_size) {
        if (src[i] == '&') {
            const char *semi = (const char *)memchr(src + i, ';', len - i);
            if (semi) {
                DWORD sl = (DWORD)(semi - (src + i));
                if (sl == 2 && !strncmp(src + i, "&lt", 3)) { dst[o++] = '<'; i += 4; continue; }
                if (sl == 2 && !strncmp(src + i, "&gt", 3)) { dst[o++] = '>'; i += 4; continue; }
                if (sl == 3 && !strncmp(src + i, "&amp", 4)) { dst[o++] = '&'; i += 5; continue; }
                if (sl == 4 && !strncmp(src + i, "&quot", 5)) { dst[o++] = '"'; i += 6; continue; }
                if (sl == 4 && !strncmp(src + i, "&apos", 5)) { dst[o++] = '\''; i += 6; continue; }
                if (sl >= 2 && src[i + 1] == '#') {
                    char *end = NULL;
                    unsigned long cp;
                    if (src[i + 2] == 'x' || src[i + 2] == 'X') cp = strtoul(src + i + 3, &end, 16);
                    else cp = strtoul(src + i + 2, &end, 10);
                    if (end == semi && cp && cp < 0x80) {
                        dst[o++] = (char)cp; i = (DWORD)(semi - src) + 1; continue;
                    }
                }
            }
        }
        dst[o++] = src[i++];
    }
    dst[o] = 0;
}

static BOOL tag_attr_value(const char *tag, size_t tag_len, const char *wanted,
                           char *out, DWORD out_size)
{
    const char *p = tag, *end = tag + tag_len;
    if (!out_size) return FALSE;
    out[0] = 0;
    while (p < end) {
        while (p < end && is_space_a(*p)) p++;
        if (p >= end || *p == '/' || *p == '>') break;
        const char *ns = p;
        while (p < end && !is_space_a(*p) && *p != '=' && *p != '/' && *p != '>') p++;
        const char *ne = p;
        while (p < end && is_space_a(*p)) p++;
        if (p >= end || *p != '=') continue;
        p++;
        while (p < end && is_space_a(*p)) p++;
        if (p >= end || (*p != '"' && *p != '\'')) break;
        char quote = *p++;
        const char *vs = p;
        while (p < end && *p != quote) p++;
        const char *ve = p;
        if (p < end) p++;
        if ((size_t)(ne - ns) == strlen(wanted) && !_strnicmp(ns, wanted, (size_t)(ne - ns))) {
            decode_entities(vs, (DWORD)(ve - vs), out, out_size);
            return TRUE;
        }
    }
    return FALSE;
}

static BOOL parse_version(const WCHAR *s, PACKAGE_VERSION *v)
{
    unsigned parts[4] = {0, 0, 0, 0};
    int n = swscanf(s, L"%u.%u.%u.%u", &parts[0], &parts[1], &parts[2], &parts[3]);
    if (n < 1) return FALSE;
    if (parts[0] > 65535 || parts[1] > 65535 || parts[2] > 65535 || parts[3] > 65535) return FALSE;
    v->Major = (USHORT)parts[0]; v->Minor = (USHORT)parts[1];
    v->Build = (USHORT)parts[2]; v->Revision = (USHORT)parts[3];
    return TRUE;
}

static void utf8_to_wide(const char *utf8, WCHAR *out, int out_chars)
{
    if (!MultiByteToWideChar(CP_UTF8, 0, utf8, -1, out, out_chars)) out[0] = 0;
}

static BOOL xml_parse_identity(char *xml, DWORD len, PackageIdentity *id,
                               const WCHAR *exe_rel_override, const WCHAR *root)
{
    char *p = xml;
    char *end = xml + len;
    int depth = 0;
    BOOL root_seen = FALSE;
    BOOL identity_seen = FALSE;
    BOOL in_apps = FALSE;
    WCHAR first_app[128] = L"";
    WCHAR matching_app[128] = L"";
    int app_count = 0;

    while (p < end) {
        char *lt = (char *)memchr(p, '<', (size_t)(end - p));
        if (!lt) break;
        if (lt + 3 < end && !strncmp(lt, "<!--", 4)) {
            char *ce = strstr(lt + 4, "-->");
            if (!ce) break;
            p = ce + 3; continue;
        }
        if (lt + 1 < end && lt[1] == '?') {
            char *ce = strstr(lt + 2, "?>");
            if (!ce) break;
            p = ce + 2; continue;
        }
        if (lt + 8 < end && !strncmp(lt, "<![CDATA[", 9)) {
            char *ce = strstr(lt + 9, "]]>");
            if (!ce) break;
            p = ce + 3; continue;
        }
        if (lt + 1 < end && lt[1] == '!') {
            char *ce = strchr(lt + 2, '>');
            if (!ce) break;
            p = ce + 1; continue;
        }
        char *tag_end = lt + 1;
        BOOL closing = (*tag_end == '/');
        if (closing) tag_end++;
        char *name_start = tag_end;
        while (tag_end < end && *tag_end && *tag_end != '>' &&
               !is_space_a(*tag_end) && *tag_end != '/') tag_end++;
        size_t name_len = (size_t)(tag_end - name_start);
        char *gt = (char *)memchr(tag_end, '>', (size_t)(end - tag_end));
        if (!gt) break;
        char *content_start = tag_end;
        size_t content_len = (size_t)(gt - tag_end);
        BOOL self_closing = content_len && content_start[content_len - 1] == '/';
        const char *local = name_start;
        size_t local_len = name_len;
        for (size_t i = 0; i < name_len; i++) {
            if (name_start[i] == ':') { local = name_start + i + 1; local_len = name_len - i - 1; }
        }
        char tag_name[64];
        if (local_len >= sizeof(tag_name)) local_len = sizeof(tag_name) - 1;
        memcpy(tag_name, local, local_len); tag_name[local_len] = 0;

        if (closing) {
            if (!strcmp(tag_name, "Applications")) in_apps = FALSE;
            if (depth > 0) depth--;
            p = gt + 1;
            continue;
        }
        if (!root_seen) {
            if (!strcmp(tag_name, "Package") || !strcmp(tag_name, "Game")) {
                root_seen = TRUE;
                depth = 1;
                if (self_closing) depth = 0;
            }
            p = gt + 1;
            continue;
        }
        if (depth == 1) {
            if (!strcmp(tag_name, "Identity") && !identity_seen) {
                char name[512] = "", pub[4096] = "", ver[64] = "", arch[32] = "", res[128] = "";
                tag_attr_value(content_start, content_len, "Name", name, sizeof(name));
                tag_attr_value(content_start, content_len, "Publisher", pub, sizeof(pub));
                tag_attr_value(content_start, content_len, "Version", ver, sizeof(ver));
                tag_attr_value(content_start, content_len, "ProcessorArchitecture", arch, sizeof(arch));
                tag_attr_value(content_start, content_len, "ResourceId", res, sizeof(res));
                if (name[0] && pub[0]) {
                    utf8_to_wide(name, id->name, 128);
                    utf8_to_wide(pub, id->publisher, STR_LIMIT);
                    utf8_to_wide(res, id->resource, 128);
                    WCHAR wver[64];
                    utf8_to_wide(ver[0] ? ver : "1.0.0.0", wver, 64);
                    if (!parse_version(wver, &id->version)) {
                        id->version.Major = 1; id->version.Minor = 0;
                        id->version.Build = 0; id->version.Revision = 0;
                    }
                    if (arch[0]) {
                        WCHAR warch[32];
                        utf8_to_wide(arch, warch, 32);
                        UINT32 a = arch_from_string(warch);
                        id->architecture = (a == 0xffffffffu) ? PROCESSOR_ARCHITECTURE_AMD64 : a;
                    } else {
                        id->architecture = PROCESSOR_ARCHITECTURE_AMD64;
                    }
                    identity_seen = TRUE;
                }
            } else if (!strcmp(tag_name, "Applications")) {
                in_apps = TRUE;
            }
        } else if (depth == 2 && in_apps && !strcmp(tag_name, "Application")) {
            char app_id[256] = "", exe[1024] = "";
            tag_attr_value(content_start, content_len, "Id", app_id, sizeof(app_id));
            tag_attr_value(content_start, content_len, "Executable", exe, sizeof(exe));
            if (app_id[0]) {
                WCHAR wapp[128], wexe[1024];
                utf8_to_wide(app_id, wapp, 128);
                utf8_to_wide(exe, wexe, 1024);
                for (WCHAR *q = wexe; *q; q++) if (*q == L'/') *q = L'\\';
                if (app_count == 0) wcscpy(first_app, wapp);
                app_count++;
                if (exe_rel_override && exe_rel_override[0] &&
                    !_wcsicmp(wexe, exe_rel_override)) {
                    wcscpy(matching_app, wapp);
                }
            }
        }
        if (!self_closing) depth++;
        p = gt + 1;
    }
    (void)root;
    if (!root_seen || !identity_seen) return FALSE;
    if (matching_app[0]) wcscpy(id->application, matching_app);
    else if (app_count == 1) wcscpy(id->application, first_app);
    return TRUE;
}

static BOOL join_path(const WCHAR *dir, const WCHAR *name, WCHAR *out)
{
    size_t n = wcslen(dir);
    if (!n) return FALSE;
    if (n + wcslen(name) + 3 >= PATH_LIMIT) return FALSE;
    wcscpy(out, dir);
    if (out[n - 1] != L'\\' && out[n - 1] != L'/') wcscat(out, L"\\");
    wcscat(out, name);
    return TRUE;
}

static BOOL strip_last_component(WCHAR *path)
{
    size_t n = wcslen(path);
    while (n > 0 && (path[n - 1] == L'\\' || path[n - 1] == L'/')) path[--n] = 0;
    WCHAR *slash = wcsrchr(path, L'\\');
    WCHAR *fwd = wcsrchr(path, L'/');
    if (!slash || (fwd && fwd > slash)) slash = fwd;
    if (!slash) return FALSE;
    if (slash == path) return FALSE;
    /* keep root C:\ */
    if (slash == path + 2 && path[1] == L':') { slash[1] = 0; return FALSE; }
    *slash = 0;
    return TRUE;
}

static BOOL file_exists(const WCHAR *path)
{
    DWORD a = GetFileAttributesW(path);
    return a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY);
}

static BOOL compute_exe_relative(const WCHAR *exe, const WCHAR *root, WCHAR *out)
{
    size_t rn = wcslen(root);
    while (rn > 0 && (root[rn - 1] == L'\\' || root[rn - 1] == L'/')) rn--;
    if (!_wcsnicmp(exe, root, rn) && (exe[rn] == L'\\' || exe[rn] == L'/')) {
        wcsncpy(out, exe + rn + 1, PATH_LIMIT - 1);
        out[PATH_LIMIT - 1] = 0;
    } else {
        const WCHAR *base = wcsrchr(exe, L'\\');
        if (!base) base = wcsrchr(exe, L'/');
        wcsncpy(out, base ? base + 1 : exe, PATH_LIMIT - 1);
        out[PATH_LIMIT - 1] = 0;
    }
    for (WCHAR *q = out; *q; q++) if (*q == L'/') *q = L'\\';
    return out[0] != 0;
}

static BOOL package_publisher_id(const WCHAR *publisher, WCHAR out[14])
{
    static const WCHAR alphabet[] = L"0123456789abcdefghjkmnpqrstvwxyz";
    BCRYPT_ALG_HANDLE alg = NULL;
    BCRYPT_HASH_HANDLE hash = NULL;
    PUCHAR object = NULL;
    BYTE digest[32];
    BOOL ok = FALSE;
    DWORD obj_len = 0, got = 0;
    if (BCryptOpenAlgorithmProvider(&alg, BCRYPT_SHA256_ALGORITHM, NULL, 0) < 0) return FALSE;
    if (BCryptGetProperty(alg, BCRYPT_OBJECT_LENGTH, (PUCHAR)&obj_len, sizeof(obj_len), &got, 0) >= 0 &&
        obj_len) {
        object = (PUCHAR)HeapAlloc(GetProcessHeap(), 0, obj_len);
    }
    if (BCryptCreateHash(alg, &hash, object, obj_len, NULL, 0, 0) >= 0) {
        ULONG bytes = (ULONG)(wcslen(publisher) * sizeof(WCHAR));
        if (BCryptHashData(hash, (PUCHAR)publisher, bytes, 0) >= 0 &&
            BCryptFinishHash(hash, digest, sizeof(digest), 0) >= 0) {
            for (unsigned i = 0; i < 13; i++) {
                unsigned value = 0;
                for (unsigned j = 0; j < 5; j++) {
                    unsigned bit = i * 5 + j;
                    value = (value << 1) |
                            (bit < 64 ? ((digest[bit / 8] >> (7 - bit % 8)) & 1) : 0);
                }
                out[i] = alphabet[value];
            }
            out[13] = 0;
            ok = TRUE;
        }
    }
    if (hash) BCryptDestroyHash(hash);
    if (alg) BCryptCloseAlgorithmProvider(alg, 0);
    if (object) HeapFree(GetProcessHeap(), 0, object);
    return ok;
}

static void sanitize_app_id(const WCHAR *exe_name, WCHAR *out, int out_chars)
{
    WCHAR temp[256];
    wcsncpy(temp, exe_name, 255); temp[255] = 0;
    WCHAR *dot = wcsrchr(temp, L'.');
    if (dot && dot != temp) *dot = 0;
    int o = 0;
    for (int i = 0; temp[i] && o < out_chars - 1; i++) {
        WCHAR c = temp[i];
        if ((c >= L'a' && c <= L'z') || (c >= L'A' && c <= L'Z') ||
            (c >= L'0' && c <= L'9') || c == L'.' || c == L'-' || c == L'_') out[o++] = c;
    }
    if (!o) { wcsncpy(out, L"App", out_chars - 1); out[out_chars - 1] = 0; }
    else out[o] = 0;
}

static BOOL CALLBACK initialize_identity(PINIT_ONCE once, PVOID param, PVOID *context)
{
    (void)once; (void)param; (void)context;
    WCHAR exe[PATH_LIMIT], exe_dir[PATH_LIMIT], dir[PATH_LIMIT];
    WCHAR manifest_path[PATH_LIMIT], config_path[PATH_LIMIT];
    BOOL config_from_env = FALSE;
    manifest_path[0] = 0; config_path[0] = 0;
    if (!GetModuleFileNameW(NULL, exe, PATH_LIMIT)) return TRUE;
    wcscpy(exe_dir, exe);
    if (!strip_last_component(exe_dir)) return TRUE;
    wcscpy(dir, exe_dir);
    for (int depth = 0; depth < 32; depth++) {
        WCHAR candidate[PATH_LIMIT];
        if (join_path(dir, L"AppxManifest.xml", candidate) && file_exists(candidate)) {
            wcscpy(manifest_path, candidate);
            break;
        }
        if (!strip_last_component(dir)) break;
    }
    if (!manifest_path[0] && !config_path[0]) {
        wcscpy(dir, exe_dir);
        for (int depth = 0; depth < 32; depth++) {
            WCHAR candidate[PATH_LIMIT];
            if (join_path(dir, L"MicrosoftGame.config", candidate) && file_exists(candidate)) {
                wcscpy(config_path, candidate);
                break;
            }
            if (!strip_last_component(dir)) break;
        }
    }
    /* The app runner can stage a minimal MicrosoftGame.config in the Wine prefix
       so package identity works for Steam installs without writing into the game
       folder. GDK_SHIM_CONFIG names that config file and is used only when the
       game tree has neither AppxManifest.xml nor MicrosoftGame.config. */
    if (!manifest_path[0] && !config_path[0]) {
        WCHAR env_config[PATH_LIMIT];
        DWORD env_len = GetEnvironmentVariableW(L"GDK_SHIM_CONFIG", env_config, PATH_LIMIT);
        if (env_len > 0 && env_len < PATH_LIMIT && file_exists(env_config)) {
            wcscpy(config_path, env_config);
            config_from_env = TRUE;
        }
    }
    const WCHAR *chosen = manifest_path[0] ? manifest_path : config_path;
    if (!chosen[0]) {
        shim_log("no AppxManifest.xml or MicrosoftGame.config found above %ls", exe_dir);
        return TRUE;
    }
    /* root is the directory containing the chosen manifest/config. A staged
       config outside the game tree keeps the package root beside the exe. */
    if (config_from_env) {
        wcscpy(g_identity.root, exe_dir);
        compute_exe_relative(exe, g_identity.root, g_identity.exe_rel);
    } else {
        wcscpy(g_identity.root, chosen);
        if (!strip_last_component(g_identity.root)) return TRUE;
        compute_exe_relative(exe, g_identity.root, g_identity.exe_rel);
    }
    char *xml = NULL;
    DWORD xml_len = 0;
    if (!read_file_utf8(chosen, &xml, &xml_len)) {
        shim_log("could not read manifest/config");
        return TRUE;
    }
    g_identity.from_config = manifest_path[0] == 0;
    BOOL parsed = xml_parse_identity(xml, xml_len, &g_identity, g_identity.exe_rel,
                                     g_identity.root);
    free(xml);
    if (!parsed) {
        shim_log("manifest/config did not parse an Identity");
        return TRUE;
    }
    if (!g_identity.application[0]) {
        WCHAR base[256];
        wcsncpy(base, g_identity.exe_rel, 255); base[255] = 0;
        const WCHAR *slash = wcsrchr(base, L'\\');
        sanitize_app_id(slash ? slash + 1 : base, g_identity.application, 128);
    }
    if (!package_publisher_id(g_identity.publisher, g_identity.publisher_id)) {
        shim_log("publisher id calculation failed");
        return TRUE;
    }
    swprintf(g_identity.family, 256, L"%ls_%ls", g_identity.name, g_identity.publisher_id);
    swprintf(g_identity.full, 512, L"%ls_%u.%u.%u.%u_%ls_%ls_%ls",
             g_identity.name, g_identity.version.Major, g_identity.version.Minor,
             g_identity.version.Build, g_identity.version.Revision,
             arch_to_string(g_identity.architecture), g_identity.resource,
             g_identity.publisher_id);
    if (g_identity.application[0]) {
        swprintf(g_identity.aumid, 384, L"%ls!%ls", g_identity.family, g_identity.application);
    }
    g_identity.valid = TRUE;
    shim_log("identity loaded from %s", g_identity.from_config ? "MicrosoftGame.config" : "AppxManifest.xml");
    shim_log_w("root", g_identity.root);
    shim_log_w("full", g_identity.full);
    shim_log_w("family", g_identity.family);
    shim_log_w("aumid", g_identity.aumid);
    shim_log_w("exe_rel", g_identity.exe_rel);
    shim_log("manifest version %u.%u.%u.%u arch=%u", g_identity.version.Major,
             g_identity.version.Minor, g_identity.version.Build, g_identity.version.Revision,
             g_identity.architecture);
    return TRUE;
}

static PackageIdentity *current_identity(void)
{
    InitOnceExecuteOnce(&g_identity_once, initialize_identity, NULL, NULL);
    return g_identity.valid ? &g_identity : NULL;
}

static LONG copy_package_string(const WCHAR *value, UINT32 *length, WCHAR *out)
{
    if (!length || (*length && !out)) return ERROR_INVALID_PARAMETER;
    UINT32 required = (UINT32)wcslen(value) + 1;
    UINT32 available = *length;
    *length = required;
    if (available < required) return ERROR_INSUFFICIENT_BUFFER;
    memcpy(out, value, (size_t)required * sizeof(WCHAR));
    return ERROR_SUCCESS;
}

static LONG current_string(unsigned field, UINT32 *length, WCHAR *out)
{
    if (!length || (*length && !out)) return ERROR_INVALID_PARAMETER;
    PackageIdentity *id = current_identity();
    if (!id) return field == 3 ? APPMODEL_ERROR_NO_APPLICATION : APPMODEL_ERROR_NO_PACKAGE;
    if (field == 3 && !id->aumid[0]) return APPMODEL_ERROR_NO_APPLICATION;
    const WCHAR *value = field == 0 ? id->full : field == 1 ? id->family :
                         field == 2 ? id->root : id->aumid;
    return copy_package_string(value, length, out);
}

static LONG fill_package_id(PackageIdentity *id, UINT32 *length, BYTE *buffer)
{
    if (!length || (*length && !buffer)) return ERROR_INVALID_PARAMETER;
    const WCHAR *values[4] = { id->name, id->publisher, id->resource, id->publisher_id };
    UINT32 required = (UINT32)sizeof(PACKAGE_ID);
    for (int i = 0; i < 4; i++) required += (UINT32)(wcslen(values[i]) + 1) * sizeof(WCHAR);
    UINT32 available = *length;
    *length = required;
    if (available < required) return ERROR_INSUFFICIENT_BUFFER;
    PACKAGE_ID *out = (PACKAGE_ID *)buffer;
    memset(out, 0, sizeof(*out));
    out->version = id->version;
    out->processorArchitecture = id->architecture;
    WCHAR **fields[4] = { &out->name, &out->publisher, &out->resourceId, &out->publisherId };
    BYTE *cursor = buffer + sizeof(PACKAGE_ID);
    for (int i = 0; i < 4; i++) {
        UINT32 bytes = (UINT32)(wcslen(values[i]) + 1) * sizeof(WCHAR);
        *fields[i] = (WCHAR *)cursor;
        memcpy(cursor, values[i], bytes);
        cursor += bytes;
    }
    return ERROR_SUCCESS;
}

static LONG WINAPI hook_GetCurrentPackageFullName(UINT32 *length, WCHAR *name)
{
    return current_string(0, length, name);
}
static LONG WINAPI hook_GetCurrentPackageFamilyName(UINT32 *length, WCHAR *name)
{
    return current_string(1, length, name);
}
static LONG WINAPI hook_GetCurrentPackagePath(UINT32 *length, WCHAR *path)
{
    return current_string(2, length, path);
}
static LONG WINAPI hook_GetCurrentApplicationUserModelId(UINT32 *length, WCHAR *id)
{
    return current_string(3, length, id);
}
static LONG WINAPI hook_GetCurrentPackageId(UINT32 *length, BYTE *buffer)
{
    if (!length || (*length && !buffer)) return ERROR_INVALID_PARAMETER;
    PackageIdentity *id = current_identity();
    if (!id) return APPMODEL_ERROR_NO_PACKAGE;
    return fill_package_id(id, length, buffer);
}

static LONG WINAPI hook_GetCurrentPackageInfo(UINT32 flags, UINT32 *length, BYTE *buffer, UINT32 *count)
{
    if (!length || !count || (*length && !buffer)) return ERROR_INVALID_PARAMETER;
    PackageIdentity *id = current_identity();
    if (!id) return APPMODEL_ERROR_NO_PACKAGE;
    if (flags & ~(0x10u | 0x100u | 0x80000u | 0x20000u)) return ERROR_NOT_SUPPORTED;
    const WCHAR *values[7] = { id->root, id->full, id->family, id->name,
                               id->publisher, id->resource, id->publisher_id };
    UINT32 required = (UINT32)sizeof(PACKAGE_INFO);
    for (int i = 0; i < 7; i++) required += (UINT32)(wcslen(values[i]) + 1) * sizeof(WCHAR);
    UINT32 available = *length;
    *length = required;
    *count = 1;
    if (available < required) return ERROR_INSUFFICIENT_BUFFER;
    PACKAGE_INFO *out = (PACKAGE_INFO *)buffer;
    memset(out, 0, sizeof(*out));
    out->packageId.version = id->version;
    out->packageId.processorArchitecture = id->architecture;
    WCHAR **fields[7] = { &out->path, &out->packageFullName, &out->packageFamilyName,
                          &out->packageId.name, &out->packageId.publisher,
                          &out->packageId.resourceId, &out->packageId.publisherId };
    BYTE *cursor = buffer + sizeof(PACKAGE_INFO);
    for (int i = 0; i < 7; i++) {
        UINT32 bytes = (UINT32)(wcslen(values[i]) + 1) * sizeof(WCHAR);
        *fields[i] = (WCHAR *)cursor;
        memcpy(cursor, values[i], bytes);
        cursor += bytes;
    }
    return ERROR_SUCCESS;
}

static LONG WINAPI hook_GetPackageFullName(HANDLE process, UINT32 *length, WCHAR *name)
{
    if (!length || (*length && !name)) return ERROR_INVALID_PARAMETER;
    if (process && process != GetCurrentProcess()) {
        DWORD pid = GetProcessId(process);
        if (pid != GetCurrentProcessId()) return APPMODEL_ERROR_NO_PACKAGE;
    }
    return current_string(0, length, name);
}
static LONG WINAPI hook_GetPackageFamilyName(HANDLE process, UINT32 *length, WCHAR *name)
{
    if (!length || (*length && !name)) return ERROR_INVALID_PARAMETER;
    if (process && process != GetCurrentProcess()) {
        DWORD pid = GetProcessId(process);
        if (pid != GetCurrentProcessId()) return APPMODEL_ERROR_NO_PACKAGE;
    }
    return current_string(1, length, name);
}

static LONG WINAPI hook_GetPackagePathByFullName(const WCHAR *name, UINT32 *length, WCHAR *path)
{
    if (!name || !length || (*length && !path)) return ERROR_INVALID_PARAMETER;
    PackageIdentity *id = current_identity();
    if (!id) return APPMODEL_ERROR_NO_PACKAGE;
    if (_wcsicmp(name, id->full) && _wcsicmp(name, id->family) && _wcsicmp(name, id->name))
        return APPMODEL_ERROR_NO_PACKAGE;
    return copy_package_string(id->root, length, path);
}

static LONG WINAPI hook_GetPackagesByPackageFamily(const WCHAR *family, UINT32 *count,
                                                   WCHAR **full_names, UINT32 *buffer_length,
                                                   WCHAR *buffer)
{
    if (!family || !count || !buffer_length) return ERROR_INVALID_PARAMETER;
    PackageIdentity *id = current_identity();
    if (!id) return APPMODEL_ERROR_NO_PACKAGE;
    if (_wcsicmp(family, id->family)) {
        *count = 0;
        *buffer_length = 0;
        return ERROR_SUCCESS;
    }
    UINT32 required = (UINT32)wcslen(id->full) + 1;
    UINT32 available = *buffer_length;
    if (!buffer) {
        *count = 1;
        *buffer_length = required;
        return ERROR_INSUFFICIENT_BUFFER;
    }
    if (available < required) {
        *buffer_length = required;
        return ERROR_INSUFFICIENT_BUFFER;
    }
    memcpy(buffer, id->full, (size_t)required * sizeof(WCHAR));
    if (full_names) full_names[0] = buffer;
    *count = 1;
    return ERROR_SUCCESS;
}

static LONG WINAPI hook_PackageIdFromFullName(const WCHAR *full_name, UINT32 flags,
                                              UINT32 *buffer_length, BYTE *buffer)
{
    (void)flags;
    if (!full_name || !buffer_length || (*buffer_length && !buffer)) return ERROR_INVALID_PARAMETER;
    PackageIdentity *id = current_identity();
    if (!id) return APPMODEL_ERROR_NO_PACKAGE;
    if (_wcsicmp(full_name, id->full)) return ERROR_NOT_FOUND;
    return fill_package_id(id, buffer_length, buffer);
}


/* ---- Exports used by Xbox wdapp.exe (normally supplied by kernel32) ---- */

typedef struct {
    DWORD magic;
    PackageIdentity id;
} OpenedPackage;

#define OPENED_PACKAGE_MAGIC 0x47444b50u /* GDKP */

__declspec(dllexport) LONG WINAPI OpenPackageInfoByFullName(const WCHAR *full_name,
                                                            const UINT32 reserved,
                                                            PACKAGE_INFO_REFERENCE *info)
{
    (void)reserved;
    if (!full_name || !info) return ERROR_INVALID_PARAMETER;
    info->reserved = NULL;
    PackageIdentity *id = current_identity();
    if (!id) return APPMODEL_ERROR_NO_PACKAGE;
    if (_wcsicmp(full_name, id->full) && _wcsicmp(full_name, id->family) &&
        _wcsicmp(full_name, id->name))
        return APPMODEL_ERROR_NO_PACKAGE;
    OpenedPackage *opened = (OpenedPackage *)calloc(1, sizeof(*opened));
    if (!opened) return ERROR_NOT_ENOUGH_MEMORY;
    opened->magic = OPENED_PACKAGE_MAGIC;
    opened->id = *id;
    info->reserved = opened;
    shim_log("OpenPackageInfoByFullName %ls -> %p", full_name, opened);
    return ERROR_SUCCESS;
}

__declspec(dllexport) LONG WINAPI GetPackageApplicationIds(PACKAGE_INFO_REFERENCE info,
                                                           UINT32 *buffer_length,
                                                           BYTE *buffer, UINT32 *count)
{
    if (!info.reserved || !buffer_length || !count) return ERROR_INVALID_PARAMETER;
    OpenedPackage *opened = (OpenedPackage *)info.reserved;
    if (opened->magic != OPENED_PACKAGE_MAGIC) return ERROR_INVALID_PARAMETER;
    const WCHAR *aumid = opened->id.aumid;
    if (!aumid[0]) return APPMODEL_ERROR_NO_APPLICATION;
    UINT32 required = (UINT32)sizeof(WCHAR *) + (UINT32)(wcslen(aumid) + 1) * sizeof(WCHAR);
    UINT32 available = *buffer_length;
    *count = 1;
    *buffer_length = required;
    if (!buffer || available < required) return ERROR_INSUFFICIENT_BUFFER;
    WCHAR **ids = (WCHAR **)buffer;
    WCHAR *text = (WCHAR *)(buffer + sizeof(WCHAR *));
    memcpy(text, aumid, (size_t)(wcslen(aumid) + 1) * sizeof(WCHAR));
    ids[0] = text;
    shim_log("GetPackageApplicationIds -> %ls", aumid);
    return ERROR_SUCCESS;
}

__declspec(dllexport) LONG WINAPI ClosePackageInfo(PACKAGE_INFO_REFERENCE info)
{
    if (!info.reserved) return ERROR_INVALID_PARAMETER;
    OpenedPackage *opened = (OpenedPackage *)info.reserved;
    if (opened->magic == OPENED_PACKAGE_MAGIC) {
        opened->magic = 0;
        free(opened);
    }
    return ERROR_SUCCESS;
}

__declspec(dllexport) LONG WINAPI GetApplicationUserModelId(HANDLE process, UINT32 *length,
                                                            WCHAR *aumid)
{
    if (process && process != GetCurrentProcess()) {
        DWORD pid = GetProcessId(process);
        if (pid != GetCurrentProcessId()) {
            shim_log("GetApplicationUserModelId foreign pid %lu", pid);
            return APPMODEL_ERROR_NO_APPLICATION;
        }
    }
    PackageIdentity *id = current_identity();
    if (!id) return APPMODEL_ERROR_NO_PACKAGE;
    if (!id->aumid[0]) return APPMODEL_ERROR_NO_APPLICATION;
    shim_log("GetApplicationUserModelId -> %ls", id->aumid);
    return copy_package_string(id->aumid, length, aumid);
}

static BOOL install_hook(HMODULE module, const char *name, void *target)
{
    void *src = (void *)GetProcAddress(module, name);
    if (!src) {
        shim_log("missing export %s", name);
        return FALSE;
    }
    DWORD old_protect = 0;
    if (!VirtualProtect(src, 12, PAGE_EXECUTE_READWRITE, &old_protect)) {
        shim_log("VirtualProtect failed for %s", name);
        return FALSE;
    }
    BYTE patch[12];
    patch[0] = 0x48; patch[1] = 0xB8;
    ULONG_PTR addr = (ULONG_PTR)target;
    memcpy(patch + 2, &addr, sizeof(addr));
    patch[10] = 0xFF; patch[11] = 0xE0;
    memcpy(src, patch, sizeof(patch));
    VirtualProtect(src, 12, old_protect, &old_protect);
    FlushInstructionCache(GetCurrentProcess(), src, 12);
    shim_log("hooked %s at %p", name, src);
    return TRUE;
}

__declspec(dllexport) void WINAPI GdkShimTouch(void)
{
    PackageIdentity *id = current_identity();
    if (id) shim_log("touch: %ls", id->full);
}

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID reserved)
{
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(instance);
        WCHAR env_path[1024];
        DWORD n = GetEnvironmentVariableW(L"GDK_SHIM_LOG", env_path, 1024);
        if (n && n < 1024) {
            wcscpy(g_log_path, env_path);
            g_log_enabled = TRUE;
        }
        shim_log("gdk_shim attached in pid %lu", GetCurrentProcessId());
        HMODULE kernelbase = GetModuleHandleW(L"kernelbase.dll");
        if (!kernelbase) kernelbase = GetModuleHandleW(L"kernelbase");
        if (kernelbase) {
            install_hook(kernelbase, "GetCurrentPackageFullName", (void *)hook_GetCurrentPackageFullName);
            install_hook(kernelbase, "GetCurrentPackageFamilyName", (void *)hook_GetCurrentPackageFamilyName);
            install_hook(kernelbase, "GetCurrentPackagePath", (void *)hook_GetCurrentPackagePath);
            install_hook(kernelbase, "GetCurrentApplicationUserModelId", (void *)hook_GetCurrentApplicationUserModelId);
            install_hook(kernelbase, "GetCurrentPackageId", (void *)hook_GetCurrentPackageId);
            install_hook(kernelbase, "GetCurrentPackageInfo", (void *)hook_GetCurrentPackageInfo);
            install_hook(kernelbase, "GetPackageFullName", (void *)hook_GetPackageFullName);
            install_hook(kernelbase, "GetPackageFamilyName", (void *)hook_GetPackageFamilyName);
            install_hook(kernelbase, "GetPackagePathByFullName", (void *)hook_GetPackagePathByFullName);
            install_hook(kernelbase, "GetPackagesByPackageFamily", (void *)hook_GetPackagesByPackageFamily);
            install_hook(kernelbase, "PackageIdFromFullName", (void *)hook_PackageIdFromFullName);
        } else {
            shim_log("kernelbase module not found");
        }
    }
    return TRUE;
}
