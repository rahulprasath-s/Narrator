"""Shared NVIDIA NIM transport for the Studio and Email News."""

import os
from pathlib import Path

import httpx
from dotenv import dotenv_values

NIM_CHAT_URL = "https://integrate.api.nvidia.com/v1/chat/completions"
DEFAULT_NIM_MODEL = "nvidia/nemotron-3.5-super-vl-120b-a12b"


class NimConfigurationError(RuntimeError):
    pass


class NimTimeoutError(RuntimeError):
    pass


def nim_settings(model_env):
    # Other modules load .env into os.environ at startup. Read the file again
    # here so a rotated credential wins over a stale process value.
    local_settings = dotenv_values(Path(__file__).with_name(".env"), interpolate=False)
    api_key = (
        (local_settings.get("NVIDIA_NIM_API_KEY") or "").strip()
        or (local_settings.get("NVIDIA_API_KEY") or "").strip()
        or os.getenv("NVIDIA_NIM_API_KEY", "").strip()
        or os.getenv("NVIDIA_API_KEY", "").strip()
    )
    model = (
        (local_settings.get(model_env) or "").strip()
        or os.getenv(model_env, "").strip()
        or DEFAULT_NIM_MODEL
    )
    return api_key, model


def complete(source, *, instructions, max_tokens, model_env, timeout=75):
    api_key, model = nim_settings(model_env)
    if not api_key:
        raise NimConfigurationError("Set NVIDIA_API_KEY in Narrator’s .env to generate scripts.")

    payload = {
        "model": model,
        "messages": [
            {"role": "system", "content": instructions},
            {"role": "user", "content": source},
        ],
        "temperature": 0.1,
        "max_tokens": max_tokens,
        "stream": False,
    }
    if model.startswith("nvidia/nemotron-3"):
        payload["chat_template_kwargs"] = {"enable_thinking": False}

    try:
        response = httpx.post(
            NIM_CHAT_URL,
            headers={"Authorization": f"Bearer {api_key}"},
            json=payload,
            timeout=httpx.Timeout(timeout, connect=10),
        )
    except httpx.TimeoutException as error:
        raise NimTimeoutError("NVIDIA NIM took too long. Try a smaller input or retry later.") from error
    except httpx.RequestError as error:
        raise RuntimeError("Could not connect to NVIDIA NIM. Try again.") from error

    if not response.is_success:
        details = {
            400: f"The model rejected the request. Try a smaller input or check {model_env}.",
            401: "Check the NVIDIA API key in .env.",
            402: "This endpoint reports insufficient credits.",
            403: "Check that your API key has access to the selected model.",
            404: f"Check {model_env} in .env.",
            410: f"The model endpoint is no longer available. Check {model_env}.",
            422: f"The model rejected the request. Check {model_env}.",
            429: "The rate limit was reached. Wait briefly and try again.",
        }
        detail = details.get(response.status_code, "Try again in a moment.")
        raise RuntimeError(f"NVIDIA NIM returned HTTP {response.status_code}. {detail}")

    try:
        choice = response.json()["choices"][0]
        if choice.get("finish_reason") == "length":
            raise RuntimeError("NVIDIA NIM returned incomplete output. Try a smaller input.")
        script = choice["message"]["content"]
    except (ValueError, KeyError, IndexError, TypeError, AttributeError) as error:
        raise RuntimeError("NVIDIA NIM returned an unreadable response. Try again.") from error
    if not isinstance(script, str) or not script.strip():
        raise RuntimeError("NVIDIA NIM returned an empty response. Try again.")
    return script.strip()
