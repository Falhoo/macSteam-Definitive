#define COBJMACROS
#define INITGUID
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "xasyncprovider.h"
#include "xuser.h"
#include "xpackage.h"
#include "xsystem.h"
#include "xpersistentlocalstorage.h"
#include "xstore.h"

typedef struct { UINT32 tag; BOOL isInline; const char *gameConfig; } Options;

static LONG WINAPI exception_handler(EXCEPTION_POINTERS *e) {
    printf("EXCEPTION code=%08lx address=%p\n", e->ExceptionRecord->ExceptionCode, e->ExceptionRecord->ExceptionAddress);
    fflush(stdout);
    return EXCEPTION_CONTINUE_SEARCH;
}

static HRESULT wait_async(IXThreadingImpl *threads, XTaskQueueHandle queue, XAsyncBlock *block, DWORD ms) {
    DWORD start = GetTickCount();
    for (;;) {
        IXThreadingImpl_XTaskQueueDispatch(threads, queue, XTaskQueuePort_Work, 20);
        IXThreadingImpl_XTaskQueueDispatch(threads, queue, XTaskQueuePort_Completion, 20);
        HRESULT hr = IXThreadingImpl_XAsyncGetStatus(threads, block, FALSE);
        if (hr != E_PENDING && hr != E_NOTIMPL) return hr;
        if (GetTickCount() - start >= ms) return HRESULT_FROM_WIN32(ERROR_TIMEOUT);
        Sleep(10);
    }
}

static BYTE CALLBACK enum_cb(void *ctx, const XPackageDetails *d) {
    printf("  pkg id=%s kind=%u ver=%u.%u.%u.%u display=%s desc=%s pub=%s store=%s title=%s installing=%u idx=%u/%u\n",
           d->packageIdentifier ? d->packageIdentifier : "(null)", (unsigned)d->kind,
           d->version.major, d->version.minor, d->version.build, d->version.revision,
           d->displayName ? d->displayName : "(null)", d->description ? d->description : "(null)",
           d->publisher ? d->publisher : "(null)", d->storeId ? d->storeId : "(null)",
           d->titleID ? d->titleID : "(null)", (unsigned)d->installing, d->index, d->count);
    (void)ctx;
    return TRUE;
}

int main(void) {
    SetUnhandledExceptionFilter(exception_handler);
    setvbuf(stdout, NULL, _IONBF, 0);
    WCHAR envbuf[1024]; DWORD envlen;
    const WCHAR *envnames[] = { L"LOCALAPPDATA", L"XODUS_OFFLINE_IDENTITY", L"XODUS_FORCE_OFFLINE", L"XODUS_ACCOUNT_HASH" };
    for (int i = 0; i < 4; i++) {
        envlen = GetEnvironmentVariableW(envnames[i], envbuf, 1024);
        printf("ENV %ls len=%lu val=%ls\n", envnames[i], (unsigned long)envlen, envlen ? envbuf : L"(unset)");
    }
    WCHAR idpath[1024];
    swprintf(idpath, 1024, L"%ls\\Xodus Nexus\\offline-identity\\0123456789abcdef\\identity.txt", envbuf[0] ? envbuf : L"C:\\users\\crossover\\AppData\\Local");
    GetEnvironmentVariableW(L"LOCALAPPDATA", idpath, 1024);
    wcscat(idpath, L"\\Xodus Nexus\\offline-identity\\0123456789abcdef\\identity.txt");
    HANDLE idh = CreateFileW(idpath, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    printf("identity path=%ls handle=%p err=%lu\n", idpath, (void*)idh, (unsigned long)GetLastError());
    if (idh != INVALID_HANDLE_VALUE) {
        char idbuf[512] = {0}; DWORD rd = 0;
        ReadFile(idh, idbuf, sizeof(idbuf)-1, &rd, NULL);
        printf("identity read=%lu: %s\n", (unsigned long)rd, idbuf);
        CloseHandle(idh);
    }
    FILETIME ft; GetSystemTimeAsFileTime(&ft);
    printf("now-ft=%llu\n", ((unsigned long long)ft.dwHighDateTime << 32) | ft.dwLowDateTime);
    HMODULE shim = NULL; /* gdk_shim loaded by xgameruntime */
    printf("gdk_shim=%p\n", (void*)shim);
    HMODULE dll = LoadLibraryW(L"xgameruntime.dll");
    printf("xgameruntime=%p err=%lu\n", (void*)dll, GetLastError());
    if (!dll) return 1;
    HRESULT (WINAPI *initialize)(ULONG, ULONG, char, const Options *) = (void *)GetProcAddress(dll, "InitializeApiImplEx2");
    HRESULT (WINAPI *query)(const GUID *, const GUID *, void **) = (void *)GetProcAddress(dll, "QueryApiImpl");
    HRESULT (WINAPI *uninit)(void) = (void *)GetProcAddress(dll, "UninitializeApiImpl");
    printf("exports init=%p query=%p uninit=%p\n", (void*)initialize, (void*)query, (void*)uninit);
    if (!initialize || !query) return 1;
    HRESULT hr = initialize(0, 0, 0, NULL);
    printf("initialize hr=%08lx\n", hr);
    if (FAILED(hr)) return 1;

    IXThreadingImpl *threads = NULL;
    hr = query(&CLSID_XThreadingImpl, &IID_IXThreadingImpl, (void **)&threads);
    printf("threading hr=%08lx ptr=%p\n", hr, (void*)threads);
    XTaskQueueHandle queue = NULL;
    if (threads) {
        hr = IXThreadingImpl_XTaskQueueCreate(threads, XTaskQueueDispatchMode_Manual, XTaskQueueDispatchMode_Manual, &queue);
        printf("queue hr=%08lx ptr=%p\n", hr, (void*)queue);
    }

    IXPackageImpl4 *pkg = NULL;
    hr = query(&CLSID_XPackageImpl, &IID_IXPackageImpl4, (void **)&pkg);
    printf("package hr=%08lx ptr=%p\n", hr, (void*)pkg);
    if (pkg) {
        printf("packaged=%u\n", (unsigned)IXPackageImpl4_XPackageIsPackagedProcess(pkg));
        char id[128] = {0};
        hr = IXPackageImpl4_XPackageGetCurrentProcessPackageIdentifier(pkg, sizeof(id), id);
        printf("current-id hr=%08lx id=%s\n", hr, id);
        char loc[128] = {0};
        hr = IXPackageImpl4_XPackageGetUserLocale(pkg, sizeof(loc), loc);
        printf("locale hr=%08lx locale=%s\n", hr, loc);
        hr = IXPackageImpl4_XPackageEnumeratePackages(pkg, XPackageKind_Game, XPackageEnumerationScope_ThisOnly, NULL, enum_cb);
        printf("enumerate hr=%08lx\n", hr);
        IXPackageImpl4_Release(pkg);
    }

    IXSystemImpl5 *sys = NULL;
    hr = query(&CLSID_XSystemImpl, &IID_IXSystemImpl5, (void **)&sys);
    printf("system hr=%08lx ptr=%p\n", hr, (void*)sys);
    if (sys) {
        char buf[256]; SIZE_T used = 0;
        memset(buf, 0, sizeof(buf));
        hr = IXSystemImpl5_XSystemGetConsoleId(sys, sizeof(buf), buf, &used);
        printf("console-id hr=%08lx used=%llu val=%s\n", hr, (unsigned long long)used, buf);
        memset(buf, 0, sizeof(buf)); used = 0;
        hr = IXSystemImpl5_XSystemGetXboxLiveSandboxId(sys, sizeof(buf), buf, &used);
        printf("sandbox-id hr=%08lx used=%llu val=%s\n", hr, (unsigned long long)used, buf);
        memset(buf, 0, sizeof(buf)); used = 0;
        hr = IXSystemImpl5_XSystemGetAppSpecificDeviceId(sys, sizeof(buf), buf, &used);
        printf("device-id hr=%08lx used=%llu val=%s\n", hr, (unsigned long long)used, buf);
        IXSystemImpl5_Release(sys);
    }

    IXPersistentLocalStorageImpl *storage = NULL;
    hr = query(&CLSID_XPersistentLocalStorageImpl, &IID_IXPersistentLocalStorageImpl, (void **)&storage);
    printf("storage hr=%08lx ptr=%p\n", hr, (void*)storage);
    if (storage) {
        SIZE_T size = 0;
        hr = IXPersistentLocalStorageImpl_XPersistentLocalStorageGetPathSize(storage, &size);
        printf("storage-size hr=%08lx size=%llu\n", hr, (unsigned long long)size);
        if (SUCCEEDED(hr) && size && size < 4096) {
            char *path = calloc(1, size);
            SIZE_T used = 0;
            hr = IXPersistentLocalStorageImpl_XPersistentLocalStorageGetPath(storage, size, path, &used);
            printf("storage-path hr=%08lx used=%llu val=%s\n", hr, (unsigned long long)used, path);
            free(path);
        }
        IXPersistentLocalStorageImpl_Release(storage);
    }

    XUserHandle user = NULL;
    IXUserImpl *users = NULL;
    hr = query(&CLSID_XUserImpl, &IID_IXUserImpl, (void **)&users);
    printf("user-iface hr=%08lx ptr=%p\n", hr, (void*)users);
    if (users && threads && queue) {
        XAsyncBlock block;
        memset(&block, 0, sizeof(block));
        block.queue = queue;
        hr = IXUserImpl_XUserAddAsync(users, XUserAddOptions_AddDefaultUserSilently, &block);
        printf("user-add-start hr=%08lx\n", hr);
        if (SUCCEEDED(hr)) {
            hr = wait_async(threads, queue, &block, 15000);
            printf("user-add-status hr=%08lx\n", hr);
            hr = IXUserImpl_XUserAddResult(users, &block, &user);
            printf("user-add-result hr=%08lx user=%p\n", hr, (void*)user);
        }
        if (user) {
            UINT64 xuid = 0; XUserLocalId lid = {0}; XUserState state = 0; XUserAgeGroup age = 0;
            BOOLEAN guest = TRUE;
            hr = IXUserImpl_XUserGetId(users, user, &xuid); printf("user-getid hr=%08lx xuid=%llu\n", hr, (unsigned long long)xuid);
            hr = IXUserImpl_XUserGetLocalId(users, user, &lid); printf("user-getlocal hr=%08lx value=%llu\n", hr, (unsigned long long)lid.value);
            hr = IXUserImpl_XUserGetState(users, user, &state); printf("user-state hr=%08lx state=%u\n", hr, (unsigned)state);
            hr = IXUserImpl_XUserGetAgeGroup(users, user, &age); printf("user-age hr=%08lx age=%u\n", hr, (unsigned)age);
            hr = IXUserImpl_XUserGetIsGuest(users, user, &guest); printf("user-guest hr=%08lx guest=%u\n", hr, (unsigned)guest);
            IXUserGamertagImpl *gt = NULL;
            hr = IXUserImpl_QueryInterface(users, &IID_IXUserGamertagImpl, (void **)&gt);
            printf("gamertag-iface hr=%08lx ptr=%p\n", hr, (void*)gt);
            if (gt) {
                const int comps[] = { XUserGamertagComponent_Classic, XUserGamertagComponent_Modern, XUserGamertagComponent_ModernSuffix, XUserGamertagComponent_UniqueModern };
                const char *names[] = { "classic", "modern", "suffix", "unique" };
                for (int i = 0; i < 4; i++) {
                    char g[256] = {0}; SIZE_T used = 0;
                    hr = IXUserGamertagImpl_XUserGetGamertag(gt, user, comps[i], sizeof(g), g, &used);
                    printf("gamertag-%s hr=%08lx used=%llu val=%s\n", names[i], hr, (unsigned long long)used, g);
                }
                IXUserGamertagImpl_Release(gt);
            }
            XUserPrivilegeDenyReason deny = XUserPrivilegeDenyReason_Unknown; BOOLEAN hasPriv = FALSE;
            hr = IXUserImpl_XUserCheckPrivilege(users, user, XUserPrivilegeOptions_None, XUserPrivilege_Multiplayer, &hasPriv, &deny);
            printf("priv-multiplayer hr=%08lx has=%u deny=%u\n", hr, (unsigned)hasPriv, (unsigned)deny);

            IXStoreImpl *store = NULL;
            hr = query(&CLSID_XStoreImpl, &IID_IXStoreImpl, (void **)&store);
            printf("store-iface hr=%08lx ptr=%p\n", hr, (void*)store);
            if (store) {
                XStoreContextHandle sctx = NULL;
                hr = IXStoreImpl_XStoreCreateContext(store, user, &sctx);
                printf("store-context hr=%08lx ptr=%p\n", hr, (void*)sctx);
                if (SUCCEEDED(hr) && sctx) {
                    XAsyncBlock sb;
                    memset(&sb, 0, sizeof(sb));
                    sb.queue = queue;
                    hr = IXStoreImpl_XStoreQueryGameLicenseAsync(store, sctx, &sb);
                    printf("store-license-start hr=%08lx\n", hr);
                    if (SUCCEEDED(hr)) {
                        hr = wait_async(threads, queue, &sb, 15000);
                        printf("store-license-status hr=%08lx\n", hr);
                        XStoreGameLicense lic;
                        memset(&lic, 0, sizeof(lic));
                        hr = IXStoreImpl_XStoreQueryGameLicenseResult(store, &sb, &lic);
                        printf("store-license-result hr=%08lx sku=%s active=%u trial=%u exp=%lld\n", hr, lic.skuStoreId, (unsigned)lic.isActive, (unsigned)lic.isTrial, (long long)lic.expirationDate);
                    }
                    IXStoreImpl_XStoreCloseContextHandle(store, sctx);
                }
                IXStoreImpl_Release(store);
            }
            IXUserImpl_XUserCloseHandle(users, user);
        }
        IXUserImpl_Release(users);
    }
    if (queue && threads) IXThreadingImpl_XTaskQueueCloseHandle(threads, queue);
    if (threads) IXThreadingImpl_Release(threads);
    if (uninit) printf("uninit hr=%08lx\n", uninit());
    return 0;
}
