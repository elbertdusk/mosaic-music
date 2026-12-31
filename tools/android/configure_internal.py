"""Insert public client settings into a verified Mosaic internal ARM template.

The output is unsigned. Sign and verify it with Android build-tools before use.
The configuration and APKs must stay outside the repository.
"""
import argparse
import copy
import hashlib
import json
from pathlib import Path
import re
from zipfile import ZipFile, ZIP_DEFLATED

ASSET = "assets/flutter_assets/mosaic.mobile.json"
ROOT = Path(__file__).resolve().parents[2]


def unique_fields(pairs):
    if len(dict(pairs)) != len(pairs):
        raise ValueError("Duplicate setting")
    return dict(pairs)


def public_config(source):
    if len(source) > 1024:
        raise ValueError("Oversized settings file")
    settings = json.loads(source, object_pairs_hook=unique_fields)
    fields = {
        "SUPABASE_PUBLISHABLE_KEY": r"sb_publishable_[a-zA-Z0-9_-]{20,128}",
        "GOOGLE_WEB_CLIENT_ID": r"[0-9]+-[a-zA-Z0-9_-]+\.apps\.googleusercontent\.com",
    }
    if not isinstance(settings, dict) or set(settings) != set(fields):
        raise ValueError("Expected only public mobile settings")
    for name, pattern in fields.items():
        value = settings[name]
        if not isinstance(value, str) or len(value) > 255 or not re.fullmatch(pattern, value):
            raise ValueError("Unexpected mobile setting")
    return json.dumps(settings, separators=(",", ":")).encode("ascii")


FIREBASE = 'assets/flutter_assets/mosaic.firebase.json'


def android_options(payload, web):
    config = json.loads(payload, object_pairs_hook=unique_fields)
    project = config["project_info"]
    sender = project["project_number"]
    if project["project_id"] != "subtle-sublime-519102-r7" or not web.startswith(sender + "-"):
        raise ValueError("Wrong Firebase project")
    matches = [c for c in config["client"] if
               c["client_info"]["android_client_info"]["package_name"] == "app.elbertdusk.mosaic"]
    if len(matches) != 1:
        raise ValueError("Wrong Android app")
    client = matches[0]
    web_ids = {entry["client_id"] for entry in client.get("oauth_client", [])
               if entry.get("client_type") == 3}
    if web_ids and web not in web_ids:
        raise ValueError("Wrong Google web client")
    app = client["client_info"]["mobilesdk_app_id"]
    key = client["api_key"][0]["current_key"]
    if not (re.fullmatch(r"1:[0-9]+:android:[0-9a-f]+", app) and app.split(":")[1] == sender
            and re.fullmatch(r"AIza[A-Za-z0-9_-]{35}", key)):
        raise ValueError("Invalid Firebase app")
    return json.dumps(dict(projectId=project["project_id"], messagingSenderId=sender,
                           apiKey=key, appId=app), separators=(",", ":")).encode("ascii")


def package(template, config, output, digest, firebase=None):
    for path in [template, config, output]:
        if path.resolve().is_relative_to(ROOT):
            raise ValueError("Use private paths outside the repository")
    if template.stat().st_size > 250 << 20 or config.stat().st_size > 1024:
        raise ValueError("Unexpected input size")
    with template.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != digest:
            raise ValueError("Template digest mismatch")
    data = public_config(config.read_bytes())
    options = None
    if firebase:
        if firebase.stat().st_size > 512000:
            raise ValueError("Unexpected Firebase export")
        options = android_options(firebase.read_bytes(), json.loads(data)["GOOGLE_WEB_CLIENT_ID"])
    with ZipFile(template) as src:
        names = set(src.namelist())
        required = {"AndroidManifest.xml", "classes.dex", "assets/flutter_assets/assets/brand/monogram.svg"}
        for abi in ["arm64-v8a", "armeabi-v7a"]:
            required.update(f"lib/{abi}/{lib}.so" for lib in ("libapp", "libflutter"))
        if not required <= names or FIREBASE in names or ASSET in names or len(names) != len(src.namelist()):
            raise ValueError("Invalid ARM template")
        if sum(i.file_size for i in src.infolist()) > 768 << 20 or src.testzip():
            raise ValueError("Invalid template archive")
        for abi in ("arm64-v8a", "armeabi-v7a"):
            if b"mosaic.mobile.json" not in src.read(f"lib/{abi}/libapp.so"):
                raise ValueError("Missing internal client loader")
        with ZipFile(output, "x") as out:
            for original in src.infolist():
                if re.fullmatch(r"META-INF/(?:MANIFEST\.MF|[^/]+\.(?:RSA|SF|DSA|EC))",
                                original.filename, flags=re.I):
                    continue
                entry = copy.copy(original)
                entry.extra = b""
                if not entry.compress_type:
                    # Keep direct mappings aligned on devices with 16 KiB pages.
                    alignment = 16384 if entry.filename.endswith(".so") else 4
                    offset = out.fp.tell() + 30 + len(entry.filename.encode())
                    if offset % alignment:
                        pad = (-(offset + 4)) % alignment
                        entry.extra = b"\xff\xff" + pad.to_bytes(2, "little") + bytes(pad)
                out.writestr(entry, src.read(original))
            out.writestr(ASSET, data, compress_type=ZIP_DEFLATED)
            if options:
                out.writestr(FIREBASE, options, compress_type=ZIP_DEFLATED)
    print("Private settings added. Sign and verify this APK before installing.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("template", "config", "output"):
        parser.add_argument(arg, type=Path)
    parser.add_argument("digest")
    parser.add_argument("--firebase", type=Path)
    args = parser.parse_args()
    try:
        package(args.template, args.config, args.output, args.digest, args.firebase)
    except (ValueError, OSError, KeyError, IndexError, TypeError, AttributeError) as error:
        raise SystemExit(f"Configuration failed ({type(error).__name__}). Verify inputs.") from None
