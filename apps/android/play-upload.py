#!/usr/bin/env python3
"""Lädt ein App-Paket (AAB) in den internen Test bei Google Play und gibt es dort frei.

Aufruf: play-upload.py Mail42.aab
Umgebung: PLAY_ACCESS_TOKEN (kurzlebig, aus der Anmeldung im Bau), MAIL42_BUILD (Laufnummer).
Der Track steht hier fest: Dieser Weg führt nie in den öffentlichen Store.
"""
import json
import os
import sys
import urllib.error
import urllib.request

PACKAGE = "de.klug.mail42"
TRACK = "internal"
HOST = "https://androidpublisher.googleapis.com"
APP = f"androidpublisher/v3/applications/{PACKAGE}"


def call(method, path, body=None, content_type="application/json"):
    request = urllib.request.Request(
        f"{HOST}/{path}",
        data=body,
        method=method,
        headers={
            "Authorization": f"Bearer {os.environ['PLAY_ACCESS_TOKEN']}",
            "Content-Type": content_type,
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=300) as response:
            return json.loads(response.read() or b"{}")
    except urllib.error.HTTPError as error:
        text = error.read().decode("utf-8", "replace")
        sys.exit(f"::error::Google Play lehnt ab ({method}, {error.code}): {' '.join(text.split())}")


def main():
    with open(sys.argv[1], "rb") as file:
        bundle = file.read()
    build = os.environ["MAIL42_BUILD"]

    edit = call("POST", f"{APP}/edits", b"{}")["id"]
    uploaded = call(
        "POST",
        f"upload/{APP}/edits/{edit}/bundles?uploadType=media",
        bundle,
        "application/octet-stream",
    )
    version = str(uploaded["versionCode"])
    if version != build:
        sys.exit(f"::error::Paket hat Version {version}, erwartet war {build}.")

    release = {
        "name": f"{version} (0.9.{version})",
        "versionCodes": [version],
        "status": "completed",
        "releaseNotes": [{"language": "de-DE", "text": f"Neue Testversion 0.9.{version}."}],
    }
    call(
        "PUT",
        f"{APP}/edits/{edit}/tracks/{TRACK}",
        json.dumps({"track": TRACK, "releases": [release]}).encode(),
    )
    call("POST", f"{APP}/edits/{edit}:commit", b"")
    print(f"0.9.{version} ist im internen Test freigegeben.")


if __name__ == "__main__":
    main()
