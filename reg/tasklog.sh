#!/bin/bash
S=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); cd $S
reg/killall.sh; sleep 1; (node tools/lab.mjs tools/worker-v2.mjs "$(cat sim/key.txt)" >$S/sim/lab.log 2>&1 &); sleep 2
${PWSH:-pwsh} -NoProfile -File tools/tasklog.test.ps1 -Script $S/package/RxOTG-Setup-v2.0/Sistem/Tambahan/RxOTG-TaskLog.ps1 -Key "$(cat sim/key.txt)" -Work $S/sim/tasklog > $S/reg/tasklog.out 2>&1; echo done >> $S/reg/tasklog.out
$S/reg/killall.sh
