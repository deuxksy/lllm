# LLM 프록시 문서

LLM 프록시(`lllm`)를 배포하고 호출하는 방법과 모델 벤치마크 결과를 역할별로 모은 문서입니다. 벤치마크는 axiom에서 텍스트와 이미지 모델을 같은 순서로 측정해 그 결과를 나중에 다시 만들 수 있게 남긴 것입니다. 요청을 처음 보내는 입문 과정과 배포는 Tutorials, 실행 방법은 How-to, 요청 규약과 측정 결과·기준은 Reference, 요청 경로와 측정 방식을 정한 이유는 Explanation에 있습니다.

## Tutorials

- [첫 요청 보내기](tutorials/first-request.md) - model 목록 확인, 채팅 요청, 음성 왕복을 따라 해보는 입문 과정
- [배포 (Quick Start)](tutorials/deployment.md) - omlx, image server, LiteLLM, tailscale serve를 차례로 띄우는 절차

## How-to Guides

- [Tailscale Aperture 설정](how-to/aperture.md) - Aperture의 LiteLLM provider 값
- [이미지 모델 벤치마크 실행](how-to/image-models.md) - MFLUX로 이미지 모델을 돌리고 시간·memory·품질을 기록하는 절차
- [텍스트 모델 벤치마크 실행](how-to/text-models.md) - 채팅·STT·TTS의 속도·memory·정확도를 기록하는 절차

## Reference

- [HTTP API 규약](reference/api.md) - 진입 주소, 요청 field, 응답 형식, 상태 code
- [이미지 모델 벤치마크 2026-12](reference/image-2026-12/README.md) - M1 Max에서 이미지 모델 4종을 비교한 결과와 재현 환경
- [이미지 모델 채점 기준](reference/image-2026-12/rubric.md) - prompt 준수·구도 확인 항목과 blind 투표 규칙
- [NSFW 이미지 모델 벤치마크 2026-12](reference/image-2026-12-nsfw/README.md) - M1 Max에서 NSFW LoRA를 얹은 이미지 모델 2종을 비교한 결과와 재현 환경
- [이미지 server 비교 2026-12](reference/image-server-2026-12/README.md) - M1 Max에서 stable-diffusion.cpp와 MFLUX의 시간·memory를 비교한 결과와 재현 환경

## Explanation

- [라우팅 & 보안 개념](explanation/routing.md) - 요청 경로와 노출 범위
- [평가 항목과 기록 방식](explanation/metrics.md) - 측정 항목을 모델 종류별로 나눈 이유와 수치를 읽는 법

## 디렉터리

- `tutorials/`, `how-to/`, `reference/`, `explanation/`: 위 문서가 들어 있습니다.
- `outputs/`: 실행 산출물입니다. `.gitignore`에 있어 git에 들어가지 않습니다.
