#!/bin/bash
# stable-diffusion.cpp sd-server로 한 model의 장당 시간, memory, omlx chat 응답을 잰다.
# usage: measure.sh <name> <port> <prompt-file> <openai|sdapi> -- <sd-server args>
# env:   SDCPP_HOME        sd-server가 있는 folder (기본 ~/.local/share/stable-diffusion.cpp)
#        OUT_DIR           결과를 쓸 folder (기본 ./out)
#        OMLX_URL          chat 응답을 잴 omlx endpoint (기본 http://127.0.0.1:18080)
#        OMLX_MODEL        (기본 Qwen4-35B-A3B-Uncensored-MLX-oQ4e)
#        SDAPI_EXTRA_JSON  sdapi 요청에 더 넣을 JSON (예: steps, cfg_scale, lora). 기본 {}
set -u

NAME=$1
PORT=$2
PROMPT_FILE=$3
API=$4
shift 4
[ "${1:-}" = "--" ] && shift
SDCPP_HOME=${SDCPP_HOME:-$HOME/.local/share/stable-diffusion.cpp}
OUT_DIR=${OUT_DIR:-$PWD/out}
OMLX_URL=${OMLX_URL:-http://127.0.0.1:18080}
OMLX_MODEL=${OMLX_MODEL:-Qwen4-35B-A3B-Uncensored-MLX-oQ4e}
SDAPI_EXTRA_JSON=${SDAPI_EXTRA_JSON:-'{}'}

# 밑에서 sd-server folder로 이동하므로 prompt 경로를 미리 절대 경로로 바꾼다.
PROMPT_FILE=$(cd "$(dirname "$PROMPT_FILE")" && pwd)/$(basename "$PROMPT_FILE")
mkdir -p "$OUT_DIR"
cd "$SDCPP_HOME" || exit 1

chat() {
  curl -s -m 60 -o /dev/null -w '%{time_total}' -X POST "$OMLX_URL/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    -d "{\"model\":\"$OMLX_MODEL\",\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}],\"max_tokens\":1}" < /dev/null
}

# 종료할 때 peak memory를 받으려면 time으로 감싸야 한다. stdin을 끊지 않으면 server가 호출한 script를 읽어 버린다.
/usr/bin/time -l ./bin/sd-server --listen-ip 127.0.0.1 --listen-port "$PORT" "$@" -v < /dev/null \
  > "$OUT_DIR/$NAME-server.out" 2> "$OUT_DIR/$NAME-server.time" &
TP=$!
ready=0
for i in $(seq 1 90); do
  if curl -s -m 2 -o /dev/null "http://127.0.0.1:$PORT/v1/models" < /dev/null; then ready=1; break; fi
  kill -0 "$TP" 2>/dev/null || break
  sleep 2
done
echo "[$NAME] server ready=$ready after ~$((i * 2))s"
if [ "$ready" != 1 ]; then tail -n 20 "$OUT_DIR/$NAME-server.time"; exit 1; fi

# pgrep -f는 time wrapper도 찾으므로 port로 찾는다.
SRV=$(lsof -nP -iTCP:"$PORT" -sTCP:LISTEN -t < /dev/null | head -1)
( while kill -0 "$SRV" 2>/dev/null; do ps -o rss= -p "$SRV"; sleep 1; done ) > "$OUT_DIR/$NAME-rss.txt" 2>/dev/null &
SAMPLER=$!

BODY=$(python3 -c '
import json, sys
prompt = open(sys.argv[1]).read().strip()
extra = json.loads(sys.argv[3])
if sys.argv[2] == "sdapi":
    body = {"prompt": prompt, "width": 1024, "height": 1024, "seed": 42}
    body.update(extra)
else:
    body = {"model": "sd-cpp-local", "prompt": prompt, "n": 1, "size": "1024x1024"}
print(json.dumps(body))
' "$PROMPT_FILE" "$API" "$SDAPI_EXTRA_JSON" < /dev/null)
PATH_API=/v1/images/generations
[ "$API" = sdapi ] && PATH_API=/sdapi/v1/txt2img

req() {
  curl -s -m 900 -o "$OUT_DIR/$NAME-$1.json" -w "[$NAME] req$1 http=%{http_code} time=%{time_total}s\n" \
    -X POST "http://127.0.0.1:$PORT$PATH_API" -H 'Content-Type: application/json' -d "$BODY" < /dev/null
}

echo "[$NAME] chat baseline (s): $(chat) $(chat) $(chat)"
req 1
( req 2 > "$OUT_DIR/$NAME-req2.txt" ) &
R2=$!
sleep 3
echo "[$NAME] chat during generation (s): $(chat) $(chat) $(chat)"
wait "$R2"
cat "$OUT_DIR/$NAME-req2.txt"
req 3
echo "[$NAME] max rss: $(sort -n "$OUT_DIR/$NAME-rss.txt" | tail -1 | awk '{printf "%.2f GB", $1 / 1048576}')"

kill -TERM "$SRV" 2>/dev/null
wait "$TP" 2>/dev/null
kill "$SAMPLER" 2>/dev/null
wait "$SAMPLER" 2>/dev/null
echo "[$NAME] chat after (s): $(chat) $(chat)"
echo "[$NAME] peak memory:"
awk '/ real |peak memory footprint|maximum resident/' "$OUT_DIR/$NAME-server.time"
echo "[$NAME] timings:"
tr '\r' '\n' < "$OUT_DIR/$NAME-server.out" | awk '/completed in|s\/it\]/' | tail -24
