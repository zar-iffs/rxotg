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
tb = '<div class="toolbar"><button class="btn quiet" id="add-carousel">+ Carousel</button><button class="btn quiet" id="add-section">+ Bahagian pautan</button></div>'
eh = sub1(eh, tb, '')
eh = sub1(eh, '<h2 class="major-title">CAROUSEL</h2>', '<div class="head-row"><h2 class="major-title">BANTUAN FARMASI</h2></div><details id="assist-editor" class="section"><summary><span class="summary-text">Butang "Minta bantuan"</span></summary><div id="assist-fields"></div></details><div class="head-row"><h2 class="major-title">CAROUSEL</h2><button class="btn quiet small" id="add-carousel">+ Carousel</button></div>')
eh = sub1(eh, '<h2 class="major-title">PAUTAN</h2>', '<div class="head-row"><h2 class="major-title">PAUTAN</h2><button class="btn quiet small" id="add-section">+ Bahagian pautan</button></div>')
render_tail = "{type:'url',max:2048}));renderPreview();setBusy(busy);"
eh = sub1(eh, render_tail, "{type:'url',max:2048}));"
  "const assist=$('assist-editor');if(!draft.assistance)draft.assistance={enabled:true};const as=draft.assistance;assist.querySelector(':scope>summary').replaceChildren(el('span','summary-text','Butang \"Minta bantuan\"'));summaryActions(assist,draft.assistance,[],'assistance','butang Minta bantuan',{remove:false,reorder:false,count:''});{const act=assist.querySelector(':scope>summary .summary-actions'),inp=act.querySelector('input.active-toggle'),w=el('span','switch-wrap'),t=el('span','toggle-text');act.querySelector('.action-spacer')?.remove();const upd=()=>{w.classList.toggle('on',inp.checked);t.textContent=inp.checked?'Aktif':'Tidak aktif';};inp.addEventListener('change',upd);upd();w.append(t,inp);act.prepend(w);}"
  + open(A + 'editor-assist.js', encoding='utf8').read().replace('\n', '\n')
  + "renderPreview();setBusy(busy);")
eh = sub1(eh, "$('save').onclick=", "$('save').onclick=", ) if False else eh
eh = sub1(eh, "$('connect').disabled=v||connected;", "$('connect').disabled=v||connected;$('connect').classList.toggle('is-connected',connected);$('connect').textContent=connected?'\u2713 Bersambung':'Sambung portal';")
eh = sub1(eh, 'let draft=null,', 'let pinState=null,draft=null,')
eh = sub1(eh, 'function show(data){', 'function show(data){pinState=null;')
vd = "url(draft.feedback.url,'maklum balas');"
eh = sub1(eh, vd, vd + "{const ao=draft.assistance?.options||[];if(!ao.some(o=>o.enabled))throw Error('Sekurang-kurangnya satu pilihan bantuan farmasi mesti aktif.');for(const o of ao){if(!o.label.trim())throw Error('Isi nama setiap pilihan bantuan farmasi.');for(const x of o.subs)if(!x.label.trim())throw Error('Isi nama setiap sub-pilihan bantuan farmasi.');}}")
acss = open(A + 'assist.js', encoding='utf8').read(); acss = acss[acss.index('const css = `') + 13:acss.index('#assist-dialog .close')]
svg = re.search(r"card\.querySelector\('\.assist-ico'\)\.innerHTML = '(.*?)';", open(A + 'assist.js', encoding='utf8').read(), re.S).group(1)
CSS_ADD = '#connect.is-connected,#connect.is-connected:disabled{opacity:1;background:#e7f4f1;border-color:#9fcfc5;color:#1f7a6b;cursor:default}.head-row{display:flex;align-items:center;justify-content:space-between;gap:10px;margin:22px 0 12px}.head-row .major-title{margin:0}.head-row .btn.small{padding:6px 12px;min-height:0;font-size:13px}.summary-actions .switch-wrap{display:inline-flex;align-items:center;gap:10px}.switch-wrap .toggle-text{font-size:13px;font-weight:600;color:#4a6272;min-width:64px;text-align:right}.switch-wrap.on .toggle-text{color:#1f7a6b}.summary-actions .switch-wrap input.active-toggle{appearance:none;-webkit-appearance:none;width:44px;height:26px;flex:0 0 44px;margin:0 6px;padding:0;border-radius:13px;background:#b9c6cf;position:relative;transition:background .15s;cursor:pointer}.summary-actions .switch-wrap input.active-toggle::after{content:"";position:absolute;top:3px;left:3px;width:20px;height:20px;border-radius:50%;background:#fff;box-shadow:0 1px 3px rgba(0,0,0,.3);transition:left .15s}.summary-actions .switch-wrap input.active-toggle:checked{background:#2a8579}.summary-actions .switch-wrap input.active-toggle:checked::after{left:21px}.summary-actions .switch-wrap input.active-toggle:focus-visible{outline:2px solid #2b8189;outline-offset:2px}.preview-assist{--navy:#18334b;--blue:#155479;--muted:#5d7383;margin-bottom:16px}.preview-assist .assist-card{margin:0;border-radius:16px}.preview-assist button{pointer-events:none;cursor:default}.preview-assist.off .assist-card{opacity:.4;filter:grayscale(.6)}.preview-assist .pv-note{margin:0 0 6px;font-size:12px;color:#8a5a00;background:#fff4dd;border-radius:8px;padding:6px 10px}' + acss.replace('\n', '')
eh = eh.replace('</style>', CSS_ADD + '.assist-sub{display:flex;gap:6px;align-items:center;margin:0 0 6px}.assist-sub label{flex:1;margin:0}.assist-subs{margin-top:10px}.assist-heading{margin:14px 0 4px;font-size:15px}</style>', 1)
prev_fn = "function assistPreview(){const as=draft&&draft.assistance;if(!as)return;const box=el('section','preview-assist'+(as.enabled===false?' off':''));if(as.enabled===false)box.append(el('p','pv-note','Bantuan farmasi dimatikan: butang ini tidak dipaparkan kepada pesakit.'));const card=el('div','assist-card');const ico=el('div','assist-ico');ico.setAttribute('aria-hidden','true');ico.innerHTML=" + json.dumps(svg) + ";const p=el('p','','Perlukan bantuan farmasi?');p.append(el('small','','Pertanyaan ubat, semakan pen insulin, ambil ubat tanpa menunggu dan lain-lain. Staf akan membantu anda.'));const b=el('button','','Minta bantuan');b.type='button';b.tabIndex=-1;b.setAttribute('aria-disabled','true');b.dataset.preview='assist';card.append(ico,p,b);box.append(card);$('preview').prepend(box);}\n"
eh = sub1(eh, "function renderPreview(){", prev_fn + "function renderPreview(){")
eh = sub1(eh, "$('preview').replaceChildren();if(!draft)return;", "$('preview').replaceChildren();if(!draft)return;assistPreview();")
s = s[:em.start(2)] + b64(eh) + s[em.end(2):]
open(sys.argv[1], 'w', encoding='utf8').write(s)
print('built', sys.argv[1], len(s))
