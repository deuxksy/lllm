#!/usr/bin/env bash
# axiom의 image server를 launchd agent로 설치하고 다룬다.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LABEL="local.lllm-image-server"
DOMAIN="gui/$(id -u)"
PLIST="${HOME}/Library/LaunchAgents/${LABEL}.plist"
TEMPLATE="${ROOT}/image-server/${LABEL}.plist.tmpl"
LOG="${HOME}/Library/Logs/lllm-image-server"

usage() {
  echo "usage: $(basename "$0") install|uninstall|start|stop|restart|status|logs" >&2
  exit 2
}

render() {
  local python
  # repo의 mise.toml이 고정한 Python이다. 다른 directory에서 부르면 다른 version이 나온다.
  python="$(cd "${ROOT}" && mise which python3)"
  sed -e "s|__HOME__|${HOME}|g" -e "s|__REPO__|${ROOT}|g" -e "s|__PYTHON__|${python}|g" "${TEMPLATE}" > "${PLIST}"
}

case "${1:-}" in
  install)
    mkdir -p "$(dirname "${PLIST}")" "$(dirname "${LOG}")"
    render
    # 이미 load돼 있으면 먼저 내린다. 처음 설치할 때는 실패하는 게 정상이다.
    launchctl bootout "${DOMAIN}/${LABEL}" 2>/dev/null || true
    launchctl bootstrap "${DOMAIN}" "${PLIST}"
    ;;
  uninstall)
    launchctl bootout "${DOMAIN}/${LABEL}" 2>/dev/null || true
    rm -f "${PLIST}"
    ;;
  start)
    if [ ! -f "${PLIST}" ]; then
      echo "no plist at ${PLIST}. run install first" >&2
      exit 1
    fi
    launchctl bootstrap "${DOMAIN}" "${PLIST}"
    ;;
  stop)
    # KeepAlive라 job을 내리는 것이 멈추는 방법이다.
    launchctl bootout "${DOMAIN}/${LABEL}"
    ;;
  restart)
    launchctl kickstart -k "${DOMAIN}/${LABEL}"
    ;;
  status)
    launchctl print "${DOMAIN}/${LABEL}"
    ;;
  logs)
    tail -n 50 -f "${LOG}.log" "${LOG}.err"
    ;;
  *)
    usage
    ;;
esac
