# LLM Proxy (LiteLLM)

axiom(Mac)의 omlx가 올린 Qwen4 채팅 모델과 Qwen3 음성 모델을 OrbStack K8s의 LiteLLM이 받아 Tailscale 사설망에 제공하는 LLM 프록시입니다. 채팅은 Tailscale Aperture를 지원하고, 음성 API는 tailnet에서 LiteLLM 주소로 호출합니다. 요청 경로에는 인증이 없고, 접근은 tailnet identity로 제한됩니다.

---

## 📖 문서 목차 (Diátaxis Index)

- 🚀 **[퀵스타트 (Tutorials)](#-배포-quick-start)**: omlx, LiteLLM, tailscale serve 실행 가이드
- 💡 **[사용 가이드 (How-To Guides)](#-api-사용-및-연동)**: API 호출 및 Tailscale Aperture 설정 방법
- 📖 **[참조 (Reference)](#-모델-목록)**: 모델 목록, [📂 세부 문서 허브](./docs/README.md) 및 [모델 벤치마크](./docs/okf/README.md)
- 🔍 **[구조 및 개념 (Explanation)](#-라우팅--보안-개념)**: 요청 경로와 노출 범위

---

## 📖 모델 목록

- `qwen4-35b-a3b`: `Qwen4-35B-A3B-Uncensored-MLX-oQ4e` (4-bit, axiom의 omlx에서 실행)
- `qwen3-asr-1.7b` — `mlx-community/Qwen3-ASR-1.7B-8bit` (STT)
- `qwen3-tts-1.7b` — `mlx-community/Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit` (TTS)

---

## 🚀 배포 (Quick Start)

세 가지를 차례로 띄웁니다. 모두 axiom에서 실행합니다.

### 1. omlx (model 서버)

omlx가 아직 없으면 먼저 설치합니다.

```bash
brew tap jundot/omlx https://github.com/jundot/omlx && brew install jundot/omlx/omlx
```

```bash
omlx start
curl -s http://127.0.0.1:18080/health
```

`~/.omlx/settings.json`의 `server.port`는 `18080`이어야 합니다. `8000`은 kubelogin이 쓰는 port입니다(이유는 [`.ai/RULES.md`](./.ai/RULES.md)의 Gotchas). `health`의 `model_count`와 `loaded_count`가 모두 3이어야 합니다. Model은 omlx admin API(`POST /admin/api/hf/download`)로 내려받습니다. Qwen4는 `trust_remote_code`를 켜야 하고, omlx 환경에 `xgrammar`가 있어야 load됩니다. 명령은 [`.ai/RULES.md`](./.ai/RULES.md)에 있습니다.

### 2. LiteLLM (Kubernetes)

```bash
kubectl --context orbstack apply -k k8s/
kubectl --context orbstack rollout status deployment litellm -n lllm
```

기존 배포에서 ConfigMap을 변경했다면 Pod를 재시작한 뒤 완료를 확인합니다.

```bash
kubectl --context orbstack rollout restart deployment litellm -n lllm
kubectl --context orbstack rollout status deployment litellm -n lllm
```

image pull이 느리면 `rollout status`가 timeout할 수 있습니다. pod가 `Running`이 되면 됩니다. Docker Compose로 띄울 때는 `docker compose -f compose/compose.yml up -d`입니다. 이때 주소는 `127.0.0.1:32400`입니다.

### 3. tailnet 노출

```bash
scripts/tailscale-serve.sh on
tests/chat-check.sh http://axiom.bun-bull.ts.net:4000 qwen4-35b-a3b
tests/audio-check.sh
```

채팅은 `http=200`, 음성 왕복은 `tts=200 asr=200 text=안녕하세요`가 나와야 합니다. `/v1/models`는 omlx가 내려가 있어도 200을 돌려주므로, 경로가 살아 있는지 확인할 때는 쓰지 않습니다.

mise를 사용한다면 저장소 루트에서 아래 명령을 실행합니다.

```bash
mise run test          # 로컬 설정 검사와 Shell 테스트
mise run smoke:audio   # 배포된 LiteLLM의 TTS·STT 왕복 확인
```

---

## 💡 API 사용 및 연동

Tailscale 사설 네트워크 내에서 `http://axiom.bun-bull.ts.net:4000` 주소로 접속합니다. API key는 필요 없습니다.

### 1. API 호출 예제

```bash
# 모델 목록 조회
curl http://axiom.bun-bull.ts.net:4000/v1/models

# Chat Completions
curl http://axiom.bun-bull.ts.net:4000/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{"model":"qwen4-35b-a3b","messages":[{"role":"user","content":"안녕하세요"}]}'
```

음성 합성은 WAV를 저장하고, 받아쓰기는 그 WAV를 업로드합니다.

```bash
curl --fail-with-body http://axiom.bun-bull.ts.net:4000/v1/audio/speech \
  -H 'Content-Type: application/json' \
  -d '{"model":"qwen3-tts-1.7b","input":"안녕하세요","voice":"Sohee","response_format":"wav"}' \
  -o hello.wav
curl --fail-with-body http://axiom.bun-bull.ts.net:4000/v1/audio/transcriptions \
  -F 'model=qwen3-asr-1.7b' -F 'file=@hello.wav'
```

### 2. Tailscale Aperture 설정

Aperture는 OpenAI Chat Completions 경로를 제공합니다. 음성은 위 LiteLLM 주소로 호출합니다.

sylph repo의 `aperture/config.json`에 있는 `LiteLLM` provider 값입니다.

```text
Base URL: http://axiom:4000
API Key: 없음
Protocol: openai chat
Models: qwen4-35b-a3b
```

---

## 🔍 라우팅 & 보안 개념

```mermaid
graph LR
  C[client - eve 등] --> A[Aperture - ai.bun-bull.ts.net]
  C -->|STT·TTS| T
  A --> T[axiom - tailscale serve 4000]
  T --> L[LiteLLM - OrbStack K8s NodePort 32401]
  L --> O[omlx - axiom 127.0.0.1 18080]
  O --> M[Qwen4·Qwen3]
```

- **채팅 요청 경로**: client, Aperture(`ai.bun-bull.ts.net`), `axiom:4000`(tailscale serve), LiteLLM(OrbStack K8s), omlx(`127.0.0.1:18080`), model 순으로 지나갑니다.
- **인증 없는 구성**: 모든 구간이 tailnet 안에 있어 API key를 두지 않습니다. omlx는 Mac의 loopback에서만 listen하고, LiteLLM의 NodePort `32401`은 `127.0.0.1`에만 bind됩니다. tailnet에는 `tailscale serve`가 `axiom:4000`으로만 내보냅니다.
- **모델 연결 방식**: 요청의 `model` 값이 LiteLLM 설정의 `model_name`과 일치하면 omlx로 전달합니다. 설정은 `compose/litellm/config.yaml`과 `k8s/configmap.yaml`에 같이 있고 수동으로 동기화합니다.

---

## 📜 License

MIT License © Crong (ZZiZiLY)
