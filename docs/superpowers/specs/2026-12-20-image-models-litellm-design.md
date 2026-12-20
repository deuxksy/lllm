# 이미지 Model · MFLUX Image Server · LiteLLM 연동 Design

axiom(Mac)의 MFLUX 0.25.0로 FLUX.2 Klein 4B와 MOSS-Image SFT(NSFW LoRA)를 돌리고, 그 앞에 항상 켜져 있는 image server를 두어 OrbStack K8s의 LiteLLM이 `/v1/images/generations`로 tailnet에 노출하는 설계 문서입니다. Aperture는 image 요청을 받지 않으므로 이 경로에 넣지 않습니다.

- [1. 의도와 이유](#1-의도와-이유)
- [2. 목표와 비목표](#2-목표와-비목표)
- [3. 제약 조건](#3-제약-조건)
- [4. 검토한 방식](#4-검토한-방식)
- [5. 구조](#5-구조)
- [6. 결정한 구현 내용](#6-결정한-구현-내용)
- [7. 빌더에게 남긴 것](#7-빌더에게-남긴-것)
- [8. 위험과 대응](#8-위험과-대응)

## 1. 의도와 이유

tailnet의 client가 eve에서 chat·STT·TTS를 쓰듯이 주소 하나로 image도 만들게 하는 것이 목적입니다. 요청의 `model` 값으로 FLUX.2(기본)와 MOSS-Image(NSFW)를 골라 씁니다. 두 요청 모두 Aperture를 거치지 않고 `axiom:4000`의 LiteLLM으로 보냅니다.

- 사용자 결정(2026-12-20): model은 FLUX.2 Klein 4B(기본)와 MOSS-Image SFT + NSFW LoRA(NSFW) 둘이다. Z-Image Turbo는 뺀다.
- 사용자 결정(2026-12-20): LiteLLM을 거쳐 동작해야 한다. Image server는 요청이 올 때마다 MFLUX 명령을 실행하는 방식이다.
- 사용자 결정(2026-12-20): MOSS(NSFW)도 chat·STT·TTS와 같은 범위로 연다. Tailnet 안의 모든 기기가 인증 없이 `model` 값으로 고른다.
- 사용자 결정(2026-12-20): 운영 LiteLLM(K8s)의 `--detailed_debug`는 끈다. Compose는 그대로 둔다.
- 사용자 결정(2026-12-20): Image server는 Python으로 만들고 Python은 repo `mise.toml`에 3.14로 고정한다.
- 이 설계는 Codex로 검증했다(2026-12-20). 그 지적은 6절과 8절에 반영했다.
- 2026-12-20에 배포하고 측정한 뒤 3절, 6.2, 7, 8절의 재시도와 `drop_params` 항목을 실측대로 고쳤다.
- Model 선정의 근거는 [이미지 모델 벤치마크 2026-12](../../okf/reference/image-2026-12/README.md), [NSFW 이미지 모델 벤치마크 2026-12](../../okf/reference/image-2026-12-nsfw/README.md), [이미지 server 비교 2026-12](../../okf/reference/image-server-2026-12/README.md)에 있다.

## 2. 목표와 비목표

### 목표

1. axiom의 image server가 `POST /v1/images/generations`로 두 model의 image를 만든다.
2. LiteLLM이 `flux2-klein-4b`, `moss-image-nsfw` 두 이름을 image server에 넘긴다.
3. Image server가 로그인 때 자동으로 올라오고 죽으면 다시 뜬다.
4. `README.md`와 `.ai/RULES.md`가 새 경로를 그대로 설명한다.

### 성공 기준

eve에서 LiteLLM 주소로 image를 만든다.

```bash
curl -s http://axiom.bun-bull.ts.net:4000/v1/images/generations \
  -H 'Content-Type: application/json' \
  -d '{"model":"flux2-klein-4b","prompt":"책상 위 빨간 사과"}' \
  | jq -r '.data[0].b64_json' | base64 -d > apple.png
```

- HTTP 200이고 `apple.png`는 1024×1024 PNG다. 다른 요청이 없을 때 60초 안에 응답한다.
- `"model":"moss-image-nsfw"`로 보낸 요청도 HTTP 200이고 120초 안에 응답한다.
- Image 요청의 prompt가 운영 LiteLLM pod log에 남지 않는다. `kubectl --context orbstack logs -n lllm -l app=litellm`로 본다.
- `http://ai.bun-bull.ts.net`의 Aperture 주소로 보내면 405다.
- 어느 구간도 key를 요구하지 않는다.
- Axiom의 disk에 만든 image가 남지 않는다.
- `tests/chat-check.sh`와 `tests/audio-check.sh`가 그대로 통과한다.

### 비목표

- Aperture 경유. Aperture는 image endpoint를 받지 않는다.
- Model을 떠 두기, 한 요청에서 여러 장 만들기, image 편집, URL 형태 응답, 생성 image 보관.
- FLUX.2용 NSFW. Klein 4B에 맞는 NSFW LoRA를 찾지 못했다.
- 사람이 image 품질을 채점하는 일. [이미지 모델 벤치마크 2026-12](../../okf/reference/image-2026-12/README.md)의 채점은 아직 비어 있다.

### 안티골

- 경로 어디에든 인증을 다시 넣는 것.
- Image server를 LAN이나 tailnet에 직접 노출하는 것. `127.0.0.1`에서만 listen한다.
- Chat·STT·TTS 경로(`Aperture → LiteLLM → omlx`)를 깨뜨리는 것.
- `ecoai.dxai.kr` context를 실수로 조작하는 것. 모든 `kubectl`은 `--context orbstack`을 명시한다.

## 3. 제약 조건

| 대상 | 조건 | 근거 |
| :--- | :--- | :--- |
| Hardware | Apple M1 Max, 64GB memory. omlx model이 약 28.6 GB를 쓴다. Image server의 memory peak는 FLUX.2 5.20 GiB, MOSS 10.80 GiB다. `/usr/bin/time -l`의 `peak memory footprint`다 | [MFLUX 단일 장 확인](../../okf/reference/image-server-2026-12/README.md#mflux-단일-장-확인) |
| 시간 | 요청마다 process를 새로 뜰 때 한 장에 FLUX.2 23~27초, MOSS 83초다. Process 전체 시간이라 model load가 들어 있다 | 같은 기록 |
| omlx 영향 | Image 생성 중에 omlx chat 응답이 0.25초에서 0.57초로 느려진다 | NSFW 벤치마크 |
| omlx | Image 생성을 지원하지 않는다 | `jundot/omlx` README의 endpoint 표 |
| MFLUX | 0.25.0. Server mode가 없다. 실행 file은 `~/.local/bin/mflux-generate-*`에 있다 | 2026-12-20 설치 |
| Model cache | HF cache는 `~/.cache/huggingface/hub/`, LoRA cache는 `~/Library/Caches/mflux/loras/`에 있다. `HF_HUB_OFFLINE=1`로도 돌아간다 | 2026-12-20 실측 |
| LiteLLM 전달 | 1.98.0이 `/v1/images/generations`을 `model_list`의 `openai/` + `api_base` model로 넘긴다. `model`이 없으면 400이다 | 2026-12-20 실측 |
| LiteLLM 지원 항목 | `openai/` 뒤가 `dall-e-*`가 아니면 gpt-image 설정을 쓴다. `n`, `size`, `quality`, `user`, `background`, `moderation`, `output_format`, `output_compression`만 넘긴다. `response_format`과 `style`은 400이다 | `litellm/llms/openai/image_generation/gpt_transformation.py` |
| LiteLLM 재시도 | Router는 `num_retries`가 없으면 기본 2번 다시 보내고, SDK client도 5xx와 연결 오류에 2번 다시 보낸다. Image entry의 `num_retries: 0`은 Router 재시도만 끈다. `max_retries: 0`은 SDK client에 전달되지 않는다 | 2026-12-20 실측과 LiteLLM 1.98.0의 `router.py` |
| Aperture | `POST /v1/images/generations`이 405다 | 2026-12-20 실측 |
| 운영 log | 운영 K8s와 Compose의 LiteLLM이 모두 `--detailed_debug`로 돈다. Image 요청의 prompt와 응답이 log에 남을 수 있다. 실제로 남는지는 확인하지 않았다 | `k8s/deployment.yaml`의 `args`, `compose/compose.yml` |
| Python | Repo `mise.toml`의 `[tools]`가 Python 3.14다. Eve는 3.14.11, axiom은 3.14.10이 설치돼 있다 | `mise.toml`, 2026-12-20 `mise ls python` |
| Container | OrbStack container는 Linux VM이라 MLX의 Metal을 쓰지 못한다. Unverified. omlx와 같은 이유로 image server는 host에서 돈다 | 추정 |
| 운영 규칙 | Image server 설치, `kubectl apply`, rollout은 실행 전에 사용자 승인을 받는다 | 사용자 rule |

## 4. 검토한 방식

### 4.1 Model

| Model | 한 장 시간 | 판단 |
| :--- | :--- | :--- |
| FLUX.2 Klein 4B | 27초 | **선택, 기본** |
| MOSS-Image SFT + NSFW LoRA | 83초 | **선택, NSFW** |
| Z-Image Turbo | 77초 | 기각. 사용자가 뺐다(2026-12-20). FLUX.2보다 세 배 느리다 |
| Qwen-Image 2.1 Turbo, FLUX 3 Image Klein | - | 기각. 벤치마크에서 사용자가 고르지 않았다 |

두 개의 선택은 사용자가 정한 것이다. 시간은 2026-12-20에 model load를 포함해 한 장씩 잰 값이다. 기록은 [MFLUX 단일 장 확인](../../okf/reference/image-server-2026-12/README.md#mflux-단일-장-확인)에 있다.

FLUX.2용 NSFW는 따로 찾아봤다. Hugging Face에서 FLUX.2-klein-4B 기반 adapter 95개와 klein-base-4B 기반 156개를 보았는데 이름이나 tag가 NSFW 계열인 것은 없었다(2026-12-20). 있는 것은 9B base 전용 LoRA와 text encoder 교체본이라 4B에는 쓸 수 없다. 그래서 NSFW는 MOSS-Image가 맡는다.

### 4.2 Image server

| 방식 | 남는 부담 | 판단 |
| :--- | :--- | :--- |
| 1. 요청이 올 때마다 MFLUX 명령 실행 | 요청마다 약 5초의 model load | **선택**, 사용자 |
| 2. Server process 안에 model을 떠 두기 | 둘을 떠 두면 약 16 GiB가 상주한다. MFLUX의 내부 Python API에 의존하고 내리는 규칙이 필요하다 | 보류. 1번 뒤에 5초가 아까워지면 다시 본다 |
| 3. stable-diffusion.cpp `sd-server` | 세 model에서 1.1~1.45배 느리다. OpenAI 형태 endpoint가 LoRA를 넘기지 못한다 | 기각. [이미지 server 비교 2026-12](../../okf/reference/image-server-2026-12/README.md) |
| 4. mlx-serve, mfluxible, ComfyUI | mlx-serve는 image LoRA 지원을 문서에서 확인하지 못했다. mfluxible은 MOSS-Image가 없다. ComfyUI는 OpenAI 형태가 아니다 | 기각 |

### 4.3 기본 model을 정하는 방법

| 방식 | 남는 부담 | 판단 |
| :--- | :--- | :--- |
| Client이 `model`을 꼭 보내고, 문서에서 `flux2-klein-4b`를 기본으로 안내한다 | `model`을 뺀 요청은 400이다 | **선택**, 내 판단 |
| LiteLLM의 `general_settings.image_generation_model` | 이 값이 요청 body의 `model`보다 우선해서 모든 요청이 FLUX.2로 간다. `moss-image-nsfw`를 쓸 수 없다 | 기각. `litellm/proxy/image_endpoints/endpoints.py`의 100번 줄 |

### 4.4 Image server 운영 방식

| 방식 | 남는 부담 | 판단 |
| :--- | :--- | :--- |
| launchd agent | Plist와 설치 script를 repo에 둔다 | **선택**, 내 판단 |
| brew service | Formula를 따로 만들어야 한다 | 기각 |
| 수동 실행 | 재부팅 뒤에 사라진다 | 기각 |

Axiom의 `local.ttyd`, `local.untether`가 launchd agent로 돈다. 같은 방식을 따른다.

### 4.5 Server 언어

| 방식 | 남는 부담 | 판단 |
| :--- | :--- | :--- |
| Python 표준 library | Python runtime이 필요하다. Repo `mise.toml`의 3.14를 쓴다 | **선택**, 사용자 |
| Rust | Build 단계와 외부 crate이 필요하다. 2안처럼 MFLUX의 Python API를 process 안에서 부르는 길이 막힌다 | 기각 |

Server가 하는 일은 요청을 검사하고 MFLUX 명령을 실행해 PNG를 돌려주는 것뿐이다. 한 장이 23~83초라 server 언어가 속도에 주는 차이는 작다.

### 4.6 MOSS의 접근 범위

| 방식 | 남는 부담 | 판단 |
| :--- | :--- | :--- |
| Chat·STT·TTS와 같은 범위. `axiom:4000`에서 인증 없이 `model` 값으로만 고른다 | tailnet 안의 모든 기기가 NSFW model을 부를 수 있다 | **선택**, 사용자 |
| NSFW model은 LiteLLM에 등록하지 않는다 | Eve 같은 기기에서 NSFW를 못 쓴다 | 기각 |

## 5. 구조

```mermaid
graph LR
  Eve[eve - client] -->|1. tailnet - image 요청| TS[axiom - tailscale serve 4000]
  TS -->|2. 127.0.0.1 32401 NodePort| K8s[OrbStack K8s - LiteLLM]
  K8s -->|3. host.docker.internal 18081| IS[axiom - image server 127.0.0.1 18081]
  IS -->|4. 요청마다 실행| MF[MFLUX 0.25.0]
  MF --> F[FLUX.2 Klein 4B]
  MF --> M[MOSS-Image SFT - NSFW LoRA]
```

| Client이 보내는 `model` | Image server가 실행할 명령 | 용도 |
| :--- | :--- | :--- |
| `flux2-klein-4b` | `mflux-generate-flux2` | 기본 |
| `moss-image-nsfw` | `mflux-generate-moss-image` | NSFW |

구간별 인증은 없다. `tailscale serve` 설정과 Aperture 설정은 바꾸지 않는다. MOSS(NSFW)도 같은 경로로 tailnet 전체에 열리고 `model` 값만으로 구분된다.

LiteLLM 1.98.0이 image server에 보내는 요청은 아래 모양이다.

```text
POST http://host.docker.internal:18081/v1/images/generations
Authorization: Bearer sk-dummy

{"model": "flux2-klein-4b", "prompt": "...", ...}
```

`model`에는 `openai/` 뒤의 이름만 들어간다. `...`자리에는 client이 보낸 지원 항목만 들어간다.

## 6. 결정한 구현 내용

### 6.1 Image server (axiom)

- 위치는 repo의 `image-server/image_server.py`다. Python 표준 library만 쓰고 repo `mise.toml`에 고정한 Python 3.14로 돈다. MFLUX는 `~/.local/bin`의 실행 file을 부른다. MFLUX의 Python 환경(3.12)과 image server의 Python은 서로 다르다.
- `127.0.0.1:18081`에서만 listen한다. 인증은 없다.
- `GET /health`는 200과 `{"status":"ok"}`를 돌려준다. Image를 만들지 않는다.
- `POST /v1/images/generations`는 아래 표대로 요청을 받는다.

| Field | 처리 |
| :--- | :--- |
| `model` | 필수. `flux2-klein-4b`, `moss-image-nsfw`만 받는다. 다른 값은 404다 |
| `prompt` | 필수. 빈 값은 400이다 |
| `size` | 기본은 `1024x1024`이고 `auto`도 같다. `WxH`는 각 변이 16의 배수이고 512에서 1536 사이여야 한다. 넓이와 높이를 곱하면 1,572,864 이하여야 한다. 아니면 400이다 |
| `n` | 기본은 1이고 1만 받는다 |
| `seed` | 정수다. 없으면 무작위로 정한다. LiteLLM을 거치면 전달되지 않는다 |
| `output_format` | `png`만 받는다 |
| `response_format` | `b64_json`만 받는다. `url`은 400이다 |
| `quality`, `user`, `background`, `moderation`, `output_compression` | 받고 무시한다 |

- Prompt는 임시 file에 쓰고 `--prompt-file`로 넘긴다. 임시 file은 server 전용 임시 folder 아래에 요청마다 만들고 응답한 뒤 지운다.
- Model마다 고정 option은 아래와 같다. 벤치마크에서 쓴 값이다.

| `model` | `--model` | 고정 option |
| :--- | :--- | :--- |
| `flux2-klein-4b` | `flux2-klein-4b` | `--steps 4 -q 4 --mlx-cache-limit-gb 2 --compute-precision float16` |
| `moss-image-nsfw` | `moss-image-sft` | `-q 4 --lora axiomofmind/Moss-image-nsfw-uncensored-lora:pytorch_lora_weights.safetensors 0.8 --lora lodestones/MOSS-Image-SFT-8-steps-dmd:lora.safetensors 1.0 --steps 8 --guidance 1 --mlx-cache-limit-gb 2` |

- 두 명령에 `--no-metadata`를 붙인다. Seed, steps, prompt가 PNG에 들어가지 않는다.
- MFLUX는 `HF_HUB_OFFLINE=1`로 실행한다. Cache에 없는 것을 내려받지 않는다.
- `moss-image-nsfw`는 prompt 앞에 `moss_xvstyle, `을 붙인다. NSFW LoRA의 trigger다. NSFW 벤치마크와 같다.

- 한 번에 하나만 만든다. 기다리는 요청은 2개까지 받고 200초를 넘으면 503이다. 세 번째부터는 바로 503이다.
- MFLUX가 240초를 넘으면 종료하고 504이다. 기다림과 실행을 더해도 440초라 LiteLLM `timeout` 600초 안에 응답이 돌아온다.
- 요청 본문은 64 KB, prompt는 4,000자까지 받는다. 넘으면 400이다.
- 임시 folder는 server 전용으로 하나만 두고 권한은 0700이다. Server가 시작할 때 지난 임시 file을 지운다.
- 오류는 OpenAI 형태로 돌려준다. 잘못된 요청은 400, 없는 model은 404, MFLUX 실패는 500, 시간 초과는 504이다. 응답에는 exit code만 넣고 MFLUX의 stderr는 넣지 않는다. Stderr의 마지막 줄은 server log에만 적는다. Prompt가 섞여 나올 수 있기 때문이다.

```json
{"error": {"message": "...", "type": "invalid_request_error", "param": "model", "code": "model_not_found"}}
```

- 응답은 아래 형태다.

```json
{"created": 1735689600, "data": [{"b64_json": "<PNG의 base64>"}]}
```

- Log는 요청마다 한 줄이다. 시각, model, size, seed, 걸린 시간, 상태를 적고 prompt는 적지 않는다.
- 언어와 Python version은 사용자가 정했다. 위치, field 규칙, 한도, 임시 folder, 오류 응답 범위, metadata 제거, prompt 비기록은 내 판단이다.

### 6.2 LiteLLM

`compose/litellm/config.yaml`과 `k8s/configmap.yaml`에 같은 entry를 추가한다. `openai/` 뒤는 image server가 받는 model 이름이다.

```yaml
  - model_name: flux2-klein-4b
    litellm_params:
      model: openai/flux2-klein-4b
      api_base: http://host.docker.internal:18081/v1
      api_key: sk-dummy
      timeout: 600
      max_retries: 0
      num_retries: 0
  - model_name: moss-image-nsfw
    litellm_params:
      model: openai/moss-image-nsfw
      api_base: http://host.docker.internal:18081/v1
      api_key: sk-dummy
      timeout: 600
      max_retries: 0
      num_retries: 0
```

- `model_name`은 image server의 `model` 값과 같게 한다.
- `num_retries: 0`은 Router의 재시도를 끈다. Router는 이 값이 없으면 기본 2번 다시 보낸다. 켜 두면 실패했을 때 60~85초짜리 생성을 되풀이한다.
- `max_retries: 0`은 SDK client에 전달되지 않아 효과가 없다. LiteLLM 설정 관례대로 둔다. SDK 재시도(5xx와 연결 오류에 2번)는 1.98.0에서 설정으로 끌 수 없어서 실패한 요청은 최대 3번 실행된다(2026-12-20 실측).
- `general_settings`는 두지 않는다. 4.3의 이유 때문이다.
- `timeout`, `max_retries`, `num_retries`는 내 판단이다.
- `k8s/deployment.yaml`의 `args`에서 `--detailed_debug`를 뺀다. 운영 pod log에 image 요청의 prompt와 응답이 남지 않게 하기 위해서다. 이것은 사용자 결정이다(2026-12-20). Compose는 로컬 전용이라 그대로 둔다. Debug가 필요하면 잠깐 켰다가 다시 뺀다.

### 6.3 Image server 운영 (axiom)

- `scripts/image-server.sh install | uninstall | start | stop | restart | status | logs`로 다룬다.
- `image-server/local.lllm-image-server.plist.tmpl`에 `$HOME`을 채워 `~/Library/LaunchAgents/local.lllm-image-server.plist`로 놓는다. `RunAtLoad`와 `KeepAlive`를 켠다.
- 설치 때 `mise which python3`로 repo Python 3.14의 절대 경로를 구해 plist에 넣는다. `<그 경로> <repo>/image-server/image_server.py`를 실행한다. 환경은 `PATH`에 `~/.local/bin`을 넣고 `HF_HUB_OFFLINE=1`, `PYTHONUNBUFFERED=1`을 둔다.
- Log는 `~/Library/Logs/lllm-image-server.log`와 `~/Library/Logs/lllm-image-server.err`에 쓴다. `/tmp`의 file은 다른 사용자도 읽을 수 있어서 피했다.
- 바꾼 뒤에는 `scripts/image-server.sh restart`로 반영한다.
- 설치는 사용자 승인 뒤에 한다.

Image server가 쓰는 것은 아래와 같다.

| 것 | 위치 |
| :--- | :--- |
| Python 3.14 | Repo `mise.toml`의 `[tools]`. Axiom에서는 repo에서 `mise install`로 맞춘다 |
| MFLUX 0.25.0 | `~/.local/share/uv/tools/mflux`, 실행 file은 `~/.local/bin` |
| FLUX.2 Klein 4B | `~/.cache/huggingface/hub/models--mflux-community--flux2-klein-4b-mflux-q4` |
| MOSS-Image SFT | `~/.cache/huggingface/hub/models--mflux-community--moss-image-sft-mflux-q4` |
| NSFW LoRA, 8단계 LoRA | `~/Library/Caches/mflux/loras/` |

### 6.4 검증과 문서

- `tests/image-server-test.sh`는 가짜 `mflux-generate-*`를 두고 image server를 돌려서 확인한다. 없는 model은 404, `n`이 2이면 400, 잘못된 `size`는 400, 긴 prompt는 400, 정상 요청은 200과 PNG, NSFW trigger 접두, 한글과 여러 줄 prompt가 한 장만 만드는 것, 시간 초과는 504, 기다림이 꽉 차면 503, PNG에 prompt metadata가 없는 것, 요청 뒤 임시 file이 지워지는 것, log에 prompt가 없는 것을 본다.
- `tests/image-check.sh`와 `tests/image-check-test.sh`는 `tests/chat-check.sh`와 같은 형태다. 기본 model로 한 장을 만들어 HTTP code와 PNG 크기를 본다. Model을 인자로 받아 `moss-image-nsfw`도 확인한다.
- `tests/litellm-config-check.sh`를 고친다. Model은 다섯 개이고, omlx model 셋은 omlx `api_base`를, image model 둘은 `18081`을 쓰며, `max_retries`는 0이다. 운영 `args`에 `--detailed_debug`가 없는 것도 본다.
- 배포 뒤에 eve에서 두 model로 한 장씩 만든다. `axiom.bun-bull.ts.net:18081`은 직접 닿지 않아야 하고 Aperture 주소는 405여야 한다. Image 생성 중에 `tests/chat-check.sh`와 `tests/audio-check.sh`를 돌린다. 운영 pod log에 prompt가 없는지, Upstream이 실패했을 때 LiteLLM이 한 번만 부르는지 본다.
- `scripts/image-server.sh`로 설치한 뒤 process를 강제로 죽이면 다시 떠야 한다. `stop` 뒤에는 떠 있지 않아야 한다. `restart` 뒤에 옛 자식 process와 임시 file이 없어야 한다.
- `mise run test`에 두 test를 넣고 `mise run smoke:image`를 추가한다.
- `.ai/RULES.md`에 image 경로와 image server 명령을 추가한다. `README.md`에 model과 호출 방법을 추가한다.

## 7. 빌더에게 남긴 것

- 6.1의 `size` 범위에서 MOSS-Image가 실제로 만들 수 있는 크기를 확인한다. MOSS가 거부하는 크기가 있으면 범위를 좁힌다.
- LiteLLM 1.98.0은 image 요청에 model별 `drop_params`를 적용하지 않는다(2026-12-20 실측). 그래서 `README.md`와 `.ai/RULES.md`에 client이 `response_format`과 `style`을 보내지 않는다고 적었다.
- 240초와 200초, 기다림 2개 한도를 실측에 맞춰 조정한다. 1024×1536 같은 큰 image가 240초 안에 끝나는지 먼저 잰다.
- Axiom의 repo clone(`~/git/lllm`)을 origin과 맞춘다. 2026-12-20에 `7131847`에 있었고 다섯 file이 수정된 채 남아 있었다. Image server의 code와 plist가 그 clone을 가리킨다.
- `scripts/image-server.sh`의 `launchctl` 명령을 정한다.
- 18081 port가 비어 있는지 확인한다. 2026-12-20에는 비어 있었다.
- Image server를 launchd로 띄웠을 때 Metal과 cache를 쓰는지 확인한다. 막히면 `.ai/RULES.md`의 external volume symlink 항목을 먼저 본다.
- Image 생성 중에 omlx chat 응답이 얼마나 느려지는지 잰 뒤 `.ai/RULES.md`에 적는다.
- 어느 client가 image server를 부를지는 아직 정해지지 않았다.

## 8. 위험과 대응

| 위험 | 대응 |
| :--- | :--- |
| Launchd agent가 Metal이나 cache를 열지 못하고 멈춘다 | 설치 뒤 launchd로 띄운 상태에서 한 장을 만들어 본다. `.ai/RULES.md`의 external volume symlink 항목을 따른다 |
| Client이 `response_format`이나 `style`을 보내서 요청이 거절된다. 2026-12-20 실측 응답은 400이었다 | `README.md`와 `.ai/RULES.md`에 보내지 않는다고 적는다. Model별 `drop_params`는 image 요청에 적용되지 않는다(2026-12-20 실측) |
| LiteLLM이 실패한 요청을 되풀이한다 | `num_retries: 0`으로 Router 재시도를 끈다. `max_retries: 0`은 SDK에 전달되지 않고 SDK 재시도(5xx에 2번)는 설정으로 끌 수 없다. 실패한 요청은 최대 3번 실행된다 |
| MOSS가 83초 걸려서 client이 timeout한다 | LiteLLM `timeout`은 600초다. `README.md`에 걸리는 시간을 적는다 |
| Image 생성 중에 omlx chat이 느려진다 | 한 번에 하나만 만든다. NSFW 벤치마크에서 0.25초가 0.57초였다 |
| MOSS 뒤에 기다린 FLUX.2는 110초 넘게 걸린다 | 60초·120초 기준은 다른 요청이 없을 때의 값이다. `README.md`에 적는다 |
| 운영과 Compose의 LiteLLM이 `--detailed_debug`로 돈다. Image 요청의 prompt와 응답이 log에 남을 수 있다 | 운영 `args`에서 끈다(사용자 결정). Compose는 두고 NSFW로 시험할 때는 끈다. 배포 뒤 pod log를 확인한다 |
| MOSS(NSFW)가 tailnet 전체에서 `model` 값만으로 호출된다 | 사용자 결정이고 인증 없음 규칙과 같다. 범위를 바꾸려면 LiteLLM 설정에서 `moss-image-nsfw`를 뺀다 |
| 죽은 process 뒤에 임시 file이 남는다 | 임시 folder를 server 전용으로 하나만 두고 server가 시작할 때 지운다 |
| Axiom의 repo clone이 origin보다 뒤처져 있고 수정된 file이 있다 | 설치 전에 clone을 맞춘다. 수정된 file은 운영에 이미 반영된 내용인지 먼저 비교한다 |
| `~/.cache`의 entry가 external volume symlink로 돌아가서 MFLUX가 cache를 열지 못한다 | Image server가 쓰는 cache는 모두 내장 disk의 실제 directory다. 설치 때 확인한다 |
