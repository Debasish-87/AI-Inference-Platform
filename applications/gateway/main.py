import os
import uuid

import httpx
from fastapi import FastAPI, Header, HTTPException
from pydantic import BaseModel


app = FastAPI(title="LLM Gateway")

VLLM_URL = os.getenv(
    "VLLM_URL",
    "http://vllm-service.default.svc.cluster.local:8000",
).rstrip("/")

GATEWAY_API_KEY = os.getenv("GATEWAY_API_KEY", "dev-key")


class ChatRequest(BaseModel):
    model: str = "Qwen/Qwen2.5-0.5B-Instruct"
    messages: list[dict]
    max_tokens: int = 100
    temperature: float = 0.7
    stream: bool = False


@app.get("/health")
async def health():
    return {
        "status": "ok",
        "service": "llm-gateway",
    }


@app.get("/ready")
async def ready():
    try:
        async with httpx.AsyncClient(timeout=5) as client:
            response = await client.get(f"{VLLM_URL}/health")

        if response.status_code != 200:
            raise HTTPException(
                status_code=503,
                detail="vLLM is not ready",
            )

        return {"status": "ready"}

    except httpx.RequestError:
        raise HTTPException(
            status_code=503,
            detail="vLLM is unreachable",
        )


@app.post("/v1/chat/completions")
async def chat_completions(
    request: ChatRequest,
    x_api_key: str | None = Header(default=None),
):
    if x_api_key != GATEWAY_API_KEY:
        raise HTTPException(
            status_code=401,
            detail="Invalid API key",
        )

    request_id = str(uuid.uuid4())

    headers = {
        "X-Request-ID": request_id,
    }

    payload = request.model_dump()

    try:
        async with httpx.AsyncClient(timeout=120) as client:
            response = await client.post(
                f"{VLLM_URL}/v1/chat/completions",
                json=payload,
                headers=headers,
            )

        response.raise_for_status()

        return {
            "request_id": request_id,
            "response": response.json(),
        }

    except httpx.HTTPStatusError as error:
        raise HTTPException(
            status_code=error.response.status_code,
            detail=error.response.text,
        )

    except httpx.RequestError:
        raise HTTPException(
            status_code=502,
            detail="vLLM backend unavailable",
        )