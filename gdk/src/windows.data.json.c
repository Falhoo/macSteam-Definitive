/* Minimal native Windows.Data.Json implementation for the experimental GDK
 * runtime under CrossOver/Wine, which ships RoGetActivationFactory but no
 * windows.data.json.dll. Implements JsonValue.Parse and IJsonValue/Object/Array
 * plus the IVector<IJsonValue> view used by Nexus. */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <wchar.h>

typedef void *HSTRING_;
typedef int TrustLevel_;
typedef unsigned char boolean;
typedef double DOUBLE;
typedef HRESULT (WINAPI *WindowsCreateString_fn)(const WCHAR*, UINT32, HSTRING_*);
typedef const WCHAR* (WINAPI *WindowsGetStringRawBuffer_fn)(HSTRING_, UINT32*);
typedef HRESULT (WINAPI *WindowsDeleteString_fn)(HSTRING_);
typedef HRESULT (WINAPI *WindowsCompareStringOrdinal_fn)(HSTRING_, HSTRING_, INT32*);
typedef struct { void *lpVtbl; } IUnknown_;
typedef struct { void *lpVtbl; } IInspectable_;
typedef struct { void *lpVtbl; } IActivationFactory_;

static WindowsCreateString_fn pWindowsCreateString;
static WindowsGetStringRawBuffer_fn pWindowsGetStringRawBuffer;
static WindowsDeleteString_fn pWindowsDeleteString;

static const GUID IID_IUnknown_ = {0x00000000,0x0000,0x0000,{0xc0,0x00,0x00,0x00,0x00,0x00,0x00,0x46}};
static const GUID IID_IInspectable_ = {0xaf86e2e0,0xb12d,0x4c6a,{0x9c,0x5a,0xd7,0xaa,0x65,0x10,0x1e,0x90}};
static const GUID IID_IAgileObject_ = {0x94ea2b94,0xe9cc,0x49e0,{0xc0,0xff,0xee,0x64,0xca,0x8f,0x5b,0x90}};
static const GUID IID_IActivationFactory_ = {0x00000035,0x0000,0x0000,{0xc0,0x00,0x00,0x00,0x00,0x00,0x00,0x46}};
static const GUID IID_IStringable_ = {0x96369f54,0x8eb6,0x48f0,{0xab,0xce,0xc1,0xb2,0x11,0xe6,0x27,0xc3}};
static const GUID IID_IJsonValue = {0xa3219ecb,0xf0b3,0x4dcd,{0xbe,0xee,0x19,0xd4,0x8c,0xd3,0xed,0x1e}};
static const GUID IID_IJsonValueStatics = {0x5f6b544a,0x2f53,0x48e1,{0x91,0xa3,0xf7,0x8b,0x50,0xa6,0x34,0x5c}};
static const GUID IID_IJsonObject = {0x064e24dd,0x29c2,0x4f83,{0x9a,0xc1,0x9e,0xe1,0x15,0x78,0xbe,0xb3}};
static const GUID IID_IJsonArray = {0x08c1ddb6,0x0cbd,0x4a9a,{0xb5,0xd3,0x2f,0x85,0x2d,0xc3,0x7e,0x81}};
static const GUID IID_IVector = {0xd44662bc,0xdce3,0x59a8,{0x92,0x72,0x4b,0x21,0x0f,0x33,0x90,0x8b}};
static const GUID IID_IIterable = {0xcb0492b6,0x4113,0x55cf,{0xb2,0xc5,0x99,0xeb,0x42,0x8b,0xa4,0x93}};

#define E_ILLEGAL_METHOD_CALL_ ((HRESULT)0x8000000E)
#define WEB_E_INVALID_JSON_STRING_ ((HRESULT)0x83750007)
#define WEB_E_JSON_VALUE_NOT_FOUND_ ((HRESULT)0x83750009)

enum { JV_NULL = 0, JV_BOOL = 1, JV_NUMBER = 2, JV_STRING = 3, JV_ARRAY = 4, JV_OBJECT = 5 };

typedef struct jnode jnode;
typedef struct { void *lpVtbl; jnode *n; } val_iface;
typedef struct { void *lpVtbl; jnode *n; } obj_iface;
typedef struct { void *lpVtbl; jnode *n; } arr_iface;
typedef struct { void *lpVtbl; jnode *n; } vec_iface;

struct jnode {
    LONG ref;
    int type;
    int b;
    double d;
    WCHAR *s;
    UINT32 count, cap;
    jnode **items;
    WCHAR **keys;
    val_iface v;
    obj_iface o;
    arr_iface a;
    vec_iface vec;
};

static jnode *node_from_val(val_iface *p) { return (jnode *)((char *)p - offsetof(jnode, v)); }
static jnode *node_from_obj(obj_iface *p) { return (jnode *)((char *)p - offsetof(jnode, o)); }
static jnode *node_from_arr(arr_iface *p) { return (jnode *)((char *)p - offsetof(jnode, a)); }
static jnode *node_from_vec(vec_iface *p) { return (jnode *)((char *)p - offsetof(jnode, vec)); }

static void node_addref(jnode *n) { if (n) InterlockedIncrement(&n->ref); }
static void node_release(jnode *n)
{
    UINT32 i;
    if (!n) return;
    if (InterlockedDecrement(&n->ref)) return;
    for (i = 0; i < n->count; i++) {
        node_release(n->items[i]);
        if (n->keys) free(n->keys[i]);
    }
    free(n->items);
    free(n->keys);
    free(n->s);
    free(n);
}

static jnode *node_new(int type)
{
    jnode *n = (jnode *)calloc(1, sizeof(*n));
    if (!n) return NULL;
    n->ref = 1;
    n->type = type;
    n->v.n = n;
    n->o.n = n;
    n->a.n = n;
    n->vec.n = n;
    return n;
}

static WCHAR *wcsdup_local(const WCHAR *s)
{
    size_t n;
    WCHAR *p;
    if (!s) s = L"";
    n = wcslen(s) + 1;
    p = (WCHAR *)malloc(n * sizeof(WCHAR));
    if (p) memcpy(p, s, n * sizeof(WCHAR));
    return p;
}

static HRESULT make_hstring_n(const WCHAR *text, UINT32 len, HSTRING_ *out)
{
    if (!out) return E_POINTER;
    *out = NULL;
    if (!pWindowsCreateString) return E_NOTIMPL;
    return pWindowsCreateString(text ? text : L"", text ? len : 0, out);
}

static HRESULT return_hstring(const WCHAR *text, HSTRING_ *out)
{
    if (!out) return E_POINTER;
    *out = NULL;
    return make_hstring_n(text ? text : L"", text ? (UINT32)wcslen(text) : 0, out);
}

static jnode *find_key(jnode *obj, HSTRING_ name)
{
    const WCHAR *key;
    UINT32 i;
    if (!obj || obj->type != JV_OBJECT || !name) return NULL;
    key = pWindowsGetStringRawBuffer ? pWindowsGetStringRawBuffer(name, NULL) : NULL;
    if (!key) return NULL;
    for (i = 0; i < obj->count; i++)
        if (obj->keys[i] && !wcscmp(obj->keys[i], key)) return obj->items[i];
    return NULL;
}

static HRESULT inspect_iids(ULONG *count, GUID **iids)
{
    if (count) *count = 0;
    if (iids) *iids = NULL;
    return S_OK;
}
static HRESULT inspect_classname(const WCHAR *name, HSTRING_ *out)
{
    return return_hstring(name, out);
}
static HRESULT inspect_trust(TrustLevel_ *out)
{
    if (!out) return E_POINTER;
    *out = 2;
    return S_OK;
}

static const char *class_name_for(jnode *n)
{
    switch (n->type) {
    case JV_OBJECT: return "Windows.Data.Json.JsonObject";
    case JV_ARRAY: return "Windows.Data.Json.JsonArray";
    default: return "Windows.Data.Json.JsonValue";
    }
}
static const WCHAR *class_name_w(jnode *n)
{
    switch (n->type) {
    case JV_OBJECT: return L"Windows.Data.Json.JsonObject";
    case JV_ARRAY: return L"Windows.Data.Json.JsonArray";
    default: return L"Windows.Data.Json.JsonValue";
    }
}

/* ---- forward vtables ---- */
static HRESULT WINAPI val_QueryInterface(IUnknown_*, const GUID*, void**);
static ULONG WINAPI val_AddRef(IUnknown_*);
static ULONG WINAPI val_Release(IUnknown_*);
static HRESULT WINAPI val_GetIids(IInspectable_*, ULONG*, GUID**);
static HRESULT WINAPI val_GetRuntimeClassName(IInspectable_*, HSTRING_*);
static HRESULT WINAPI val_GetTrustLevel(IInspectable_*, TrustLevel_*);
static HRESULT WINAPI val_get_ValueType(IUnknown_*, int*);
static HRESULT WINAPI val_Stringify(IUnknown_*, HSTRING_*);
static HRESULT WINAPI val_GetString(IUnknown_*, HSTRING_*);
static HRESULT WINAPI val_GetNumber(IUnknown_*, double*);
static HRESULT WINAPI val_GetBoolean(IUnknown_*, int*);
static HRESULT WINAPI val_GetArray(IUnknown_*, void**);
static HRESULT WINAPI val_GetObject(IUnknown_*, void**);

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(IUnknown_*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(IUnknown_*);
    ULONG (STDMETHODCALLTYPE *Release)(IUnknown_*);
    HRESULT (STDMETHODCALLTYPE *GetIids)(IInspectable_*, ULONG*, GUID**);
    HRESULT (STDMETHODCALLTYPE *GetRuntimeClassName)(IInspectable_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetTrustLevel)(IInspectable_*, TrustLevel_*);
    HRESULT (STDMETHODCALLTYPE *get_ValueType)(IUnknown_*, int*);
    HRESULT (STDMETHODCALLTYPE *Stringify)(IUnknown_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetString)(IUnknown_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetNumber)(IUnknown_*, double*);
    HRESULT (STDMETHODCALLTYPE *GetBoolean)(IUnknown_*, int*);
    HRESULT (STDMETHODCALLTYPE *GetArray)(IUnknown_*, void**);
    HRESULT (STDMETHODCALLTYPE *GetObject)(IUnknown_*, void**);
} ValVtbl;
static const ValVtbl val_vtbl = {
    val_QueryInterface, val_AddRef, val_Release,
    val_GetIids, val_GetRuntimeClassName, val_GetTrustLevel,
    val_get_ValueType, val_Stringify, val_GetString, val_GetNumber,
    val_GetBoolean, val_GetArray, val_GetObject
};

static HRESULT WINAPI obj_QueryInterface(IUnknown_*, const GUID*, void**);
static ULONG WINAPI obj_AddRef(IUnknown_*);
static ULONG WINAPI obj_Release(IUnknown_*);
static HRESULT WINAPI obj_GetIids(IInspectable_*, ULONG*, GUID**);
static HRESULT WINAPI obj_GetRuntimeClassName(IInspectable_*, HSTRING_*);
static HRESULT WINAPI obj_GetTrustLevel(IInspectable_*, TrustLevel_*);
static HRESULT WINAPI obj_GetNamedValue(IUnknown_*, HSTRING_, void**);
static HRESULT WINAPI obj_SetNamedValue(IUnknown_*, HSTRING_, void*);
static HRESULT WINAPI obj_GetNamedObject(IUnknown_*, HSTRING_, void**);
static HRESULT WINAPI obj_GetNamedArray(IUnknown_*, HSTRING_, void**);
static HRESULT WINAPI obj_GetNamedString(IUnknown_*, HSTRING_, HSTRING_*);
static HRESULT WINAPI obj_GetNamedNumber(IUnknown_*, HSTRING_, double*);
static HRESULT WINAPI obj_GetNamedBoolean(IUnknown_*, HSTRING_, int*);

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(IUnknown_*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(IUnknown_*);
    ULONG (STDMETHODCALLTYPE *Release)(IUnknown_*);
    HRESULT (STDMETHODCALLTYPE *GetIids)(IInspectable_*, ULONG*, GUID**);
    HRESULT (STDMETHODCALLTYPE *GetRuntimeClassName)(IInspectable_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetTrustLevel)(IInspectable_*, TrustLevel_*);
    HRESULT (STDMETHODCALLTYPE *GetNamedValue)(IUnknown_*, HSTRING_, void**);
    HRESULT (STDMETHODCALLTYPE *SetNamedValue)(IUnknown_*, HSTRING_, void*);
    HRESULT (STDMETHODCALLTYPE *GetNamedObject)(IUnknown_*, HSTRING_, void**);
    HRESULT (STDMETHODCALLTYPE *GetNamedArray)(IUnknown_*, HSTRING_, void**);
    HRESULT (STDMETHODCALLTYPE *GetNamedString)(IUnknown_*, HSTRING_, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetNamedNumber)(IUnknown_*, HSTRING_, double*);
    HRESULT (STDMETHODCALLTYPE *GetNamedBoolean)(IUnknown_*, HSTRING_, int*);
} ObjVtbl;
static const ObjVtbl obj_vtbl = {
    obj_QueryInterface, obj_AddRef, obj_Release,
    obj_GetIids, obj_GetRuntimeClassName, obj_GetTrustLevel,
    obj_GetNamedValue, obj_SetNamedValue, obj_GetNamedObject,
    obj_GetNamedArray, obj_GetNamedString, obj_GetNamedNumber, obj_GetNamedBoolean
};

static HRESULT WINAPI arr_QueryInterface(IUnknown_*, const GUID*, void**);
static ULONG WINAPI arr_AddRef(IUnknown_*);
static ULONG WINAPI arr_Release(IUnknown_*);
static HRESULT WINAPI arr_GetIids(IInspectable_*, ULONG*, GUID**);
static HRESULT WINAPI arr_GetRuntimeClassName(IInspectable_*, HSTRING_*);
static HRESULT WINAPI arr_GetTrustLevel(IInspectable_*, TrustLevel_*);
static HRESULT WINAPI arr_GetObjectAt(IUnknown_*, UINT32, void**);
static HRESULT WINAPI arr_GetArrayAt(IUnknown_*, UINT32, void**);
static HRESULT WINAPI arr_GetStringAt(IUnknown_*, UINT32, HSTRING_*);
static HRESULT WINAPI arr_GetNumberAt(IUnknown_*, UINT32, double*);
static HRESULT WINAPI arr_GetBooleanAt(IUnknown_*, UINT32, int*);

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(IUnknown_*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(IUnknown_*);
    ULONG (STDMETHODCALLTYPE *Release)(IUnknown_*);
    HRESULT (STDMETHODCALLTYPE *GetIids)(IInspectable_*, ULONG*, GUID**);
    HRESULT (STDMETHODCALLTYPE *GetRuntimeClassName)(IInspectable_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetTrustLevel)(IInspectable_*, TrustLevel_*);
    HRESULT (STDMETHODCALLTYPE *GetObjectAt)(IUnknown_*, UINT32, void**);
    HRESULT (STDMETHODCALLTYPE *GetArrayAt)(IUnknown_*, UINT32, void**);
    HRESULT (STDMETHODCALLTYPE *GetStringAt)(IUnknown_*, UINT32, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetNumberAt)(IUnknown_*, UINT32, double*);
    HRESULT (STDMETHODCALLTYPE *GetBooleanAt)(IUnknown_*, UINT32, int*);
} ArrVtbl;
static const ArrVtbl arr_vtbl = {
    arr_QueryInterface, arr_AddRef, arr_Release,
    arr_GetIids, arr_GetRuntimeClassName, arr_GetTrustLevel,
    arr_GetObjectAt, arr_GetArrayAt, arr_GetStringAt, arr_GetNumberAt, arr_GetBooleanAt
};

static HRESULT WINAPI vec_QueryInterface(IUnknown_*, const GUID*, void**);
static ULONG WINAPI vec_AddRef(IUnknown_*);
static ULONG WINAPI vec_Release(IUnknown_*);
static HRESULT WINAPI vec_GetIids(IInspectable_*, ULONG*, GUID**);
static HRESULT WINAPI vec_GetRuntimeClassName(IInspectable_*, HSTRING_*);
static HRESULT WINAPI vec_GetTrustLevel(IInspectable_*, TrustLevel_*);
static HRESULT WINAPI vec_GetAt(IUnknown_*, UINT32, void**);
static HRESULT WINAPI vec_get_Size(IUnknown_*, UINT32*);
static HRESULT WINAPI vec_GetView(IUnknown_*, void**);
static HRESULT WINAPI vec_IndexOf(IUnknown_*, void*, UINT32*, BOOLEAN*);
static HRESULT WINAPI vec_SetAt(IUnknown_*, UINT32, void*);
static HRESULT WINAPI vec_InsertAt(IUnknown_*, UINT32, void*);
static HRESULT WINAPI vec_RemoveAt(IUnknown_*, UINT32);
static HRESULT WINAPI vec_Append(IUnknown_*, void*);
static HRESULT WINAPI vec_RemoveAtEnd(IUnknown_*);
static HRESULT WINAPI vec_Clear(IUnknown_*);
static HRESULT WINAPI vec_GetMany(IUnknown_*, UINT32, UINT32, void**, UINT32*);
static HRESULT WINAPI vec_ReplaceAll(IUnknown_*, UINT32, void**);

typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(IUnknown_*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(IUnknown_*);
    ULONG (STDMETHODCALLTYPE *Release)(IUnknown_*);
    HRESULT (STDMETHODCALLTYPE *GetIids)(IInspectable_*, ULONG*, GUID**);
    HRESULT (STDMETHODCALLTYPE *GetRuntimeClassName)(IInspectable_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetTrustLevel)(IInspectable_*, TrustLevel_*);
    HRESULT (STDMETHODCALLTYPE *GetAt)(IUnknown_*, UINT32, void**);
    HRESULT (STDMETHODCALLTYPE *get_Size)(IUnknown_*, UINT32*);
    HRESULT (STDMETHODCALLTYPE *GetView)(IUnknown_*, void**);
    HRESULT (STDMETHODCALLTYPE *IndexOf)(IUnknown_*, void*, UINT32*, BOOLEAN*);
    HRESULT (STDMETHODCALLTYPE *SetAt)(IUnknown_*, UINT32, void*);
    HRESULT (STDMETHODCALLTYPE *InsertAt)(IUnknown_*, UINT32, void*);
    HRESULT (STDMETHODCALLTYPE *RemoveAt)(IUnknown_*, UINT32);
    HRESULT (STDMETHODCALLTYPE *Append)(IUnknown_*, void*);
    HRESULT (STDMETHODCALLTYPE *RemoveAtEnd)(IUnknown_*);
    HRESULT (STDMETHODCALLTYPE *Clear)(IUnknown_*);
    HRESULT (STDMETHODCALLTYPE *GetMany)(IUnknown_*, UINT32, UINT32, void**, UINT32*);
    HRESULT (STDMETHODCALLTYPE *ReplaceAll)(IUnknown_*, UINT32, void**);
} VecVtbl;
static const VecVtbl vec_vtbl = {
    vec_QueryInterface, vec_AddRef, vec_Release,
    vec_GetIids, vec_GetRuntimeClassName, vec_GetTrustLevel,
    vec_GetAt, vec_get_Size, vec_GetView, vec_IndexOf, vec_SetAt,
    vec_InsertAt, vec_RemoveAt, vec_Append, vec_RemoveAtEnd, vec_Clear,
    vec_GetMany, vec_ReplaceAll
};

/* ---- generic QueryInterface helper ---- */
static HRESULT node_qi(jnode *n, void *self, const GUID *iid, void **out)
{
    if (!out) return E_POINTER;
    *out = NULL;
    if (!iid) return E_INVALIDARG;
    if (IsEqualGUID(iid, &IID_IUnknown_) || IsEqualGUID(iid, &IID_IInspectable_) ||
        IsEqualGUID(iid, &IID_IAgileObject_)) {
        *out = self;
        node_addref(n);
        return S_OK;
    }
    if (IsEqualGUID(iid, &IID_IJsonValue)) {
        n->v.lpVtbl = (void *)&val_vtbl;
        *out = &n->v;
        node_addref(n);
        return S_OK;
    }
    if (IsEqualGUID(iid, &IID_IJsonObject) && n->type == JV_OBJECT) {
        n->o.lpVtbl = (void *)&obj_vtbl;
        *out = &n->o;
        node_addref(n);
        return S_OK;
    }
    if (IsEqualGUID(iid, &IID_IJsonArray) && n->type == JV_ARRAY) {
        n->a.lpVtbl = (void *)&arr_vtbl;
        *out = &n->a;
        node_addref(n);
        return S_OK;
    }
    if ((IsEqualGUID(iid, &IID_IVector) || IsEqualGUID(iid, &IID_IIterable)) && n->type == JV_ARRAY) {
        n->vec.lpVtbl = (void *)&vec_vtbl;
        *out = &n->vec;
        node_addref(n);
        return S_OK;
    }
    return E_NOINTERFACE;
}

/* ---- IJsonValue ---- */
static HRESULT WINAPI val_QueryInterface(IUnknown_ *iface, const GUID *iid, void **out)
{ val_iface *p = (val_iface *)iface; return node_qi(p->n, p, iid, out); }
static ULONG WINAPI val_AddRef(IUnknown_ *iface) { val_iface *p = (val_iface *)iface; node_addref(p->n); return (ULONG)p->n->ref; }
static ULONG WINAPI val_Release(IUnknown_ *iface) { val_iface *p = (val_iface *)iface; jnode *n = p->n; node_release(n); return n ? (ULONG)n->ref : 0; }
static HRESULT WINAPI val_GetIids(IInspectable_ *iface, ULONG *count, GUID **iids) { (void)iface; return inspect_iids(count, iids); }
static HRESULT WINAPI val_GetRuntimeClassName(IInspectable_ *iface, HSTRING_ *out)
{ val_iface *p = (val_iface *)iface; return inspect_classname(class_name_w(p->n), out); }
static HRESULT WINAPI val_GetTrustLevel(IInspectable_ *iface, TrustLevel_ *out) { (void)iface; return inspect_trust(out); }
static HRESULT WINAPI val_get_ValueType(IUnknown_ *iface, int *out)
{
    val_iface *p = (val_iface *)iface;
    if (!out) return E_POINTER;
    *out = p->n->type;
    return S_OK;
}

static void append_w(WCHAR **buf, size_t *len, size_t *cap, const WCHAR *s)
{
    size_t sl = wcslen(s);
    if (*len + sl + 1 > *cap) {
        size_t nc = (*len + sl + 1) * 2 + 32;
        WCHAR *nb = (WCHAR *)realloc(*buf, nc * sizeof(WCHAR));
        if (!nb) return;
        *buf = nb; *cap = nc;
    }
    memcpy(*buf + *len, s, (sl + 1) * sizeof(WCHAR));
    *len += sl;
}
static void append_wc(WCHAR **buf, size_t *len, size_t *cap, WCHAR c)
{
    WCHAR tmp[2]; tmp[0] = c; tmp[1] = 0;
    append_w(buf, len, cap, tmp);
}
static void stringify_node(jnode *n, WCHAR **buf, size_t *len, size_t *cap)
{
    UINT32 i;
    WCHAR num[64];
    if (!n) { append_w(buf, len, cap, L"null"); return; }
    switch (n->type) {
    case JV_NULL: append_w(buf, len, cap, L"null"); break;
    case JV_BOOL: append_w(buf, len, cap, n->b ? L"true" : L"false"); break;
    case JV_NUMBER: swprintf(num, 64, L"%.17g", n->d); append_w(buf, len, cap, num); break;
    case JV_STRING:
        append_wc(buf, len, cap, L'"');
        for (i = 0; n->s && n->s[i]; i++) {
            WCHAR c = n->s[i];
            if (c == L'"' || c == L'\\') { append_wc(buf, len, cap, L'\\'); append_wc(buf, len, cap, c); }
            else if (c == L'\n') append_w(buf, len, cap, L"\\n");
            else if (c == L'\r') append_w(buf, len, cap, L"\\r");
            else if (c == L'\t') append_w(buf, len, cap, L"\\t");
            else append_wc(buf, len, cap, c);
        }
        append_wc(buf, len, cap, L'"');
        break;
    case JV_ARRAY:
        append_wc(buf, len, cap, L'[');
        for (i = 0; i < n->count; i++) { if (i) append_wc(buf, len, cap, L','); stringify_node(n->items[i], buf, len, cap); }
        append_wc(buf, len, cap, L']');
        break;
    case JV_OBJECT:
        append_wc(buf, len, cap, L'{');
        for (i = 0; i < n->count; i++) {
            jnode key; memset(&key, 0, sizeof(key)); key.type = JV_STRING; key.s = n->keys[i];
            if (i) append_wc(buf, len, cap, L',');
            stringify_node(&key, buf, len, cap);
            append_wc(buf, len, cap, L':');
            stringify_node(n->items[i], buf, len, cap);
        }
        append_wc(buf, len, cap, L'}');
        break;
    }
}
static HRESULT WINAPI val_Stringify(IUnknown_ *iface, HSTRING_ *out)
{
    val_iface *p = (val_iface *)iface;
    WCHAR *buf = NULL; size_t len = 0, cap = 0; HRESULT hr;
    append_w(&buf, &len, &cap, L"");
    stringify_node(p->n, &buf, &len, &cap);
    if (!buf) return E_OUTOFMEMORY;
    hr = make_hstring_n(buf, (UINT32)len, out);
    free(buf);
    return hr;
}
static HRESULT WINAPI val_GetString(IUnknown_ *iface, HSTRING_ *out)
{
    val_iface *p = (val_iface *)iface;
    if (!out) return E_POINTER;
    *out = NULL;
    if (p->n->type != JV_STRING) return E_ILLEGAL_METHOD_CALL_;
    return return_hstring(p->n->s ? p->n->s : L"", out);
}
static HRESULT WINAPI val_GetNumber(IUnknown_ *iface, double *out)
{
    val_iface *p = (val_iface *)iface;
    if (!out) return E_POINTER;
    *out = 0;
    if (p->n->type != JV_NUMBER) return E_ILLEGAL_METHOD_CALL_;
    *out = p->n->d;
    return S_OK;
}
static HRESULT WINAPI val_GetBoolean(IUnknown_ *iface, int *out)
{
    val_iface *p = (val_iface *)iface;
    if (!out) return E_POINTER;
    *out = 0;
    if (p->n->type != JV_BOOL) return E_ILLEGAL_METHOD_CALL_;
    *out = p->n->b;
    return S_OK;
}
static HRESULT WINAPI val_GetArray(IUnknown_ *iface, void **out)
{
    val_iface *p = (val_iface *)iface;
    if (!out) return E_POINTER;
    *out = NULL;
    if (p->n->type != JV_ARRAY) return E_ILLEGAL_METHOD_CALL_;
    p->n->a.lpVtbl = (void *)&arr_vtbl;
    node_addref(p->n);
    *out = &p->n->a;
    return S_OK;
}
static HRESULT WINAPI val_GetObject(IUnknown_ *iface, void **out)
{
    val_iface *p = (val_iface *)iface;
    if (!out) return E_POINTER;
    *out = NULL;
    if (p->n->type != JV_OBJECT) return E_ILLEGAL_METHOD_CALL_;
    p->n->o.lpVtbl = (void *)&obj_vtbl;
    node_addref(p->n);
    *out = &p->n->o;
    return S_OK;
}

/* ---- IJsonObject ---- */
static HRESULT WINAPI obj_QueryInterface(IUnknown_ *iface, const GUID *iid, void **out)
{ obj_iface *p = (obj_iface *)iface; return node_qi(p->n, p, iid, out); }
static ULONG WINAPI obj_AddRef(IUnknown_ *iface) { obj_iface *p = (obj_iface *)iface; node_addref(p->n); return (ULONG)p->n->ref; }
static ULONG WINAPI obj_Release(IUnknown_ *iface) { obj_iface *p = (obj_iface *)iface; jnode *n = p->n; node_release(n); return n ? (ULONG)n->ref : 0; }
static HRESULT WINAPI obj_GetIids(IInspectable_ *iface, ULONG *count, GUID **iids) { (void)iface; return inspect_iids(count, iids); }
static HRESULT WINAPI obj_GetRuntimeClassName(IInspectable_ *iface, HSTRING_ *out)
{ obj_iface *p = (obj_iface *)iface; return inspect_classname(class_name_w(p->n), out); }
static HRESULT WINAPI obj_GetTrustLevel(IInspectable_ *iface, TrustLevel_ *out) { (void)iface; return inspect_trust(out); }

static HRESULT WINAPI obj_GetNamedValue(IUnknown_ *iface, HSTRING_ name, void **out)
{
    obj_iface *p = (obj_iface *)iface;
    jnode *v;
    if (!out) return E_POINTER;
    *out = NULL;
    if (!name) return E_INVALIDARG;
    v = find_key(p->n, name);
    if (!v) return WEB_E_JSON_VALUE_NOT_FOUND_;
    v->v.lpVtbl = (void *)&val_vtbl;
    node_addref(v);
    *out = &v->v;
    return S_OK;
}
static HRESULT WINAPI obj_SetNamedValue(IUnknown_ *iface, HSTRING_ name, void *value)
{
    (void)iface; (void)name; (void)value;
    return E_NOTIMPL;
}
static HRESULT WINAPI obj_GetNamedObject(IUnknown_ *iface, HSTRING_ name, void **out)
{
    obj_iface *p = (obj_iface *)iface;
    jnode *v;
    if (!out) return E_POINTER;
    *out = NULL;
    if (!name) return E_INVALIDARG;
    v = find_key(p->n, name);
    if (!v) return WEB_E_JSON_VALUE_NOT_FOUND_;
    if (v->type != JV_OBJECT) return E_ILLEGAL_METHOD_CALL_;
    v->o.lpVtbl = (void *)&obj_vtbl;
    node_addref(v);
    *out = &v->o;
    return S_OK;
}
static HRESULT WINAPI obj_GetNamedArray(IUnknown_ *iface, HSTRING_ name, void **out)
{
    obj_iface *p = (obj_iface *)iface;
    jnode *v;
    if (!out) return E_POINTER;
    *out = NULL;
    if (!name) return E_INVALIDARG;
    v = find_key(p->n, name);
    if (!v) return WEB_E_JSON_VALUE_NOT_FOUND_;
    if (v->type != JV_ARRAY) return E_ILLEGAL_METHOD_CALL_;
    v->a.lpVtbl = (void *)&arr_vtbl;
    node_addref(v);
    *out = &v->a;
    return S_OK;
}
static HRESULT WINAPI obj_GetNamedString(IUnknown_ *iface, HSTRING_ name, HSTRING_ *out)
{
    obj_iface *p = (obj_iface *)iface;
    jnode *v;
    if (!out) return E_POINTER;
    *out = NULL;
    if (!name) return E_INVALIDARG;
    v = find_key(p->n, name);
    if (!v) return WEB_E_JSON_VALUE_NOT_FOUND_;
    if (v->type != JV_STRING) return E_ILLEGAL_METHOD_CALL_;
    return return_hstring(v->s ? v->s : L"", out);
}
static HRESULT WINAPI obj_GetNamedNumber(IUnknown_ *iface, HSTRING_ name, double *out)
{
    obj_iface *p = (obj_iface *)iface;
    jnode *v;
    if (!out) return E_POINTER;
    *out = 0;
    if (!name) return E_INVALIDARG;
    v = find_key(p->n, name);
    if (!v) return WEB_E_JSON_VALUE_NOT_FOUND_;
    if (v->type != JV_NUMBER) return E_ILLEGAL_METHOD_CALL_;
    *out = v->d;
    return S_OK;
}
static HRESULT WINAPI obj_GetNamedBoolean(IUnknown_ *iface, HSTRING_ name, int *out)
{
    obj_iface *p = (obj_iface *)iface;
    jnode *v;
    if (!out) return E_POINTER;
    *out = 0;
    if (!name) return E_INVALIDARG;
    v = find_key(p->n, name);
    if (!v) return WEB_E_JSON_VALUE_NOT_FOUND_;
    if (v->type != JV_BOOL) return E_ILLEGAL_METHOD_CALL_;
    *out = v->b;
    return S_OK;
}

/* ---- IJsonArray ---- */
static HRESULT WINAPI arr_QueryInterface(IUnknown_ *iface, const GUID *iid, void **out)
{ arr_iface *p = (arr_iface *)iface; return node_qi(p->n, p, iid, out); }
static ULONG WINAPI arr_AddRef(IUnknown_ *iface) { arr_iface *p = (arr_iface *)iface; node_addref(p->n); return (ULONG)p->n->ref; }
static ULONG WINAPI arr_Release(IUnknown_ *iface) { arr_iface *p = (arr_iface *)iface; jnode *n = p->n; node_release(n); return n ? (ULONG)n->ref : 0; }
static HRESULT WINAPI arr_GetIids(IInspectable_ *iface, ULONG *count, GUID **iids) { (void)iface; return inspect_iids(count, iids); }
static HRESULT WINAPI arr_GetRuntimeClassName(IInspectable_ *iface, HSTRING_ *out)
{ arr_iface *p = (arr_iface *)iface; return inspect_classname(class_name_w(p->n), out); }
static HRESULT WINAPI arr_GetTrustLevel(IInspectable_ *iface, TrustLevel_ *out) { (void)iface; return inspect_trust(out); }

static jnode *arr_at(arr_iface *p, UINT32 index)
{
    if (index >= p->n->count) return NULL;
    return p->n->items[index];
}
static HRESULT WINAPI arr_GetObjectAt(IUnknown_ *iface, UINT32 index, void **out)
{
    arr_iface *p = (arr_iface *)iface; jnode *v;
    if (!out) return E_POINTER; *out = NULL;
    v = arr_at(p, index);
    if (!v) return E_BOUNDS;
    if (v->type != JV_OBJECT) return E_ILLEGAL_METHOD_CALL_;
    v->o.lpVtbl = (void *)&obj_vtbl; node_addref(v); *out = &v->o; return S_OK;
}
static HRESULT WINAPI arr_GetArrayAt(IUnknown_ *iface, UINT32 index, void **out)
{
    arr_iface *p = (arr_iface *)iface; jnode *v;
    if (!out) return E_POINTER; *out = NULL;
    v = arr_at(p, index);
    if (!v) return E_BOUNDS;
    if (v->type != JV_ARRAY) return E_ILLEGAL_METHOD_CALL_;
    v->a.lpVtbl = (void *)&arr_vtbl; node_addref(v); *out = &v->a; return S_OK;
}
static HRESULT WINAPI arr_GetStringAt(IUnknown_ *iface, UINT32 index, HSTRING_ *out)
{
    arr_iface *p = (arr_iface *)iface; jnode *v;
    if (!out) return E_POINTER; *out = NULL;
    v = arr_at(p, index);
    if (!v) return E_BOUNDS;
    if (v->type != JV_STRING) return E_ILLEGAL_METHOD_CALL_;
    return return_hstring(v->s ? v->s : L"", out);
}
static HRESULT WINAPI arr_GetNumberAt(IUnknown_ *iface, UINT32 index, double *out)
{
    arr_iface *p = (arr_iface *)iface; jnode *v;
    if (!out) return E_POINTER; *out = 0;
    v = arr_at(p, index);
    if (!v) return E_BOUNDS;
    if (v->type != JV_NUMBER) return E_ILLEGAL_METHOD_CALL_;
    *out = v->d; return S_OK;
}
static HRESULT WINAPI arr_GetBooleanAt(IUnknown_ *iface, UINT32 index, int *out)
{
    arr_iface *p = (arr_iface *)iface; jnode *v;
    if (!out) return E_POINTER; *out = 0;
    v = arr_at(p, index);
    if (!v) return E_BOUNDS;
    if (v->type != JV_BOOL) return E_ILLEGAL_METHOD_CALL_;
    *out = v->b; return S_OK;
}

/* ---- IVector<IJsonValue> ---- */
static HRESULT WINAPI vec_QueryInterface(IUnknown_ *iface, const GUID *iid, void **out)
{ vec_iface *p = (vec_iface *)iface; return node_qi(p->n, p, iid, out); }
static ULONG WINAPI vec_AddRef(IUnknown_ *iface) { vec_iface *p = (vec_iface *)iface; node_addref(p->n); return (ULONG)p->n->ref; }
static ULONG WINAPI vec_Release(IUnknown_ *iface) { vec_iface *p = (vec_iface *)iface; jnode *n = p->n; node_release(n); return n ? (ULONG)n->ref : 0; }
static HRESULT WINAPI vec_GetIids(IInspectable_ *iface, ULONG *count, GUID **iids) { (void)iface; return inspect_iids(count, iids); }
static HRESULT WINAPI vec_GetRuntimeClassName(IInspectable_ *iface, HSTRING_ *out)
{ vec_iface *p = (vec_iface *)iface; return inspect_classname(class_name_w(p->n), out); }
static HRESULT WINAPI vec_GetTrustLevel(IInspectable_ *iface, TrustLevel_ *out) { (void)iface; return inspect_trust(out); }
static HRESULT WINAPI vec_GetAt(IUnknown_ *iface, UINT32 index, void **out)
{
    vec_iface *p = (vec_iface *)iface; jnode *v;
    if (!out) return E_POINTER; *out = NULL;
    if (index >= p->n->count) return E_BOUNDS;
    v = p->n->items[index]; v->v.lpVtbl = (void *)&val_vtbl; node_addref(v); *out = &v->v; return S_OK;
}
static HRESULT WINAPI vec_get_Size(IUnknown_ *iface, UINT32 *out)
{
    vec_iface *p = (vec_iface *)iface;
    if (!out) return E_POINTER; *out = p->n->count; return S_OK;
}
static HRESULT WINAPI vec_GetView(IUnknown_ *iface, void **out) { (void)iface; if (out) *out = NULL; return E_NOTIMPL; }
static HRESULT WINAPI vec_IndexOf(IUnknown_ *iface, void *element, UINT32 *index, BOOLEAN *out) { (void)iface; (void)element; if (index) *index = 0; if (out) *out = FALSE; return E_NOTIMPL; }
static HRESULT WINAPI vec_SetAt(IUnknown_ *iface, UINT32 index, void *value) { (void)iface; (void)index; (void)value; return E_NOTIMPL; }
static HRESULT WINAPI vec_InsertAt(IUnknown_ *iface, UINT32 index, void *value) { (void)iface; (void)index; (void)value; return E_NOTIMPL; }
static HRESULT WINAPI vec_RemoveAt(IUnknown_ *iface, UINT32 index) { (void)iface; (void)index; return E_NOTIMPL; }
static HRESULT WINAPI vec_Append(IUnknown_ *iface, void *value) { (void)iface; (void)value; return E_NOTIMPL; }
static HRESULT WINAPI vec_RemoveAtEnd(IUnknown_ *iface) { (void)iface; return E_NOTIMPL; }
static HRESULT WINAPI vec_Clear(IUnknown_ *iface) { (void)iface; return E_NOTIMPL; }
static HRESULT WINAPI vec_GetMany(IUnknown_ *iface, UINT32 start, UINT32 cap, void **items, UINT32 *out) { (void)iface; (void)start; (void)cap; (void)items; if (out) *out = 0; return E_NOTIMPL; }
static HRESULT WINAPI vec_ReplaceAll(IUnknown_ *iface, UINT32 count, void **items) { (void)iface; (void)count; (void)items; return E_NOTIMPL; }

/* ---- JSON parser ---- */
typedef struct { const WCHAR *p, *end; } parser;
static void skip_ws(parser *ps) { while (ps->p < ps->end && (*ps->p == L' ' || *ps->p == L'\t' || *ps->p == L'\n' || *ps->p == L'\r')) ps->p++; }
static jnode *parse_value(parser *ps);
static int hexval(WCHAR c)
{
    if (c >= L'0' && c <= L'9') return c - L'0';
    if (c >= L'a' && c <= L'f') return c - L'a' + 10;
    if (c >= L'A' && c <= L'F') return c - L'A' + 10;
    return -1;
}
static WCHAR *parse_string_raw(parser *ps)
{
    WCHAR *buf = NULL; size_t len = 0, cap = 0;
    if (ps->p >= ps->end || *ps->p != L'"') return NULL;
    ps->p++;
    append_w(&buf, &len, &cap, L"");
    if (!buf) return NULL;
    while (ps->p < ps->end) {
        WCHAR c = *ps->p++;
        if (c == L'"') return buf;
        if (c == L'\\') {
            WCHAR e;
            if (ps->p >= ps->end) { free(buf); return NULL; }
            e = *ps->p++;
            switch (e) {
            case L'"': case L'\\': case L'/': append_wc(&buf, &len, &cap, e); break;
            case L'b': append_wc(&buf, &len, &cap, L'\b'); break;
            case L'f': append_wc(&buf, &len, &cap, L'\f'); break;
            case L'n': append_wc(&buf, &len, &cap, L'\n'); break;
            case L'r': append_wc(&buf, &len, &cap, L'\r'); break;
            case L't': append_wc(&buf, &len, &cap, L'\t'); break;
            case L'u': {
                int i, v = 0, h;
                for (i = 0; i < 4; i++) {
                    if (ps->p >= ps->end || (h = hexval(*ps->p++)) < 0) { free(buf); return NULL; }
                    v = (v << 4) | h;
                }
                append_wc(&buf, &len, &cap, (WCHAR)v);
                break;
            }
            default: free(buf); return NULL;
            }
        } else if (c < 0x20) { free(buf); return NULL; }
        else append_wc(&buf, &len, &cap, c);
    }
    free(buf);
    return NULL;
}
static jnode *parse_value(parser *ps)
{
    skip_ws(ps);
    if (ps->p >= ps->end) return NULL;
    WCHAR c = *ps->p;
    if (c == L'"') {
        WCHAR *s = parse_string_raw(ps);
        jnode *n;
        if (!s) return NULL;
        n = node_new(JV_STRING); if (!n) { free(s); return NULL; }
        n->s = s; return n;
    }
    if (c == L'{') {
        jnode *n = node_new(JV_OBJECT);
        if (!n) return NULL;
        ps->p++;
        skip_ws(ps);
        if (ps->p < ps->end && *ps->p == L'}') { ps->p++; return n; }
        for (;;) {
            WCHAR *key; jnode *val;
            skip_ws(ps);
            key = parse_string_raw(ps);
            if (!key) { node_release(n); return NULL; }
            skip_ws(ps);
            if (ps->p >= ps->end || *ps->p != L':') { free(key); node_release(n); return NULL; }
            ps->p++;
            val = parse_value(ps);
            if (!val) { free(key); node_release(n); return NULL; }
            if (n->count == n->cap) {
                UINT32 nc = n->cap ? n->cap * 2 : 4;
                jnode **ni = (jnode **)realloc(n->items, nc * sizeof(*ni));
                WCHAR **nk = (WCHAR **)realloc(n->keys, nc * sizeof(*nk));
                if (!ni || !nk) { free(ni); free(nk); free(key); node_release(val); node_release(n); return NULL; }
                n->items = ni; n->keys = nk; n->cap = nc;
            }
            n->keys[n->count] = key; n->items[n->count] = val; n->count++;
            skip_ws(ps);
            if (ps->p < ps->end && *ps->p == L',') { ps->p++; continue; }
            if (ps->p < ps->end && *ps->p == L'}') { ps->p++; return n; }
            node_release(n); return NULL;
        }
    }
    if (c == L'[') {
        jnode *n = node_new(JV_ARRAY);
        if (!n) return NULL;
        ps->p++;
        skip_ws(ps);
        if (ps->p < ps->end && *ps->p == L']') { ps->p++; return n; }
        for (;;) {
            jnode *val = parse_value(ps);
            if (!val) { node_release(n); return NULL; }
            if (n->count == n->cap) {
                UINT32 nc = n->cap ? n->cap * 2 : 4;
                jnode **ni = (jnode **)realloc(n->items, nc * sizeof(*ni));
                if (!ni) { node_release(val); node_release(n); return NULL; }
                n->items = ni; n->cap = nc;
            }
            n->items[n->count++] = val;
            skip_ws(ps);
            if (ps->p < ps->end && *ps->p == L',') { ps->p++; continue; }
            if (ps->p < ps->end && *ps->p == L']') { ps->p++; return n; }
            node_release(n); return NULL;
        }
    }
    if (ps->end - ps->p >= 4 && !wcsncmp(ps->p, L"true", 4)) { jnode *n = node_new(JV_BOOL); if (n) n->b = 1; ps->p += 4; return n; }
    if (ps->end - ps->p >= 5 && !wcsncmp(ps->p, L"false", 5)) { jnode *n = node_new(JV_BOOL); if (n) n->b = 0; ps->p += 5; return n; }
    if (ps->end - ps->p >= 4 && !wcsncmp(ps->p, L"null", 4)) { jnode *n = node_new(JV_NULL); ps->p += 4; return n; }
    if (c == L'-' || (c >= L'0' && c <= L'9')) {
        const WCHAR *start = ps->p;
        WCHAR tmp[128]; size_t len; WCHAR *ep = NULL; double d;
        if (ps->p < ps->end && *ps->p == L'-') ps->p++;
        while (ps->p < ps->end && *ps->p >= L'0' && *ps->p <= L'9') ps->p++;
        if (ps->p < ps->end && *ps->p == L'.') { ps->p++; while (ps->p < ps->end && *ps->p >= L'0' && *ps->p <= L'9') ps->p++; }
        if (ps->p < ps->end && (*ps->p == L'e' || *ps->p == L'E')) {
            ps->p++;
            if (ps->p < ps->end && (*ps->p == L'+' || *ps->p == L'-')) ps->p++;
            while (ps->p < ps->end && *ps->p >= L'0' && *ps->p <= L'9') ps->p++;
        }
        len = (size_t)(ps->p - start);
        if (!len || len >= 128) return NULL;
        memcpy(tmp, start, len * sizeof(WCHAR)); tmp[len] = 0;
        d = wcstod(tmp, &ep);
        if (ep == tmp) return NULL;
        { jnode *n = node_new(JV_NUMBER); if (n) n->d = d; return n; }
    }
    return NULL;
}
static jnode *parse_json_wide(const WCHAR *s, UINT32 len)
{
    parser ps; jnode *n;
    ps.p = s; ps.end = s + len;
    n = parse_value(&ps);
    if (!n) return NULL;
    skip_ws(&ps);
    if (ps.p != ps.end) { node_release(n); return NULL; }
    return n;
}

/* ---- IJsonValueStatics ---- */
typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(IUnknown_*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(IUnknown_*);
    ULONG (STDMETHODCALLTYPE *Release)(IUnknown_*);
    HRESULT (STDMETHODCALLTYPE *GetIids)(IInspectable_*, ULONG*, GUID**);
    HRESULT (STDMETHODCALLTYPE *GetRuntimeClassName)(IInspectable_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetTrustLevel)(IInspectable_*, TrustLevel_*);
    HRESULT (STDMETHODCALLTYPE *Parse)(IUnknown_*, HSTRING_, void**);
    HRESULT (STDMETHODCALLTYPE *TryParse)(IUnknown_*, HSTRING_, void**, boolean*);
    HRESULT (STDMETHODCALLTYPE *CreateBooleanValue)(IUnknown_*, boolean, void**);
    HRESULT (STDMETHODCALLTYPE *CreateNumberValue)(IUnknown_*, DOUBLE, void**);
    HRESULT (STDMETHODCALLTYPE *CreateStringValue)(IUnknown_*, HSTRING_, void**);
} StaticsVtbl;

struct statics_obj { StaticsVtbl *lpVtbl; LONG ref; const WCHAR *class_name; };

static HRESULT WINAPI st_QueryInterface(IUnknown_ *iface, const GUID *iid, void **out)
{
    struct statics_obj *o = (struct statics_obj *)iface;
    if (!out) return E_POINTER;
    *out = NULL;
    if (IsEqualGUID(iid, &IID_IUnknown_) || IsEqualGUID(iid, &IID_IInspectable_) ||
        IsEqualGUID(iid, &IID_IAgileObject_) || IsEqualGUID(iid, &IID_IJsonValueStatics) ||
        IsEqualGUID(iid, &IID_IActivationFactory_)) {
        *out = iface;
        InterlockedIncrement(&o->ref);
        return S_OK;
    }
    return E_NOINTERFACE;
}
static ULONG WINAPI st_AddRef(IUnknown_ *iface) { struct statics_obj *o = (struct statics_obj *)iface; return (ULONG)InterlockedIncrement(&o->ref); }
static ULONG WINAPI st_Release(IUnknown_ *iface) { struct statics_obj *o = (struct statics_obj *)iface; return (ULONG)InterlockedDecrement(&o->ref); }
static HRESULT WINAPI st_GetIids(IInspectable_ *iface, ULONG *count, GUID **iids) { (void)iface; return inspect_iids(count, iids); }
static HRESULT WINAPI st_GetRuntimeClassName(IInspectable_ *iface, HSTRING_ *out)
{ struct statics_obj *o = (struct statics_obj *)iface; return inspect_classname(o->class_name, out); }
static HRESULT WINAPI st_GetTrustLevel(IInspectable_ *iface, TrustLevel_ *out) { (void)iface; return inspect_trust(out); }

static HRESULT WINAPI st_Parse(IUnknown_ *iface, HSTRING_ input, void **out)
{
    const WCHAR *raw; UINT32 len = 0; jnode *n;
    (void)iface;
    if (!out) return E_POINTER;
    *out = NULL;
    if (!input || !pWindowsGetStringRawBuffer) return E_INVALIDARG;
    raw = pWindowsGetStringRawBuffer(input, &len);
    if (!raw) return E_INVALIDARG;
    n = parse_json_wide(raw, len);
    if (!n) return WEB_E_INVALID_JSON_STRING_;
    n->v.lpVtbl = (void *)&val_vtbl;
    *out = &n->v;
    return S_OK;
}
static HRESULT WINAPI st_TryParse(IUnknown_ *iface, HSTRING_ input, void **result, boolean *succeeded)
{
    HRESULT hr = st_Parse(iface, input, result);
    if (succeeded) *succeeded = SUCCEEDED(hr);
    return S_OK;
}
static HRESULT WINAPI st_CreateBooleanValue(IUnknown_ *iface, boolean input, void **out)
{
    jnode *n;
    (void)iface;
    if (!out) return E_POINTER; *out = NULL;
    n = node_new(JV_BOOL); if (!n) return E_OUTOFMEMORY;
    n->b = !!input; n->v.lpVtbl = (void *)&val_vtbl; *out = &n->v; return S_OK;
}
static HRESULT WINAPI st_CreateNumberValue(IUnknown_ *iface, DOUBLE input, void **out)
{
    jnode *n;
    (void)iface;
    if (!out) return E_POINTER; *out = NULL;
    n = node_new(JV_NUMBER); if (!n) return E_OUTOFMEMORY;
    n->d = input; n->v.lpVtbl = (void *)&val_vtbl; *out = &n->v; return S_OK;
}
static HRESULT WINAPI st_CreateStringValue(IUnknown_ *iface, HSTRING_ input, void **out)
{
    const WCHAR *raw = input && pWindowsGetStringRawBuffer ? pWindowsGetStringRawBuffer(input, NULL) : L"";
    jnode *n;
    (void)iface;
    if (!out) return E_POINTER; *out = NULL;
    n = node_new(JV_STRING); if (!n) return E_OUTOFMEMORY;
    n->s = wcsdup_local(raw); if (!n->s) { node_release(n); return E_OUTOFMEMORY; }
    n->v.lpVtbl = (void *)&val_vtbl; *out = &n->v; return S_OK;
}
static const StaticsVtbl statics_vtbl = {
    st_QueryInterface, st_AddRef, st_Release,
    st_GetIids, st_GetRuntimeClassName, st_GetTrustLevel,
    st_Parse, st_TryParse, st_CreateBooleanValue, st_CreateNumberValue, st_CreateStringValue
};
static struct statics_obj g_jsonvalue_statics = { (StaticsVtbl *)&statics_vtbl, 1, L"Windows.Data.Json.JsonValue" };

/* Activation factory for JsonObject/JsonArray supports IActivationFactory only. */
typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(IUnknown_*, const GUID*, void**);
    ULONG (STDMETHODCALLTYPE *AddRef)(IUnknown_*);
    ULONG (STDMETHODCALLTYPE *Release)(IUnknown_*);
    HRESULT (STDMETHODCALLTYPE *GetIids)(IInspectable_*, ULONG*, GUID**);
    HRESULT (STDMETHODCALLTYPE *GetRuntimeClassName)(IInspectable_*, HSTRING_*);
    HRESULT (STDMETHODCALLTYPE *GetTrustLevel)(IInspectable_*, TrustLevel_*);
    HRESULT (STDMETHODCALLTYPE *ActivateInstance)(IUnknown_*, IInspectable_**);
} FactoryVtbl;
struct factory_obj { FactoryVtbl *lpVtbl; LONG ref; int type; const WCHAR *class_name; };
static HRESULT WINAPI fac_QueryInterface(IUnknown_ *iface, const GUID *iid, void **out)
{
    struct factory_obj *o = (struct factory_obj *)iface;
    if (!out) return E_POINTER; *out = NULL;
    if (IsEqualGUID(iid, &IID_IUnknown_) || IsEqualGUID(iid, &IID_IInspectable_) ||
        IsEqualGUID(iid, &IID_IAgileObject_) || IsEqualGUID(iid, &IID_IActivationFactory_)) {
        *out = iface; InterlockedIncrement(&o->ref); return S_OK;
    }
    return E_NOINTERFACE;
}
static ULONG WINAPI fac_AddRef(IUnknown_ *iface) { struct factory_obj *o = (struct factory_obj *)iface; return (ULONG)InterlockedIncrement(&o->ref); }
static ULONG WINAPI fac_Release(IUnknown_ *iface) { struct factory_obj *o = (struct factory_obj *)iface; return (ULONG)InterlockedDecrement(&o->ref); }
static HRESULT WINAPI fac_GetIids(IInspectable_ *iface, ULONG *c, GUID **i) { (void)iface; return inspect_iids(c, i); }
static HRESULT WINAPI fac_GetRuntimeClassName(IInspectable_ *iface, HSTRING_ *out)
{ struct factory_obj *o = (struct factory_obj *)iface; return inspect_classname(o->class_name, out); }
static HRESULT WINAPI fac_GetTrustLevel(IInspectable_ *iface, TrustLevel_ *out) { (void)iface; return inspect_trust(out); }
static HRESULT WINAPI fac_ActivateInstance(IUnknown_ *iface, IInspectable_ **out)
{
    struct factory_obj *o = (struct factory_obj *)iface;
    jnode *n;
    if (!out) return E_POINTER; *out = NULL;
    n = node_new(o->type); if (!n) return E_OUTOFMEMORY;
    n->v.lpVtbl = (void *)&val_vtbl;
    *out = (IInspectable_ *)&n->v;
    return S_OK;
}
static const FactoryVtbl factory_vtbl = {
    fac_QueryInterface, fac_AddRef, fac_Release,
    fac_GetIids, fac_GetRuntimeClassName, fac_GetTrustLevel, fac_ActivateInstance
};
static struct factory_obj g_obj_factory = { (FactoryVtbl *)&factory_vtbl, 1, JV_OBJECT, L"Windows.Data.Json.JsonObject" };
static struct factory_obj g_arr_factory = { (FactoryVtbl *)&factory_vtbl, 1, JV_ARRAY, L"Windows.Data.Json.JsonArray" };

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
    const WCHAR *name;
    if (!factory) return E_POINTER;
    *factory = NULL;
    if (!pWindowsCreateString) load_combase();
    if (!pWindowsGetStringRawBuffer || !classId) return E_NOTIMPL;
    name = pWindowsGetStringRawBuffer(classId, NULL);
    if (!name) return E_NOTIMPL;
    if (!wcscmp(name, L"Windows.Data.Json.JsonValue")) {
        *factory = &g_jsonvalue_statics;
        st_AddRef((IUnknown_ *)&g_jsonvalue_statics);
        return S_OK;
    }
    if (!wcscmp(name, L"Windows.Data.Json.JsonObject")) {
        *factory = &g_obj_factory;
        fac_AddRef((IUnknown_ *)&g_obj_factory);
        return S_OK;
    }
    if (!wcscmp(name, L"Windows.Data.Json.JsonArray")) {
        *factory = &g_arr_factory;
        fac_AddRef((IUnknown_ *)&g_arr_factory);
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
