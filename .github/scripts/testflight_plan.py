"""Decide which TestFlight builds to upload and under which build number.

A push uploads the newest CHANGELOG.md section once it has a date, on each platform that does not have it yet. A manual
run uploads the checked-out commit as `<last build>.<run number>`, which sorts after the last release and before the
next one. Writes the outputs `version`, `build` and `platforms` (a JSON list) in GitHub Actions.
"""

import base64
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import Request, urlopen

from release_info import DATE, HEADER, release_info

API = "https://api.appstoreconnect.apple.com/v1/"
BUNDLE_ID = "wtf.stump.jackfield"
PLATFORMS = {"ios": "IOS", "macos": "MAC_OS"}
RELEASE = re.compile(r"(?P<version>\d+\.\d+\.\d+)-build-(?P<build>\d+)")


def last_release(changelog):
    """Return (version, build) of the newest dated section, skipping unreleased work above it."""
    for header in HEADER.finditer(changelog):
        release = RELEASE.fullmatch(header["version"])
        if release and DATE.fullmatch(header["status"] or ""):
            return release["version"], release["build"]
    raise ValueError("No dated MAJOR.MINOR.PATCH-build-N section found in CHANGELOG.md")


def plan(changelog, manual, run_number, uploaded):
    """Return (version, build, platforms). `uploaded(platform, version)` lists the build numbers Apple already has."""
    version, build = last_release(changelog)
    if manual:
        return version, f"{build}.{run_number}", list(PLATFORMS)
    if not release_info(changelog)[1]:
        return version, build, []
    missing = [name for name, platform in PLATFORMS.items()
               if not any(number.split(".")[0] == build for number in uploaded(platform, version))]
    return version, build, missing


def raw_signature(der):
    """Convert the DER ECDSA signature OpenSSL writes into the 64-byte form a JWT needs."""
    position, parts = 2, []
    for _ in range(2):
        length = der[position + 1]
        parts.append(int.from_bytes(der[position + 2:position + 2 + length], "big").to_bytes(32, "big"))
        position += 2 + length
    return b"".join(parts)


def token():
    def encode(data):
        return base64.urlsafe_b64encode(data).rstrip(b"=")

    now = int(time.time())
    header = {"alg": "ES256", "kid": os.environ["APPLE_API_KEY_ID"], "typ": "JWT"}
    claims = {"iss": os.environ["APPLE_API_ISSUER"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
    message = encode(json.dumps(header).encode()) + b"." + encode(json.dumps(claims).encode())
    with tempfile.NamedTemporaryFile() as key:
        key.write(base64.b64decode(os.environ["APPLE_API_KEY_BASE64"]))
        key.flush()
        der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key.name], input=message, capture_output=True,
                             check=True).stdout
    return (message + b"." + encode(raw_signature(der))).decode()


def uploaded_builds():
    headers = {"Authorization": f"Bearer {token()}"}

    def get(path, **query):
        with urlopen(Request(f"{API}{path}?{urlencode(query)}", headers=headers), timeout=30) as response:
            return json.load(response)["data"]

    apps = [app["id"] for app in get("apps", **{"filter[bundleId]": BUNDLE_ID})
            if app["attributes"]["bundleId"] == BUNDLE_ID]
    if not apps:
        raise ValueError(f"App Store Connect has no app record for {BUNDLE_ID}")

    def uploaded(platform, version):
        return [build["attributes"]["version"] for build in get("builds", **{
            "filter[app]": apps[0], "filter[preReleaseVersion.platform]": platform,
            "filter[preReleaseVersion.version]": version, "limit": 200})]

    return uploaded


def main():
    changelog = Path("CHANGELOG.md").read_text(encoding="utf-8")
    manual = os.environ["GITHUB_EVENT_NAME"] == "workflow_dispatch"
    try:
        if not manual and not release_info(changelog)[1]:
            print("::notice::The newest CHANGELOG.md section has no release date, so nothing goes to TestFlight.")
            version, build, platforms = "", "", []
        else:
            names = ("APPLE_TEAM_ID", "CSC_LINK", "CSC_KEY_PASSWORD", "MACOS_PROVISIONING_PROFILE_BASE64",
                     "MACOS_WIDGETS_PROVISIONING_PROFILE_BASE64", "APPLE_API_KEY_BASE64", "APPLE_API_KEY_ID",
                     "APPLE_API_ISSUER")
            if missing := [name for name in names if not os.environ.get(name)]:
                raise ValueError(f"TestFlight uploads are not configured. Missing: {' '.join(missing)}")
            version, build, platforms = plan(changelog, manual, os.environ["GITHUB_RUN_NUMBER"], uploaded_builds())
            print(f"::notice::{version} ({build}): {', '.join(platforms) or 'already uploaded, nothing to do'}")
    except ValueError as error:
        print(f"::error::{error}")
        return 1
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as file:
        file.write(f"version={version}\nbuild={build}\nplatforms={json.dumps(platforms)}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
