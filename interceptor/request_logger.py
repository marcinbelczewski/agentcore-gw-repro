import base64
import json
import os
import time
import urllib.parse
import urllib.request
from typing import Any

SENSITIVE_KEYS = {
    "authorization",
    "cookie",
    "proxy-authorization",
    "x-amz-security-token",
    "x-amzn-authorization",
}

_TOKEN: str | None = None
_TOKEN_EXPIRES_AT = 0.0


def _redact(value: Any) -> Any:
    if isinstance(value, dict):
        redacted: dict[str, Any] = {}
        for key, item in value.items():
            if key.lower() in SENSITIVE_KEYS:
                redacted[key] = "<redacted>"
            else:
                redacted[key] = _redact(item)
        return redacted

    if isinstance(value, list):
        return [_redact(item) for item in value]

    return value


def _required_env(name: str) -> str:
    value = os.environ.get(name)
    if not value:
        raise RuntimeError(f"{name} is not set")
    return value


def _get_access_token() -> str:
    global _TOKEN, _TOKEN_EXPIRES_AT

    now = time.time()
    if _TOKEN and now < _TOKEN_EXPIRES_AT - 60:
        return _TOKEN

    token_url = _required_env("COGNITO_TOKEN_URL")
    client_id = _required_env("COGNITO_CLIENT_ID")
    client_secret = _required_env("COGNITO_CLIENT_SECRET")
    scope = _required_env("COGNITO_SCOPE")

    body = urllib.parse.urlencode(
        {
            "grant_type": "client_credentials",
            "scope": scope,
        }
    ).encode("utf-8")
    basic_token = base64.b64encode(f"{client_id}:{client_secret}".encode("utf-8")).decode("ascii")
    request = urllib.request.Request(
        token_url,
        data=body,
        headers={
            "Authorization": f"Basic {basic_token}",
            "Content-Type": "application/x-www-form-urlencoded",
            "Accept": "application/json",
        },
        method="POST",
    )

    with urllib.request.urlopen(request, timeout=10) as response:
        payload = json.loads(response.read().decode("utf-8"))

    _TOKEN = payload["access_token"]
    _TOKEN_EXPIRES_AT = now + int(payload.get("expires_in", 300))
    return _TOKEN


def handler(event: dict[str, Any], context: Any) -> dict[str, Any]:
    print(
        json.dumps(
            {
                "type": "agentcore_gateway_request_interceptor_event",
                "aws_request_id": getattr(context, "aws_request_id", None),
                "event": _redact(event),
            },
            separators=(",", ":"),
            default=str,
        ),
        flush=True,
    )

    if "mcp" in event:
        gateway_request = event["mcp"].get("gatewayRequest", {})
        token = _get_access_token()
        return {
            "interceptorOutputVersion": "1.0",
            "mcp": {
                "transformedGatewayRequest": {
                    "headers": {
                        "Authorization": f"Bearer {token}",
                    },
                    "body": gateway_request.get("body"),
                },
            },
        }

    if "http" in event:
        return {
            "interceptorOutputVersion": "1.0",
            "http": {},
        }

    return {"interceptorOutputVersion": "1.0"}
