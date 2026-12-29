"""Set the reversed iOS client scheme from private Dart build settings."""
import argparse
import json
import os
from pathlib import Path
import re
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SETTINGS = ROOT / "ios" / "Flutter" / "LocalGoogle.xcconfig"
CLIENT = re.compile(r"[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com")


def configure(source, target):
    config = json.loads(source.read_bytes())
    values = [config[key] for key in ("GOOGLE_WEB_CLIENT_ID", "GOOGLE_IOS_CLIENT_ID")]
    if not all(CLIENT.fullmatch(value) and len(value) <= 255 for value in values):
        raise ValueError
    web, ios = values
    if web == ios or web.split("-")[0] != ios.split("-")[0]:
        raise ValueError
    scheme = ".".join(reversed(ios.split(".")))
    contents = "MOSAIC_GOOGLE_SCHEME = " + scheme + "\n"
    if target.exists() and not target.read_text().startswith("MOSAIC_GOOGLE_SCHEME = "):
        raise ValueError
    with tempfile.TemporaryDirectory(dir=target.parent) as directory:
        draft = Path(directory) / "config"
        draft.write_text(contents, encoding="ascii")
        draft.chmod(0o600)
        os.replace(draft, target)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("config", type=Path, nargs="?", default=ROOT / "config" / "dev.json")
    args = parser.parse_args()
    try:
        configure(args.config, SETTINGS)
    except Exception:
        print("Check the private web and iOS client settings. No changes made.")
        return 1
    print("Updated the ignored iOS Google URL scheme.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
