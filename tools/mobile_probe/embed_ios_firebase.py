"""Include the ignored development Firebase plist only in private debug builds."""
import os
from pathlib import Path
from shutil import copyfile

from check_firebase import IDENTIFIER, ios_matches


def embed(source, destination, configuration, bundle):
    if configuration != "Debug" or not source.is_file():
        if destination.exists():
            raise ValueError("Unexpected configuration in product")
        return
    if bundle != IDENTIFIER or not ios_matches(source):
        raise ValueError("Firebase identity mismatch")
    destination.parent.mkdir(parents=True, exist_ok=True)
    copyfile(source, destination)


def main():
    name = "GoogleService-Info.plist"
    source = Path(os.environ["SRCROOT"]) / "Runner" / name
    resources = Path(os.environ["TARGET_BUILD_DIR"]) / os.environ["UNLOCALIZED_RESOURCES_FOLDER_PATH"]
    try:
        embed(source, resources / name, os.environ["CONFIGURATION"],
              os.environ["PRODUCT_BUNDLE_IDENTIFIER"])
    except Exception:
        # Never emit plist data, filesystem paths or parser errors.
        raise SystemExit("Check Firebase app identity and rebuild from a clean product directory.") from None


if __name__ == "__main__":
    main()
