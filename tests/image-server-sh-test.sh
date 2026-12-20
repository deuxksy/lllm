#!/usr/bin/env bash
# scripts/image-server.sh의 동작을 mock launchctl·mise로 검증한다.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
PY="$(python3 -I -c 'import sys; print(sys.executable)')"
mkdir -p "${T}/bin" "${T}/home"
export CALLS="${T}/calls"

# 가짜 mise는 어떤 요청이든 정해진 python 경로를 찍는다. PATH를 덮기 전에 진짜 python을 구해 둔다.
# 가짜 launchctl는 job 상태를 STATE file로 가진다. bootout 뒤 첫 print는 아직 내려가는 중이라 성공한다.
export STATE="${T}/loaded"
cat > "${T}/bin/launchctl" <<'EOF'
#!/usr/bin/env bash
echo "launchctl $*" >> "${CALLS}"
case "$1" in
  bootstrap) touch "${STATE}" ;;
  bootout)
    [ -f "${STATE}" ] || exit 1
    rm -f "${STATE}"
    touch "${STATE}.unloading"
    ;;
  print)
    if [ -f "${STATE}.unloading" ]; then
      rm -f "${STATE}.unloading"
      exit 0
    fi
    [ -f "${STATE}" ]
    ;;
esac
EOF
cat > "${T}/bin/mise" <<'EOF'
#!/usr/bin/env bash
echo "${FAKE_PYTHON}"
EOF
chmod +x "${T}/bin/launchctl" "${T}/bin/mise"
export FAKE_PYTHON="${T}/py/bin/python3"
export PATH="${T}/bin:${PATH}"
export HOME="${T}/home"
trap '[ -d "${T}" ] && rm -rf "${T}"' EXIT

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

SCRIPT="${ROOT}/scripts/image-server.sh"
LABEL="local.lllm-image-server"
DOM="gui/$(id -u)"
PLIST="${HOME}/Library/LaunchAgents/${LABEL}.plist"
plistget() {
  "${PY}" -I -c 'import plistlib, sys
value = plistlib.load(open(sys.argv[1], "rb"))
for key in sys.argv[2].split("."):
    value = value[int(key)] if isinstance(value, list) else value[key]
print(value)' "${PLIST}" "$1" 2>/dev/null
}

touch "${STATE}"
"${SCRIPT}" install 2>/dev/null || { echo "FAIL: install failed" >&2; fail=1; }
check "install replaces a loaded agent and bootstraps the plist" "$(cat "${CALLS}")" "launchctl bootout ${DOM}/${LABEL}
launchctl print ${DOM}/${LABEL}
launchctl print ${DOM}/${LABEL}
launchctl bootstrap ${DOM} ${PLIST}"
check "plist runs the repo server with the mise python" "$(plistget ProgramArguments)" "['${T}/py/bin/python3', '${ROOT}/image-server/image_server.py']"
check "plist loads at login and keeps the server alive" "$(plistget RunAtLoad) $(plistget KeepAlive)" "True True"
check "plist logs under Library/Logs" "$(plistget StandardOutPath) $(plistget StandardErrorPath)" "${HOME}/Library/Logs/lllm-image-server.log ${HOME}/Library/Logs/lllm-image-server.err"
check "plist runs mflux offline" "$(plistget EnvironmentVariables.HF_HUB_OFFLINE) $(plistget EnvironmentVariables.PYTHONUNBUFFERED)" "1 1"
check "plist PATH starts with the mflux bin dir" "$(plistget EnvironmentVariables.PATH | cut -d: -f1)" "${HOME}/.local/bin"

: > "${CALLS}"; "${SCRIPT}" stop
check "stop unloads the agent" "$(cat "${CALLS}")" "launchctl bootout ${DOM}/${LABEL}"
: > "${CALLS}"; "${SCRIPT}" restart
check "restart kickstarts the agent" "$(cat "${CALLS}")" "launchctl kickstart -k ${DOM}/${LABEL}"
: > "${CALLS}"; "${SCRIPT}" start
check "start waits for the old job and bootstraps the plist" "$(cat "${CALLS}")" "launchctl print ${DOM}/${LABEL}
launchctl print ${DOM}/${LABEL}
launchctl bootstrap ${DOM} ${PLIST}"
: > "${CALLS}"; "${SCRIPT}" uninstall
check "uninstall unloads the agent and removes the plist" "$(cat "${CALLS}") $(test -e "${PLIST}" && echo kept || echo removed)" "launchctl bootout ${DOM}/${LABEL} removed"
: > "${CALLS}"; "${SCRIPT}" install
check "install does not wait when no agent is loaded" "$(cat "${CALLS}")" "launchctl bootout ${DOM}/${LABEL}
launchctl bootstrap ${DOM} ${PLIST}"
rc=0; "${SCRIPT}" bogus > /dev/null 2>&1 || rc=$?
check "unknown command exits 2" "${rc}" "2"

exit "${fail}"
