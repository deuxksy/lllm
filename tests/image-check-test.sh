#!/usr/bin/env bash
# tests/image-check.sh를 mock curl로 검증한다.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
mkdir -p "${T}/bin"
export CALLS="${T}/calls"

OUT="$(python3 -I <<'PY'
import base64, json, struct, zlib


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)


png = bytes([137, 80, 78, 71, 13, 10, 26, 10])
png += chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0))
png += chunk(b"IDAT", zlib.compress(bytes([0, 64, 128, 192])))
png += chunk(b"IEND", b"")
print(json.dumps({"created": 1735689600, "data": [{"b64_json": base64.b64encode(png).decode()}]}))
print(len(png))
PY
)"
PNG_JSON="$(printf '%s' "${OUT}" | sed -n '1p')"
N="$(printf '%s' "${OUT}" | sed -n '$p')"

# 가짜 curl은 args를 CALLS에 남기고 body, 빈 줄, code를 찍는다.
write_curl() {
  export FAKE_CODE="$1" FAKE_BODY="${2:-${PNG_JSON}}"
  cat > "${T}/bin/curl" <<'EOF'
#!/usr/bin/env bash
echo "curl $*" >> "${CALLS}"
echo "${FAKE_BODY}"
echo
echo "${FAKE_CODE}"
EOF
  chmod +x "${T}/bin/curl"
}

export PATH="${T}/bin:${PATH}"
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

CHECK="${ROOT}/tests/image-check.sh"
run_check() {
  rc=0
  out="$("${CHECK}" "$@" 2>/dev/null)" || rc=$?
}

write_curl 200
: > "${CALLS}"
run_check http://proxy.test:4000 img1
check "exits 0 when an image comes back" "${rc}" "0"
check "reports the image result" "${out}" "image http://proxy.test:4000 img1 -> http=200 png=${N}B 1x1"
check "posts the model and a prompt" "$(grep 'proxy.test:4000/v1/images/generations' "${CALLS}" | grep -c 'img1.*책상 위 빨간 사과')" "1"

write_curl 502
run_check http://proxy.test:4000 img1
check "exits 1 when the upstream fails" "${rc}" "1"
check "reports the failing code" "${out}" "image http://proxy.test:4000 img1 -> http=502 -"

write_curl 200 '{"data":[{"b64_json":"bm90IGEgcG5n"}]}'
run_check http://proxy.test:4000 img1
check "exits 1 when the body is not a png" "${rc}" "1"

exit "${fail}"
