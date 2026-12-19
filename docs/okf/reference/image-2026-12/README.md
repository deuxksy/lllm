# 로컬 이미지 모델 벤치마크

- [1차 생성 테스트](#1차-생성-테스트)
- [2차 이미지 세트와 측정](#2차-이미지-세트와-측정)
- [품질 평가 상태](#품질-평가-상태)
- [재현 환경](#재현-환경)

## 1차 생성 테스트

axiom의 Apple M1 Max(64 GiB)에서 MFLUX 0.25.0과 1024×1024 해상도로 네 모델을 비교했다. 생성 프로세스는 순차 실행했다.

| 모델 | 체크포인트 | 스텝 | 생성 스텝 시간 | 프로세스 피크 메모리 |
| :--- | :--- | :--- | :--- | :--- |
| FLUX.2 Klein 4B | MFLUX Q4 | 4 | 21초 | 5.46 GiB |
| Z-Image Turbo | MFLUX Q4 | 9 | 67초 | 5.58 GiB |
| Qwen-Image 2.1 Turbo | 원본 가중치, 로딩 시 Q4 | 8 | 74초 | 11.17 GiB |
| FLUX 3 Image Klein | MFLUX Q4 | 16 | 119초 | 6.64 GiB |

1차는 모델별 한 장, 공통 프롬프트, seed 42로 실행했다. 시간은 로그의 생성 구간이며 다운로드, 로딩, 파일 저장 시간은 포함하지 않는다. 프로세스 피크 메모리는 `/usr/bin/time -l` 값이다.

## 2차 이미지 세트와 측정

2차 테스트는 모델별 5개 프롬프트와 3개 seed(42, 101, 202), 총 60장을 생성했다. 프롬프트 및 평가 체크리스트는 [prompts.txt](prompts.txt), [rubric.md](rubric.md)에 있다. PNG 파일, 개별 실행 로그와 상태 코드는 [outputs/image-2026-12](../../outputs/image-2026-12/) 아래 모델별 디렉터리에 있다. 이 폴더는 git에 넣지 않는다.

| 모델 | 성공 이미지 | 배치당 3장 시간의 장당 중앙값 | 프로세스 피크 메모리 |
| :--- | :--- | :--- | :--- |
| FLUX.2 Klein 4B | 15/15 | 21.65초 | 6.93 GiB |
| Z-Image Turbo | 15/15 | 66.90초 | 5.55 GiB |
| Qwen-Image 2.1 Turbo | 15/15 | 76.87초 | 11.90 GiB |
| FLUX 3 Image Klein | 15/15 | 122.45초 | 6.25 GiB |

2차 시간은 각 프롬프트를 한 번 실행해 3개 seed를 생성한 프로세스의 wall time을 3으로 나눈 뒤 중앙값을 냈다. 따라서 모델 로딩이 배치당 한 번씩 포함된다. 이 측정은 1차 생성 스텝 시간과 직접 동등 비교할 수 없다. 피크 메모리는 각 모델 실행 로그의 최댓값이다.

## 품질 평가 상태

`ratings-template.csv`는 프롬프트 준수 점수, 구도 점수, 블라인드 선호 투표를 기록하기 위한 양식이다. 아직 평가 점수가 입력되지 않았으므로 품질 리더보드는 미완료다. 이미지 선호 순위는 사람의 블라인드 평가 결과가 필요하다.

## 재현 환경

- 실행 호스트: axiom, Apple M1 Max, 통합 메모리 64 GiB
- 실행기: MFLUX 0.25.0, Apple MLX
- 이미지 크기: 1024×1024
- Q4: FLUX.2 Klein, Z-Image Turbo, FLUX 3은 사전 양자화 MFLUX Q4 체크포인트. Qwen은 원본 저장소에서 내려받아 MFLUX 로딩 때 `-q 4` 적용
- 체크포인트 저장소: `mflux-community/flux2-klein-4b-mflux-q4`, `mflux-community/z-image-turbo-mflux-q4`, `mflux-community/flux-3-image-klein-mflux-q4`, `Qwen/Qwen-Image-2.1-Turbo`
- M1 계열 지원을 위해 FLUX.2, Z-Image, Qwen은 `--compute-precision float16` 사용. FLUX 3 실행은 이 옵션 없이 수행
- 실행 프롬프트와 각 실행의 출력, resource log는 `../../outputs/image-2026-12/`에서 확인하고, 실행 당시 명령은 [run.sh](run.sh)에 있다

