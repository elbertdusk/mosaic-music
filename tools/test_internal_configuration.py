"""Public client packaging must be explicit and fail closed."""
import json
import unittest

from tools.android.configure_internal import android_options, public_config


class InternalConfigurationTest(unittest.TestCase):
    def setUp(self):
        self.config = {
            "GOOGLE_WEB_CLIENT_ID": "1-fixture.apps.googleusercontent.com",
            "SUPABASE_PUBLISHABLE_KEY": "sb_publishable_" + "x" * 24,
        }

    def test_minimum_firebase_configuration_matches_android_client(self):
        client = {
            "client_info": {
                "android_client_info": {"package_name": "app.elbertdusk.mosaic"},
                "mobilesdk_app_id": "1:1:android:aabb",
            },
            "api_key": [{"current_key": "AI" + "za" + "x" * 35}],
            "oauth_client": [{"client_id": self.config["GOOGLE_WEB_CLIENT_ID"], "client_type": 3}],
        }
        settings = {"project_info": {"project_number": "1", "project_id": "subtle-sublime-519102-r7"},
                    "client": [client]}
        web = self.config["GOOGLE_WEB_CLIENT_ID"]
        result = json.loads(android_options(json.dumps(settings), web))
        self.assertEqual(set(result), {"apiKey", "projectId", "appId", "messagingSenderId"})
        for invalid in [[], [client, client]]:
            with self.assertRaises(ValueError):
                android_options(json.dumps({**settings, "client": invalid}), web)
        with self.assertRaises(ValueError):
            android_options(json.dumps(settings), "2-fixture.apps.googleusercontent.com")
        client["oauth_client"][0]["client_id"] = "1-other.apps.googleusercontent.com"
        with self.assertRaises(ValueError):
            android_options(json.dumps(settings), web)
        client["oauth_client"] = []
        client["client_info"]["android_client_info"]["package_name"] = "example.test"
        with self.assertRaises(ValueError):
            android_options(json.dumps(settings), web)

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
