# 라우팅 & 보안 개념

```mermaid
graph LR
  C[client - eve 등] --> A[Aperture - ai.bun-bull.ts.net]
  C -->|STT·TTS·이미지| T
  A --> T[axiom - tailscale serve 4000]
  T --> L[LiteLLM - OrbStack K8s NodePort 32401]
  L --> O[omlx - axiom 127.0.0.1 18080]
  O --> M[Qwen4·Qwen3]
  L --> I[image server - axiom 127.0.0.1 18081]
  I --> F[MFLUX - FLUX.2·MOSS-Image]
```

- **채팅 요청 경로**: client, Aperture(`ai.bun-bull.ts.net`), `axiom:4000`(tailscale serve), LiteLLM(OrbStack K8s), omlx(`127.0.0.1:18080`), model 순으로 지나갑니다.
- **이미지 요청 경로**: client, `axiom:4000`(tailscale serve), LiteLLM, image server(`127.0.0.1:18081`), MFLUX 순으로 지나갑니다. Aperture는 거치지 않습니다.
- **인증 없는 구성**: 모든 구간이 tailnet 안에 있어 API key를 두지 않습니다. omlx와 image server는 Mac의 loopback에서만 listen하고, LiteLLM의 NodePort `32401`은 `127.0.0.1`에만 bind됩니다. tailnet에는 `tailscale serve`가 `axiom:4000`으로만 내보냅니다.
- **모델 연결 방식**: 요청의 `model` 값이 LiteLLM 설정의 `model_name`과 일치하면 omlx로 전달합니다. 설정은 `compose/litellm/config.yaml`과 `k8s/configmap.yaml`에 같이 있고 수동으로 동기화합니다.
