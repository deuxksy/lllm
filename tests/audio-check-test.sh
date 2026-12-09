#!/usr/bin/env bash
# tests/audio-check.sh를 mock curl로 검증한다.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
mkdir -p "${T}/bin"
export CALLS="${T}/calls"

write_curl() {
  export MOCK_CODE="$1" MOCK_BODY="${2:-}"
  cat > "${T}/bin/curl" <<'EOF'
#!/usr/bin/env bash
echo "curl $*" >> "${CALLS}"
case "$*" in
  */v1/audio/speech*)
    while [ "$#" -gt 0 ]; do
      if [ "$1" = "-o" ]; then
        printf 'RIFF' > "$2"
        break
      fi
      shift
    done
    printf '%s' "${MOCK_CODE}"
    ;;
  *)
    body="${MOCK_BODY}"
    if [ -z "$body" ]; then body='{"text":"안녕 하세요."}'; fi
    printf '%s\n\n%s' "$body" "${MOCK_CODE}"
    ;;
esac
EOF
  chmod +x "${T}/bin/curl"
}

export PATH="${T}/bin:${PATH}"

fail=0
check() {
  if [ "$2" = "$3" ]; then
    echo "PASS: $1"
  else
    echo "FAIL: $1"
    echo "  expected: $3"
    echo "  actual:   $2"
    fail=1
  fi
}

CHECK="${ROOT}/tests/audio-check.sh"

write_curl 200
: > "${CALLS}"
rc=0
out="$("${CHECK}" http://proxy.test:4000 tts1 asr1)" || rc=$?
check "exits 0 when the round trip returns the same text" "${rc}" "0"
check "reports the round trip" "${out}" "audio http://proxy.test:4000 -> tts=200 asr=200 text=안녕하세요"
check "tts posts the text and voice" "$(grep 'proxy.test:4000/v1/audio/speech' "${CALLS}" | grep -c 'tts1.*안녕하세요.*Sohee')" "1"
check "asr uploads the tts audio with the asr model" "$(grep 'proxy.test:4000/v1/audio/transcriptions' "${CALLS}" | grep -c 'asr1.*file=@')" "1"

write_curl 502
: > "${CALLS}"
rc=0
out="$("${CHECK}" http://proxy.test:4000 tts1 asr1)" || rc=$?
check "exits 1 when tts fails" "${rc}" "1"
check "does not call asr after a tts failure" "$(grep -c '/v1/audio/transcriptions' "${CALLS}")" "0"
check "reports the tts failure" "${out}" "audio http://proxy.test:4000 -> tts=502 asr=- text="

write_curl 200 '{"text":"다른 글"}'
rc=0
out="$("${CHECK}" http://proxy.test:4000 tts1 asr1)" || rc=$?
check "exits 1 when the text differs" "${rc}" "1"
check "reports the transcribed text" "${out}" "audio http://proxy.test:4000 -> tts=200 asr=200 text=다른글"

exit "${fail}"
