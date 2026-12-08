#!/bin/bash
S=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); cd $S; O=reg/final3.out; : > $O
python3 tools/build-assist.py tools/worker-v2.mjs >/dev/null && cmp tools/worker-v2.mjs package/RxOTG-Setup-v2.0/Sistem/Baseline/RxOTG-Worker.js && echo "== Worker rebuilt from source: identical to the shipped Worker" >> $O
mkdir -p sim; [ -s sim/key.txt ] || head -c 18 /dev/urandom | base64 | tr '+/' '-_' > sim/key.txt
reg/killall.sh; sleep 1; (node tools/lab.mjs tools/worker-v2.mjs "$(cat sim/key.txt)" >$S/sim/lab.log 2>&1 &); sleep 2
echo "== node suites (Worker, assist+editor, hint, contract)" >> $O; node --test tools/worker.test.mjs tools/assist.test.mjs tools/hint.test.mjs tools/contract.test.mjs tools/settle.test.mjs 2>&1 | grep -E "^# (pass|fail)" >> $O
echo "== wizard/folder/setup" >> $O; bash $S/reg/rungui.sh 2>&1 | tail -4 >> $O
reg/killall.sh; sleep 1; cp sim/v15/up/out/RxOTG-KKUL/Cloudflare/RxOTG-Worker.txt $S/sim/gen-worker.mjs
(node tools/lab.mjs $S/sim/gen-worker.mjs "$(cat sim/key.txt)" >$S/sim/lab.log 2>&1 &); sleep 2; cd tools
echo "series-ui none: $(node series-ui.cjs none 2>&1 | tail -1)" >> ../$O
for t in feedback-ui staff-ui patient-ui editor-assist editor-feedback assist-options-ui pin-ui remind-ui; do echo "$t (generated Worker): $(node $t.cjs ../sim/key.txt $( [ $t = assist-options-ui -o $t = pin-ui ] && echo ../sim/v20 || echo ../sim/v19 ) 2>&1 | awk '/PASS/{p++} /FAIL/{f++} END{print p+0" pass "f+0" fail"}')" >> ../$O; done
cd $S/reg; ./killall.sh; sleep 1; (node $S/tools/lab.mjs $S/sim/gen-worker.mjs "$(cat $S/sim/key.txt)" >$S/sim/lab.log 2>&1 &); sleep 2; cd $S/tools
echo "hint-ui (generated Worker):" >> ../$O; node hint-ui.cjs $S/sim/key.txt $S/sim/v19 2>&1 | grep -E "FAIL|PASS" | awk '/PASS/{p++} /FAIL/{f++;print} END{print p+0" pass "f+0" fail"}' >> ../$O
cd $S; reg/tasklog.sh; echo "tasklog: $(grep TOTAL reg/tasklog.out)" >> $O
cd $S; rm -f reg/chain2.out; reg/chain2.sh; grep -E '^identical|^reshow|WRONG' reg/chain2.out >> $O
cd $S; reg/reshow.sh; grep -E "reshow [0-9]" reg/reshow.out >> $O
echo done >> $O
