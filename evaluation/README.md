# Evaluation Harness (`evaluation/`)

Place ground-truth page pairs inside `evaluation/samples/`:
- `<page_name>.gt.txt` — exact ground-truth transcription
- `<page_name>.gt.json` — ground-truth layout blocks with normalized bounding boxes

Place model outputs in `evaluation/predictions/`:
- `<page_name>.pred.txt`
- `<page_name>.pred.json`

Run:
```bash
python evaluation/eval.py
```

Recommended 30-page benchmark mix:
- Neat Arabic handwriting, messy cursive, Ruq'ah
- Printed Arabic, English handwriting, mixed Arabic/English
- Tables, bullet/numbered lists, forms, strike-throughs, margin notes, poor lighting
