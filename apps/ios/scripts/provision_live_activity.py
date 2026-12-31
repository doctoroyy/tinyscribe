#!/usr/bin/env python3
"""Register TinyScribe bundle IDs and prepare Ad Hoc / App Store profiles."""
import argparse
import base64
import datetime as dt
import json
import os
from pathlib import Path
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com"
BUNDLES = {
    "com.doctoroyy.tinyscribe": "TinyScribe",
    "com.doctoroyy.tinyscribe.widgets": "TinyScribe Live Activity",
}
PROFILE_TYPES = {"adhoc": "IOS_APP_ADHOC", "app-store": "IOS_APP_STORE"}


class APIError(RuntimeError):
    def __init__(self, status, body):
        super().__init__(f"App Store Connect HTTP {status}: {body}")
        self.status = status


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def ecdsa_raw(der):
    if len(der) < 8 or der[0] != 0x30:
        raise ValueError("Invalid ECDSA signature")
    offset = 2 if der[1] < 128 else 2 + (der[1] & 0x7F)
    result = b""
    for _ in range(2):
        if der[offset] != 2:
            raise ValueError("Invalid ECDSA integer")
        length = der[offset + 1]
        value = der[offset + 2:offset + 2 + length].lstrip(b"\x00")
        if len(value) > 32:
            raise ValueError("Invalid ECDSA integer length")
        result += value.rjust(32, b"\x00")
        offset += 2 + length
    return result


class Client:
    def __init__(self, key_path):
        self.key_path = key_path
        self.key_id = os.environ.get("APP_STORE_CONNECT_API_KEY_ID", "")
        self.issuer = os.environ.get("APP_STORE_CONNECT_API_ISSUER_ID", "")
        if not self.key_id or not self.issuer or not key_path:
            raise SystemExit("App Store Connect API credentials are incomplete")
        self.token = ""
        self.issued = 0

    def get_token(self):
        now = int(time.time())
        if not self.token or now - self.issued > 300:
            header = b64(json.dumps({"alg": "ES256", "kid": self.key_id, "typ": "JWT"}).encode())
            payload = b64(json.dumps({"iss": self.issuer, "iat": now, "exp": now + 600,
                                      "aud": "appstoreconnect-v1"}).encode())
            message = f"{header}.{payload}".encode()
            signature = subprocess.check_output(
                ["openssl", "dgst", "-sha256", "-sign", self.key_path], input=message)
            self.token = message.decode() + "." + b64(ecdsa_raw(signature))
            self.issued = now
        return self.token

    def request(self, method, path, body=None):
        url = path if path.startswith(API + "/") else API + path
        if not url.startswith(API + "/"):
            raise ValueError("Unexpected App Store Connect URL")
        data = json.dumps(body).encode() if body is not None else None
        for attempt in range(4):
            req = urllib.request.Request(url, data=data, method=method, headers={
                "Authorization": "Bearer " + self.get_token(),
                "Content-Type": "application/json",
            })
            try:
                with urllib.request.urlopen(req, timeout=60) as response:
                    raw = response.read()
                    return json.loads(raw) if raw else {}
            except urllib.error.HTTPError as error:
                body_text = error.read().decode(errors="replace")
                if method == "GET" and error.code in (429, 500, 502, 503, 504) and attempt < 3:
                    time.sleep(2 ** attempt)
                    continue
                raise APIError(error.code, body_text) from None
        raise RuntimeError("App Store Connect request failed")

    def list(self, path):
        items = []
        while path:
            response = self.request("GET", path)
            items.extend(response.get("data", []))
            path = response.get("links", {}).get("next")
        return items


def parse_date(value):
    return dt.datetime.fromisoformat(value.replace("Z", "+00:00"))


def is_valid(resource, now=None):
    now = now or dt.datetime.now(dt.timezone.utc)
    expiration = resource.get("attributes", {}).get("expirationDate")
    return bool(expiration) and parse_date(expiration) > now + dt.timedelta(days=1)


def ensure_bundle(client, identifier, name):
    query = urllib.parse.urlencode({"filter[identifier]": identifier, "limit": 200})

    def find():
        return next((item for item in client.list("/v1/bundleIds?" + query)
                     if item["attributes"]["identifier"] == identifier), None)

    existing = find()
    if existing:
        print(f"[Bundle ID] {identifier}: already registered")
        return existing
    try:
        created = client.request("POST", "/v1/bundleIds", {"data": {
            "type": "bundleIds",
            "attributes": {"identifier": identifier, "name": name, "platform": "IOS"},
        }})["data"]
        print(f"[Bundle ID] {identifier}: registered")
        return created
    except APIError as error:
        # Parallel Ad Hoc and TestFlight jobs may register the same identifier.
        if error.status == 409:
            existing = find()
            if existing:
                return existing
        raise


def reference(kind, identifier):
    return {"data": {"type": kind, "id": identifier}}


def references(kind, identifiers):
    return {"data": [{"type": kind, "id": identifier} for identifier in identifiers]}


def install_profile(profile):
    attrs = profile["attributes"]
    content = attrs.get("profileContent")
    uuid = attrs.get("uuid")
    if not content or not uuid:
        raise RuntimeError("Provisioning profile response has no content or UUID")
    decoded = base64.b64decode(content)
    home = Path.home()
    if sys.platform == "darwin":
        for directory in [
            home / "Library/MobileDevice/Provisioning Profiles",
            home / "Library/Developer/Xcode/UserData/Provisioning Profiles",
        ]:
            directory.mkdir(parents=True, exist_ok=True)
            (directory / f"{uuid}.mobileprovision").write_bytes(decoded)


def ensure_profile(client, identifier, bundle, profile_type, certificates, devices):
    bundle_key = bundle["id"]
    path = (f"/v1/bundleIds/{bundle_key}/profiles?" +
            urllib.parse.urlencode({"filter[profileType]": profile_type, "limit": 200}))
    prefix = f"TinyScribe CI {profile_type} {identifier}"
    cert_ids = {item["id"] for item in certificates}
    device_ids = {item["id"] for item in devices} if profile_type == "IOS_APP_ADHOC" else set()
    for profile in client.list(path):
        attrs = profile["attributes"]
        if (attrs.get("profileType") != profile_type or attrs.get("profileState") != "ACTIVE"
                or not is_valid(profile)):
            continue
        pid = profile["id"]
        linked_certs = {x["id"] for x in client.list(
            f"/v1/profiles/{pid}/certificates?fields%5Bcertificates%5D=certificateType&limit=200")}
        if not cert_ids.intersection(linked_certs):
            continue
        if profile_type == "IOS_APP_ADHOC":
            linked_devices = {x["id"] for x in client.list(f"/v1/profiles/{pid}/devices?limit=200")}
            if not device_ids.issubset(linked_devices):
                continue
        full = client.request("GET", f"/v1/profiles/{pid}")["data"]
        install_profile(full)
        print(f"[Profile] {identifier}: reused {profile_type} ({attrs.get('name')})")
        return full

    relationships = {
        "bundleId": reference("bundleIds", bundle_key),
        "certificates": references("certificates", sorted(cert_ids)),
    }
    if profile_type == "IOS_APP_ADHOC":
        relationships["devices"] = references("devices", sorted(device_ids))
    name = prefix + " " + dt.datetime.now(dt.timezone.utc).strftime("%Y%m%d%H%M%S") + "-" + os.urandom(3).hex()
    created = client.request("POST", "/v1/profiles", {"data": {
        "type": "profiles",
        "attributes": {"name": name, "profileType": profile_type},
        "relationships": relationships,
    }})["data"]
    install_profile(created)
    print(f"[Profile] {identifier}: created {profile_type}")
    return created


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("method", choices=["adhoc", "app-store", "register"])
    parser.add_argument("--key", default=os.environ.get("APP_STORE_CONNECT_API_KEY_PATH", ""))
    args = parser.parse_args()
    client = Client(args.key)
    bundles = {identifier: ensure_bundle(client, identifier, name)
               for identifier, name in BUNDLES.items()}
    if args.method == "register":
        return

    profile_type = PROFILE_TYPES[args.method]
    certificate_path = "/v1/certificates?" + urllib.parse.urlencode({
        "filter[certificateType]": "DISTRIBUTION,IOS_DISTRIBUTION",
        "fields[certificates]": "certificateType,expirationDate",
        "limit": 200,
    })
    certificates = [c for c in client.list(certificate_path) if is_valid(c)]
    devices = []
    if args.method == "adhoc":
        devices = [d for d in client.list("/v1/devices?limit=200")
                   if d["attributes"].get("status") == "ENABLED"
                   and d["attributes"].get("platform") in ("IOS", "UNIVERSAL")]
        if not devices:
            raise SystemExit("No enabled iOS devices are registered for Ad Hoc distribution")

    if not certificates:
        # Apple-managed cloud distribution certificates are not always exposed by
        # the REST API. Xcode's -allowProvisioningUpdates creates/matches their
        # profiles for the already registered app and extension bundle IDs.
        print("::notice::No API-visible distribution certificate; "
              "Xcode cloud signing will create or match profiles during signed export.")
        return

    for identifier, bundle in bundles.items():
        try:
            ensure_profile(client, identifier, bundle, profile_type, certificates, devices)
        except APIError as error:
            if error.status in (403, 409, 422):
                print(f"::warning::REST provisioning for {identifier} ({profile_type}) "
                      f"returned HTTP {error.status}; Xcode cloud signing will attempt the export.")
            else:
                raise


if __name__ == "__main__":
    main()
