# omlx Qwen4 · LiteLLM · Aperture 연동 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** eve의 curl이 `ai.bun-bull.ts.net`(Aperture)로 날씨 질문을 보내면, OrbStack K8s의 LiteLLM이 axiom의 omlx를 거쳐 `mlx-community/Qwen4-35B-A3B-oQ4e-mtp`가 답하게 한다. 요청 경로에는 인증이 없다.

**Architecture:** axiom에서 launchd agent가 omlx를 `127.0.0.1:18080`에 띄운다. OrbStack K8s의 LiteLLM이 `host.docker.internal:18080`으로 호출하고, Service의 NodePort `32401`을 axiom의 `tailscale serve`가 tailnet `4000`으로 내보낸다. Aperture의 `LiteLLM` provider가 그 주소를 가리킨다.

**Tech Stack:** oMLX 0.8.6rc1, LiteLLM v1.98.0, OrbStack Kubernetes, Tailscale serve 1.104.7, launchd, sylph(Aperture config)

**Spec:** `docs/superpowers/specs/2026-12-09-omlx-qwen4-litellm-aperture-design.md`

## Global Constraints

- 모든 `kubectl`은 `--context orbstack`을 명시한다. `ecoai.dxai.kr` context는 건드리지 않는다.
- 요청 경로에 인증을 두지 않는다. omlx는 `127.0.0.1:18080`, `auth.api_key: null`. LiteLLM은 `master_key` 없음. `litellm_params.api_key`는 `sk-dummy`로 고정한다.
- LiteLLM image는 `ghcr.io/berriai/litellm:v1.98.0` 그대로다.
- API-visible model 이름은 `qwen4-35b-a3b`, omlx model은 `Qwen4-35B-A3B-oQ4e-mtp`, HF repo는 `mlx-community/Qwen4-35B-A3B-oQ4e-mtp`다.
- NodePort `32401`, tailscale serve port `4000`, Compose ports `127.0.0.1:32400:4000`.
- `compose/litellm/config.yaml`과 `k8s/configmap.yaml`의 embedded config는 항상 같아야 한다.
- Secret file 삭제와 모든 commit·push는 사용자 승인 뒤에만 실행한다. 이 plan의 commit step은 승인 전까지 건너뛴다.
- 문서는 한국어로 쓰고, GFM table은 좌측 정렬 `:---`만 쓴다.

## Review Focus

1. **Authorization header가 붙은 요청도 통과해야 한다.** Aperture는 provider에 저장된 key를 보낼 수 있다. Task 6 Step 3가 `Authorization: Bearer anything`으로 같은 200을 확인한다.
2. **omlx 재시작 뒤 첫 요청은 차가운 load라 오래 걸린다.** Task 8 Step 3가 `restart` 뒤 긴 timeout으로 200을 확인한다.
3. **Aperture PUT은 hash가 어긋나면 실패한다.** Task 7 Step 4가 실패 시 hash를 다시 읽어 한 번 재시도한다.
4. **64GB machine에서 model load가 memory 부족으로 실패할 수 있다.** Task 5 Step 2가 507일 때 `qwen4_ple_ssd_offload`로 재시도한다.
5. **OrbStack update 뒤 pod에서 `host.docker.internal`이 안 풀릴 수 있다.** Task 6 Step 3의 실패 분기가 pod log의 name resolution 오류를 확인하고 `hostAliases` 등록으로 돌아간다.

---

### Task 1: omlx launchd agent

> 2026-12-09 Task 11에서 brew 관리 모드로 교체되었다. 이 Task가 만든 `macos/` file과 test는 삭제됐다. 아래는 당시의 실행 기록이다.

**Files:**
- Create: `macos/com.omlx.serve.plist`
- Create: `macos/omlx-agent.sh`
- Modify: `~/.omlx/settings.json` (axiom local, git 추적 안 함)

**Interfaces:**
- Produces: `http://127.0.0.1:18080`의 OpenAI API와 `/admin/api/*`. 둘 다 key 없이 호출된다.
- Produces: `macos/omlx-agent.sh install|restart|uninstall|status`

- [ ] **Step 1: `~/.omlx/settings.json` 값을 맞춘다**

서버가 내려간 상태에서 아래 값을 설정한다.

| Key | 값 |
| :--- | :--- |
| `server.host` | `127.0.0.1` |
| `server.port` | `18080` |
| `auth.api_key` | `null` |
| `auth.skip_api_key_verification` | `true` |

Run: `jq -c '{host: .server.host, port: .server.port, api_key: .auth.api_key, skip: .auth.skip_api_key_verification}' ~/.omlx/settings.json`
Expected: `{"host":"127.0.0.1","port":18080,"api_key":null,"skip":true}`

- [ ] **Step 2: `macos/com.omlx.serve.plist`를 작성한다**

Label `com.omlx.serve`. Program은 `/opt/homebrew/opt/omlx/bin/omlx serve`. `RunAtLoad`와 `KeepAlive`는 `true`. stdout·stderr는 `__HOME__/.omlx/logs/launchd.log`. `PATH`는 `/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin`. 개인 경로는 `__HOME__` placeholder로 두고 설치 때 치환한다.

- [ ] **Step 3: `macos/omlx-agent.sh`를 작성한다**

`install`는 placeholder를 치환해 `~/Library/LaunchAgents/com.omlx.serve.plist`에 두고 `launchctl bootstrap gui/$(id -u)`로 등록한다. 이미 등록돼 있으면 먼저 `bootout`한다. `restart`는 `launchctl kickstart -k`, `uninstall`은 `bootout` 뒤 plist 삭제, `status`는 `launchctl print`의 state와 `curl http://127.0.0.1:18080/v1/models`의 HTTP code를 출력한다.

- [ ] **Step 4: 설치하고 응답을 확인한다**

Run: `macos/omlx-agent.sh install`
Run: 60초 안에 `curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18080/v1/models`
Expected: `200`
Run: `curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18080/admin/api/models`
Expected: `200`
Run: `lsof -nP -iTCP:18080 -sTCP:LISTEN`
Expected: `127.0.0.1:18080 (LISTEN)`

- [ ] **Step 5: 응답이 없으면 `~/.cache` 접근을 확인한다**

Step 4에서 60초 동안 `000`이면 `sample <pid> 5`로 stack을 채취한다. main thread가 `os.listdir`의 `open()`에서 멈춰 있으면 omlx가 external volume으로 연결된 symlink 아래를 여는 중이다. `~/.cache/huggingface`이 symlink면 내장 disk의 실제 directory로 바꾼다(2026-12-09에 적용). 그다음 `macos/omlx-agent.sh install` 뒤 Step 4를 다시 실행한다.

- [ ] **Step 6: brew service가 멈춘 채인지 확인한다**

Run: `brew services list | grep omlx`
Expected: `omlx         none`

### Task 2: Model download

**Files:**
- Create: `~/.omlx/models/mlx-community/Qwen4-35B-A3B-oQ4e-mtp/` (axiom local, 32.8GiB)

**Interfaces:**
- Consumes: Task 1의 `http://127.0.0.1:18080/admin/api/*`
- Produces: omlx model id `Qwen4-35B-A3B-oQ4e-mtp`. Task 5와 Task 6이 이 id를 쓴다.

- [ ] **Step 1: download를 시작한다**

Run: `curl -s -X POST http://127.0.0.1:18080/admin/api/hf/download -H 'Content-Type: application/json' -d '{"repo_id":"mlx-community/Qwen4-35B-A3B-oQ4e-mtp"}'`
Expected: `"success":true`

- [ ] **Step 2: 끝날 때까지 지켜본다**

`GET http://127.0.0.1:18080/admin/api/hf/tasks`를 30초 간격으로 읽어 task 상태가 completed·failed·cancelled가 되면 멈춘다.

- [ ] **Step 3: 내려받은 model을 확인한다**

Run: `ls ~/.omlx/models/mlx-community/Qwen4-35B-A3B-oQ4e-mtp/*.safetensors | wc -l`
Expected: `7`
Run: `curl -s http://127.0.0.1:18080/admin/api/models | jq -r '.[].model_id'`
Expected: `Qwen4-35B-A3B-oQ4e-mtp`
Run: `cat ~/.omlx/models/mlx-community/Qwen4-35B-A3B-oQ4e-mtp/.cache/huggingface/download/commit.txt 2>/dev/null`
Expected: 40자리 commit hash. 없으면 `.metadata` file에서 hash를 찾아 기록한다.

### Task 3: LiteLLM config와 manifest

**Files:**
- Create: `tests/litellm-config-check.sh`
- Modify: `compose/litellm/config.yaml`
- Modify: `k8s/configmap.yaml`
- Modify: `k8s/service.yaml`
- Modify: `k8s/deployment.yaml`
- Modify: `k8s/kustomization.yaml`
- Modify: `compose/compose.yml`

**Interfaces:**
- Produces: LiteLLM이 `GET /v1/models`로 `qwen4-35b-a3b`를 돌려준다. 인증 없이 `http://127.0.0.1:32401`로 접근한다.
- Produces: `bash tests/litellm-config-check.sh`. 항목마다 PASS/FAIL 한 줄을 출력하고 FAIL이 하나라도 있으면 exit 1한다.

- [ ] **Step 1: `tests/litellm-config-check.sh`를 작성하고 돌려 실패를 확인한다**

검증 항목은 Step 7의 목록이다. bash와 `python3 -I`만 쓴다.
Run: `bash tests/litellm-config-check.sh`
Expected: FAIL. `model_list`가 비어 있고 `service`에 nodePort가 없다.

- [ ] **Step 2: `compose/litellm/config.yaml`을 쓴다**

```yaml
model_list:
  # omlx on axiom, reachable from OrbStack containers and pods
  - model_name: qwen4-35b-a3b
    litellm_params:
      model: openai/Qwen4-35B-A3B-oQ4e-mtp
      api_base: http://host.docker.internal:18080/v1
      api_key: sk-dummy
```

`general_settings`는 두지 않는다.

- [ ] **Step 3: `k8s/configmap.yaml`의 embedded config를 같은 내용으로 맞춘다**

- [ ] **Step 4: `k8s/service.yaml`을 고친다**

`metadata.annotations`을 지운다. `ports[0]`에 `nodePort: 32401`을 더하고 `type: NodePort`로 바꾼다.

- [ ] **Step 5: `k8s/deployment.yaml`과 `k8s/kustomization.yaml`에서 Secret 참조를 지운다**

`spec.template.spec.containers[0].envFrom` block과 `resources`의 `secret.yaml`을 지운다.

- [ ] **Step 6: `compose/compose.yml`을 고친다**

`environment` block을 지우고 ports를 `"127.0.0.1:32400:4000"`으로 바꾼다.

- [ ] **Step 7: 구조 검증을 다시 돌려 통과를 확인한다**

Run: `bash tests/litellm-config-check.sh`
Expected: `PASS` 전부. 검증 항목은 아래와 같다.
- 두 config file이 YAML로 읽히고, `model_list[0].model_name == "qwen4-35b-a3b"`, `general_settings`가 없다.
- configmap의 embedded config가 `compose/litellm/config.yaml`와 byte 단위로 같다.
- service에 `tailscale.com` annotation이 없고 nodePort가 `32401`이다.
- deployment에 `envFrom`이 없고 kustomization에 `secret.yaml`이 없다.
- compose.yml의 ports가 `127.0.0.1:32400:4000`이고 `environment`가 없다.

Run: `kubectl --context orbstack apply -k k8s/ --dry-run=client`
Expected: 오류 없이 resource 목록을 출력한다.

- [ ] **Step 8: Commit (승인 뒤)**

```bash
git add compose/litellm/config.yaml compose/compose.yml k8s/configmap.yaml k8s/service.yaml k8s/deployment.yaml k8s/kustomization.yaml tests/litellm-config-check.sh
git commit -m "feat: LiteLLM을 omlx Qwen4 단일 model과 인증 없는 구성으로 전환"
```

### Task 4: K8s 배포

**Files:**
- Modify(cluster): `lllm` namespace의 Service·Deployment

**Interfaces:**
- Consumes: Task 3의 `k8s/`
- Produces: `http://127.0.0.1:32401`의 LiteLLM. Task 6이 이 port를 tailnet으로 내보낸다.

- [ ] **Step 1: namespace를 만들고 남아 있는 `service/litellm`의 finalizer를 걷어내 사라지게 한다**

Namespace가 없으면 API가 orphan object의 write를 거부하므로 먼저 만든다.
Run: `kubectl --context orbstack apply -f k8s/namespace.yaml`
Expected: `namespace/lllm created`
Run: `kubectl --context orbstack patch service litellm -n lllm --type=merge -p '{"metadata":{"finalizers":null}}'`
Run: `kubectl --context orbstack get service litellm -n lllm`
Expected: `NotFound`

- [ ] **Step 2: 배포한다**

Run: `kubectl --context orbstack apply -k k8s/`
Run: `kubectl --context orbstack rollout status deployment/litellm -n lllm --timeout=300s`
Expected: `successfully rolled out`

- [ ] **Step 3: 인증 없이 닿는지 확인한다**

Run: `curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:32401/health/liveliness`
Expected: `200`
Run: `curl -s http://127.0.0.1:32401/v1/models | jq -r '.data[].id'`
Expected: `qwen4-35b-a3b`
Run: 같은 요청에 `-H 'Authorization: Bearer anything'`를 더한다.
Expected: 같은 `200`.

### Task 5: Model 설정과 load

**Files:**
- Modify(axiom local): `~/.omlx/model_settings.json`

**Interfaces:**
- Consumes: Task 2의 model id
- Produces: `POST http://127.0.0.1:18080/v1/chat/completions`가 `Qwen4-35B-A3B-oQ4e-mtp`로 응답한다.

- [ ] **Step 0: omlx venv에 `xgrammar==0.2.9`을 설치한다**

Model의 remote tokenizer code가 `xgrammar`를 import하고 transformers는 그 import를 실제로 실행해 검증한다. 없으면 load가 409로 실패한다.
Run: `/opt/homebrew/opt/omlx/libexec/bin/pip install "xgrammar==0.2.9"`
Run: `omlx restart`

- [ ] **Step 1: model 설정을 켠다**

Run: `curl -s -X PUT http://127.0.0.1:18080/admin/api/models/Qwen4-35B-A3B-oQ4e-mtp/settings -H 'Content-Type: application/json' -d '{"trust_remote_code": true, "is_pinned": true, "qwen4_ple_ssd_offload": true}'`
Expected: `"success":true`

- [ ] **Step 2: load한다**

`is_pinned`을 켰으면 omlx가 재시작할 때 미리 올린다. 그래서 직접 load하면 아래처럼 409가 돌아올 수 있다.
Run: `omlx restart`
Run: `curl -s http://127.0.0.1:18080/health | jq -c '.engine_pool | {loaded_count, current_model_memory}'`
Expected: `"loaded_count":1`, memory 약 23.5GB

- [ ] **Step 3: omlx에 직접 질문한다**

Run: `curl -s -m 600 -X POST http://127.0.0.1:18080/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"Qwen4-35B-A3B-oQ4e-mtp","messages":[{"role":"user","content":"안녕"}],"max_tokens":32}'`
Expected: HTTP 200, `choices[0].message.content`가 비어 있지 않다.

- [ ] **Step 4: memory 상태를 기록한다**

Run: `memory_pressure | tail -1`
Expected: failure 상태가 아니다.

### Task 6: tailscale serve

**Files:**
- Create: `scripts/tailscale-serve.sh`

**Interfaces:**
- Consumes: Task 4의 `127.0.0.1:32401`
- Produces: `http://axiom:4000`. Task 7의 Aperture baseurl이 된다.

- [ ] **Step 1: `scripts/tailscale-serve.sh`를 작성한다**

`on`은 `tailscale serve --bg --http=4000 http://127.0.0.1:32401`, `off`는 같은 명령에 `off`, `status`는 `tailscale serve status`를 실행한다.

- [ ] **Step 2: 켠다**

Run: `scripts/tailscale-serve.sh on`
Run: `tailscale serve status`
Expected: `4000`가 `http://127.0.0.1:32401`을 가리킨다.

- [ ] **Step 3: tailnet 주소로 닿는지 확인한다**

Task 5가 끝난 뒤 실행한다.

Run: `curl -s -o /dev/null -w '%{http_code}' http://axiom.bun-bull.ts.net:4000/health/liveliness`
Expected: `200`
Run: `curl -s -m 600 -X POST http://axiom.bun-bull.ts.net:4000/v1/chat/completions -H 'Content-Type: application/json' -H 'Authorization: Bearer anything' -d '{"model":"qwen4-35b-a3b","messages":[{"role":"user","content":"안녕"}],"max_tokens":32}'`
Expected: HTTP 200과 content.
실패하면 `kubectl --context orbstack logs -n lllm -l app=litellm --tail=50`에서 `host.docker.internal` name resolution 오류를 찾는다. 있으면 `k8s/deployment.yaml`의 pod spec에 `hostAliases`로 `0.250.250.254`와 `host.docker.internal`을 등록하고 Task 4 Step 2부터 다시 한다.

- [ ] **Step 4: Commit (승인 뒤)**

```bash
git add scripts/tailscale-serve.sh
git commit -m "feat: tailscale serve script 추가"
```

### Task 7: Aperture 연동 (sylph repo)

**Files:**
- Modify: `~/git/sylph/tests/apply-aperture-test.sh`
- Modify: `~/git/sylph/scripts/apply-aperture.sh`
- Modify: `~/git/sylph/aperture/config.json`
- Modify(live): Aperture `providers.LiteLLM`

**Interfaces:**
- Consumes: Task 6의 `http://axiom:4000`
- Produces: `GET http://ai/v1/models`에 `qwen4-35b-a3b`가 `LiteLLM` provider로 나온다.

- [ ] **Step 1: test를 고쳐 실패를 확인한다**

`tests/apply-aperture-test.sh`에서 "rejects empty LiteLLM API key before PUT" case를 "LiteLLM API key가 없어도 PUT까지 진행하고 `providers.LiteLLM.apikey`를 config.json 값 그대로 둔다"로 바꾼다. mock `kubectl`이 실패해도 진행해야 한다.
Run: `bash tests/apply-aperture-test.sh`
Expected: FAIL

- [ ] **Step 2: `scripts/apply-aperture.sh`를 고친다**

`LITELLM_API_KEY`가 비었을 때 종료하는 block과 Kubernetes Secret 조회를 지운다. key가 환경변수나 `.env`에 있을 때만 `providers.LiteLLM.apikey`에 넣는다.
Run: `bash tests/apply-aperture-test.sh`
Expected: `PASS` 전부

- [ ] **Step 3: `aperture/config.json`을 고친다**

`providers.LiteLLM`의 `baseurl`을 `http://axiom:4000`, `models`를 `["qwen4-35b-a3b"]`로 바꾼다. `apikey`는 빈 문자열 그대로 둔다.

- [ ] **Step 4: live 설정을 `LiteLLM` provider만 바꿔 돌려놓는다**

`GET http://ai/api/config`의 `hash`와 `config`를 읽는다. `config` 안에서 `providers.LiteLLM`의 `baseurl`, `models`, `apikey`만 Step 3처럼 바꾸고 나머지는 건드리지 않는다. `{"hash": <읽은 hash>, "config": <바꾼 JSON 문자열>}`로 `PUT http://ai/api/config`에 보낸다.
Expected: HTTP 200. 409면 hash를 다시 읽어 한 번 더 시도한다.

- [ ] **Step 5: 확인한다**

적용 전후로 `curl -s http://ai/v1/models`를 비교한다.
Expected: `qwen4-35b-a3b | provider: LiteLLM | endpoints: ['/v1/chat/completions']`가 추가되고, 다른 provider의 model 수는 그대로다.

### Task 8: 최종 확인 (eve)

- [ ] **Step 1: eve에서 날씨를 묻는다**

Run: `ssh -o BatchMode=yes -o ConnectTimeout=10 eve curl -s -m 600 -w '\nhttp=%{http_code}\n' http://ai.bun-bull.ts.net/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"qwen4-35b-a3b","messages":[{"role":"user","content":"오늘 날씨 어때?"}]}'`
Expected: `http=200`과 `message.role == "assistant"`인 content.

- [ ] **Step 2: omlx log에서 호출이 model까지 닿았는지 확인한다**

Run: `tail -30 ~/.omlx/logs/server.log`
Expected: 방금 요청의 chat completion 기록이 있다.

- [ ] **Step 3: 재시작 뒤에도 답하는지 확인한다**

Run: `omlx restart`
Run: Step 1을 `-m 900`으로 다시 실행한다.
Expected: `http=200`

### Task 9: 문서 동기화

**Files:**
- Modify: `README.md`
- Modify: `.ai/RULES.md`

**Interfaces:**
- Consumes: Task 1~8의 최종 상태

- [ ] **Step 1: `README.md`를 고친다**

요약과 모델 목록을 `qwen4-35b-a3b` 하나로 바꾼다. 접속 주소를 `http://axiom:4000`으로 바꾸고, Secret 복호화 절차와 `LITELLM_MASTER_KEY` 사용을 지운다. `tailscale serve` 적용 방법을 넣는다.

- [ ] **Step 2: `.ai/RULES.md`를 고친다**

모델 라우팅을 `qwen4-35b-a3b`(omlx `Qwen4-35B-A3B-oQ4e-mtp`)로 바꾼다. Secret 암호화·operator 설치·재설치 절차를 지우고 omlx agent와 `tailscale serve` 절차로 바꾼다. Gotchas에 "brew 관리 모드는 응답하지 않는다", "`host.docker.internal`은 pod에서 Mac loopback까지 닿는다"를 더한다.

- [ ] **Step 3: 문서가 codebase와 맞는지 확인한다**

Run: `grep -nE 'sops |helm |tailscale\.com/expose|VLLM_API_KEY|source compose/\.env|Bearer |os\.environ/' README.md .ai/RULES.md`
Expected: 출력 없음. `master_key`와 `LITELLM_MASTER_KEY`는 "두지 않는다"는 설명과 과거 구성 기록에만 남는다.
Run: `tests/chat-check.sh http://axiom.bun-bull.ts.net:4000 qwen4-35b-a3b`
Expected: `-> http=200`. `/v1/models`는 omlx가 내려가 있어도 200이므로 경로 확인에는 쓰지 않는다.
Run: `grep -c 'qwen4-35b-a3b' README.md .ai/RULES.md`
Expected: 두 file 모두 `1` 이상.
Run: README의 상대 link와 anchor가 모두 resolve된다.

- [ ] **Step 4: Commit (승인 뒤)**

```bash
git add README.md .ai/RULES.md docs/superpowers
git commit -m "docs: omlx Qwen4 연동 구성으로 README와 RULES 갱신"
```

### Task 10: Secret file 정리 (사용자 승인 뒤)

- [x] **Step 1: 승인을 받는다**

2026-12-09에 사용자가 "사용하지 않는 Secret 삭제"를 요청했다. 대상은 `k8s/secret.enc.yaml`, `compose/.env.encrypted`, `.sops.yaml`과 평문 Secret file이다.

- [x] **Step 2: 지운다**

실제로는 commit 없이 working tree에서 6개 file을 `rm`으로 지웠다. commit은 사용자 요청 뒤에 한다.

평문 `k8s/secret.yaml`, `compose/.env`, `.env`는 사용자가 직접 지운다.

### Task 11: brew 관리 모드 전환 (2026-12-09)

`~/.cache/huggingface`을 내장 disk로 옮긴 뒤 brew 관리 모드가 정상 동작하는 것을 확인해, Task 1의 launchd agent를 걷어내고 brew 관리 모드로 돌아간다.

**Files:**
- Delete: `macos/com.omlx.serve.plist`, `macos/omlx-agent.sh`
- Delete: `tests/omlx-agent-test.sh`
- Modify: `README.md`, `.ai/RULES.md`

- [x] **Step 1: 실행 중인 service를 바꾼다**

`macos/omlx-agent.sh uninstall` 뒤 `omlx start`를 실행했다. `/health`의 `loaded_count`가 1이고 omlx, NodePort, tailnet 세 구간의 chat check가 모두 200이다.

- [x] **Step 2: `macos/`와 `tests/omlx-agent-test.sh`를 지웠다**

- [x] **Step 3: 문서를 `omlx start`, `omlx stop`, `omlx restart` 기준으로 고쳤다**

`README.md`와 `.ai/RULES.md`에 `macos/`나 `omlx-agent`를 가리키는 곳이 없다.
