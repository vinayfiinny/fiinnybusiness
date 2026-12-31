"""Prepares the Apple account for the KrishiDukan ERP iPhone app.

    python erp_ios_apple.py check             App ID registered? app created?
    python erp_ios_apple.py profile <file>    also writes the App Store profile

The App ID and the profile are made here when missing. The app itself can only
be created by hand in App Store Connect. Nothing else is touched, and nothing
about the account is printed: this repository's logs are public.
"""
import base64
import datetime
import os
import sys
import time

import jwt
import requests

BUNDLE_ID = "com.krishidukan.erp"
APP_NAME = "KrishiDukan ERP"
PROFILE_NAME = "KrishiDukan ERP AppStore"  # also in ios/ExportOptions.plist
API = "https://api.appstoreconnect.apple.com/v1/"


def call(method, path, body=None):
    token = jwt.encode(
        {"iss": os.environ["APPLE_ISSUER_ID"], "iat": int(time.time()),
         "exp": int(time.time()) + 600, "aud": "appstoreconnect-v1"},
        base64.b64decode(os.environ["APPLE_API_KEY_BASE64"]),
        algorithm="ES256", headers={"kid": os.environ["APPLE_KEY_ID"]})
    r = requests.request(method, API + path, json=body, timeout=60,
                         headers={"Authorization": "Bearer " + token})
    if not r.ok:
        errors = "; ".join(e.get("detail", e.get("title", "")) for e in r.json().get("errors", []))
        sys.exit(f"::error::Apple refused {method} {path.split('?')[0]} ({r.status_code}): {errors}")
    return r.json() if r.content else {}


def bundle():
    found = [b for b in call("GET", f"bundleIds?filter[identifier]={BUNDLE_ID}&limit=200")["data"]
             if b["attributes"]["identifier"] == BUNDLE_ID]  # the filter also matches longer ids
    if found:
        print("App ID is registered.")
        return found[0]["id"]
    made = call("POST", "bundleIds", {"data": {"type": "bundleIds", "attributes": {
        "identifier": BUNDLE_ID, "name": APP_NAME, "platform": "IOS"}}})
    print("App ID registered now.")
    return made["data"]["id"]


def app_exists():
    return any(a["attributes"]["bundleId"] == BUNDLE_ID
               for a in call("GET", f"apps?filter[bundleId]={BUNDLE_ID}&limit=200")["data"])


def profile(bundle_id, path):
    soon = (datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(days=7)).isoformat()
    for p in call("GET", "profiles?limit=200")["data"]:
        a = p["attributes"]
        if a["name"] != PROFILE_NAME:
            continue
        if a["profileState"] == "ACTIVE" and a["expirationDate"] > soon:
            print("App Store profile is ready.")
            break
        call("DELETE", "profiles/" + p["id"])  # our own profile, expired or invalid
    else:
        certs = [c["id"] for c in call("GET", "certificates?limit=200")["data"]
                 if c["attributes"]["certificateType"] in ("DISTRIBUTION", "IOS_DISTRIBUTION")
                 and c["attributes"]["expirationDate"] > soon]
        if not certs:
            sys.exit("::error::The Apple account has no valid distribution certificate.")
        a = call("POST", "profiles", {"data": {
            "type": "profiles",
            "attributes": {"name": PROFILE_NAME, "profileType": "IOS_APP_STORE"},
            "relationships": {
                "bundleId": {"data": {"type": "bundleIds", "id": bundle_id}},
                "certificates": {"data": [{"type": "certificates", "id": c} for c in certs]},
            }}})["data"]["attributes"]
        print("App Store profile created now.")
    with open(path, "wb") as f:
        f.write(base64.b64decode(a["profileContent"]))


identifier = bundle()
if sys.argv[1] == "profile":
    profile(identifier, sys.argv[2])
else:
    there = app_exists()
    with open(os.environ["GITHUB_OUTPUT"], "a") as f:
        f.write(f"app={str(there).lower()}\n")
    if there:
        print("The app exists in App Store Connect.")
    else:
        todo = f"Create the app first: App Store Connect > Apps > + > New App, bundle ID {BUNDLE_ID}."
        if os.environ.get("UPLOAD_ASKED") == "true":
            sys.exit("::error::" + todo)
        print("::warning::This build will not be uploaded. " + todo)
