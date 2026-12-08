#!/bin/bash
# usage: stack.sh <label r5|v2> -- runs the full chain (dummy QMS -> real Bridge -> real Uploader -> Worker) through scenarios.json-like steps in scenario.sh
S=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
L=$1; KEY=$(cat $S/sim/key.txt)
if [ $L = r5 ]; then BASE=$S/reference/v13-R5/Sistem/Baseline; else BASE=$S/package/RxOTG-Setup-v2.0/Sistem/Baseline; fi
RT=$S/reg/rt-$L; rm -rf $RT; mkdir -p $RT; cp -r $S/reg/fixture/RxOTG-KKMU/RxOTG/. $RT/; rm -rf $RT/Logs; mkdir -p $RT/Logs
printf '{"secret":"%s","updateIntervalSeconds":3,"uploadUrl":"https://portal.test/"}' "$KEY" > $RT/RxOTG-Uploader.config.json
for f in RxOTG-Uploader.ps1 RxOTG-Controller.ps1; do cp $BASE/$f $RT/$f; done
pkill -f lab.mjs; pkill -f RxOTG-Bridge; pkill -f RxOTG-Uploader; sleep 1
(cd $S/tools && node lab.mjs $BASE/RxOTG-Worker.js "$KEY" > $S/reg/lab-$L.log 2>&1 &); sleep 2
if [ -n "$BRIDGE_PS51" ]; then
  # Windows PowerShell 5.1 keeps QMS times as text; the adapter does the same on PS 7.5, so the Served List path runs as on site.
  (cd $RT && TZ=Asia/Kuala_Lumpur SIM_ARGS="" ${PWSH:-pwsh} -NoProfile -Command "function Clear-Host {}; & $S/tools/run-ps51.ps1 -Script ./RxOTG-Bridge-Automated.ps1" > $S/reg/bridge-$L.log 2>&1 &)
else
(cd $RT && TZ=Asia/Kuala_Lumpur ${PWSH_BRIDGE:-${PWSH:-pwsh}} -NoProfile -Command "function Clear-Host {}; & ./RxOTG-Bridge-Automated.ps1" > $S/reg/bridge-$L.log 2>&1 &)
fi
sleep 1; sleep 600 & CPID=$!
ARGS="OwnerToken=aaaaaaaaaaaaaaaaaaaaaaaaaaaa0001"; [ $L = v2 ] && ARGS="$ARGS;ControllerPid=$CPID"
(cd $RT && TZ=Asia/Kuala_Lumpur POWERSHELL_TELEMETRY_OPTOUT=1 SIM_ARGS="$ARGS" ${PWSH:-pwsh} -NoProfile -File $S/tools/run-ps51.ps1 -Script $RT/RxOTG-Uploader.ps1 > $S/reg/uploader-$L.log 2>&1 &)
echo "$L started controller-pid=$CPID rt=$RT"
