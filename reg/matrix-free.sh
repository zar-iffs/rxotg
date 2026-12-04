#!/bin/bash
S=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); cd $S; O=reg/matrix-free.out; : > $O; KEY=$(cat sim/key.txt)
W5=reference/v13-R5/Sistem/Baseline; W2=package/RxOTG-Setup-v2.0/Sistem/Baseline
probe(){ ${PWSH:-pwsh} -NoProfile -File reg/ctl-probe.ps1 -Ctl $1/RxOTG-Controller.ps1 -Cfg $S/reg/probe-cfg.json 2>&1 | tail -1 | cut -c1-170; }
for wl in r5 v2; do reg/killall.sh; sleep 1; WB=$W2; [ $wl = r5 ] && WB=$W5
 (cd tools && node lab.mjs $S/$WB/RxOTG-Worker.js "$KEY" > $S/reg/lab-free.log 2>&1 &); sleep 2
 echo "== Worker $wl, portal free" >> $O; echo "  R5 Controller : $(probe $W5)" >> $O; echo "  2.0 Controller: $(probe $W2)" >> $O; done
reg/killall.sh; echo done >> $O
