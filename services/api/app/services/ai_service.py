from typing import AsyncIterator

from openai import AsyncOpenAI

from app.config import settings
from app.research.local_model import LocalError, generate


class AIService:
    def __init__(self):
        self.client = (AsyncOpenAI(api_key=settings.openai_api_key)
                       if settings.ai_provider == "openai" and settings.openai_api_key else None)

    async def ask(
        self,
        system_prompt: str,
        user_message: str,
        temperature: float = 0.7,
    ) -> str:
        if settings.ai_provider == "ollama":
            try:
                text, _ = await generate(system_prompt, user_message, max_tokens=1200)
                return text
            except LocalError:
                return "The local guide is unavailable. Check Ollama and try again."
        if not self.client:
            return "AI service is not configured. Please set OPENAI_API_KEY."

        response = await self.client.chat.completions.create(
            model=settings.openai_model,
            messages=[
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": user_message},
            ],
            temperature=temperature,
        )
        return response.choices[0].message.content or ""

    async def ask_stream(
        self,
        system_prompt: str,
        user_message: str,
    ) -> AsyncIterator[str]:
        if settings.ai_provider == "ollama":
            yield await self.ask(system_prompt, user_message)
            return
        if not self.client:
            yield "AI service is not configured. Please set OPENAI_API_KEY."
            return

        stream = await self.client.chat.completions.create(
            model=settings.openai_model,
            messages=[
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": user_message},
            ],
            stream=True,
        )

        async for chunk in stream:
            content = chunk.choices[0].delta.content
            if content:
                yield content
