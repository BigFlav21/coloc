"""Client minimal pour une API de chat compatible OpenAI (sans dépendance en plus)."""

import json
import urllib.error
import urllib.request

from .config import Settings
from .models import User

TIMEOUT = 90  # Cloudflare coupe une requête au bout de 100 s.
MAX_MESSAGES = 20
MAX_CHARS = 2000
MAX_REPLY_CHARS = 8000  # anciennes réponses renvoyées dans l'historique


class LLMError(Exception):
    """Erreur affichable telle quelle à l'utilisateur."""


def enabled(settings: Settings) -> bool:
    return bool(settings.llm_base_url and settings.llm_api_key)


def allowed(settings: Settings, user: User | None) -> bool:
    if user is None or not enabled(settings):
        return False
    names = {n.strip().casefold() for n in settings.llm_users.split(",") if n.strip()}
    return not names or user.name.casefold() in names


def clean_history(raw) -> list[dict]:
    """Garde les derniers messages user/assistant valides ; lève ValueError sinon."""
    if not isinstance(raw, list) or not raw:
        raise ValueError("Conversation vide.")
    messages = []
    for m in raw[-MAX_MESSAGES:]:
        if not isinstance(m, dict) or m.get("role") not in ("user", "assistant"):
            raise ValueError("Message invalide.")
        content = m.get("content")
        if not isinstance(content, str) or not content.strip():
            raise ValueError("Message vide.")
        if m["role"] == "assistant":
            content = content[:MAX_REPLY_CHARS]
        elif len(content) > MAX_CHARS:
            raise ValueError(f"Message trop long ({MAX_CHARS} caractères maximum).")
        messages.append({"role": m["role"], "content": content})
    if messages[-1]["role"] != "user":
        raise ValueError("Le dernier message doit venir de toi.")
    return messages


def complete(settings: Settings, messages: list[dict]) -> str:
    url = settings.llm_base_url.rstrip("/") + "/chat/completions"
    body = json.dumps({"model": settings.llm_model, "messages": messages}).encode()
    req = urllib.request.Request(url, data=body, method="POST", headers={
        "Authorization": f"Bearer {settings.llm_api_key}",
        "Content-Type": "application/json",
    })
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT) as r:
            data = json.load(r)
    except urllib.error.HTTPError as exc:
        if exc.code == 429:
            raise LLMError("Trop de messages d'un coup, réessaie dans une minute.") from exc
        if exc.code == 503:
            raise LLMError("L'assistant est occupé, réessaie dans un instant.") from exc
        raise LLMError(f"L'assistant a renvoyé une erreur ({exc.code}).") from exc
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        raise LLMError("L'assistant est injoignable (le PC qui le fait tourner est peut-être éteint).") from exc
    try:
        return data["choices"][0]["message"]["content"].strip()
    except (KeyError, IndexError, TypeError, AttributeError) as exc:
        raise LLMError("Réponse illisible de l'assistant.") from exc
