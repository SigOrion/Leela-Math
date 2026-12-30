# Training data sources and licences

Show these in the app's About page.

| Data | Used for | Licence | Source |
|---|---|---|---|
| HWRT database of handwritten symbols (Martin Thoma, 2015) | 55 symbols: English digits, operators, letters, Greek, set and geometry symbols (online strokes) | ODC Open Database License v1.0 | https://zenodo.org/records/50022 |
| BanglaLekha-Isolated (Biswas et al., 2017) | Bengali numerals ০–৯ (images) | CC BY 4.0 | https://data.mendeley.com/datasets/hf6sf8zrkc/2 |
| Leela Math's own collection (web page and paper forms) | all symbols | own data | — |

Not used because they forbid commercial use or state no licence: CROHME,
MathWriting, NumtaDB.

Convert HWRT with `hwrt_to_jsonl.py <train-data.csv,test-data.csv> <symbols.csv> <out.jsonl>`
and list BanglaLekha numerals with `banglalekha_labels.py <Images folder>`.
