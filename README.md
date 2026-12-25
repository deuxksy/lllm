# LLM Proxy (LiteLLM)

axiom(Mac)의 omlx가 올린 Qwen4 채팅 모델과 Qwen3 음성 모델, MFLUX가 실행하는 이미지 모델 둘을 OrbStack K8s의 LiteLLM이 받아 Tailscale 사설망에 제공하는 LLM 프록시입니다. 채팅은 Tailscale Aperture를 지원하고, 음성과 이미지 API는 tailnet에서 LiteLLM 주소로 호출합니다. 클라이언트는 tailnet을 통해 호출하며, LiteLLM은 oMLX에 Bearer 토큰을 보냅니다.

---

## 📖 문서 목차 (Diátaxis Index)

- 🚀 **[퀵스타트 (Tutorials)](./docs/okf/README.md#tutorials)**: 첫 요청 보내기, omlx·LiteLLM·tailscale serve 배포 가이드
- 💡 **[사용 가이드 (How-To Guides)](./docs/okf/README.md#how-to-guides)**: Tailscale Aperture 설정, 모델 벤치마크 실행 방법
- 📖 **[참조 (Reference)](./docs/okf/README.md#reference)**: HTTP API 규약과 모델 목록, 측정 결과, [📂 세부 문서 허브](./docs/README.md)
- 🔍 **[구조 및 개념 (Explanation)](./docs/okf/README.md#explanation)**: 요청 경로와 노출 범위

---

## 빠른 확인

Tailscale 사설 네트워크 내에서 `http://axiom.bun-bull.ts.net:4000` 주소로 접속합니다. API key는 필요 없습니다.

```bash
curl http://axiom.bun-bull.ts.net:4000/v1/models
tests/chat-check.sh http://axiom.bun-bull.ts.net:4000 qwen4-35b-a3b
```

프록시를 직접 띄우는 절차는 [배포 (Quick Start)](./docs/okf/tutorials/deployment.md)에 있습니다. 요청 field, 응답 형식, 상태 code는 [HTTP API 규약](./docs/okf/reference/api.md)에 있습니다.

---

## 📜 License

MIT License © Crong (ZZiZiLY)
