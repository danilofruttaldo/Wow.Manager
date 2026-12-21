"""Toglie da NaowhForever_ProfessionsData/RecipeData.lua le ricette che il gioco live non ha.

Criterio: una ricetta e' viva se il database Forever di AllTheThings (db/Camelot) la conosce
come r(<spell>). Naowh compila i suoi dati a mano anche dalla beta e dai dati classici, quindi
elenca ricette che in gioco non esistono; ATT si aggiorna sul gioco live.

Uso: python naowh_recipes_patch.py "<...>/_forever_/Interface/AddOns" [--dry]
Va rilanciato dopo ogni aggiornamento di Naowh Forever (il file viene sovrascritto).
"""
import glob, os, re, shutil, sys
import lupa

A = sys.argv[1]
DRY = '--dry' in sys.argv
F = os.path.join(A, 'NaowhForever_ProfessionsData', 'RecipeData.lua')
C = os.path.join(A, 'AllTheThings', 'db', 'Camelot', 'Categories')

att = set()
for f in glob.glob(os.path.join(C, '*.lua')):
    if os.path.basename(f) == 'NeverImplemented.lua':
        continue
    att.update(int(x) for x in re.findall(r'\br\((\d+)', open(f, encoding='utf-8', errors='replace').read()))
if len(att) < 1000:
    sys.exit('ATT conosce solo %d ricette: database Forever mancante o cambiato, non tocco niente' % len(att))

raw = open(F, 'rb').read()
s = raw.decode('utf-8')


def entry_end(s, i):
    """i = indice della '{' che apre la voce; restituisce l'indice dopo la '}' che la chiude."""
    depth, j, n = 0, i, len(s)
    while j < n:
        c = s[j]
        if c == '"':
            j += 1
            while s[j] != '"':
                j += 2 if s[j] == '\\' else 1
        elif c == '{':
            depth += 1
        elif c == '}':
            depth -= 1
            if depth == 0:
                return j + 1
        j += 1
    raise ValueError('graffa non chiusa a %d' % i)


def load(text):
    L = lupa.LuaRuntime(encoding=None)
    L.execute('NaowhForever = {}')
    L.execute(text.encode('utf-8'))
    rd = L.globals()[b'NaowhForever'][b'RecipeData']
    out = {}
    for prof in rd.keys():
        rec = rd[prof][b'recipes']
        if rec is None:
            continue
        for k in rec.keys():
            out.setdefault(prof, set()).add(rec[k][b'spell'])
    return out


before = load(s)
removed = []
pieces, last = [], 0
for m in re.finditer(r'^([ \t]*)\{ spell = (\d+),', s, re.M):
    if m.start() < last:
        continue
    sp = int(m.group(2))
    if sp in att:
        continue
    start = m.start()
    end = entry_end(s, s.index('{', start))
    # porta via anche la virgola e il fine riga che seguono la voce
    k = end
    if s[k:k + 1] == ',':
        k += 1
    while s[k:k + 1] in (' ', '\t'):
        k += 1
    if s[k:k + 2] == '\r\n':
        k += 2
    elif s[k:k + 1] == '\n':
        k += 1
    pieces.append(s[last:start])
    last = k
    removed.append(sp)
pieces.append(s[last:])
new = ''.join(pieces)

after = load(new)
gone = set().union(*before.values()) - set().union(*after.values())
assert gone == set(removed), 'differenze inattese: %r' % (gone ^ set(removed))
assert all(sp in att for v in after.values() for sp in v)
per = {int(p): len(before[p]) - len(after.get(p, ())) for p in before}
print('ATT: %d ricette Forever. Naowh: %d -> %d ricette, tolte %d. Per professione: %s'
      % (len(att), sum(map(len, before.values())), sum(map(len, after.values())), len(removed),
         {k: v for k, v in per.items() if v}))
if not removed:
    print('niente da togliere (gia\' applicata o Naowh ha corretto i dati)')
elif not DRY:
    bak = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'RecipeData.pre-patch.lua')
    shutil.copy2(F, bak)
    open(F, 'wb').write(new.encode('utf-8'))
    print('scritto; copia dell\'originale in', bak)
