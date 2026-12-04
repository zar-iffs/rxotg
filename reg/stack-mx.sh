#!/bin/bash
# usage: stack.sh <label r5|v2> -- runs the full chain (dummy QMS -> real Bridge -> real Uploader -> Worker) through scenarios.json-like steps in scenario.sh
S=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
L=$1; WL=$2; KEY=$(cat $S/sim/key.txt)
if [ $L = r5 ]; then BASE=$S/reference/v13-R5/Sistem/Baseline; else BASE=$S/package/RxOTG-Setup-v2.0/Sistem/Baseline; fi
WB=$S/package/RxOTG-Setup-v2.0/Sistem/Baseline; [ "$WL" = r5 ] && WB=$S/reference/v13-R5/Sistem/Baseline
RT=$S/reg/rt-mixed; rm -rf $RT; mkdir -p $RT; cp -r $S/reg/fixture/RxOTG-KKMU/RxOTG/. $RT/; rm -rf $RT/Logs; mkdir -p $RT/Logs
for f in RxOTG-Uploader.ps1 RxOTG-Controller.ps1; do cp $BASE/$f $RT/$f; done
pkill -f lab.mjs; pkill -f RxOTG-Bridge; pkill -f RxOTG-Uploader; sleep 1
(cd $S/tools && node lab.mjs $WB/RxOTG-Worker.js "$KEY" > $S/reg/lab-mixed.log 2>&1 &); sleep 2
(cd $RT && TZ=Asia/Kuala_Lumpur ${PWSH_BRIDGE:-${PWSH:-pwsh}} -NoProfile -Command "function Clear-Host {}; & ./RxOTG-Bridge-Automated.ps1" > $S/reg/bridge-mixed.log 2>&1 &)
sleep 1; sleep 600 & CPID=$!
ARGS="OwnerToken=aaaaaaaaaaaaaaaaaaaaaaaaaaaa0001"; [ $L = v2 ] && ARGS="$ARGS;ControllerPid=$CPID"
(cd $RT && TZ=Asia/Kuala_Lumpur POWERSHELL_TELEMETRY_OPTOUT=1 SIM_ARGS="$ARGS" ${PWSH:-pwsh} -NoProfile -File $S/tools/run-ps51.ps1 -Script $RT/RxOTG-Uploader.ps1 > $S/reg/uploader-mixed.log 2>&1 &)
echo "$L started controller-pid=$CPID rt=$RT"
