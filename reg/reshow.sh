#!/bin/bash
# b8: rapid calls and QMS re-shows through the real Bridge and Uploader, for R5 (before) and the current package (after).
# The Bridge runs through the PS 5.1 adapter (BRIDGE_PS51) so QMS call times stay text and the Served List is merged, as on site.
S=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); cd $S/reg
for L in r5 v2; do
  BRIDGE_PS51=1 ./stack.sh $L > /dev/null; sleep 15
  W=$S/package/RxOTG-Setup-v2.0/Sistem/Baseline/RxOTG-Worker.js; [ $L = r5 ] && W=$S/reference/v13-R5/Sistem/Baseline/RxOTG-Worker.js
  EXTRA_TICKETS=2082,2083,2090,2091,2092 RT=$PWD/rt-$L node drive-reshow.mjs $L $W > drive-reshow-$L.log 2>&1
done
./killall.sh
python3 - > reshow.out <<'P'
import json
want={'16':'2082','17':'2083','18':'2083','19':'2083','20':'2092','21':'2092','22':'2083','23':'2083','24':'2082'}
for L in ['r5','v2']:
    ok=0; rows=json.load(open('out-reshow-'+L+'.json'))
    for y in rows:
        k=y['step'][:2]; c=dict((i,t) for i,t in (y.get('card') or []))
        good=c.get('1')==want[k]; ok+=good
        print(L, y['step'][:62].ljust(62), 'K1 card', c.get('1'), 'OK' if good else 'differs (want '+want[k]+')', '| 2083:', y['states'].get('2083',''), '2082:', y['states'].get('2082',''))
    print(L, 'reshow', ok, 'of', len(want))
P
echo done >> reshow.out
