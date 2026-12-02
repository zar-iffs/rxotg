#!/bin/bash
S=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); cd $S/reg
./stack.sh v2 > /dev/null; sleep 15; RT=$PWD/rt-v2 node drive.mjs v2 $S/package/RxOTG-Setup-v2.0/Sistem/Baseline/RxOTG-Worker.js > drive-v2.log 2>&1
python3 - > chain2.out <<'P'
import json
a=json.load(open('fixture/out-r5.json')); b=json.load(open('out-v2.json'))
n=0
for x,y in zip(a,b):
    d={k:(x[k],y[k]) for k in x if x[k]!=y[k]}
    n+= (not d)
    print(x['step'][:42], 'IDENTICAL' if not d else 'DIFF '+json.dumps(d)[:500])
print('identical',n,'of',len(a))
P
echo done >> chain2.out
