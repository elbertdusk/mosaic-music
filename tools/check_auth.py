"""Check public provider flags without printing credentials or opening a session."""
import json
import re
import sys
from pathlib import Path
from urllib.request import Request, urlopen

settings = json.loads((Path(__file__).resolve().parents[1] / "config/dev.json").read_text())
url = settings["SUPABASE_URL"]
key = settings["SUPABASE_PUBLISHABLE_KEY"]
if not re.fullmatch(r"https://[a-z0-9]+\.supabase\.co", url) or not key.startswith("sb_publishable_"):
    sys.exit("Expected a Supabase project URL and publishable key")
request = Request(url + "/auth/v1/settings", headers={"apikey": key})
with urlopen(request, timeout=15) as response:
    flags = json.load(response)["external"]
active = {name for name, enabled in flags.items() if enabled}
print("Enabled:", ", ".join(sorted(active)) or "none")
if active != {"google"}:
    sys.exit("Pending Google-only configuration")
