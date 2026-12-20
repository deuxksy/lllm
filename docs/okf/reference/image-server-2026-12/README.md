# 이미지 server 비교: stable-diffusion.cpp와 MFLUX

- [결과](#결과)
- [측정 방법](#측정-방법)
- [확인한 사실](#확인한-사실)
- [MFLUX 단일 장 확인](#mflux-단일-장-확인)
- [재현 환경](#재현-환경)

axiom의 Apple M1 Max(64 GiB)에서 stable-diffusion.cpp의 `sd-server`로 이미지 model 세 종을 돌리고, 같은 host에서 MFLUX 0.25.0로 잰 값과 비교했다. Model은 FLUX.2 Klein 4B, Z-Image Turbo, MOSS-Image SFT에 NSFW LoRA를 얹은 것이다. MFLUX 값은 [이미지 모델 벤치마크 2026-12](../image-2026-12/README.md)와 [NSFW 이미지 모델 벤치마크 2026-12](../image-2026-12-nsfw/README.md)에서 가져왔고 비교 때에는 다시 재지 않았다. 같은 날 MFLUX로 한 장씩 다시 잰 결과는 [MFLUX 단일 장 확인](#mflux-단일-장-확인)에 있다. 측정 날짜는 2026-12-20이다.

## 결과

| Model | sd.cpp 첫 요청 | sd.cpp 그 뒤 | MFLUX | sd.cpp가 느린 비율 |
| :--- | :--- | :--- | :--- | :--- |
| FLUX.2 Klein 4B | 37.0초 | 31.3초 | 21.65초 | 1.45배 |
| Z-Image Turbo | 95.3초 | 87.5초 | 66.90초 | 1.31배 |
| MOSS-Image SFT + NSFW LoRA | 99.9초 | 94.3초 | 84~87초 | 1.09~1.12배 |

sd.cpp의 첫 요청은 model load를 포함하고, 그 뒤는 두 번째와 세 번째 요청의 중앙값이다. MFLUX는 한 process에서 세 장을 만든 wall time을 3으로 나눈 값이라 model load가 한 번 들어 있다.

| Model | sd.cpp peak memory | MFLUX peak memory | sd.cpp sampling | sd.cpp VAE decode |
| :--- | :--- | :--- | :--- | :--- |
| FLUX.2 Klein 4B | 5.44 GiB | 6.93 GiB | 4단계, 24.1초 | 7.0초 |
| Z-Image Turbo | 6.63 GiB | 5.55 GiB | 9단계, 80.4초 | 6.9초 |
| MOSS-Image SFT + NSFW LoRA | 10.77 GiB | 11.74 GiB | 8단계, 87.1초 | 7.0초 |

omlx chat 응답(`max_tokens: 1`)은 image 생성 중에 느려졌다.

| Model | 평소 | sd.cpp image 생성 중 |
| :--- | :--- | :--- |
| FLUX.2 Klein 4B | 0.11~0.22초 | 0.22~0.97초 |
| Z-Image Turbo | 0.12~0.13초 | 0.77~0.90초 |
| MOSS-Image SFT + NSFW LoRA | 0.11~0.22초 | 0.44~0.59초 |

MFLUX로 MOSS-Image와 Qwen-Image를 돌린 NSFW 벤치마크에서는 평소 0.25~0.28초, 생성 중 0.57~0.63초였다. 수치는 [performance.csv](performance.csv)에 있다.

## 측정 방법

- `sd-server`를 model마다 하나씩 `127.0.0.1`에 띄우고 같은 prompt로 세 번 요청했다. Model은 첫 요청 때 load된다.
- 시간은 curl의 `time_total`이다.
- Memory는 server process를 `/usr/bin/time -l`로 감싸서 종료할 때 나온 `peak memory footprint`다. MFLUX 벤치마크와 같은 지표이다.
- omlx chat 응답은 image 생성 중에 세 번 보낸 `time_total`이다. omlx는 chat·STT·TTS model을 올린 채로 함께 돌았다.
- Prompt는 벤치마크 2차의 제품 사진 prompt다([prompt.txt](prompt.txt)). MOSS는 LoRA trigger인 `moss_xvstyle, `을 앞에 붙였다([prompt-moss.txt](prompt-moss.txt)). MOSS의 NSFW LoRA는 0.8, 8단계 LoRA는 1.0으로 얹고 8단계로 돌려 NSFW 벤치마크와 조건을 맞췄다.
- FLUX.2와 Z-Image는 `POST /v1/images/generations`로 보냈다. MOSS는 이 경로로 LoRA가 되지 않아 `POST /sdapi/v1/txt2img`로 보냈다.
- 한계. 같은 prompt를 반복해서 sd.cpp의 conditioning cache가 맞았고 prompt encoding이 1 ms 미만이었다. 첫 요청에서는 2.6~3.1초 걸렸으므로 prompt를 매번 바꾸면 장당 그만큼 더 걸린다.
- 한계. sd.cpp는 GGUF(diffusion model Q4_0, text encoder Q4_K_M)를 쓰고 MFLUX는 MFLUX Q4를 써서 같은 가중치의 비교가 아니다.
- FLUX.2는 두 번 측정했다. 앞선 측정에서는 첫 요청 34.4초, 그 뒤 31.3초와 31.1초였다. 표와 memory는 두 번째 측정 값이다.

## 확인한 사실

- **`POST /v1/images/generations`로는 LoRA를 쓸 수 없었다.** `prompt` 안의 `sd_cpp_extra_args`에 `lora`를 넣은 요청이 `file model read denied for 'moss-8steps-dmd-lora.safetensors'`와 함께 500으로 거절됐다. 같은 요청을 23번 보냈고 14번은 500, 9번은 200이었는데 조건을 특정하지 못했다. 200이 나온 요청에서 LoRA가 적용됐는지는 확인하지 못했다. `--model-dir`을 상대 경로로 주나 절대 경로로 주나 같은 오류가 났다.
- **원인.** OpenAI 형태 경로는 `lora[].path`를 LoRA folder 기준 full path로 바꾸지 않는다. `examples/server/routes_openai.cpp`의 67번 줄이 resolver 없이 `from_json_str`을 부르고, `examples/common/common.cpp`의 2008번 줄은 resolver가 없으면 이름을 그대로 쓴다. Release는 `master-1266-da36a8e`다.
- **`POST /sdapi/v1/txt2img`로는 LoRA가 됐다.** 같은 seed로 2단계 만든 이미지가 LoRA 없을 때와 LoRA 두 개를 넣었을 때 달랐다(22.2초, 28.9초). 이미지는 `moss-lora-check/`에 있다.
- **seed를 고정하면 같은 이미지가 나온다.** MOSS를 seed 42로 세 번 만들었고 세 file의 hash가 같았다.
- **한 process는 한 model이다.** `GET /v1/models`는 `sd-cpp-local` 하나만 돌려준다. Model을 바꾸려면 process를 따로 띄운다.
- **Server는 약 4초에 요청을 받는다.** Model은 첫 요청 때 load한다.
- **VAE decode가 장당 약 7초다.** 셋 다 1024×1024에서 6.66 GiB buffer를 썼다.

## MFLUX 단일 장 확인

MFLUX 0.25.0을 다시 설치하고 model cache를 기본 위치로 옮긴 뒤, 같은 host에서 요청마다 새 process로 한 장씩 다시 만들었다. 위 표의 MFLUX 값은 한 process에서 여러 장을 만들거나 load를 포함한 값이라 측정 방식이 다르다. 요청마다 MFLUX 명령을 실행하는 image server의 예상 시간으로는 이 값이 가깝다.

| Model | 조건 | 한 장 시간 (process 전체) | peak memory footprint |
| :--- | :--- | :--- | :--- |
| FLUX.2 Klein 4B | 4단계, 1024×1024, Q4 | 22.93~27.43초 | 5.20 GiB |
| Z-Image Turbo | 9단계, 1024×1024, Q4 | 77.23초 | 5.47 GiB |
| MOSS-Image SFT + NSFW LoRA | 8단계, 1024×1024, Q4, LoRA 두 개 | 82.89~83.10초 | 10.80 GiB |

- FLUX.2는 두 번 쟀다. 기본 실행이 27.43초, `HF_HUB_OFFLINE=1` 실행이 22.93초다.
- MOSS는 세 번 쟀다. 첫 실행은 LoRA 두 개를 내려받느라 192.79초가 걸려 표에서 뺐다. LoRA cache가 생긴 뒤 83.10초, `HF_HUB_OFFLINE=1`로 82.89초다.
- 시간은 `/usr/bin/time -l`의 `real`이고 memory는 같은 출력의 `peak memory footprint`다. Model load와 image 저장이 시간에 들어 있다.
- Model은 기본 cache에서 load했다. HF cache는 `~/.cache/huggingface/hub/`, LoRA cache는 `~/Library/Caches/mflux/loras/`이다.

```bash
B=~/.local/bin
P='Studio product photograph on a white tabletop. Exactly three objects: two red apples and one blue ceramic mug. All objects are fully visible, separated, with clean soft shadows.'

/usr/bin/time -l "$B/mflux-generate-flux2" --model flux2-klein-4b --width 1024 --height 1024 --steps 4 --seed 42 --prompt "$P" --output flux2.png -q 4 --mlx-cache-limit-gb 2 --compute-precision float16
/usr/bin/time -l "$B/mflux-generate-z-image-turbo" --model z-image-turbo --width 1024 --height 1024 --steps 9 --seed 42 --prompt "$P" --output zimage.png -q 4 --mlx-cache-limit-gb 2 --compute-precision float16
/usr/bin/time -l "$B/mflux-generate-moss-image" --model moss-image-sft -q 4 \
  --lora axiomofmind/Moss-image-nsfw-uncensored-lora:pytorch_lora_weights.safetensors 0.8 \
  --lora lodestones/MOSS-Image-SFT-8-steps-dmd:lora.safetensors 1.0 \
  --steps 8 --guidance 1 --prompt "moss_xvstyle, $P" --output moss.png --seed 42 --width 1024 --height 1024 --mlx-cache-limit-gb 2
```

명령 앞에 `HF_HUB_OFFLINE=1`을 붙이면 network 없이 cache만으로 돌아간다.

## 재현 환경

- 실행 host: axiom, Apple M1 Max, 통합 memory 64 GiB, macOS 27.2.1
- 실행기: stable-diffusion.cpp release `master-1266-da36a8e`(2026-12-19)의 `sd-master-da36a8e-bin-Darwin-macOS-26.7.3-arm64.zip`
- 저장 위치: 내장 disk의 `~/.local/share/stable-diffusion.cpp/`. 외장 SSD에서 내려받은 뒤 내장 disk로 옮겨 측정했다
- 이미지 크기: 1024×1024
- 양자화: diffusion model은 GGUF Q4_0, text encoder는 GGUF Q4_K_M
- Chat 측정 대상: omlx `http://127.0.0.1:18080`, model `Qwen4-35B-A3B-Uncensored-MLX-oQ4e`

File은 아래와 같다. 크기는 Hugging Face 기준이다.

| 구성 | Repository | File | 크기 |
| :--- | :--- | :--- | :--- |
| FLUX.2 Klein 4B | `leejet/FLUX.2-klein-4B-GGUF` | `flux-2-klein-4b-Q4_0.gguf` | 2.46 GB |
| Z-Image Turbo | `leejet/Z-Image-Turbo-GGUF` | `z_image_turbo-Q4_0.gguf` | 3.68 GB |
| MOSS-Image SFT | `leejet/MOSS-Image-SFT-GGUF` | `MOSS-Image-SFT-Q4_0.gguf` | 3.33 GB |
| Text encoder, FLUX.2 | `unsloth/Qwen3-4B-GGUF` | `Qwen3-4B-Q4_K_M.gguf` | 2.50 GB |
| Text encoder, Z-Image | `unsloth/Qwen3-4B-Instruct-2507-GGUF` | `Qwen3-4B-Instruct-2507-Q4_K_M.gguf` | 2.50 GB |
| Text encoder, MOSS | `unsloth/Qwen3.5-9B-GGUF` | `Qwen3.5-9B-Q4_K_M.gguf` | 5.68 GB |
| VAE, FLUX.2와 MOSS | `Comfy-Org/MOSS-Image` | `vae/flux2-vae.safetensors` | 0.34 GB |
| VAE, Z-Image | `Comfy-Org/z_image_turbo` | `split_files/vae/ae.safetensors` | 0.32 GB |
| Tokenizer, MOSS | `OpenMOSS-Team/MOSS-Image-Base` | `tokenizer/tokenizer.json` | 0.02 GB |
| NSFW LoRA | `axiomofmind/Moss-image-nsfw-uncensored-lora-GGUF` | `MOSS-Image-NSFW-Uncensored-LoRA-F16.gguf` | 74 MB |
| 8단계 LoRA | `lodestones/MOSS-Image-SFT-8-steps-dmd` | `lora.safetensors` | 1.19 GB |

내려받은 file은 `~/.local/share/stable-diffusion.cpp/` 아래에 두었다. 이름을 바꾼 것은 tokenizer와 8단계 LoRA 두 개다.

```text
bin/             sd-server, sd-cli, libstable-diffusion.dylib
models/diffusion_models/
models/text_encoders/
models/vae/
models/tokenizers/tokenizer_qwen3.5.json
models/loras/moss-nsfw-uncensored-F16.gguf
models/loras/moss-8steps-dmd-lora.safetensors
```

측정은 [measure.sh](measure.sh)로 한다. Model마다 아래 명령을 한 번씩 실행한다. FLUX.2와 Z-Image의 `--sampling-method euler`는 각 recipe의 기본값과 같다.

```bash
M=$HOME/.local/share/stable-diffusion.cpp/models

bash measure.sh flux2 18091 prompt.txt openai -- \
  --model-dir "$M" --diffusion-model "$M/diffusion_models/flux-2-klein-4b-Q4_0.gguf" \
  --llm "$M/text_encoders/Qwen3-4B-Q4_K_M.gguf" --vae "$M/vae/flux2-vae.safetensors" \
  --cfg-scale 1.0 --steps 4 --sampling-method euler

bash measure.sh zimage 18092 prompt.txt openai -- \
  --model-dir "$M" --diffusion-model "$M/diffusion_models/z_image_turbo-Q4_0.gguf" \
  --llm "$M/text_encoders/Qwen3-4B-Instruct-2507-Q4_K_M.gguf" --vae "$M/vae/ae.safetensors" \
  --cfg-scale 1.0 --steps 9 --sampling-method euler

SDAPI_EXTRA_JSON='{"steps":8,"cfg_scale":1.0,"lora":[{"path":"moss-nsfw-uncensored-F16.gguf","multiplier":0.8},{"path":"moss-8steps-dmd-lora.safetensors","multiplier":1.0}]}' \
  bash measure.sh moss 18093 prompt-moss.txt sdapi -- \
  --model-dir "$M" --diffusion-model "$M/diffusion_models/MOSS-Image-SFT-Q4_0.gguf" \
  --llm "$M/text_encoders/Qwen3.5-9B-Q4_K_M.gguf" --vae "$M/vae/flux2-vae.safetensors" \
  --tokenizer "$M/tokenizers/tokenizer_qwen3.5.json" --cfg-scale 1.0 --steps 8
```

산출물은 `../../outputs/image-server-2026-12/`에 있다. git에 넣지 않는다.

- `flux2-klein-4b/`, `z-image-turbo/`, `moss-nsfw-lora/`: 측정한 이미지 세 장씩
- `moss-lora-check/`: LoRA 적용을 확인한 이미지 두 장
- `raw/`: 실행 log, 측정 때 쓴 script, 원본 JSON
- `raw/mflux-verify/`: MFLUX로 한 장씩 다시 잰 실행 log

다시 잴 때 주의할 점은 아래와 같다.

- stdin으로 넘겨준 script 안에서 `sd-server`를 띄울 때는 `< /dev/null`을 붙인다. server가 stdin의 나머지 script를 읽어 버린다.
- `pgrep -f`는 `/usr/bin/time` wrapper도 같이 찾는다. Server process는 `lsof -t -iTCP:<port> -sTCP:LISTEN`으로 찾는다.
- 이번 측정에는 사람이 이미지를 채점하지 않았다. 시간과 memory만 비교한 기록이다.
