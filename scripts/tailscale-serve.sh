#!/usr/bin/env bash
# axiom의 LiteLLM NodePort를 tailnet에 내보낸다. tailscale-operator 대신 쓴다.
set -euo pipefail

LISTEN="--http=4000"
TARGET="http://127.0.0.1:32401"

usage() {
  echo "usage: $(basename "$0") on|off|status" >&2
  exit 2
}

case "${1:-}" in
  on)
    tailscale serve --bg "${LISTEN}" "${TARGET}"
    ;;
  off)
    tailscale serve "${LISTEN}" "${TARGET}" off
    ;;
  status)
    tailscale serve status
    ;;
  *)
    usage
    ;;
esac
