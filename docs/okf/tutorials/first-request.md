# 첫 요청 보내기

- [준비물](#준비물)
- [1단계: model 목록 보기](#1단계-model-목록-보기)
- [2단계: 채팅 요청](#2단계-채팅-요청)
- [3단계: 음성 왕복](#3단계-음성-왕복)
- [끝나고 나서](#끝나고-나서)

LLM 프록시에 처음 요청을 보내는 과정을 따라 합니다. 끝나면 model 목록을 확인하고, 채팅 답변을 받고, 글을 읽어 준 음성을 다시 글로 받아봅니다. 세 단계 모두 합쳐 5분 안에 끝납니다.

## 준비물

- tailnet에 연결된 컴퓨터. 프록시는 `http://axiom.bun-bull.ts.net:4000`에서 요청을 기다립니다. tailnet 밖에서는 닿지 않습니다.
- `curl`. JSON을 보기 좋게 출력하려면 `jq`도 있습니다.

API key는 필요 없습니다. 접근은 tailnet identity로 제한합니다.

## 1단계: model 목록 보기

어떤 model이 있는지 먼저 봅니다.

```bash
curl -s http://axiom.bun-bull.ts.net:4000/v1/models | jq -r '.data[].id'
```

아래 세 줄이 나오면 경로가 살아 있는 것입니다.

```text
qwen4-35b-a3b
qwen3-asr-1.7b
qwen3-tts-1.7b
```

채팅은 `qwen4-35b-a3b`, 받아쓰기는 `qwen3-asr-1.7b`, 읽어주기는 `qwen3-tts-1.7b`가 맡습니다.

## 2단계: 채팅 요청

`/v1/chat/completions`에 OpenAI 형식으로 요청을 보냅니다. `model`에는 1단계에서 본 이름을 넣습니다.

```bash
curl -s http://axiom.bun-bull.ts.net:4000/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"qwen4-35b-a3b","messages":[{"role":"user","content":"tailnet이 무엇인지 한 문장으로 설명해 줘"}]}' \
  | jq -r '.choices[0].message.content'
```

답 한 문장이 출력됩니다. 내용은 그때마다 달라집니다.

이 model은 답하기 전에 생각을 먼저 정리합니다. 생각은 `reasoning_content`에, 답은 `content`에 들어갑니다. 생각을 끄려면 요청에 `"chat_template_kwargs": {"enable_thinking": false}`를 넣습니다.

```bash
curl -s http://axiom.bun-bull.ts.net:4000/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"qwen4-35b-a3b","messages":[{"role":"user","content":"tailnet이 무엇인지 한 문장으로 설명해 줘"}],"chat_template_kwargs":{"enable_thinking":false}}' \
  | jq -r '.choices[0].message.content'
```

## 3단계: 음성 왕복

글을 읽어 주는 `/v1/audio/speech`와 음성을 글로 받아 적는 `/v1/audio/transcriptions`를 차례로 씁니다. 읽어 달라고 한 글이 돌아오면 성공입니다.

```bash
curl -s --fail-with-body http://axiom.bun-bull.ts.net:4000/v1/audio/speech \
  -H 'Content-Type: application/json' \
  -d '{"model":"qwen3-tts-1.7b","input":"안녕하세요","voice":"Sohee","response_format":"wav"}' \
  -o hello.wav

curl -s --fail-with-body http://axiom.bun-bull.ts.net:4000/v1/audio/transcriptions \
  -F 'model=qwen3-asr-1.7b' -F 'file=@hello.wav'
```

첫 명령은 현재 folder에 `hello.wav`를 만듭니다. 두 번째 명령은 그 file을 보내고 아래처럼 돌려줍니다. 여기에는 일부 field만 적었습니다.

```json
{"text":"안녕하세요.","language":"Korean"}
```

음성은 Tailscale Aperture 주소로는 받지 못합니다. 음성은 이 문서처럼 LiteLLM 주소로 호출합니다.

## 끝나고 나서

- 채팅을 Aperture로 연결하는 방법은 `README.md`의 [API 사용 및 연동](../../../README.md#-api-사용-및-연동)에 있습니다.
- Model 목록과 요청 경로는 `README.md`의 [모델 목록](../../../README.md#-모델-목록)과 [라우팅 & 보안 개념](../../../README.md#-라우팅--보안-개념)에 있습니다.
- Model 속도와 정확도를 직접 재려면 [텍스트 모델 벤치마크 실행](../how-to/text-models.md)을 따라 합니다.
- 프록시를 직접 띄워야 한다면 `README.md`의 [배포 (Quick Start)](../../../README.md#-배포-quick-start)를 봅니다.
