from __future__ import annotations

import os
import tomllib
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path


def load_model_settings(environment: Mapping[str, str] = os.environ) -> dict[str, str]:
    with Path(__file__).with_name("model_defaults.toml").open("rb") as config:
        defaults = tomllib.load(config)
    return {name: environment.get(name, "").strip() or default for name, default in defaults.items()}


@dataclass(frozen=True)
class AnalysisProfile:
    model: str
    effort: str
    reading_tokens: int
    question_tokens: int


def analysis_profiles(settings: Mapping[str, str]) -> dict[str, AnalysisProfile]:
    return {
        "instant": AnalysisProfile(
            settings["VILLAGELENS_OPENAI_STAGE_THREE_MODEL"],
            settings["VILLAGELENS_OPENAI_STAGE_THREE_REASONING_EFFORT"], 3500, 1200,
        ),
        "think": AnalysisProfile(
            settings["VILLAGELENS_ANALYSIS_THINK_MODEL"],
            settings["VILLAGELENS_ANALYSIS_THINK_REASONING_EFFORT"], 6000, 4000,
        ),
        "advanced": AnalysisProfile(
            settings["VILLAGELENS_ANALYSIS_ADVANCED_MODEL"],
            settings["VILLAGELENS_ANALYSIS_ADVANCED_REASONING_EFFORT"], 12000, 8000,
        ),
    }
