# HTTP API 규약

## 목차

- [공통](#공통)
- [Model 목록](#model-목록)
- [GET /v1/models](#get-v1models)
- [POST /v1/chat/completions](#post-v1chatcompletions)
- [POST /v1/audio/speech](#post-v1audiospeech)
- [POST /v1/audio/transcriptions](#post-v1audiotranscriptions)
- [POST /v1/images/generations](#post-v1imagesgenerations)
- [GET /health/liveliness](#get-healthliveliness)
- [상태 code 요약](#상태-code-요약)

LLM 프록시를 HTTP로 호출할 때 쓰는 주소, 요청 field, 응답 형식, 상태 code입니다. 값은 2026-12-22에 eve에서 tailnet 주소로 직접 요청해 확인했습니다. 기준 버전은 LiteLLM 1.98.0, omlx 0.8.6rc1, `image-server/image_server.py`입니다. 요청을 처음 보내는 절차는 [첫 요청 보내기](../tutorials/first-request.md)에 있습니다.

## 공통

### 주소

| 진입 주소 | 받는 요청 | 거치는 곳 |
| :--- | :--- | :--- |
| `http://axiom.bun-bull.ts.net:4000` | 이 문서의 모든 endpoint | tailscale serve, LiteLLM |
| `http://ai.bun-bull.ts.net` | `POST /v1/chat/completions`, `GET /v1/models` | Aperture, tailscale serve, LiteLLM |

- 두 주소 모두 tailnet에 연결된 기기에서만 닿습니다.
- Aperture 주소로 음성·이미지 endpoint를 부르면 405 `Method Not Allowed`가 돌아옵니다.
- Aperture 주소로 `POST /v1/responses`를 부르면 404가 돌아옵니다. Aperture는 `openai_chat`만 켰습니다.

### 인증

tailnet에서 Aperture 또는 LiteLLM을 호출할 때 oMLX 토큰은 필요 없습니다. 운영 LiteLLM은 oMLX에 Bearer 토큰을 자동으로 보냅니다. oMLX 추론 API를 직접 호출할 때는 `Authorization: Bearer <token>` 헤더가 필요합니다.

### 요청 형식

- JSON을 받는 endpoint는 `Content-Type: application/json`입니다.
- `POST /v1/audio/transcriptions`만 `Content-Type: multipart/form-data`입니다.

### 오류 응답

```json
{"error": {"message": "...", "type": "...", "param": "...", "code": "..."}}
```

- `message`는 사람이 읽는 글입니다.
- `type`, `param`, `code` 값과 유무는 오류마다 다릅니다. 있는 경우도 `"None"`처럼 문자열이 올 수 있습니다.
- Aperture의 405는 JSON이 아니고 `Method Not Allowed` 글입니다.

### 걸리는 시간

2026-12-22 실측이고 요청마다 한두 번 잰 값입니다.

| 요청 | 시간 |
| :--- | :--- |
| chat, 답 23 token | 1.6초 |
| TTS, 짧은 문장 | 0.6~1.0초 |
| STT, 0.7초 음성 | 0.2~0.6초 |
| 이미지 512×512, FLUX.2 | 11~13초 |
| 이미지 1024×1024, FLUX.2 | 60초 |

- 2026-12-20 실측에서는 1024×1024가 FLUX.2 24초, MOSS 84초였습니다.
- LiteLLM은 이미지 요청에 600초까지 기다립니다.

## Model 목록

| `model` 값 | 쓰는 endpoint | 실제 model | 돌아가는 곳 | 비고 |
| :--- | :--- | :--- | :--- | :--- |
| `qwen4-35b-a3b` | chat | `Qwen4-35B-A3B-Uncensored-MLX-oQ4e` | omlx | 4-bit |
| `qwen3-asr-1.7b` | STT | `Qwen3-ASR-1.7B-8bit` | omlx | `mlx-community/`의 8bit model |
| `qwen3-tts-1.7b` | TTS | `Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit` | omlx | `mlx-community/`의 8bit model |
| `flux2-klein-4b` | 이미지 | `mflux-generate-flux2` | image server | FLUX.2 Klein 4B. 기본 이미지 model. MFLUX 0.25.0 |
| `moss-image-nsfw` | 이미지 | `mflux-generate-moss-image` | image server | MOSS-Image SFT + NSFW LoRA. MFLUX 0.25.0 |

## GET /v1/models

```bash
curl -s http://axiom.bun-bull.ts.net:4000/v1/models
```

응답은 200이고 `data`에 [Model 목록](#model-목록)의 다섯 model이 듩니다. Aperture 주소로 부르면 `qwen4-35b-a3b` 하나만 돌아옵니다. 아래는 첫 entry만 적었습니다.

```json
{"object":"list","data":[{"id":"qwen4-35b-a3b","object":"model","created":1677610602,"owned_by":"openai"}]}
```

## POST /v1/chat/completions

### 요청

| Field | 필수 | 값 | 비고 |
| :--- | :--- | :--- | :--- |
| `model` | 필수 | `"qwen4-35b-a3b"` | |
| `messages` | 필수 | OpenAI `messages` 배열 | `role`는 `system`, `user`, `assistant`, `tool` |
| `max_tokens` | 선택 | 정수 | 답이 이 길이에 닿으면 `finish_reason`이 `length` |
| `temperature` | 선택 | 숫자 | |
| `stream` | 선택 | `true`, `false` | 기본값은 `false`입니다 |
| `stream_options` | 선택 | `{"include_usage": true}` | `stream`이 `true`일 때 `usage` chunk를 추가합니다 |
| `tools` | 선택 | OpenAI 형식 | 응답은 [tool 호출](#tool-호출) |
| `chat_template_kwargs` | 선택 | `{"enable_thinking": false}` | 생각을 끕니다. 기본값은 켜짐입니다 |
| `reasoning_effort` | 없음 | 보내지 않습니다 | 400 |

```bash
curl -s http://axiom.bun-bull.ts.net:4000/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"qwen4-35b-a3b","messages":[{"role":"user","content":"안녕하세요"}],"chat_template_kwargs":{"enable_thinking":false}}'
```

Aperture 주소로도 같은 요청이 됩니다.

### 응답

200이고 JSON입니다. 주요 field만 적었습니다.

```json
{
  "id": "chatcmpl-25fce56c",
  "object": "chat.completion",
  "created": 1797873987,
  "model": "qwen4-35b-a3b",
  "choices": [
    {
      "index": 0,
      "finish_reason": "stop",
      "message": {
        "role": "assistant",
        "content": "안녕하세요, 저는 질문을 받고 답변을 생성하는 대화형 AI 어시스턴트입니다!",
        "provider_specific_fields": {"refusal": null}
      }
    }
  ],
  "usage": {
    "prompt_tokens": 31,
    "completion_tokens": 23,
    "total_tokens": 54,
    "completion_tokens_details": {"reasoning_tokens": 0},
    "prompt_tokens_details": {"cached_tokens": 26}
  }
}
```

| Field | 내용 |
| :--- | :--- |
| `choices[0].message.content` | 답. 생각을 끄지 않고 `max_tokens`가 짧으면 비어 있을 수 있습니다 |
| `choices[0].message.reasoning_content` | 생각 글. 생각이 켜져 있을 때만 있습니다 |
| `choices[0].message.tool_calls` | tool 호출. `finish_reason`이 `tool_calls`일 때만 있습니다 |
| `choices[0].finish_reason` | `stop`, `length`, `tool_calls` |
| `usage` | `prompt_tokens`, `completion_tokens`, `total_tokens`와 omlx가 내는 시간·속도 값 (`time_to_first_token`, `total_time`, `generation_tokens_per_second` 등) |

### stream 응답

`stream`을 `true`로 보내면 `Content-Type`이 `text/event-stream; charset=utf-8`입니다. `data: {...}` 한 줄 뒤에 빈 줄이 오고 마지막은 `data: [DONE]`입니다. Aperture 주소도 같은 형식입니다. 아래는 생각을 끈 예이고 chunk를 줄였습니다.

```text
data: {"id":"chatcmpl-620257c3","object":"chat.completion.chunk","created":1797874100,"model":"qwen4-35b-a3b","choices":[{"index":0,"delta":{"role":"assistant","content":""}}]}

data: {"id":"chatcmpl-620257c3","object":"chat.completion.chunk","created":1797874100,"model":"qwen4-35b-a3b","choices":[{"index":0,"delta":{"content":"안녕하세요!"}}]}

data: {"id":"chatcmpl-620257c3","object":"chat.completion.chunk","created":1797874100,"model":"qwen4-35b-a3b","choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}

data: [DONE]
```

- 생각이 켜져 있으면 `content` chunk 앞에 `delta.reasoning_content` chunk가 옵니다.
- `stream_options`에 `{"include_usage": true}`를 보내면 `[DONE]` 앞에 `usage`가 든 chunk가 하나 더 옵니다. 그 chunk의 `delta`는 `{}`이고 `usage`에는 `completion_tokens`, `prompt_tokens`, `total_tokens`가 듭니다.

### tool 호출

`tools`를 보내면 응답이 아래처럼 옵니다. `choices`만 적었고 생각은 끈 상태입니다.

```json
{
  "choices": [
    {
      "finish_reason": "tool_calls",
      "message": {
        "role": "assistant",
        "content": null,
        "tool_calls": [
          {
            "id": "call_a98c9d2b",
            "type": "function",
            "function": {"name": "get_weather", "arguments": "{\"city\": \"서울\"}"}
          }
        ]
      }
    }
  ]
}
```

- `arguments`는 JSON 문자열입니다.
- `messages`에 이 `message`를 넣고 `{"role":"tool","tool_call_id":"<id>","content":"<결과>"}`를 이어서 보내면 그 결과로 답합니다. 확인할 때는 `tools`도 같이 보냈고 `finish_reason`은 `stop`이었습니다.

### 오류

| 상태 | 조건 | `message` |
| :--- | :--- | :--- |
| 400 | `model`이 없거나 등록되지 않은 값 | `/chat/completions: Invalid model name passed in model=...` |
| 400 | `reasoning_effort`를 보냄 | `litellm.UnsupportedParamsError: openai does not support parameters: ['reasoning_effort']...` |
| 400 | JSON이 깨짐 | `Invalid JSON payload: unexpected character: ...` |

## POST /v1/audio/speech

### 요청

| Field | 필수 | 값 | 비고 |
| :--- | :--- | :--- | :--- |
| `model` | 필수 | `"qwen3-tts-1.7b"` | |
| `input` | 필수 | 읽을 글 | |
| `voice` | 필수 | 아래 voice 중 하나 | 없거나 목록에 없는 이름이면 500 |
| `response_format` | 선택 | `wav`, `mp3`, `pcm`, `flac` | 기본값은 `wav`입니다. 다른 값은 500 |

voice는 `aiden`, `dylan`, `eric`, `ono_anna`, `ryan`, `serena`, `sohee`, `uncle_fu`, `vivian`입니다. 대소문자는 구분하지 않습니다. `sohee`, `Sohee`, `SOHEE` 모두 200이었습니다.

```bash
curl -s http://axiom.bun-bull.ts.net:4000/v1/audio/speech \
  -H 'Content-Type: application/json' \
  -d '{"model":"qwen3-tts-1.7b","input":"안녕하세요","voice":"Sohee","response_format":"wav"}' \
  -o hello.wav
```

### 응답

200이고 body는 음성 bytes입니다.

| `response_format` | 응답 body |
| :--- | :--- |
| 생략 또는 `wav` | WAV, PCM 16bit, mono, 24kHz |
| `mp3` | MP3, 64kbps, 24kHz, mono |
| `pcm` | raw PCM. 상세는 확인하지 않았습니다 |
| `flac` | FLAC, 16bit, mono, 24kHz |

- 응답 `Content-Type`은 `response_format`과 관계없이 `audio/mpeg`입니다. 형식은 요청의 `response_format`으로 판단합니다.
- `speed`는 효과를 확인하지 못했습니다. 1.5를 보냈을 때 200이었고 길이는 1.04초로 기본값(0.72초)과 달랐습니다.

### 오류

| 상태 | 조건 | `message` |
| :--- | :--- | :--- |
| 500 | `voice`가 없거나 목록에 없는 이름 | `Internal server error` (`"type":"internal_server_error"`) |
| 500 | `response_format`이 네 가지 밖의 값 | 같음 |

## POST /v1/audio/transcriptions

### 요청

`Content-Type: multipart/form-data`입니다.

| Part | 필수 | 값 | 비고 |
| :--- | :--- | :--- | :--- |
| `file` | 필수 | 음성 file | WAV, MP3, FLAC을 확인했습니다 |
| `model` | 필수 | `"qwen3-asr-1.7b"` | |
| `language` | 선택 | 언어 code | `ko`를 보내면 응답 `language`가 `korean`으로 돌아옵니다 |
| `response_format` | 없음 | 보내지 않습니다 | `text`, `srt`를 보내도 JSON이 돌아오고 `text` 안에 JSON 글자열이 듭니다 |
| `word_timestamps` | 없음 | 보내지 않습니다 | `true`를 보내도 `words`는 `null`입니다 |

```bash
curl -s http://axiom.bun-bull.ts.net:4000/v1/audio/transcriptions \
  -F 'model=qwen3-asr-1.7b' -F 'file=@hello.wav'
```

MP3와 FLAC은 `filename`을 `tts.mp3`, `tts.flac`로 붙여 보냈습니다.

### 응답

200이고 JSON입니다.

```json
{
  "text": "안녕하세요.",
  "language": "Korean",
  "duration": 0.72,
  "usage": null,
  "words": null,
  "segments": [
    {
      "id": null,
      "seek": null,
      "start": 0.0,
      "end": 0.72,
      "text": "안녕하세요.",
      "tokens": null,
      "temperature": null,
      "avg_logprob": null,
      "compression_ratio": null,
      "no_speech_prob": null,
      "language": "Korean"
    }
  ]
}
```

| Field | 내용 |
| :--- | :--- |
| `text` | 받아 적은 글 |
| `language` | 판단한 언어 이름. `language`를 보내면 `korean`, 보내지 않으면 `Korean`이었습니다 |
| `duration` | 음성 길이 (초) |
| `segments` | `start`, `end`는 초 |
| `usage`, `words` | `null` |

### 오류

| 상태 | 조건 | `message` |
| :--- | :--- | :--- |
| 400 | `model`이 없거나 등록되지 않은 값 | `{'error': '/audio/transcriptions: Invalid model name passed in model=None. ...'}` |

## POST /v1/images/generations

### 요청

| Field | 필수 | 값 | 비고 |
| :--- | :--- | :--- | :--- |
| `model` | 필수 | `"flux2-klein-4b"`, `"moss-image-nsfw"` | |
| `prompt` | 필수 | 1~4000자 글 | |
| `size` | 선택 | `"auto"`, `"WxH"` | `auto`와 생략은 1024×1024. 각 변은 512 이상 1536 이하인 16의 배수, 총 pixel은 1,572,864 이하 |
| `seed` | 선택 | 0 이상 4294967295 이하의 정수 | 생략하면 임의 값 |
| `n` | 선택 | `1` | 다른 값은 400 |
| `response_format`, `style` | 없음 | 보내지 않습니다 | 400 |
| `output_format` | 없음 | 보내지 않습니다 | image server가 `png`만 받습니다 |

같은 `model`, `prompt`, `size`, `seed`로 보내면 같은 그림이 돌아옵니다. FLUX.2 512×512에서 두 번 보내 SHA-256이 같았습니다.

```bash
curl -s http://axiom.bun-bull.ts.net:4000/v1/images/generations \
  -H 'Content-Type: application/json' \
  -d '{"model":"flux2-klein-4b","prompt":"책상 위 빨간 사과","size":"1024x1024","seed":7}' \
  | jq -r '.data[0].b64_json' | base64 -d > apple.png
```

### 응답

200이고 JSON입니다. `b64_json`은 줄였습니다.

```json
{
  "created": 1797874020,
  "background": null,
  "output_format": null,
  "quality": null,
  "size": null,
  "usage": {
    "total_tokens": 0,
    "input_tokens": 0,
    "input_tokens_details": {"image_tokens": 0, "text_tokens": 0},
    "output_tokens": 0
  },
  "data": [
    {
      "b64_json": "iVBORw0KGgo...",
      "revised_prompt": null,
      "url": null
    }
  ]
}
```

- `data`는 한 요청에 한 개입니다.
- `data[0].b64_json`은 PNG의 base64입니다.
- `url`, `revised_prompt`, `size` 등은 `null`입니다.

### 한도

- 한 번에 한 장을 만듭니다. 기다리는 요청은 2개까지이고 세 번째부터는 503입니다.
- 기다림이 200초를 넘으면 503, MFLUX가 240초를 넘으면 504입니다.
- image server가 실패하면 LiteLLM은 재시도합니다. 실패한 요청은 최대 3번 실행됩니다 (2026-12-20 실측).

### 오류

LiteLLM 경로로 확인한 오류입니다.

| 상태 | 조건 | `message` |
| :--- | :--- | :--- |
| 400 | `model`이 없거나 등록되지 않은 값 | `400: {'error': '/image/generations: Invalid model name passed in model=...` |
| 400 | `response_format`을 보냄 | `litellm.UnsupportedParamsError: Setting `response_format` is not supported by openai, ...` |
| 400 | `size`가 규칙에 어긋남 | `... size must be auto or WxH where each side is a multiple of 16 from 512 to 1536 and the image is at most 1572864 pixels` |
| 400 | `seed`가 범위 밖 | `... seed must be an integer from 0 to 4294967295` |
| 400 | `n`이 1이 아님 | `... only n = 1 is supported` |

image server가 내는 오류입니다. `image-server/image_server.py` 기준이고 LiteLLM을 거친 꼴은 확인하지 않았습니다.

| 상태 | 조건 | `message` |
| :--- | :--- | :--- |
| 400 | body가 64KB를 넘거나 JSON object가 아님 | `Invalid request body` |
| 500 | MFLUX가 실패함 | `Image generation failed (exit code N)` |
| 503 | 실행 중이고 기다리는 요청이 2개임 | `Image server is busy` |
| 503 | 200초를 기다려도 시작하지 못함 | `Image server is busy` |
| 504 | MFLUX가 240초를 넘김 | `Image generation timed out` |

## GET /health/liveliness

```bash
curl -s http://axiom.bun-bull.ts.net:4000/health/liveliness
```

응답은 200이고 body는 `"I'm alive!"`입니다. LiteLLM process가 살아 있다는 뜻이고 omlx가 내려가 있어도 200입니다.

## 상태 code 요약

| 상태 | 뜻 |
| :--- | :--- |
| 200 | 성공 |
| 400 | 요청이 잘못됨 (`model`, field 값, 깨진 JSON) |
| 404 | Aperture에 `POST /v1/responses`를 보냄 |
| 405 | Aperture에 음성·이미지 endpoint를 보냄 |
| 500 | TTS의 `voice`·`response_format` 오류, image server 내부 오류 |
| 503 | image server가 busy |
| 504 | 이미지 생성 시간 초과 |
