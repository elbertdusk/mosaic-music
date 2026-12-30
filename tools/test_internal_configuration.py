"""Public client packaging must be explicit and fail closed."""
import json
import unittest

from tools.android.configure_internal import public_config


class InternalConfigurationTest(unittest.TestCase):
    def setUp(self):
        self.config = {
            "GOOGLE_WEB_CLIENT_ID": "1-fixture.apps.googleusercontent.com",
            "SUPABASE_PUBLISHABLE_KEY": "sb_publishable_" + "x" * 24,
        }

    def test_schema(self):
        self.assertEqual(json.loads(public_config(json.dumps(self.config))), self.config)

    def test_unknown_ambiguous_and_privileged_input(self):
        for sample in (
            {},
            {**self.config, "GOOGLE_WEB_CLIENT_ID": ""},
            {**self.config, "SUPABASE_PUBLISHABLE_KEY": "invalid"},
            {**self.config, "GOOGLE_WEB_CLIENT_ID": ["unexpected"]},
            {**self.config, "extra": "unexpected"},
            {"nested": self.config},
        ):
            with self.assertRaises(ValueError):
                public_config(json.dumps(sample))
        for text in ('{"name":1,"name":2}', ' ' * 1025):
            with self.assertRaises(ValueError):
                public_config(text)
