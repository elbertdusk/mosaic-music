"""Check Firebase app identity locally. Never log the configuration payload."""

import argparse
import json
import plistlib
from pathlib import Path

PROJECT = "subtle-sublime-519102-r7"
IDENTIFIER = "app.elbertdusk.mosaic"


def android_matches(path):
    config = json.loads(path.read_bytes())
    return config["project_info"]["project_id"] == PROJECT and any(
        client["client_info"]["android_client_info"]["package_name"] == IDENTIFIER
        and bool(client["client_info"]["mobilesdk_app_id"])
        for client in config["client"]
    )


def ios_matches(path):
    config = plistlib.loads(path.read_bytes())
    return (
        config["PROJECT_ID"] == PROJECT
        and config["BUNDLE_ID"] == IDENTIFIER
        and bool(config["GOOGLE_APP_ID"])
    )


def check(directory):
    valid = True
    for name, matches in (
        ("google-services.json", android_matches),
        ("GoogleService-Info.plist", ios_matches),
    ):
        path = directory / name
        status = "missing"
        if path.is_file():
            try:
                status = "matched" if matches(path) else "mismatch"
            except Exception:
                # Parser diagnostics can include credential-bearing content.
                status = "invalid or unreadable"
        print(f"{name}: {status}")
        valid &= status == "matched"
    return valid


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="Private directory with both files")
    raise SystemExit(0 if check(parser.parse_args().directory) else 1)
