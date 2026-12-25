/* Minimal native Windows.ApplicationModel.dll for the experimental GDK shim.
 * Implements Package.Current/Id using the package identity exposed by
 * gdk_shim.dll's kernelbase hooks. Other ApplicationModel classes are not
 * implemented. */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <appmodel.h>
#include <stdint.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include <objbase.h>
#include <bcrypt.h>

typedef void *HSTRING_;
typedef int TrustLevel_;
typedef HRESULT (WINAPI *WindowsCreateString_fn)(const WCHAR*, UINT32, HSTRING_*);
typedef const WCHAR* (WINAPI *WindowsGetStringRawBuffer_fn)(HSTRING_, UINT32*);
typedef HRESULT (WINAPI *WindowsDeleteString_fn)(HSTRING_);
typedef struct { void *lpVtbl; } IUnknown_;
typedef struct { void *lpVtbl; } IInspectable_;
typedef struct { void *lpVtbl; } IActivationFactory_;
typedef struct { void *lpVtbl; } IPackageStatics_;
typedef struct { void *lpVtbl; } IPackage_;
typedef struct { void *lpVtbl; } IPackageId_;

static WindowsCreateString_fn pWindowsCreateString;
static WindowsGetStringRawBuffer_fn pWindowsGetStringRawBuffer;
static WindowsDeleteString_fn pWindowsDeleteString;

static void wam_log(const char *fmt, ...)
{
    WCHAR path[1024];
    DWORD n = GetEnvironmentVariableW(L"GDK_SHIM_LOG", path, 1024);
    if (!n || n >= 1024) return;
    HANDLE h = CreateFileW(path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                           NULL, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) return;
    char buf[2048];
    va_list ap;
    va_start(ap, fmt);
    int len = _vsnprintf(buf, sizeof(buf) - 2, fmt, ap);
    va_end(ap);
    if (len < 0) len = 0;
    if (len > (int)sizeof(buf) - 2) len = sizeof(buf) - 2;
    buf[len++] = '\r'; buf[len++] = '\n';
    DWORD wrote;
    WriteFile(h, buf, len, &wrote, NULL);
    CloseHandle(h);
}

static void wam_log_w(const char *label, HSTRING_ h)
{
    if (!h || !pWindowsGetStringRawBuffer) { wam_log("%s=(null)", label); return; }
    const WCHAR *w = pWindowsGetStringRawBuffer(h, NULL);
    char utf8[1024];
    int n = WideCharToMultiByte(CP_UTF8, 0, w ? w : L"", -1, utf8, sizeof(utf8), NULL, NULL);
    wam_log("%s=%s", label, n > 0 ? utf8 : "?");
}

static const GUID IID_IUnknown_ = {0x00000000,0x0000,0x0000,{0xc0,0x00,0x00,0x00,0x00,0x00,0x00,0x46}};
static const GUID IID_IInspectable_ = {0xaf86e2e0,0xb12d,0x4c6a,{0x9c,0x5a,0xd7,0xaa,0x65,0x10,0x1e,0x90}};
static const GUID IID_IAgileObject_ = {0x94ea2b94,0xe9cc,0x49e0,{0xc0,0xff,0xee,0x64,0xca,0x8f,0x5b,0x90}};
static const GUID IID_IActivationFactory_ = {0x00000035,0x0000,0x0000,{0xc0,0x00,0x00,0x00,0x00,0x00,0x00,0x46}};
static const GUID IID_IPackageStatics_ = {0x4e534bdf,0x2960,0x4878,{0x97,0xa4,0x96,0x24,0xde,0xb7,0x2f,0x2d}};
static const GUID IID_IPackage_ = {0x163c792f,0xbd75,0x413c,{0xbf,0x23,0xb1,0xfe,0x7b,0x95,0xd8,0x25}};
static const GUID IID_IPackageId_ = {0x1adb665e,0x37c7,0x4790,{0x99,0x80,0xdd,0x7a,0xe7,0x4e,0x8b,0xb2}};
static const GUID IID_IPackage2_ = {0xa6612fb6,0x7688,0x4ace,{0x95,0xfb,0x35,0x95,0x38,0xe7,0xaa,0x01}};
static const GUID IID_IPackageManager_ = {0x9a7d4b65,0x5e8f,0x4fc7,{0xa2,0xe5,0x7f,0x69,0x25,0xcb,0x8b,0x53}};
static const GUID IID_IPackageManager2_ = {0xf7aad08d,0x0840,0x46f2,{0xb5,0xd8,0xca,0xd4,0x76,0x93,0xa0,0x95}};

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(IUnknown_*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(IUnknown_*);
    ULONG (STDMETHODCALLTYPE *Release)(IUnknown_*);
    HRESULT (STDMETHODCALLTYPE *GetIids)(IInspectable_*, ULONG*, GUID**);
    HRESULT (STDMETHODCALLTYPE *GetRuntimeClassName)(IInspectable_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetTrustLevel)(IInspectable_*, TrustLevel_*);
    HRESULT (STDMETHODCALLTYPE *get_Current)(IPackageStatics_*, IPackage_**);
} IPackageStaticsVtbl;

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(IUnknown_*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(IUnknown_*);
    ULONG (STDMETHODCALLTYPE *Release)(IUnknown_*);
    HRESULT (STDMETHODCALLTYPE *GetIids)(IInspectable_*, ULONG*, GUID**);
    HRESULT (STDMETHODCALLTYPE *GetRuntimeClassName)(IInspectable_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetTrustLevel)(IInspectable_*, TrustLevel_*);
    HRESULT (STDMETHODCALLTYPE *get_Id)(IPackage_*, IPackageId_**);
    HRESULT (STDMETHODCALLTYPE *get_InstalledLocation)(IPackage_*, void**);
    HRESULT (STDMETHODCALLTYPE *get_IsFramework)(IPackage_*, BOOL*);
    HRESULT (STDMETHODCALLTYPE *get_Dependencies)(IPackage_*, void**);
} IPackageVtbl;

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(IUnknown_*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(IUnknown_*);
    ULONG (STDMETHODCALLTYPE *Release)(IUnknown_*);
    HRESULT (STDMETHODCALLTYPE *GetIids)(IInspectable_*, ULONG*, GUID**);
    HRESULT (STDMETHODCALLTYPE *GetRuntimeClassName)(IInspectable_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetTrustLevel)(IInspectable_*, TrustLevel_*);
    HRESULT (STDMETHODCALLTYPE *get_Name)(IPackageId_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *get_Version)(IPackageId_*, PACKAGE_VERSION*);
    HRESULT (STDMETHODCALLTYPE *get_Architecture)(IPackageId_*, int*);
    HRESULT (STDMETHODCALLTYPE *get_ResourceId)(IPackageId_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *get_Publisher)(IPackageId_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *get_PublisherId)(IPackageId_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *get_FullName)(IPackageId_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *get_FamilyName)(IPackageId_*, HSTRING_*);
} IPackageIdVtbl;

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(IUnknown_*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(IUnknown_*);
    ULONG (STDMETHODCALLTYPE *Release)(IUnknown_*);
    HRESULT (STDMETHODCALLTYPE *GetIids)(IInspectable_*, ULONG*, GUID**);
    HRESULT (STDMETHODCALLTYPE *GetRuntimeClassName)(IInspectable_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetTrustLevel)(IInspectable_*, TrustLevel_*);
    HRESULT (STDMETHODCALLTYPE *ActivateInstance)(IActivationFactory_*, IInspectable_**);
} IActivationFactoryVtbl;

struct package_id_obj {
    IPackageIdVtbl *lpVtbl;
    LONG ref;
    WCHAR *name, *publisher, *publisher_id, *resource, *full, *family;
    PACKAGE_VERSION version;
    UINT32 architecture;
};

struct package_obj {
    IPackageVtbl *lpVtbl;
    LONG ref;
    struct package_id_obj *id;
    WCHAR *path;
};

struct statics_obj {
    IPackageStaticsVtbl *lpVtbl;
    LONG ref;
};

static HSTRING_ make_hstring(const WCHAR *text)
{
    HSTRING_ out = NULL;
    if (!pWindowsCreateString || !text) return NULL;
    if (FAILED(pWindowsCreateString(text, (UINT32)wcslen(text), &out))) return NULL;
    return out;
}

static WCHAR *dup_w(const WCHAR *s)
{
    if (!s) s = L"";
    size_t bytes = (wcslen(s) + 1) * sizeof(WCHAR);
    WCHAR *p = (WCHAR *)malloc(bytes);
    if (p) memcpy(p, s, bytes);
    return p;
}

static HRESULT return_hstring(const WCHAR *text, HSTRING_ *out)
{
    if (!out) return E_INVALIDARG;
    *out = NULL;
    if (!pWindowsCreateString) return E_UNEXPECTED;
    return pWindowsCreateString(text ? text : L"", (UINT32)wcslen(text ? text : L""), out);
}

static HRESULT inspectable_iids(ULONG *count, GUID **iids)
{
    if (count) *count = 0;
    if (iids) *iids = NULL;
    return S_OK;
}
static HRESULT inspectable_classname(const WCHAR *name, HSTRING_ *out)
{
    return return_hstring(name, out);
}
static HRESULT inspectable_trust(TrustLevel_ *out)
{
    if (!out) return E_INVALIDARG;
    *out = 0;
    return S_OK;
}

static ULONG WINAPI pid_AddRef(IUnknown_ *iface);
static ULONG WINAPI pid_Release(IUnknown_ *iface);
/* ---- IPackageId ---- */
static HRESULT WINAPI pid_QueryInterface(IUnknown_ *iface, const GUID *iid, void **out)
{
    if (!out) return E_POINTER;
    *out = NULL;
    if (IsEqualGUID(iid, &IID_IUnknown_) || IsEqualGUID(iid, &IID_IInspectable_) ||
        IsEqualGUID(iid, &IID_IAgileObject_) || IsEqualGUID(iid, &IID_IPackageId_)) {
        *out = iface; pid_AddRef(iface); return S_OK;
    }
    return E_NOINTERFACE;
}
static ULONG WINAPI pid_AddRef(IUnknown_ *iface)
{
    struct package_id_obj *o = (struct package_id_obj *)iface;
    return (ULONG)InterlockedIncrement(&o->ref);
}
static ULONG WINAPI pid_Release(IUnknown_ *iface)
{
    struct package_id_obj *o = (struct package_id_obj *)iface;
    LONG ref = InterlockedDecrement(&o->ref);
    if (!ref) {
        free(o->name); free(o->publisher); free(o->publisher_id);
        free(o->resource); free(o->full); free(o->family); free(o);
    }
    return (ULONG)ref;
}
static HRESULT WINAPI pid_GetIids(IInspectable_ *iface, ULONG *count, GUID **iids)
{ (void)iface; return inspectable_iids(count, iids); }
static HRESULT WINAPI pid_GetRuntimeClassName(IInspectable_ *iface, HSTRING_ *out)
{ (void)iface; return inspectable_classname(L"Windows.ApplicationModel.PackageId", out); }
static HRESULT WINAPI pid_GetTrustLevel(IInspectable_ *iface, TrustLevel_ *out)
{ (void)iface; return inspectable_trust(out); }
static HRESULT WINAPI pid_get_Name(IPackageId_ *iface, HSTRING_ *out)
{ return return_hstring(((struct package_id_obj *)iface)->name, out); }
static HRESULT WINAPI pid_get_Version(IPackageId_ *iface, PACKAGE_VERSION *out)
{
    if (!out) return E_INVALIDARG;
    *out = ((struct package_id_obj *)iface)->version;
    return S_OK;
}
static HRESULT WINAPI pid_get_Architecture(IPackageId_ *iface, int *out)
{
    if (!out) return E_INVALIDARG;
    *out = (int)((struct package_id_obj *)iface)->architecture;
    return S_OK;
}
static HRESULT WINAPI pid_get_ResourceId(IPackageId_ *iface, HSTRING_ *out)
{ return return_hstring(((struct package_id_obj *)iface)->resource, out); }
static HRESULT WINAPI pid_get_Publisher(IPackageId_ *iface, HSTRING_ *out)
{ return return_hstring(((struct package_id_obj *)iface)->publisher, out); }
static HRESULT WINAPI pid_get_PublisherId(IPackageId_ *iface, HSTRING_ *out)
{ return return_hstring(((struct package_id_obj *)iface)->publisher_id, out); }
static HRESULT WINAPI pid_get_FullName(IPackageId_ *iface, HSTRING_ *out)
{ return return_hstring(((struct package_id_obj *)iface)->full, out); }
static HRESULT WINAPI pid_get_FamilyName(IPackageId_ *iface, HSTRING_ *out)
{ return return_hstring(((struct package_id_obj *)iface)->family, out); }

static IPackageIdVtbl package_id_vtbl = {
    pid_QueryInterface, pid_AddRef, pid_Release,
    pid_GetIids, pid_GetRuntimeClassName, pid_GetTrustLevel,
    pid_get_Name, pid_get_Version, pid_get_Architecture, pid_get_ResourceId,
    pid_get_Publisher, pid_get_PublisherId, pid_get_FullName, pid_get_FamilyName
};

static ULONG WINAPI pkg_AddRef(IUnknown_ *iface);
/* ---- IPackage ---- */
static HRESULT WINAPI pkg_QueryInterface(IUnknown_ *iface, const GUID *iid, void **out)
{
    if (!out) return E_POINTER;
    *out = NULL;
    if (IsEqualGUID(iid, &IID_IUnknown_) || IsEqualGUID(iid, &IID_IInspectable_) ||
        IsEqualGUID(iid, &IID_IAgileObject_) || IsEqualGUID(iid, &IID_IPackage_)) {
        *out = iface; pkg_AddRef(iface); return S_OK;
    }
    return E_NOINTERFACE;
}
static ULONG WINAPI pkg_AddRef(IUnknown_ *iface)
{
    struct package_obj *o = (struct package_obj *)iface;
    return (ULONG)InterlockedIncrement(&o->ref);
}
static ULONG WINAPI pkg_Release(IUnknown_ *iface)
{
    struct package_obj *o = (struct package_obj *)iface;
    LONG ref = InterlockedDecrement(&o->ref);
    if (!ref) {
        if (o->id) pid_Release((IUnknown_ *)o->id);
        free(o->path); free(o);
    }
    return (ULONG)ref;
}
static HRESULT WINAPI pkg_GetIids(IInspectable_ *iface, ULONG *count, GUID **iids)
{ (void)iface; return inspectable_iids(count, iids); }
static HRESULT WINAPI pkg_GetRuntimeClassName(IInspectable_ *iface, HSTRING_ *out)
{ (void)iface; return inspectable_classname(L"Windows.ApplicationModel.Package", out); }
static HRESULT WINAPI pkg_GetTrustLevel(IInspectable_ *iface, TrustLevel_ *out)
{ (void)iface; return inspectable_trust(out); }
static HRESULT WINAPI pkg_get_Id(IPackage_ *iface, IPackageId_ **out)
{
    if (!out) return E_INVALIDARG;
    struct package_obj *o = (struct package_obj *)iface;
    *out = (IPackageId_ *)o->id;
    pid_AddRef((IUnknown_ *)o->id);
    return S_OK;
}
static HRESULT WINAPI pkg_get_InstalledLocation(IPackage_ *iface, void **out)
{
    (void)iface;
    if (out) *out = NULL;
    return E_NOTIMPL;
}
static HRESULT WINAPI pkg_get_IsFramework(IPackage_ *iface, BOOL *out)
{
    (void)iface;
    if (!out) return E_INVALIDARG;
    *out = FALSE;
    return S_OK;
}
static HRESULT WINAPI pkg_get_Dependencies(IPackage_ *iface, void **out)
{
    (void)iface;
    if (out) *out = NULL;
    return E_NOTIMPL;
}

static IPackageVtbl package_vtbl = {
    pkg_QueryInterface, pkg_AddRef, pkg_Release,
    pkg_GetIids, pkg_GetRuntimeClassName, pkg_GetTrustLevel,
    pkg_get_Id, pkg_get_InstalledLocation, pkg_get_IsFramework, pkg_get_Dependencies
};

static ULONG WINAPI st_AddRef(IUnknown_ *iface);
/* ---- Package statics / activation factory ---- */
static HRESULT WINAPI st_QueryInterface(IUnknown_ *iface, const GUID *iid, void **out)
{
    if (!out) return E_POINTER;
    *out = NULL;
    if (IsEqualGUID(iid, &IID_IUnknown_) || IsEqualGUID(iid, &IID_IInspectable_) ||
        IsEqualGUID(iid, &IID_IAgileObject_) || IsEqualGUID(iid, &IID_IPackageStatics_) ||
        IsEqualGUID(iid, &IID_IActivationFactory_)) {
        *out = iface; st_AddRef(iface); return S_OK;
    }
    return E_NOINTERFACE;
}
static ULONG WINAPI st_AddRef(IUnknown_ *iface)
{
    struct statics_obj *o = (struct statics_obj *)iface;
    return (ULONG)InterlockedIncrement(&o->ref);
}
static ULONG WINAPI st_Release(IUnknown_ *iface)
{
    struct statics_obj *o = (struct statics_obj *)iface;
    return (ULONG)InterlockedDecrement(&o->ref);
}
static HRESULT WINAPI st_GetIids(IInspectable_ *iface, ULONG *count, GUID **iids)
{ (void)iface; return inspectable_iids(count, iids); }
static HRESULT WINAPI st_GetRuntimeClassName(IInspectable_ *iface, HSTRING_ *out)
{ (void)iface; return inspectable_classname(L"Windows.ApplicationModel.Package", out); }
static HRESULT WINAPI st_GetTrustLevel(IInspectable_ *iface, TrustLevel_ *out)
{ (void)iface; return inspectable_trust(out); }

static WCHAR *copy_api_string(BOOL use_path, HRESULT *hr)
{
    UINT32 needed = 0;
    LONG rc;
    for (;;) {
        rc = use_path ? GetCurrentPackagePath(&needed, NULL)
                      : GetCurrentPackageFullName(&needed, NULL);
        if (rc == ERROR_SUCCESS) break;
        if (rc == ERROR_INSUFFICIENT_BUFFER) break;
        *hr = HRESULT_FROM_WIN32(rc);
        return NULL;
    }
    if (!needed) { *hr = E_FAIL; return NULL; }
    WCHAR *buf = (WCHAR *)malloc((size_t)needed * sizeof(WCHAR));
    if (!buf) { *hr = E_OUTOFMEMORY; return NULL; }
    rc = use_path ? GetCurrentPackagePath(&needed, buf)
                  : GetCurrentPackageFullName(&needed, buf);
    if (rc != ERROR_SUCCESS) {
        *hr = HRESULT_FROM_WIN32(rc);
        free(buf); return NULL;
    }
    *hr = S_OK;
    return buf;
}

static HRESULT load_package_id(struct package_id_obj **out)
{
    HRESULT hr = S_OK;
    UINT32 id_size = 0, fam_size = 0;
    LONG rc = GetCurrentPackageId(&id_size, NULL);
    if (rc != ERROR_INSUFFICIENT_BUFFER) return HRESULT_FROM_WIN32(rc ? rc : ERROR_INVALID_DATA);
    BYTE *idbuf = (BYTE *)calloc(1, id_size);
    if (!idbuf) return E_OUTOFMEMORY;
    rc = GetCurrentPackageId(&id_size, idbuf);
    if (rc != ERROR_SUCCESS) { free(idbuf); return HRESULT_FROM_WIN32(rc); }
    PACKAGE_ID *pid = (PACKAGE_ID *)idbuf;

    WCHAR *full = copy_api_string(FALSE, &hr);
    if (FAILED(hr)) { free(idbuf); return hr; }
    rc = GetCurrentPackageFamilyName(&fam_size, NULL);
    WCHAR *family = NULL;
    if (rc == ERROR_INSUFFICIENT_BUFFER) {
        family = (WCHAR *)malloc((size_t)fam_size * sizeof(WCHAR));
        if (family) {
            rc = GetCurrentPackageFamilyName(&fam_size, family);
            if (rc != ERROR_SUCCESS) { free(family); family = NULL; }
        }
    }
    struct package_id_obj *o = (struct package_id_obj *)calloc(1, sizeof(*o));
    if (!o) { free(idbuf); free(full); free(family); return E_OUTOFMEMORY; }
    o->lpVtbl = &package_id_vtbl;
    o->ref = 1;
    o->name = dup_w(pid->name);
    o->publisher = dup_w(pid->publisher);
    o->resource = dup_w(pid->resourceId);
    o->publisher_id = dup_w(pid->publisherId);
    o->full = full;
    o->family = family ? family : dup_w(L"");
    o->version = pid->version;
    o->architecture = pid->processorArchitecture;
    free(idbuf);
    if (!o->name || !o->publisher || !o->resource || !o->publisher_id ||
        !o->full || !o->family) {
        pid_Release((IUnknown_ *)o);
        return E_OUTOFMEMORY;
    }
    *out = o;
    return S_OK;
}

static HRESULT WINAPI st_get_Current(IPackageStatics_ *iface, IPackage_ **out)
{
    (void)iface;
    if (!out) return E_INVALIDARG;
    *out = NULL;
    struct package_id_obj *pid = NULL;
    HRESULT hr = load_package_id(&pid);
    if (FAILED(hr)) return hr;
    struct package_obj *pkg = (struct package_obj *)calloc(1, sizeof(*pkg));
    if (!pkg) { pid_Release((IUnknown_ *)pid); return E_OUTOFMEMORY; }
    pkg->lpVtbl = &package_vtbl;
    pkg->ref = 1;
    pkg->id = pid;
    HRESULT phr = S_OK;
    pkg->path = copy_api_string(TRUE, &phr);
    *out = (IPackage_ *)pkg;
    return S_OK;
}
static HRESULT WINAPI st_ActivateInstance(IActivationFactory_ *iface, IInspectable_ **out)
{
    (void)iface;
    if (out) *out = NULL;
    return E_NOTIMPL;
}

static IPackageStaticsVtbl statics_vtbl = {
    st_QueryInterface, st_AddRef, st_Release,
    st_GetIids, st_GetRuntimeClassName, st_GetTrustLevel,
    st_get_Current
};
static struct statics_obj g_statics = { &statics_vtbl, 1 };

/* ---- Windows.Management.Deployment.PackageManager (minimal, logging) ---- */
typedef struct { void *lpVtbl; } IUri_;

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(IUnknown_*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(IUnknown_*);
    ULONG (STDMETHODCALLTYPE *Release)(IUnknown_*);
    HRESULT (STDMETHODCALLTYPE *GetIids)(IInspectable_*, ULONG*, GUID**);
    HRESULT (STDMETHODCALLTYPE *GetRuntimeClassName)(IInspectable_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetTrustLevel)(IInspectable_*, TrustLevel_*);
    HRESULT (STDMETHODCALLTYPE *AddPackageAsync)(void*, void*, void*, int, void**);
    HRESULT (STDMETHODCALLTYPE *UpdatePackageAsync)(void*, void*, void*, int, void**);
    HRESULT (STDMETHODCALLTYPE *RemovePackageAsync)(void*, HSTRING_, void**);
    HRESULT (STDMETHODCALLTYPE *StagePackageAsync)(void*, void*, void*, void**);
    HRESULT (STDMETHODCALLTYPE *RegisterPackageAsync)(void*, void*, void*, int, void**);
    HRESULT (STDMETHODCALLTYPE *FindPackages)(void*, void**);
    HRESULT (STDMETHODCALLTYPE *FindPackagesByUserSecurityId)(void*, HSTRING_, void**);
    HRESULT (STDMETHODCALLTYPE *FindPackagesByNamePublisher)(void*, HSTRING_, HSTRING_, void**);
    HRESULT (STDMETHODCALLTYPE *FindPackagesByUserSecurityIdNamePublisher)(void*, HSTRING_, HSTRING_, HSTRING_, void**);
    HRESULT (STDMETHODCALLTYPE *FindUsers)(void*, HSTRING_, void**);
    HRESULT (STDMETHODCALLTYPE *SetPackageState)(void*, HSTRING_, int);
    HRESULT (STDMETHODCALLTYPE *FindPackageByPackageFullName)(void*, HSTRING_, void**);
    HRESULT (STDMETHODCALLTYPE *CleanupPackageForUserAsync)(void*, HSTRING_, HSTRING_, void**);
    HRESULT (STDMETHODCALLTYPE *FindPackagesByPackageFamilyName)(void*, HSTRING_, void**);
    HRESULT (STDMETHODCALLTYPE *FindPackagesByUserSecurityIdPackageFamilyName)(void*, HSTRING_, HSTRING_, void**);
    HRESULT (STDMETHODCALLTYPE *FindPackageByUserSecurityIdPackageFullName)(void*, HSTRING_, HSTRING_, void**);
} IPackageManagerVtbl_;

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(IUnknown_*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(IUnknown_*);
    ULONG (STDMETHODCALLTYPE *Release)(IUnknown_*);
    HRESULT (STDMETHODCALLTYPE *GetIids)(IInspectable_*, ULONG*, GUID**);
    HRESULT (STDMETHODCALLTYPE *GetRuntimeClassName)(IInspectable_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetTrustLevel)(IInspectable_*, TrustLevel_*);
    HRESULT (STDMETHODCALLTYPE *RemovePackageWithOptionsAsync)(void*, HSTRING_, int, void**);
    HRESULT (STDMETHODCALLTYPE *StagePackageWithOptionsAsync)(void*, void*, void*, int, void**);
    HRESULT (STDMETHODCALLTYPE *RegisterPackageByFullNameAsync)(void*, HSTRING_, void*, int, void**);
    HRESULT (STDMETHODCALLTYPE *FindPackagesWithPackageTypes)(void*, int, void**);
    HRESULT (STDMETHODCALLTYPE *FindPackagesByUserSecurityIdWithPackageTypes)(void*, HSTRING_, int, void**);
    HRESULT (STDMETHODCALLTYPE *FindPackagesByNamePublisherWithPackageTypes)(void*, HSTRING_, HSTRING_, int, void**);
    HRESULT (STDMETHODCALLTYPE *FindPackagesByUserSecurityIdNamePublisherWithPackageTypes)(void*, HSTRING_, HSTRING_, HSTRING_, int, void**);
    HRESULT (STDMETHODCALLTYPE *FindPackagesByPackageFamilyNameWithPackageTypes)(void*, HSTRING_, int, void**);
    HRESULT (STDMETHODCALLTYPE *FindPackagesByUserSecurityIdPackageFamilyNameWithPackageTypes)(void*, HSTRING_, HSTRING_, int, void**);
    HRESULT (STDMETHODCALLTYPE *StageUserDataAsync)(void*, HSTRING_, void**);
} IPackageManager2Vtbl_;

struct pm_obj { IPackageManagerVtbl_ *lpVtbl; IPackageManager2Vtbl_ *lpVtbl2; LONG ref; };
struct pm_factory_obj { IActivationFactoryVtbl *lpVtbl; LONG ref; };

static void log_uri(const char *label, void *uri)
{
    if (!uri) { wam_log("%s=(null)", label); return; }
    IUri_ *u = (IUri_ *)uri;
    void **vtbl = (void **)u->lpVtbl;
    typedef HRESULT (STDMETHODCALLTYPE *get_abs_fn)(void *, HSTRING_ *);
    get_abs_fn fn = (get_abs_fn)vtbl[6]; /* IUriRuntimeClass::get_AbsoluteUri */
    HSTRING_ h = NULL;
    if (fn && SUCCEEDED(fn(uri, &h))) { wam_log_w(label, h); if (pWindowsDeleteString && h) pWindowsDeleteString(h); }
    else wam_log("%s=(uri)", label);
}

static HRESULT WINAPI pm_QueryInterface(IUnknown_ *iface, const GUID *iid, void **out);
static ULONG WINAPI pm_AddRef(IUnknown_ *iface);
static ULONG WINAPI pm_Release(IUnknown_ *iface);
static HRESULT WINAPI pm_GetIids(IInspectable_ *iface, ULONG *c, GUID **g) { (void)iface; wam_log("PM GetIids"); return inspectable_iids(c, g); }
static HRESULT WINAPI pm_GetRuntimeClassName(IInspectable_ *iface, HSTRING_ *out) { (void)iface; wam_log("PM GetRuntimeClassName"); return inspectable_classname(L"Windows.Management.Deployment.PackageManager", out); }
static HRESULT WINAPI pm_GetTrustLevel(IInspectable_ *iface, TrustLevel_ *out) { (void)iface; wam_log("PM GetTrustLevel"); return inspectable_trust(out); }
static HRESULT WINAPI pm_AddPackageAsync(void *iface, void *uri, void *deps, int options, void **op)
{ (void)iface; (void)deps; (void)op; wam_log("PM AddPackageAsync options=%d", options); log_uri("  uri", uri); if (op) *op = NULL; return E_NOTIMPL; }
static HRESULT WINAPI pm_AddPackageAsync2(void *iface, void *uri, void *deps, void *deps2, int options, void **op)
{ (void)iface; (void)deps; (void)deps2; (void)op; wam_log("PM AddPackageAsync2 options=%d", options); log_uri("  uri", uri); if (op) *op = NULL; return E_NOTIMPL; }
static HRESULT WINAPI pm_UpdatePackageAsync(void *iface, void *uri, void *deps, int options, void **op)
{ (void)iface; (void)deps; (void)op; wam_log("PM UpdatePackageAsync options=%d", options); log_uri("  uri", uri); if (op) *op = NULL; return E_NOTIMPL; }
static HRESULT WINAPI pm_RemovePackageAsync(void *iface, HSTRING_ name, void **op)
{ (void)iface; (void)op; wam_log("PM RemovePackageAsync"); wam_log_w("  name", name); if (op) *op = NULL; return E_NOTIMPL; }
static HRESULT WINAPI pm_StagePackageAsync(void *iface, void *uri, void *deps, void **op)
{ (void)iface; (void)deps; (void)op; wam_log("PM StagePackageAsync"); log_uri("  uri", uri); if (op) *op = NULL; return E_NOTIMPL; }
typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(void*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(void*);
    ULONG (STDMETHODCALLTYPE *Release)(void*);
    HRESULT (STDMETHODCALLTYPE *GetIids)(void*, ULONG*, GUID**);
    HRESULT (STDMETHODCALLTYPE *GetRuntimeClassName)(void*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetTrustLevel)(void*, TrustLevel_*);
    HRESULT (STDMETHODCALLTYPE *put_Progress)(void*, void*);
    HRESULT (STDMETHODCALLTYPE *get_Progress)(void*, void**);
    HRESULT (STDMETHODCALLTYPE *put_Completed)(void*, void*);
    HRESULT (STDMETHODCALLTYPE *get_Completed)(void*, void**);
    HRESULT (STDMETHODCALLTYPE *GetResults)(void*, void**);
} dummy_async_op_vtbl;

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(void*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(void*);
    ULONG (STDMETHODCALLTYPE *Release)(void*);
    HRESULT (STDMETHODCALLTYPE *GetIids)(void*, ULONG*, GUID**);
    HRESULT (STDMETHODCALLTYPE *GetRuntimeClassName)(void*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetTrustLevel)(void*, TrustLevel_*);
    HRESULT (STDMETHODCALLTYPE *get_Id)(void*, UINT32*);
    HRESULT (STDMETHODCALLTYPE *get_Status)(void*, int*);
    HRESULT (STDMETHODCALLTYPE *get_ErrorCode)(void*, HRESULT*);
    HRESULT (STDMETHODCALLTYPE *Cancel)(void*);
    HRESULT (STDMETHODCALLTYPE *Close)(void*);
} dummy_async_info_vtbl;

struct dummy_async_obj { dummy_async_op_vtbl *lpVtbl; LONG ref; };
struct dummy_async_info_obj { dummy_async_info_vtbl *lpVtbl; LONG ref; };

static const GUID IID_IAsyncInfo_ = {0x00000036,0x0000,0x0000,{0xc0,0x00,0x00,0x00,0x00,0x00,0x00,0x46}};
static const GUID IID_IAsyncOperationGeneric_ = {0xcdb5efb3,0x8a09,0x5098,{0x9b,0x0c,0x87,0x1c,0xc4,0x8c,0xd2,0x12}};

static ULONG WINAPI da_AddRef(void *iface) { return (ULONG)InterlockedIncrement(&((struct dummy_async_obj*)iface)->ref); }
static ULONG WINAPI da_Release(void *iface) { struct dummy_async_obj *o=(struct dummy_async_obj*)iface; LONG r=InterlockedDecrement(&o->ref); if(!r) free(o); return (ULONG)r; }
static HRESULT WINAPI da_GetIids(void *i, ULONG *c, GUID **g) { (void)i; return inspectable_iids(c,g); }
static HRESULT WINAPI da_GetRuntimeClassName(void *i, HSTRING_ *o) { (void)i; return inspectable_classname(L"Windows.Foundation.IAsyncOperation`1", o); }
static HRESULT WINAPI da_GetTrustLevel(void *i, TrustLevel_ *o) { (void)i; return inspectable_trust(o); }
static HRESULT WINAPI da_put_Progress(void *i, void *h) { (void)i; (void)h; wam_log("Async put_Progress"); return S_OK; }
static HRESULT WINAPI da_get_Progress(void *i, void **o) { (void)i; if (o) *o = NULL; return S_OK; }
static HRESULT WINAPI da_put_Completed(void *i, void *h)
{
    (void)i;
    wam_log("Async put_Completed handler=%p", h);
    if (h) {
        void *ev = NULL;
        memcpy(&ev, (char *)h + 0x10, sizeof(ev));
        wam_log("Async handler event=%p", ev);
        if (ev) SetEvent((HANDLE)ev);
    }
    return S_OK;
}
static HRESULT WINAPI da_get_Completed(void *i, void **o) { (void)i; if (o) *o = NULL; return S_OK; }
static HRESULT WINAPI da_GetResults(void *i, void **o) { (void)i; if (o) *o = NULL; wam_log("Async GetResults"); return S_OK; }
static ULONG WINAPI dai_AddRef(void *iface) { return (ULONG)InterlockedIncrement(&((struct dummy_async_info_obj*)iface)->ref); }
static ULONG WINAPI dai_Release(void *iface) { struct dummy_async_info_obj *o=(struct dummy_async_info_obj*)iface; LONG r=InterlockedDecrement(&o->ref); if(!r) free(o); return (ULONG)r; }
static HRESULT WINAPI dai_QI(void *iface, const GUID *iid, void **out)
{
    if (!out) return E_POINTER;
    *out = NULL;
    if (IsEqualGUID(iid, &IID_IUnknown_) || IsEqualGUID(iid, &IID_IInspectable_) || IsEqualGUID(iid, &IID_IAsyncInfo_)) {
        *out = iface; dai_AddRef(iface); return S_OK;
    }
    return E_NOINTERFACE;
}
static HRESULT WINAPI dai_GetIids(void *i, ULONG *c, GUID **g) { (void)i; return inspectable_iids(c,g); }
static HRESULT WINAPI dai_GetRuntimeClassName(void *i, HSTRING_ *o) { (void)i; return inspectable_classname(L"Windows.Foundation.IAsyncInfo", o); }
static HRESULT WINAPI dai_GetTrustLevel(void *i, TrustLevel_ *o) { (void)i; return inspectable_trust(o); }
static HRESULT WINAPI dai_get_Id(void *i, UINT32 *o) { (void)i; if (o) *o = 1; return S_OK; }
static HRESULT WINAPI dai_get_Status(void *i, int *o) { (void)i; if (o) *o = 1; return S_OK; }
static HRESULT WINAPI dai_get_ErrorCode(void *i, HRESULT *o) { (void)i; if (o) *o = S_OK; return S_OK; }
static HRESULT WINAPI dai_Cancel(void *i) { (void)i; wam_log("Async Cancel"); return S_OK; }
static HRESULT WINAPI dai_Close(void *i) { (void)i; wam_log("Async Close"); return S_OK; }
static dummy_async_info_vtbl dai_vtbl = {
    dai_QI, dai_AddRef, dai_Release, dai_GetIids, dai_GetRuntimeClassName, dai_GetTrustLevel,
    dai_get_Id, dai_get_Status, dai_get_ErrorCode, dai_Cancel, dai_Close
};

static HRESULT WINAPI da_QI(void *iface, const GUID *iid, void **out)
{
    if (!out) return E_POINTER;
    *out = NULL;
    wam_log("Async QI %08lx-%04x-%04x-%02x%02x-%02x%02x%02x%02x%02x%02x", iid->Data1, iid->Data2, iid->Data3,
            iid->Data4[0], iid->Data4[1], iid->Data4[2], iid->Data4[3], iid->Data4[4], iid->Data4[5], iid->Data4[6], iid->Data4[7]);
    if (IsEqualGUID(iid, &IID_IAsyncInfo_)) {
        struct dummy_async_info_obj *info = (struct dummy_async_info_obj *)calloc(1, sizeof(*info));
        if (!info) return E_OUTOFMEMORY;
        info->lpVtbl = &dai_vtbl; info->ref = 1;
        *out = info;
        return S_OK;
    }
    if (IsEqualGUID(iid, &IID_IUnknown_) || IsEqualGUID(iid, &IID_IInspectable_) ||
        IsEqualGUID(iid, &IID_IAsyncOperationGeneric_)) {
        *out = iface; da_AddRef(iface); return S_OK;
    }
    *out = iface; da_AddRef(iface); return S_OK;
}
static dummy_async_op_vtbl da_vtbl = {
    da_QI, da_AddRef, da_Release, da_GetIids, da_GetRuntimeClassName, da_GetTrustLevel,
    da_put_Progress, da_get_Progress, da_put_Completed, da_get_Completed, da_GetResults
};

static void *dummy_async_create(void)
{
    struct dummy_async_obj *o=(struct dummy_async_obj*)calloc(1,sizeof(*o));
    if (!o) return NULL;
    o->lpVtbl=&da_vtbl; o->ref=1;
    return o;
}

static HRESULT WINAPI pm_RegisterPackageAsync(void *iface, void *uri, void *deps, int options, void **op)
{
    (void)iface; (void)deps;
    wam_log("PM RegisterPackageAsync options=%d ret=%p", options, __builtin_return_address(0));
    log_uri("  uri", uri);
    if (op) *op = dummy_async_create();
    return op ? S_OK : E_POINTER;
}
static HRESULT WINAPI pm_FindPackages(void *iface, void **out)
{ (void)iface; if (out) *out = NULL; wam_log("PM FindPackages"); return E_NOTIMPL; }
static HRESULT WINAPI pm_FindPackagesByUserSecurityId(void *iface, HSTRING_ sid, void **out)
{ (void)iface; if (out) *out = NULL; wam_log("PM FindPackagesByUserSecurityId"); wam_log_w("  sid", sid); return E_NOTIMPL; }
static HRESULT WINAPI pm_FindPackagesByNamePublisher(void *iface, HSTRING_ n, HSTRING_ pub, void **out)
{ (void)iface; if (out) *out = NULL; wam_log("PM FindPackagesByNamePublisher"); wam_log_w("  name", n); wam_log_w("  pub", pub); return E_NOTIMPL; }
static HRESULT WINAPI pm_FindPackagesByUserSecurityIdNamePublisher(void *iface, HSTRING_ sid, HSTRING_ n, HSTRING_ pub, void **out)
{ (void)iface; (void)sid; (void)n; (void)pub; if (out) *out = NULL; wam_log("PM FindPackagesByUserSecurityIdNamePublisher"); return E_NOTIMPL; }
static HRESULT WINAPI pm_FindUsers(void *iface, HSTRING_ n, void **out)
{ (void)iface; if (out) *out = NULL; wam_log("PM FindUsers"); wam_log_w("  name", n); return E_NOTIMPL; }
static HRESULT WINAPI pm_SetPackageState(void *iface, HSTRING_ n, int state)
{ (void)iface; wam_log("PM SetPackageState state=%d", state); wam_log_w("  name", n); return E_NOTIMPL; }
static HRESULT WINAPI pm_FindPackageByPackageFullName(void *iface, HSTRING_ n, void **out)
{ (void)iface; if (out) *out = NULL; wam_log("PM FindPackageByPackageFullName"); wam_log_w("  name", n); return E_NOTIMPL; }
static HRESULT WINAPI pm_CleanupPackageForUserAsync(void *iface, HSTRING_ n, HSTRING_ sid, void **op)
{ (void)iface; (void)op; wam_log("PM CleanupPackageForUserAsync"); wam_log_w("  name", n); wam_log_w("  sid", sid); return E_NOTIMPL; }
static HRESULT WINAPI pm_FindPackagesByPackageFamilyName(void *iface, HSTRING_ f, void **out)
{ (void)iface; if (out) *out = NULL; wam_log("PM FindPackagesByPackageFamilyName"); wam_log_w("  family", f); return E_NOTIMPL; }
static HRESULT WINAPI pm_FindPackagesByUserSecurityIdPackageFamilyName(void *iface, HSTRING_ sid, HSTRING_ f, void **out)
{ (void)iface; (void)sid; (void)f; if (out) *out = NULL; wam_log("PM FindPackagesByUserSecurityIdPackageFamilyName"); return E_NOTIMPL; }
static HRESULT WINAPI pm_FindPackageByUserSecurityIdPackageFullName(void *iface, HSTRING_ sid, HSTRING_ n, void **out)
{
    (void)iface; (void)sid;
    if (out) *out = NULL;
    wam_log("PM FindPackageByUserSecurityIdPackageFullName ret=%p", __builtin_return_address(0));
    wam_log_w("  name", n);
    return HRESULT_FROM_WIN32(ERROR_NOT_FOUND);
}

static IPackageManagerVtbl_ pm_vtbl = {
    pm_QueryInterface, pm_AddRef, pm_Release, pm_GetIids, pm_GetRuntimeClassName, pm_GetTrustLevel,
    pm_AddPackageAsync, pm_UpdatePackageAsync, pm_RemovePackageAsync,
    pm_StagePackageAsync, pm_RegisterPackageAsync, pm_FindPackages, pm_FindPackagesByUserSecurityId,
    pm_FindPackagesByNamePublisher, pm_FindPackagesByUserSecurityIdNamePublisher, pm_FindUsers,
    pm_SetPackageState, pm_FindPackageByPackageFullName, pm_CleanupPackageForUserAsync,
    pm_FindPackagesByPackageFamilyName, pm_FindPackagesByUserSecurityIdPackageFamilyName,
    pm_FindPackageByUserSecurityIdPackageFullName
};

static HRESULT WINAPI pm2_QueryInterface(IUnknown_ *iface, const GUID *iid, void **out) { return pm_QueryInterface(iface, iid, out); }
static ULONG WINAPI pm2_AddRef(IUnknown_ *iface) { return pm_AddRef(iface); }
static ULONG WINAPI pm2_Release(IUnknown_ *iface) { return pm_Release(iface); }
static HRESULT WINAPI pm2_GetIids(IInspectable_ *iface, ULONG *c, GUID **g) { return pm_GetIids(iface, c, g); }
static HRESULT WINAPI pm2_GetRuntimeClassName(IInspectable_ *iface, HSTRING_ *out) { return pm_GetRuntimeClassName(iface, out); }
static HRESULT WINAPI pm2_GetTrustLevel(IInspectable_ *iface, TrustLevel_ *out) { return pm_GetTrustLevel(iface, out); }
static HRESULT WINAPI pm2_RemovePackageWithOptionsAsync(void *iface, HSTRING_ n, int options, void **op)
{ (void)iface; (void)op; wam_log("PM2 RemovePackageWithOptionsAsync options=%d", options); wam_log_w("  name", n); return E_NOTIMPL; }
static HRESULT WINAPI pm2_StagePackageWithOptionsAsync(void *iface, void *uri, void *deps, int options, void **op)
{ (void)iface; (void)deps; (void)op; (void)options; wam_log("PM2 StagePackageWithOptionsAsync"); log_uri("  uri", uri); return E_NOTIMPL; }
static HRESULT WINAPI pm2_RegisterPackageByFullNameAsync(void *iface, HSTRING_ n, void *deps, int options, void **op)
{ (void)iface; (void)deps; (void)op; wam_log("PM2 RegisterPackageByFullNameAsync options=%d", options); wam_log_w("  name", n); return E_NOTIMPL; }
static HRESULT WINAPI pm2_FindPackagesWithPackageTypes(void *iface, int types, void **out)
{ (void)iface; if (out) *out = NULL; wam_log("PM2 FindPackagesWithPackageTypes types=%d", types); return E_NOTIMPL; }
static HRESULT WINAPI pm2_FindPackagesByUserSecurityIdWithPackageTypes(void *iface, HSTRING_ sid, int types, void **out)
{ (void)iface; (void)sid; (void)types; if (out) *out = NULL; wam_log("PM2 FindPackagesByUserSecurityIdWithPackageTypes"); return E_NOTIMPL; }
static HRESULT WINAPI pm2_FindPackagesByNamePublisherWithPackageTypes(void *iface, HSTRING_ n, HSTRING_ pub, int types, void **out)
{ (void)iface; (void)n; (void)pub; (void)types; if (out) *out = NULL; wam_log("PM2 FindPackagesByNamePublisherWithPackageTypes"); return E_NOTIMPL; }
static HRESULT WINAPI pm2_FindPackagesByUserSecurityIdNamePublisherWithPackageTypes(void *iface, HSTRING_ sid, HSTRING_ n, HSTRING_ pub, int types, void **out)
{ (void)iface; (void)sid; (void)n; (void)pub; (void)types; if (out) *out = NULL; wam_log("PM2 FindPackagesByUserSecurityIdNamePublisherWithPackageTypes"); return E_NOTIMPL; }
static HRESULT WINAPI pm2_FindPackagesByPackageFamilyNameWithPackageTypes(void *iface, HSTRING_ f, int types, void **out)
{ (void)iface; (void)f; (void)types; if (out) *out = NULL; wam_log("PM2 FindPackagesByPackageFamilyNameWithPackageTypes"); return E_NOTIMPL; }
static HRESULT WINAPI pm2_FindPackagesByUserSecurityIdPackageFamilyNameWithPackageTypes(void *iface, HSTRING_ sid, HSTRING_ f, int types, void **out)
{ (void)iface; (void)sid; (void)f; (void)types; if (out) *out = NULL; wam_log("PM2 FindPackagesByUserSecurityIdPackageFamilyNameWithPackageTypes"); return E_NOTIMPL; }
static HRESULT WINAPI pm2_StageUserDataAsync(void *iface, HSTRING_ n, void **op)
{ (void)iface; (void)op; wam_log("PM2 StageUserDataAsync"); wam_log_w("  name", n); return E_NOTIMPL; }

static IPackageManager2Vtbl_ pm2_vtbl = {
    pm2_QueryInterface, pm2_AddRef, pm2_Release, pm2_GetIids, pm2_GetRuntimeClassName, pm2_GetTrustLevel,
    pm2_RemovePackageWithOptionsAsync, pm2_StagePackageWithOptionsAsync, pm2_RegisterPackageByFullNameAsync,
    pm2_FindPackagesWithPackageTypes, pm2_FindPackagesByUserSecurityIdWithPackageTypes,
    pm2_FindPackagesByNamePublisherWithPackageTypes, pm2_FindPackagesByUserSecurityIdNamePublisherWithPackageTypes,
    pm2_FindPackagesByPackageFamilyNameWithPackageTypes, pm2_FindPackagesByUserSecurityIdPackageFamilyNameWithPackageTypes,
    pm2_StageUserDataAsync
};

static HRESULT WINAPI pm_QueryInterface(IUnknown_ *iface, const GUID *iid, void **out)
{
    if (!out) return E_POINTER;
    *out = NULL;
    wam_log("PM QI %08lx-%04x-%04x-%02x%02x-%02x%02x%02x%02x%02x%02x",
            iid->Data1, iid->Data2, iid->Data3,
            iid->Data4[0], iid->Data4[1], iid->Data4[2], iid->Data4[3],
            iid->Data4[4], iid->Data4[5], iid->Data4[6], iid->Data4[7]);
    if (IsEqualGUID(iid, &IID_IUnknown_) || IsEqualGUID(iid, &IID_IInspectable_) ||
        IsEqualGUID(iid, &IID_IAgileObject_) || IsEqualGUID(iid, &IID_IActivationFactory_)) {
        *out = iface; pm_AddRef(iface); return S_OK;
    }
    if (IsEqualGUID(iid, &IID_IPackageManager_)) { *out = iface; pm_AddRef(iface); return S_OK; }
    if (IsEqualGUID(iid, &IID_IPackageManager2_)) {
        struct pm_obj *o = (struct pm_obj *)iface;
        *out = &o->lpVtbl2; pm_AddRef(iface); return S_OK;
    }
    wam_log("PM QI unknown iid");
    return E_NOINTERFACE;
}
static ULONG WINAPI pm_AddRef(IUnknown_ *iface)
{
    struct pm_obj *o = (struct pm_obj *)iface;
    return (ULONG)InterlockedIncrement(&o->ref);
}
static ULONG WINAPI pm_Release(IUnknown_ *iface)
{
    struct pm_obj *o = (struct pm_obj *)iface;
    LONG r = InterlockedDecrement(&o->ref);
    if (!r) free(o);
    return (ULONG)r;
}

static HRESULT WINAPI pmf_QueryInterface(IUnknown_ *iface, const GUID *iid, void **out)
{
    if (!out) return E_POINTER;
    *out = NULL;
    if (IsEqualGUID(iid, &IID_IUnknown_) || IsEqualGUID(iid, &IID_IInspectable_) ||
        IsEqualGUID(iid, &IID_IAgileObject_) || IsEqualGUID(iid, &IID_IActivationFactory_)) {
        *out = iface; return S_OK;
    }
    return E_NOINTERFACE;
}
static ULONG WINAPI pmf_AddRef(IUnknown_ *iface) { (void)iface; return 2; }
static ULONG WINAPI pmf_Release(IUnknown_ *iface) { (void)iface; return 1; }
static HRESULT WINAPI pmf_GetIids(IInspectable_ *iface, ULONG *c, GUID **g) { (void)iface; return inspectable_iids(c, g); }
static HRESULT WINAPI pmf_GetRuntimeClassName(IInspectable_ *iface, HSTRING_ *out) { (void)iface; return inspectable_classname(L"Windows.Management.Deployment.PackageManager", out); }
static HRESULT WINAPI pmf_GetTrustLevel(IInspectable_ *iface, TrustLevel_ *out) { (void)iface; return inspectable_trust(out); }
static HRESULT WINAPI pmf_ActivateInstance(IActivationFactory_ *iface, IInspectable_ **out)
{
    (void)iface;
    wam_log("PM ActivateInstance");
    if (!out) return E_POINTER;
    struct pm_obj *o = (struct pm_obj *)calloc(1, sizeof(*o));
    if (!o) { *out = NULL; return E_OUTOFMEMORY; }
    o->lpVtbl = &pm_vtbl;
    o->lpVtbl2 = &pm2_vtbl;
    o->ref = 1;
    *out = (IInspectable_ *)o;
    return S_OK;
}
static IActivationFactoryVtbl pmf_vtbl = {
    (HRESULT (STDMETHODCALLTYPE *)(IUnknown_*, const GUID*, void**))pmf_QueryInterface,
    (ULONG (STDMETHODCALLTYPE *)(IUnknown_*))pmf_AddRef,
    (ULONG (STDMETHODCALLTYPE *)(IUnknown_*))pmf_Release,
    (HRESULT (STDMETHODCALLTYPE *)(IInspectable_*, ULONG*, GUID**))pmf_GetIids,
    (HRESULT (STDMETHODCALLTYPE *)(IInspectable_*, HSTRING_*))pmf_GetRuntimeClassName,
    (HRESULT (STDMETHODCALLTYPE *)(IInspectable_*, TrustLevel_*))pmf_GetTrustLevel,
    (HRESULT (STDMETHODCALLTYPE *)(IActivationFactory_*, IInspectable_**))pmf_ActivateInstance
};
static struct pm_factory_obj g_pm_factory = { &pmf_vtbl, 1 };


/* ---- Minimal AppxPackaging AppxFactory / IAppxManifestReader ----
 * Wine does not ship appxpackaging.dll. wdapp.exe only needs the generated
 * manifest's package identity and application AUMIDs, so parse those directly
 * from the IStream it passes to IAppxFactory::CreateManifestReader. */
static const GUID CLSID_AppxFactory_ = {0x5842a140,0xff9f,0x4166,{0x8f,0x5c,0x62,0xf5,0xb7,0xb0,0xc7,0x81}};
static const GUID IID_IAppxFactory_ = {0xbeb94909,0xe451,0x438b,{0xb5,0xa7,0xd7,0x9e,0x76,0x7b,0x75,0xd8}};
static const GUID IID_IClassFactory_ = {0x00000001,0x0000,0x0000,{0xc0,0x00,0x00,0x00,0x00,0x00,0x00,0x46}};

typedef struct { void *lpVtbl; } IAppxFactory_;
typedef struct { void *lpVtbl; } IAppxManifestReader_;
typedef struct { void *lpVtbl; } IAppxManifestPackageId_;
typedef struct { void *lpVtbl; } IAppxManifestApplicationsEnumerator_;
typedef struct { void *lpVtbl; } IAppxManifestApplication_;
typedef struct { void *lpVtbl; } IClassFactory_;

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(void*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(void*);
    ULONG (STDMETHODCALLTYPE *Release)(void*);
    HRESULT (STDMETHODCALLTYPE *Read)(void*, void*, ULONG, ULONG*);
    HRESULT (STDMETHODCALLTYPE *Write)(void*, const void*, ULONG, ULONG*);
    HRESULT (STDMETHODCALLTYPE *Seek)(void*, LARGE_INTEGER, DWORD, ULARGE_INTEGER*);
} IStreamVtbl_;

static WCHAR *appx_dup_w(const WCHAR *s)
{
    if (!s) s = L"";
    size_t n = wcslen(s) + 1;
    WCHAR *p = (WCHAR *)malloc(n * sizeof(WCHAR));
    if (p) memcpy(p, s, n * sizeof(WCHAR));
    return p;
}

static WCHAR *appx_co_dup_w(const WCHAR *s)
{
    if (!s) s = L"";
    size_t bytes = (wcslen(s) + 1) * sizeof(WCHAR);
    WCHAR *p = (WCHAR *)CoTaskMemAlloc(bytes);
    if (p) memcpy(p, s, bytes);
    return p;
}

static BOOL appx_publisher_id(const WCHAR *publisher, WCHAR out[14])
{
    static const WCHAR alphabet[] = L"0123456789abcdefghjkmnpqrstvwxyz";
    BCRYPT_ALG_HANDLE alg = NULL;
    BCRYPT_HASH_HANDLE hash = NULL;
    PUCHAR object = NULL;
    BYTE digest[32];
    BOOL ok = FALSE;
    DWORD obj_len = 0, got = 0;
    if (BCryptOpenAlgorithmProvider(&alg, BCRYPT_SHA256_ALGORITHM, NULL, 0) < 0) return FALSE;
    if (BCryptGetProperty(alg, BCRYPT_OBJECT_LENGTH, (PUCHAR)&obj_len, sizeof(obj_len), &got, 0) >= 0 && obj_len)
        object = (PUCHAR)HeapAlloc(GetProcessHeap(), 0, obj_len);
    if (BCryptCreateHash(alg, &hash, object, obj_len, NULL, 0, 0) >= 0) {
        ULONG bytes = (ULONG)(wcslen(publisher) * sizeof(WCHAR));
        if (BCryptHashData(hash, (PUCHAR)publisher, bytes, 0) >= 0 &&
            BCryptFinishHash(hash, digest, sizeof(digest), 0) >= 0) {
            for (unsigned i = 0; i < 13; i++) {
                unsigned value = 0;
                for (unsigned j = 0; j < 5; j++) {
                    unsigned bit = i * 5 + j;
                    value = (value << 1) | (bit < 64 ? ((digest[bit / 8] >> (7 - bit % 8)) & 1) : 0);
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

static const WCHAR *appx_arch_name(const WCHAR *arch)
{
    if (!arch || !*arch || !_wcsicmp(arch, L"x64") || !_wcsicmp(arch, L"amd64")) return L"x64";
    if (!_wcsicmp(arch, L"x86")) return L"x86";
    if (!_wcsicmp(arch, L"arm")) return L"arm";
    if (!_wcsicmp(arch, L"arm64")) return L"arm64";
    if (!_wcsicmp(arch, L"neutral")) return L"neutral";
    return L"x64";
}

static BOOL appx_tag_attr(const WCHAR *tag, size_t tag_len, const WCHAR *wanted, WCHAR *out, size_t out_chars)
{
    const WCHAR *p = tag, *end = tag + tag_len;
    if (!out_chars) return FALSE;
    out[0] = 0;
    while (p < end) {
        while (p < end && (*p == L' ' || *p == L'\t' || *p == L'\r' || *p == L'\n')) p++;
        if (p >= end || *p == L'/' || *p == L'>') break;
        const WCHAR *ns = p;
        while (p < end && !(*p == L' ' || *p == L'\t' || *p == L'\r' || *p == L'\n' || *p == L'=' || *p == L'/' || *p == L'>')) p++;
        const WCHAR *ne = p;
        while (p < end && (*p == L' ' || *p == L'\t' || *p == L'\r' || *p == L'\n')) p++;
        if (p >= end || *p != L'=') continue;
        p++;
        while (p < end && (*p == L' ' || *p == L'\t' || *p == L'\r' || *p == L'\n')) p++;
        if (p >= end || (*p != L'"' && *p != L'\'')) break;
        WCHAR quote = *p++;
        const WCHAR *vs = p;
        while (p < end && *p != quote) p++;
        const WCHAR *ve = p;
        if (p < end) p++;
        size_t nl = (size_t)(ne - ns), wl = wcslen(wanted);
        BOOL match = nl == wl;
        for (size_t i = 0; match && i < nl; i++) {
            WCHAR a = ns[i], b = wanted[i];
            if (a >= L'A' && a <= L'Z') a += 32;
            if (b >= L'A' && b <= L'Z') b += 32;
            if (a != b) match = FALSE;
        }
        if (match) {
            size_t vl = (size_t)(ve - vs), copy = vl < out_chars - 1 ? vl : out_chars - 1;
            memcpy(out, vs, copy * sizeof(WCHAR));
            out[copy] = 0;
            return TRUE;
        }
    }
    return FALSE;
}

static WCHAR *appx_read_stream(void *stream, size_t *out_chars)
{
    if (!stream || !((void **)stream)[0]) return NULL;
    IStreamVtbl_ *vt = (IStreamVtbl_ *)((void **)stream)[0];
    LARGE_INTEGER zero; zero.QuadPart = 0;
    if (vt->Seek) vt->Seek(stream, zero, 0, NULL);
    size_t cap = 4096, len = 0;
    char *raw = (char *)malloc(cap);
    if (!raw) return NULL;
    for (;;) {
        if (len + 4096 + 1 > cap) {
            size_t ncap = cap * 2;
            char *grown = (char *)realloc(raw, ncap);
            if (!grown) { free(raw); return NULL; }
            raw = grown; cap = ncap;
        }
        ULONG got = 0;
        HRESULT hr = vt->Read ? vt->Read(stream, raw + len, 4096, &got) : E_FAIL;
        if (FAILED(hr) || !got) break;
        len += got;
        if (len > 1024 * 1024) break;
    }
    raw[len] = 0;
    WCHAR *wide = NULL;
    if (len >= 2 && (unsigned char)raw[0] == 0xff && (unsigned char)raw[1] == 0xfe) {
        size_t chars = (len - 2) / 2;
        wide = (WCHAR *)malloc((chars + 1) * sizeof(WCHAR));
        if (wide) { memcpy(wide, raw + 2, chars * sizeof(WCHAR)); wide[chars] = 0; *out_chars = chars; }
    } else {
        size_t start = (len >= 3 && (unsigned char)raw[0] == 0xef && (unsigned char)raw[1] == 0xbb && (unsigned char)raw[2] == 0xbf) ? 3 : 0;
        int need = MultiByteToWideChar(CP_UTF8, 0, raw + start, (int)(len - start), NULL, 0);
        if (need > 0) {
            wide = (WCHAR *)malloc(((size_t)need + 1) * sizeof(WCHAR));
            if (wide) {
                MultiByteToWideChar(CP_UTF8, 0, raw + start, (int)(len - start), wide, need);
                wide[need] = 0; *out_chars = (size_t)need;
            }
        }
    }
    free(raw);
    return wide;
}

struct appx_app_obj;
struct appx_apps_enum_obj;
struct appx_manifest_obj;
struct appx_package_id_obj;

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(void*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(void*);
    ULONG (STDMETHODCALLTYPE *Release)(void*);
    HRESULT (STDMETHODCALLTYPE *GetStringValue)(void*, const WCHAR*, WCHAR**);
    HRESULT (STDMETHODCALLTYPE *GetAppUserModelId)(void*, WCHAR**);
} IAppxManifestApplicationVtbl_;

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(void*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(void*);
    ULONG (STDMETHODCALLTYPE *Release)(void*);
    HRESULT (STDMETHODCALLTYPE *GetCurrent)(void*, IAppxManifestApplication_**);
    HRESULT (STDMETHODCALLTYPE *GetHasCurrent)(void*, BOOL*);
    HRESULT (STDMETHODCALLTYPE *MoveNext)(void*, BOOL*);
} IAppxManifestAppsEnumVtbl_;

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(void*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(void*);
    ULONG (STDMETHODCALLTYPE *Release)(void*);
    HRESULT (STDMETHODCALLTYPE *GetName)(void*, WCHAR**);
    HRESULT (STDMETHODCALLTYPE *GetPublisher)(void*, WCHAR**);
    HRESULT (STDMETHODCALLTYPE *GetVersion)(void*, UINT64*);
    HRESULT (STDMETHODCALLTYPE *GetProcessorArchitecture)(void*, UINT32*);
    HRESULT (STDMETHODCALLTYPE *GetResourceId)(void*, WCHAR**);
    HRESULT (STDMETHODCALLTYPE *GetPublisherId)(void*, WCHAR**);
    HRESULT (STDMETHODCALLTYPE *GetFullName)(void*, WCHAR**);
    HRESULT (STDMETHODCALLTYPE *GetFamilyName)(void*, WCHAR**);
} IAppxManifestPackageIdVtbl_;

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(void*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(void*);
    ULONG (STDMETHODCALLTYPE *Release)(void*);
    HRESULT (STDMETHODCALLTYPE *GetPackageId)(void*, IAppxManifestPackageId_**);
    HRESULT (STDMETHODCALLTYPE *GetProperties)(void*, void**);
    HRESULT (STDMETHODCALLTYPE *GetPackageDependencies)(void*, void**);
    HRESULT (STDMETHODCALLTYPE *GetCapabilities)(void*, UINT32*);
    HRESULT (STDMETHODCALLTYPE *GetResources)(void*, void**);
    HRESULT (STDMETHODCALLTYPE *GetDeviceCapabilities)(void*, void**);
    HRESULT (STDMETHODCALLTYPE *GetPrerequisite)(void*, const WCHAR*, UINT64*);
    HRESULT (STDMETHODCALLTYPE *GetApplications)(void*, IAppxManifestApplicationsEnumerator_**);
    HRESULT (STDMETHODCALLTYPE *GetStream)(void*, void**);
} IAppxManifestReaderVtbl_;

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(void*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(void*);
    ULONG (STDMETHODCALLTYPE *Release)(void*);
    HRESULT (STDMETHODCALLTYPE *CreatePackageWriter)(void*, void*, void**);
    HRESULT (STDMETHODCALLTYPE *CreatePackageReader)(void*, void*, void**);
    HRESULT (STDMETHODCALLTYPE *CreateManifestReader)(void*, void*, IAppxManifestReader_**);
    HRESULT (STDMETHODCALLTYPE *CreateBlockMapReader)(void*, void*, void**);
    HRESULT (STDMETHODCALLTYPE *CreateValidatedBlockMapReader)(void*, void*, void*, void**);
} IAppxFactoryVtbl_;

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(void*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(void*);
    ULONG (STDMETHODCALLTYPE *Release)(void*);
    HRESULT (STDMETHODCALLTYPE *CreateInstance)(void*, void*, const GUID*, void**);
    HRESULT (STDMETHODCALLTYPE *LockServer)(void*, BOOL);
} IClassFactoryVtbl_;

static const GUID IID_IAppxManifestReader_ = {0x4b1d4848,0x1da7,0x4a2c,{0xa3,0xbd,0x3e,0x3f,0x8f,0x8a,0x9f,0x9d}};
static const GUID IID_IAppxManifestPackageId_ = {0x283ce2d7,0x7153,0x4a71,{0x96,0x5a,0x3f,0x69,0xdb,0xe6,0x60,0x74}};
static const GUID IID_IAppxManifestApplicationsEnumerator_ = {0x4576f0b9,0x0c7b,0x4a5a,{0xb6,0x52,0x2a,0x2f,0x5e,0x81,0xd0,0xb4}};
static const GUID IID_IAppxManifestApplication_ = {0x9b6a2d8f,0x0d6e,0x4d4c,{0x8a,0x30,0x35,0x1f,0x9e,0x7d,0x8b,0x8a}};

struct appx_app_obj {
    IAppxManifestApplicationVtbl_ *lpVtbl;
    LONG ref;
    WCHAR *aumid;
    WCHAR *id;
    WCHAR *exe;
};
struct appx_apps_enum_obj {
    IAppxManifestAppsEnumVtbl_ *lpVtbl;
    LONG ref;
    struct appx_app_obj **apps;
    UINT32 count, index;
};
struct appx_package_id_obj {
    IAppxManifestPackageIdVtbl_ *lpVtbl;
    LONG ref;
    WCHAR *name, *publisher, *resource, *publisher_id, *full, *family, *arch;
    UINT64 version;
    UINT32 architecture;
};
struct appx_manifest_obj {
    IAppxManifestReaderVtbl_ *lpVtbl;
    LONG ref;
    struct appx_package_id_obj *package_id;
    struct appx_app_obj **apps;
    UINT32 app_count;
};
struct appx_factory_obj {
    IAppxFactoryVtbl_ *lpVtbl;
    LONG ref;
};
struct appx_class_factory_obj {
    IClassFactoryVtbl_ *lpVtbl;
    LONG ref;
};

static ULONG WINAPI appx_app_AddRef(void *iface);
static ULONG WINAPI appx_app_Release(void *iface);
static HRESULT WINAPI appx_app_QueryInterface(void *iface, const GUID *iid, void **out)
{
    if (!out) return E_POINTER;
    *out = NULL;
    if (IsEqualGUID(iid, &IID_IUnknown_) || IsEqualGUID(iid, &IID_IAppxManifestApplication_)) {
        *out = iface; appx_app_AddRef(iface); return S_OK;
    }
    return E_NOINTERFACE;
}
static ULONG WINAPI appx_app_AddRef(void *iface)
{
    return (ULONG)InterlockedIncrement(&((struct appx_app_obj *)iface)->ref);
}
static ULONG WINAPI appx_app_Release(void *iface)
{
    struct appx_app_obj *o = (struct appx_app_obj *)iface;
    LONG r = InterlockedDecrement(&o->ref);
    if (!r) { free(o->aumid); free(o->id); free(o->exe); free(o); }
    return (ULONG)r;
}
static HRESULT WINAPI appx_app_GetStringValue(void *iface, const WCHAR *name, WCHAR **out)
{
    (void)iface; (void)name;
    if (out) *out = NULL;
    return E_NOTIMPL;
}
static HRESULT WINAPI appx_app_GetAppUserModelId(void *iface, WCHAR **out)
{
    struct appx_app_obj *o = (struct appx_app_obj *)iface;
    if (!out) return E_INVALIDARG;
    *out = appx_co_dup_w(o->aumid);
    return *out ? S_OK : E_OUTOFMEMORY;
}
static IAppxManifestApplicationVtbl_ appx_app_vtbl = {
    (HRESULT (STDMETHODCALLTYPE *)(void*, const GUID*, void**))appx_app_QueryInterface,
    appx_app_AddRef, appx_app_Release, appx_app_GetStringValue, appx_app_GetAppUserModelId
};

static ULONG WINAPI appx_enum_AddRef(void *iface);
static ULONG WINAPI appx_enum_Release(void *iface);
static HRESULT WINAPI appx_enum_QueryInterface(void *iface, const GUID *iid, void **out)
{
    if (!out) return E_POINTER;
    *out = NULL;
    if (IsEqualGUID(iid, &IID_IUnknown_) || IsEqualGUID(iid, &IID_IAppxManifestApplicationsEnumerator_)) {
        *out = iface; appx_enum_AddRef(iface); return S_OK;
    }
    return E_NOINTERFACE;
}
static ULONG WINAPI appx_enum_AddRef(void *iface)
{
    return (ULONG)InterlockedIncrement(&((struct appx_apps_enum_obj *)iface)->ref);
}
static ULONG WINAPI appx_enum_Release(void *iface)
{
    struct appx_apps_enum_obj *o = (struct appx_apps_enum_obj *)iface;
    LONG r = InterlockedDecrement(&o->ref);
    if (!r) {
        for (UINT32 i = 0; i < o->count; i++) if (o->apps[i]) appx_app_Release(o->apps[i]);
        free(o->apps); free(o);
    }
    return (ULONG)r;
}
static HRESULT WINAPI appx_enum_GetCurrent(void *iface, IAppxManifestApplication_ **out)
{
    struct appx_apps_enum_obj *o = (struct appx_apps_enum_obj *)iface;
    if (!out) return E_INVALIDARG;
    *out = NULL;
    if (o->index >= o->count) return E_BOUNDS;
    *out = (IAppxManifestApplication_ *)o->apps[o->index];
    appx_app_AddRef(o->apps[o->index]);
    return S_OK;
}
static HRESULT WINAPI appx_enum_GetHasCurrent(void *iface, BOOL *out)
{
    struct appx_apps_enum_obj *o = (struct appx_apps_enum_obj *)iface;
    if (!out) return E_INVALIDARG;
    *out = o->index < o->count;
    return S_OK;
}
static HRESULT WINAPI appx_enum_MoveNext(void *iface, BOOL *out)
{
    struct appx_apps_enum_obj *o = (struct appx_apps_enum_obj *)iface;
    if (!out) return E_INVALIDARG;
    if (o->index < o->count) o->index++;
    *out = o->index < o->count;
    return S_OK;
}
static IAppxManifestAppsEnumVtbl_ appx_enum_vtbl = {
    (HRESULT (STDMETHODCALLTYPE *)(void*, const GUID*, void**))appx_enum_QueryInterface,
    appx_enum_AddRef, appx_enum_Release, appx_enum_GetCurrent, appx_enum_GetHasCurrent, appx_enum_MoveNext
};

static HRESULT appx_manifest_translate_guid(const GUID *iid, void **out, void *iface, LONG *ref, const GUID *wanted)
{
    if (!iid || !out) return E_POINTER;
    *out = NULL;
    if (IsEqualGUID(iid, &IID_IUnknown_) || (wanted && IsEqualGUID(iid, wanted))) {
        *out = iface; InterlockedIncrement(ref); return S_OK;
    }
    return E_NOINTERFACE;
}

static ULONG WINAPI appx_pid_AddRef(void *iface);
static ULONG WINAPI appx_pid_Release(void *iface);
static HRESULT WINAPI appx_pid_QueryInterface(void *iface, const GUID *iid, void **out)
{
    struct appx_package_id_obj *o = (struct appx_package_id_obj *)iface;
    return appx_manifest_translate_guid(iid, out, iface, &o->ref, &IID_IAppxManifestPackageId_);
}
static ULONG WINAPI appx_pid_AddRef(void *iface)
{
    return (ULONG)InterlockedIncrement(&((struct appx_package_id_obj *)iface)->ref);
}
static ULONG WINAPI appx_pid_Release(void *iface)
{
    struct appx_package_id_obj *o = (struct appx_package_id_obj *)iface;
    LONG r = InterlockedDecrement(&o->ref);
    if (!r) {
        free(o->name); free(o->publisher); free(o->resource); free(o->publisher_id);
        free(o->full); free(o->family); free(o->arch); free(o);
    }
    return (ULONG)r;
}
static HRESULT WINAPI appx_pid_GetName(void *iface, WCHAR **out)
{ struct appx_package_id_obj *o = (struct appx_package_id_obj *)iface; if (!out) return E_INVALIDARG; *out = appx_co_dup_w(o->name); return *out ? S_OK : E_OUTOFMEMORY; }
static HRESULT WINAPI appx_pid_GetPublisher(void *iface, WCHAR **out)
{ struct appx_package_id_obj *o = (struct appx_package_id_obj *)iface; if (!out) return E_INVALIDARG; *out = appx_co_dup_w(o->publisher); return *out ? S_OK : E_OUTOFMEMORY; }
static HRESULT WINAPI appx_pid_GetVersion(void *iface, UINT64 *out)
{ struct appx_package_id_obj *o = (struct appx_package_id_obj *)iface; if (!out) return E_INVALIDARG; *out = o->version; return S_OK; }
static HRESULT WINAPI appx_pid_GetProcessorArchitecture(void *iface, UINT32 *out)
{ struct appx_package_id_obj *o = (struct appx_package_id_obj *)iface; if (!out) return E_INVALIDARG; *out = o->architecture; return S_OK; }
static HRESULT WINAPI appx_pid_GetResourceId(void *iface, WCHAR **out)
{ struct appx_package_id_obj *o = (struct appx_package_id_obj *)iface; if (!out) return E_INVALIDARG; *out = appx_co_dup_w(o->resource); return *out ? S_OK : E_OUTOFMEMORY; }
static HRESULT WINAPI appx_pid_GetPublisherId(void *iface, WCHAR **out)
{ struct appx_package_id_obj *o = (struct appx_package_id_obj *)iface; if (!out) return E_INVALIDARG; *out = appx_co_dup_w(o->publisher_id); return *out ? S_OK : E_OUTOFMEMORY; }
static HRESULT WINAPI appx_pid_GetFullName(void *iface, WCHAR **out)
{ struct appx_package_id_obj *o = (struct appx_package_id_obj *)iface; if (!out) return E_INVALIDARG; *out = appx_co_dup_w(o->full); return *out ? S_OK : E_OUTOFMEMORY; }
static HRESULT WINAPI appx_pid_GetFamilyName(void *iface, WCHAR **out)
{ struct appx_package_id_obj *o = (struct appx_package_id_obj *)iface; if (!out) return E_INVALIDARG; *out = appx_co_dup_w(o->family); return *out ? S_OK : E_OUTOFMEMORY; }
static IAppxManifestPackageIdVtbl_ appx_pid_vtbl = {
    (HRESULT (STDMETHODCALLTYPE *)(void*, const GUID*, void**))appx_pid_QueryInterface,
    appx_pid_AddRef, appx_pid_Release, appx_pid_GetName, appx_pid_GetPublisher, appx_pid_GetVersion,
    appx_pid_GetProcessorArchitecture, appx_pid_GetResourceId, appx_pid_GetPublisherId,
    appx_pid_GetFullName, appx_pid_GetFamilyName
};

static ULONG WINAPI appx_reader_AddRef(void *iface);
static ULONG WINAPI appx_reader_Release(void *iface);
static HRESULT WINAPI appx_reader_QueryInterface(void *iface, const GUID *iid, void **out)
{
    struct appx_manifest_obj *o = (struct appx_manifest_obj *)iface;
    return appx_manifest_translate_guid(iid, out, iface, &o->ref, &IID_IAppxManifestReader_);
}
static ULONG WINAPI appx_reader_AddRef(void *iface)
{
    return (ULONG)InterlockedIncrement(&((struct appx_manifest_obj *)iface)->ref);
}
static ULONG WINAPI appx_reader_Release(void *iface)
{
    struct appx_manifest_obj *o = (struct appx_manifest_obj *)iface;
    LONG r = InterlockedDecrement(&o->ref);
    if (!r) {
        if (o->package_id) appx_pid_Release(o->package_id);
        for (UINT32 i = 0; i < o->app_count; i++) if (o->apps[i]) appx_app_Release(o->apps[i]);
        free(o->apps); free(o);
    }
    return (ULONG)r;
}
static HRESULT WINAPI appx_reader_GetPackageId(void *iface, IAppxManifestPackageId_ **out)
{
    struct appx_manifest_obj *o = (struct appx_manifest_obj *)iface;
    if (!out) return E_INVALIDARG;
    *out = (IAppxManifestPackageId_ *)o->package_id;
    appx_pid_AddRef(o->package_id);
    return S_OK;
}
static HRESULT WINAPI appx_reader_GetProperties(void *iface, void **out)
{ (void)iface; if (out) *out = NULL; return E_NOTIMPL; }
static HRESULT WINAPI appx_reader_GetPackageDependencies(void *iface, void **out)
{ (void)iface; if (out) *out = NULL; return E_NOTIMPL; }
static HRESULT WINAPI appx_reader_GetCapabilities(void *iface, UINT32 *out)
{ (void)iface; if (out) *out = 0; return E_NOTIMPL; }
static HRESULT WINAPI appx_reader_GetResources(void *iface, void **out)
{ (void)iface; if (out) *out = NULL; return E_NOTIMPL; }
static HRESULT WINAPI appx_reader_GetDeviceCapabilities(void *iface, void **out)
{ (void)iface; if (out) *out = NULL; return E_NOTIMPL; }
static HRESULT WINAPI appx_reader_GetPrerequisite(void *iface, const WCHAR *name, UINT64 *out)
{ (void)iface; (void)name; if (out) *out = 0; return E_NOTIMPL; }
static HRESULT WINAPI appx_reader_GetApplications(void *iface, IAppxManifestApplicationsEnumerator_ **out)
{
    struct appx_manifest_obj *o = (struct appx_manifest_obj *)iface;
    if (!out) return E_INVALIDARG;
    *out = NULL;
    struct appx_apps_enum_obj *e = (struct appx_apps_enum_obj *)calloc(1, sizeof(*e));
    if (!e) return E_OUTOFMEMORY;
    e->lpVtbl = &appx_enum_vtbl;
    e->ref = 1;
    if (o->app_count) {
        e->apps = (struct appx_app_obj **)calloc(o->app_count, sizeof(*e->apps));
        if (!e->apps) { free(e); return E_OUTOFMEMORY; }
        for (UINT32 i = 0; i < o->app_count; i++) {
            e->apps[i] = o->apps[i];
            appx_app_AddRef(e->apps[i]);
        }
    }
    e->count = o->app_count;
    *out = (IAppxManifestApplicationsEnumerator_ *)e;
    return S_OK;
}
static HRESULT WINAPI appx_reader_GetStream(void *iface, void **out)
{ (void)iface; if (out) *out = NULL; return E_NOTIMPL; }
static IAppxManifestReaderVtbl_ appx_reader_vtbl = {
    (HRESULT (STDMETHODCALLTYPE *)(void*, const GUID*, void**))appx_reader_QueryInterface,
    appx_reader_AddRef, appx_reader_Release, appx_reader_GetPackageId, appx_reader_GetProperties,
    appx_reader_GetPackageDependencies, appx_reader_GetCapabilities, appx_reader_GetResources,
    appx_reader_GetDeviceCapabilities, appx_reader_GetPrerequisite, appx_reader_GetApplications,
    appx_reader_GetStream
};

static void appx_extract_apps(struct appx_manifest_obj *m, const WCHAR *xml)
{
    WCHAR name[128] = L"", pub[1024] = L"", ver[64] = L"", arch[32] = L"x64", res[128] = L"";
    const WCHAR *p = xml;
    while (p && *p) {
        const WCHAR *lt = wcschr(p, L'<');
        if (!lt) break;
        if (!wcsncmp(lt, L"<!--", 4)) { const WCHAR *e = wcsstr(lt + 4, L"-->"); p = e ? e + 3 : NULL; continue; }
        if (!wcsncmp(lt, L"<?", 2)) { const WCHAR *e = wcsstr(lt + 2, L"?>"); p = e ? e + 2 : NULL; continue; }
        const WCHAR *gt = wcschr(lt, L'>');
        if (!gt) break;
        const WCHAR *ns = lt + 1;
        BOOL closing = (*ns == L'/');
        if (closing) ns++;
        const WCHAR *ne = ns;
        while (ne < gt && *ne && !(*ne == L' ' || *ne == L'\t' || *ne == L'\r' || *ne == L'\n' || *ne == L'/')) ne++;
        const WCHAR *local = ns;
        for (const WCHAR *q = ns; q < ne; q++) if (*q == L':') local = q + 1;
        size_t llen = (size_t)(ne - local);
        #define APPX_TAG_IS(lit) (llen == (sizeof(lit)/sizeof(WCHAR) - 1) && !wcsncmp(local, lit, llen))
        if (!closing && APPX_TAG_IS(L"Identity") && !name[0]) {
            appx_tag_attr(lt + 1, (size_t)(gt - lt - 1), L"Name", name, sizeof(name)/sizeof(WCHAR));
            appx_tag_attr(lt + 1, (size_t)(gt - lt - 1), L"Publisher", pub, sizeof(pub)/sizeof(WCHAR));
            appx_tag_attr(lt + 1, (size_t)(gt - lt - 1), L"Version", ver, sizeof(ver)/sizeof(WCHAR));
            appx_tag_attr(lt + 1, (size_t)(gt - lt - 1), L"ProcessorArchitecture", arch, sizeof(arch)/sizeof(WCHAR));
            appx_tag_attr(lt + 1, (size_t)(gt - lt - 1), L"ResourceId", res, sizeof(res)/sizeof(WCHAR));
        } else if (!closing && APPX_TAG_IS(L"Application")) {
            WCHAR app_id[128] = L"", exe[512] = L"";
            appx_tag_attr(lt + 1, (size_t)(gt - lt - 1), L"Id", app_id, sizeof(app_id)/sizeof(WCHAR));
            appx_tag_attr(lt + 1, (size_t)(gt - lt - 1), L"Executable", exe, sizeof(exe)/sizeof(WCHAR));
            if (app_id[0]) {
                struct appx_app_obj *a = (struct appx_app_obj *)calloc(1, sizeof(*a));
                if (a) {
                    a->lpVtbl = &appx_app_vtbl; a->ref = 1;
                    a->id = appx_dup_w(app_id); a->exe = appx_dup_w(exe);
                    WCHAR aumid[512];
                    swprintf(aumid, 512, L"%ls!%ls", m->package_id->family, app_id);
                    a->aumid = appx_dup_w(aumid);
                    struct appx_app_obj **grown = (struct appx_app_obj **)realloc(m->apps, (m->app_count + 1) * sizeof(*grown));
                    if (grown) { m->apps = grown; m->apps[m->app_count++] = a; }
                    else appx_app_Release(a);
                }
            }
        }
        #undef APPX_TAG_IS
        p = gt + 1;
    }
    (void)ver; (void)arch; (void)res; (void)pub;
}

static HRESULT appx_create_manifest(void *stream, IAppxManifestReader_ **out)
{
    size_t chars = 0;
    WCHAR *xml = appx_read_stream(stream, &chars);
    if (!xml) return E_UNEXPECTED;
    WCHAR name[128] = L"", pub[1024] = L"", ver[64] = L"", arch[32] = L"x64", res[128] = L"";
    const WCHAR *p = xml;
    while (*p) {
        const WCHAR *lt = wcschr(p, L'<');
        if (!lt) break;
        if (!wcsncmp(lt, L"<!--", 4)) { const WCHAR *e = wcsstr(lt + 4, L"-->"); p = e ? e + 3 : NULL; continue; }
        if (!wcsncmp(lt, L"<?", 2)) { const WCHAR *e = wcsstr(lt + 2, L"?>"); p = e ? e + 2 : NULL; continue; }
        const WCHAR *gt = wcschr(lt, L'>');
        if (!gt) break;
        const WCHAR *ns = lt + 1;
        if (*ns != L'/') {
            const WCHAR *ne = ns;
            while (ne < gt && *ne && !(*ne == L' ' || *ne == L'\t' || *ne == L'\r' || *ne == L'\n' || *ne == L'/')) ne++;
            const WCHAR *local = ns;
            for (const WCHAR *q = ns; q < ne; q++) if (*q == L':') local = q + 1;
            if ((size_t)(ne - local) == 8 && !wcsncmp(local, L"Identity", 8) && !name[0]) {
                appx_tag_attr(lt + 1, (size_t)(gt - lt - 1), L"Name", name, sizeof(name)/sizeof(WCHAR));
                appx_tag_attr(lt + 1, (size_t)(gt - lt - 1), L"Publisher", pub, sizeof(pub)/sizeof(WCHAR));
                appx_tag_attr(lt + 1, (size_t)(gt - lt - 1), L"Version", ver, sizeof(ver)/sizeof(WCHAR));
                appx_tag_attr(lt + 1, (size_t)(gt - lt - 1), L"ProcessorArchitecture", arch, sizeof(arch)/sizeof(WCHAR));
                appx_tag_attr(lt + 1, (size_t)(gt - lt - 1), L"ResourceId", res, sizeof(res)/sizeof(WCHAR));
                break;
            }
        }
        p = gt + 1;
    }
    if (!name[0] || !pub[0] || !ver[0]) { free(xml); return E_UNEXPECTED; }
    unsigned v1=0,v2=0,v3=0,v4=0;
    if (swscanf(ver, L"%u.%u.%u.%u", &v1, &v2, &v3, &v4) < 1) { free(xml); return E_UNEXPECTED; }
    struct appx_manifest_obj *m = (struct appx_manifest_obj *)calloc(1, sizeof(*m));
    struct appx_package_id_obj *id = (struct appx_package_id_obj *)calloc(1, sizeof(*id));
    if (!m || !id) { free(m); free(id); free(xml); return E_OUTOFMEMORY; }
    WCHAR pubid[14] = L"";
    if (!appx_publisher_id(pub, pubid)) { free(m); free(id); free(xml); return E_UNEXPECTED; }
    id->lpVtbl = &appx_pid_vtbl; id->ref = 1;
    id->name = appx_dup_w(name); id->publisher = appx_dup_w(pub);
    id->publisher_id = appx_dup_w(pubid); id->resource = appx_dup_w(res);
    id->arch = appx_dup_w(appx_arch_name(arch));
    id->version = ((UINT64)v1 << 48) | ((UINT64)v2 << 32) | ((UINT64)v3 << 16) | v4;
    id->architecture = 9;
    WCHAR family[256], full[512];
    swprintf(family, 256, L"%ls_%ls", name, pubid);
    swprintf(full, 512, L"%ls_%u.%u.%u.%u_%ls_%ls_%ls", name, v1, v2, v3, v4, appx_arch_name(arch), res, pubid);
    id->family = appx_dup_w(family); id->full = appx_dup_w(full);
    m->lpVtbl = &appx_reader_vtbl; m->ref = 1; m->package_id = id;
    appx_extract_apps(m, xml);
    free(xml);
    wam_log("AppxFactory manifest %ls full=%ls apps=%u", name, full, m->app_count);
    *out = (IAppxManifestReader_ *)m;
    return S_OK;
}

static ULONG WINAPI appx_factory_AddRef(void *iface);
static ULONG WINAPI appx_factory_Release(void *iface);
static HRESULT WINAPI appx_factory_QueryInterface(void *iface, const GUID *iid, void **out)
{
    if (!out) return E_POINTER;
    *out = NULL;
    if (IsEqualGUID(iid, &IID_IUnknown_) || IsEqualGUID(iid, &IID_IAppxFactory_)) {
        *out = iface; appx_factory_AddRef(iface); return S_OK;
    }
    return E_NOINTERFACE;
}
static ULONG WINAPI appx_factory_AddRef(void *iface)
{
    return (ULONG)InterlockedIncrement(&((struct appx_factory_obj *)iface)->ref);
}
static ULONG WINAPI appx_factory_Release(void *iface)
{
    struct appx_factory_obj *o = (struct appx_factory_obj *)iface;
    LONG r = InterlockedDecrement(&o->ref);
    if (!r) free(o);
    return (ULONG)r;
}
static HRESULT WINAPI appx_factory_CreatePackageWriter(void *iface, void *a, void **out)
{ (void)iface; (void)a; if (out) *out = NULL; return E_NOTIMPL; }
static HRESULT WINAPI appx_factory_CreatePackageReader(void *iface, void *a, void **out)
{ (void)iface; (void)a; if (out) *out = NULL; return E_NOTIMPL; }
static HRESULT WINAPI appx_factory_CreateManifestReader(void *iface, void *stream, IAppxManifestReader_ **out)
{
    (void)iface;
    if (!out) return E_INVALIDARG;
    *out = NULL;
    HRESULT hr = appx_create_manifest(stream, out);
    if (FAILED(hr)) wam_log("AppxFactory CreateManifestReader failed %08lx", (unsigned long)hr);
    return hr;
}
static HRESULT WINAPI appx_factory_CreateBlockMapReader(void *iface, void *a, void **out)
{ (void)iface; (void)a; if (out) *out = NULL; return E_NOTIMPL; }
static HRESULT WINAPI appx_factory_CreateValidatedBlockMapReader(void *iface, void *a, void *b, void **out)
{ (void)iface; (void)a; (void)b; if (out) *out = NULL; return E_NOTIMPL; }
static IAppxFactoryVtbl_ appx_factory_vtbl = {
    (HRESULT (STDMETHODCALLTYPE *)(void*, const GUID*, void**))appx_factory_QueryInterface,
    appx_factory_AddRef, appx_factory_Release, appx_factory_CreatePackageWriter,
    appx_factory_CreatePackageReader, appx_factory_CreateManifestReader,
    appx_factory_CreateBlockMapReader, appx_factory_CreateValidatedBlockMapReader
};

static ULONG WINAPI appx_cf_AddRef(void *iface);
static ULONG WINAPI appx_cf_Release(void *iface);
static HRESULT WINAPI appx_cf_QueryInterface(void *iface, const GUID *iid, void **out)
{
    if (!out) return E_POINTER;
    *out = NULL;
    if (IsEqualGUID(iid, &IID_IUnknown_) || IsEqualGUID(iid, &IID_IClassFactory_)) {
        *out = iface; appx_cf_AddRef(iface); return S_OK;
    }
    return E_NOINTERFACE;
}
static ULONG WINAPI appx_cf_AddRef(void *iface)
{
    return (ULONG)InterlockedIncrement(&((struct appx_class_factory_obj *)iface)->ref);
}
static ULONG WINAPI appx_cf_Release(void *iface)
{
    struct appx_class_factory_obj *o = (struct appx_class_factory_obj *)iface;
    LONG r = InterlockedDecrement(&o->ref);
    if (!r) free(o);
    return (ULONG)r;
}
static HRESULT WINAPI appx_cf_CreateInstance(void *iface, void *outer, const GUID *iid, void **out)
{
    (void)iface;
    if (outer) { if (out) *out = NULL; return CLASS_E_NOAGGREGATION; }
    if (!out) return E_POINTER;
    *out = NULL;
    struct appx_factory_obj *f = (struct appx_factory_obj *)calloc(1, sizeof(*f));
    if (!f) return E_OUTOFMEMORY;
    f->lpVtbl = &appx_factory_vtbl; f->ref = 1;
    HRESULT hr = appx_factory_QueryInterface(f, iid, out);
    appx_factory_Release(f);
    return hr;
}
static HRESULT WINAPI appx_cf_LockServer(void *iface, BOOL lock)
{ (void)iface; (void)lock; return S_OK; }
static IClassFactoryVtbl_ appx_cf_vtbl = {
    (HRESULT (STDMETHODCALLTYPE *)(void*, const GUID*, void**))appx_cf_QueryInterface,
    appx_cf_AddRef, appx_cf_Release, appx_cf_CreateInstance, appx_cf_LockServer
};

HRESULT WINAPI DllGetClassObject(const GUID *clsid, const GUID *iid, void **out)
{
    if (!out) return E_POINTER;
    *out = NULL;
    if (!clsid || !IsEqualGUID(clsid, &CLSID_AppxFactory_)) return CLASS_E_CLASSNOTAVAILABLE;
    struct appx_class_factory_obj *cf = (struct appx_class_factory_obj *)calloc(1, sizeof(*cf));
    if (!cf) return E_OUTOFMEMORY;
    cf->lpVtbl = &appx_cf_vtbl; cf->ref = 1;
    HRESULT hr = appx_cf_QueryInterface(cf, iid, out);
    appx_cf_Release(cf);
    return hr;
}

static void load_combase(void)
{
    HMODULE combase = GetModuleHandleW(L"combase.dll");
    if (!combase) combase = LoadLibraryW(L"combase.dll");
    if (!combase) combase = LoadLibraryW(L"ole32.dll");
    if (!combase) return;
    pWindowsCreateString = (WindowsCreateString_fn)GetProcAddress(combase, "WindowsCreateString");
    pWindowsGetStringRawBuffer = (WindowsGetStringRawBuffer_fn)GetProcAddress(combase, "WindowsGetStringRawBuffer");
    pWindowsDeleteString = (WindowsDeleteString_fn)GetProcAddress(combase, "WindowsDeleteString");
}

HRESULT WINAPI DllGetActivationFactory(HSTRING_ classId, void **factory)
{
    if (!factory) return E_POINTER;
    *factory = NULL;
    if (!pWindowsCreateString) load_combase();
    if (!pWindowsGetStringRawBuffer || !classId) return E_NOTIMPL;
    const WCHAR *name = pWindowsGetStringRawBuffer(classId, NULL);
    if (name && !wcscmp(name, L"Windows.Management.Deployment.PackageManager")) {
        *factory = &g_pm_factory;
        return S_OK;
    }
    if (name && !wcscmp(name, L"Windows.ApplicationModel.Package")) {
        *factory = &g_statics;
        st_AddRef((IUnknown_ *)&g_statics);
        return S_OK;
    }
    return E_NOTIMPL;
}

HRESULT WINAPI DllCanUnloadNow(void) { return S_FALSE; }

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID reserved)
{
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(instance);
        load_combase();
    }
    return TRUE;
}
