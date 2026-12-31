"""Check Mosaic dev provider flags and, optionally, authenticated metadata."""
import base64
import getpass
import json
import os
from pathlib import Path
import re
import sys
from urllib.error import HTTPError
from urllib.request import HTTPRedirectHandler, Request, build_opener
import warnings


ORIGIN = "https://axtmeyundmvaunyfxkjt.supabase.co"
CONFIG = Path(__file__).resolve().parents[1] / "config/dev.json"


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def publishable_key():
    key = os.environ.get("SUPABASE_PUBLISHABLE_KEY")
    if key is None:
        settings = json.loads(CONFIG.read_text(encoding="utf-8"))
        if settings["SUPABASE_URL"] != ORIGIN:
            raise ValueError
        key = settings["SUPABASE_PUBLISHABLE_KEY"]
    if not re.fullmatch(r"sb_publishable_[A-Za-z0-9_-]+", key):
        raise ValueError
    return key


def user_token():
    token = os.environ.get("MOSAIC_USER_JWT")
    if token is None:
        with warnings.catch_warnings():
            warnings.simplefilter("error", getpass.GetPassWarning)
            token = getpass.getpass("Development user access token (hidden): ")
    if not re.fullmatch(r"[\w-]+\.[\w-]+\.[\w-]+", token, re.ASCII):
        raise ValueError
    # Only guard against submitting the wrong credential. Supabase verifies it.
    payload = token.split(".")[1]
    claims = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
    if claims.get("iss") != ORIGIN + "/auth/v1" or claims.get("role") != "authenticated":
        raise ValueError
    return token


def request(key, provider=None, token=None, **catalog):
    if provider is None:
        req = Request(ORIGIN + "/auth/v1/settings")
    else:
        data = json.dumps({"provider": provider, **(catalog or {"query": "music"})}).encode()
        req = Request(ORIGIN + "/functions/v1/mosaic-media", data=data)
        req.add_header("Content-Type", "application/json")
        req.add_unredirected_header("Authorization", "Bearer " + token)
    req.add_unredirected_header("apikey", key)
    with build_opener(NoRedirect()).open(req, timeout=15) as response:
        if response.status != 200:
            raise ValueError
        return json.load(response)


def main(args):
    if args not in ([], ["--media"]):
        print("Usage: python3 tools/check_auth.py [--media]")
        return 2
    stage = "Development configuration"
    try:
        key = publishable_key()
        stage = "Google-only Auth settings"
        flags = request(key)["external"]
        if flags.get("google") is not True or any(
            enabled is not False for name, enabled in flags.items() if name != "google"
        ):
            raise ValueError
        print(stage, "PASS")
        if args:
            stage = "Development user access token"
            token = user_token()
            for provider, kind in (("audius", "track"), ("youtube", "video")):
                stage = provider + " metadata"
                result = request(key, provider, token)
                items = result["items"]
                if (result["provider"] != provider or result["kind"] != kind
                        or not isinstance(items, list) or not 1 <= len(items) <= 10
                        or not all(item["id"] and item["title"] for item in items)):
                    raise ValueError
                print(stage, "PASS")
            stage = "Artist profiles"
            profiles = request(key, "audius", token, query="music", kind="artist")["items"]
            artist = next(item for item in profiles
                          if item["name"] and item["id"] and item["handle"]
                          and (item.get("photo") or "").startswith("https://")
                          and (item.get("track_count") or 0) > 0)
            print(stage, "PASS")
            stage = "Creator track ownership"
            page = request(key, "audius", token, id=artist["id"], kind="artistTracks", offset=0)
            if not page["items"] or page["next_offset"] not in (None, 25):
                raise ValueError
            for song in page["items"]:
                if (song["artist"]["id"] != artist["id"] or not song["title"]
                        or "stream" in song or "url" in song):
                    raise ValueError
            print(stage, "PASS")
    except HTTPError as error:
        print(stage, "FAIL", "HTTP", int(error.code))
        error.close()
        return 1
    except (Exception, KeyboardInterrupt):
        # Request, provider and parsing errors may contain sensitive details.
        print(stage, "FAIL")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
