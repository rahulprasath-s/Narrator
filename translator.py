from nim_client import complete
from prompts import SCRIPT_INSTRUCTIONS


STUDIO_MODEL_ENV = "NVIDIA_STUDIO_MODEL"


def generate_script(
    source_text: str,
    *,
    instructions: str = SCRIPT_INSTRUCTIONS,
    max_tokens: int = 8000,
) -> str:
    text = source_text.strip()

    if not text:
        raise ValueError("Please enter some source text.")

    if len(text) > 40000:
        raise ValueError("Please use forty thousand characters or fewer.")

    return complete(
        text, instructions=instructions, max_tokens=max_tokens,
        model_env=STUDIO_MODEL_ENV, timeout=120,
    )
