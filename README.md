# LLM Proxy (LiteLLM)

LiteLLM 기반의 통합 LLM 프록시입니다. 서로 다른 머신에서 돌아가는 로컬 모델(eve·girl의 Qwen, Mac의 Gemma, train-02의 vLLM `qwen3.8-27b`)을 하나의 OpenAI 호환 API 주소로 묶어 제공합니다. Docker Compose(로컬)와 Kubernetes(운영) 두 가지로 배포할 수 있으며, 운영 환경은 Tailscale 사설망을 통해서만 접근할 수 있습니다. API key 같은 민감 정보는 SOPS로 암호화해 Git에서 관리합니다.

---

## 📖 문서 목차 (Diátaxis Index)

- 🚀 **[퀵스타트 (Tutorials)](#-배포-quick-start)**: Docker Compose 및 K8s 배포 가이드
- 💡 **[사용 가이드 (How-To Guides)](#-api-사용-및-연동)**: API 호출 및 Tailscale Aperture 설정 방법
- 📖 **[참조 (Reference)](#-모델-목록)**: 지원 모델 라우팅 목록 및 [📂 세부 문서 허브](./docs/README.md)
- 🔍 **[구조 및 개념 (Explanation)](#-라우팅--보안-개념)**: 모델 연결 방식과 보안 사설망 구조

---

## 📖 모델 목록

- `qwen3-vl-4b` (eve:58081), `qwen3.5-4b` (girl:58081), `google/gemma-4-12b-it` (Mac MLX), `qwen3.8-27b` (keco-train-02 vLLM:8000)

---

## 🚀 배포 (Quick Start)

Secret은 SOPS + age로 암호화하여 Git으로 관리되며, 평문 `.env` 및 `k8s/secret.yaml`은 Git 추적에서 제외됩니다.

K8s 경로는 cluster에 Tailscale Operator가 설치돼 있어야 `lllm.bun-bull.ts.net` 주소가 노출됩니다.

### Docker Compose (로컬 개발)

```bash
sops -d --input-type dotenv --output-type dotenv compose/.env.encrypted > compose/.env && docker compose -f compose/compose.yml up -d
```

### Kubernetes (운영)

```bash
sops -d k8s/secret.enc.yaml > k8s/secret.yaml && kubectl --context orbstack apply -k k8s/
```

---

## 💡 API 사용 및 연동

Tailscale 사설 네트워크 내에서 `http://lllm.bun-bull.ts.net:4000` 주소로 접속합니다.

### 1. API 호출 예제

예제는 `compose/.env`가 이미 복호화돼 있다는 전제입니다. 없다면 위 Docker Compose 명령의 `sops -d ... > compose/.env` 부분을 먼저 실행하세요.

```bash
# 모델 목록 조회
set -a && source compose/.env && set +a
curl http://lllm.bun-bull.ts.net:4000/v1/models -H "Authorization: Bearer ${LITELLM_MASTER_KEY}"

# Chat Completions
curl http://lllm.bun-bull.ts.net:4000/v1/chat/completions \
  -H "Authorization: Bearer ${LITELLM_MASTER_KEY}" \
  -H "Content-Type: application/json" \
  -d '{"model":"qwen3.8-27b","messages":[{"role":"user","content":"안녕하세요"}]}'
```

### 2. Tailscale Aperture 설정

```yaml
Base URL: http://lllm.bun-bull.ts.net:4000/v1
API Key: ${LITELLM_MASTER_KEY}
Protocol: openai chat
```

---

## 🔍 라우팅 & 보안 개념

- **모델 연결 방식**: 요청의 `model` 값이 LiteLLM 설정의 `model_name`과 일치하면 해당 backend 주소로 요청을 전달합니다. backend를 바꾸려면 `compose/litellm/config.yaml`과 `k8s/configmap.yaml`을 함께 수정해야 합니다.
- **Tailscale 사설망 통합**: K8s Service에 `tailscale.com/expose: "true"` annotation을 적용하여 외부 공개망 노출 없이 Tailscale 전용 사설 주소로만 서빙됩니다.

---

## 📜 License

MIT License © Crong (ZZiZiLY)
