import unittest
from unittest.mock import Mock

from api.model_config import analysis_profiles, load_model_settings
from api.openai_errors import log_openai_rejection


class ModelConfigurationTests(unittest.TestCase):
    def test_analysis_mode_defaults_and_server_overrides(self) -> None:
        profiles = analysis_profiles(load_model_settings({}))
        self.assertEqual(
            {mode: (profile.model, profile.effort) for mode, profile in profiles.items()},
            {"instant": ("gpt-6-luna", "none"), "think": ("gpt-6.2-sol", "medium"), "advanced": ("gpt-6.3-astra", "high")},
        )
        overrides = analysis_profiles(load_model_settings({
            "VILLAGELENS_ANALYSIS_ADVANCED_MODEL": "configured-model",
            "VILLAGELENS_ANALYSIS_ADVANCED_REASONING_EFFORT": "medium",
        }))
        self.assertEqual(overrides["advanced"].model, "configured-model")
        self.assertEqual(overrides["advanced"].effort, "medium")
        self.assertEqual(overrides["instant"], profiles["instant"])
        self.assertEqual(overrides["think"], profiles["think"])

    def test_translation_and_reader_models_can_be_overridden_independently(self) -> None:
        settings = load_model_settings({
            "VILLAGELENS_TRANSLATION_MODEL": " gpt-6.1-terra ",
            "VILLAGELENS_OPENAI_STAGE_TWO_MODEL": "stage-two-test",
            "VILLAGELENS_OPENAI_STAGE_THREE_MODEL": "stage-three-test",
            "VILLAGELENS_OPENAI_STAGE_FOUR_MODEL": "stage-four-test",
            "VILLAGELENS_OPENAI_STAGE_FOUR_REASONING_EFFORT": "medium",
        })

        self.assertEqual(settings["VILLAGELENS_TRANSLATION_MODEL"], "gpt-6.1-terra")
        self.assertEqual(settings["VILLAGELENS_OPENAI_STAGE_TWO_MODEL"], "stage-two-test")
        self.assertEqual(settings["VILLAGELENS_OPENAI_STAGE_THREE_MODEL"], "stage-three-test")
        self.assertEqual(settings["VILLAGELENS_OPENAI_STAGE_FOUR_MODEL"], "stage-four-test")
        self.assertEqual(settings["VILLAGELENS_TRANSLATION_REASONING_EFFORT"], "none")
        self.assertEqual(settings["VILLAGELENS_OPENAI_STAGE_FOUR_REASONING_EFFORT"], "medium")

    def test_openai_rejection_logs_category_without_response_details(self) -> None:
        logger = Mock()
        response = Mock(status_code=429)
        response.json.return_value = {"error": {
            "code": "project_spend_limit_exceeded", "message": "provider response detail",
        }}
        log_openai_rejection(logger, "translation", "test-model", response)
        logger.warning.assert_called_once_with(
            "OpenAI %s failed with HTTP %s category=%s model=%s",
            "translation", 429, "project_spend_limit_exceeded", "test-model",
        )
