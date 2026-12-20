#!/usr/bin/env bash
# LiteLLM이 image server까지 닿아 PNG을 만들어 돌려주는지 확인한다.
# usage: tests/image-check.sh [base-url] [model]
set -uo pipefail

BASE="${1:-http://axiom.bun-bull.ts.net:4000}"
BASE="${BASE%/}"
MODEL="${2:-flux2-klein-4b}"
TIMEOUT="${IMAGE_CHECK_TIMEOUT:-300}"

PAYLOAD="$(python3 -I -c 'import json, sys
print(json.dumps({"model": sys.argv[1], "prompt": "책상 위 빨간 사과"}, ensure_ascii=False))' "${MODEL}")" || exit 1
RESPONSE="$(curl -sS -m "${TIMEOUT}" -w '\n%{http_code}' -X POST "${BASE}/v1/images/generations" -H 'Content-Type: application/json' -d "${PAYLOAD}")" || RESPONSE="
000"
CODE="${RESPONSE##*$'\n'}"
PNG=-
if [ "${CODE}" = 200 ]; then
  PNG="$(printf '%s' "${RESPONSE%$'\n'*}" | python3 -I -c 'import base64, json, struct, sys
try:
    png = base64.b64decode(json.load(sys.stdin)["data"][0]["b64_json"])
    assert png[:8] == bytes([137, 80, 78, 71, 13, 10, 26, 10]) and png[12:16] == b"IHDR"
    width, height = struct.unpack(">II", png[16:24])
except (ValueError, KeyError, IndexError, TypeError, AssertionError):
    sys.exit(1)
print(f"png={len(png)}B {width}x{height}")')" || PNG=-
fi

printf 'image %s %s -> http=%s %s\n' "${BASE}" "${MODEL}" "${CODE}" "${PNG}"
[ "${CODE}" = 200 ] && [ "${PNG}" != "-" ]
