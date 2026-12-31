"""Offline CLI checks. No local configuration or external service access."""
import base64
from contextlib import redirect_stdout
from io import BytesIO, StringIO
import json
import os
import unittest
from unittest.mock import patch
from urllib.error import HTTPError

import check_auth as cli


def response(data):
    body = BytesIO(json.dumps(data).encode())
    body.status = 200
    return body


def token(role="authenticated"):
    claims = json.dumps({"role": role, "iss": cli.ORIGIN + "/auth/v1"}).encode()
    return "test." + base64.urlsafe_b64encode(claims).decode().rstrip("=") + ".test"


GOOGLE = {"external": {"google": True, "email": False}}


class CheckAuth(unittest.TestCase):
    def run_cli(self, args, responses, role="authenticated"):
        env = {"SUPABASE_PUBLISHABLE_KEY": "sb_publishable_fixture", "MOSAIC_USER_JWT": token(role)}
        output = StringIO()
        with patch.dict(os.environ, env, clear=True), patch.object(cli, "build_opener") as factory:
            send = factory.return_value.open
            send.side_effect = responses
            with redirect_stdout(output):
                status = cli.main(args)
            for marker in [*env.values(), "private-data"]:
                self.assertNotIn(marker, output.getvalue())
            for call in factory.call_args_list:
                self.assertIsInstance(call.args[0], cli.NoRedirect)
                self.assertIsNone(call.args[0].redirect_request())
            return status, [call.args[0] for call in send.call_args_list]

    def test_auth_only(self):
        status, requests = self.run_cli([], [response(GOOGLE)])
        self.assertEqual(status, 0)
        self.assertEqual(len(requests), 1)
        self.assertEqual(requests[0].full_url, cli.ORIGIN + "/auth/v1/settings")
        self.assertFalse(requests[0].has_header("Authorization"))

    def test_media(self):
        catalogs = [response({"provider": provider, "kind": kind,
                              "items": [{"id": "test", "title": "private-data"}]})
                    for provider, kind in (("audius", "track"), ("youtube", "video"))]
        profile = {"id": "owner", "name": "private-data", "handle": "test",
                   "photo": "https://example.com/private-data", "track_count": 1}
        catalogs.extend([
            response({"items": [profile]}),
            response({"items": [{"title": "private-data", "artist": profile}], "next_offset": None}),
        ])
        status, requests = self.run_cli(["--media"], [response(GOOGLE), *catalogs])
        self.assertEqual(status, 0)
        self.assertEqual(len(requests), 5)
        for req in requests[1:]:
            self.assertEqual(req.full_url, cli.ORIGIN + "/functions/v1/mosaic-media")
            self.assertTrue(req.has_header("Authorization"))
            self.assertEqual(req.get_method(), "POST")

    def test_stop_before_media(self):
        for data, role in [
            ({"external": {"google": True, "email": True}}, "authenticated"),
            ({"external": {"google": "true"}}, "authenticated"),
            (GOOGLE, "service_role"),
        ]:
            status, requests = self.run_cli(["--media"], [response(data)], role)
            self.assertEqual((status, len(requests)), (1, 1))

    def test_reject_redirect_error_or_missing_results(self):
        for failure in [HTTPError(cli.ORIGIN, 307, "private-data", {}, None),
                        ValueError("private-data"), response({"items": []})]:
            status, requests = self.run_cli(["--media"], [response(GOOGLE), failure])
            self.assertEqual((status, len(requests)), (1, 2))
