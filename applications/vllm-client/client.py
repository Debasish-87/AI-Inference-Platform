#!/usr/bin/env python3
"""
Small CLI client for the LLM Gateway (or vLLM directly).

Examples:
    # Against the gateway (through the Load Balancer, with API key)
    python client.py --url http://LOAD_BALANCER_HOSTNAME --api-key dev-key \
        "Explain Kubernetes in one sentence."

    # Against vLLM directly (e.g. via kubectl port-forward), no API key needed
    kubectl port-forward service/vllm-service 8000:8000
    python client.py --url http://localhost:8000 --no-auth "Hello!"

    # Interactive chat loop
    python client.py --url http://localhost:8080 --api-key dev-key --chat
"""
import argparse
import sys
import time

import httpx


def build_payload(messages: list[dict], model: str, max_tokens: int, temperature: float) -> dict:
    return {
        "model": model,
        "messages": messages,
        "max_tokens": max_tokens,
        "temperature": temperature,
        "stream": False,
    }


def send(client: httpx.Client, url: str, payload: dict, headers: dict) -> dict:
    endpoint = f"{url.rstrip('/')}/v1/chat/completions"
    response = client.post(endpoint, json=payload, headers=headers, timeout=120)
    response.raise_for_status()
    return response.json()


def extract_reply(data: dict) -> str:
    # The gateway wraps vLLM's OpenAI-style response as {"request_id", "response": {...}}
    body = data.get("response", data)
    try:
        return body["choices"][0]["message"]["content"]
    except (KeyError, IndexError, TypeError):
        return str(body)


def main() -> int:
    parser = argparse.ArgumentParser(description="LLM Gateway / vLLM test client")
    parser.add_argument("prompt", nargs="?", help="Prompt to send (omit with --chat)")
    parser.add_argument("--url", required=True, help="Base URL, e.g. http://localhost:8080")
    parser.add_argument("--api-key", default="dev-key", help="X-API-Key header value")
    parser.add_argument("--no-auth", action="store_true", help="Don't send an API key (calling vLLM directly)")
    parser.add_argument("--model", default="Qwen/Qwen2.5-0.5B-Instruct")
    parser.add_argument("--max-tokens", type=int, default=200)
    parser.add_argument("--temperature", type=float, default=0.7)
    parser.add_argument("--chat", action="store_true", help="Interactive multi-turn chat")
    args = parser.parse_args()

    headers = {} if args.no_auth else {"X-API-Key": args.api_key}

    with httpx.Client() as client:
        # Quick health check first so failures are obvious.
        try:
            health = client.get(f"{args.url.rstrip('/')}/health", timeout=10)
            print(f"[health] {health.status_code} {health.text}", file=sys.stderr)
        except httpx.RequestError as exc:
            print(f"[health] could not reach {args.url}: {exc}", file=sys.stderr)

        if args.chat:
            print("Interactive chat. Ctrl+C to exit.")
            history: list[dict] = []
            while True:
                try:
                    user_input = input("> ")
                except (EOFError, KeyboardInterrupt):
                    print()
                    break
                history.append({"role": "user", "content": user_input})
                payload = build_payload(history, args.model, args.max_tokens, args.temperature)
                start = time.time()
                try:
                    data = send(client, args.url, payload, headers)
                except httpx.HTTPStatusError as exc:
                    print(f"error: {exc.response.status_code} {exc.response.text}")
                    continue
                reply = extract_reply(data)
                elapsed = time.time() - start
                print(f"{reply}  ({elapsed:.1f}s)")
                history.append({"role": "assistant", "content": reply})
            return 0

        if not args.prompt:
            parser.error("prompt is required unless --chat is used")

        payload = build_payload([{"role": "user", "content": args.prompt}], args.model, args.max_tokens, args.temperature)
        data = send(client, args.url, payload, headers)
        print(extract_reply(data))
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
