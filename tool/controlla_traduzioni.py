"""Controlla che le traduzioni siano complete e allineate.

Con cinque lingue e centinaia di stringhe, la chiave dimenticata in un file
solo non da' nessun errore: l'app mostra la chiave grezza a schermo, e ce ne
si accorge per caso mesi dopo, magari in tedesco.

Verifica tre cose:
  1. ogni `t('chiave')` usata nel codice esiste in TUTTE le lingue;
  2. nessun file di lingua ha chiavi che gli altri non hanno;
  3. quali chiavi tradotte non sono piu' usate da nessuno.

Uso:  python tool/controlla_traduzioni.py
"""

import io
import json
import os
import re
import sys

RADICE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LINGUE = ['it', 'en', 'de', 'es', 'fr']

# t('chiave') e t("chiave"), anche con argomenti dopo.
USO = re.compile(r"""\bt\(\s*['"]([a-zA-Z0-9_.]+)['"]""")
# Le chiavi costruite a pezzi: t('type.$tp'), t('source.cat.${c.name}')...
DINAMICA = re.compile(r"""\bt\(\s*['"]([a-zA-Z0-9_.]*\$)""")
# Qualunque stringa che ABBIA LA FORMA di una chiave, dovunque compaia.
#
# Serve solo per l'avviso "non usate", e il motivo e' che [USO] pretende la
# virgoletta subito dopo `t(`: non vede `t(cond ? 'a' : 'b')` ne' i getter tipo
# `String get hintKey => 'search.hint';`. Prima 22 avvisi su 23 erano falsi, e
# una chiave davvero morta ci si sarebbe nascosta in mezzo.
#
# Per l'errore "manca la traduzione" si continua a usare [USO], che e' prudente:
# allargare LI' vorrebbe dire inventarsi chiavi mai chiamate e far fallire il
# controllo per niente.
CITATA = re.compile(r"""['"]([a-zA-Z0-9_]+(?:\.[a-zA-Z0-9_]+)+)['"]""")


def chiavi_usate():
    usate, prefissi, citate = set(), set(), set()
    for cartella, _, files in os.walk(os.path.join(RADICE, 'lib')):
        for f in files:
            if not f.endswith('.dart'):
                continue
            testo = io.open(os.path.join(cartella, f), encoding='utf-8').read()
            usate.update(USO.findall(testo))
            prefissi.update(DINAMICA.findall(testo))
            citate.update(CITATA.findall(testo))
    return usate, prefissi, citate


def carica(lang):
    p = os.path.join(RADICE, 'assets', 'locales', f'{lang}.json')
    return json.load(io.open(p, encoding='utf-8'))


def main():
    usate, prefissi, citate = chiavi_usate()
    dizionari = {l: carica(l) for l in LINGUE}
    problemi = 0

    print(f'chiavi usate nel codice: {len(usate)}')
    print(f'chiavi tradotte:         {len(dizionari["it"])} (it)')
    if prefissi:
        print(f'prefissi dinamici:       {sorted(prefissi)}')
    print()

    # 1. usate ma non tradotte
    for lang in LINGUE:
        mancanti = sorted(k for k in usate if k not in dizionari[lang])
        if mancanti:
            problemi += len(mancanti)
            print(f'[MANCANTI in {lang}] {len(mancanti)}')
            for k in mancanti:
                print(f'   {k}')

    # 2. lingue sfasate fra loro
    base = set(dizionari['it'])
    for lang in LINGUE[1:]:
        solo_qui = sorted(set(dizionari[lang]) - base)
        solo_it = sorted(base - set(dizionari[lang]))
        if solo_qui or solo_it:
            problemi += len(solo_qui) + len(solo_it)
            print(f'[SFASATO {lang}] in piu\': {solo_qui} | in meno: {solo_it}')

    # 3. tradotte ma non usate (solo avviso: le dinamiche non si vedono)
    def dinamica(k):
        return any(k.startswith(p[:-1]) for p in prefissi)

    inutili = sorted(
        k for k in base
        if k not in usate and k not in citate and not dinamica(k))
    if inutili:
        print(f'\n[non usate] {len(inutili)} (avviso, non errore)')
        for k in inutili:
            print(f'   {k}')

    print()
    if problemi:
        print(f'PROBLEMI: {problemi}')
        return 1
    print('traduzioni a posto: complete e allineate')
    return 0


if __name__ == '__main__':
    sys.exit(main())
