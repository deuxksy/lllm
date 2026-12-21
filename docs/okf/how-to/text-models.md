# 텍스트 모델 벤치마크 실행

- [흐름](#흐름)
- [경로 선택](#경로-선택)
- [채팅 속도 측정](#채팅-속도-측정)
- [memory 확인](#memory-확인)
- [음성 정확도 측정](#음성-정확도-측정)
- [답변 정확도 확인](#답변-정확도-확인)
- [결과 기록](#결과-기록)

omlx가 올린 채팅·STT·TTS model의 속도, memory, 정확도를 잽니다. 속도는 응답의 `usage`에서 읽고, 정확도는 정답과 원문으로 확인합니다. 지금까지 측정한 값은 [`.ai/RULES.md`](../../../.ai/RULES.md)의 [omlx 운용](../../../.ai/RULES.md#omlx-운용)과 [Gotchas](../../../.ai/RULES.md#gotchas)에 있습니다.

## 흐름

```mermaid
graph LR
  A[1. 경로 선택] --> B[2. warm-up 요청 버리기]
  B --> C[3. 속도와 memory 측정]
  C --> D[4. 정확도 확인]
  D --> E[5. 결과 기록]
```

## 경로 선택

| 목적 | 주소 | 실행 위치 |
| :--- | :--- | :--- |
| omlx만 재기 | `http://127.0.0.1:18080/v1` | axiom |
| client가 쓰는 경로로 재기 | `http://axiom.bun-bull.ts.net:4000/v1` | tailnet 안의 client |

1. 경로가 살아 있는지 확인합니다. `/health/liveliness`와 `/v1/models`는 omlx가 내려가 있어도 200을 돌려주므로 쓰지 않습니다.

   ```bash
   tests/chat-check.sh http://axiom.bun-bull.ts.net:4000 qwen4-35b-a3b
   ```

2. axiom에서 omlx의 model이 올라와 있는지 확인합니다. `loaded_count`가 0이면 다음 요청이 model load를 기다립니다.

   ```bash
   curl -s http://127.0.0.1:18080/health | jq -c '.engine_pool'
   ```

3. model을 다시 올린 뒤에는 요청 한 번을 먼저 보내고 결과를 버립니다. 첫 요청은 warm-up 때문에 느립니다.

`usage`의 시간·속도 field는 tailnet 경로에서 그대로 전달됩니다. Aperture(`ai.bun-bull.ts.net`)로는 전달되는지 확인하지 않았습니다.

## 채팅 속도 측정

1. 질문을 정합니다. 비교할 때는 질문과 `max_tokens`를 맞춥니다.
2. 요청을 보내고 `usage`만 뽑습니다.

   ```bash
   curl -s http://axiom.bun-bull.ts.net:4000/v1/chat/completions \
     -H 'Content-Type: application/json' \
     -d '{"model":"qwen4-35b-a3b","messages":[{"role":"user","content":"<질문>"}],"max_tokens":256}' \
     | jq '.usage | {prompt_tokens, completion_tokens, time_to_first_token, prompt_tokens_per_second, generation_tokens_per_second}'
   ```

   | field | 뜻 |
   | :--- | :--- |
   | `prompt_tokens` | 입력 token 수 |
   | `completion_tokens` | 출력 token 수 |
   | `time_to_first_token` | 첫 token이 나오기까지 걸린 초 |
   | `prompt_tokens_per_second` | 입력을 읽는 속도. prefill |
   | `generation_tokens_per_second` | 답을 만드는 속도. decode |

3. 같은 질문을 세 번 이상 보내고 대표값을 적습니다. prefill 속도는 입력 길이에 따라 달라지고 입력이 짧으면 요청마다 크게 흔들립니다. prefill을 비교할 때는 긴 입력으로 재고, `prompt_tokens`가 다른 결과끼리는 비교하지 않습니다.
4. 경로 overhead는 curl의 총 시간에서 `usage.total_time`을 뺀 값입니다. 총 시간은 curl에 `-w '\n%{time_total}'`을 붙여 받습니다.
5. 생성 속도만 재려면 thinking을 끕니다. 요청 body에 아래를 넣습니다. `reasoning_effort: "none"`은 이 경로에서 400입니다.

   ```json
   {"chat_template_kwargs": {"enable_thinking": false}}
   ```

   thinking을 켜면 생각에 쓴 token 수가 `completion_tokens_details.reasoning_tokens`에 나옵니다. `max_tokens`가 짧으면 `reasoning_content`만 차고 `content`는 비어 있습니다.

## memory 확인

axiom에서 `/health`로 봅니다.

```bash
curl -s http://127.0.0.1:18080/health | jq -c '{engine_pool, current_model_memory}'
```

- `engine_pool`: 올라간 model 수(`loaded_count`)와 memory
- `current_model_memory`: model이 지금 쓰는 memory

model 설정에 따라 memory가 달라집니다. Qwen4는 `qwen4_ple_ssd_offload`를 켜면 N-gram table을 SSD에 두어 memory가 줄어듭니다. 비교할 때는 model 설정을 함께 적습니다.

## 음성 정확도 측정

1. TTS와 STT가 같은 문장을 돌려주는지 확인합니다. `tts=200 asr=200 text=안녕하세요`가 나와야 합니다.

   ```bash
   tests/audio-check.sh
   ```

2. 받아쓰기 오차를 잽니다. 정답 문장을 소리 내어 읽거나 TTS로 만든 뒤 `/v1/audio/transcriptions`로 보내고, 돌아온 글을 정답과 비교합니다. 요청 형식은 [HTTP API 규약](../reference/api.md#post-v1audiotranscriptions)에 있습니다.

3. 공백과 문장부호를 뺀 뒤 문자 edit distance를 정답 길이로 나눕니다. 규칙은 `tests/audio-check.sh`와 같습니다.

   ```bash
   python3 -I - "정답 문장" "받아쓰기 결과" <<'EOF'
   import sys, unicodedata

   norm = lambda s: "".join(c for c in s if not c.isspace() and not unicodedata.category(c).startswith("P"))
   a, b = norm(sys.argv[1]), norm(sys.argv[2])
   if not a:
       sys.exit("정답 문장이 비어 있습니다")
   prev = list(range(len(b) + 1))
   for i, ca in enumerate(a, 1):
       cur = [i]
       for j, cb in enumerate(b, 1):
           cur.append(min(cur[-1] + 1, prev[j] + 1, prev[j - 1] + (ca != cb)))
       prev = cur
   print(f"{prev[-1]}/{len(a)} ({prev[-1] / len(a):.2%})")
   EOF
   ```

4. model을 다시 올린 뒤 첫 요청은 느립니다. 시간을 재기 전에 한 번을 먼저 보냅니다.

## 답변 정확도 확인

속도만으로 model을 고르지 않습니다. 같은 질문을 여러 번 보내고 아래를 셉니다.

- 숫자, 날짜, 이름이 원문과 같은지
- tool을 부르는 요청에서 `finish_reason`이 `tool_calls`로 돌아오는지, 넘겨준 값이 맞는지
- 답의 앞뒤가 바뀌거나 없는 내용이 추가됐는지

틀린 횟수를 실행 횟수와 함께 적습니다.

## 결과 기록

1. 한 번의 실행을 한 table에 모읍니다.

   | 적을 값 | 예시 |
   | :--- | :--- |
   | model | `qwen4-35b-a3b` |
   | 경로 | tailnet `axiom:4000` |
   | 입력·출력 token 수 | `prompt_tokens`, `completion_tokens` |
   | thinking | on 또는 off |
   | 속도 | `time_to_first_token`, `prompt_tokens_per_second`, `generation_tokens_per_second` |
   | memory | `/health`의 `current_model_memory` |
   | 정확도 | 맞은 횟수와 실행 횟수 |

2. `docs/okf/reference/<종류>-<YYYY-MM>/`에 결과 문서로 두고 [벤치마크 index](../README.md)에 연결합니다.
