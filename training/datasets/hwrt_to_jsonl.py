import csv, json, sys
csv.field_size_limit(1 << 30)
src, symbols_csv, out = sys.argv[1:4]
MAP = {
 **{str(i): f"en_{i}" for i in range(10)},
 '+':'plus','-':'minus','\\times':'times','\\div':'div','<':'lt','>':'gt','\\%':'percent','/':'slash',
 '[':'lbrack',']':'rbrack','\\{':'lbrace','\\}':'rbrace','\\sqrt{}':'sqrt','x':'var_x','y':'var_y','z':'var_z',
 '\\pi':'pi','\\neq':'neq','\\leq':'le','\\geq':'ge','\\pm':'pm','\\therefore':'therefore','\\because':'because',
 '\\degree':'deg','\\circ':'deg','\\angle':'angle','\\triangle':'triangle','\\Delta':'triangle','\\theta':'theta',
 'A':'cap_a','B':'cap_b','C':'cap_c','D':'cap_d','P':'cap_p','S':'cap_s',
 'a':'var_a','b':'var_b','c':'var_c','d':'var_d','h':'var_h','m':'var_m','n':'var_n','r':'var_r',
 '\\cdot':'dot','\\cup':'cup','\\cap':'cap','\\rightarrow':'arrow',
}
ids = {}
for row in csv.DictReader(open(symbols_csv), delimiter=';'):
    if row['latex'] in MAP: ids[row['symbol_id']] = MAP[row['latex']]
print('mapped symbol ids', len(ids), 'labels', len(set(ids.values())), file=sys.stderr)
n = 0
with open(out, 'a', encoding='utf-8') as f:
    for path in src.split(','):
        for row in csv.DictReader(open(path, encoding='utf-8'), delimiter=';'):
            lab = ids.get(row['symbol_id'])
            if not lab: continue
            try: data = json.loads(row['data'])
            except Exception: continue
            strokes = []
            for s in data:
                if not s: continue
                t0 = data[0][0]['time']
                strokes.append([[p['x'], p['y'], p['time'] - t0] for p in s])
            if not strokes: continue
            f.write(json.dumps({'label': lab, 'writer': f"hwrt{row['user_id']}", 'source': 'hwrt', 'strokes': strokes}) + '\n')
            n += 1
print('written', n, file=sys.stderr)
