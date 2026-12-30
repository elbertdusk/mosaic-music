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


def public_config(source):
    def unique(pairs):
        if len(dict(pairs)) != len(pairs):
            raise ValueError("Duplicate setting")
        return dict(pairs)

    if len(source) > 1024:
        raise ValueError("Oversized settings file")
    settings = json.loads(source, object_pairs_hook=unique)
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


def package(template, config, output, digest):
    for path in [template, config, output]:
        if path.resolve().is_relative_to(ROOT):
            raise ValueError("Use private paths outside the repository")
    if template.stat().st_size > 250 << 20 or config.stat().st_size > 1024:
        raise ValueError("Unexpected input size")
    with template.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != digest:
            raise ValueError("Template digest mismatch")
    data = public_config(config.read_bytes())
    with ZipFile(template) as src:
        names = set(src.namelist())
        required = {"AndroidManifest.xml", "classes.dex", "assets/flutter_assets/assets/brand/monogram.svg"}
        for abi in ["arm64-v8a", "armeabi-v7a"]:
            required.update(f"lib/{abi}/{lib}.so" for lib in ("libapp", "libflutter"))
        if not required <= names or ASSET in names or len(names) != len(src.namelist()):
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
    print("Private settings added. Sign and verify this APK before installing.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("template", "config", "output"):
        parser.add_argument(arg, type=Path)
    parser.add_argument("digest")
    args = parser.parse_args()
    try:
        package(args.template, args.config, args.output, args.digest)
    except (ValueError, OSError) as error:
        raise SystemExit(f"Configuration failed ({type(error).__name__}). Verify inputs.") from None
