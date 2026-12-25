#!/usr/bin/env python3
"""Point WinRT activation classes at the experimental native shim DLLs.

Usage: patch-registry.py <prefix-dir>
Edits <prefix>/system.reg in place. Stop wineserver before running.
"""
import os
import sys

prefix = sys.argv[1]
reg_path = os.path.join(prefix, "system.reg")

mapping = {
    "Windows.Data.Json.JsonValue": r"C:\windows\system32\windows.data.json.dll",
    "Windows.Data.Json.JsonObject": r"C:\windows\system32\windows.data.json.dll",
    "Windows.Data.Json.JsonArray": r"C:\windows\system32\windows.data.json.dll",
    "Windows.Management.Deployment.PackageManager": r"C:\windows\system32\windows.applicationmodel.dll",
}

lines = open(reg_path, encoding="utf-8", errors="surrogateescape").read().splitlines(True)
changed = 0
for kind in ("Software", "Software\\\\Wow6432Node"):
    for cls, dll in mapping.items():
        header = f"[{kind}\\\\Microsoft\\\\WindowsRuntime\\\\ActivatableClassId\\\\{cls}]"
        start = next((i for i, line in enumerate(lines) if line.startswith(header)), None)
        if start is None:
            continue
        for i in range(start + 1, len(lines)):
            if lines[i].startswith("["):
                break
            if lines[i].startswith('"DllPath"='):
                new = '"DllPath"="' + dll.replace("\\", "\\\\") + '"\n'
                if lines[i] != new:
                    lines[i] = new
                    changed += 1
                break

# Standard COM AppxFactory class used by wdapp.exe (32-bit/64-bit PE).
clsid = "{5842A140-FF9F-4166-8F5C-62F5B7B0C781}"
cls_dll = r"C:\\windows\\system32\\windows.applicationmodel.dll"
for kind in ("Software\\\\Classes\\\\CLSID\\\\" + clsid,
             "Software\\\\Classes\\\\CLSID\\\\" + clsid + "\\\\InprocServer32"):
    header = f"[{kind}]"
    if any(line.startswith(header) for line in lines):
        continue
    if kind.endswith("InprocServer32"):
        lines.extend([
            f"[{kind}] 1798107498\n",
            f'@="{cls_dll}"\n',
            '"ThreadingModel"="Both"\n',
            "\n",
        ])
    else:
        lines.extend([
            f"[{kind}] 1798107498\n",
            '@="AppxFactory"\n',
            "\n",
        ])
    changed += 1

open(reg_path, "w", encoding="utf-8", errors="surrogateescape").writelines(lines)
print(f"registry entries updated: {changed}")
