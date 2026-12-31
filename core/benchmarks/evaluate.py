#!/usr/bin/env python3
"""Evaluate Chinese correction hypotheses against the bundled benchmark."""
import argparse
import json
import unicodedata
from pathlib import Path


def normalize(text):
    text = unicodedata.normalize("NFKC", text).lower()
    return [c for c in text if not c.isspace() and unicodedata.category(c)[0] not in ("P", "S")]


def distance(reference, hypothesis):
    a, b = normalize(reference), normalize(hypothesis)
    row = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        current = [i]
        for j, y in enumerate(b, 1):
            current.append(min(row[j] + 1, current[j - 1] + 1, row[j - 1] + (x != y)))
        row = current
    return row[-1], len(a)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dataset", type=Path, default=Path(__file__).with_name("zh_correction_benchmark.json"))
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--hypotheses", type=Path, help="JSON object mapping sample id to corrected text")
    group.add_argument("--self-check", action="store_true", help="Use handwritten examples only to verify this evaluator")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    samples = json.loads(args.dataset.read_text(encoding="utf-8"))["samples"]
    if args.self_check:
        hypotheses = {s["id"]: s["exampleCorrection"] for s in samples}
    else:
        hypotheses = json.loads(args.hypotheses.read_text(encoding="utf-8"))
    missing = [s["id"] for s in samples if s["id"] not in hypotheses]
    if missing:
        parser.error("Missing hypotheses: " + ", ".join(missing))
    before = after = chars = 0
    rows = []
    for s in samples:
        b, n = distance(s["reference"], s["source"])
        a, _ = distance(s["reference"], hypotheses[s["id"]])
        before += b
        after += a
        chars += n
        rows.append({"id": s["id"], "category": s["category"], "reference_chars": n,
                     "before_errors": b, "after_errors": a,
                     "before_cer": b / n if n else float(b > 0),
                     "after_cer": a / n if n else float(a > 0)})
    result = {"samples": len(rows), "reference_chars": chars,
              "before_cer": before / chars if chars else 0,
              "after_cer": after / chars if chars else 0,
              "self_check": args.self_check, "rows": rows}
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        if args.self_check:
            print("Self-check using handwritten examples; these are not model results.")
        print(f"Samples: {len(rows)} | Before CER: {result['before_cer']:.2%} | After CER: {result['after_cer']:.2%}")
        for r in rows:
            print(f"{r['id']} {r['category']}: {r['before_cer']:.2%} -> {r['after_cer']:.2%}")


if __name__ == "__main__":
    main()
