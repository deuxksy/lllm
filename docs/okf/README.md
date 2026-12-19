# 모델 벤치마크

axiom에서 텍스트와 이미지 모델을 같은 순서로 측정하고, 그 결과를 나중에 다시 만들 수 있게 남긴 문서입니다. 요청을 처음 보내는 입문 과정은 Tutorials, 실행 방법은 How-to, 측정 결과와 기준은 Reference, 측정 방식을 정한 이유는 Explanation에 있습니다.

## Tutorials

- [첫 요청 보내기](tutorials/first-request.md) - model 목록 확인, 채팅 요청, 음성 왕복을 따라 해보는 입문 과정

## How-to Guides

- [이미지 모델 벤치마크 실행](how-to/image-models.md) - MFLUX로 이미지 모델을 돌리고 시간·memory·품질을 기록하는 절차
- [텍스트 모델 벤치마크 실행](how-to/text-models.md) - 채팅·STT·TTS의 속도·memory·정확도를 기록하는 절차

## Reference

- [이미지 모델 벤치마크 2026-12](reference/image-2026-12/README.md) - M1 Max에서 이미지 모델 4종을 비교한 결과와 재현 환경
- [이미지 모델 채점 기준](reference/image-2026-12/rubric.md) - prompt 준수·구도 확인 항목과 blind 투표 규칙
- [NSFW 이미지 모델 벤치마크 2026-12](reference/image-2026-12-nsfw/README.md) - M1 Max에서 NSFW LoRA를 얹은 이미지 모델 2종을 비교한 결과와 재현 환경
- [이미지 server 비교 2026-12](reference/image-server-2026-12/README.md) - M1 Max에서 stable-diffusion.cpp와 MFLUX의 시간·memory를 비교한 결과와 재현 환경

## Explanation

- [평가 항목과 기록 방식](explanation/metrics.md) - 측정 항목을 모델 종류별로 나눈 이유와 수치를 읽는 법

## 디렉터리

- `tutorials/`, `how-to/`, `reference/`, `explanation/`: 위 문서가 들어 있습니다.
- `outputs/`: 실행 산출물입니다. `.gitignore`에 있어 git에 들어가지 않습니다.
