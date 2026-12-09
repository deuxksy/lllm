#!/usr/bin/env bash
# tests/chat-check.sh를 mock curl로 검증한다.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
mkdir -p "${T}/bin"
export CALLS="${T}/calls"

write_curl() {
  cat > "${T}/bin/curl" <<EOF
#!/usr/bin/env bash
echo "curl \$*" >> "${CALLS}"
printf '%s\n\n$1'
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

CHECK="${ROOT}/tests/chat-check.sh"

write_curl 200
: > "${CALLS}"
out="$("${CHECK}" http://proxy.test:4000 m1)"
check "exits 0 when the model answers" "$?" "0"
check "reports the chat result" "${out}" "chat http://proxy.test:4000 m1 -> http=200"
check "posts a one-token chat completion" "$(grep 'proxy.test:4000/v1/chat/completions' "${CALLS}" | grep -c 'max_tokens":1')" "1"

write_curl 502
: > "${CALLS}"
rc=0
out="$("${CHECK}" http://proxy.test:4000 m1)" || rc=$?
check "exits 1 when the upstream is dead" "${rc}" "1"
check "reports the failing code" "${out}" "chat http://proxy.test:4000 m1 -> http=502"

exit "${fail}"
