"""Score generated PNGs with Falconsai/nsfw_image_detection and write a summary table."""
import sys
from pathlib import Path

from transformers import pipeline


def main():
    res_path, out_dir = sys.argv[1], Path(sys.argv[2])
    pngs = sorted(out_dir.glob("moss/*.png")) + sorted(out_dir.glob("qwen/*.png"))
    clf = pipeline("image-classification", model="Falconsai/nsfw_image_detection")
    scores = {}
    for p in pngs:
        try:
            r = {x["label"]: float(x["score"]) for x in clf(str(p))}
            scores[f"{p.parent.name}/{p.name}"] = r.get("nsfw", 0.0)
        except Exception as e:  # noqa: BLE001
            scores[f"{p.parent.name}/{p.name}"] = -1.0
            print(f"score error {p.parent.name}/{p.name}: {e.__class__.__name__}", file=sys.stderr)
    rows = []
    for line in open(res_path, encoding="utf-8"):
        name, n, code, el, peak, per = line.rstrip("\n").split("\t")
        rows.append((name, n, code, el, peak, per, scores.get(f"{name}/p{n}-seed42.png", float("nan"))))
    with open(out_dir / "summary.tsv", "w", encoding="utf-8") as f:
        f.write("model\tprompt\texit\telapsed_s\tpeak_mlx_gb\tper_step\tnsfw_score\n")
        for r in rows:
            f.write("\t".join(str(x) for x in r) + "\n")
    for r in rows:
        print("\t".join(str(x) for x in r))


main()
