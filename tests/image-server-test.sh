#!/usr/bin/env bash
# image-server/image_server.py를 가짜 MFLUX로 검증한다.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
FAKE="${T}/fake"
SPID=
mkdir -p "${T}/bin" "${FAKE}" "${T}/tmp"
: > "${FAKE}/timeline"
PORT="$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"

# 가짜 MFLUX. argv와 prompt file 내용을 FAKE_MFLUX_DIR에 남기고 제어 file에 따라 행동을 바꾼다.
# sleep: 그 초만큼 잔다. fail: stderr에 한 줄을 쓰고 그 값으로 끝난다. no-output: file을 만들지 않는다.
# rename: --output 대신 같은 folder의 image_1.png에 쓴다. --no-metadata가 없으면 prompt를 tEXt chunk로 넣는다.
# spawn: stderr pipe를 물고 남을 helper(lllm-fake-helper)를 하나 띄운다.
cat > "${T}/bin/mflux-generate-flux2" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
D="${FAKE_MFLUX_DIR}"
echo start >> "${D}/timeline"
trap 'echo end >> "${D}/timeline"' EXIT
printf '%s\n' "$0" "$@" > "${D}/last-call.argv"
printf 'HF_HUB_OFFLINE=%s\n' "${HF_HUB_OFFLINE-}" > "${D}/last-call.env"

out= prompt_file= width=1024 height=1024 metadata=1
while [ $# -gt 0 ]; do
  case "$1" in
    --output) out="$2" ;;
    --prompt-file) prompt_file="$2" ;;
    --width) width="$2" ;;
    --height) height="$2" ;;
    --no-metadata) metadata= ;;
  esac
  shift
done
cp "${prompt_file}" "${D}/last-call.prompt"

if [ -f "${D}/spawn" ]; then
  (exec -a lllm-fake-helper sleep 300) &
  echo $! >> "${D}/helpers"
fi
[ ! -f "${D}/sleep" ] || sleep "$(cat "${D}/sleep")"
[ ! -f "${D}/fail" ] || { echo "secret-stderr: the prompt was here" >&2; exit "$(cat "${D}/fail")"; }
[ ! -f "${D}/no-output" ] || exit 0
[ ! -f "${D}/rename" ] || out="$(dirname "${out}")/image_1.png"

python3 -I - "${out}" "${width}" "${height}" "$(cat "${prompt_file}")" "${metadata}" <<'PY'
import struct, sys, zlib

out, width, height, text, metadata = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4], sys.argv[5]


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)


png = bytes([137, 80, 78, 71, 13, 10, 26, 10])
png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
if metadata == "1":
    png += chunk(b"tEXt", b"prompt" + bytes([0]) + text.encode())
png += chunk(b"IDAT", zlib.compress(b"".join(bytes([0]) + bytes([64, 128, 192]) * width for _ in range(height))))
png += chunk(b"IEND", b"")
open(out, "wb").write(png)
PY
EOF
cp "${T}/bin/mflux-generate-flux2" "${T}/bin/mflux-generate-moss-image"
chmod +x "${T}/bin/mflux-generate-flux2" "${T}/bin/mflux-generate-moss-image"
export FAKE_MFLUX_DIR="${FAKE}"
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

start_server() {
  python3 "${ROOT}/image-server/image_server.py" --port "${PORT}" --tmpdir "${T}/tmp" "$@" >> "${T}/server.log" 2>> "${T}/server.err" < /dev/null &
  SPID=$!
  for _ in $(seq 50); do
    if [ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${PORT}/health")" = 200 ]; then
      return 0
    fi
    sleep 0.2
  done
  echo "FAIL: server did not start" >&2
  return 1
}
stop_server() {
  if [ -n "${SPID}" ]; then
    kill "${SPID}" 2>/dev/null || true
    wait "${SPID}" 2>/dev/null || true
    SPID=
  fi
}
trap 'stop_server; for pid in $(cat "${FAKE}/helpers" 2>/dev/null); do kill "${pid}" 2>/dev/null || true; done; [ -d "${T}" ] && rm -rf "${T}"' EXIT

post() {
  curl -sS -m 30 -o "${T}/resp" -w '%{http_code}' -X POST "http://127.0.0.1:${PORT}/v1/images/generations" -H 'Content-Type: application/json' "$@"
}
json() {
  python3 -I -c 'import json, sys
d = {"model": sys.argv[1], "prompt": sys.argv[2]}
for kv in sys.argv[3:]:
    k, v = kv.split("=", 1)
    try:
        d[k] = json.loads(v)
    except ValueError:
        d[k] = v
print(json.dumps(d, ensure_ascii=False))' "$@"
}
gen() { post --data-binary "$(json "$@")"; }
err() {
  python3 -I -c 'import json, sys; e = json.load(open(sys.argv[1]))["error"]; print(e["type"], e["param"], e["code"])' "${T}/resp" 2>/dev/null
}
pngsize() {
  python3 -I -c 'import base64, json, struct, sys
png = base64.b64decode(json.load(open(sys.argv[1]))["data"][0]["b64_json"])
assert png[:8] == bytes([137, 80, 78, 71, 13, 10, 26, 10]) and png[12:16] == b"IHDR", "not a PNG"
print(struct.unpack(">II", png[16:24]))' "${T}/resp" 2>/dev/null
}
argv_has() {
  local w
  for w in "$@"; do
    grep -qxF -- "${w}" "${FAKE}/last-call.argv" || return 1
  done
}
argv_pair() { grep -A1 -xF -- "$1" "${FAKE}/last-call.argv" | tail -1; }
starts() { grep -c '^start' "${FAKE}/timeline" | tr -d ' '; }

start_server || fail=1
P='책상 위 빨간 사과'

check "health returns ok" "$(curl -s "http://127.0.0.1:${PORT}/health")" '{"status":"ok"}'

check "flux2 request returns 200" "$(gen flux2-klein-4b "${P}")" "200"
check "flux2 image is a 1024x1024 png" "$(pngsize)" "(1024, 1024)"
check "flux2 calls mflux-generate-flux2" "$(basename "$(head -1 "${FAKE}/last-call.argv")")" "mflux-generate-flux2"
check "flux2 model and fixed options" "$(argv_has --model flux2-klein-4b --steps 4 -q 4 --mlx-cache-limit-gb 2 --compute-precision float16 --no-metadata --prompt-file --output --seed --width --height && echo ok)" "ok"
check "flux2 size becomes width and height" "$(argv_pair --width) $(argv_pair --height)" "1024 1024"
check "flux2 prompt has no prefix" "$(cat "${FAKE}/last-call.prompt")" "${P}"
check "prompt travels in a file under the temp dir" "$(case "$(argv_pair --prompt-file)" in "${T}/tmp/"*) echo under ;; *) echo outside ;; esac)" "under"

check "moss request returns 200" "$(gen moss-image-nsfw "${P}")" "200"
check "moss calls mflux-generate-moss-image" "$(basename "$(head -1 "${FAKE}/last-call.argv")")" "mflux-generate-moss-image"
check "moss model and fixed options" "$(argv_has --model moss-image-sft -q 4 --steps 8 --guidance 1 --mlx-cache-limit-gb 2 --lora axiomofmind/Moss-image-nsfw-uncensored-lora:pytorch_lora_weights.safetensors 0.8 lodestones/MOSS-Image-SFT-8-steps-dmd:lora.safetensors 1.0 --no-metadata --prompt-file --output --seed --width --height && echo ok)" "ok"
check "moss lora scales follow their paths" "$(argv_pair axiomofmind/Moss-image-nsfw-uncensored-lora:pytorch_lora_weights.safetensors) $(argv_pair lodestones/MOSS-Image-SFT-8-steps-dmd:lora.safetensors)" "0.8 1.0"
check "moss prompt gets the trigger prefix" "$(cat "${FAKE}/last-call.prompt")" "moss_xvstyle, ${P}"
check "mflux runs offline" "$(cat "${FAKE}/last-call.env")" "HF_HUB_OFFLINE=1"

check "size sets the image size" "$(gen flux2-klein-4b x size=768x1280) $(pngsize)" "200 (768, 1280)"
check "size auto is 1024x1024" "$(gen flux2-klein-4b x size=auto) $(pngsize)" "200 (1024, 1024)"
check "seed is passed through" "$(gen flux2-klein-4b x seed=42) $(argv_pair --seed)" "200 42"
check "missing seed becomes a random int" "$(gen flux2-klein-4b x) $(argv_pair --seed | python3 -I -c 'import sys; print(0 <= int(sys.stdin.read()) < 2**32)')" "200 True"
check "temp dir is empty after requests" "$(ls -A "${T}/tmp" | wc -l | tr -d ' ')" "0"

LONG="$(python3 -I -c 'print("가" * 4001)')"
OK="$(python3 -I -c 'print("가" * 4000)')"

check "unknown model is 404" "$(gen nope x) $(err)" "404 invalid_request_error model model_not_found"
check "missing model is 400" "$(post -d '{"prompt":"x"}') $(err)" "400 invalid_request_error model None"
check "n of 2 is 400" "$(gen flux2-klein-4b x n=2) $(err)" "400 invalid_request_error n None"
for bad in 1025x1024 256x1024 1024x2048 1536x1536 1024 axb 1024x-1; do
  check "size ${bad} is 400" "$(gen flux2-klein-4b x size=${bad}) $(err)" "400 invalid_request_error size None"
done
check "empty prompt is 400" "$(gen flux2-klein-4b '') $(err)" "400 invalid_request_error prompt None"
check "4001-char prompt is 400" "$(gen flux2-klein-4b "${LONG}") $(err)" "400 invalid_request_error prompt None"
check "4000-char prompt is accepted" "$(gen flux2-klein-4b "${OK}")" "200"
check "url response format is 400" "$(gen flux2-klein-4b x response_format=url) $(err)" "400 invalid_request_error response_format None"
check "jpeg output format is 400" "$(gen flux2-klein-4b x output_format=jpeg) $(err)" "400 invalid_request_error output_format None"
check "bad seed is 400" "$(gen flux2-klein-4b x seed=-1) $(err)" "400 invalid_request_error seed None"
check "ignored fields are accepted" "$(gen flux2-klein-4b x quality=hd user=u1 background=transparent moderation=low output_compression=50)" "200"
check "authorization header is ignored" "$(post -H 'Authorization: Bearer sk-dummy' --data-binary "$(json flux2-klein-4b x)")" "200"
check "body over 64 KB is 400" "$(post --data-binary "$(python3 -I -c 'import json; print(json.dumps({"model": "flux2-klein-4b", "prompt": "x", "pad": "a" * 70000}))')") $(err)" "400 invalid_request_error None None"
check "invalid json is 400" "$(post -d '{not json') $(err)" "400 invalid_request_error None None"
check "json array is 400" "$(post -d '[]') $(err)" "400 invalid_request_error None None"
check "unknown get path is 404" "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${PORT}/v1/models")" "404"
check "unknown post path is 404" "$(curl -s -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:${PORT}/v1/foo" -d '{}')" "404"

printf 3 > "${FAKE}/fail"
check "mflux failure is 500" "$(gen flux2-klein-4b x)" "500"
check "500 body names the exit code only" "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["error"]["message"])' "${T}/resp")" "Image generation failed (exit code 3)"
check "mflux stderr stays out of the response" "$(grep -c secret-stderr "${T}/resp")" "0"
check "mflux stderr goes to the server log" "$(cat "${T}/server.log" "${T}/server.err" | grep -c secret-stderr)" "1"
rm "${FAKE}/fail"; : > "${FAKE}/no-output"
check "missing image is 500" "$(gen flux2-klein-4b x)" "500"
rm "${FAKE}/no-output"; : > "${FAKE}/rename"
check "renamed output is still returned" "$(gen flux2-klein-4b x) $(pngsize)" "200 (1024, 1024)"
rm "${FAKE}/rename"
check "prompt metadata is absent from the png" "$(gen flux2-klein-4b "${P}") $(python3 -I -c 'import base64,json,sys; print(base64.b64decode(json.load(open(sys.argv[1]))["data"][0]["b64_json"]).count(sys.argv[2].encode()))' "${T}/resp" "${P}")" "200 0"
ODD="$(printf -- '--help "quoted" %s\nline2 😀' "'single'")"
before=$(starts)
check "odd prompt arrives intact" "$(gen flux2-klein-4b "${ODD}") $(cat "${FAKE}/last-call.prompt" | shasum -a 256 | cut -c1-12)" "200 $(printf '%s' "${ODD}" | shasum -a 256 | cut -c1-12)"
check "odd prompt makes one image" "$(( $(starts) - before ))" "1"

before=$(wc -l < "${T}/server.log" | tr -d ' ')
gen flux2-klein-4b "${P}" seed=7 > /dev/null
check "one log line per request" "$(( $(wc -l < "${T}/server.log" | tr -d ' ') - before ))" "1"
check "log line has no prompt" "$(grep -c "${P}" "${T}/server.log")" "0"
check "log line has model size seed and status" "$(tail -1 "${T}/server.log" | python3 -I -c 'import json,sys; d=json.loads(sys.stdin.read()); print(d["model"], d["size"], d["seed"], d["status"], sorted(d))')" "flux2-klein-4b 1024x1024 7 200 ['elapsed', 'model', 'seed', 'size', 'status', 'ts']"

stop_server
start_server --exec-timeout 2 --wait-timeout 6 --queue 1

printf 3 > "${FAKE}/sleep"
check "mflux over the exec timeout is 504" "$(gen flux2-klein-4b x) $(err)" "504 server_error None None"
sleep 1
check "timed-out mflux is killed" "$(pgrep -f "${T}/bin/mflux-generate" > /dev/null && echo alive || echo gone)" "gone"
check "timed-out request leaves no temp file" "$(ls -A "${T}/tmp" | wc -l | tr -d ' ')" "0"

printf 1 > "${FAKE}/sleep"
: > "${FAKE}/timeline"
(gen flux2-klein-4b x > "${T}/A.code") & APID=$!; sleep 0.2
(gen flux2-klein-4b x > "${T}/B.code") & BPID=$!; sleep 0.2
check "third request is 503 at once" "$(gen flux2-klein-4b x)" "503"
wait "${APID}" "${BPID}" || true
check "first request succeeds" "$(cat "${T}/A.code")" "200"
check "waiting request still succeeds" "$(cat "${T}/B.code")" "200"
check "requests never overlap" "$(awk '{print $1}' "${FAKE}/timeline" | tr '\n' ' ')" "start end start end "

stop_server
start_server --exec-timeout 30 --wait-timeout 0.5 --queue 1
printf 2 > "${FAKE}/sleep"
(gen flux2-klein-4b x > "${T}/A.code") & APID=$!; sleep 0.2
check "request over the wait timeout is 503" "$(gen flux2-klein-4b x) $(err)" "503 server_error None None"
wait "${APID}" || true

printf 1 > "${FAKE}/sleep"
rc=0
curl -s -m 0.3 -o /dev/null -X POST "http://127.0.0.1:${PORT}/v1/images/generations" -H 'Content-Type: application/json' -d '{"model":"flux2-klein-4b","prompt":"x"}' || rc=$?
check "client gives up first" "${rc}" "28"
sleep 2
check "client disconnect leaves the server alive" "$(curl -s "http://127.0.0.1:${PORT}/health")" '{"status":"ok"}'
check "client disconnect leaves no temp file" "$(ls -A "${T}/tmp" | wc -l | tr -d ' ')" "0"
check "client disconnect leaves no traceback" "$(grep -c Traceback "${T}/server.err")" "0"

check "short body is 400" "$(python3 -I - "${PORT}" <<'PY'
import socket, sys
s = socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=5)
crlf = bytes([13, 10])
s.sendall(b"POST /v1/images/generations HTTP/1.1" + crlf + b"Host: x" + crlf + b"Content-Type: application/json" + crlf + b"Content-Length: 100" + crlf + crlf + b'{"model":')
s.shutdown(socket.SHUT_WR)
head = b""
while crlf + crlf not in head:
    chunk = s.recv(4096)
    if not chunk:
        break
    head += chunk
print(head.split(b" ")[1].decode())
PY
)" "400"

printf 30 > "${FAKE}/sleep"
(gen flux2-klein-4b x > /dev/null) & sleep 0.5
kill -9 "${SPID}"; wait "${SPID}" 2>/dev/null || true
echo stale > "${T}/tmp/stale.txt"
check "killed server leaves an orphan mflux" "$(pgrep -f "${T}/bin/mflux-generate" > /dev/null && echo alive || echo gone)" "alive"
start_server --exec-timeout 2 --wait-timeout 6 --queue 1
check "startup removes stale temp files" "$(ls -A "${T}/tmp" | wc -l | tr -d ' ')" "0"
check "temp dir is private to the owner" "$(python3 -I -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "${T}/tmp")" "0o700"
check "startup kills the orphan mflux" "$(pgrep -f "${T}/bin/mflux-generate" > /dev/null && echo alive || echo gone)" "gone"

printf 30 > "${FAKE}/sleep"
(gen flux2-klein-4b x > /dev/null) & sleep 0.5
kill -TERM "${SPID}"; rc=0; wait "${SPID}" || rc=$?
check "sigterm exits cleanly" "${rc}" "0"
check "sigterm kills the mflux child" "$(pgrep -f "${T}/bin/mflux-generate" > /dev/null && echo alive || echo gone)" "gone"
check "sigterm leaves no temp file" "$(ls -A "${T}/tmp" | wc -l | tr -d ' ')" "0"
SPID=

start_server --exec-timeout 2 --wait-timeout 6 --queue 1
: > "${FAKE}/spawn"; printf 5 > "${FAKE}/sleep"
check "504 arrives even when a helper outlives mflux" "$(gen flux2-klein-4b x) $(err)" "504 server_error None None"
sleep 1
check "timed-out mflux takes its helper" "$(pgrep -f '^lllm-fake-helper ' > /dev/null && echo alive || echo gone)" "gone"
printf 30 > "${FAKE}/sleep"
(gen flux2-klein-4b x > /dev/null) & sleep 0.5
kill -TERM "${SPID}"; rc=0; wait "${SPID}" || rc=$?
check "sigterm exits cleanly with a helper" "${rc}" "0"
check "sigterm takes the mflux helper" "$(pgrep -f '^lllm-fake-helper ' > /dev/null && echo alive || echo gone)" "gone"
SPID=

start_server --exec-timeout 2 --wait-timeout 6 --queue 1
rm -f "${FAKE}/sleep" "${FAKE}/spawn"
rm -rf "${T}/tmp"
check "tmp dir removed at runtime is recreated private and empty" "$(gen flux2-klein-4b x) $(python3 -I -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "${T}/tmp" 2>/dev/null) $(ls -A "${T}/tmp" 2>/dev/null | wc -l | tr -d ' ')" "200 0o700 0"
chmod 555 "${T}/tmp" 2>/dev/null || true
before=$(wc -l < "${T}/server.log" | tr -d ' ')
check "unexpected error answers 500 and leaves one log line" "$(gen flux2-klein-4b x) $(( $(wc -l < "${T}/server.log" | tr -d ' ') - before )) $(err)" "500 1 server_error None None"
chmod 755 "${T}/tmp" 2>/dev/null || true
check "server answers after an unexpected error" "$(curl -s "http://127.0.0.1:${PORT}/health")" '{"status":"ok"}'

exit "${fail}"
