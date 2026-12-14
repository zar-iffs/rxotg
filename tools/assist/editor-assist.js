const note=el('p','feedback-note','Apabila diaktifkan, pesakit boleh menekan Minta bantuan di portal dan permintaan muncul di halaman /tasks. Apabila dinyahaktifkan, butang itu hilang dan permintaan baharu ditolak. Permintaan yang sudah diterima kekal di /tasks.');
if(!Array.isArray(as.options))as.options=[];
const oid=()=>'o'+[...crypto.getRandomValues(new Uint8Array(6))].map(x=>x.toString(16).padStart(2,'0')).join('');
const olist=el('div','section-links');
as.options.forEach(o=>{
 const row=details(o.id,o.label||'Pilihan baharu','entry');
 summaryActions(row,o,as.options,'assist-options','pilihan '+o.label,{count:o.subs.length?o.subs.length+' sub-pilihan':''});
 row.append(field('Nama pilihan',o.label,v=>{o.label=v;updateSummary(row,v||'Pilihan baharu',o.subs.length?o.subs.length+' sub-pilihan':'');},{max:80}));
 const subs=el('div','assist-subs');subs.append(el('p','feedback-note','Sub-pilihan: pilihan kedua yang muncul selepas pesakit memilih ini (contoh: Insulin, Inhaler). Biarkan kosong jika tidak perlu.'));
 o.subs.forEach((x,xi)=>{const r=el('div','assist-sub'),f=field('',x.label,v=>x.label=v,{max:80});f.querySelector('input').setAttribute('aria-label','Nama sub-pilihan '+(xi+1)+' untuk '+o.label);r.append(f,iconButton('trash','Padam sub-pilihan '+x.label,()=>{if(!confirm('Padam sub-pilihan '+x.label+' daripada draf?'))return;o.subs.splice(xi,1);openState.add(o.id);render();changed();}));subs.append(r);});
 subs.append(button('+ Sub-pilihan','Tambah sub-pilihan kepada '+o.label,()=>{if(o.subs.length>=12)return status('Had 12 sub-pilihan dicapai.','error');o.subs.push({id:oid(),label:'Sub-pilihan baharu'});openState.add(o.id);render();changed();}));
 row.append(subs);olist.append(row);
});
const ofoot=el('div','section-footer');
ofoot.append(button('+ Pilihan','Tambah pilihan bantuan',()=>{if(as.options.length>=12)return status('Had 12 pilihan dicapai.','error');const o={id:oid(),label:'Pilihan baharu',enabled:true,subs:[]};as.options.push(o);openState.add(o.id);render();changed();}),
 button('Pulihkan senarai asal','Pulihkan senarai pilihan kepada senarai asal',()=>{if(!confirm('Pulihkan senarai pilihan bantuan kepada senarai asal dalam draf?'))return;as.options=copy(initial.assistance.options);render();changed();}),
 el('span','counter',as.options.length+' / 12 pilihan'));
const pin=el('div','assist-pin'),pst=el('p','feedback-note',pinState==='set'?'PIN staf sudah ditetapkan.':pinState==='locked'?'PIN staf DIKUNCI selepas terlalu banyak cubaan salah. Tetapkan PIN baharu untuk membukanya.':pinState==='legacy'?'PIN staf lama (4-5 digit) tidak lagi diterima. Tetapkan PIN 6 digit baharu.':pinState==='none'?'PIN staf belum ditetapkan. Staf masuk dengan key Editor.':'Menyemak PIN…'),pin_in=el('input');pin_in.type='password';pin_in.inputMode='numeric';pin_in.maxLength=6;pin_in.placeholder='PIN baharu (6 digit)';pin_in.autocomplete='new-password';pin_in.setAttribute('aria-label','PIN staf baharu');
const pinCall=async(v,msg)=>{try{const d=await request('PUT',{pin:v},'/api/staff-pin');pinState=d.set?'set':'none';pin_in.value='';status(msg,'ok');render();}catch(e){status(e.message,'error');}};
pin.append(el('h4','assist-heading','PIN staf untuk /tasks'),el('p','feedback-note','Staf masuk ke /tasks dengan PIN 6 digit, tanpa menaip key Editor; peranti diingat 8 jam hanya jika staf menanda Ingat peranti. PIN hanya membuka /tasks, bukan Editor. Menukar atau membuang PIN melog keluar semua peranti. PIN berkuat kuasa terus apabila ditekan, tanpa menunggu Simpan ke portal.'),pst,pin_in,el('div','section-footer'));
pin.lastChild.append(button('Tetapkan PIN','Tetapkan PIN staf',()=>{if(!/^\d{6}$/.test(pin_in.value))return status('PIN mesti 6 digit.','error');pinCall(pin_in.value,'PIN staf disimpan.');}));
if(pinState==='set')pin.lastChild.append(button('Log keluar semua peranti','Log keluar semua peranti staf tanpa menukar PIN',()=>{if(!confirm('Log keluar semua peranti staf? PIN kekal sama; staf perlu memasukkan PIN semula.'))return;pinCall('logout-all','Semua peranti staf telah dilog keluar.');}));
if(['set','locked','legacy'].includes(pinState))pin.lastChild.append(button('Buang PIN','Buang PIN staf',()=>{if(!['set','locked','legacy'].includes(pinState))return;if(!confirm('Buang PIN staf? Semua peranti akan dilog keluar.'))return;pinCall(null,'PIN staf dibuang.');}));
if(pinState===null){pinState='?';request('GET',null,'/api/staff-pin').then(d=>{pinState=d.locked?'locked':d.legacy?'legacy':d.set?'set':'none';if(draft)render();}).catch(()=>{pinState=null;});}
$('assist-fields').replaceChildren(note,el('h4','assist-heading','Pilihan untuk pesakit'),el('p','feedback-note','Senarai ini khusus untuk farmasi anda. Aktifkan untuk memaparkan, seret untuk menyusun, dan tekan tong sampah untuk memadam.'),olist,ofoot,pin);
