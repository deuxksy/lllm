# omlx Qwen4 · LiteLLM · Aperture 연동 Design

`mlx-community/Qwen4-35B-A3B-oQ4e-mtp`를 axiom(Mac)의 oMLX에서 돌리고, OrbStack K8s의 LiteLLM이 그것을 호출하며, Tailscale Aperture가 LiteLLM을 호출하도록 구성하는 시스템 설계 문서입니다.

## 목차

- [1. 의도와 이유](#1-의도와-이유)
- [2. 목표와 비목표](#2-목표와-비목표)
- [3. 제약 조건](#3-제약-조건)
- [4. 검토한 방식](#4-검토한-방식)
- [5. 구조](#5-구조)
- [6. 결정한 구현 내용](#6-결정한-구현-내용)
- [7. 빌더에게 남긴 것](#7-빌더에게-남긴-것)
- [8. 위험과 대응](#8-위험과-대응)

## 1. 의도와 이유

tailnet의 다른 머신(예: eve)에서 Aperture(`ai.bun-bull.ts.net`)로 보통 OpenAI chat 요청을 보내면, 그 답을 axiom의 Qwen4-35B-A3B가 만들어 돌려준다. 이것이 이 작업의 목적입니다.

배경은 두 가지입니다.

- 2026-12-09에 LiteLLM config에서 기존 model 4개(`qwen3-vl-4b`, `qwen3.5-4b`, `google/gemma-4-12b-it`, `qwen3.8-27b`)를 삭제했습니다. 그 자리를 이 model 하나로 채웁니다.
- 요청 경로에는 내부 인증을 두지 않습니다. 접근은 tailnet identity에 맡기고, API key는 경로 어디에도 넣지 않습니다(사용자 결정, 2026-12-09).

## 2. 목표와 비목표

### 목표

1. omlx가 axiom에서 Qwen4-35B-A3B(oQ4e-mtp)를 OpenAI 호환 API로 제공한다.
2. OrbStack K8s의 LiteLLM이 그 model 하나를 tailnet에 노출한다. 노출은 axiom의 `tailscale serve`로 한다.
3. Aperture의 `LiteLLM` provider가 바뀐 주소와 model을 가리킨다.
4. `README.md`와 `.ai/RULES.md`가 바뀐 구성을 그대로 설명한다.

### 성공 기준

eve에서 아래 요청을 보냈을 때 HTTP 200과 Qwen4가 만든 assistant 응답이 돌아온다.

```bash
curl http://ai.bun-bull.ts.net/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{"model":"qwen4-35b-a3b","messages":[{"role":"user","content":"오늘 날씨 어때?"}]}'
```

요청은 `eve → Aperture → LiteLLM → omlx → model`을 차례로 지나야 하고, 어느 구간도 key를 요구하지 않아야 합니다.

### 비목표

- tailscale-operator 재설치. 노출은 `tailscale serve`가 맡는다.
- 다른 model 등록과 routing.
- 실제 날씨 정보 조회. 이 model은 실시간 날씨 data가 없습니다. 성공 기준은 경로와 추론이 동작하는 것이고, 실제 날씨를 답하려면 web search tool 연결이 별도 작업으로 필요합니다.
- Hermes(`247365`) 설정 변경.
- 이전 model의 backend(eve, girl, train-02) 관리.

### 안티골

- 경로 어디에든 인증을 다시 넣는 것.
- omlx를 LAN이나 tailnet에 직접 노출하는 것.
- Aperture의 다른 provider(`DeepSeek`, `KiMi`, `Alibaba`) 설정이나 key를 깨뜨리는 것.
- `ecoai.dxai.kr` context를 실수로 조작하는 것. 모든 `kubectl`은 `--context orbstack`을 명시한다.

## 3. 제약 조건

| 대상 | 조건 | 근거 |
| :--- | :--- | :--- |
| Hardware | Apple M1 Max, 64GB memory, disk 여유 189GiB | `sysctl`, `df`로 확인 |
| Model | 32.8GiB, memory에 35.2GB 적재. SSD N-gram offload 시 20.9GiB. Trust Remote Code 필수 | model card |
| Model 이름 | `mlx-community/Qwen4-35B-A3B-oQ4e-mtp`. `[2]`는 이름이 아니다 | HF API에서 200 |
| omlx | 0.8.6rc1(brew `jundot/omlx`). brew 관리 모드(`omlx start`)는 process가 떠도 port가 `CLOSED`로 남아 응답하지 않았다. 원인은 `~/.cache/huggingface`가 `/Volumes/SATA`로 연결된 symlink여서 launchd agent가 그 아래 directory를 열 때 block되는 것이었다. 같은 날 그 symlink를 내장 disk의 실제 directory로 바꿨고, 옮긴 뒤에는 brew 관리 모드가 정상 동작한다 | 2026-12-09 실측, stack sample |
| omlx 인증 | API key가 없으면 loopback bind일 때만 허용된다. loopback 밖 bind는 key를 강제한다 | `omlx/server.py` |
| OrbStack | Docker container와 K8s pod 모두에서 `host.docker.internal`(`0.250.250.254`)로 Mac의 `127.0.0.1` 전용 port에 접근된다. pod 안에서 이름도 풀린다. NodePort는 `127.0.0.1`에만 bind된다 | 2026-12-09 실측(container, 임시 pod), OrbStack docs |
| LiteLLM | `v1.98.0` 고정. master key 없이 기동한다(기동 거부 검사는 이후 버전에 있다) | tag source 대조 |
| K8s 상태 | `lllm` namespace 없음. `service/litellm`이 `tailscale.com/finalizer`와 deletionTimestamp로 남아 있다 | 2026-12-09 실측 |
| Aperture | tailnet host `ai`에서 동작. 호출자 인증은 tailnet identity다(`requires_client_auth: false`) | `GET http://ai/v1/models` |
| 운영 규칙 | K8s 생성·변경·삭제와 service 제어는 실행 전에 사용자 승인을 받는다 | 사용자 rule |

## 4. 검토한 방식

### 4.1 Aperture가 LiteLLM에 닿는 통로

| 방식 | Aperture baseurl | 남는 부담 | 판단 |
| :--- | :--- | :--- | :--- |
| 1. tailscale-operator 재설치 | `http://lllm:4000` 그대로 | OAuth client 발급, orphan service 정리, offline `lllm` node 삭제, finalizer 문제 재발 가능 | 기각 |
| 2. axiom에서 `tailscale serve` | `http://axiom:4000` | serve 설정 1줄과 Aperture baseurl 변경 | **선택** |
| 3. Tailscale proxy sidecar StatefulSet | `http://lllm:4000` 그대로 | auth key와 StatefulSet을 직접 관리 | 기각 |

2번을 선택했습니다. model도 omlx도 axiom에서 돌기 때문에 axiom이 죽으면 어차피 전체가 멈춥니다. 거기에 통로를 얹어도 의존성은 그대로이고, operator 설치와 정리 부담이 사라집니다(사용자 선택, 2026-12-09).

### 4.2 인증

| 방식 | omlx bind | 결과 | 판단 |
| :--- | :--- | :--- | :--- |
| a. 기존 key 유지 | `0.0.0.0` + API key | 요청 경로에 key가 남는다 | 기각 |
| b. 인증 없음, loopback | `127.0.0.1`, key 없음 | 경로에 key가 없고 LAN에 노출되지 않는다 | **선택** |
| c. 인증 없음, all-interface | `0.0.0.0`, inference만 무인증 | omlx가 key를 강제하고 LAN에 노출된다 | 기각 |

b번이 가능한 이유는 OrbStack의 Docker container와 K8s pod가 모두 `host.docker.internal`로 Mac의 loopback 전용 port에 접근할 수 있기 때문입니다. 2026-12-09에 임시 pod로 이름 풀림과 접속을 확인했습니다.

### 4.3 omlx 실행 방식

| 방식 | 판단 | 이유 |
| :--- | :--- | :--- |
| brew 관리 모드(`omlx start`) | **선택** | 관리할 code가 없다. `~/.cache/huggingface`을 내장 disk로 옮긴 뒤 정상 동작한다 |
| 직접 정의한 launchd agent가 `omlx serve` 실행 | 기각 | cache symlink 때문에 brew 모드가 멈췄을 때 잠시 썼다. 원인이 사라져 지웠다 |
| terminal에서 foreground 실행 | 기각 | 재부팅 뒤에 남지 않는다 |

## 5. 구조

```mermaid
graph LR
  Eve[eve - curl] -->|1. tailnet - Aperture API| Ap[ai.bun-bull.ts.net - Aperture]
  Ap -->|2. http://axiom:4000| TS[axiom - tailscale serve 4000]
  TS -->|3. 127.0.0.1 32401 NodePort| K8s[OrbStack K8s - LiteLLM]
  K8s -->|4. host.docker.internal 18080| Om[axiom - omlx 127.0.0.1 18080]
  Om --> Q[Qwen4-35B-A3B - oQ4e-mtp]
```

| 구간 | 주소 | 인증 |
| :--- | :--- | :--- |
| 1 | `http://ai.bun-bull.ts.net/v1/chat/completions` | tailnet identity |
| 2 | `http://axiom:4000` | 없음. tailnet에서만 접근 가능 |
| 3 | `127.0.0.1:32401` | 없음 |
| 4 | `http://host.docker.internal:18080/v1` | 없음 |

## 6. 결정한 구현 내용

### 6.1 omlx (axiom)

- brew 관리 모드(`omlx start`)로 띄운다. service는 로그인 때 자동 시작되고 죽으면 다시 올라온다.
- `~/.cache/huggingface`은 external volume으로 연결된 symlink가 아니라 내장 disk의 실제 directory여야 한다. symlink였을 때 launchd agent가 그 아래를 열며 멈췄다. 2026-12-09에 1.5GB를 옮겨서 해결했다.
- `~/.omlx/settings.json`은 아래와 같이 둔다.

| Key | 값 | 이유 |
| :--- | :--- | :--- |
| `server.host` | `127.0.0.1` | key 없이 운영하기 위한 조건 |
| `server.port` | `18080` | `8000`은 kubelogin(`kubectl oidc-login`)이 먼저 쓴다. 2026-12-09에 `8000`에서 바꿨다. 이유는 `.ai/RULES.md`의 Gotchas에 있다 |
| `auth.api_key` | `null` | 인증 없음 |
| `auth.skip_api_key_verification` | `true` | loopback에서 admin API를 key 없이 쓰기 위해. 추론 API는 key가 없고 loopback bind라서 이 값과 무관하게 열린다 |

- Model은 omlx admin API(`POST /admin/api/hf/download`)로 내려받는다. 저장 위치는 `~/.omlx/models/mlx-community/Qwen4-35B-A3B-oQ4e-mtp`다.
- omlx venv에 `xgrammar==0.2.9`이 있어야 model이 load된다. Model의 remote tokenizer code가 import하고 transformers는 그 import를 실제로 실행해 검증한다. omlx의 `grammar` extra에 해당하며 torch가 함께 들어온다.
- 이 model에만 켜는 설정은 아래와 같다.

| 설정 | 값 | 이유 |
| :--- | :--- | :--- |
| `trust_remote_code` | `true` | tokenizer와 processor가 model repo의 Python code를 실행한다 |
| `is_pinned` | `true` | 재시작 뒤 첫 요청이 차가운 load를 기다리지 않게 한다 |
| `qwen4_ple_ssd_offload` | `true` | memory를 21.3GB로 낮춘다. 적재는 33.2GB인데 decode가 더 빠르지 않았다(실측 56~72 tok/s) |

- 해당 model에만 `trust_remote_code`를 켠다. Model이 가져오는 Python file 4개는 network나 process 실행 흔적이 없는지 확인했다(2026-12-09).
- Web UI를 포함해 띄운다. 60초 안에 `/v1/models`가 200을 돌려주지 않으면 `~/.cache` 아래를 열고 있는지 먼저 확인한다.

### 6.2 LiteLLM config

`compose/litellm/config.yaml`과 `k8s/configmap.yaml`에 같은 내용을 둔다. 두 file은 수동으로 동기화한다.

```yaml
model_list:
  - model_name: qwen4-35b-a3b
    litellm_params:
      model: openai/Qwen4-35B-A3B-oQ4e-mtp
      api_base: http://host.docker.internal:18080/v1
      api_key: sk-dummy
```

- `general_settings.master_key`를 지운다. `v1.98.0`은 key 없이 기동한다.
- `api_key: sk-dummy`는 인증이 아니라 placeholder다. `v1.98.0`의 `openai/` provider는 `api_key`가 비면 client를 만들지 못한다. omlx는 key를 설정하지 않았으므로 이 값을 무시한다.
- `model` 값은 omlx가 노출하는 model id와 맞춘다. 예상값은 `Qwen4-35B-A3B-oQ4e-mtp`이고, download 뒤 `/admin/api/models`로 확정한다.
- API-visible 이름은 `qwen4-35b-a3b`다. Aperture와 eve의 curl이 이 이름을 쓴다.

### 6.3 K8s manifest와 Secret

- `service.yaml`: `tailscale.com/*` annotation을 지우고, port 4000에 `nodePort: 32401`을 더한다. `32400`은 Compose가 쓰고 있어서 피한다.
- `deployment.yaml`: `envFrom`의 `secretRef`를 지운다. Namespace는 `lllm`, Deployment 이름은 `litellm` 그대로다.
- `kustomization.yaml`: `secret.yaml`을 지운다.
- 인증이 사라져서 Secret이 필요 없다. `k8s/secret.enc.yaml`, `compose/.env.encrypted`, `.sops.yaml`을 repo에서 지우고 `compose/compose.yml`의 `environment` block도 지운다. 이때 train-02 vLLM key는 이 repo에 더 보관하지 않게 된다.
- Compose 경로는 유지한다. 다만 인증이 없으므로 `compose/compose.yml`의 ports를 `127.0.0.1:32400:4000`으로 좁혀 LAN에 노출되지 않게 한다.
- `k8s/namespace.yaml`로 namespace를 먼저 만든다. namespace가 없으면 API가 orphan object의 write를 거부한다. 그다음 남아 있는 `service/litellm`의 finalizer를 걷어내 사라지게 하고 `kubectl --context orbstack apply -k k8s/`를 실행한다.

### 6.4 tailscale serve (axiom)

```bash
tailscale serve --bg --http=4000 http://127.0.0.1:32401
```

- 적용과 해제(`off`) 명령을 repo의 script로 남겨 재적용할 수 있게 한다.
- 다른 tailnet 머신에서 `curl http://axiom:4000/health/liveliness`가 200인지로 확인한다.

### 6.5 Aperture (sylph repo)

- `aperture/config.json`의 `providers.LiteLLM`을 아래와 같이 바꾼다. `compatibility`(`openai_chat: true`, `openai_responses: false`)와 `preference`는 그대로 둔다.

| Key | 값 |
| :--- | :--- |
| `baseurl` | `http://axiom:4000` |
| `models` | `["qwen4-35b-a3b"]` |
| `apikey` | `""` |

- 적용은 현재 설정을 `GET /api/config`로 가져와 `LiteLLM` provider만 바꿔 `PUT /api/config`로 돌려놓는다. 다른 provider의 `keyid:` 참조는 건드리지 않는다.
- sylph의 `scripts/apply-aperture.sh`는 file 전체를 보내므로 이번 live 변경에는 쓰지 않는다.
- sylph의 `opentofu/aperture.tf`가 `aperture/config.json`의 md5가 바뀌면 이 script를 실행하므로, script가 `LITELLM_API_KEY`를 더 요구하거나 주입하지 않게 고친다. `aperture.tf`와 CI workflow는 건드리지 않는다.

### 6.6 문서

- `README.md`와 `.ai/RULES.md`: 모델 목록을 `qwen4-35b-a3b` 하나로 바꾸고, endpoint를 `axiom:4000`으로, Secret·operator 절차를 `tailscale serve`와 omlx 실행 절차로 교체한다.
- 더는 맞지 않는 operator gotcha는 지우거나 과거 기록으로 표시한다.

## 7. 빌더에게 남긴 것

- Model download 진행 확인 방법과 적용할 revision 기록 방식.
- K8s manifest·문서·sylph 변경의 commit 단위.
- omlx 설정을 file로 고칠지 admin API로 고칠지.

## 8. 위험과 대응

| 위험 | 징후 | 대응 |
| :--- | :--- | :--- |
| OrbStack update 뒤 pod에서 `host.docker.internal`이 풀리지 않는다 | LiteLLM log에 name resolution 실패 | Deployment에 `hostAliases`로 `0.250.250.254`를 등록한다 |
| launchd로 띄운 omlx가 멈춘다 | 60초 안에 `/v1/models` 미응답 | stack을 덤프해 block 지점을 확인한다. external volume symlink 아래를 열고 있으면 그 cache를 `~/.cache/huggingface`처럼 내장 disk의 실제 directory로 옮긴다 |
| 64GB에서 memory 부족 | Load 실패나 다른 app memory 압박 | `qwen4_ple_ssd_offload`를 켠다 |
| 32.8GiB download 시간과 중단 | download task 지연·멈춤 | omlx download task는 재개를 지원한다 |
| Remote code 공급망 | model repo의 code 변경 | 적용한 revision을 기록하고 실제 code 변화를 확인한 뒤에 다시 `trust_remote_code`를 둔다 |
| Aperture가 `axiom:4000`에 닿지 못한다 | eve curl timeout | tailnet ACL에서 `ai`가 `axiom`의 4000에 닿을 수 있는지 확인한다 |
| 다른 Aperture provider 설정이 바뀐다 | 다른 model 호출 실패 | `LiteLLM` provider만 바꿔 돌려놓고 적용 뒤 `/v1/models`를 비교한다 |
