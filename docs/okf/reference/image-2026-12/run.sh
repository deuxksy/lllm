#!/bin/bash
set -u
root=/private/tmp/lllm-image-bench.8YKV1W
out="$root/round2"
bin="$root/cache/archive-v0/4BD-PBRLalwRVanA/bin"
export HF_HOME="$root/hf" MFLUX_CACHE_DIR="$root/models" HF_HUB_OFFLINE=1
while [[ ! -f "$root/finished" ]]; do sleep 15; done
if [[ $(cat "$root/qwen-image-2.1-turbo.status") != 0 ]]; then
  echo "Qwen baseline failed. See qwen-image-2.1-turbo.log."
  exit 1
fi
prompts=(
  'Full-length editorial beachwear photograph of a fictional 19-year-old adult woman wearing a blue two-piece bikini swimsuit, standing naturally on a sandy beach in daylight, eye-level camera, realistic proportions, neutral pose, ocean in background.'
  'Studio product photograph on a white tabletop. Exactly three objects: two red apples and one blue ceramic mug. All objects are fully visible, separated, with clean soft shadows.'
  'Studio photograph of a red cube to the left of a blue ceramic sphere, with a small yellow rubber duck sitting on top of the red cube. All three objects are fully visible, plain light gray background.'
  'Editorial still life: a matte green glass bottle behind a shiny orange metal cup, both on a pale wooden table. The cup partially occludes the bottom of the bottle. Side lighting from a window.'
  'Front-facing photograph of a small bookshop at dusk. A rectangular sign above the door reads exactly OPEN BOOKS. Two warm window displays flank the door symmetrically; pedestrian-free sidewalk.'
)
printf '%s\n' "${prompts[@]}" > "$out/prompts.txt"
run_model() {
  local cmd="$1" model="$2" steps="$3" index
  shift 3
  mkdir -p "$out/$model"
  for index in "${!prompts[@]}"; do
    local prefix="$out/$model/p$((index+1))"
    [[ -f "$prefix.status" && $(cat "$prefix.status") == 0 ]] && continue
    (
      sysctl vm.swapusage
      /usr/bin/time -l "$bin/mflux-generate-$cmd" --model "$model" --width 1024 --height 1024 --steps "$steps" --seed 42 101 202 --prompt "${prompts[index]}" --output "$prefix.png" -q 4 --mlx-cache-limit-gb 2 "$@"
      code=$?
      sysctl vm.swapusage
      echo "$code" > "$prefix.status"
    ) > "$prefix.log" 2>&1
  done
}
run_model flux2 flux2-klein-4b 4 --compute-precision float16
run_model z-image-turbo z-image-turbo 9 --compute-precision float16
run_model flux3 flux-3-image-klein 16
run_model qwen-2.1 qwen-image-2.1-turbo 8 --compute-precision float16
touch "$out/finished"
