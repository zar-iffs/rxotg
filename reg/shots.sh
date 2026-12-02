#!/bin/bash
S=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); cd $S
reg/killall.sh; sleep 1; (node tools/lab.mjs $S/sim/gen-worker.mjs "$(cat sim/key.txt)" >$S/sim/lab.log 2>&1 &); sleep 2
cd tools; node guide-shots.cjs $S/sim/key.txt $S/sim/v20/guide-staff-list.png > $S/reg/shots.out 2>&1; echo done >> $S/reg/shots.out
$S/reg/killall.sh
