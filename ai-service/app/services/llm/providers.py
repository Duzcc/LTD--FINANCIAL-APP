from __future__ import annotations

import json
import logging
import time
from collections.abc import Awaitable, Callable
from typing import Any, Protocol

import httpx

from app.core.config import Settings

log = logging.getLogger(__name__)
ToolExecutor = Callable[[str, dict[str, Any]], Awaitable[Any]]


class LLMError(RuntimeError):
    pass


class LLMProvider(Protocol):
    name: str

    async def run(
        self,
        system: str,
        messages: list[dict[str, str]],
        tools: list[dict[str, Any]],
        execute: ToolExecutor,
        max_steps: int = 6,
    ) -> tuple[str, list[str]]: ...

    async def answer(self, system: str, messages: list[dict[str, str]]) -> str: ...

    async def search_answer(self, system: str, messages: list[dict[str, str]]) -> str: ...

    async def complete_vision(self, prompt: str, image_b64: str, media_type: str) -> str: ...


def _dump(result: Any) -> str:
    return json.dumps(result, ensure_ascii=False, default=str)[:12000]


class AnthropicProvider:
    name = "anthropic"
    URL = "https://api.anthropic.com/v1/messages"

    def __init__(self, settings: Settings, client: httpx.AsyncClient):
        self.s = settings
        self.http = client

    async def _post(self, payload: dict[str, Any]) -> dict[str, Any]:
        r = await self.http.post(
            self.URL,
            json=payload,
            timeout=self.s.llm_timeout_seconds,
            headers={
                "x-api-key": self.s.llm_api_key,
                "anthropic-version": "2023-06-01",
                "content-type": "application/json",
            },
        )
        if r.status_code >= 400:
            raise LLMError(f"Anthropic {r.status_code}: {r.text[:300]}")
        return r.json()

    async def run(self, system, messages, tools, execute, max_steps=6):
        convo: list[dict[str, Any]] = [{"role": m["role"], "content": m["content"]} for m in messages]
        used: list[str] = []
        for _ in range(max_steps):
            data = await self._post(
                {
                    "model": self.s.llm_model,
                    "max_tokens": self.s.llm_max_tokens,
                    "system": system,
                    "messages": convo,
                    "tools": tools,
                }
            )
            blocks = data.get("content", [])
            calls = [b for b in blocks if b.get("type") == "tool_use"]
            if not calls:
                return "".join(b.get("text", "") for b in blocks if b.get("type") == "text").strip(), used
            convo.append({"role": "assistant", "content": blocks})
            results = []
            for c in calls:
                used.append(c["name"])
                results.append(
                    {
                        "type": "tool_result",
                        "tool_use_id": c["id"],
                        "content": _dump(await execute(c["name"], c.get("input") or {})),
                    }
                )
            convo.append({"role": "user", "content": results})
        raise LLMError("Quá số bước gọi công cụ")

    async def answer(self, system, messages):
        data = await self._post(
            {"model": self.s.llm_model, "max_tokens": self.s.llm_max_tokens, "system": system, "messages": messages}
        )
        return "".join(b.get("text", "") for b in data.get("content", []) if b.get("type") == "text").strip()

    async def search_answer(self, system, messages):
        raise LLMError("Chưa bật tìm kiếm web cho Anthropic")

    async def complete_vision(self, prompt, image_b64, media_type):
        data = await self._post(
            {
                "model": self.s.vision_model or self.model,
                "max_tokens": 1200,
                "messages": [
                    {
                        "role": "user",
                        "content": [
                            {
                                "type": "image",
                                "source": {"type": "base64", "media_type": media_type, "data": image_b64},
                            },
                            {"type": "text", "text": prompt},
                        ],
                    }
                ],
            }
        )
        return "".join(b.get("text", "") for b in data.get("content", []) if b.get("type") == "text")


class OpenAICompatProvider:
    name = "openai"
    default_url = "https://api.openai.com/v1"

    def __init__(self, settings: Settings, client: httpx.AsyncClient):
        self.s = settings
        self.http = client
        self.model = settings.llm_model
        base = (settings.llm_base_url or self.default_url).rstrip("/")
        self.url = base + "/chat/completions" if base.endswith(("/v1", "/openai")) else base + "/v1/chat/completions"

    # model báo hết lượt hoặc quá tải thì nghỉ một phút, các lượt hỏi sau đi thẳng sang model dự phòng
    resting: dict[str, float] = {}

    def _models(self, asked: str) -> list[str]:
        spare = [m.strip() for m in self.s.llm_fallback_models.split(",") if m.strip() and m.strip() != asked]
        ready = [m for m in [asked, *spare] if self.resting.get(m, 0) <= time.monotonic()]
        return ready or [asked]

    async def _post(self, payload: dict[str, Any]) -> dict[str, Any]:
        headers = {"content-type": "application/json"}
        if self.s.llm_api_key:
            headers["authorization"] = f"Bearer {self.s.llm_api_key}"
        for model in self._models(payload["model"]):
            r = await self.http.post(
                self.url, json={**payload, "model": model}, headers=headers, timeout=self.s.llm_timeout_seconds
            )
            # 429 hết lượt, 503 model đang quá tải: đều thử model khác được
            if r.status_code not in (429, 503):
                break
            self.resting[model] = time.monotonic() + 60
            log.info("Model %s hết lượt, thử model dự phòng", model)
        if r.status_code >= 400:
            raise LLMError(f"OpenAI-compatible {r.status_code}: {r.text[:300]}")
        return r.json()

    temperature = 0.3

    async def run(self, system, messages, tools, execute, max_steps=6):
        convo: list[dict[str, Any]] = [{"role": "system", "content": system}] + list(messages)
        fn_tools = [
            {
                "type": "function",
                "function": {"name": t["name"], "description": t["description"], "parameters": t["input_schema"]},
            }
            for t in tools
        ]
        used: list[str] = []
        for _ in range(max_steps):
            data = await self._post(
                {
                    "model": self.model,
                    "messages": convo,
                    "tools": fn_tools,
                    "max_tokens": self.s.llm_max_tokens,
                    "temperature": self.temperature,
                }
            )
            msg = data["choices"][0]["message"]
            calls = msg.get("tool_calls") or []
            if not calls:
                return (msg.get("content") or "").strip(), used
            convo.append({"role": "assistant", "content": msg.get("content") or "", "tool_calls": calls})
            for c in calls:
                fn = c["function"]
                try:
                    args = json.loads(fn.get("arguments") or "{}")
                except json.JSONDecodeError:
                    args = {}
                used.append(fn["name"])
                convo.append(
                    {
                        "role": "tool",
                        "tool_call_id": c.get("id", fn["name"]),
                        "content": _dump(await execute(fn["name"], args)),
                    }
                )
        raise LLMError("Quá số bước gọi công cụ")

    async def answer(self, system, messages):
        data = await self._post(
            {
                "model": self.model,
                "messages": [{"role": "system", "content": system}, *messages],
                "max_tokens": self.s.llm_max_tokens,
                "temperature": self.temperature,
            }
        )
        return (data["choices"][0]["message"].get("content") or "").strip()

    async def search_answer(self, system, messages):
        # cổng tương thích OpenAI của Gemini không có Google Search nên gọi thẳng API gốc
        if "generativelanguage.googleapis.com" not in self.url:
            raise LLMError("Nhà cung cấp này không có tìm kiếm web")
        base = self.url.split("/openai")[0]
        r = await self.http.post(
            f"{base}/models/{self.model}:generateContent",
            json={
                "system_instruction": {"parts": [{"text": system}]},
                "contents": [
                    {"role": "model" if m["role"] == "assistant" else "user", "parts": [{"text": m["content"]}]}
                    for m in messages
                ],
                "tools": [{"google_search": {}}],
                "generationConfig": {"maxOutputTokens": self.s.llm_max_tokens, "temperature": self.temperature},
            },
            headers={"x-goog-api-key": self.s.llm_api_key},
            timeout=self.s.llm_timeout_seconds,
        )
        if r.status_code >= 400:
            raise LLMError(f"Gemini search {r.status_code}: {r.text[:200]}")
        parts = r.json()["candidates"][0]["content"]["parts"]
        return "".join(p.get("text", "") for p in parts).strip()

    async def complete_vision(self, prompt, image_b64, media_type):
        data = await self._post(
            {
                "model": self.s.vision_model or self.model,
                "max_tokens": 1200,
                "messages": [
                    {
                        "role": "user",
                        "content": [
                            {"type": "text", "text": prompt},
                            {"type": "image_url", "image_url": {"url": f"data:{media_type};base64,{image_b64}"}},
                        ],
                    }
                ],
            }
        )
        return data["choices"][0]["message"].get("content") or ""


class OllamaProvider(OpenAICompatProvider):
    """Mô hình mở chạy trên máy qua Ollama, không tốn phí theo token."""

    name = "ollama"
    default_url = "http://localhost:11434/v1"
    # mô hình nhỏ dễ "sáng tạo" số liệu nên giữ nhiệt độ thấp
    temperature = 0.1

    def __init__(self, settings: Settings, client: httpx.AsyncClient):
        super().__init__(settings, client)
        self.model = settings.llm_model or "qwen2.5:3b"


def build_provider(settings: Settings, client: httpx.AsyncClient) -> LLMProvider | None:
    if not settings.llm_enabled:
        return None
    if settings.llm_provider == "anthropic":
        return AnthropicProvider(settings, client)
    if settings.llm_provider == "ollama":
        return OllamaProvider(settings, client)
    return OpenAICompatProvider(settings, client)
