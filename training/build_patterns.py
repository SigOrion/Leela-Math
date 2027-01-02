"""Builds app/assets/patterns.json (word-pair hints) from the collected
Bengali solution patterns (leela-math-patterns/patterns.json).

Usage: python3 training/build_patterns.py <patterns.json> app/assets/patterns.json
"""
import json
import sys

src, dst = sys.argv[1], sys.argv[2]
d = json.load(open(src, encoding='utf-8'))
NUM = '<সংখ্যা>'
pairs, vocab, before, after_obj, units = set(), set(), set(), set(), set()
for ch in d['chapters']:
    pairs.update(p for p in ch.get('pairs', []) if '<' not in p)
    before.update(ch.get('before_object', []))
    after_obj.update(ch.get('object_next', []))
    units.update(ch.get('units', []))
    if ch.get('id') == 'general':
        vocab.update(ch.get('vocab', []))
after_number = set()
for w, nxt in d.get('next', {}).items():
    for n in nxt:
        if n.startswith('<') or not any('\u0980' <= c <= '\u09ff' for c in n):
            continue
        if w == NUM:
            after_number.add(n)
        elif not w.startswith('<'):
            pairs.add(f'{w} {n}')
out = {
    'source': 'leela-math-patterns/patterns.json v%s' % d.get('version'),
    'pairs': sorted(pairs),
    'after_number': sorted(after_number | units),
    'before_object': sorted(before),
    'object_next': sorted(after_obj),
    'vocab': sorted(vocab),
}
json.dump(out, open(dst, 'w', encoding='utf-8'), ensure_ascii=False, indent=0)
print({k: len(v) for k, v in out.items() if isinstance(v, list)})
