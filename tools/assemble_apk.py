"""Recover CI's debug APK from bounded, individually downloaded ZIP parts."""
import argparse
from contextlib import ExitStack
from hashlib import sha256
import gzip
import os
from pathlib import Path
import re
import shutil
import tempfile
from zipfile import ZipFile


def assemble(source, target):
    parts = sorted(source.glob("mosaic-part*.zip"))
    if not 1 <= len(parts) <= 6:
        raise ValueError("Expected one to six part archives from a single build")
    digest = sha256()
    expected = None
    with tempfile.TemporaryDirectory(dir=target.parent) as work, ExitStack() as resources:
        combined = resources.enter_context(tempfile.TemporaryFile(dir=work))
        for index, path in enumerate(parts):
            stem = f"part{index:02d}"
            with ZipFile(path) as archive:
                if path.stem != f"mosaic-{stem}" or sorted(archive.namelist()) != [stem, "sha256"]:
                    raise ValueError("Unexpected or missing part")
                if archive.getinfo("sha256").file_size > 128 or archive.getinfo(stem).file_size > 28 << 20:
                    raise ValueError("Oversized archive entry")
                checksum = archive.read("sha256").strip().decode("ascii")
                if not re.fullmatch("[a-f0-9]{64}", checksum) or expected not in (None, checksum):
                    raise ValueError("Parts from different builds")
                expected = checksum
                with archive.open(stem) as chunk:
                    shutil.copyfileobj(chunk, combined)
        combined.seek(0)
        output = Path(work) / "build.apk"
        with gzip.GzipFile(fileobj=combined, mode="rb") as apk, output.open("wb") as file:
            while block := apk.read(1 << 20):
                if file.tell() + len(block) > 768 << 20:
                    raise ValueError("Unexpected APK size")
                digest.update(block)
                file.write(block)
        if digest.hexdigest() != expected:
            raise ValueError("APK checksum mismatch")
        with ZipFile(output) as apk:
            required = {"AndroidManifest.xml", "classes.dex",
                        "assets/flutter_assets/assets/brand/monogram.svg",
                        "lib/arm64-v8a/libflutter.so"}
            if not required.issubset(apk.namelist()) or apk.testzip():
                raise ValueError("Incomplete Flutter APK")
        # Link atomically without replacing any previous artifact.
        os.link(output, target)
    return digest.hexdigest()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("target", type=Path)
    args = parser.parse_args()
    print("APK SHA-256", assemble(args.source, args.target))
