#!/usr/bin/env bash
# scripts/tailscale-serve.sh의 동작을 mock tailscale로 검증한다.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
mkdir -p "${T}/bin"
export CALLS="${T}/calls"

cat > "${T}/bin/tailscale" <<'EOF'
#!/usr/bin/env bash
echo "tailscale $*" >> "${CALLS}"
if [ "${1:-}" = "serve" ] && [ "${2:-}" = "status" ]; then
  echo "mock serve status"
fi
EOF
chmod +x "${T}/bin/tailscale"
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

SCRIPT="${ROOT}/scripts/tailscale-serve.sh"
LISTEN="--http=4000"
TARGET="http://127.0.0.1:32401"

: > "${CALLS}"
"${SCRIPT}" on
check "on publishes port 4000 to the NodePort" "$(cat "${CALLS}")" "tailscale serve --bg ${LISTEN} ${TARGET}"

: > "${CALLS}"
"${SCRIPT}" off
check "off removes the same listener" "$(cat "${CALLS}")" "tailscale serve ${LISTEN} ${TARGET} off"

check "status prints the serve status" "$("${SCRIPT}" status)" "mock serve status"

set +e
"${SCRIPT}" bogus >/dev/null 2>&1
rc=$?
set -e
check "unknown command exits 2" "${rc}" "2"

exit "${fail}"
