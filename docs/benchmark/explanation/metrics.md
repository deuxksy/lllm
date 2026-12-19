# 평가 항목과 기록 방식

- [종류별로 나눈 이유](#종류별로-나눈-이유)
- [시간 수치](#시간-수치)
- [대표값과 seed](#대표값과-seed)
- [memory 지표](#memory-지표)

벤치마크에서 무엇을 재고 어떻게 적는지 정한 이유를 설명합니다. 실행 절차는 [이미지 모델 벤치마크 실행](../how-to/image-models.md)과 [텍스트 모델 벤치마크 실행](../how-to/text-models.md)에 있습니다.

## 종류별로 나눈 이유

이미지 model과 텍스트 model은 재는 단위와 품질을 판정하는 방법이 다릅니다. 한 table에 섞으면 수치를 서로 비교할 수 없습니다.

| 구분 | 이미지 model | 텍스트 model |
| :--- | :--- | :--- |
| 실행 방식 | MFLUX process가 한 번 실행되고 끝난다 | omlx server가 요청을 받는다 |
| 시간 | 한 장에 걸린 초 | 첫 token까지 걸린 초, token 초당 속도 |
| memory | process가 끝날 때까지의 peak | model이 올라온 뒤 `/health`의 값 |
| 품질 | 사람이 채점 기준으로 확인하고 blind로 고른다 | 정답과 원문을 대조한다 |

그래서 평가 항목, 실행 조건, 기록 방식을 종류별 how-to로 나눴고, 결과는 종류와 날짜별로 따로 둡니다.

## 시간 수치

### 이미지: 스텝 시간과 장당 시간

MFLUX log에는 생성 steps의 시간이 따로 나옵니다. 그러나 사용자가 기다리는 시간에는 model을 load하고 file을 저장하는 시간도 들어갑니다. 그래서 결과는 `/usr/bin/time -l`의 `real`을 씁니다. 한 process에서 seed 세 개를 만들어 3으로 나누는 이유는 model을 load한 뒤 여러 장을 만들 때의 한 장 비용에 가깝기 때문입니다.

2026-12 사례의 네 model은 기본 steps가 4, 9, 16, 8로 다릅니다. 스텝 시간과 장당 시간은 따로 적고, 두 측정 방식으로 얻은 값을 서로 바로 비교하지 않습니다.

### 텍스트: prefill과 decode

- prefill: 입력을 읽는 단계입니다. `prompt_tokens_per_second`로 봅니다.
- decode: 답을 만드는 단계입니다. `generation_tokens_per_second`로 봅니다.
- 첫 token까지의 시간: `time_to_first_token`입니다. 사용자가 반응이라고 느끼는 구간입니다.

첫 요청은 warm-up이 포함되어 있어 평소 속도보다 느립니다. 그래서 model을 다시 올린 뒤의 첫 요청은 버립니다.

## 대표값과 seed

- 중앙값: 평균은 한두 번의 큰 편차에 끌려갑니다. 중앙값은 그렇지 않아 대표값으로 씁니다.
- 고정 seed: 같은 seed는 같은 이미지를 만듭니다. seed를 고정해야 차이가 model 때문인지 seed 때문인지 가릴 수 있습니다.
- seed 여러 개, prompt 여러 유형: 한 prompt의 우연한 결과를 대표값으로 쓰지 않기 위해서입니다.
- 순차 실행: 두 model을 동시에 띄우면 통합 memory와 GPU를 나눠 씁니다. 그러면 어느 쪽 수치도 한 model 것이라고 말할 수 없습니다.

## memory 지표

`/usr/bin/time -l`은 memory를 `maximum resident set size`와 `peak memory footprint` 두 가지로 냅니다. `man time`에는 두 값의 뜻이 적혀 있지 않고, 두 값은 크게 다릅니다. 2026-12 사례의 FLUX.2 Klein 4B는 `peak memory footprint` 최댓값이 6.93 GiB, `maximum resident set size` 최댓값은 4.12 GiB였습니다. 그래서 어느 지표를 썼는지 결과에 함께 적고, 이미지 벤치마크는 `peak memory footprint`로 통일했습니다.

텍스트 model은 process 단위로 재지 않습니다. model이 omlx 안에 올라온 채로 여러 요청을 처리하므로 `/health`의 `current_model_memory`를 적습니다.
