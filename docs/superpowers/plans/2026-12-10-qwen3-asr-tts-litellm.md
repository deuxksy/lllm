# Qwen3 STT · TTS · LiteLLM 연동 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** eve의 client가 `axiom.bun-bull.ts.net:4000`(LiteLLM)으로 30초 이하의 음성을 보내면 글이 돌아오고, 글을 보내면 그 글을 읽은 음성이 돌아오게 한다.

**Architecture:** axiom의 omlx가 `Qwen3-ASR-1.7B-8bit`와 `Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit`를 고정해서 올린다. LiteLLM 1.98.0이 `/v1/audio/transcriptions`와 `/v1/audio/speech`를 지금 chat과 같은 `openai/` + `api_base` 방식으로 omlx에 넘긴다. Aperture는 audio를 받지 않으므로 경로에 넣지 않는다. `tailscale serve`와 Aperture 설정은 바꾸지 않는다.

**Tech Stack:** oMLX 0.8.6rc1, mlx-audio 0.6.5, LiteLLM v1.98.0, OrbStack Kubernetes, Tailscale serve 1.104.7, bash, curl

**Spec:** `docs/superpowers/specs/2026-12-10-qwen3-asr-tts-litellm-design.md`

## Global Constraints

- 모든 `kubectl`은 `--context orbstack`을 명시한다. `ecoai.dxai.kr` context는 건드리지 않는다.
- 요청 경로에 인증을 두지 않는다. `litellm_params.api_key`는 `sk-dummy`로 고정하고 `general_settings`는 두지 않는다.
- LiteLLM image는 `ghcr.io/berriai/litellm:v1.98.0` 그대로다.
- API-visible model 이름은 `qwen3-asr-1.7b`, `qwen3-tts-1.7b`다. omlx model id는 `Qwen3-ASR-1.7B-8bit`, `Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit`이고 HF repo는 `mlx-community/` 아래 같은 이름이다. 기존 `qwen4-35b-a3b`는 그대로 둔다.
- `compose/litellm/config.yaml`과 `k8s/configmap.yaml`의 embedded config는 항상 같아야 한다.
- Aperture 설정과 `tailscale serve` 설정은 바꾸지 않는다.
- omlx model 내려받기와 설정 변경, `omlx restart`, `kubectl apply`와 rollout은 실행 전에 사용자 승인을 받는다.
- 구현은 이 plan을 commit·push한 뒤 사용자가 시작을 말할 때 시작한다(2026-12-10 사용자 결정).
- commit은 Conventional Commits로 쓴다. 말머리는 영어, 본문은 한국어고, 끝에 `Co-Authored-By: Claude Code <noreply@anthropic.com>`를 붙인다.
- 문서는 한국어로 쓰고, GFM table은 좌측 정렬 `:---`만 쓴다.

## Review Focus

1. **TTS 요청에 `voice`가 없다.** 기본 목소리로 200과 WAV가 와야 한다. Task 5 Step 3가 확인한다.
2. **STT upload가 WAV가 아닌 형식(m4a)이다.** 돌아오는 글자가 같아야 한다. Task 5 Step 4가 확인한다.
3. **말이 없는 음성이다.** 지어낸 문장이 나오면 안 된다. Task 5 Step 5가 확인한다.
4. **한국어와 영어를 섞은 글이다.** 영어 단어가 보존되어야 한다. Task 5 Step 6가 확인한다.
5. **문단 하나짜리 긴 글이다.** 200과 그만큼 긴 WAV가 와야 한다. Task 5 Step 7가 확인한다.

---

### Task 1: LiteLLM config에 STT·TTS model 추가

**Files:**
- Modify: `tests/litellm-config-check.sh`
- Modify: `compose/litellm/config.yaml`
- Modify: `k8s/configmap.yaml`

**Interfaces:**
- Produces: LiteLLM이 `GET /v1/models`로 `qwen4-35b-a3b`, `qwen3-asr-1.7b`, `qwen3-tts-1.7b`를 돌려준다. 배포는 Task 4가 한다.
- Produces: `bash tests/litellm-config-check.sh`가 model 세 개를 검증한다.

- [ ] **Step 1: 실패하는 check를 먼저 쓴다**

`tests/litellm-config-check.sh`에서 `check "compose config keeps one model"` 줄을 아래 여섯 줄로 바꾼다. 위치는 그대로 `model_name is qwen4-35b-a3b` check 앞이다.

```bash
check "compose config keeps three models" "$(yaml "${CFG}" | jsonget model_list | python3 -I -c 'import json,sys; print(len(json.load(sys.stdin)))' 2>/dev/null)" "3"
check "stt model_name is qwen3-asr-1.7b" "$(yaml "${CFG}" | jsonget model_list.1.model_name)" '"qwen3-asr-1.7b"'
check "stt model is the omlx model id" "$(yaml "${CFG}" | jsonget model_list.1.litellm_params.model)" '"openai/Qwen3-ASR-1.7B-8bit"'
check "tts model_name is qwen3-tts-1.7b" "$(yaml "${CFG}" | jsonget model_list.2.model_name)" '"qwen3-tts-1.7b"'
check "tts model is the omlx model id" "$(yaml "${CFG}" | jsonget model_list.2.litellm_params.model)" '"openai/Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit"'
check "all models share the omlx api_base" "$(yaml "${CFG}" | python3 -I -c 'import json,sys; print(len({m["litellm_params"]["api_base"] for m in json.load(sys.stdin)["model_list"]}))')" "1"
```

- [ ] **Step 2: check가 실패하는지 확인한다**

Run: `bash tests/litellm-config-check.sh`
Expected: FAIL 5개(`three models`, STT 2개, TTS 2개)와 exit 1.

- [ ] **Step 3: 두 config file에 entry를 추가한다**

`compose/litellm/config.yaml`의 `model_list` 끝에 spec 6.1의 entry 두 개를 붙인다. `k8s/configmap.yaml`의 embedded config에 같은 내용을 4칸 들여쓰기로 붙인다.

- [ ] **Step 4: check가 통과하는지 확인한다**

Run: `bash tests/litellm-config-check.sh`
Expected: FAIL 없음, exit 0.

- [ ] **Step 5: Commit**

말머리는 `feat: STT·TTS model을 LiteLLM config에 추가`다. 대상은 위의 file 세 개다.

### Task 2: `tests/audio-check.sh` 왕복 검증 script

**Files:**
- Create: `tests/audio-check-test.sh`
- Create: `tests/audio-check.sh`

**Interfaces:**
- Produces: `tests/audio-check.sh [base-url] [tts-model] [asr-model]`. 기본값은 `http://axiom.bun-bull.ts.net:4000`, `qwen3-tts-1.7b`, `qwen3-asr-1.7b`이다.
- 동작: `POST {base}/v1/audio/speech`에 `{"model":<tts-model>,"input":"안녕하세요","voice":"Sohee"}`를 보내 응답을 `mktemp` file에 저장한다. HTTP code가 200이면 그 file을 `POST {base}/v1/audio/transcriptions`에 `-F "model=<asr-model>" -F "file=@<file>"`로 보내 응답 JSON의 `text`를 읽는다.
- 동작: `text`에서 공백과 문장부호(`.` `,` `!` `?` `…`, 따옴표)를 뺀 글자열이 `안녕하세요`이고 두 code가 200이면 exit 0, 아니면 exit 1이다. TTS가 200이 아니면 STT를 부르지 않는다.
- 동작: 출력은 `audio <base> -> tts=<code> asr=<code> text=<뺀 글자열>` 한 줄이다. TTS가 실패했으면 `asr` 값은 `-`이고 `text`는 비어 있다. timeout은 `${AUDIO_CHECK_TIMEOUT:-300}`이다.
- Task 5가 이 script로 tailnet 왕복을 확인한다.

- [ ] **Step 1: 실패하는 test를 먼저 쓴다**

`tests/audio-check-test.sh`를 `tests/chat-check-test.sh`와 같은 구조로 쓴다. 임시 directory의 가짜 curl, `CALLS` 기록, `check()`를 그대로 쓴다. `write_curl <code> [body]`의 가짜 curl은 세 동작을 한다.

- args를 `curl <args>` 한 줄로 `${CALLS}`에 붙인다.
- `-o <file>`이 있으면 그 file에 `RIFF`로 시작하는 임의의 byte를 쓴다.
- args에 `/v1/audio/speech`가 있으면 `<code>`만 찍는다. 아니면 `<body>`(기본값 `{"text":"안녕 하세요."}`)와 빈 줄, `<code>`를 찍는다. 기본값에 공백과 마침표가 있는 것은 script가 그 둘을 떼는지 보기 위해서다.

test 본문의 check는 아래와 같다.

```bash
CHECK="${ROOT}/tests/audio-check.sh"

write_curl 200
: > "${CALLS}"
out="$("${CHECK}" http://proxy.test:4000 tts1 asr1)"
check "exits 0 when the round trip returns the same text" "$?" "0"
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
```

- [ ] **Step 2: test가 실패하는지 확인한다**

Run: `bash tests/audio-check-test.sh`
Expected: exit 1. `tests/audio-check.sh`가 없어서 check가 FAIL한다.

- [ ] **Step 3: `tests/audio-check.sh`를 쓴다**

Interfaces의 동작대로 쓴다. header 주석에는 쓰는 이유와 usage를 `tests/chat-check.sh`와 같은 꼴로 적는다. text 비교와 문장부호 제거는 `python3 -I`로 한다.

- [ ] **Step 4: test가 통과하는지 확인한다**

Run: `bash tests/audio-check-test.sh`
Expected: FAIL 없음, exit 0.
Run: `bash tests/chat-check-test.sh`
Expected: FAIL 없음, exit 0.

- [ ] **Step 5: Commit**

말머리는 `test: STT·TTS 왕복을 확인하는 audio-check script 추가`다. 대상은 file 두 개다.

### Task 3: omlx에 두 model 내려받고 고정하기 (axiom, 승인 뒤)

**Files:**
- Create(axiom local): `~/.omlx/models/mlx-community/Qwen3-ASR-1.7B-8bit/`
- Create(axiom local): `~/.omlx/models/mlx-community/Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit/`
- Modify(axiom local): `~/.omlx/model_settings.json`

**Interfaces:**
- Consumes: `http://127.0.0.1:18080`의 omlx admin API.
- Produces: `GET /health`의 `engine_pool`이 `model_count: 3`, `loaded_count: 3`이다. Task 4와 Task 5가 이 상태에 의존한다.
- Produces: Task 6이 적을 실측치. load 시간, `current_model_memory`, 권장 settings, 첫 요청 시간.

이 Task의 명령은 axiom에서 실행한다.

- [ ] **Step 1: 승인을 받는다**

사용자에게 두 작업을 보고하고 승인을 기다린다. model 5.2GB 내려받기, 그리고 `omlx restart`. 재시작하는 동안 chat 경로가 잠시 끊긴다.

- [ ] **Step 2: download를 시작한다**

Run: `curl -s -X POST http://127.0.0.1:18080/admin/api/hf/download -H 'Content-Type: application/json' -d '{"repo_id":"mlx-community/Qwen3-ASR-1.7B-8bit"}'`
Run: `curl -s -X POST http://127.0.0.1:18080/admin/api/hf/download -H 'Content-Type: application/json' -d '{"repo_id":"mlx-community/Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit"}'`
Expected: 둘 다 `"success":true`.

- [ ] **Step 3: 끝날 때까지 지켜본다**

`GET http://127.0.0.1:18080/admin/api/hf/tasks`를 30초 간격으로 읽어 task 상태가 completed·failed·cancelled가 되면 멈춘다.
Expected: 둘 다 completed. failed면 거기서 멈추고 task의 오류를 사용자에게 보고한다.

- [ ] **Step 4: 내려받은 model을 확인한다**

Run: `ls ~/.omlx/models/mlx-community/Qwen3-ASR-1.7B-8bit/*.safetensors | wc -l`
Expected: `1`
Run: `ls ~/.omlx/models/mlx-community/Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit/model.safetensors ~/.omlx/models/mlx-community/Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit/speech_tokenizer/model.safetensors | wc -l`
Expected: `2`
Run: `curl -s http://127.0.0.1:18080/admin/api/models | jq -r '.[].model_id' | sort`
Expected: `Qwen3-ASR-1.7B-8bit`, `Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit`, `Qwen4-35B-A3B-oQ4e-mtp` 한 줄씩.

- [ ] **Step 5: 권장 settings를 읽는다**

Run: `curl -s http://127.0.0.1:18080/admin/api/models/Qwen3-ASR-1.7B-8bit/settings/optimal | jq -c .`
Run: `curl -s http://127.0.0.1:18080/admin/api/models/Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit/settings/optimal | jq -c .`
Expected: 각 model의 권장 settings JSON. 405가 돌아오면 `POST`로 한 번 다시 보낸다. 결과는 Task 6에서 RULES.md에 적는다.

- [ ] **Step 6: 고정을 켠다**

Run: `curl -s -X PUT http://127.0.0.1:18080/admin/api/models/Qwen3-ASR-1.7B-8bit/settings -H 'Content-Type: application/json' -d '{"is_pinned": true}'`
Run: `curl -s -X PUT http://127.0.0.1:18080/admin/api/models/Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit/settings -H 'Content-Type: application/json' -d '{"is_pinned": true}'`
Expected: 둘 다 `"success":true`. Step 5에서 필수 항목(예: `trust_remote_code`)이 나오면 그 값과 합쳐 보낸다.

- [ ] **Step 7: 재시작하고 세 model이 올라왔는지 본다**

시간을 재면서 `omlx restart`를 실행한다.
Run: 120초 안에 `curl -s http://127.0.0.1:18080/health | jq -c '.engine_pool | {model_count, loaded_count, current_model_memory}'`
Expected: `"model_count":3,"loaded_count":3`. `current_model_memory`는 약 27GiB다. 걸린 시간을 적어 둔다.
`loaded_count`가 3보다 작으면 `tail -50 ~/.omlx/logs/server.log`로 실패한 model과 이유를 확인한다. memory 부족이면 TTS의 `is_pinned`만 `false`로 되돌리고 다시 재시작한다. 그 결과는 사용자에게 보고한다.

- [ ] **Step 8: omlx에 직접 왕복해 본다**

Run: `curl -s 'http://127.0.0.1:18080/v1/audio/voices?model=Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit' | jq -c .`
Expected: `Sohee`가 들어 있는 목록.
Run: `curl -s -m 300 -o /tmp/omlx-hello.wav -w 'tts=%{http_code} time=%{time_total}\n' -X POST http://127.0.0.1:18080/v1/audio/speech -H 'Content-Type: application/json' -d '{"model":"Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit","input":"안녕하세요","voice":"Sohee"}'`
Expected: `tts=200`. `file /tmp/omlx-hello.wav`가 `RIFF`·`WAVE`를 보인다.
Run: `curl -s -m 300 -w '\nasr=%{http_code} time=%{time_total}\n' -X POST http://127.0.0.1:18080/v1/audio/transcriptions -F 'model=Qwen3-ASR-1.7B-8bit' -F 'file=@/tmp/omlx-hello.wav'`
Expected: `asr=200`, `text`에 `안녕하세요`가 들어 있다. 두 `time` 값을 적어 둔다.

- [ ] **Step 9: Qwen4가 여전히 답하는지 본다**

Run: `curl -s -m 600 -X POST http://127.0.0.1:18080/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"Qwen4-35B-A3B-oQ4e-mtp","messages":[{"role":"user","content":"안녕"}],"max_tokens":32}'`
Expected: HTTP 200, `choices[0].message.content`가 비어 있지 않다.

- [ ] **Step 10: memory 상태를 기록한다**

Run: `memory_pressure | tail -1`
Expected: failure 상태가 아니다.

### Task 4: LiteLLM 배포 (axiom, 승인 뒤)

**Files:**
- 없음. Task 1의 commit을 배포한다.

**Interfaces:**
- Consumes: Task 1의 `k8s/`, Task 3의 omlx model 두 개.
- Produces: `http://127.0.0.1:32401/v1/models`가 model 세 개를 돌려준다.

이 Task의 명령은 axiom에서 실행한다.

- [ ] **Step 1: 승인을 받는다**

사용자에게 아래 두 명령을 보여주고 승인을 기다린다. 새 pod가 뜨는 동안 chat 경로가 잠시 끊긴다.

- [ ] **Step 2: 적용하고 rollout 한다**

Run: `kubectl --context orbstack apply -k k8s/`
Expected: `configmap/litellm-config configured`. 나머지는 `unchanged`.
Run: `kubectl --context orbstack rollout restart deployment litellm -n lllm`
Run: `kubectl --context orbstack rollout status deployment/litellm -n lllm --timeout=300s`
Expected: `successfully rolled out`. image가 바뀌지 않았으므로 pull은 없다.

- [ ] **Step 3: model 세 개가 보이는지 확인한다**

Run: `curl -s http://127.0.0.1:32401/v1/models | jq -r '.data[].id' | sort`
Expected: `qwen3-asr-1.7b`, `qwen3-tts-1.7b`, `qwen4-35b-a3b` 한 줄씩.

- [ ] **Step 4: chat이 회귀하지 않았는지 확인한다**

Run: `tests/chat-check.sh http://127.0.0.1:32401 qwen4-35b-a3b`
Expected: `-> http=200`.

### Task 5: tailnet 왕복 확인과 한계 기록 (eve)

**Files:**
- 없음. 기록한 결과는 Task 6이 문서에 적는다.

**Interfaces:**
- Consumes: Task 2의 `tests/audio-check.sh`, Task 4의 배포.
- Produces: Task 6이 적을 실측치와 한계.

- [ ] **Step 1: 왕복을 확인한다**

Run(eve): `tests/audio-check.sh`
Expected: `audio http://axiom.bun-bull.ts.net:4000 -> tts=200 asr=200 text=안녕하세요`, exit 0.

- [ ] **Step 2: chat 경로 세 구간과 Aperture를 확인한다**

Run(axiom): `tests/chat-check.sh http://127.0.0.1:18080 Qwen4-35B-A3B-oQ4e-mtp`
Run(axiom): `tests/chat-check.sh http://127.0.0.1:32401 qwen4-35b-a3b`
Run(eve): `tests/chat-check.sh http://axiom.bun-bull.ts.net:4000 qwen4-35b-a3b`
Run(eve): `curl -s -o /dev/null -w '%{http_code}' http://ai.bun-bull.ts.net/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"qwen4-35b-a3b","messages":[{"role":"user","content":"hi"}],"max_tokens":1}'`
Expected: 앞 셋은 `-> http=200`, 마지막은 `200`.

- [ ] **Step 3: `voice` 없이 TTS를 부른다**

Run(eve): `curl -s -o /tmp/novoice.wav -w '%{http_code}\n' -X POST http://axiom.bun-bull.ts.net:4000/v1/audio/speech -H 'Content-Type: application/json' -d '{"model":"qwen3-tts-1.7b","input":"안녕하세요"}'`
Expected: `200`이고 `file /tmp/novoice.wav`가 `RIFF`·`WAVE`다. 아니면 그 code와 응답을 적어 둔다.

- [ ] **Step 4: m4a를 받아쓰기한다**

Run(eve): `afconvert -f m4af -d aac /tmp/novoice.wav /tmp/hello.m4a`
Run(eve): `curl -s -X POST http://axiom.bun-bull.ts.net:4000/v1/audio/transcriptions -F 'model=qwen3-asr-1.7b' -F 'file=@/tmp/hello.m4a'`
Expected: `text`에서 공백과 문장부호를 뺀 글자가 `안녕하세요`다. Step 3가 200이 아니면 Step 1 왕복의 WAV로 대신한다. 아니면 그 code와 응답을 적어 둔다.

- [ ] **Step 5: 말이 없는 음성을 받아쓰기한다**

Run(eve): 1초의 무음 WAV를 만든다. `python3 -I`로 `wave` module을 써서 mono 16bit 16kHz, 모든 sample 0으로 `/tmp/silence.wav`에 저장한다.
Run(eve): `curl -s -X POST http://axiom.bun-bull.ts.net:4000/v1/audio/transcriptions -F 'model=qwen3-asr-1.7b' -F 'file=@/tmp/silence.wav'`
Expected: HTTP 200이고 `text`가 비어 있다. 글이 나오면 그 내용을 적어 둔다.

- [ ] **Step 6: 한국어와 영어를 섞은 글을 왕복한다**

Run(eve): Step 3의 TTS 요청에서 `input`만 `"오늘 Kubernetes 회의가 있습니다"`로 바꿔 `/tmp/mixed.wav`에 저장한다.
Run(eve): 그 file을 Step 4와 같은 STT 요청으로 보낸다.
Expected: `text`에서 공백·문장부호를 뺀 글자를 대소문자 구분 없이 보면 `오늘kubernetes회의가있습니다`다. 아니면 인식 결과를 그대로 적어 둔다.

- [ ] **Step 7: 긴 글을 읽는다**

Run(eve): Step 3의 TTS 요청에서 `input`만 150자 안팎의 한국어 문단 하나로 바꿔 `/tmp/long.wav`에 저장한다.
Run(eve): `afinfo /tmp/novoice.wav | grep duration`과 `afinfo /tmp/long.wav | grep duration`
Expected: HTTP 200이고 `/tmp/long.wav`의 duration이 `/tmp/novoice.wav`보다 길다.

- [ ] **Step 8: 결과를 정리한다**

Step 3부터 Step 7까지 중 기대와 다른 것을 목록으로 적는다. Task 6이 그중 code로 고칠 수 없는 것을 RULES.md의 Gotchas에 적는다.

### Task 6: 문서 동기화

**Files:**
- Modify: `README.md`
- Modify: `.ai/RULES.md`

**Interfaces:**
- Consumes: Task 1~5의 최종 상태와 실측치.
- Produces: README의 확인 명령에 `tests/audio-check.sh`가 들어간다.

- [ ] **Step 1: `README.md`를 고친다**

- 모델 목록에 `qwen3-asr-1.7b`와 `qwen3-tts-1.7b`를 omlx model id와 함께 더한다.
- "API 사용 및 연동"의 API 호출 예제에 STT와 TTS 호출을 더한다. 둘 다 `http://axiom.bun-bull.ts.net:4000`로 직접 부르고 Aperture는 거치지 않는다는 설명을 붙인다.
- tailnet 노출 확인 명령에 `tests/audio-check.sh`를 더한다.
- Aperture 설정의 `Models`는 `qwen4-35b-a3b` 그대로다. Aperture가 audio를 받지 않는다는 한 줄을 붙인다.

- [ ] **Step 2: `.ai/RULES.md`를 고친다**

- Project의 요청 경로 설명 뒤에 STT·TTS 경로 한 줄을 더한다. `client`, `axiom:4000`(tailscale serve), LiteLLM, omlx 순이고 Aperture는 없다.
- Commands의 확인에 `tests/audio-check.sh`를 더하고 전체 test 줄에 `bash tests/audio-check-test.sh`를 넣는다.
- Architecture의 모델 라우팅에 두 model을 더하고 "STT·TTS 경로" table을 만든다. 요청 경로와 노출 표와 같은 꼴로 endpoint, omlx model, 인증을 적는다.
- omlx 운용에 두 model의 고정 설정과 Task 3의 실측치(load 시간, `current_model_memory`, 첫 요청 시간)를 적는다.
- Gotchas에 세 가지를 더한다. Aperture는 `/v1/audio/*`를 받지 않는다(405). omlx 추천 목록은 HF 인기 집계라 지원 여부와 무관하다(`cohere_asr_v2`는 못 올린다). Task 5 Step 8에서 고칠 수 없다고 적힌 한계.

- [ ] **Step 3: 문서와 test가 맞는지 확인한다**

Run: `bash tests/litellm-config-check.sh && bash tests/chat-check-test.sh && bash tests/audio-check-test.sh && bash tests/tailscale-serve-test.sh`
Expected: FAIL 없음, exit 0.
Run: `grep -c -E 'qwen3-asr-1.7b|qwen3-tts-1.7b' README.md .ai/RULES.md`
Expected: 두 file 모두 `1` 이상.
README의 상대 link와 anchor가 모두 resolve된다.

- [ ] **Step 4: Commit**

말머리는 `docs: Qwen3 STT·TTS 연동으로 README와 RULES 갱신`이다. 대상은 file 두 개다.
