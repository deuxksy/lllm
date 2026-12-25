# 라우팅 & 보안 개념

```mermaid
graph LR
  C[eve - OpenCode] --> A[Aperture - ai.bun-bull.ts.net]
  C -->|STT·TTS·이미지| T
  A --> T[axiom - tailscale serve 4000]
  T --> N[OrbStack NodePort 32401]
  N --> L[LiteLLM - Service 4000]
  L -->|Bearer 토큰| O[oMLX - axiom 18080]
  S[Kubernetes Secret - omlx-auth] -.->|OMLX_API_KEY| L
  O --> M[Qwen4·Qwen3]
  L --> I[image server - axiom 127.0.0.1 18081]
  I --> F[MFLUX - FLUX.2·MOSS-Image]
```

- eve의 OpenCode는 Aperture(`ai.bun-bull.ts.net`)를 통해 채팅을 요청합니다. Aperture는 Axiom의 Tailscale Serve(`axiom:4000`)로 전달합니다. Serve는 `127.0.0.1:32401`로 프록시하고, OrbStack은 LiteLLM의 Service 포트 `4000`으로 연결합니다. LiteLLM은 `host.docker.internal:18080`의 oMLX를 통해 Qwen4를 호출합니다.
- **이미지 요청 경로**: client, `axiom:4000`(tailscale serve), LiteLLM, image server(`127.0.0.1:18081`), MFLUX 순으로 지나갑니다. Aperture는 거치지 않습니다.
- OpenCode는 tailnet을 통해 접속하며 oMLX 토큰 없이 Aperture나 LiteLLM을 호출합니다. 운영 LiteLLM은 Kubernetes Secret `omlx-auth`의 토큰을 oMLX 호출에 붙입니다. oMLX는 axiom의 IPv4 전체 인터페이스 `*:18080`에서 리슨하며, 추론 API를 직접 호출할 때는 Bearer 토큰이 필요합니다.
- LiteLLM은 요청의 `model` 값과 설정의 `model_name`을 비교해 모델로 전달합니다. 운영 모델과 oMLX 인증은 `k8s/configmap.yaml`과 `k8s/deployment.yaml`에서 설정합니다.
