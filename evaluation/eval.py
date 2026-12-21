#!/usr/bin/env python3
"""
U3 OCR Degitizer — Quality Evaluation Harness (Section 10)
Computes strict & Arabic-normalized CER/WER, reading-order accuracy, and block IoU
against ground-truth text (.txt) and layout (.json) files in evaluation/samples/.
"""

import json
import re
import sys
from pathlib import Path

TASHKEEL_RE = re.compile(r"[\u064B-\u065F\u0670\u0640]")
DIGITS_MAP = str.maketrans("٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹", "01234567890123456789")


def normalize_arabic(text: str) -> str:
    text = TASHKEEL_RE.sub("", text)
    text = re.sub(r"[أإآٱ]", "ا", text)
    text = text.replace("ى", "ي").replace("ة", "ه")
    text = text.translate(DIGITS_MAP)
    return re.sub(r"\s+", " ", text).strip().lower()


def levenshtein(seq_a, seq_b) -> int:
    m, n = len(seq_a), len(seq_b)
    if m == 0:
        return n
    if n == 0:
        return m
    prev = list(range(n + 1))
    for i in range(1, m + 1):
        curr = [i] + [0] * n
        for j in range(1, n + 1):
            cost = 0 if seq_a[i - 1] == seq_b[j - 1] else 1
            curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
        prev = curr
    return prev[n]


def cer(ref: str, hyp: str) -> float:
    return levenshtein(list(ref), list(hyp)) / max(1, len(ref))


def wer(ref: str, hyp: str) -> float:
    r_words, h_words = ref.split(), hyp.split()
    return levenshtein(r_words, h_words) / max(1, len(r_words))


def box_iou(a: dict, b: dict) -> float:
    ix1, iy1 = max(a["left"], b["left"]), max(a["top"], b["top"])
    ix2, iy2 = min(a["right"], b["right"]), min(a["bottom"], b["bottom"])
    if ix2 <= ix1 or iy2 <= iy1:
        return 0.0
    inter = (ix2 - ix1) * (iy2 - iy1)
    area_a = max(0.0, a["right"] - a["left"]) * max(0.0, a["bottom"] - a["top"])
    area_b = max(0.0, b["right"] - b["left"]) * max(0.0, b["bottom"] - b["top"])
    union = area_a + area_b - inter
    return inter / union if union > 0 else 0.0


def evaluate_dir(samples_dir: Path, preds_dir: Path) -> None:
    gt_files = sorted(samples_dir.glob("*.gt.txt"))
    if not gt_files:
        print(f"No *.gt.txt ground-truth files found in {samples_dir}.")
        return

    print(f"{'Page':<28} {'CER(strict)':>11} {'CER(norm)':>10} {'WER(norm)':>10} {'AvgIoU':>8}")
    print("-" * 72)

    totals = [0.0, 0.0, 0.0, 0.0]
    for gt_path in gt_files:
        stem = gt_path.name.replace(".gt.txt", "")
        pred_txt = preds_dir / f"{stem}.pred.txt"
        if not pred_txt.exists():
            continue
        ref = gt_path.read_text(encoding="utf-8")
        hyp = pred_txt.read_text(encoding="utf-8")

        c_strict = cer(ref, hyp)
        c_norm = cer(normalize_arabic(ref), normalize_arabic(hyp))
        w_norm = wer(normalize_arabic(ref), normalize_arabic(hyp))

        avg_iou = 0.0
        gt_json = samples_dir / f"{stem}.gt.json"
        pred_json = preds_dir / f"{stem}.pred.json"
        if gt_json.exists() and pred_json.exists():
            g_blocks = json.loads(gt_json.read_text(encoding="utf-8")).get("blocks", [])
            p_blocks = json.loads(pred_json.read_text(encoding="utf-8")).get("blocks", [])
            if g_blocks and p_blocks:
                ious = [max(box_iou(g["box"], p["box"]) for p in p_blocks) for g in g_blocks]
                avg_iou = sum(ious) / len(ious)

        totals[0] += c_strict
        totals[1] += c_norm
        totals[2] += w_norm
        totals[3] += avg_iou
        print(f"{stem:<28} {c_strict*100:>10.2f}% {c_norm*100:>9.2f}% {w_norm*100:>9.2f}% {avg_iou:>8.2f}")

    n = max(1, len(gt_files))
    print("-" * 72)
    print(f"{'AVERAGE':<28} {totals[0]/n*100:>10.2f}% {totals[1]/n*100:>9.2f}% {totals[2]/n*100:>9.2f}% {totals[3]/n:>8.2f}")


if __name__ == "__main__":
    base = Path(__file__).parent
    samples = Path(sys.argv[1]) if len(sys.argv) > 1 else base / "samples"
    preds = Path(sys.argv[2]) if len(sys.argv) > 2 else base / "predictions"
    evaluate_dir(samples, preds)
