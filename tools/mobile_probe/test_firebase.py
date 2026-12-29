import io
import json
import plistlib
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

from check_firebase import IDENTIFIER, PROJECT, check
from embed_ios_firebase import embed


class FirebaseIdentityTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.android = self.root / "google-services.json"
        self.ios = self.root / "GoogleService-Info.plist"

    def configure(self, android_package=IDENTIFIER, ios_project=PROJECT):
        client = {
            "android_client_info": {"package_name": android_package},
            "mobilesdk_app_id": "sample-only",
        }
        self.android.write_text(json.dumps({
            "project_info": {"project_id": PROJECT},
            "client": [{"client_info": client}],
        }))
        self.ios.write_bytes(plistlib.dumps({
            "PROJECT_ID": ios_project,
            "BUNDLE_ID": IDENTIFIER,
            "GOOGLE_APP_ID": "sample-only",
        }))

    def assert_result(self, expected):
        output = io.StringIO()
        with redirect_stdout(output):
            self.assertEqual(check(self.root), expected)
        self.assertNotIn("sample-only", output.getvalue())

    def test_missing_files(self):
        self.assert_result(False)

    def test_both_clients_match(self):
        self.configure()
        self.assert_result(True)

    def test_wrong_app_or_project(self):
        self.configure(android_package="com.example.wrong")
        self.assert_result(False)
        self.configure(ios_project="wrong-project")
        self.assert_result(False)

    def test_invalid_input_is_redacted(self):
        self.android.write_text("sample-only")
        self.ios.write_text("<sample-only")
        self.assert_result(False)

    def test_debug_only_embedding(self):
        product = self.root / "Runner.app" / self.ios.name
        embed(self.ios, product, "Debug", IDENTIFIER)
        self.assertFalse(product.exists())
        self.configure()
        embed(self.ios, product, "Release", IDENTIFIER)
        self.assertFalse(product.exists())
        embed(self.ios, product, "Debug", IDENTIFIER)
        self.assertEqual(product.read_bytes(), self.ios.read_bytes())
        with self.assertRaises(ValueError):
            embed(self.ios, product, "Release", IDENTIFIER)

    def test_reject_wrong_firebase_project_before_embedding(self):
        product = self.root / "Runner.app" / self.ios.name
        self.configure(ios_project="different-project")
        with self.assertRaises(ValueError):
            embed(self.ios, product, "Debug", IDENTIFIER)
        self.assertFalse(product.exists())
