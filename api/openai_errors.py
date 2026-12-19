from __future__ import annotations

from logging import Logger

from requests import Response


_PUBLIC_ERROR_CATEGORIES = {
    "api_key_spend_limit_exceeded",
    "billing_hard_limit_reached",
    "insufficient_quota",
    "invalid_api_key",
    "model_not_found",
    "organization_spend_limit_exceeded",
    "organization_usage_limit_exceeded",
    "project_spend_limit_exceeded",
    "rate_limit_error",
    "rate_limit_exceeded",
    "slow_down",
    "unsupported_parameter",
    "unsupported_value",
}


def log_openai_rejection(logger: Logger, operation: str, model: str, response: Response) -> None:
    category = "unknown"
    try:
        body = response.json()
    except ValueError:
        body = None
    error = body.get("error") if isinstance(body, dict) else None
    if isinstance(error, dict):
        for value in (error.get("code"), error.get("type")):
            if isinstance(value, str) and value in _PUBLIC_ERROR_CATEGORIES:
                category = value
                break
    logger.warning("OpenAI %s failed with HTTP %s category=%s model=%s", operation, response.status_code, category, model)
