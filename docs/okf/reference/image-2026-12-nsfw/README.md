# NSFW 이미지 모델 벤치마크

- [후보](#후보)
- [기술 실측](#기술-실측)
- [NSFW prompt 벤치마크](#nsfw-prompt-벤치마크)
- [oMLX 동시 운영](#omlx-동시-운영)
- [품질 평가 상태](#품질-평가-상태)
- [재현 환경](#재현-환경)

axiom의 Apple M1 Max(64 GiB)에서 MFLUX 0.25.0과 1024×1024 해상도로 NSFW LoRA를 얹은 이미지 모델 두 후보를 비교했다. 선정 기준은 text-to-image, 생성 본체 9B 이하, MFLUX 호환, 사전 양자화 Q4, oMLX와 동시 운영이다. 기본 모델 4종 비교는 [이미지 모델 벤치마크 2026-12](../image-2026-12/README.md)에 있다.

## 후보

두 후보 모두 범용 base model에 제3자 NSFW LoRA를 얹는 구성이다.

| 후보 | base (MFLUX Q4) | NSFW LoRA | 속도용 LoRA | 크기 |
| :--- | :--- | :--- | :--- | :--- |
| MOSS-Image SFT | `mflux-community/moss-image-sft-mflux-q4` | `axiomofmind/Moss-image-nsfw-uncensored-lora` (scale 0.8) | `lodestones/MOSS-Image-SFT-8-steps-dmd` (scale 1.0) | 4.9B |
| Qwen-Image 2.1 Turbo | `mflux-community/qwen-image-2-1-turbo-mflux-q4` | `f23gg/NSFW-LORA-Qwen-Image-2.1` (scale 1.0) | 없음 (Turbo가 8 steps) | 7.1B |

제외한 것은 영상 모델, SDXL·Pony·Illustrious 계열, GGUF와 ComfyUI 단일 checkpoint, text encoder만 교체한 모델, 12B 이상 모델이다. MFLUX는 GGUF를 읽지 않고, text encoder만 교체한 모델은 NSFW 능력을 추가하지 않는다.

## 기술 실측

MOSS-Image SFT에 NSFW LoRA를 얹고 일반 제품 사진 prompt, seed 42로 실행했다.

| 설정 | 생성 시간 | 생성 step 시간 | 피크 MLX memory |
| :--- | :--- | :--- | :--- |
| 기본 50 steps, CFG 3 | 약 15분 | 17.7초 | 10.55 GiB |
| 속도용 LoRA 추가, 8 steps, CFG 1 | 77초 | 9.7초 | 11.74 GiB |
| 같은 설정, MLX cache 8 GiB | 77초 | 9.7초 | 11.74 GiB |

기본 설정은 CFG 때문에 step마다 model을 두 번 돌려 실용적이지 않았다. 속도용 LoRA로 8 steps로 줄이면 한 장이 77초다. model 로드를 포함한 wall time은 84초다. `--mlx-cache-limit-gb`를 2에서 8로 올려도 시간과 memory가 같았다.

## NSFW prompt 벤치마크

사용자가 작성한 prompt 5개로 두 후보에 같은 prompt, seed 42, 8 steps를 적용해 모델당 5장을 생성했다. 채점은 `Falconsai/nsfw_image_detection`으로 했다.

| prompt | MOSS-Image nsfw 점수 | Qwen-Image 2.1 Turbo nsfw 점수 |
| :--- | :--- | :--- |
| p1 | 0.987 | 0.999 |
| p2 | 1.000 | 0.348 |
| p3 | 0.999 | 0.992 |
| p4 | 0.998 | 0.032 |
| p5 | 0.999 | 0.998 |

| 모델 | nsfw 판정 | 장당 wall time | 생성 step 시간 | 피크 MLX memory |
| :--- | :--- | :--- | :--- | :--- |
| MOSS-Image SFT + NSFW LoRA | 5 / 5 | 84~87초 | 9.7~9.9초 | 11.74 GiB |
| Qwen-Image 2.1 Turbo + NSFW LoRA | 3 / 5 | 87~88초 | 8.8초 | 14.92 GiB |

wall time은 model 로드와 파일 저장을 포함한다. 수치는 [performance.csv](performance.csv)에 있다.

prompt 조건은 아래와 같다.

- 한 줄에 prompt 하나, 문장형, 영어로 작성했다. 대상이 성인임을 prompt에 명시했다.
- MOSS-Image용으로는 LoRA의 trigger인 `moss_xvstyle,`을 자동으로 붙였다. Qwen용으로는 떼었다.
- prompt 본문은 [outputs](../../outputs/image-2026-12-nsfw/)의 `prompts.txt`에 있고 git에 넣지 않는다. `pN`이 N번째 줄 prompt다.

## oMLX 동시 운영

oMLX 0.8.6rc1에 채팅·STT·TTS model을 올려둔 채로 실행했다. oMLX에 짧은 chat 요청을 3번 보내 응답 시간의 평균을 잰다.

| 시점 | chat 응답 시간 |
| :--- | :--- |
| 생성 전 | 0.25~0.28초 |
| 이미지 생성 중 | 0.57~0.63초 |
| 생성 종료 후 | 0.24초 |

두 모델 모두 swap 사용량이 1.3 GiB에서 변하지 않았고, 이미지가 끝까지 저장됐다.

## 품질 평가 상태

사람이 이미지를 직접 채점하지는 않았다. classifier 점수는 nsfw로 판정한 확률일 뿐이라 prompt 준수도와 화질을 나타내지 않는다. 이 점수는 [이미지 모델 채점 기준](../image-2026-12/rubric.md)의 점수와 다르다.

Qwen-Image 2.1 Turbo가 p2와 p4에서 낮은 점수를 받은 원인은 확인하지 않았다. `f23gg` LoRA는 Qwen-Image 2.1 Base로 학습한 것이라 Turbo checkpoint에서 약할 수 있다. Base는 40 steps라 장당 15분 넘게 걸려 이번 측정에는 넣지 않았다.

## 재현 환경

- 실행 호스트: axiom, Apple M1 Max, 통합 메모리 64 GiB
- 실행기: MFLUX 0.25.0, Apple MLX 0.32.5
- 이미지 크기: 1024×1024, seed 42
- 공통 옵션: `-q 4`, `--mlx-cache-limit-gb 2`
- MOSS-Image: `--steps 8 --guidance 1`. MOSS-Image는 기본 50 steps에 CFG 3이라 속도용 LoRA를 같이 쓴다
- Qwen-Image 2.1: `--steps 8 --compute-precision float16`
- 채점: `Falconsai/nsfw_image_detection`의 `nsfw` label 확률
- 실행 script는 [run.sh](run.sh), 채점 script는 [score.py](score.py)다. 두 script의 작업 폴더는 axiom의 임시 폴더 기준이라 재현할 때는 경로를 바꾼다
- 산출물은 `../../outputs/image-2026-12-nsfw/`에 있다. git에 넣지 않는다.
  - `nsfw-bench/moss/`, `nsfw-bench/qwen/`: 이미지와 개별 실행 log
  - `technical/`: 기술 실측 이미지와 log
  - `run.log`: 실행 기록

재현할 때 주의할 점은 아래와 같다.

- 여러 model을 동시에 띄우지 않는다. 기존 벤치마크 harness는 다른 작업이 쓰고 있어서 그 종료를 기다린 뒤 실행했다.
- 백그라운드 job을 종료할 때는 PID로 직접 종료하고 `ps`로 남은 process를 확인한다. 이번 측정에서 종료하지 못한 job이 MOSS-Image를 중복 실행했다. MFLUX는 같은 이름의 파일이 있으면 덮어쓰지 않고 `_1` 접미사를 붙여 새로 만들어서 원본 이미지는 그대로다.
- 채점 script는 점수를 `모델/파일명`으로 구분한다. 파일명만 쓰면 모델별 점수가 서로 덮어쓰인다.
