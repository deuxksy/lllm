# 이미지 모델 벤치마크 실행

- [흐름](#흐름)
- [환경 고정](#환경-고정)
- [prompt와 seed 준비](#prompt와-seed-준비)
- [실행](#실행)
- [수치 계산](#수치-계산)
- [품질 채점](#품질-채점)
- [결과 기록](#결과-기록)

axiom에서 MFLUX로 이미지 모델을 차례로 돌리고, 시간·memory·품질을 나중에 다시 만들 수 있는 형태로 기록합니다. 이 절차로 실행한 사례는 [이미지 모델 벤치마크 2026-12](../reference/image-2026-12/README.md)입니다.

## 흐름

```mermaid
graph LR
  A[1. 환경 고정] --> B[2. prompt 와 seed 준비]
  B --> C[3. 순차 실행]
  C --> D[4. 수치 계산]
  D --> E[5. 품질 채점]
  E --> F[6. 결과 기록]
```

## 환경 고정

1. MFLUX를 설치할 때 version을 고정합니다. Python 3.11 이상이 필요합니다.

   ```bash
   uv tool install mflux==0.25.0
   mflux-generate-flux2 --help
   ```

2. 비교할 model의 실행 조건을 먼저 적어둡니다. 예시 값은 사례의 [재현 환경](../reference/image-2026-12/README.md#재현-환경)에 있습니다.

   | 항목 | 적을 값 |
   | :--- | :--- |
   | 실행 host | chip과 통합 memory 용량 |
   | MFLUX version | 설치한 version |
   | checkpoint와 양자화 | checkpoint 이름과 `-q` 값 |
   | 이미지 크기 | 가로와 세로 |
   | 생성 steps | model의 기본 steps |
   | compute precision | `--compute-precision` 값 |
   | MLX cache 한도 | `--mlx-cache-limit-gb` 값 |

3. `-q`를 직접 씁니다. 생략하면 MFLUX가 Mac memory 용량으로 양자화 수준을 고르고, 64 GB부터는 bf16이 됩니다. Apple M1 계열은 `--compute-precision float16`을 켭니다.

4. model별 명령과 `--model` 값은 [run.sh](../reference/image-2026-12/run.sh)을 참고합니다.

## prompt와 seed 준비

- 모든 model에 같은 prompt file을 씁니다. 한 줄에 prompt 하나입니다.
- seed는 고정된 몇 개를 정하고 모든 model에 같은 목록을 씁니다. `--auto-seeds`는 무작위 seed라 결과를 되풀이할 수 없습니다.
- prompt마다 이미지에서 확인할 항목을 채점 기준에 적어둡니다. 확인 항목이 없으면 품질 점수를 매길 수 없습니다.

## 실행

1. 산출물 folder를 만듭니다. 이름은 `docs/benchmark/outputs/<종류>-<YYYY-MM>/<model>`로 짓습니다. `docs/benchmark/outputs/`는 `.gitignore`에 있어 git에 들어가지 않습니다.

2. model마다 한 장을 먼저 만들어 정상 동작과 대략적인 시간을 확인합니다.

3. model을 한 번에 하나씩 실행합니다. prompt 하나의 seed를 한 process에서 함께 만들고, `/usr/bin/time -l`로 시간과 memory를 log에 남깁니다. 아래는 FLUX.2 Klein 4B의 첫 번째 prompt입니다.

   ```bash
   out=docs/benchmark/outputs/image-2026-12/flux2-klein-4b
   mkdir -p "$out"
   {
     sysctl vm.swapusage
     /usr/bin/time -l mflux-generate-flux2 \
       --model flux2-klein-4b --width 1024 --height 1024 --steps 4 \
       --seed 42 101 202 --prompt "<prompt>" --output "$out/p1.png" \
       -q 4 --mlx-cache-limit-gb 2 --compute-precision float16
     echo $? > "$out/p1.status"
     sysctl vm.swapusage
   } > "$out/p1.log" 2>&1
   ```

4. 남은 prompt와 model에 같은 형식으로 반복합니다. prompt마다 `p1`을 `p2`, `p3`으로 바꿉니다. `.status`가 `0`인 prompt는 다시 실행하지 않습니다. 여러 model을 동시에 띄우지 않습니다.

MFLUX는 seed마다 `<output 이름>_seed_<seed>.png`를 만듭니다. `--output`이 `p1.png`이면 `p1_seed_42.png`입니다.

## 수치 계산

log의 `real`은 한 process가 걸린 시간입니다. 장당 시간은 `real`을 그 process에서 만든 seed 수로 나눈 값이고, prompt들의 중앙값을 대표값으로 씁니다. peak memory는 `peak memory footprint` 줄의 최댓값입니다. 아래 script는 산출물 folder에서 성공한 이미지 수와 두 수치를 CSV로 만듭니다.

```bash
python3 -I - docs/benchmark/outputs/image-2026-12 <<'EOF'
import os, re, statistics, sys

root = sys.argv[1]
print("model,images,median_seconds_per_image,peak_GiB")
for model in sorted(d for d in os.listdir(root) if os.path.isdir(os.path.join(root, d))):
    folder = os.path.join(root, model)
    seconds, peaks, images = [], [], 0
    for name in sorted(os.listdir(folder)):
        if not name.endswith(".log"):
            continue
        prefix = name[:-4]
        log = open(os.path.join(folder, name), errors="replace").read()
        real = re.search(r"([\d.]+) real", log)
        status = open(os.path.join(folder, prefix + ".status")).read().strip()
        seeds = [f for f in os.listdir(folder) if f.startswith(prefix + "_seed_") and f.endswith(".png")]
        if status != "0" or not real or not seeds:
            continue
        seconds.append(float(real.group(1)) / len(seeds))
        peaks.append(int(re.search(r"(\d+)\s+peak memory footprint", log).group(1)) / 2**30)
        images += len(seeds)
    if seconds:
        print(f"{model},{images},{statistics.median(seconds):.2f},{max(peaks):.2f}")
EOF
```

## 품질 채점

1. 생성된 이미지를 채점 기준의 확인 항목으로 채점합니다. 점수 계산 규칙은 [이미지 모델 채점 기준](../reference/image-2026-12/rubric.md)을 따릅니다.
2. blind 선호를 뽑기 전에 같은 prompt·seed의 이미지를 model명이 보이지 않게 A–D로 이름을 바꿔 복사하고, A–D와 model의 대응을 `blind-key.csv`에 적어둡니다. 평가자는 model명이 보이는 folder를 열지 않습니다.
3. 평가자가 묶음마다 한 장을 고릅니다. model별 득표율을 계산하고, 채점이 끝난 뒤 `blind-key.csv`로 model명을 확인합니다.
4. 점수는 `ratings-template.csv` 양식에 채웁니다.

2026-12 사례는 이 단계를 아직 실행하지 않았습니다. 점수가 비어 있고 blind용 복사본과 `blind-key.csv`도 없습니다.

## 결과 기록

1. `docs/benchmark/reference/<종류>-<YYYY-MM>/`를 만들고 아래를 둡니다.
   - 결과 문서(`README.md`): model별 table, 측정 방식, 실행 환경
   - `performance.csv`: 수치 계산 결과
   - prompt file, 채점 양식, 채점 기준, 실행 script
2. 산출물은 `outputs/`에 둔 채로 git에 넣지 않습니다.
3. [벤치마크 index](../README.md)에 결과 문서를 연결합니다.
