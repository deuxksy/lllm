# Repository Rules & Guidance

LiteLLM 기반 LLM 프록시 프로젝트의 공통 개발, 배포 및 운영 지침입니다.

## Project

axiom(Mac)의 omlx에서 실행하는 Qwen4 채팅 model과 Qwen3 음성 model 두 개, MFLUX로 실행하는 이미지 model 두 개를 LiteLLM이 tailnet에 제공한다.
요청 경로에는 인증을 두지 않는다. 접근은 tailnet identity에 맡긴다.

요청 경로: client(예: eve), Aperture(`ai.bun-bull.ts.net`), `axiom:4000`(tailscale serve), LiteLLM(OrbStack K8s), omlx(`127.0.0.1:18080`), model.
STT·TTS 요청은 client에서 `axiom:4000`(tailscale serve), LiteLLM, omlx 순으로 보낸다.
이미지 요청은 client에서 `axiom:4000`(tailscale serve), LiteLLM, image server(`127.0.0.1:18081`), MFLUX 순으로 보낸다. Aperture는 이미지 요청을 받지 않는다.

## Commands

### omlx (axiom)
```bash
omlx start     # brew service(sh.brew.omlx) 등록과 시작. 로그인 때 자동 시작된다
omlx restart
omlx stop
brew services list | grep omlx                               # service 상태
curl -s http://127.0.0.1:18080/health | jq -c '.engine_pool'  # model_count, loaded_count, memory
curl http://127.0.0.1:18080/v1/models
```

- `loaded_count`가 0이면 다음 요청이 load를 기다린다. 세 model은 pinned라 재시작할 때 미리 올라온다.
- 재시작 뒤 첫 요청은 warm-up 때문에 느리다. 실측으로 첫 요청은 39 tok/s, 두 번째는 61 tok/s였다.

### tailscale serve (axiom)
```bash
scripts/tailscale-serve.sh on      # http://axiom:4000 -> 127.0.0.1:32401
scripts/tailscale-serve.sh status
scripts/tailscale-serve.sh off
```

### image server (axiom)
```bash
scripts/image-server.sh install   # launchd agent(local.lllm-image-server) 등록. 로그인 때 자동 시작된다
scripts/image-server.sh status
scripts/image-server.sh restart   # code를 바꾼 뒤 반영
scripts/image-server.sh logs
scripts/image-server.sh stop | start | uninstall
```

### 배포 (K8s — 운영)
```bash
kubectl --context orbstack apply -k k8s/
kubectl --context orbstack rollout restart deployment litellm -n lllm
```

### 배포 (Docker Compose — 로컬)
```bash
docker compose -f compose/compose.yml up -d
```

### 확인
```bash
curl -s http://127.0.0.1:18080/health | jq -c '.engine_pool'          # loaded_count
tests/chat-check.sh http://127.0.0.1:18080 Qwen4-35B-A3B-Uncensored-MLX-oQ4e  # omlx
tests/chat-check.sh http://127.0.0.1:32401 qwen4-35b-a3b               # LiteLLM NodePort
tests/chat-check.sh http://axiom.bun-bull.ts.net:4000 qwen4-35b-a3b    # tailnet
tests/chat-check.sh http://ai.bun-bull.ts.net qwen4-35b-a3b            # Aperture
tests/audio-check.sh                                               # STT·TTS 왕복
curl -s http://127.0.0.1:18081/health                              # {"status":"ok"}
tests/image-check.sh http://127.0.0.1:18081 flux2-klein-4b        # image server 직접
tests/image-check.sh                                               # tailnet의 LiteLLM으로 FLUX.2 한 장
mise run test                                                      # 설정 검사 1개와 Shell test 6개
mise run smoke:image
```

`/health/liveliness`과 `/v1/models`은 omlx가 내려가 있어도 200을 돌려준다. 경로가 살아 있는지는 `tests/chat-check.sh`로 본다.

Model을 측정했으면 결과를 [LLM 프록시 문서](../docs/okf/README.md)의 절차대로 `docs/okf/reference/`에 남기고 hub에 index한다.

사람이 읽는 문서는 `docs/okf/`의 역할별 folder(`tutorials/`, `how-to/`, `reference/`, `explanation/`)에 두고 hub에 index한다. `README.md`에는 요약과 index만 둔다(2026-12-22 사용자 결정).

요청 field, 응답 형식, 상태 code는 [HTTP API 규약](../docs/okf/reference/api.md)에 있다. Endpoint가 바뀌면 같이 고친다.

`127.0.0.1` 주소의 명령과 `kubectl --context orbstack`은 axiom에서만 동작한다. 다른 host에서는 tailnet 주소로 확인한다.

axiom 전용 명령은 다른 host에서도 `ssh axiom.bun-bull.ts.net '<명령>'`로 실행할 수 있다.

### Model 추가/수정
1. `compose/litellm/config.yaml` 수정
2. `k8s/configmap.yaml`에도 동일 반영 (두 파일은 수동 동기화, `tests/litellm-config-check.sh`로 확인)
3. Compose: `docker compose -f compose/compose.yml restart`
4. K8s: `kubectl --context orbstack apply -k k8s/` 뒤 `rollout restart deployment litellm -n lllm`
5. Aperture가 그 model을 쓰려면 sylph repo의 `aperture/config.json`에서 `providers.LiteLLM.models`에 추가
6. Image model은 Aperture에 넣지 않는다. Aperture는 `/v1/images/generations`을 받지 않는다

### K8s 디버깅
```bash
kubectl --context orbstack get pods -n lllm -o wide
kubectl --context orbstack logs -n lllm -l app=litellm --tail=50
```

## Architecture

### 모델 라우팅
- `qwen4-35b-a3b`: `openai/Qwen4-35B-A3B-Uncensored-MLX-oQ4e`, `api_base http://host.docker.internal:18080/v1` (axiom의 omlx)

- `qwen3-asr-1.7b` — `openai/Qwen3-ASR-1.7B-8bit`, 위와 같은 `api_base`.
- `qwen3-tts-1.7b` — `openai/Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit`, 위와 같은 `api_base`.
- `flux2-klein-4b`: `openai/flux2-klein-4b`, `api_base http://host.docker.internal:18081/v1` (axiom의 image server). `timeout: 600`, `max_retries: 0`, `num_retries: 0`
- `moss-image-nsfw` — `openai/moss-image-nsfw`, 위와 같은 `api_base`와 재시도 설정. tailnet 안의 모든 기기가 `model` 값만으로 부른다(2026-12-20 사용자 결정)
- omlx는 image 생성을 지원하지 않는다(2026-12-22 기준 axiom의 omlx 0.8.6rc1 `/openapi.json`에 image endpoint가 없다). 이미지 model 두 개는 image server 경로로 연결했다. 설계는 [이미지 model 연동 설계](../docs/superpowers/specs/2026-12-20-image-models-litellm-design.md)에 있고 측정 기록은 [LLM 프록시 문서](../docs/okf/README.md)에 있다.

### STT·TTS 경로

| 요청 | omlx model | 인증 |
| :--- | :--- | :--- |
| `POST /v1/audio/transcriptions` | `Qwen3-ASR-1.7B-8bit` | 없음 |
| `POST /v1/audio/speech` | `Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit` | 없음 |

### 이미지 경로

| 요청 | MFLUX model | 인증 |
| :--- | :--- | :--- |
| `POST /v1/images/generations` (`flux2-klein-4b`) | `mflux-generate-flux2 --model flux2-klein-4b` | 없음 |
| `POST /v1/images/generations` (`moss-image-nsfw`) | `mflux-generate-moss-image --model moss-image-sft` + NSFW LoRA | 없음 |

### 요청 경로와 노출

| 구간 | 주소 | 인증 |
| :--- | :--- | :--- |
| Aperture | `http://ai.bun-bull.ts.net` | tailnet identity |
| tailscale serve | `http://axiom:4000` -> `127.0.0.1:32401` | 없음. tailnet에서만 접근 |
| LiteLLM (K8s) | Service NodePort `32401` | 없음. `master_key`를 두지 않는다 |
| omlx | `127.0.0.1:18080` | 없음. `auth.api_key`가 `null` |
| image server | `127.0.0.1:18081` | 없음. launchd agent `local.lllm-image-server` |

- `litellm_params.api_key: sk-dummy`는 placeholder다. `v1.98.0`의 `openai/` provider는 `api_key`가 비면 client를 만들지 못한다. omlx는 key를 설정하지 않았으므로 이 값을 무시한다.
- Compose 경로는 `127.0.0.1:32400:4000`으로 loopback에만 publish한다.

### omlx 운용

2026-12-20 기준 운영 채팅 model은 `Qwen4-35B-A3B-Uncensored-MLX-oQ4e`다. 아래 실측값과 revision은 이전 model(`Qwen4-35B-A3B-oQ4e-mtp`)에서 기록한 것이라, 새 model에서 다시 확인해 갱신한다. 새 model의 경로와 설정은 2026-12-20에 확인했다. Directory는 `~/.omlx/models/AbusedCookies/Qwen4-35B-A3B-Uncensored-MLX-oQ4e`이고, 아래 세 설정이 모두 `true`로 켜져 있다.

- 2026-12-10 axiom 실측에서 omlx 재시작 후 세 model이 올라오기까지 24초 걸렸다. `current_model_memory`는 28,635,397,602바이트(26.7GiB)였다. 재시작 뒤 omlx 직접 호출에서 첫 TTS는 3.42초, 첫 STT는 0.87초 걸렸다.
- Qwen3 음성 model 두 개는 `is_pinned: true`로 설정한다. 설치 절차는 [Qwen3 STT·TTS 계획](../docs/superpowers/plans/2026-12-10-qwen3-asr-tts-litellm.md)에 있다.
- 이전 model은 `~/.omlx/models/mlx-community/Qwen4-35B-A3B-oQ4e-mtp`에 있었고 omlx admin API(`POST /admin/api/hf/download`)로 내려받았다. 적용한 revision은 `b2ba2a33a33b9885ec2795ad418bcf54735499d1`이다. 이 directory는 2026-12-20에 지웠다.
- 최초 설정(`~/.omlx/settings.json` 값, model download, `xgrammar` 설치, model 설정)의 명령 순서는 `docs/superpowers/plans/2026-12-09-omlx-qwen4-litellm-aperture.md`를 따른다.
- omlx venv에 `xgrammar==0.2.9`이 있어야 이 model이 load된다. Model의 remote tokenizer code가 import하고, transformers는 그 import를 실제로 실행해 검증한다. 설치 명령은 아래와 같고 torch가 함께 들어온다. omlx를 재설치하거나 upgrade하면 다시 설치한다.

```bash
/opt/homebrew/opt/omlx/libexec/bin/pip install "xgrammar==0.2.9"
```

- 이 model에만 켠 설정이다. `~/.omlx/model_settings.json`에 저장된다.

| 설정 | 값 | 이유 |
| :--- | :--- | :--- |
| `trust_remote_code` | `true` | tokenizer와 processor가 model repo의 Python code를 실행한다 |
| `is_pinned` | `true` | omlx는 요청이 오면 model을 올린다. pinned라 재시작할 때 미리 올리고 내보내지 않는다 |
| `qwen4_ple_ssd_offload` | `true` | N-gram table을 SSD에 둬서 memory를 21.3GB로 낮춘다 |

- 설정은 바꾼 뒤 `omlx restart`로 반영한다.

```bash
curl -X PUT http://127.0.0.1:18080/admin/api/models/Qwen4-35B-A3B-Uncensored-MLX-oQ4e/settings \
  -H 'Content-Type: application/json' \
  -d '{"trust_remote_code": true, "is_pinned": true, "qwen4_ple_ssd_offload": true}'
```

- Memory 실측: offload mode는 21.3GB(`/health`의 `current_model_memory`로는 약 23.5GB), 적재 mode는 33.2GB다. offload mode의 decode는 warm-up 뒤 56~72 tok/s였고 적재 mode가 더 빠르지 않았다. omlx는 시작할 때 남은 memory에 따라 두 mode를 스스로 바꾼다. 그래서 mode를 명시적으로 고정했다.
- `~/.omlx/settings.json`의 `server.host`는 `127.0.0.1`, `auth.api_key`는 `null`, `auth.skip_api_key_verification`는 `true`다. 추론 API는 key가 없고 loopback bind라서 key 없이 열린다. admin API는 loopback에서 `skip_api_key_verification`가 켜져 있어서 열린다.

### Image server 운용

- Code는 `image-server/image_server.py`다. Python 표준 library만 쓰고 repo `mise.toml`의 Python 3.14로 돈다. MFLUX 0.25.0(`~/.local/bin/mflux-generate-*`)을 요청마다 실행한다.
- `scripts/image-server.sh install`이 `image-server/local.lllm-image-server.plist.tmpl`에 `$HOME`, repo 경로, `mise which python3`을 채워 `~/Library/LaunchAgents/local.lllm-image-server.plist`로 놓는다. `RunAtLoad`와 `KeepAlive`라 로그인 때 올라오고 죽으면 다시 뜬다.
- Axiom에서 `git pull`로 code를 받은 뒤에는 `scripts/image-server.sh restart`로 반영한다. `install`과 `start`는 bootout 뒤 job이 내려갈 때까지 기다린다. bootout 직후에 bootstrap하면 `Input/output error`로 실패한다(2026-12-20 실측).
- Log는 `~/Library/Logs/lllm-image-server.log`(요청마다 JSON 한 줄, prompt 없음)와 `.err`이다. 임시 folder는 `~/Library/Caches/lllm-image-server/tmp`(0700)이고 요청이 끝나면 비어 있다.
- 한 번에 하나만 만든다. 기다리는 요청은 2개까지이고 200초가 넘으면 503, 세 번째부터는 바로 503이다. MFLUX가 240초를 넘으면 504다. Body는 64 KB, prompt는 4,000자까지 받는다.
- 실측(2026-12-20, LiteLLM 경로): 1024×1024 한 장이 FLUX.2 24초, MOSS 84초다. 1024×1536은 FLUX.2 34초, MOSS 133초다. MOSS 뒤에 기다린 FLUX.2는 110초 넘게 걸린다.

### 두 배포 경로
- `compose/`: Docker Compose. 로컬 개발·테스트용. `127.0.0.1:32400` -> 4000
- `k8s/`: Kubernetes (OrbStack). 운영. NodePort `32401`을 `tailscale serve`로 tailnet에 내보낸다
- 운영 K8s의 LiteLLM은 `--detailed_debug` 없이 돈다(2026-12-20). 이미지 요청의 prompt가 pod log에 남지 않게 하기 위해서다. Compose는 그대로 둔다. ConfigMap만 바뀌었을 때는 `apply` 뒤에 pod가 저절로 재시작되지 않으므로 `rollout restart`를 한다

### K8s 리소스
- OrbStack NodePort는 `127.0.0.1`에만 bind된다. tailnet 공개는 `tailscale serve`가 맡는다
- 헬스체크는 TCP 프로브를 사용한다
- 메모리 limit은 1Gi다 (512Mi에서 OOMKilled 이력)

### 과거 구성 (참고)
- 2026-11까지는 tailscale-operator의 Service expose annotation과 SOPS로 암호화한 `LITELLM_MASTER_KEY`로 운영했다. 당시 절차는 git history(commit `77a72de`)에 있다.
- 당시 쓰던 Secret file(`k8s/secret.enc.yaml`, `compose/.env.encrypted`)과 `.sops.yaml`은 2026-12-09에 삭제했다. 옛 `LITELLM_MASTER_KEY`는 git history에 남아 있으니 재사용하지 않는다. 인증이 다시 필요하면 새 key로 SOPS 구성을 다시 세팅한다.
- 2026-12-09 초기에는 brew 관리 모드가 멈춰 별도 launchd agent(`macos/`)를 썼다. cache를 내장 disk로 옮긴 뒤 brew 관리 모드가 정상 동작해서 그 agent는 지웠다.

## Gotchas

- Qwen4가 생성한 한국어 시를 LiteLLM에서 Sohee로 읽고 받아쓴 실측에서 20.96초 WAV를 얻었다. 공백과 문장부호를 제거한 뒤 문자 편집 거리는 9/95(9.47%)였다.
- Aperture의 `/v1/audio/*`와 `/v1/images/generations`는 HTTP 405를 반환한다(이미지는 2026-12-20 실측, model명과 무관). 음성과 이미지는 LiteLLM 주소로 호출한다.
- LiteLLM 1.98.0의 `POST /v1/images/generations`은 `model_list`의 `openai/` model `api_base`로 요청을 넘긴다. `model`이 없으면 400이다. Client이 `response_format`이나 `style`을 보내면 400(`UnsupportedParamsError`)이고 image server까지 닿지 않는다. Image entry의 `litellm_params.drop_params`는 image 요청에 적용되지 않는다(2026-12-20 실측).
- LiteLLM Router는 `num_retries`가 없으면 `openai.DEFAULT_MAX_RETRIES`(2)만큼 재시도한다. `litellm_params.max_retries: 0`은 image 요청의 SDK client에 0으로 전달되지 않아 효과가 없다. Image entry의 `num_retries: 0`으로 Router 재시도는 꺼졌다. SDK 재시도(5xx·연결 오류에 2회)는 설정으로 끌 수 없었으므로 실패한 image 요청은 최대 3번 실행된다(2026-12-20, LiteLLM 1.98.0 임시 venv 실측).
- 운영 LiteLLM pod log와 image server log에 image 요청의 prompt가 남지 않는다(`--detailed_debug` 제거 뒤 2026-12-20 실측, 0건).
- Image 생성 중에 omlx chat 응답이 느려진다. `max_tokens: 1` chat이 평소 0.14~0.15초인데 MOSS 생성 중 0.31~0.45초다(2026-12-20 실측). 생성 중에도 chat은 200이고 음성 왕복은 됐다.
- MOSS-Image 결과물 중앙에 옅은 Q 모양 watermark가 있다(2026-12-20 실측). Model 쪽 표시로 보이는데 출처는 확인하지 않았다.
- axiom에서 이 repo의 `mise install`이 `uv`·`gh`·`jq`를 설치하지 못한다. GitHub artifact attestation 검증이 TUF repo 접속 오류(`bad protocol version`)로 실패한다(2026-12-20). Image server는 Python 3.14만 쓰고 그것은 이미 설치돼 있다.
- `launchctl print`의 inherited environment에 `SSH_AUTH_SOCK`가 보이는 것은 ssh session 유출이 아니라 gui domain의 기본 상속이다. omlx 등 다른 LaunchAgent와 같다(2026-12-20).
- axiom 내장 disk는 model file로 쉽게 찬다. 2026-12-20에 460 GiB 중 13 GiB만 남았었다. 큰 file을 내려받기 전에 `df -h /System/Volumes/Data`로 여유를 본다.
- ssh로 넘긴 script에서 server를 background로 띄울 때는 `< /dev/null`을 붙인다. 붙이지 않으면 server가 stdin의 나머지 script를 읽어 버린다. `/usr/bin/time`으로 감싼 server는 `pgrep -f`가 wrapper를 잡으므로 `lsof -nP -iTCP:<port> -sTCP:LISTEN -t`로 찾는다(2026-12-20).
- omlx의 추천 목록은 Hugging Face 인기 집계다. 예를 들어 `cohere_asr_v2`는 현재 환경에서 load되지 않는다.

- `~/.cache`의 entry를 external volume으로 연결한 symlink로 두면 launchd agent는 그 아래 directory를 열 때 block된다. `/Volumes/SATA`로 연결된 `~/.cache/huggingface`에서 확인했다. 2026-12-09에 내장 disk의 실제 directory(1.5GB)로 바꿨고 omlx는 그대로 쓴다. `~/.cache/moss-models`(`/Volumes/SATA`)와 `~/.cache/uv`, `~/.cache/codex-runtimes`(`/Volumes/SSD`)는 아직 symlink다.
- launchd agent가 멈추면 `sample <pid>`로 main thread가 `open()`에 걸려 있는지 확인한다. external volume symlink 아래를 열고 있으면 그 cache를 내장 disk의 실제 directory로 옮긴다.
- 서버는 brew 관리 모드(`omlx start`, `omlx stop`, `omlx restart`)로만 다룬다. `omlx start`가 뜨는데 응답하지 않으면 `~/.cache/huggingface`이 external volume symlink로 되돌아갔는지 먼저 본다. 별도 launchd agent를 함께 두면 omlx port에서 충돌한다.
- `~/.omlx/settings.json`의 `server.port`는 `18080`이다. `8000`은 kubelogin(`kubectl oidc-login`)의 기본 listen port라서 비워 둔다. omlx가 `8000`을 쓰면 kubelogin이 `18000`으로 물러나는데, Keycloak `ecoai-k8s`에는 그 redirect URI가 없어서 login page가 `잘못된 매개변수: redirect_uri`로 끝나고 Telepresence와 `kubectl`이 180초씩 멈춘다 (2026-12-09). `18000`도 비워 둔다.
- `host.docker.internal`은 OrbStack 안에서 `0.250.250.254`로 풀리고 Mac의 `127.0.0.1` 전용 port까지 닿는다. Docker container와 K8s pod 양쪽에서 확인했다. `host.orbstack.internal`은 더는 동작하지 않는다.
- ghcr.io에서 LiteLLM image를 pull하는 속도가 이 회선에서는 150KB/s 수준이다. pod가 `ContainerCreating`에 10분 넘게 머물 수 있고, 그동안 `rollout status`는 progress deadline 때문에 실패로 끝난다. pod가 Running이 될 때까지 기다린다.
- KUBECONFIG가 `~/.kube/config:~/.kube/ecoai.config`로 다중 context 설정이다. OrbStack 배포 시 반드시 `kubectl --context orbstack`을 명시한다 (실수로 `ecoai.dxai.kr` 외부 운영에 배포 방지).
- namespace가 없으면 그 안의 orphan object에는 write할 수 없다. 삭제가 걸린 `service/litellm`의 finalizer를 걷어내려면 namespace를 먼저 만들어야 한다.
- Aperture live 설정은 `GET /api/config`으로 가져와 `providers.LiteLLM`만 바꿔 `PUT /api/config`으로 돌려놓는다. 409가 돌아오면 hash를 다시 읽어 다시 보낸다. sylph의 `aperture/config.json`을 push하면 CI가 `scripts/apply-aperture.sh`로 Aperture에 PUT하므로 push 전에 live 설정과 file이 같은지 확인한다.
- Aperture의 `LiteLLM` provider는 `openai_chat`만 켠다(`openai_responses: false`).
- 이 model은 thinking mode로 답한다. `max_tokens`가 짧으면 `reasoning_content`만 차고 `content`는 비어 있다.
- thinking을 끄려면 요청 body에 `"chat_template_kwargs": {"enable_thinking": false}`를 넣는다. `reasoning_effort: "none"`은 이 경로에서 400이다.
- Aperture와 LiteLLM 주소로 OpenAI `tools` function calling이 동작한다. `finish_reason`이 `tool_calls`로 돌아오고, tool 결과를 돌려주면 이어서 답한다. thinking을 꺼도 동작한다.
- axiom에서 Aperture short name `ai`는 peer가 idle일 때 첫 조회에서 DNS 실패(`Could not resolve host`)나 3~5초 지연이 있다. FQDN `ai.bun-bull.ts.net`은 바로 풀린다.
