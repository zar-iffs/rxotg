#!/bin/bash
S=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); cd $S
reg/stack.sh v2 >/dev/null; sleep 14
pkill -f "rt-v2/RxOTG-Uploader" ; pkill -f "RxOTG-Bridge-Automated"; sleep 1
rm -rf sim/cf; mkdir -p sim/cf
ORPHAN_OWNER=aaaaaaaaaaaaaaaaaaaaaaaaaaaa0001 ${PWSH:-pwsh} -NoProfile -File tools/controller-fn.test.ps1 -Controller $S/package/RxOTG-Setup-v2.0/Sistem/Baseline/RxOTG-Controller.ps1 -Work $S/sim/cf -Key "$(cat sim/key.txt)" 2>&1 | cut -c1-200 > reg/cfn.out
echo done >> reg/cfn.out
