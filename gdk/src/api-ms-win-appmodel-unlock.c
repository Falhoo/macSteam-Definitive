/* Experimental api-ms-win-appmodel-unlock-l1-1-0.dll replacement for Wine.
 * Xbox wdapp.exe imports IsDeveloperModeEnabled from this api-set. */
#include <windows.h>

__declspec(dllexport) HRESULT WINAPI IsDeveloperModeEnabled(BOOL *enabled)
{
    if (!enabled) return E_INVALIDARG;
    *enabled = TRUE;
    return S_OK;
}

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID reserved)
{
    (void)instance; (void)reserved;
    return TRUE;
}
