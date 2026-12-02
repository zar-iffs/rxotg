cd "$(dirname "${BASH_SOURCE[0]}")/.."
S=$PWD
rm -rf sim/v15; mkdir -p sim/v15/gui sim/v15/pkg sim/v15/folder sim/v15/up/old/RxOTG sim/v15/up/out; cp -r package/RxOTG-Setup-v2.0 sim/v15/pkg/
P=$PWD/sim/v15/pkg/RxOTG-Setup-v2.0/Sistem
${PWSH:-pwsh} -NoProfile -File tools/gui.test.ps1 -Sistem $P -Work "$PWD/sim/v15/gui" -Key "$(cat sim/key.txt)" -Tools "$PWD/tools" -StubCs "$PWD/tools/winforms-stub.cs" -Lab 1 2>&1 | grep -E "FAIL|TOTAL"
${PWSH:-pwsh} -NoProfile -File tools/folder-fn.test.ps1 -Sistem $P -Work "$PWD/sim/v15/folder" -Tools "$PWD/tools" 2>&1 | grep -E "FAIL|TOTAL"
${PWSH:-pwsh} -NoProfile -File tools/setup-fn.test.ps1 -Sistem $P -Pristine "$PWD/reference/v13-R5/Sistem" -Work "$PWD/sim/v15/up" -Key "$(cat sim/key.txt)" -Tools "$PWD/tools" 2>&1 | grep -E "PASS|FAIL" | cut -c1-200 | awk '{c[$1]++} /FAIL/ {print} END{print c["PASS"], "pass", c["FAIL"]+0, "fail"}'
