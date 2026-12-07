from __future__ import annotations

import base64
import json
import unittest
from collections import deque
from unittest.mock import MagicMock, patch

from api.app import TALK_PROFILE_COOKIE_NAME, _tester_link_token, app
from api.conversation import DEFAULT_VOICE_ID, _speech, _transcribe, same_origin, serve_turn


NN_VOICE = "test-voice-nn"
AKUL_VOICE = "test-voice-akul"
PILOT_ENV = {"VILLAGELENS_TALK_ENABLED": "1", "ELEVENLABS_API_KEY": "mock-speech",
             "OPENAI_API_KEY": "mock-translation", "NN_VOICE": NN_VOICE, "AKUL_VOICE": AKUL_VOICE}


def enroll(client, tester_id: str) -> None:
    client.post("/access/link", data={"token": _tester_link_token(tester_id)})


def provider_message(kind: str, **fields: object) -> str:
    return json.dumps({"message_type": kind, **fields})


class BrowserTurn:
    def __init__(self, frames: list[str | bytes]) -> None:
        self.frames = deque(frames)
        self.messages: list[dict | bytes] = []

    def receive(self, *, timeout: float) -> str | bytes:
        return self.frames.popleft()

    def send(self, message: str | bytes) -> None:
        self.messages.append(json.loads(message) if isinstance(message, str) else message)


class ConversationTests(unittest.TestCase):
    def test_feature_defaults_to_disabled_and_requires_an_enrolled_browser(self) -> None:
        with patch.dict(app.config, VILLAGELENS_ACCESS_CODE="test-code",
                        VILLAGELENS_SESSION_SECRET="test-signing-secret"):
            client = app.test_client()
            self.assertEqual(client.get("/api/talk/config").status_code, 401)
            self.assertEqual(client.post("/access", data={"tester": "a3", "code": "test-code"}).status_code, 303)
            with patch.dict("os.environ", {"VILLAGELENS_TALK_ENABLED": "0"}):
                self.assertEqual(client.get("/api/talk/config?tester=a3").get_json(), {"enabled": False})
            with patch.dict("os.environ", PILOT_ENV):
                needs_enrollment = {"enabled": False, "enrollment_required": True}
                self.assertEqual(client.get("/api/talk/config?tester=a3").get_json(), needs_enrollment)
                for tester_id in ("a1", "a7"):
                    enroll(client, tester_id)
                    self.assertEqual(client.get(f"/api/talk/config?tester={tester_id}").get_json(), {"enabled": False})
                    self.assertEqual(client.get("/api/talk/config?tester=a6").get_json(), needs_enrollment)
                enroll(client, "a3")
                self.assertEqual(client.get("/api/talk/config").get_json(), {"enabled": True})
                self.assertEqual(client.get("/api/talk/config?tester=a3").get_json(), {"enabled": True})
                self.assertEqual(client.get("/api/talk/config?tester=a6").get_json(), needs_enrollment)
                cookie = client.get_cookie(TALK_PROFILE_COOKIE_NAME, path="/api/talk/")
                client.set_cookie(TALK_PROFILE_COOKIE_NAME, cookie.value.replace(".a3.", ".a6."), path="/api/talk/")
                self.assertEqual(client.get("/api/talk/config?tester=a3").get_json(), needs_enrollment)
                response = client.get("/a/?tester=a3")
                self.assertEqual(response.status_code, 200)
                response.close()

    def test_socket_origin_is_checked(self) -> None:
        self.assertTrue(same_origin("https://villagelensai.com", "villagelensai.com"))
        self.assertTrue(same_origin("http://localhost:8080", "localhost:8080"))
        self.assertFalse(same_origin("http://villagelensai.com", "villagelensai.com"))
        self.assertFalse(same_origin("https://unrelated.example", "villagelensai.com"))
        self.assertFalse(same_origin("", "villagelensai.com"))

    @patch("api.app.serve_turn")
    @patch("flask_sock.Server")
    def test_turn_route_keeps_the_access_gate_and_rejects_cross_origin(
        self, server: MagicMock, serve: MagicMock,
    ) -> None:
        server.return_value.mode = "werkzeug"
        upgrade = {"Connection": "Upgrade", "Upgrade": "websocket", "Origin": "http://localhost"}
        with patch.dict(app.config, VILLAGELENS_ACCESS_CODE="test-code",
                        VILLAGELENS_SESSION_SECRET="test-signing-secret"), patch.dict("os.environ", PILOT_ENV):
            client = app.test_client()
            url = "/api/talk/turn?source=ary&target=en"
            self.assertEqual(client.get(url, headers=upgrade).status_code, 401)
            server.assert_not_called()
            for tester_id, voice in (("a3", NN_VOICE), ("a6", AKUL_VOICE), ("a7", "")):
                enroll(client, tester_id)
                self.assertEqual(client.get(url + "&tester=a6", headers=upgrade).status_code, 200)
                self.assertEqual(serve.call_args.args[1:3], ("ary", "en"))
                self.assertEqual(serve.call_args.kwargs["profile_voice_id"], voice)
            enroll(client, "a6")
            client.get(url, headers={**upgrade, "Origin": "https://unrelated.example"})
            self.assertEqual(serve.call_args.kwargs["profile_voice_id"], "")

    @patch("api.conversation.connect")
    @patch("api.conversation.requests.post")
    def test_live_turn_relays_partial_text_then_translates_and_returns_audio(
        self, post: MagicMock, connect: MagicMock,
    ) -> None:
        first = b"\x00\x04" * 500
        last = b"\x01\x02" * 200
        browser = BrowserTurn([first, last, "finish"])
        upstream = connect.return_value.__enter__.return_value
        upstream.recv.side_effect = [
            provider_message("session_started"), TimeoutError(),
            provider_message("partial_transcript", text="¿Cuánto"),
            provider_message("committed_transcript", text="¿Cuánto cuesta?"),
        ]
        translated = MagicMock(status_code=200)
        audio = MagicMock(status_code=200, headers={"Content-Type": "audio/mpeg"})
        audio.iter_content.return_value = [b"ID3", b"\x01\x02"]
        post.side_effect = [translated, audio]
        audio.__enter__.return_value = audio
        with patch.dict("os.environ", {"ELEVENLABS_API_KEY": "mock-speech", "OPENAI_API_KEY": "mock-translation"}):
            serve_turn(browser, "es", "en", profile_voice_id=NN_VOICE, model="text-model",
                       response_text=lambda _: "How much is it?")

        self.assertEqual(browser.messages, [
            {"type": "ready", "seconds": 15}, {"type": "partial", "text": "¿Cuánto"},
            {"type": "processing"}, {"type": "transcript", "text": "¿Cuánto cuesta?"},
            {"type": "translation", "text": "How much is it?"}, b"ID3\x01\x02", {"type": "done"},
        ])
        upstream_frames = [json.loads(call.args[0]) for call in upstream.send.call_args_list]
        self.assertEqual([base64.b64decode(frame["audio_base_64"]) for frame in upstream_frames], [first, last])
        self.assertEqual([frame["commit"] for frame in upstream_frames], [False, True])
        self.assertIn("scribe_v3_live", connect.call_args.args[0])
        self.assertNotIn("mock-speech", connect.call_args.args[0])
        self.assertFalse(post.call_args_list[0].kwargs["json"]["store"])
        self.assertEqual(post.call_args_list[1].kwargs["json"]["language_code"], "en")
        self.assertIn(DEFAULT_VOICE_ID, post.call_args_list[1].args[0])

    @patch("api.conversation._transcribe")
    @patch("api.conversation._speech")
    @patch("api.conversation.requests.post")
    def test_outgoing_darija_is_requested_and_captions_survive_voice_failure(
        self, post: MagicMock, speech: MagicMock, transcribe: MagicMock,
    ) -> None:
        from api.conversation import TurnError

        transcribe.return_value = ("Where is the train station?", "en")
        post.return_value.status_code = 200
        speech.side_effect = TurnError("SPEECH_UNAVAILABLE")
        browser = BrowserTurn([])
        with patch.dict("os.environ", {"OPENAI_API_KEY": "mock-translation"}):
            serve_turn(browser, "en", "ary", profile_voice_id=AKUL_VOICE, model="text-model",
                       response_text=lambda _: "فين المحطة ديال التران؟")
        self.assertIn("Moroccan Arabic (Darija)", post.call_args.kwargs["json"]["instructions"])
        speech.assert_called_once_with("فين المحطة ديال التران؟", "ary", AKUL_VOICE)
        self.assertEqual(browser.messages[-2], {"type": "translation", "text": "فين المحطة ديال التران؟"})
        self.assertEqual(browser.messages[-1], {"type": "error", "code": "SPEECH_UNAVAILABLE"})

    @patch("api.conversation._transcribe")
    def test_disabled_or_unsupported_pairs_cannot_open_a_paid_session(self, transcribe: MagicMock) -> None:
        for voice, languages, code in (
            ("", ("en", "pt"), "TALK_UNAVAILABLE"),
            (NN_VOICE, ("es", "pt"), "INVALID_LANGUAGES"),
            (AKUL_VOICE, ("en", "unknown"), "INVALID_LANGUAGES"),
        ):
            browser = BrowserTurn([])
            serve_turn(browser, *languages, profile_voice_id=voice, model="text-model", response_text=lambda _: "")
            self.assertEqual(browser.messages, [{"type": "error", "code": code}])
        transcribe.assert_not_called()

    @patch("api.conversation.connect")
    def test_automatic_turn_uses_the_committed_detected_language(self, connect: MagicMock) -> None:
        browser = BrowserTurn([b"\x01\x02" * 400, "finish"])
        upstream = connect.return_value.__enter__.return_value
        upstream.recv.side_effect = [
            provider_message("session_started"), TimeoutError(),
            provider_message("committed_transcript", text="ನಿಲ್ದಾಣ ಎಲ್ಲಿದೆ?"),
            provider_message("committed_transcript_with_timestamps", text="ನಿಲ್ದಾಣ ಎಲ್ಲಿದೆ?", language_code="kan"),
        ]
        with patch.dict("os.environ", {"ELEVENLABS_API_KEY": "mock-speech"}):
            self.assertEqual(_transcribe(browser, "en", "auto"), ("ನಿಲ್ದಾಣ ಎಲ್ಲಿದೆ?", "kn"))
        self.assertIn("include_language_detection=true", connect.call_args.args[0])
        self.assertNotIn("language_code=", connect.call_args.args[0])

    @patch("api.conversation._transcribe")
    @patch("api.conversation._translate", return_value="test translation")
    @patch("api.conversation._speech", return_value=b"ID3")
    def test_automatic_turn_routes_each_detected_language_and_keeps_voice_roles(
        self, speech: MagicMock, translate: MagicMock, transcribe: MagicMock,
    ) -> None:
        for mine, other, reply, spoken, target, voice in (
            ("en", "auto", "", "es", "en", DEFAULT_VOICE_ID),
            ("en", "auto", "es", "en", "es", NN_VOICE),
            ("kn", "hi", "", "hi", "kn", DEFAULT_VOICE_ID),
            ("hi", "es", "", "hi", "es", NN_VOICE),
        ):
            with self.subTest(mine=mine, other=other, spoken=spoken):
                browser = BrowserTurn([])
                transcribe.return_value = ("test transcript", spoken)
                serve_turn(browser, "", "", profile_voice_id=NN_VOICE, model="text-model",
                           response_text=lambda _: "", my_language=mine, other_language=other, reply_language=reply)
                transcribe.assert_called_with(browser, mine, other)
                self.assertEqual(translate.call_args.args, ("test transcript", spoken, target))
                speech.assert_called_with("test translation", target, voice)
                self.assertEqual(browser.messages[0]["source"], spoken)
                self.assertEqual(browser.messages[-1], {"type": "done"})
        browser = BrowserTurn([])
        translate.reset_mock()
        transcribe.return_value = ("test transcript", "en")
        serve_turn(browser, "", "", profile_voice_id=NN_VOICE, model="text-model", response_text=lambda _: "",
                   other_language="auto")
        translate.assert_not_called()
        self.assertEqual(browser.messages[-1], {"type": "error", "code": "CHOOSE_OTHER_LANGUAGE"})

    @patch("api.conversation.requests.post")
    def test_kannada_and_hindi_output_select_compatible_speech_models(self, post: MagicMock) -> None:
        response = post.return_value.__enter__.return_value
        response.status_code = 200
        response.headers = {"Content-Type": "audio/mpeg"}
        response.iter_content.return_value = [b"ID3"]
        with patch.dict("os.environ", {"ELEVENLABS_API_KEY": "mock-speech"}):
            for text, target, model_id in (
                ("ನಮಸ್ಕಾರ", "kn", "eleven_v3"),
                ("नमस्ते", "hi", "eleven_flash_v2_5"),
            ):
                with self.subTest(target=target):
                    self.assertEqual(_speech(text, target, NN_VOICE), b"ID3")
                    self.assertEqual(post.call_args.kwargs["json"], {
                        "text": text, "model_id": model_id, "language_code": target,
                    })
