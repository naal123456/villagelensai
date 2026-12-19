from __future__ import annotations

import os
import unittest
from unittest.mock import Mock, patch

from api.app import _access_token, app
from api.live_camera import LIVE_SESSIONS_URL, MAX_OFFER_BYTES


OFFER = (
    "v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\nm=video 9 UDP/TLS/RTP/SAVPF 102\r\n"
    "a=rtpmap:102 H264/90000\r\n"
)
ANSWER = "v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 102\r\n"
HEADERS = {"X-VillageLens-Tester-ID": "a3", "X-VillageLens-Output-Language": "kn"}


class LiveCameraTests(unittest.TestCase):
    def setUp(self) -> None:
        app_settings = patch.dict(app.config, {
            "TESTING": True,
            "VILLAGELENS_ACCESS_CODE": "test-code",
            "VILLAGELENS_SESSION_SECRET": "test-secret",
        })
        app_settings.start()
        self.addCleanup(app_settings.stop)
        env = patch.dict(os.environ, {
            "VILLAGELENS_LIVE_CAMERA_ENABLED": "1",
            "VILLAGELENS_LIVE_CAMERA_MODEL": "gpt-live-1.2",
            "VILLAGELENS_LIVE_CAMERA_DELEGATE_MODEL": "gpt-6-luna",
            "OPENAI_API_KEY": "test-key",
        })
        env.start()
        self.addCleanup(env.stop)
        self.client = app.test_client()

    def sign_in(self) -> None:
        self.client.set_cookie("villagelens_access_v2", _access_token())

    def post(self, body: str | bytes = OFFER, **headers: str):
        return self.client.post(
            "/api/live-camera/session", data=body, content_type="application/sdp", headers=HEADERS | headers,
        )

    @patch("api.live_camera.requests.post")
    def test_off_by_default_and_requires_sign_in(self, upstream: Mock) -> None:
        self.assertEqual(self.post().status_code, 401)
        self.sign_in()
        with patch.dict(os.environ, {"VILLAGELENS_LIVE_CAMERA_ENABLED": ""}):
            config = self.client.get("/api/live-camera/config", headers=HEADERS)
            self.assertFalse(config.json["enabled"])
            self.assertEqual(self.post().status_code, 403)
        upstream.assert_not_called()

    @patch("api.live_camera.requests.post")
    def test_negotiates_video_with_server_controlled_language_and_no_storage(self, upstream: Mock) -> None:
        upstream.return_value.status_code = 201
        upstream.return_value.json.return_value = {
            "session": {"id": "live_example"}, "transport": {"type": "webrtc", "sdp": ANSWER}
        }
        self.sign_in()

        config = self.client.get("/api/live-camera/config", headers=HEADERS)
        self.assertEqual(config.json, {
            "enabled": True, "session_seconds": 60, "analysis_modes": ["instant", "think", "advanced"],
        })
        response = self.post()
        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json, {"sdp": ANSWER})
        self.assertEqual(response.headers["Cache-Control"], "no-store")
        self.assertEqual(upstream.call_args.args, (LIVE_SESSIONS_URL,))
        call = upstream.call_args.kwargs
        self.assertEqual(call["headers"], {"Authorization": "Bearer test-key"})
        self.assertFalse(call["allow_redirects"])
        self.assertEqual(call["json"]["transport"], {"type": "webrtc", "sdp": OFFER})
        settings = call["json"]["session"]
        self.assertEqual(settings["model"], "gpt-live-1.2")
        self.assertIn("Kannada", settings["instructions"])
        self.assertFalse(settings["store"])
        self.assertEqual(settings["delegation"]["responses"]["tool_choice"], "none")

    @patch("api.live_camera.requests.post")
    def test_selected_mode_controls_the_delegate_model_and_effort(self, upstream: Mock) -> None:
        self.sign_in()
        upstream.return_value.status_code = 201
        upstream.return_value.json.return_value = {"transport": {"type": "webrtc", "sdp": ANSWER}}
        for mode, model, effort in (("think", "gpt-6.2-sol", "medium"), ("advanced", "gpt-6.3-astra", "high")):
            with self.subTest(mode=mode):
                response = self.client.post(
                    f"/api/live-camera/session?mode={mode}", data=OFFER, content_type="application/sdp", headers=HEADERS,
                )
                self.assertEqual(response.status_code, 201)
                session = upstream.call_args.kwargs["json"]["session"]
                self.assertEqual(session["model"], "gpt-live-1.2")
                self.assertEqual(session["delegation"]["responses"]["model"], model)
                self.assertEqual(session["delegation"]["responses"]["reasoning"], {"effort": effort})
        upstream.reset_mock()
        response = self.client.post(
            "/api/live-camera/session?mode=unregistered", data=OFFER, content_type="application/sdp", headers=HEADERS,
        )
        self.assertEqual(response.json, {"error": "ANALYSIS_MODE_INVALID"})
        upstream.assert_not_called()

    @patch("api.live_camera.requests.post")
    def test_rejects_invalid_and_cross_origin_offers_before_opening_a_session(self, upstream: Mock) -> None:
        self.sign_in()
        self.assertEqual(self.post(Origin="https://other.example").status_code, 403)
        self.assertEqual(self.post("v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n").status_code, 400)
        self.assertEqual(self.post(b"0" * (MAX_OFFER_BYTES + 1)).status_code, 413)
        self.assertEqual(self.post(b"\xff").status_code, 400)
        upstream.assert_not_called()

    @patch("api.live_camera.requests.post")
    def test_provider_failure_is_generic(self, upstream: Mock) -> None:
        self.sign_in()
        upstream.return_value.status_code = 429
        upstream.return_value.json.return_value = {"error": {"message": "private example payload"}}
        with self.assertLogs("api.live_camera", level="WARNING") as log:
            response = self.post()
        self.assertEqual(response.status_code, 503)
        self.assertEqual(response.json, {"error": "LIVE_CAMERA_UNAVAILABLE"})
        self.assertNotIn("private example payload", str(log.output))
