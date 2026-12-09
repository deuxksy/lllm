#!/usr/bin/env bash
# LiteLLM이 omlx model까지 실제로 닿는지 확인한다.
# /health/liveliness와 /v1/models는 omlx가 내려가 있어도 200을 돌려주므로, 답이 나오는지를 본다.
# usage: tests/chat-check.sh [base-url] [model]
set -uo pipefail

BASE="${1:-http://axiom.bun-bull.ts.net:4000}"
MODEL="${2:-qwen4-35b-a3b}"

BODY=$(curl -s -m "${CHAT_CHECK_TIMEOUT:-900}" -w '\n%{http_code}' -X POST "${BASE}/v1/chat/completions" \
  -H 'Content-Type: application/json' \
  -d "{\"model\":\"${MODEL}\",\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}],\"max_tokens\":1}")
CODE=$(printf '%s' "$BODY" | tail -1)

echo "chat ${BASE} ${MODEL} -> http=${CODE}"
[ "${CODE}" = "200" ]
