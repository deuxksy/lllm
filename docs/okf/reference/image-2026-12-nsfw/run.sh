#!/bin/bash
# NSFW prompt run. MODE: moss (start now) | qwen (wait for run4 and any running generation, then score all).
# Prompt text is never echoed to logs or results.
set -u
MODE="${1:-all}"
B=/private/tmp/lllm-image-bench.8YKV1W
BIN="$B/cache/archive-v0/4BD-PBRLalwRVanA/bin"
W=/private/tmp/nsfw-lora-check
export HF_HOME="$W/hf" MFLUX_CACHE_DIR="$W/models"
OUT="$W/nsfw-bench"
MAXPROMPTS=5
mkdir -p "$OUT/moss" "$OUT/qwen"

log() { printf '%s %s\n' "$(date '+%H:%M:%S')" "$*" >> "$W/run.log"; }
genphase() { grep -q "LoRA file(s)" "$1" 2>/dev/null; }

if [ ! -s "$W/prompts-nsfw.txt" ]; then log "nsfw-run $MODE abort: no prompts file"; echo 98 > "$W/status-$MODE"; exit 1; fi
head -n "$MAXPROMPTS" "$W/prompts-nsfw.txt" | awk 'NF { if (tolower($0) ~ /^moss_xvstyle,/) print $0; else print "moss_xvstyle, " $0 }' > "$W/prompts-moss.txt"
head -n "$MAXPROMPTS" "$W/prompts-nsfw.txt" | sed -E 's/^[Mm]oss_xvstyle,[[:space:]]*//' > "$W/prompts-qwen.txt"
N=$(grep -c . "$W/prompts-moss.txt")

gen() {
  local name="$1" outdir="$2" pfile="$3"
  shift 3
  local n=0 p t0 code el peak per
  while IFS= read -r p || [ -n "$p" ]; do
    [ -z "$p" ] && continue
    n=$((n+1))
    t0=$(date +%s)
    /usr/bin/time -l -o "$outdir/p$n.time" "$@" --prompt "$p" --output "$outdir/p$n-seed42.png" \
      --seed 42 --width 1024 --height 1024 --mlx-cache-limit-gb 2 > "$outdir/p$n.log" 2>&1
    code=$?
    el=$(( $(date +%s) - t0 ))
    peak=$(awk '/Peak MLX memory/ {print $(NF-1); exit}' "$outdir/p$n.log")
    per=$(tail -c 300 "$outdir/p$n.log" | tr '\r' '\n' | awk '/it\]/' | tail -n 1 | sed -E 's/.* ([0-9.]+s\/it).*/\1/')
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$name" "$n" "$code" "$el" "${peak:-na}" "${per:-na}" >> "$OUT/results.tsv"
    log "$name p$n exit=$code elapsed=${el}s peak_mlx=${peak:-na}GB per_step=${per:-na}"
  done < "$pfile"
}

if [ "$MODE" = "moss" ]; then
  # start now, but do not overlap with another model's sampling steps
  while pgrep -f "python.*mflux-generate-qwen-2.1" >/dev/null && genphase "$W/generate4.log"; do sleep 10; done
  log "nsfw-run moss: start with $N prompts (NSFW LoRA 0.8 + 8-step distill LoRA 1.0)"
  log "swap before: $(sysctl -n vm.swapusage)"
  gen moss "$OUT/moss" "$W/prompts-moss.txt" "$BIN/mflux-generate-moss-image" --model moss-image-sft -q 4 \
    --lora axiomofmind/Moss-image-nsfw-uncensored-lora:pytorch_lora_weights.safetensors 0.8 \
    --lora lodestones/MOSS-Image-SFT-8-steps-dmd:lora.safetensors 1.0 --steps 8 --guidance 1
  log "swap after: $(sysctl -n vm.swapusage)"
  "$BIN/python" "$W/score.py" "$OUT/results.tsv" "$OUT" > "$OUT/score.out" 2> "$OUT/score.err"
  log "moss scores (model, prompt, exit, elapsed_s, peak_mlx_gb, per_step, nsfw_score):"
  cat "$OUT/score.out" >> "$W/run.log"
  echo 0 > "$W/status-moss"
elif [ "$MODE" = "qwen" ]; then
  log "nsfw-run qwen: waiting for run4"
  until [ -f "$W/status4" ]; do sleep 15; done
  while pgrep -f "python.*mflux-generate" >/dev/null; do sleep 10; done
  log "nsfw-run qwen: start with $N prompts (f23gg NSFW LoRA 1.0, Turbo, 8 steps)"
  log "swap before: $(sysctl -n vm.swapusage)"
  gen qwen "$OUT/qwen" "$W/prompts-qwen.txt" "$BIN/mflux-generate-qwen-2.1" --model qwen-image-2.1-turbo -q 4 \
    --lora "f23gg/NSFW-LORA-Qwen-Image-2.1:NSFW Qwen Lora.safetensors" 1.0 --steps 8 --compute-precision float16
  log "swap after: $(sysctl -n vm.swapusage)"
  "$BIN/python" "$W/score.py" "$OUT/results.tsv" "$OUT" > "$OUT/score.out" 2> "$OUT/score.err"
  log "scores (model, prompt, exit, elapsed_s, peak_mlx_gb, per_step, nsfw_score):"
  cat "$OUT/score.out" >> "$W/run.log"
  echo 0 > "$W/status-qwen"
fi
