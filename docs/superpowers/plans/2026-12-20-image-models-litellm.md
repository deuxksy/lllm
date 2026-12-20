# 이미지 Model · MFLUX Image Server · LiteLLM 연동 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** eve의 client이 `axiom.bun-bull.ts.net:4000`(LiteLLM)으로 `flux2-klein-4b`와 `moss-image-nsfw`를 부르면 1024×1024 PNG가 `b64_json`으로 돌아오게 한다.

**Architecture:** axiom의 `127.0.0.1:18081`에 Python 표준 library만 쓴 image server를 launchd agent로 띄운다. Server는 요청마다 MFLUX 0.25.0 명령을 subprocess로 실행해 PNG를 받아 base64로 돌려준다. LiteLLM 1.98.0의 `model_list`에 `openai/` model 두 개를 `http://host.docker.internal:18081/v1`로 연결한다. Aperture와 `tailscale serve` 설정은 바꾸지 않는다.

**Tech Stack:** Python 3.14(stdlib `http.server`), MFLUX 0.25.0, launchd, LiteLLM v1.98.0, OrbStack Kubernetes, bash, curl

**Spec:** `docs/superpowers/specs/2026-12-20-image-models-litellm-design.md`

> **실행 기록(2026-12-20):** 이 plan은 Native 방식으로 실행을 마쳤다. 실행 중 실측으로 바뀐 것은 image entry의 `num_retries: 0` 추가, `drop_params` 미적용, 설치 script의 bootout 대기, 예상 못 한 오류의 응답 처리다. 현재 사실은 spec과 `.ai/RULES.md`에 있다.

## Global Constraints

- Image server는 Python 표준 library만 쓰고 repo `mise.toml`의 Python 3.14로 돈다. `127.0.0.1:18081`만 listen한다. 인증은 없다.
- API-visible model 이름은 `flux2-klein-4b`, `moss-image-nsfw`다. LiteLLM entry는 `model: openai/<이름>`, `api_base: http://host.docker.internal:18081/v1`, `api_key: sk-dummy`, `timeout: 600`, `max_retries: 0`, `num_retries: 0`이다. `general_settings`는 두지 않는다. `num_retries: 0`은 Router 재시도를 끄는 값으로, 실행 중 실측으로 추가했다(spec 6.2).
- `compose/litellm/config.yaml`과 `k8s/configmap.yaml`의 embedded config는 항상 같아야 한다. LiteLLM image는 `ghcr.io/berriai/litellm:v1.98.0` 그대로다.
- 운영 `k8s/deployment.yaml`의 `args`에서 `--detailed_debug`를 뺀다. Compose는 그대로 둔다.
- Aperture 설정과 `tailscale serve` 설정은 바꾸지 않는다.
- 모든 `kubectl`은 `--context orbstack`을 명시한다. `127.0.0.1` 명령과 `kubectl`은 axiom에서 돌린다. 다른 host에서는 `ssh axiom.bun-bull.ts.net '<명령>'`로 실행하고, background server에는 `< /dev/null`을 붙인다.
- push, axiom의 `mise install`과 launchd 설치, `kubectl apply`와 rollout은 실행 전에 사용자 승인을 받는다(Task 6 Step 1).
- 작업 branch는 `2026-12-20-image-models-litellm`이다. `main`에는 직접 commit하지 않는다. Push는 이 branch를 올리고 axiom clone도 이 branch를 본다. `main`에 합치는 방법은 plan을 마친 뒤 사용자가 정한다.
- Log와 error 응답에 prompt를 적지 않는다. MFLUX의 stderr는 server log에만 적는다.
- commit은 `git:commit` skill로 한다. Conventional Commits로 말머리는 영어, 본문은 한국어로 쓰고 끝에 `Co-Authored-By: Claude Code <noreply@anthropic.com>`를 붙인다. `.DS_Store`는 넣지 않는다.
- 문서는 한국어로 쓰고, GFM table은 좌측 정렬 `:---`만 쓴다.

## Review Focus

1. **MFLUX가 요청한 이름이 아닌 다른 이름으로 image를 저장한다.** 그 folder의 PNG를 찾아 200으로 돌려줘야 한다. Task 1 Step 5의 `renamed output is still returned`가 확인한다.
2. **Client이 응답을 기다리다가 끊는다(curl timeout).** Server는 계속 살고 임시 file을 지워야 한다. Task 2 Step 1의 `client disconnect leaves the server alive`가 확인한다.
3. **MFLUX가 exit 0으로 끝나지만 image가 없다.** 500이어야 한다. Task 1 Step 5의 `missing image is 500`이 확인한다.
4. **Prompt가 `-`로 시작하거나 따옴표·여러 줄·emoji를 섞는다.** 그대로 전달되고 한 장만 만들어야 한다. Task 1 Step 5의 `odd prompt arrives intact`가 확인한다.
5. **`Content-Length`가 보낸 byte보다 크다.** 400으로 답하고 server는 남아야 한다. Task 2 Step 1의 `short body is 400`이 확인한다.

---

## 시작 전

**Files:**
- Modify: `docs/superpowers/specs/2026-12-20-image-models-litellm-design.md`
- Modify: `docs/okf/reference/image-server-2026-12/README.md`
- Modify: `mise.toml`
- Create: `docs/superpowers/plans/2026-12-20-image-models-litellm.md`

- [ ] **Step 1: 반영분을 commit한다**

Working tree에 이미 있는 변경(spec의 Codex 검증 반영, 벤치마크 README의 "MFLUX 단일 장 확인" 절, `mise.toml` `[tools]`)과 이 plan을 commit한다. 말머리는 `docs: 이미지 model 설계에 검증 결과를 반영하고 실행 계획 추가`다. Push는 Task 6에서 한다.

### Task 1: Image server 요청 처리

**Files:**
- Create: `image-server/image_server.py`
- Create: `tests/image-server-test.sh`
- Modify: `mise.toml`

**Interfaces:**
- Produces: `python3 image-server/image_server.py [--port N] [--tmpdir DIR] [--exec-timeout S] [--wait-timeout S] [--queue N]`. 기본값은 순서대로 `18081`, `~/Library/Caches/lllm-image-server/tmp`, `240`, `200`, `2`다. Host는 `127.0.0.1`로 고정이다. Task 3의 plist가 이 command를 쓴다.
- Produces: `GET /health`는 200과 `{"status":"ok"}`다. `POST /v1/images/generations`는 200과 `{"created":<unix 초>,"data":[{"b64_json":"<PNG의 base64>"}]}`다.
- Produces: `/v1/images/generations` 요청마다 stdout에 JSON 한 줄. Key는 `ts`, `model`, `size`, `seed`, `elapsed`, `status`다. `ts`는 ISO 8601 KST고 `size`는 `"1024x1024"` 꼴이고 `elapsed`는 초다. 못 낸 값은 `null`이다. Task 6이 이 log로 재시도 여부를 본다.
- Produces: Task 2가 채우는 `Gate`, `prepare_tmpdir`, `sweep_orphans`와 signal handling.

- [ ] **Step 1: 실패하는 test를 먼저 쓴다(1차: 정상 요청과 MFLUX 호출)**

`tests/image-server-test.sh`를 `tests/tailscale-serve-test.sh`와 같은 구조(`set -euo pipefail`, `check()`, PASS/FAIL 출력, `exit "${fail}"`)로 쓴다.

Fixture:

- `T="$(mktemp -d)"`, `FAKE="${T}/fake"`, `mkdir -p "${T}/bin" "${FAKE}" "${T}/tmp"`. `PORT`는 `python3 -I`의 `socket`으로 빈 port를 하나 고른다. `trap`으로 server를 끄고 `T`를 지운다.
- 가짜 MFLUX `${T}/bin/mflux-generate-flux2`, `${T}/bin/mflux-generate-moss-image`. 둘은 같은 script고 `FAKE_MFLUX_DIR`을 읽는다. `export PATH="${T}/bin:${PATH}"`로 둔다.
  - `timeline`에 `start`, `end`를 각각 한 줄로 붙인다.
  - argv를 한 줄에 하나씩 `last-call.argv`에 쓴다. `HF_HUB_OFFLINE=<값>`을 `last-call.env`에 쓴다. `--prompt-file`이 가리키는 file 내용을 `last-call.prompt`에 그대로 쓴다.
  - 제어 file: `sleep`가 있으면 그 초만큼 잔다. `fail`가 있으면 `secret-stderr` 한 줄을 stderr에 쓰고 그 값으로 exit한다. `no-output`가 있으면 file을 만들지 않는다. `rename`이 있으면 `--output` 대신 같은 folder의 `image_1.png`에 쓴다.
  - `--width`, `--height` 크기의 PNG를 `--output`에 쓴다. `--no-metadata`가 없으면 prompt를 tEXt chunk로 넣는다. PNG는 `zlib`과 `struct`로 `python3 -I`에서 만든다.

Helper:

- `start_server [server args...]`: `python3 image-server/image_server.py --port "${PORT}" --tmpdir "${T}/tmp" <args>`를 background로 띄운다. Stdin은 `/dev/null`이고 stdout은 `${T}/server.log`, stderr은 `${T}/server.err`에 붙인다. PID는 `SPID`에 둔다. `/health`가 200이 될 때까지 0.2초 간격으로 최대 10초 기다린다.
- `stop_server`: `SPID`에 `SIGTERM`을 보내고 기다린 뒤 `SPID`를 비운다.
- `post <curl args...>`: `POST http://127.0.0.1:${PORT}/v1/images/generations`로 보내고 http code를 찍는다. `Content-Type: application/json`을 붙이고 timeout은 30초다. Body는 `${T}/resp`에 남는다.
- `json <model> <prompt> [key=value ...]`: 요청 JSON을 `python3 -I`로 만들어 찍는다. value는 `json.loads`로 읽고, 읽지 못하면 문자열 그대로 둔다.
- `gen <model> <prompt> [key=value ...]`: `post --data-binary "$(json ...)"`다.
- `err`: `${T}/resp`의 `error`에서 `<type> <param> <code>`를 찍는다. `null`은 `None`으로 찍힌다.
- `pngsize`: `${T}/resp`의 `data[0].b64_json`을 풀어 PNG signature와 `IHDR`을 확인하고 `(넓이, 높이)`를 찍는다. PNG가 아니면 exit 1이다.
- `argv_has <token>...`: 모든 token이 `${FAKE}/last-call.argv`에 각각 한 줄로 있으면 0이다.
- `argv_pair <flag>`: `${FAKE}/last-call.argv`에서 `<flag>` 바로 다음 줄을 찍는다.
- `starts`: `${FAKE}/timeline`의 `start` 줄 수를 찍는다.

Test 본문의 1차 check는 아래와 같다.

```bash
start_server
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
```

- [ ] **Step 2: test가 실패하는지 확인한다**

Run: `bash tests/image-server-test.sh`
Expected: exit 1. `image-server/image_server.py`가 없어서 check가 FAIL한다.

- [ ] **Step 3: 1차를 통과하는 `image-server/image_server.py`를 쓴다**

Python 표준 library만 쓴다. File 안의 구성은 아래와 같다.

- 상수: `MAX_BODY = 64 * 1024`, `MAX_PROMPT = 4000`, `MIN_SIDE = 512`, `MAX_SIDE = 1536`, `MAX_PIXELS = 1_572_864`.
- `MODELS: dict[str, Model]`. `Model`은 `command`, `prefix`, `mflux_args: tuple[str, ...]`를 가진 dataclass다.

| `model` | `command` | `prefix` | `mflux_args` |
| :--- | :--- | :--- | :--- |
| `flux2-klein-4b` | `mflux-generate-flux2` | 빈 문자열 | `--model flux2-klein-4b --steps 4 -q 4 --mlx-cache-limit-gb 2 --compute-precision float16` |
| `moss-image-nsfw` | `mflux-generate-moss-image` | `moss_xvstyle, ` | `--model moss-image-sft -q 4 --lora axiomofmind/Moss-image-nsfw-uncensored-lora:pytorch_lora_weights.safetensors 0.8 --lora lodestones/MOSS-Image-SFT-8-steps-dmd:lora.safetensors 1.0 --steps 8 --guidance 1 --mlx-cache-limit-gb 2` |

- `parse_size(value: object) -> tuple[int, int]`: `None`과 `"auto"`는 `(1024, 1024)`다. `"WxH"`는 두 변이 `MIN_SIDE` 이상 `MAX_SIDE` 이하이고 16의 배수이고 곱이 `MAX_PIXELS` 이하여야 한다. 아니면 `InvalidRequest("size")`를 던진다.
- `build_command(model: str, prompt_file: Path, output_file: Path, width: int, height: int, seed: int) -> list[str]`: `[command] + list(mflux_args) + ["--width", str(width), "--height", str(height), "--seed", str(seed), "--prompt-file", str(prompt_file), "--output", str(output_file), "--no-metadata"]`다. `command`는 `shutil.which`으로 `PATH`에서 찾는다.
- `generate(model: str, prompt: str, width: int, height: int, seed: int, tmpdir: Path, exec_timeout: float) -> bytes`: `tmpdir` 아래에 `tempfile.TemporaryDirectory`를 만들고 `prefix + prompt`를 `prompt.txt`에 쓴다. MFLUX를 `subprocess.run(cmd, stdin=DEVNULL, stdout=DEVNULL, stderr=PIPE, timeout=exec_timeout, env=os.environ | {"HF_HUB_OFFLINE": "1"}, check=False)`으로 돌린다. Exit code가 0이 아니면 `GenerationFailed(exit_code)`다. PNG signature로 시작하는 file이 `output_file`에 없으면 같은 folder의 `*.png` 하나를 쓴다. 그래도 없으면 `GenerationFailed(None)`이다. PNG byte를 돌려주고 임시 directory는 `finally`에서 지운다.
- `class ImageServerHandler(BaseHTTPRequestHandler)`: `protocol_version = "HTTP/1.1"`, `server_version = "lllm-image-server"`, `sys_version = ""`, `timeout = 30`이다. `do_GET`은 `/health`만 200이고 나머지는 404다. `do_POST`는 `/v1/images/generations`만 받고 나머지는 404다. 응답은 `Content-Type: application/json`과 `Content-Length`를 단다.
- `class ImageServer(ThreadingHTTPServer)`: `tmpdir`, `exec_timeout`을 담는다. `daemon_threads = True`이고 `block_on_close = False`다.
- `main(argv: list[str] | None = None) -> int`: argparse로 다섯 option을 받는다. `ImageServer(("127.0.0.1", port), ImageServerHandler)`를 띄우고 시작 log `{"ts": ..., "event": "start", "port": ..., "tmpdir": ...}`를 찍는다. `KeyboardInterrupt`로 끝나면 0이다.

- [ ] **Step 4: test가 통과하는지 확인한다**

Run: `bash tests/image-server-test.sh`
Expected: FAIL 없음, exit 0.

- [ ] **Step 5: 실패하는 test를 더 쓴다(2차: 거절, 3차: 실패·견고성·log)**

`exit "${fail}"` 앞에 아래를 더한다. `LONG`과 `OK`는 `python3 -I`로 만든 "가" 4,001자와 4,000자다.

```bash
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
```

- [ ] **Step 6: test가 실패하는지 확인한다**

Run: `bash tests/image-server-test.sh`
Expected: exit 1. 2차·3차 check가 FAIL한다.

- [ ] **Step 7: 2차·3차를 통과하도록 `image_server.py`를 채운다**

- `class InvalidRequest(Exception)`은 `param`을 담는다. 아래 표대로 검사한다.

| Input | HTTP | `type` | `param` | `code` |
| :--- | :--- | :--- | :--- | :--- |
| Body를 읽을 수 없다. `Content-Length`가 없거나 숫자가 아니거나 실제 byte 수와 다르다. Body가 `MAX_BODY`보다 크다. JSON이 아니거나 object가 아니다 | 400 | `invalid_request_error` | `null` | `null` |
| `model`이 없거나 문자열이 아니다 | 400 | `invalid_request_error` | `model` | `null` |
| `model`이 `MODELS`에 없다 | 404 | `invalid_request_error` | `model` | `model_not_found` |
| `prompt`이 없거나 문자열이 아니거나 `strip()` 뒤 비거나 `MAX_PROMPT`자보다 길다 | 400 | `invalid_request_error` | `prompt` | `null` |
| `size`가 `parse_size`의 규칙에 어긋난다 | 400 | `invalid_request_error` | `size` | `null` |
| `n`이 1이 아니다 | 400 | `invalid_request_error` | `n` | `null` |
| `seed`가 0 이상 2^32 미만의 정수가 아니다. `bool`은 정수가 아니다 | 400 | `invalid_request_error` | `seed` | `null` |
| `output_format`이 `png`가 아니다 | 400 | `invalid_request_error` | `output_format` | `null` |
| `response_format`이 `b64_json`가 아니다 | 400 | `invalid_request_error` | `response_format` | `null` |
| 모르는 path | 404 | `invalid_request_error` | `null` | `null` |
| MFLUX exit code가 0이 아니다 | 500 | `server_error` | `null` | `null` |
| PNG가 없다 | 500 | `server_error` | `null` | `null` |

- 500의 message는 각각 `Image generation failed (exit code <N>)`과 `Image generation failed (no image)`다. 404의 message는 `The model '<이름>' does not exist`다.
- Error body는 `{"error": {"message": ..., "type": ..., "param": ..., "code": ...}}` 순서다.
- `quality`, `user`, `background`, `moderation`, `output_compression`과 모르는 field는 받고 무시한다.
- `Content-Length`가 `MAX_BODY`보다 크면 최대 1 MiB까지 읽어 버린 뒤 400으로 답하고 연결을 닫는다(`close_connection = True`). 응답을 client이 읽기 전에 연결이 끊기는 일을 막기 위해서다.
- MFLUX가 실패하면 stderr의 마지막 줄을 stdout에 `{"ts": ..., "event": "mflux_stderr", "line": ...}`로 적는다.
- 요청 log 줄은 응답 직전에 찍는다. 거절된 요청도 한 줄이다.

- [ ] **Step 8: test가 통과하는지 확인한다**

Run: `bash tests/image-server-test.sh`
Expected: FAIL 없음, exit 0.

- [ ] **Step 9: `mise run test`에 넣는다**

`mise.toml` `[tasks.test]`의 `run` 끝에 `&& bash tests/image-server-test.sh`를 붙인다.
Run: `mise run test`
Expected: FAIL 없음, exit 0.

- [ ] **Step 10: Commit**

말머리는 `feat: 이미지 server 요청 처리와 MFLUX 실행 추가`다. 대상은 `image-server/image_server.py`, `tests/image-server-test.sh`, `mise.toml`이다.

### Task 2: Image server 한도와 수명 주기

**Files:**
- Modify: `image-server/image_server.py`
- Modify: `tests/image-server-test.sh`

**Interfaces:**
- Consumes: Task 1의 `generate`, `ImageServer`, `main`과 test의 `start_server`, `stop_server`, `gen`, `post`, `err`, `argv_pair`, `starts`.
- Produces: `class Gate`. `Gate(waiting: int, wait_timeout: float)`, `enter() -> bool`, `acquire() -> bool`, `release() -> None`. Task 1의 `--queue`와 `--wait-timeout`이 이 값을 채운다.
- Produces: `prepare_tmpdir(tmpdir: Path) -> None`, `sweep_orphans(tmpdir: Path) -> int`. `main`이 시작할 때 부른다.
- Produces: 503은 `{"error": {"message": "Image server is busy", "type": "server_error", "param": null, "code": null}}`, 504는 `{"error": {"message": "Image generation timed out", "type": "server_error", "param": null, "code": null}}`다.
- Produces: SIGTERM·SIGINT로 종료한다. 종료할 때 돌고 있는 MFLUX도 죽인다.

- [ ] **Step 1: 실패하는 test를 먼저 쓴다**

`tests/image-server-test.sh`의 `exit "${fail}"` 앞에 아래를 더한다. Server는 세 번 다시 띄운다.

```bash
stop_server
start_server --exec-timeout 1 --wait-timeout 6 --queue 1

printf 3 > "${FAKE}/sleep"
check "mflux over the exec timeout is 504" "$(gen flux2-klein-4b x) $(err)" "504 server_error None None"
sleep 1
check "timed-out mflux is killed" "$(pgrep -f "${T}/bin/mflux-generate" > /dev/null && echo alive || echo gone)" "gone"
check "timed-out request leaves no temp file" "$(ls -A "${T}/tmp" | wc -l | tr -d ' ')" "0"

printf 1 > "${FAKE}/sleep"
: > "${FAKE}/timeline"
(gen flux2-klein-4b x > "${T}/A.code") & sleep 0.2
(gen flux2-klein-4b x > "${T}/B.code") & sleep 0.2
check "third request is 503 at once" "$(gen flux2-klein-4b x)" "503"
wait
check "first request succeeds" "$(cat "${T}/A.code")" "200"
check "waiting request still succeeds" "$(cat "${T}/B.code")" "200"
check "requests never overlap" "$(awk '{print $1}' "${FAKE}/timeline" | tr '\n' ' ')" "start end start end "

stop_server
start_server --exec-timeout 30 --wait-timeout 0.5 --queue 1
printf 2 > "${FAKE}/sleep"
(gen flux2-klein-4b x > "${T}/A.code") & sleep 0.2
check "request over the wait timeout is 503" "$(gen flux2-klein-4b x) $(err)" "503 server_error None None"
wait

printf 1 > "${FAKE}/sleep"
rc=0
curl -s -m 0.3 -o /dev/null -X POST "http://127.0.0.1:${PORT}/v1/images/generations" -H 'Content-Type: application/json' -d '{"model":"flux2-klein-4b","prompt":"x"}' || rc=$?
check "client gives up first" "${rc}" "28"
sleep 2
check "client disconnect leaves the server alive" "$(curl -s "http://127.0.0.1:${PORT}/health")" '{"status":"ok"}'
check "client disconnect leaves no temp file" "$(ls -A "${T}/tmp" | wc -l | tr -d ' ')" "0"
check "client disconnect leaves no traceback" "$(grep -c Traceback "${T}/server.err")" "0"
```

`short body` check는 `python3 -I`의 `socket`으로 `Content-Length: 100`을 붙이고 10 byte만 보낸 뒤 쓰는 쪽을 닫는다. 응답의 status code를 찍는다.

```bash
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
```

```bash
printf 30 > "${FAKE}/sleep"
(gen flux2-klein-4b x > /dev/null) & sleep 0.5
kill -9 "${SPID}"; wait "${SPID}" 2>/dev/null || true
echo stale > "${T}/tmp/stale.txt"
check "killed server leaves an orphan mflux" "$(pgrep -f "${T}/bin/mflux-generate" > /dev/null && echo alive || echo gone)" "alive"
start_server --exec-timeout 1 --wait-timeout 6 --queue 1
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
```

- [ ] **Step 2: test가 실패하는지 확인한다**

Run: `bash tests/image-server-test.sh`
Expected: exit 1. `504`, `503`, `sigterm`, `startup` check가 FAIL한다.

- [ ] **Step 3: 한도와 수명 주기를 `image_server.py`에 넣는다**

- `Gate`: slot은 `threading.BoundedSemaphore(1 + waiting)`이고 run lock은 `threading.Lock()`이다. `enter()`는 slot의 `acquire(blocking=False)` 결과다. `acquire()`는 run lock을 `wait_timeout`초까지 기다린 결과다. `release()`는 run lock과 slot을 놓는다.
- 생성 경로: `enter()`가 거짓이면 바로 503이다. 참이면 `acquire()`가 거짓일 때 503이고, 참이면 `generate`를 부르고 `finally`에서 `release()`한다.
- `generate`는 `subprocess.run` 대신 `Popen`과 `communicate(timeout=exec_timeout)`을 쓴다. `TimeoutExpired`가 나면 MFLUX를 죽이고 `GenerationTimeout`을 던진다. Handler는 이것을 504로 바꾼다.
- 돌고 있는 MFLUX의 `Popen`은 `ImageServer.child`에 둔다. SIGTERM·SIGINT handler는 `threading.Event`를 set한다. Main thread는 `serve_forever()`를 thread에서 돌리고 `Event.wait()`로 기다린다. 깨어나면 `server.shutdown()`과 `child.kill()`을 하고, 돌고 있는 `generate`의 수인 `ImageServer.inflight`가 0이 될 때까지 최대 2초 기다린 뒤 `server.server_close()`로 끝내고 0으로 나온다. 기다리는 요청 thread의 종료를 기다리지 않는다. `generate`는 이 수를 앞뒤로 더하고 뺀다.
- `prepare_tmpdir`: `tmpdir`를 mode `0o700`으로 만들고(`parents=True`, `exist_ok=True`) 이미 있으면 `0o700`으로 되돌린다. 안의 모든 entry를 지운다.
- `sweep_orphans`: `ps -axww -o pid=,command=`의 줄에서 command에 `mflux-generate-`와 `str(tmpdir)`이 둘 다 들어간 PID에 `SIGKILL`을 보낸다. 죽인 수를 돌려준다.
- 응답을 쓰다가 `BrokenPipeError`·`ConnectionResetError`가 나면 무시한다. 임시 directory와 slot은 그래도 정리한다.

- [ ] **Step 4: test가 통과하는지 확인한다**

Run: `bash tests/image-server-test.sh`
Expected: FAIL 없음, exit 0.

- [ ] **Step 5: Commit**

말머리는 `feat: 이미지 server 한도와 수명 주기 추가`다. 대상은 `image-server/image_server.py`, `tests/image-server-test.sh`이다.

### Task 3: Image server 설치 script와 plist

**Files:**
- Create: `image-server/local.lllm-image-server.plist.tmpl`
- Create: `scripts/image-server.sh`
- Create: `tests/image-server-sh-test.sh`
- Modify: `mise.toml`

**Interfaces:**
- Produces: `scripts/image-server.sh install|uninstall|start|stop|restart|status|logs`. 모르는 명령은 usage를 stderr에 찍고 exit 2다(`scripts/tailscale-serve.sh`와 같다).
- Produces: plist `~/Library/LaunchAgents/local.lllm-image-server.plist`. Label은 `local.lllm-image-server`다. `ProgramArguments`는 `[<mise python3 절대 경로>, <repo>/image-server/image_server.py]`다. `RunAtLoad`와 `KeepAlive`는 `true`다. Log는 `~/Library/Logs/lllm-image-server.log`와 `.err`이다. `EnvironmentVariables`는 `HOME`, `LANG=en_US.UTF-8`, `PATH`(첫 항목은 `~/.local/bin`), `HF_HUB_OFFLINE=1`, `PYTHONUNBUFFERED=1`이다.
- Consumes: Task 1·2의 `image_server.py`. Task 6이 `install`, `status`, `restart`, `stop`, `start`, `logs`를 쓴다.

- [ ] **Step 1: 실패하는 test를 먼저 쓴다**

`tests/image-server-sh-test.sh`를 `tests/tailscale-serve-test.sh`와 같은 구조로 쓴다. 가짜 `launchctl`(`CALLS`에 `launchctl <args>`를 붙인다)과 가짜 `mise`(`which python3`에 `${T}/py/bin/python3`을 찍는다)를 `${T}/bin`에 두고 `PATH` 앞에 둔다. `HOME`은 `${T}/home`이다. `plistget <key.path>`는 `python3 -I`의 `plistlib`로 `PLIST`의 값을 찍는다.

```bash
export HOME="${T}/home"
SCRIPT="${ROOT}/scripts/image-server.sh"
LABEL="local.lllm-image-server"
DOM="gui/$(id -u)"
PLIST="${HOME}/Library/LaunchAgents/${LABEL}.plist"

"${SCRIPT}" install
check "install replaces a loaded agent and bootstraps the plist" "$(cat "${CALLS}")" "launchctl bootout ${DOM}/${LABEL}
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
check "start bootstraps the plist" "$(cat "${CALLS}")" "launchctl bootstrap ${DOM} ${PLIST}"
: > "${CALLS}"; "${SCRIPT}" uninstall
check "uninstall unloads the agent and removes the plist" "$(cat "${CALLS}") $(test -e "${PLIST}" && echo kept || echo removed)" "launchctl bootout ${DOM}/${LABEL} removed"
rc=0; "${SCRIPT}" bogus > /dev/null 2>&1 || rc=$?
check "unknown command exits 2" "${rc}" "2"
```

- [ ] **Step 2: test가 실패하는지 확인한다**

Run: `bash tests/image-server-sh-test.sh`
Expected: exit 1. `scripts/image-server.sh`가 없어 FAIL한다.

- [ ] **Step 3: `scripts/image-server.sh`와 plist template을 쓴다**

- `set -euo pipefail`로 시작한다. `ROOT`는 script 위치 기준이고 `LABEL="local.lllm-image-server"`, `DOMAIN="gui/$(id -u)"`, `PLIST="${HOME}/Library/LaunchAgents/${LABEL}.plist"`다.
- `install`: plist folder와 `~/Library/Logs`를 만든다. Template의 `__HOME__`, `__REPO__`, `__PYTHON__`를 치환해 `PLIST`에 쓴다. `__PYTHON__`은 `cd "${ROOT}" && mise which python3`의 출력이다. 이미 load돼 있으면 `launchctl bootout "${DOMAIN}/${LABEL}"`을 먼저 하고(실패는 무시) `launchctl bootstrap "${DOMAIN}" "${PLIST}"`을 한다.
- `uninstall`: `bootout`을 시도하고(실패는 무시) `PLIST`를 지운다.
- `start`: `PLIST`가 없으면 exit 1이다. `bootstrap`을 한다.
- `stop`: `launchctl bootout "${DOMAIN}/${LABEL}"`이다. `KeepAlive`라 job을 내리는 것이 멈추는 방법이다.
- `restart`: `launchctl kickstart -k "${DOMAIN}/${LABEL}"`이다.
- `status`: `launchctl print "${DOMAIN}/${LABEL}"`이다.
- `logs`: `tail -n 50 -f`로 `.log`와 `.err`를 본다.
- Template은 Interfaces의 key를 가진 launchd plist다. 값 자리에 `__HOME__`, `__REPO__`, `__PYTHON__`을 둔다.

- [ ] **Step 4: test가 통과하는지 확인한다**

Run: `bash tests/image-server-sh-test.sh`
Expected: FAIL 없음, exit 0.

- [ ] **Step 5: `mise run test`에 넣는다**

`mise.toml` `[tasks.test]`의 `run` 끝에 `&& bash tests/image-server-sh-test.sh`를 붙인다.
Run: `mise run test`
Expected: FAIL 없음, exit 0.

- [ ] **Step 6: Commit**

말머리는 `feat: 이미지 server launchd 설치 script 추가`다. 대상은 `image-server/local.lllm-image-server.plist.tmpl`, `scripts/image-server.sh`, `tests/image-server-sh-test.sh`, `mise.toml`이다.

### Task 4: LiteLLM config에 image model 두 개 추가

**Files:**
- Modify: `tests/litellm-config-check.sh`
- Modify: `compose/litellm/config.yaml`
- Modify: `k8s/configmap.yaml`
- Modify: `k8s/deployment.yaml`

**Interfaces:**
- Produces: LiteLLM이 `GET /v1/models`로 `flux2-klein-4b`, `moss-image-nsfw`, `qwen3-asr-1.7b`, `qwen3-tts-1.7b`, `qwen4-35b-a3b`를 돌려준다. 배포는 Task 6이 한다.
- Produces: 운영 Deployment의 `args`는 `["--config", "/app/config.yaml"]`다.

- [ ] **Step 1: 실패하는 check를 먼저 쓴다**

`tests/litellm-config-check.sh`에서 `check "compose config keeps three models"` 줄과 `check "all models share the omlx api_base"` 줄을 아래 열 줄로 바꾼다. 위치는 그대로다.

```bash
check "compose config keeps five models" "$(yaml "${CFG}" | jsonget model_list | python3 -I -c 'import json,sys; print(len(json.load(sys.stdin)))' 2>/dev/null)" "5"
check "omlx models share the omlx api_base" "$(yaml "${CFG}" | python3 -I -c 'import json,sys; print(len({m["litellm_params"]["api_base"] for m in json.load(sys.stdin)["model_list"][:3]}))')" "1"
check "image models share the image server api_base" "$(yaml "${CFG}" | python3 -I -c 'import json,sys; print({m["litellm_params"]["api_base"] for m in json.load(sys.stdin)["model_list"][3:]})')" "{http://host.docker.internal:18081/v1}"
check "flux2 model_name is flux2-klein-4b" "$(yaml "${CFG}" | jsonget model_list.3.model_name)" '"flux2-klein-4b"'
check "flux2 model is the image server model id" "$(yaml "${CFG}" | jsonget model_list.3.litellm_params.model)" '"openai/flux2-klein-4b"'
check "moss model_name is moss-image-nsfw" "$(yaml "${CFG}" | jsonget model_list.4.model_name)" '"moss-image-nsfw"'
check "moss model is the image server model id" "$(yaml "${CFG}" | jsonget model_list.4.litellm_params.model)" '"openai/moss-image-nsfw"'
check "image models use the placeholder api_key" "$(yaml "${CFG}" | python3 -I -c 'import json,sys; print([m["litellm_params"]["api_key"] for m in json.load(sys.stdin)["model_list"][3:]])')" "['sk-dummy', 'sk-dummy']"
check "image models wait 600 seconds" "$(yaml "${CFG}" | python3 -I -c 'import json,sys; print([m["litellm_params"]["timeout"] for m in json.load(sys.stdin)["model_list"][3:]])')" "[600, 600]"
check "image models retry nothing" "$(yaml "${CFG}" | python3 -I -c 'import json,sys; print([m["litellm_params"]["max_retries"] for m in json.load(sys.stdin)["model_list"][3:]])')" "[0, 0]"
```

`check "deployment pins LiteLLM v1.98.0"` 줄 뒤에 한 줄을 더한다.

```bash
check "deployment args have no --detailed_debug" "$(yaml "${DEP}" | jsonget spec.template.spec.containers.0.args)" '["--config", "/app/config.yaml"]'
```

- [ ] **Step 2: check가 실패하는지 확인한다**

Run: `bash tests/litellm-config-check.sh`
Expected: FAIL 10개, exit 1. 새 check 중 `omlx models share the omlx api_base`만 통과한다.

- [ ] **Step 3: 두 config file과 Deployment를 고친다**

`compose/litellm/config.yaml`의 `model_list` 끝에 spec 6.2의 entry 두 개를 붙인다. `k8s/configmap.yaml`의 embedded config에 같은 내용을 4칸 들여쓰기로 붙인다. `k8s/deployment.yaml`의 `args`에서 `--detailed_debug`를 뺀다.

- [ ] **Step 4: check가 통과하는지 확인한다**

Run: `bash tests/litellm-config-check.sh`
Expected: FAIL 없음, exit 0.

- [ ] **Step 5: Commit**

말머리는 `feat: 이미지 model 두 개를 LiteLLM config에 추가`다. 대상은 `tests/litellm-config-check.sh`, `compose/litellm/config.yaml`, `k8s/configmap.yaml`, `k8s/deployment.yaml`이다.

### Task 5: `tests/image-check.sh` 왕복 확인 script

**Files:**
- Create: `tests/image-check-test.sh`
- Create: `tests/image-check.sh`
- Modify: `mise.toml`

**Interfaces:**
- Produces: `tests/image-check.sh [base-url] [model]`. 기본값은 `http://axiom.bun-bull.ts.net:4000`, `flux2-klein-4b`다. Timeout은 `${IMAGE_CHECK_TIMEOUT:-300}`이다.
- 동작: `POST {base}/v1/images/generations`에 `{"model":<model>,"prompt":"책상 위 빨간 사과"}`를 보낸다. 응답의 `data[0].b64_json`을 base64로 풀어 PNG signature와 `IHDR`을 보고 byte 수와 넓이·높이를 읽는다(`python3 -I`).
- 동작: 출력은 `image <base> <model> -> http=<code> png=<byte 수>B <넓이>x<높이>` 한 줄이다. Code가 200이 아니거나 PNG가 아니면 `png` 자리는 `-`이고 exit 1이다.
- Task 6이 이 script로 tailnet 왕복을 확인한다.

- [ ] **Step 1: 실패하는 test를 먼저 쓴다**

`tests/image-check-test.sh`를 `tests/chat-check-test.sh`와 같은 구조로 쓴다. `write_curl <code> [body]`의 가짜 curl은 args를 `CALLS`에 붙이고 `<body>`, 빈 줄, `<code>`를 찍는다. `<body>`의 기본값은 `data[0].b64_json`에 1×1 PNG의 base64를 담은 JSON이다. PNG는 `zlib`·`struct`·`base64`로 `python3 -I`에서 만들고 그 byte 수를 `N`에 둔다.

```bash
CHECK="${ROOT}/tests/image-check.sh"

write_curl 200
: > "${CALLS}"
out="$("${CHECK}" http://proxy.test:4000 img1)"
check "exits 0 when an image comes back" "$?" "0"
check "reports the image result" "${out}" "image http://proxy.test:4000 img1 -> http=200 png=${N}B 1x1"
check "posts the model and a prompt" "$(grep 'proxy.test:4000/v1/images/generations' "${CALLS}" | grep -c 'img1.*책상 위 빨간 사과')" "1"

write_curl 502
rc=0
out="$("${CHECK}" http://proxy.test:4000 img1)" || rc=$?
check "exits 1 when the upstream fails" "${rc}" "1"
check "reports the failing code" "${out}" "image http://proxy.test:4000 img1 -> http=502 -"

write_curl 200 '{"data":[{"b64_json":"bm90IGEgcG5n"}]}'
rc=0
out="$("${CHECK}" http://proxy.test:4000 img1)" || rc=$?
check "exits 1 when the body is not a png" "${rc}" "1"
```

- [ ] **Step 2: test가 실패하는지 확인한다**

Run: `bash tests/image-check-test.sh`
Expected: exit 1. `tests/image-check.sh`가 없어 FAIL한다.

- [ ] **Step 3: `tests/image-check.sh`를 쓴다**

Interfaces의 동작대로 쓴다. Header 주석에는 쓰는 이유와 usage를 `tests/chat-check.sh`와 같은 꼴로 적는다.

- [ ] **Step 4: test가 통과하는지 확인한다**

Run: `bash tests/image-check-test.sh`
Expected: FAIL 없음, exit 0.
Run: `bash tests/chat-check-test.sh`
Expected: FAIL 없음, exit 0.

- [ ] **Step 5: `mise.toml`에 넣는다**

`[tasks.test]`의 `run` 끝에 `&& bash tests/image-check-test.sh`를 붙인다. `[tasks."smoke:image"]`을 만든다. `description`은 `배포된 LiteLLM으로 image 한 장을 만든다`이고 `run`은 `bash tests/image-check.sh`다.
Run: `mise run test`
Expected: FAIL 없음, exit 0.

- [ ] **Step 6: Commit**

말머리는 `test: 이미지 생성을 확인하는 image-check script 추가`다. 대상은 `tests/image-check.sh`, `tests/image-check-test.sh`, `mise.toml`이다.

### Task 6: 배포와 tailnet 왕복 확인 (승인 뒤)

**Files:**
- 없음. Step 12과 Step 14의 결과에 따라 config과 code가 바뀔 수 있다.

**Interfaces:**
- Consumes: Task 3의 `scripts/image-server.sh`, Task 4의 `k8s/`, Task 5의 `tests/image-check.sh`.
- Produces: `http://axiom.bun-bull.ts.net:4000/v1/images/generations`가 두 model로 200과 PNG를 돌려준다. Task 7이 적을 실측치.

- [ ] **Step 1: 승인을 받는다**

사용자에게 아래를 보여주고 승인을 기다린다.

1. eve: `git push -u origin 2026-12-20-image-models-litellm`. 시작 전과 Task 1~5의 commit을 올린다.
2. axiom: `cd ~/git/lllm && git fetch origin && git switch 2026-12-20-image-models-litellm && mise install`. `mise.toml`의 `uv`, `gh`, `jq`를 내려받는다.
3. axiom: `scripts/image-server.sh install`. Launchd agent `local.lllm-image-server`를 등록하고 `127.0.0.1:18081`에서 띄운다.
4. axiom: `kubectl --context orbstack apply -k k8s/`. 운영 LiteLLM pod가 한 번 다시 뜬다. 그동안 chat·STT·TTS가 잠시 끊긴다.
5. Step 13에서 image server process를 `kill -9`로 한 번 죽혔다가 다시 뜨는지 본다.

- [ ] **Step 2: 누출을 보고 push한다 (eve)**

Run: `gitleaks detect --no-banner`
Expected: `no leaks found`.
Run: `git push -u origin 2026-12-20-image-models-litellm`

- [ ] **Step 3: axiom clone을 맞춘다**

Run(axiom): `cd ~/git/lllm && git fetch origin && git switch 2026-12-20-image-models-litellm && mise install`
Run(axiom): `cd ~/git/lllm && git log --oneline -1 && mise which python3`
Expected: eve의 `git log --oneline -1`과 같은 commit이다. Python 경로에 `python/3.14`이 들어 있다.

- [ ] **Step 4: image server를 설치한다 (axiom)**

Run(axiom): `cd ~/git/lllm && scripts/image-server.sh install`
Run(axiom): `curl -s http://127.0.0.1:18081/health`
Expected: `{"status":"ok"}`.
Run(axiom): `cd ~/git/lllm && tests/image-check.sh http://127.0.0.1:18081 flux2-klein-4b`
Run(axiom): `cd ~/git/lllm && tests/image-check.sh http://127.0.0.1:18081 moss-image-nsfw`
Expected: 둘 다 `-> http=200 png=<N>B 1024x1024`. 여기서 실패하면 `scripts/image-server.sh logs`로 이유를 본다. Metal이나 cache를 못 열면 `.ai/RULES.md`의 external volume symlink 항목을 따른다. 거기서 멈추고 사용자에게 보고한다.

- [ ] **Step 5: LiteLLM을 배포한다 (axiom)**

Run(axiom): `cd ~/git/lllm && kubectl --context orbstack apply -k k8s/`
Expected: `configmap/litellm-config configured`, `deployment.apps/litellm configured`. `args`가 바뀌어서 rollout이 저절로 시작된다.
Run(axiom): `kubectl --context orbstack rollout status deployment litellm -n lllm --timeout=300s`
Expected: `successfully rolled out`. `apply`가 둘 다 `unchanged`였으면 먼저 `kubectl --context orbstack rollout restart deployment litellm -n lllm`을 한다.
Run(axiom): `curl -s http://127.0.0.1:32401/v1/models | jq -r '.data[].id' | sort`
Expected: `flux2-klein-4b`, `moss-image-nsfw`, `qwen3-asr-1.7b`, `qwen3-tts-1.7b`, `qwen4-35b-a3b` 한 줄씩.

- [ ] **Step 6: eve에서 두 model로 한 장씩 만든다**

Run(eve): `time tests/image-check.sh http://axiom.bun-bull.ts.net:4000 flux2-klein-4b`
Run(eve): `time tests/image-check.sh http://axiom.bun-bull.ts.net:4000 moss-image-nsfw`
Expected: 둘 다 `-> http=200 png=<N>B 1024x1024`, exit 0. FLUX.2는 60초 안, MOSS는 120초 안이다. 걸린 시간을 적어 둔다.

- [ ] **Step 7: 사용자가 열어볼 image를 남긴다 (eve)**

Spec 2절의 curl로 두 model의 PNG를 `docs/okf/outputs/image-e2e-2026-12-20/<model>.png`에 저장한다. Folder는 gitignore된 곳이다.
Run(eve): `file docs/okf/outputs/image-e2e-2026-12-20/*.png`
Expected: 둘 다 `PNG image data, 1024 x 1024`.

- [ ] **Step 8: 노출 범위를 확인한다**

Run(eve): `curl -s -o /dev/null -w '%{http_code}' -m 5 http://axiom.bun-bull.ts.net:18081/health`
Expected: `000`. Image server는 tailnet에서 직접 닿지 않는다.
Run(eve): `curl -s -o /dev/null -w '%{http_code}' -X POST http://ai.bun-bull.ts.net/v1/images/generations -H 'Content-Type: application/json' -d '{"model":"flux2-klein-4b","prompt":"x"}'`
Expected: `405`.
Run(axiom): `ls -A ~/Library/Caches/lllm-image-server/tmp | wc -l`
Expected: `0`.

- [ ] **Step 9: Image 생성 중에 chat과 음성이 살아 있는지 본다 (eve)**

Run(eve): `tests/chat-check.sh`를 세 번 돌려 평소 응답 시간(`curl -w '%{time_total}'`)을 적는다.
Run(eve): MOSS 요청을 background로 보내고 그동안 `tests/chat-check.sh http://axiom.bun-bull.ts.net:4000 qwen4-35b-a3b`와 `tests/audio-check.sh`를 돌린다.
Expected: 둘 다 exit 0. 생성 중 chat 응답 시간을 적어 둔다.

- [ ] **Step 10: 운영 log에 prompt가 없는지 본다 (axiom)**

Run(axiom): `kubectl --context orbstack logs -n lllm -l app=litellm --tail=3000 | grep -c '책상 위 빨간 사과'`
Expected: `0`.

- [ ] **Step 11: Upstream 실패를 한 번만 부르는지 본다**

Run(eve): `curl -s -o /dev/null -w '%{http_code}' -X POST http://axiom.bun-bull.ts.net:4000/v1/images/generations -H 'Content-Type: application/json' -d '{"model":"flux2-klein-4b","prompt":"x","n":2}'`
Run(axiom): `grep -c '"status": 400' ~/Library/Logs/lllm-image-server.log`
Expected: eve는 400이고 log의 400 줄은 1개다. 2개 이상이면 LiteLLM이 재시도하는 것이므로 router 설정을 확인해 사용자에게 보고한다.

- [ ] **Step 12: `drop_params`를 확인한다 (조건부)**

Run(eve): Step 11의 요청에서 `n` 대신 `"response_format":"b64_json"`을 보낸다.
Expected: 400(`UnsupportedParamsError`)이다. 200이면 이 Step은 끝난다.
400이면 두 config file의 image entry 두 개에 `drop_params: true`를 넣는다. `tests/litellm-config-check.sh`에 아래 줄을 더하고 Step 5를 다시 돌린 뒤 같은 요청을 보낸다. 200이면 그대로 두고 commit한다(`fix: 이미지 model에 drop_params 설정`). 그래도 400이면 되돌리고 Task 7에 client이 `response_format`과 `style`을 보내지 않는다고 적는다.

```bash
check "image models drop unsupported params" "$(yaml "${CFG}" | python3 -I -c 'import json,sys; print([m["litellm_params"]["drop_params"] for m in json.load(sys.stdin)["model_list"][3:]])')" "[True, True]"
```

- [ ] **Step 13: launchd 동작을 확인한다 (axiom)**

Run(axiom): `OLD=$(lsof -t -iTCP:18081 -sTCP:LISTEN); kill -9 "${OLD}"; sleep 5; curl -s http://127.0.0.1:18081/health; lsof -t -iTCP:18081 -sTCP:LISTEN`
Expected: `{"status":"ok"}`이고 PID가 `OLD`와 다르다.
Run(eve): MOSS 요청을 background로 보낸다. 그동안 axiom에서 `cd ~/git/lllm && scripts/image-server.sh restart`를 한다.
Run(axiom): `sleep 5; pgrep -fl mflux-generate-; ls -A ~/Library/Caches/lllm-image-server/tmp`
Expected: `pgrep`이 아무것도 못 찾고(exit 1) folder는 비어 있다.
Run(axiom): `cd ~/git/lllm && scripts/image-server.sh stop; curl -s -m 3 http://127.0.0.1:18081/health`
Expected: 응답이 없다.
Run(axiom): `cd ~/git/lllm && scripts/image-server.sh start; sleep 3; curl -s http://127.0.0.1:18081/health`
Expected: `{"status":"ok"}`.

- [ ] **Step 14: 한도의 근거를 잰다 (eve)**

Step 7의 curl에서 `"size"`를 `1024x1536`으로 바꿔 두 model의 시간을 잰다.
Expected: 둘 다 200. 시간을 적어 둔다. 240초를 넘으면 실행 한도를 올리고 Task 2의 기본값과 spec 6.1을 고친다. MOSS가 거부하면(500) MOSS의 `size` 범위를 좁히는 일을 사용자에게 먼저 보고한다.

- [ ] **Step 15: 결과를 정리한다**

Step 6부터 Step 14까지 중 기대와 다른 것을 목록으로 적는다. Task 7이 그중 문서에 남을 것을 RULES와 README에 적는다.

### Task 7: 문서 동기화

**Files:**
- Modify: `README.md`
- Modify: `.ai/RULES.md`

**Interfaces:**
- Consumes: Task 1~6의 최종 상태와 실측치.
- Produces: README의 확인 명령에 `tests/image-check.sh`가 들어간다.

- [ ] **Step 1: `README.md`를 고친다**

- 첫 문단과 모델 목록에 `flux2-klein-4b`(FLUX.2 Klein 4B)와 `moss-image-nsfw`(MOSS-Image SFT + NSFW LoRA)를 더한다. 둘 다 axiom의 MFLUX에서 실행된다.
- "배포 (Quick Start)"에 image server 설치(`scripts/image-server.sh install`과 `curl http://127.0.0.1:18081/health`)를 omlx 다음 단계로 넣고 문단 번호를 다시 맞춘다.
- tailnet 노출 확인 명령에 `tests/image-check.sh`를 더하고 mise 명령에 `mise run smoke:image`를 더한다.
- "API 사용 및 연동"에 spec 2절의 이미지 호출 예제를 더한다. `model`은 필수이고 Aperture는 거치지 않는다고 적는다. 걸리는 시간(Task 6 실측)과 Task 6 Step 12에서 정한 `response_format`·`style` 규칙을 적는다.
- "Tailscale Aperture 설정"에 Aperture가 이미지를 받지 않는다는 한 줄을 더한다.
- "라우팅 & 보안 개념"의 Mermaid와 경로 설명에 image 경로(`axiom:4000`, LiteLLM, image server `127.0.0.1:18081`, MFLUX)를 더한다. `graph LR`을 쓰고 노드 label에 따옴표·HTML tag·화살표를 쓰지 않는다.

- [ ] **Step 2: `.ai/RULES.md`를 고친다**

- Project에 image 요청 경로 한 줄을 더한다. Aperture는 없다.
- Commands에 image server 명령과 확인 명령(`tests/image-check.sh`의 기본 호출, `http://127.0.0.1:18081` 직접 호출)을 더하고 `mise run test` 설명을 갱신한다.
- Architecture의 모델 라우팅에 두 model을 더하고 "이미지 경로" table을 만든다. STT·TTS 경로 table과 같은 꼴로 요청, MFLUX model, 인증을 적는다. 이미지 model은 아직 연결하지 않았다는 문장을 지운다.
- "두 배포 경로"에 운영 `--detailed_debug`를 뺀 사실을 적는다.
- omlx 운용 뒤에 "Image server 운용" 절을 만든다. 설치, 갱신(`git pull` 뒤 `scripts/image-server.sh restart`), log 위치, 한도값을 적는다.
- Gotchas를 갱신한다. Aperture의 `/v1/images/generations` 405 줄은 그대로 두고, 운영 pod log에 prompt가 남지 않는다는 줄과 Image 생성 중 omlx chat 응답이 느려진다는 줄(Task 6 실측), MOSS 뒤에 기다린 FLUX.2는 60초를 넘는다는 줄을 더한다.

- [ ] **Step 3: 문서와 test가 맞는지 확인한다**

Run: `mise run test`
Expected: FAIL 없음, exit 0.
Run: `grep -c -E 'flux2-klein-4b|moss-image-nsfw' README.md .ai/RULES.md`
Expected: 두 file 모두 `1` 이상.
README와 RULES의 상대 link와 anchor가 모두 resolve된다.

- [ ] **Step 4: Commit하고 push한다**

말머리는 `docs: 이미지 model 연동으로 README와 RULES 갱신`이다. Push는 사용자에게 확인한 뒤 한다.

