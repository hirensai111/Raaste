"""Local inference only. No cloud model, proxy, redirect, pull or alternate provider."""
import json
from urllib.parse import urlsplit

import httpx

from app.config import settings


class LocalError(Exception):
    pass


def local_url(base: str, service: str) -> str:
    try:
        url = urlsplit(base)
        if (url.scheme in {"http", "https"} and url.hostname in {
            "127.0.0.1", "localhost", "::1", "host.docker.internal", service,
        } and url.username is None and not url.query and not url.fragment
                and url.path in ("", "/") and url.port):
            return base.rstrip("/")
    except ValueError:
        pass
    raise LocalError(f"Configure a local {service} URL with a port.")


async def generate(instructions, prompt, *, schema=None, max_tokens=2400, timeout=240):
    model = settings.ollama_model.strip()
    if not model or "cloud" in model.lower():
        raise LocalError("Configure an installed local Ollama model.")
    base = local_url(settings.ollama_url, "ollama")
    data = {
        "model": model,
        "messages": [
            {"role": "system", "content": instructions},
            {"role": "user", "content": prompt},
        ],
        "stream": False,
        "options": {
            "temperature": 0,
            "num_ctx": min(8192, settings.ollama_context) if max_tokens <= 3400 and len(prompt) < 17000 else settings.ollama_context,
            "num_predict": min(max_tokens, settings.ollama_context // 2),
        },
    }
    if schema is not None:
        data["format"] = schema
    try:
        async with httpx.AsyncClient(timeout=httpx.Timeout(timeout, connect=5), trust_env=False) as client:
            info = await client.post(base + "/api/show", json={"model": model})
            if info.status_code == 404:
                raise LocalError("The configured model is not installed in Ollama.")
            info.raise_for_status()
            meta = info.json()
            if meta.get("remote_host") or meta.get("remote_model"):
                raise LocalError("Select a local model instead of a cloud alias.")
            result = await client.post(base + "/api/chat", json=data)
            result.raise_for_status()
            output = result.json()
        content = output["message"]["content"]
        if (not output.get("done") or output.get("done_reason") == "length" or not content.strip()
                or output.get("prompt_eval_count", 0) >= settings.ollama_context - 1):
            raise LocalError("Ollama output was incomplete. Narrow the request or increase the context.")
        if schema is not None and not isinstance(json.loads(content), dict):
            raise LocalError("Ollama did not return a structured response.")
        return content, {"provider": "ollama", "model": model,
                         "input_tokens": output.get("prompt_eval_count", 0),
                         "output_tokens": output.get("eval_count", 0)}
    except (httpx.HTTPError, KeyError, TypeError, AttributeError, ValueError) as exc:
        raise LocalError("Ollama could not complete this request. Check the local server and model.") from exc
