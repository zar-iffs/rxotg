// RxOTG ticket checks on the patient page: (1) letters or symbols are an input error, (2) a number whose LENGTH differs from every number this pharmacy has called gets a soft one-time hint. A different series of the same length is never hinted.
(() => {
  const form = document.getElementById('ticket-form'), input = document.getElementById('ticket');
  if (!form || !input) return;
  const submit = form.querySelector('button[type=submit]'), label = submit ? submit.textContent : '';
  const note = document.createElement('p'); note.id = 'ticket-hint'; note.hidden = true; note.setAttribute('role', 'status');
  note.style.cssText = 'margin:8px 0 12px;padding:9px 12px;border-radius:10px;background:#fff6e5;color:#7a4a00;font-size:14.5px;line-height:1.45';
  const err = document.getElementById('ticket-error'); (err || input).insertAdjacentElement('afterend', note);
  let shownFor = '', allowed = '';
  const setStyle = bad => { note.style.background = bad ? '#fdeceb' : '#fff6e5'; note.style.color = bad ? '#8a2b22' : '#7a4a00'; };
  const reset = () => { shownFor = ''; note.hidden = true; if (submit) submit.textContent = label; };
  input.addEventListener('input', reset);
  document.getElementById('ticket-button')?.addEventListener('click', reset);
  form.addEventListener('submit', async e => {
    const v = input.value.trim();
    if (allowed === v) { allowed = ''; return; }
    if (/[^0-9]/.test(v)) {
      e.preventDefault(); e.stopImmediatePropagation(); shownFor = ''; setStyle(true);
      note.textContent = 'Nombor tiket hanya mengandungi angka. Buang huruf atau simbol, kemudian semak nombor pada slip anda.';
      note.hidden = false; input.setAttribute('aria-invalid', 'true'); if (err) err.hidden = true; if (submit) submit.textContent = label; return;
    }
    if (!/^\d{4,6}$/.test(v)) return;
    e.preventDefault(); e.stopImmediatePropagation();
    let hint = false, lengths = [];
    try {
      const ctl = new AbortController(), timer = setTimeout(() => ctl.abort(), 2500);
      const r = await fetch('/api/ticket-hint?ticket=' + encodeURIComponent(v), { cache: 'no-store', signal: ctl.signal }); clearTimeout(timer);
      const j = await r.json(); hint = !!(j && j.hint === 'length'); lengths = hint && Array.isArray(j.lengths) ? j.lengths : [];
    } catch { hint = false; }
    if (hint && shownFor !== v) {
      shownFor = v; setStyle(false); note.textContent = 'Nombor tiket di farmasi ini biasanya ' + lengths.join(' atau ') + ' digit, tetapi anda menaip ' + v.length + ' digit. Sila semak semula nombor pada slip anda. Jika betul, tekan butang sekali lagi untuk meneruskan.';
      note.hidden = false; if (submit) submit.textContent = 'Teruskan juga'; return;
    }
    allowed = v; form.requestSubmit();
  }, true);
})();
