#!/usr/bin/env python3
"""Create/refresh the offline Xodus identity fixture in a Wine prefix.

Usage: make-fixture.py <prefix-dir> [hash] [xuid] [gamertag] [store-id] [sku-id]
"""
import base64
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import time

prefix = sys.argv[1]
account_hash = (sys.argv[2] if len(sys.argv) > 2 else "0123456789abcdef").lower()
xuid = sys.argv[3] if len(sys.argv) > 3 else "1234567890123456"
gamertag = sys.argv[4] if len(sys.argv) > 4 else "OfflineProbe"
store_id = (sys.argv[5] if len(sys.argv) > 5 else os.environ.get("GDK_STORE_ID", "9AAAAAAAAAAA")).strip()
sku_id = (sys.argv[6] if len(sys.argv) > 6 else os.environ.get("GDK_SKU_ID", "0001")).strip()
if len(store_id) != 12 or len(sku_id) != 4:
    sys.exit("store id must be 12 chars and sku id 4 chars")

if not (8 <= len(account_hash) <= 64) or any(c not in "0123456789abcdef" for c in account_hash):
    sys.exit("account hash must be 8-64 lowercase hex characters")

base = os.path.join(prefix, "drive_c", "users", "crossover", "AppData", "Local",
                    "Xodus Nexus", "offline-identity", account_hash)
os.makedirs(base, exist_ok=True)

# Windows FILETIME: 100ns ticks since 1601-01-01 UTC.
saved_at = int((time.time() + 11644473600) * 10_000_000)
privileges = "185 188 189 190 196 198 203 207 208 209 220 247 252 254 255"
identity = "\n".join([
    "schema=1",
    f"xuid={xuid}",
    "ageGroup=3",
    f"savedAt={saved_at}",
    f"gamertag={gamertag}",
    f"modernGamertag={gamertag}",
    "modernGamertagSuffix=1234",
    f"uniqueModernGamertag={gamertag}#1234",
    f"privileges={privileges}",
]) + "\n"
with open(os.path.join(base, "identity.txt"), "w", newline="\n") as f:
    f.write(identity)

endpoints = {
    "SignaturePolicies": [{"Version": 1, "MaxBodyBytes": 1024}],
    "EndPoints": [{
        "Protocol": "https",
        "Host": "service.example.invalid",
        "Path": "/api",
        "RelyingParty": "https://service.example.invalid/",
        "TokenType": "JWT",
        "SignaturePolicyIndex": 0,
    }],
}
for name in ("endpoints-default.json", "endpoints-current.json"):
    with open(os.path.join(base, name), "w", newline="\n") as f:
        json.dump(endpoints, f, separators=(",", ":"))

# Offline signed Store receipt fixture. The runtime still verifies the RS256
# receipt, SHA-1 certificate thumbprint, nonce, product/SKU and expiry.
nonce = "offline-license-fixture-nonce"
license_dir = os.path.join(prefix, "drive_c", "users", "crossover", "AppData", "Local",
                           "Xodus Nexus", "offline-license")
os.makedirs(license_dir, exist_ok=True)

def b64url(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).decode().rstrip("=")

def write(name: str, data: str) -> None:
    with open(os.path.join(license_dir, name), "w", newline="\n") as f:
        f.write(data)

with tempfile.TemporaryDirectory(prefix="gdk-license-") as tmp:
    key_path = os.path.join(tmp, "key.pem")
    cert_path = os.path.join(tmp, "cert.pem")
    der_path = os.path.join(tmp, "cert.der")
    subprocess.run(["openssl", "genrsa", "-out", key_path, "2048"],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["openssl", "req", "-new", "-x509", "-key", key_path, "-out", cert_path,
                    "-days", "365", "-sha256", "-subj", "/CN=Offline License Fixture"],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["openssl", "x509", "-in", cert_path, "-outform", "DER", "-out", der_path],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    with open(der_path, "rb") as f:
        der = f.read()
    cert_id = hashlib.sha1(der).hexdigest().upper()
    end_date = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + 365 * 86400))
    claim = {
        "tokenVersion": 1,
        "certificateId": cert_id,
        "customDeveloperString": nonce,
        "licensableProducts": [{
            "productId": store_id,
            "skuId": sku_id,
            "endDate": end_date,
        }],
    }
    claim_b64 = base64.b64encode(json.dumps(claim, separators=(",", ":")).encode()).decode()
    now = int(time.time())
    header_b64 = b64url(json.dumps({"alg": "RS256", "typ": "JWT"}, separators=(",", ":")).encode())
    payload_b64 = b64url(json.dumps({
        "iss": "LicensingFD",
        "aud": "SDK/ISV",
        "exp": now + 3600,
        "nbf": now - 60,
        "LicenseTokenClaim": claim_b64,
    }, separators=(",", ":")).encode())
    signing_input = f"{header_b64}.{payload_b64}".encode()
    signature = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key_path],
                               input=signing_input, check=True, stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL).stdout
    write("receipt.jwt", f"{header_b64}.{payload_b64}.{b64url(signature)}")
    write("nonce.txt", nonce)
    write("cert.json", json.dumps({
        "certificate": base64.b64encode(der).decode(),
    }, separators=(",", ":")))
    write("metadata.json", json.dumps({
        "Products": [{
            "ProductId": store_id,
            "ProductType": "Game",
            "LocalizedProperties": [{"ProductTitle": "Offline Fixture", "Language": "en-US"}],
            "DisplaySkuAvailabilities": [{
                "Sku": {"SkuId": sku_id, "Properties": {"IsTrial": False}},
            }],
        }],
    }, separators=(",", ":")))

print(base)
print(license_dir)
