# Qwen3 STT · TTS · LiteLLM 연동 Design

`mlx-community/Qwen3-ASR-1.7B-8bit`(STT)와 `mlx-community/Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit`(TTS)를 axiom(Mac)의 oMLX에서 돌리고, OrbStack K8s의 LiteLLM이 그 둘을 `/v1/audio/transcriptions`와 `/v1/audio/speech`로 tailnet에 노출하는 설계 문서입니다. Aperture는 audio 요청을 받지 않으므로 이 경로에 넣지 않습니다.

- [1. 의도와 이유](#1-의도와-이유)
- [2. 목표와 비목표](#2-목표와-비목표)
- [3. 제약 조건](#3-제약-조건)
- [4. 검토한 방식](#4-검토한-방식)
- [5. 구조](#5-구조)
- [6. 결정한 구현 내용](#6-결정한-구현-내용)
- [7. 빌더에게 남긴 것](#7-빌더에게-남긴-것)
- [8. 위험과 대응](#8-위험과-대응)

## 1. 의도와 이유

사용자가 tailnet의 client에서 두 가지를 합니다. 자기가 말한 30초 이하의 음성을 글로 받고, 글을 읽어 준 소리를 듣습니다. 두 요청 모두 Aperture를 거치지 않고 `axiom:4000`의 LiteLLM으로 보냅니다.

- 사용자 결정(2026-12-10): model은 Qwen 계열로 갑니다. STT와 TTS 모두 LiteLLM으로 연결합니다.
- 사용자가 말한 다음 단계는 음성 대화 녹음 받아쓰기입니다. 이번 범위가 아닙니다.

## 2. 목표와 비목표

### 목표

1. omlx가 STT와 TTS model을 올리고 OpenAI 호환 API로 제공합니다.
2. LiteLLM이 `/v1/audio/transcriptions`와 `/v1/audio/speech`를 tailnet에 노출합니다.
3. `README.md`와 `.ai/RULES.md`가 새 model과 endpoint를 그대로 설명합니다.

### 성공 기준

eve에서 TTS로 글을 읽고, 그 음성을 다시 STT로 보냈을 때 보낸 글이 돌아옵니다.

```bash
curl -s http://axiom.bun-bull.ts.net:4000/v1/audio/speech \
  -H 'Content-Type: application/json' \
  -d '{"model":"qwen3-tts-1.7b","input":"안녕하세요","voice":"Sohee"}' \
  -o /tmp/hello.wav
curl -s http://axiom.bun-bull.ts.net:4000/v1/audio/transcriptions \
  -F 'model=qwen3-asr-1.7b' -F 'file=@/tmp/hello.wav'
```

- 첫 요청은 HTTP 200이고 `/tmp/hello.wav`가 WAV(`RIFF` header)입니다.
- 둘째 요청은 HTTP 200이고 `text`에서 공백과 문장부호를 뺀 글자가 `안녕하세요`입니다.
- 어느 구간도 key를 요구하지 않습니다.

### 비목표

- Aperture 경유. Aperture는 audio endpoint를 받지 않습니다.
- 화자 구분, 긴 녹음(수 분 이상) 처리, 실시간 streaming. 첫 버전에서는 쓰지 않습니다.
- Cohere Transcribe 2. 현재 axiom의 omlx가 올리지 못합니다.
- Aperture 설정 변경. 바꿀 것이 없습니다.

### 안티골

- 경로 어디에든 인증을 다시 넣는 것.
- omlx를 LAN이나 tailnet에 직접 노출하는 것.
- Qwen4 chat 경로(`Aperture → LiteLLM → omlx`)를 깨뜨리는 것.
- `ecoai.dxai.kr` context를 실수로 조작하는 것. 모든 `kubectl`은 `--context orbstack`을 명시합니다.

## 3. 제약 조건

| 대상 | 조건 | 근거 |
| :--- | :--- | :--- |
| Hardware | Apple M1 Max, 64GB memory. omlx의 model 예산(`final_ceiling`)은 44.7GiB이고 Qwen4가 21.9GiB를 씁니다. 두 model을 더 올리면 약 27GiB입니다 | 2026-12-10 실측, `/health`, `/admin/api/device-info` |
| Model 크기 | STT 2.3GiB, TTS 2.9GiB(speech tokenizer 0.65GiB 포함). disk 여유 157GB | `/admin/api/hf/model-info` |
| omlx 지원 | 두 model의 `model_type`은 `qwen3_asr`, `qwen3_tts`이고 둘 다 mlx-audio 0.6.5에 있습니다 | 2026-12-10 실측 |
| LiteLLM 전달 | 1.98.0이 두 audio endpoint를 `openai/` + `api_base` model로 omlx에 넘깁니다 | 2026-12-10 실측. omlx가 돌려준 오류 문구가 응답과 log에 그대로 실렸습니다 |
| Aperture | `POST /v1/audio/speech`, `POST /v1/audio/transcriptions`이 모두 405입니다 | 2026-12-10 실측, Aperture 문서 |
| 운영 규칙 | omlx model 내려받기와 설정 변경, `kubectl apply`와 rollout은 실행 전에 사용자 승인을 받습니다 | 사용자 rule |

## 4. 검토한 방식

### 4.1 Model

| 방식 | 한국어 오차(FLEURS CER) | 지금 axiom에서 | 판단 |
| :--- | :--- | :--- | :--- |
| 1. Cohere Transcribe 2 (2B) | 2.28% | 올리지 못함. `cohere_asr_v2` type이 없습니다 | 기각 |
| 2. Qwen3-ASR-1.7B-8bit + Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit | 2.67% | 올릴 수 있습니다 | **선택** |
| 3. 0.6B 둘 | Qwen3-ASR-0.6B는 3.28% | 올릴 수 있습니다 | 기각. memory에 여유가 있습니다 |

2번은 사용자가 Qwen 계열로 정한 선택입니다. 오차 수치는 Cohere model card의 표에서 가져왔고 Qwen이 측정한 값은 아닙니다.

### 4.2 연결 통로

| 방식 | 남는 부담 | 판단 |
| :--- | :--- | :--- |
| 1. LiteLLM `model_list`에 model 두 개 추가 | config file 두 개의 entry. LiteLLM이 omlx 고유 option을 넘기는지는 적용 뒤에 확인합니다 | **선택** |
| 2. client가 `tailscale serve`로 omlx를 직접 호출 | 주소가 하나 더 생기고 omlx 노출 범위를 따로 관리해야 합니다 | 기각. 안티골과 충돌합니다 |
| 3. LiteLLM pass-through endpoint | 1.98.0에서 설정과 동작을 확인하지 못했습니다 | 보류. streaming이 필요해지면 다시 봅니다 |

1번은 내 판단입니다. 지금 chat이 쓰는 방식과 같고 변경이 가장 작습니다.

### 4.3 Model load

| 방식 | 결과 | 판단 |
| :--- | :--- | :--- |
| 요청이 올 때 load | memory를 덜 쓰지만 첫 요청이 느립니다 | 기각 |
| 고정(`is_pinned`) | 약 5.2GiB가 상주하고 재시작 때 미리 올라옵니다 | **선택** |

30초 안팎의 짧은 요청을 대화하듯 쓰므로 첫 응답이 느리면 쓰기 어렵습니다. 고정은 내 판단이고, memory 예산 안에서 17GiB가 남습니다.

### 4.4 TTS 계열

| 계열 | 용도 | 판단 |
| :--- | :--- | :--- |
| CustomVoice | 미리 만든 목소리 9종. 한국어는 `Sohee`. 참고 음성이 필요 없습니다 | **선택** |
| Base | 참고 음성 3초로 목소리 복제 | 보류. 복제가 필요해지면 바꿉니다 |
| VoiceDesign | 글로 묘사한 목소리 생성 | 보류 |

## 5. 구조

```mermaid
graph LR
  Eve[eve - client] -->|1. tailnet - audio 요청| TS[axiom - tailscale serve 4000]
  TS -->|2. 127.0.0.1 32401 NodePort| K8s[OrbStack K8s - LiteLLM]
  K8s -->|3. host.docker.internal 18080| Om[axiom - omlx 127.0.0.1 18080]
  Om --> ASR[Qwen3-ASR-1.7B-8bit]
  Om --> TTS[Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit]
```

| 요청 | omlx가 받는 model | 용도 |
| :--- | :--- | :--- |
| `POST /v1/audio/transcriptions` | `Qwen3-ASR-1.7B-8bit` | STT |
| `POST /v1/audio/speech` | `Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit` | TTS |

구간별 인증은 없습니다. `tailscale serve` 설정과 Aperture 설정은 바꾸지 않습니다.

## 6. 결정한 구현 내용

### 6.1 LiteLLM

`compose/litellm/config.yaml`과 `k8s/configmap.yaml`에 같은 entry를 추가합니다. `openai/` 뒤는 omlx가 받는 model 이름입니다.

```yaml
  - model_name: qwen3-asr-1.7b
    litellm_params:
      model: openai/Qwen3-ASR-1.7B-8bit
      api_base: http://host.docker.internal:18080/v1
      api_key: sk-dummy
  - model_name: qwen3-tts-1.7b
    litellm_params:
      model: openai/Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit
      api_base: http://host.docker.internal:18080/v1
      api_key: sk-dummy
```

- Model 이름(`qwen3-asr-1.7b`, `qwen3-tts-1.7b`)은 내 판단입니다. 기존 `qwen4-35b-a3b`와 같은 꼴입니다.
- `general_settings`는 두지 않습니다.

### 6.2 omlx (axiom)

- Model은 admin API(`POST /admin/api/hf/download`)로 내려받습니다.
- 두 model 모두 `is_pinned`을 켭니다. 나머지 settings는 omlx가 model별로 주는 권장값(`GET /admin/api/models/{model_id}/settings/optimal`)을 먼저 확인한 뒤 정합니다.
- 설정은 `omlx restart`로 반영합니다.

### 6.3 검증과 문서

- `tests/litellm-config-check.sh`가 새 model 두 개도 두 config file에서 같은지 확인합니다.
- `tests/chat-check.sh`와 같은 형태의 `tests/audio-check.sh`로 2절의 왕복을 한 번에 실행합니다.
- `.ai/RULES.md`에 STT·TTS 경로를 추가하고, Aperture가 audio를 받지 않는다는 사실을 Gotchas에 적습니다.

## 7. 빌더에게 남긴 것

- 어느 client(단축키, app, script)가 이 endpoint를 부를지. 정해지면 model 이름을 그 client에 맞춥니다.
- 목소리. `Sohee`로 시작하고 다른 목소리가 필요하면 sample을 만들어 고릅니다.
- `voice`를 빼고 보냈을 때 omlx가 쓰는 기본 목소리.
- omlx 재시작 뒤 세 model이 올라오는 데 걸리는 시간과 첫 요청 응답 시간의 실측치.

## 8. 위험과 대응

| 위험 | 대응 |
| :--- | :--- |
| 세 model을 고정한 뒤 memory가 예산을 넘습니다 | `/health`의 `current_model_memory`로 확인합니다. 넘치면 STT만 고정합니다 |
| model이 load되지 않습니다. Qwen4는 `xgrammar`가 따로 필요했습니다 | omlx log를 보고 권장 settings와 필요 package를 확인합니다 |
| LiteLLM이 audio 요청의 세부 field(`voice`, `language`)를 그대로 넘기지 않습니다 | 왕복 검증으로 확인합니다. 안 넘기면 4.2의 3번을 다시 봅니다 |
| 한국어와 영어를 섞어 말할 때 인식이 틀립니다 | 사용자가 직접 녹음한 30초 sample으로 확인합니다 |
| Qwen4 chat 경로가 회귀합니다 | `tests/chat-check.sh`로 세 구간을 다시 확인합니다 |
