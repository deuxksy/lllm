# 배포 (Quick Start)

네 가지를 차례로 띄웁니다. 모두 axiom에서 실행합니다.

## 1. omlx (model 서버)

omlx가 아직 없으면 먼저 설치합니다.

```bash
brew tap jundot/omlx https://github.com/jundot/omlx && brew install jundot/omlx/omlx
```

```bash
omlx start
curl -s http://127.0.0.1:18080/health
```

`~/.omlx/settings.json`의 `server.port`는 `18080`이어야 합니다. `8000`은 kubelogin이 쓰는 port입니다(이유는 [`.ai/RULES.md`](../../../.ai/RULES.md)의 Gotchas). `health`의 `model_count`와 `loaded_count`가 모두 3이어야 합니다. Model은 omlx admin API(`POST /admin/api/hf/download`)로 내려받습니다. Qwen4는 `trust_remote_code`를 켜야 하고, omlx 환경에 `xgrammar`가 있어야 load됩니다. 명령은 [`.ai/RULES.md`](../../../.ai/RULES.md)에 있습니다.

## 2. image server (axiom)

axiom의 MFLUX 0.25.0을 요청마다 실행하는 Python server를 launchd agent로 띄웁니다. `127.0.0.1:18081`에서만 listen합니다.

```bash
scripts/image-server.sh install     # 최초 한 번. 로그인 때 자동 시작된다
curl -s http://127.0.0.1:18081/health
```

이미지 요청은 이 server가 있어야 됩니다. 설계는 [이미지 model 연동 설계](../../superpowers/specs/2026-12-20-image-models-litellm-design.md)에 있습니다.

## 3. LiteLLM (Kubernetes)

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

## 4. tailnet 노출

```bash
scripts/tailscale-serve.sh on
tests/chat-check.sh http://axiom.bun-bull.ts.net:4000 qwen4-35b-a3b
tests/audio-check.sh
tests/image-check.sh
```

채팅은 `http=200`, 음성 왕복은 `tts=200 asr=200 text=안녕하세요`, 이미지는 `http=200 png=... 1024x1024`가 나와야 합니다. 이미지 한 장은 FLUX.2가 약 25초, MOSS가 약 85초 걸립니다. `/v1/models`는 omlx가 내려가 있어도 200을 돌려주므로, 경로가 살아 있는지 확인할 때는 쓰지 않습니다.

mise를 사용한다면 저장소 루트에서 아래 명령을 실행합니다.

```bash
mise run test          # 로컬 설정 검사와 Shell 테스트
mise run smoke:audio   # 배포된 LiteLLM의 TTS·STT 왕복 확인
mise run smoke:image   # 배포된 LiteLLM의 이미지 생성 확인
```
