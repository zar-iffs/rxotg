# Builds the Worker with the assistance feature from the pristine 2.0 Worker (tools/assist/worker-base.mjs).
# usage: python3 build-assist.py <out.mjs>
import sys, json, re, base64, os
H = os.path.dirname(os.path.abspath(__file__)); A = H + '/assist/'
s = open(A + 'worker-base.mjs', encoding='utf8').read()
server = open(A + 'hint-server.js', encoding='utf8').read() + open(A + 'server.js', encoding='utf8').read().replace('__TASKS_HTML__', json.dumps(open(A + 'tasks.html', encoding='utf8').read()))
hook = " return {async fetch(request,env,ctx){\n  const path=new URL(request.url).pathname;const media=imagePattern.exec(path);\n"
assert s.count(hook) == 1
new_hook = server + hook + "  if(path==='/api/ticket-hint')return hintRoute(request,env);\n  if(request.method==='POST'&&(path==='/'||path==='/api/update'))return hintUploadPass(request,env,ctx);\n  if(path==='/tasks'||path==='/api/request'||path==='/api/tasks'||path==='/api/tasks/update'||path==='/api/staff-login'||path==='/api/staff-pin')return assistRoute(request,env,path);\n"
s = s.replace(hook, new_hook)
# ---- assets: new /assist.js module, and index.html loads it ----
def b64(t): return base64.b64encode(t.encode('utf8')).decode()
idx_pat = re.compile(r'("/index\.html":\{"base64":")([A-Za-z0-9+/=]+)(")')
m = idx_pat.search(s); html = base64.b64decode(m.group(2)).decode('utf8')
tag = '<script type="module" src="/assist.js"></script><script type="module" src="/hint.js"></script>'
if tag not in html:
    a = '<script type="module" src="/app.js"></script>'; assert html.count(a) == 1
    html = html.replace(a, a + tag)
# footer version label follows RXOTG_RELEASE (one source); the legacy RXOTG_WORKER_BUILD is never shown
rel = re.search(r"RXOTG_RELEASE = '(v\d+\.\d+)';", s).group(1) + ' \u00b7 ' + re.search(r"RXOTG_REVISION = '(b\d+)';", s).group(1)
fv = re.compile(r'<div data-worker-version="[^"]*">[^<]*</div>'); assert len(fv.findall(html)) == 1
html = fv.sub('<div data-worker-version="' + rel + '">' + rel + '</div>', html)
s = s[:m.start(2)] + b64(html) + s[m.end(2):]
assert '"/assist.js"' not in s
ins = '"/assist.js":{"base64":"' + b64(open(A + 'assist.js', encoding='utf8').read()) + '","type":"text/javascript; charset=utf-8"},"/hint.js":{"base64":"' + b64(open(A + 'hint.js', encoding='utf8').read()) + '","type":"text/javascript; charset=utf-8"},'
anchor = '"/editor":{"base64"'; assert s.count(anchor) == 1
s = s.replace(anchor, ins + anchor)

# ---- Editor switch: assistance.enabled is carried by defaults()/validate() and shown in /editor ----
def sub1(src, old, new):
    assert src.count(old) == 1, old[:60]
    return src.replace(old, new)
s = sub1(s, "carousels:gameDefaults()});", "carousels:gameDefaults(),assistance:{enabled:true,options:assistDefaultOptions()}});")
s = sub1(s, "return {sections,feedback,carousels};", "const as=value.assistance===undefined?{enabled:true}:value.assistance;if(!as||typeof as!=='object'||Array.isArray(as))fail();return {sections,feedback,carousels,assistance:{enabled:bool(as.enabled),options:assistOptionsParse(as.options)}};")
em = re.search(r'("/editor":\{"base64":")([A-Za-z0-9+/=]+)(")', s)
eh = base64.b64decode(em.group(2)).decode('utf8')
cut = eh.find('</style>')
css = re.sub(r'#feedback-editor([^{,]*)\{', r'#feedback-editor\1,#assist-editor\1{', eh[:cut])
eh = css + eh[cut:]
# Same order as the patient portal: assistance card first, then carousel, then links (feedback last)
eh = sub1(eh, '<h2 class="major-title">CAROUSEL</h2>', '<h2 class="major-title">BANTUAN FARMASI</h2><details id="assist-editor" class="section"><summary><span class="summary-text section-label">Bantuan farmasi</span></summary><div id="assist-fields"></div></details><h2 class="major-title">CAROUSEL</h2>')
render_tail = "{type:'url',max:2048}));renderPreview();setBusy(busy);"
eh = sub1(eh, render_tail, "{type:'url',max:2048}));"
  "const assist=$('assist-editor');if(!draft.assistance)draft.assistance={enabled:true};const as=draft.assistance;assist.querySelector(':scope>summary').replaceChildren(el('span','summary-text','Bantuan farmasi'));summaryActions(assist,draft.assistance,[],'assistance','bantuan farmasi',{remove:false,reorder:false});"
  + open(A + 'editor-assist.js', encoding='utf8').read().replace('\n', '\n')
  + "renderPreview();setBusy(busy);")
eh = sub1(eh, "$('save').onclick=", "$('save').onclick=", ) if False else eh
eh = sub1(eh, 'let draft=null,', 'let pinState=null,draft=null,')
eh = sub1(eh, 'function show(data){', 'function show(data){pinState=null;')
vd = "url(draft.feedback.url,'maklum balas');"
eh = sub1(eh, vd, vd + "{const ao=draft.assistance?.options||[];if(!ao.some(o=>o.enabled))throw Error('Sekurang-kurangnya satu pilihan bantuan farmasi mesti aktif.');for(const o of ao){if(!o.label.trim())throw Error('Isi nama setiap pilihan bantuan farmasi.');for(const x of o.subs)if(!x.label.trim())throw Error('Isi nama setiap sub-pilihan bantuan farmasi.');}}")
eh = eh.replace('</style>', '.assist-sub{display:flex;gap:6px;align-items:center;margin:0 0 6px}.assist-sub label{flex:1;margin:0}.assist-subs{margin-top:10px}.assist-heading{margin:14px 0 4px;font-size:15px}</style>', 1)
s = s[:em.start(2)] + b64(eh) + s[em.end(2):]
open(sys.argv[1], 'w', encoding='utf8').write(s)
print('built', sys.argv[1], len(s))
