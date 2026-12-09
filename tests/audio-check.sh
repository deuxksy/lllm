#!/usr/bin/env bash
# LiteLLM에서 음성 합성과 받아쓰기가 같은 문장을 돌려주는지 확인한다.
# usage: tests/audio-check.sh [base-url] [tts-model] [asr-model]
set -uo pipefail

BASE="${1:-http://axiom.bun-bull.ts.net:4000}"
BASE="${BASE%/}"
TTS_MODEL="${2:-qwen3-tts-1.7b}"
ASR_MODEL="${3:-qwen3-asr-1.7b}"
TIMEOUT="${AUDIO_CHECK_TIMEOUT:-300}"
AUDIO="$(mktemp)" || exit 1
trap 'unlink "${AUDIO}"' EXIT

PAYLOAD="$(python3 -I -c 'import json, sys
print(json.dumps({"model": sys.argv[1], "input": "안녕하세요", "voice": "Sohee"}, ensure_ascii=False))' "${TTS_MODEL}")" || exit 1
TTS_CODE="$(curl -sS -m "${TIMEOUT}" -o "${AUDIO}" -w '%{http_code}' \
  -H 'Content-Type: application/json' -d "${PAYLOAD}" "${BASE}/v1/audio/speech")" || TTS_CODE=000
ASR_CODE=-
TEXT=
if [ "${TTS_CODE}" = 200 ]; then
  if RESPONSE="$(curl -sS -m "${TIMEOUT}" -w '\n%{http_code}' \
    --form-string "model=${ASR_MODEL}" -F "file=@${AUDIO};filename=audio.wav;type=audio/wav" \
    "${BASE}/v1/audio/transcriptions")"; then
    ASR_CODE="${RESPONSE##*$'\n'}"
    if [ "${ASR_CODE}" = 200 ]; then
      TEXT="$(printf '%s' "${RESPONSE%$'\n'*}" | python3 -I -c '
import json, sys, unicodedata
try:
    text = json.load(sys.stdin)["text"]
except (ValueError, KeyError, TypeError):
    sys.exit(1)
if not isinstance(text, str):
    sys.exit(1)
print("".join(c for c in text if not c.isspace() and not unicodedata.category(c).startswith("P")))
')" || TEXT=
    fi
  else
    ASR_CODE=000
  fi
fi

printf 'audio %s -> tts=%s asr=%s text=%s\n' "${BASE}" "${TTS_CODE}" "${ASR_CODE}" "${TEXT}"
[ "${TTS_CODE}" = 200 ] && [ "${ASR_CODE}" = 200 ] && [ "${TEXT}" = 안녕하세요 ]
