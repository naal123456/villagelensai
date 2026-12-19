from __future__ import annotations

import base64
import json
import unittest
from collections import deque
from unittest.mock import MagicMock, patch

from api.app import app
from api.conversation import DEFAULT_VOICE_ID, TurnError, _speech, _transcribe, same_origin, serve_turn


PILOT_ENV = {"VILLAGELENS_TALK_ENABLED": "1", "ELEVENLABS_API_KEY": "mock-speech",
             "OPENAI_API_KEY": "mock-translation"}


def provider_message(kind: str, **fields: object) -> str:
    return json.dumps({"message_type": kind, **fields})


class BrowserTurn:
    def __init__(self, frames: list[str | bytes]) -> None:
        self.frames = deque(frames)
        self.messages: list[dict | bytes] = []

    def receive(self, *, timeout: float) -> str | bytes | None:
        return self.frames.popleft() if self.frames else None

    def send(self, message: str | bytes) -> None:
        self.messages.append(json.loads(message) if isinstance(message, str) else message)


class ConversationTests(unittest.TestCase):
    def test_feature_defaults_off_and_uses_normal_reader_access_for_all_ten_testers(self) -> None:
        with patch.dict(app.config, VILLAGELENS_ACCESS_CODE="test-code",
                        VILLAGELENS_SESSION_SECRET="test-signing-secret"):
            client = app.test_client()
            self.assertEqual(client.get("/api/talk/config?tester=a3").status_code, 401)
            self.assertEqual(client.post("/access", data={"tester": "a3", "code": "test-code"}).status_code, 303)
            with patch.dict("os.environ", {"VILLAGELENS_TALK_ENABLED": "0"}):
                self.assertEqual(client.get("/api/talk/config?tester=a3").get_json(),
                                 {"enabled": False, "deferred_target": False})
            with patch.dict("os.environ", PILOT_ENV):
                for number in range(1, 11):
                    tester_id = f"a{number}"
                    with self.subTest(tester=tester_id):
                        client = app.test_client()
                        response = client.post("/access", data={"tester": tester_id, "code": "test-code"})
                        self.assertEqual(response.status_code, 303)
                        self.assertNotIn("villagelens_talk_profile", "".join(response.headers.getlist("Set-Cookie")))
                        self.assertEqual(client.get(f"/api/talk/config?tester={tester_id}").get_json(),
                                         {"enabled": True, "deferred_target": True})
                self.assertEqual(client.get("/api/talk/config?tester=a11").get_json(),
                                 {"enabled": False, "deferred_target": False})
                self.assertEqual(client.get("/api/talk/config").get_json(),
                                 {"enabled": True, "deferred_target": True})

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
            for tester_id in ("a1", "a3", "a6", "a7", "a10"):
                client.post("/access", data={"tester": tester_id, "code": "test-code"})
                self.assertEqual(client.get(f"{url}&tester={tester_id}", headers=upgrade).status_code, 200)
                self.assertEqual(serve.call_args.args[1:3], ("ary", "en"))
                self.assertTrue(serve.call_args.kwargs["allowed"])
            client.get(url, headers=upgrade)
            self.assertTrue(serve.call_args.kwargs["allowed"])
            client.get("/api/talk/turn?my_language=hi&other_language=auto&translate_to=hi", headers=upgrade)
            self.assertEqual(serve.call_args.kwargs["translate_to"], "hi")
            client.get("/api/talk/turn?my_language=en&other_language=auto&defer_target=1", headers=upgrade)
            self.assertTrue(serve.call_args.kwargs["defer_target"])
            client.get(f"{url}&tester=a11", headers=upgrade)
            self.assertFalse(serve.call_args.kwargs["allowed"])
            client.get(f"{url}&tester=a6", headers={**upgrade, "Origin": "https://unrelated.example"})
            self.assertFalse(serve.call_args.kwargs["allowed"])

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
            serve_turn(browser, "es", "en", allowed=True, model="text-model",
                       reasoning_effort="low", response_text=lambda _: "How much is it?")

        self.assertEqual(browser.messages, [
            {"type": "ready", "seconds": 15}, {"type": "partial", "text": "¿Cuánto"},
            {"type": "processing"}, {"type": "transcript", "text": "¿Cuánto cuesta?"},
            {"type": "translation", "text": "How much is it?", "target": "en"}, b"ID3\x01\x02", {"type": "done"},
        ])
        upstream_frames = [json.loads(call.args[0]) for call in upstream.send.call_args_list]
        self.assertEqual([base64.b64decode(frame["audio_base_64"]) for frame in upstream_frames], [first, last])
        self.assertEqual([frame["commit"] for frame in upstream_frames], [False, True])
        self.assertIn("scribe_v3_live", connect.call_args.args[0])
        self.assertNotIn("mock-speech", connect.call_args.args[0])
        translation_request = post.call_args_list[0].kwargs["json"]
        self.assertEqual(translation_request["model"], "text-model")
        self.assertEqual(translation_request["reasoning"], {"effort": "low"})
        self.assertFalse(post.call_args_list[0].kwargs["json"]["store"])
        self.assertEqual(post.call_args_list[1].kwargs["json"]["language_code"], "en")
        self.assertIn(DEFAULT_VOICE_ID, post.call_args_list[1].args[0])

    @patch("api.conversation._transcribe")
    @patch("api.conversation._speech")
    @patch("api.conversation.requests.post")
    def test_outgoing_darija_is_requested_and_captions_survive_voice_failure(
        self, post: MagicMock, speech: MagicMock, transcribe: MagicMock,
    ) -> None:
        transcribe.return_value = ("Where is the train station?", "en")
        post.return_value.status_code = 200
        speech.side_effect = TurnError("SPEECH_UNAVAILABLE")
        browser = BrowserTurn([])
        with patch.dict("os.environ", {"OPENAI_API_KEY": "mock-translation"}):
            serve_turn(browser, "en", "ary", allowed=True, model="text-model",
                       response_text=lambda _: "فين المحطة ديال التران؟")
        self.assertIn("Moroccan Arabic (Darija)", post.call_args.kwargs["json"]["instructions"])
        speech.assert_called_once_with("فين المحطة ديال التران؟", "ary")
        self.assertEqual(browser.messages[-2], {"type": "translation", "text": "فين المحطة ديال التران؟", "target": "ary"})
        self.assertEqual(browser.messages[-1], {"type": "error", "code": "SPEECH_UNAVAILABLE"})

    @patch("api.conversation._transcribe")
    def test_disabled_or_unsupported_pairs_cannot_open_a_paid_session(self, transcribe: MagicMock) -> None:
        for allowed, languages, code in (
            (False, ("en", "pt"), "TALK_UNAVAILABLE"),
            (True, ("es", "pt"), "INVALID_LANGUAGES"),
            (True, ("en", "unknown"), "INVALID_LANGUAGES"),
        ):
            browser = BrowserTurn([])
            serve_turn(browser, *languages, allowed=allowed, model="text-model", response_text=lambda _: "")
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

    @patch("api.conversation.connect")
    @patch("api.conversation.requests.post")
    @patch("api.conversation._speech", return_value=b"ID3")
    def test_selected_output_translates_without_a_recognized_language(
        self, speech: MagicMock, post: MagicMock, connect: MagicMock,
    ) -> None:
        transcript = "Do you have tea without sugar?"
        translation = "क्या आपके पास बिना चीनी वाली चाय है?"
        upstream = connect.return_value.__enter__.return_value
        post.return_value.status_code = 200
        for language_event in (
            provider_message("committed_transcript_with_timestamps", text=transcript, language_code="und"),
            TimeoutError(),
        ):
            with self.subTest(language_event=language_event), patch.dict("os.environ", PILOT_ENV):
                upstream.recv.side_effect = [
                    provider_message("session_started"), TimeoutError(),
                    provider_message("committed_transcript", text=transcript), language_event,
                ]
                browser = BrowserTurn([b"\x01\x02" * 400, "finish"])
                serve_turn(browser, "", "", allowed=True, model="text-model",
                           response_text=lambda _: translation, my_language="hi",
                           other_language="auto", translate_to="hi")
                self.assertEqual(browser.messages[-4:], [
                    {"type": "transcript", "text": transcript, "source": None},
                    {"type": "translation", "text": translation, "target": "hi"}, b"ID3", {"type": "done"},
                ])
                speech.assert_called_with(translation, "hi")
                self.assertEqual(post.call_args.kwargs["json"]["input"], transcript)
                self.assertIn("from the language or languages in the transcript",
                              post.call_args.kwargs["json"]["instructions"])

    @patch("api.conversation._transcribe", return_value=("रेल निलंदारा यल्ली इदे?", ""))
    @patch("api.conversation._translate")
    def test_uncertain_transcript_in_selected_script_is_preserved_without_speech(
        self, translate: MagicMock, transcribe: MagicMock,
    ) -> None:
        browser = BrowserTurn([])
        serve_turn(browser, "", "", allowed=True, model="text-model", response_text=lambda _: "",
                   my_language="hi", other_language="auto", translate_to="hi")
        self.assertEqual(browser.messages, [
            {"type": "transcript", "text": transcribe.return_value[0], "source": None},
            {"type": "error", "code": "LANGUAGE_UNDETECTED"},
        ])
        translate.assert_not_called()

    @patch("api.conversation.connect")
    @patch("api.conversation._speech", return_value=b"ID3")
    @patch("api.conversation._translate", return_value="What is on the menu?")
    def test_deferred_target_transcribes_once_before_the_destination_is_known(
        self, translate: MagicMock, speech: MagicMock, connect: MagicMock,
    ) -> None:
        text = "मेन्यू में क्या है?"
        upstream = connect.return_value.__enter__.return_value
        upstream.recv.side_effect = [
            provider_message("session_started"), TimeoutError(),
            provider_message("committed_transcript", text=text),
            provider_message("committed_transcript_with_timestamps", text=text, language_code="hin"),
        ]
        browser = BrowserTurn([b"\x01\x02" * 400, "finish", "target:en"])
        with patch.dict("os.environ", PILOT_ENV):
            serve_turn(browser, "", "", allowed=True, model="text-model", response_text=lambda _: "",
                       my_language="en", other_language="auto", defer_target=True)
        self.assertEqual(browser.messages, [
            {"type": "ready", "seconds": 15, "deferred_target": True}, {"type": "processing"},
            {"type": "transcript", "text": text, "source": "hi"},
            {"type": "translation", "text": "What is on the menu?", "target": "en"},
            b"ID3", {"type": "done"},
        ])
        connect.assert_called_once()
        self.assertEqual(translate.call_args.args, (text, "hi", "en"))
        speech.assert_called_once_with("What is on the menu?", "en")

    @patch("api.conversation._transcribe", return_value=("Is this dairy free?", "en"))
    @patch("api.conversation._translate")
    @patch("api.conversation._speech")
    def test_deferred_target_only_translates_when_a_valid_different_language_is_chosen(
        self, speech: MagicMock, translate: MagicMock, transcribe: MagicMock,
    ) -> None:
        for frames, outcome in (
            ([], {"type": "error", "code": "SPEAKER_NOT_CHOSEN"}),
            (["target:unknown"], {"type": "error", "code": "INVALID_LANGUAGES"}),
            (["target:en"], {"type": "done"}),
        ):
            with self.subTest(frames=frames):
                browser = BrowserTurn(frames)
                serve_turn(browser, "", "", allowed=True, model="text-model", response_text=lambda _: "",
                           my_language="en", other_language="auto", defer_target=True)
                self.assertEqual(browser.messages, [
                    {"type": "transcript", "text": transcribe.return_value[0], "source": "en"},
                    outcome,
                ])
        translate.assert_not_called()
        speech.assert_not_called()

    @patch("api.conversation.connect")
    def test_english_hindi_detection_avoids_hints_and_checks_the_selected_pair(self, connect: MagicMock) -> None:
        upstream = connect.return_value.__enter__.return_value
        for text, code, detected in (
            ("I would like two cups of tea, please.", "eng", "en"),
            ("मुझे दो कप चाय चाहिए।", "hin", "hi"),
            ("Me gustaría un té.", "spa", ""),
        ):
            with self.subTest(code=code), patch.dict("os.environ", {"ELEVENLABS_API_KEY": "mock-speech"}):
                upstream.recv.side_effect = [
                    provider_message("session_started"), TimeoutError(),
                    provider_message("committed_transcript", text=text),
                    provider_message("committed_transcript_with_timestamps", text=text, language_code=code),
                ]
                browser = BrowserTurn([b"\x01\x02" * 400, "finish"])
                if detected:
                    self.assertEqual(_transcribe(browser, "en", "hi"), (text, detected))
                else:
                    with self.assertRaisesRegex(TurnError, "LANGUAGE_UNDETECTED"):
                        _transcribe(browser, "en", "hi")
                url = connect.call_args.args[0]
                self.assertIn("include_language_detection=true", url)
                self.assertNotIn("language_code=", url)
                self.assertNotIn("secondary_languages=", url)

    @patch("api.conversation._transcribe")
    @patch("api.conversation._translate", return_value="test translation")
    @patch("api.conversation._speech", return_value=b"ID3")
    def test_automatic_turn_routes_each_detected_language_to_neutral_speech(
        self, speech: MagicMock, translate: MagicMock, transcribe: MagicMock,
    ) -> None:
        for mine, other, reply, spoken, target in (
            ("en", "auto", "", "es", "en"),
            ("en", "auto", "es", "en", "es"),
            ("en", "hi", "", "en", "hi"),
            ("en", "hi", "", "hi", "en"),
            ("kn", "hi", "", "hi", "kn"),
            ("hi", "es", "", "hi", "es"),
        ):
            with self.subTest(mine=mine, other=other, spoken=spoken):
                browser = BrowserTurn([])
                transcribe.return_value = ("test transcript", spoken)
                serve_turn(browser, "", "", allowed=True, model="text-model",
                           response_text=lambda _: "", my_language=mine, other_language=other, reply_language=reply)
                transcribe.assert_called_with(browser, mine, other)
                self.assertEqual(translate.call_args.args, ("test transcript", spoken, target))
                speech.assert_called_with("test translation", target)
                self.assertEqual(browser.messages[0]["source"], spoken)
                self.assertEqual(browser.messages[-1], {"type": "done"})
        browser = BrowserTurn([])
        translate.reset_mock()
        transcribe.return_value = ("test transcript", "en")
        serve_turn(browser, "", "", allowed=True, model="text-model", response_text=lambda _: "",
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
                    self.assertEqual(_speech(text, target), b"ID3")
                    self.assertIn(DEFAULT_VOICE_ID, post.call_args.args[0])
                    self.assertEqual(post.call_args.kwargs["json"], {
                        "text": text, "model_id": model_id, "language_code": target,
                    })
