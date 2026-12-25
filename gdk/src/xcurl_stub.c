/* Experimental XCurl.dll stub (Xbox GDK libcurl).
 *
 * Minecraft Dungeons II's OnlineFix winmm proxy imports curl_easy_cleanup
 * from XCurl.dll at load time. This stub resolves that import so the loader
 * can be brought up in the disposable prefix; real online play needs the
 * game's actual XCurl.dll. Not a production networking implementation. */
#include <windows.h>

__declspec(dllexport) void curl_easy_cleanup(void *handle) { (void)handle; }
__declspec(dllexport) void *curl_easy_init(void) { return NULL; }
__declspec(dllexport) int curl_easy_setopt(void *handle, int option, ...) { (void)handle; (void)option; return 0; }
__declspec(dllexport) int curl_easy_perform(void *handle) { (void)handle; return 0; }
__declspec(dllexport) const char *curl_easy_strerror(int code) { (void)code; return "stub"; }
__declspec(dllexport) void curl_global_init(long flags) { (void)flags; }
__declspec(dllexport) void curl_global_cleanup(void) {}
