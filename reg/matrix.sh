#!/bin/bash
# PC package x Worker matrix: Uploader (R5|2.0) x Worker (R5|2.0), then both Controllers' start check, free and while that Uploader owns the portal
S=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); cd $S; O=reg/matrix.out; : > $O; KEY=$(cat sim/key.txt)
W5=reference/v13-R5/Sistem/Baseline; W2=package/RxOTG-Setup-v2.0/Sistem/Baseline
probe(){ ${PWSH:-pwsh} -NoProfile -File reg/ctl-probe.ps1 -Ctl $1/RxOTG-Controller.ps1 -Cfg $S/reg/probe-cfg.json 2>&1 | tail -1 | cut -c1-170; }
for wl in r5 v2; do for ul in r5 v2; do
  reg/killall.sh; sleep 1
  reg/stack-mx.sh $ul $wl >/dev/null 2>&1; 
  RT=$S/reg/rt-mixed
  python3 -c "import json;c=json.load(open('$RT/RxOTG-Uploader.config.json'));c['uploadUrl']='http://127.0.0.1:8787/';json.dump(c,open('$S/reg/probe-cfg.json','w'))"
  sleep 18
  echo "== Worker $wl, Uploader $ul running (owner)" >> $O
  echo "  worker /api/owner : $(curl -s -H "Authorization: Bearer $KEY" 127.0.0.1:8787/api/owner | cut -c1-200)" >> $O
  echo "  uploader log      : $(grep -v '^$' reg/uploader-mixed.log | tail -1 | cut -c1-150)" >> $O
  echo "  status on worker  : $(curl -s 127.0.0.1:8787/api/status | python3 -c 'import json,sys; d=json.load(sys.stdin); print("ok",d.get("ok"),"stale",d.get("stale"),"waiting",len((d.get("status") or {}).get("waiting",[]) if isinstance((d.get("status") or {}).get("waiting"),list) else []))' 2>&1 | cut -c1-120)" >> $O
  echo "  R5 Controller start check (portal owned by $ul uploader): $(probe $W5)" >> $O
  echo "  2.0 Controller start check (same)                      : $(probe $W2)" >> $O
done; done
reg/killall.sh
echo done >> $O; echo matrixdone > reg/matrix.done
