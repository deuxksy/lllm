#!/usr/bin/env bash
# LiteLLM config와 K8s·Compose manifest가 spec 6.2, 6.3과 맞는지 검증한다.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail=0

check() {
  if [ "$2" = "$3" ]; then
    echo "PASS: $1"
  else
    echo "FAIL: $1"
    echo "  expected: $3"
    echo "  actual:   $2"
    fail=1
  fi
}

yaml() {
  ruby -ryaml -rjson -e 'puts JSON.generate(YAML.safe_load(File.read(ARGV[0])))' "$1" 2>/dev/null
}

jsonget() {
  python3 -I -c '
import json, sys
value = json.load(sys.stdin)
for key in sys.argv[1].split("."):
    value = value[int(key)] if isinstance(value, list) else (value or {}).get(key)
print(json.dumps(value))
' "$1" 2>/dev/null
}

CFG="${ROOT}/compose/litellm/config.yaml"
check "compose config keeps five models" "$(yaml "${CFG}" | jsonget model_list | python3 -I -c 'import json,sys; print(len(json.load(sys.stdin)))' 2>/dev/null)" "5"
check "omlx models share the omlx api_base" "$(yaml "${CFG}" | python3 -I -c 'import json,sys; print(len({m["litellm_params"]["api_base"] for m in json.load(sys.stdin)["model_list"][:3]}))')" "1"
check "image models share the image server api_base" "$(yaml "${CFG}" | python3 -I -c 'import json,sys; print({m["litellm_params"]["api_base"] for m in json.load(sys.stdin)["model_list"][3:]})')" "{'http://host.docker.internal:18081/v1'}"
check "flux2 model_name is flux2-klein-4b" "$(yaml "${CFG}" | jsonget model_list.3.model_name)" '"flux2-klein-4b"'
check "flux2 model is the image server model id" "$(yaml "${CFG}" | jsonget model_list.3.litellm_params.model)" '"openai/flux2-klein-4b"'
check "moss model_name is moss-image-nsfw" "$(yaml "${CFG}" | jsonget model_list.4.model_name)" '"moss-image-nsfw"'
check "moss model is the image server model id" "$(yaml "${CFG}" | jsonget model_list.4.litellm_params.model)" '"openai/moss-image-nsfw"'
check "image models use the placeholder api_key" "$(yaml "${CFG}" | python3 -I -c 'import json,sys; print([m["litellm_params"]["api_key"] for m in json.load(sys.stdin)["model_list"][3:]])')" "['sk-dummy', 'sk-dummy']"
check "image models wait 600 seconds" "$(yaml "${CFG}" | python3 -I -c 'import json,sys; print([m["litellm_params"]["timeout"] for m in json.load(sys.stdin)["model_list"][3:]])')" "[600, 600]"
check "image models retry nothing" "$(yaml "${CFG}" | python3 -I -c 'import json,sys; print([m["litellm_params"]["max_retries"] for m in json.load(sys.stdin)["model_list"][3:]])')" "[0, 0]"
check "image models drop unsupported params" "$(yaml "${CFG}" | python3 -I -c 'import json,sys; print([m["litellm_params"]["drop_params"] for m in json.load(sys.stdin)["model_list"][3:]])')" "[True, True]"
check "stt model_name is qwen3-asr-1.7b" "$(yaml "${CFG}" | jsonget model_list.1.model_name)" '"qwen3-asr-1.7b"'
check "stt model is the omlx model id" "$(yaml "${CFG}" | jsonget model_list.1.litellm_params.model)" '"openai/Qwen3-ASR-1.7B-8bit"'
check "tts model_name is qwen3-tts-1.7b" "$(yaml "${CFG}" | jsonget model_list.2.model_name)" '"qwen3-tts-1.7b"'
check "tts model is the omlx model id" "$(yaml "${CFG}" | jsonget model_list.2.litellm_params.model)" '"openai/Qwen3-TTS-12Hz-1.7B-CustomVoice-8bit"'
check "model_name is qwen4-35b-a3b" "$(yaml "${CFG}" | jsonget model_list.0.model_name)" '"qwen4-35b-a3b"'
check "model is the omlx model id" "$(yaml "${CFG}" | jsonget model_list.0.litellm_params.model)" '"openai/Qwen4-35B-A3B-Uncensored-MLX-oQ4e"'
check "api_base reaches omlx through host.docker.internal" "$(yaml "${CFG}" | jsonget model_list.0.litellm_params.api_base)" '"http://host.docker.internal:18080/v1"'
check "api_key is the non-secret placeholder" "$(yaml "${CFG}" | jsonget model_list.0.litellm_params.api_key)" '"sk-dummy"'
check "general_settings is absent so the proxy has no master key" "$(yaml "${CFG}" | jsonget general_settings)" "null"

embedded="$(sed -n '/^  config.yaml: |$/,$p' "${ROOT}/k8s/configmap.yaml" | tail -n +2 | sed 's/^    //')"
check "configmap embeds the same config as compose" "$(diff <(printf '%s\n' "${embedded}") "${CFG}" >/dev/null && echo same || echo different)" "same"

SVC="${ROOT}/k8s/service.yaml"
check "service has no tailscale.com annotation" "$(grep -c 'tailscale.com' "${SVC}")" "0"
check "service type is NodePort" "$(yaml "${SVC}" | jsonget spec.type)" '"NodePort"'
check "service port is 4000" "$(yaml "${SVC}" | jsonget spec.ports.0.port)" "4000"
check "service nodePort is 32401" "$(yaml "${SVC}" | jsonget spec.ports.0.nodePort)" "32401"

DEP="${ROOT}/k8s/deployment.yaml"
check "deployment has no envFrom" "$(grep -c 'envFrom' "${DEP}")" "0"
check "deployment pins LiteLLM v1.98.0" "$(yaml "${DEP}" | jsonget spec.template.spec.containers.0.image)" '"ghcr.io/berriai/litellm:v1.98.0"'
check "deployment args have no --detailed_debug" "$(yaml "${DEP}" | jsonget spec.template.spec.containers.0.args)" '["--config", "/app/config.yaml"]'

check "kustomization lists manifests without secret.yaml" "$(yaml "${ROOT}/k8s/kustomization.yaml" | jsonget resources)" '["namespace.yaml", "configmap.yaml", "deployment.yaml", "service.yaml"]'

COMPOSE="${ROOT}/compose/compose.yml"
check "compose publishes LiteLLM on loopback only" "$(yaml "${COMPOSE}" | jsonget services.litellm.ports.0)" '"127.0.0.1:32400:4000"'
check "compose passes no environment secrets" "$(yaml "${COMPOSE}" | jsonget services.litellm.environment)" "null"

exit "${fail}"
