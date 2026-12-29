import json
import tempfile
import unittest
from pathlib import Path

from configure_ios_signin import configure


class NativeClientSetupTest(unittest.TestCase):
    def test_private_scheme_and_invalid_inputs(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "settings.json"
            target = Path(directory) / "LocalGoogle.xcconfig"
            web = "1-web.apps.googleusercontent.com"
            ios = "1-mobile.apps.googleusercontent.com"

            def apply(value):
                source.write_text(json.dumps({
                    "GOOGLE_WEB_CLIENT_ID": web,
                    "GOOGLE_IOS_CLIENT_ID": value,
                }))
                configure(source, target)

            apply(ios)
            expected = "MOSAIC_GOOGLE_SCHEME = com.googleusercontent.apps.1-mobile\n"
            self.assertEqual(target.read_text(), expected)
            for invalid in ("", web, ios + "\nFOO = BAR", "2-" + ios):
                with self.assertRaises(ValueError):
                    apply(invalid)
                self.assertEqual(target.read_text(), expected)

