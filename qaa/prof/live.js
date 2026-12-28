// BERRAH LIVE STUDY — admin section inside the existing teacher dashboard (/qaa/prof/).
// Active rooms and who is in them, close/reopen a room, create/edit rooms, reports, bans, categories, usage stats.
window.LiveAdmin = (() => {
  let sb, D = null;
  const $ = id => document.getElementById(id);
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const day = d => d ? new Date(d).toLocaleString('ar-DZ', { dateStyle:'short', timeStyle:'short' }) : '';
  const say = t => { const el = $('lsmsg'); if (el) { el.textContent = t; setTimeout(()=>{ if (el.textContent===t) el.textContent=''; }, 4000); } };
  const css = `<style>
    #live .sec{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:12px;margin-bottom:12px}
    #live h3{font-size:15px;margin-bottom:8px}
    #live .rm{display:grid;grid-template-columns:minmax(0,1fr) auto;gap:6px;padding:8px 0;border-bottom:1px solid var(--line);align-items:center}
    #live .rm .who{font-size:12px;color:var(--mut);margin-top:3px}
    #live .acts{display:flex;gap:6px;flex-wrap:wrap}
    #live .b{border:0;border-radius:10px;padding:8px 10px;font-weight:800;font-size:13px;cursor:pointer;background:#2a3d53;color:var(--txt);min-height:38px}
    #live .b.red{background:#7f1d1d;color:#fee2e2}#live .b.ok{background:#14532d;color:#dcfce7}#live .b.gold{background:var(--gold);color:var(--navy)}
    #live input,#live select{background:#0e1a29;border:1px solid var(--line);color:var(--txt);border-radius:10px;padding:8px 10px;font-size:16px;min-height:40px}
    #live .form{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:6px}
    @media(max-width:600px){#live .form{grid-template-columns:minmax(0,1fr)}}
    #live .closed{opacity:.55}
    #live .rep{padding:8px 0;border-bottom:1px solid var(--line);font-size:13px;line-height:1.7}
    #live .rep.done{opacity:.5}
    #live .bars div{display:flex;align-items:center;gap:8px;font-size:13px;margin:4px 0}
    #live .bars i{display:block;height:10px;background:var(--gold);border-radius:5px}
    #lsmsg{color:var(--gold);font-weight:800;min-height:20px}
  </style>`;

  async function load(){ const { data } = await sb.rpc('ls_admin_overview'); if (!data || !data.ok) { $('live').innerHTML = '<div class="empty">تعذّر تحميل الإدارة: هل طُبّق ملف live_study.sql؟</div>'; return; } D = data; render(); }

  function render(){
    const S = D.stats, cats = D.categories, catName = id => (cats.find(c=>c.id===id)||{}).name || id;
    const open = D.reports.filter(r=>r.status==='open');
    const maxH = Math.max(1, ...S.by_room.map(r=>r.hours));
    $('live').innerHTML = css + `
      <div id="lsmsg" role="status"></div>
      <div class="kpis">
        <div class="kpi"><b>${S.online}</b><span>متصلون الآن</span></div>
        <div class="kpi"><b>${S.today_users}</b><span>دخلوا اليوم</span></div>
        <div class="kpi"><b>${S.week_hours}</b><span>ساعات هذا الأسبوع</span></div>
        <div class="kpi"><b>${open.length}</b><span>بلاغات مفتوحة</span></div>
      </div>
      <div class="sec"><h3>🎥 الغرف</h3>
        ${D.rooms.map(r=>`<div class="rm ${r.closed?'closed':''}"><div><b>${esc(r.name)}</b> <span style="color:var(--mut);font-size:12px">${esc(catName(r.category))} · ${r.kind==='group'?'🎙 جماعية':'🤫 صامتة'} · 👥 ${r.live.length}/${r.max}${r.closed?' · ⛔ مغلقة':''}</span>
          <div class="who">${r.live.length ? r.live.map(p=>`${esc(p.name)} <button class="b" style="min-height:28px;padding:2px 8px" data-ban="${esc(p.uid)}" data-n="${esc(p.name)}">⛔</button>`).join(' · ') : 'لا أحد الآن'}</div></div>
          <div class="acts"><button class="b" data-edit="${esc(r.slug)}">✏️</button>${r.closed?`<button class="b ok" data-open="${esc(r.slug)}">فتح</button>`:`<button class="b red" data-close="${esc(r.slug)}">إغلاق</button>`}</div></div>`).join('')}
        <h3 style="margin-top:12px" id="formt">➕ غرفة جديدة</h3>
        <div class="form">
          <input id="fslug" placeholder="المعرّف (حروف لاتينية صغيرة، مثل chem-room)" dir="ltr">
          <input id="fname" placeholder="اسم الغرفة">
          <select id="fcat">${cats.map(c=>`<option value="${esc(c.id)}">${esc(c.icon)} ${esc(c.name)}</option>`).join('')}</select>
          <select id="fkind"><option value="silent">🤫 صامتة (كاميرا فقط)</option><option value="group">🎙 جماعية (ميكروفون مسموح)</option></select>
          <input id="fmax" type="number" min="2" max="50" value="20" aria-label="الحد الأقصى للمشاركين">
          <input id="fsort" type="number" value="10" aria-label="الترتيب">
        </div>
        <div class="acts" style="margin-top:8px"><button class="b gold" id="fsave">حفظ الغرفة</button></div>
      </div>
      <div class="sec"><h3>⚠ البلاغات</h3>
        ${D.reports.length ? D.reports.map(r=>`<div class="rep ${r.status}"><b>${esc(r.reporter)}</b> أبلغ عن <b>${esc(r.target_name)}</b> في ${esc(r.room||'—')} · ${day(r.at)}<br>${esc(r.reason)}
          ${r.status==='open'?`<div class="acts" style="margin-top:4px"><button class="b red" data-ban="${esc(r.target)}" data-n="${esc(r.target_name)}">⛔ منع</button><button class="b" data-done="${r.id}">✓ تمت المعالجة</button></div>`:''}</div>`).join('') : '<div class="empty">لا بلاغات</div>'}
      </div>
      <div class="sec"><h3>⛔ الممنوعون</h3>
        ${D.bans.length ? D.bans.map(b=>`<div class="rm"><div><b>${esc(b.name)}</b><div class="who">حتى ${day(b.until)} · ${esc(b.reason||'')}</div></div><div class="acts"><button class="b ok" data-unban="${esc(b.uid)}">رفع المنع</button></div></div>`).join('') : '<div class="empty">لا أحد ممنوع</div>'}
      </div>
      <div class="sec"><h3>🏷 التصنيفات</h3>
        ${cats.map(c=>`<div class="rm"><div>${esc(c.icon)} <b>${esc(c.name)}</b> <span style="color:var(--mut);font-size:12px">${c.active?'ظاهر':'مخفي'}</span></div><div class="acts"><button class="b" data-cat="${esc(c.id)}">${c.active?'إخفاء':'إظهار'}</button></div></div>`).join('')}
        <div class="form" style="margin-top:8px"><input id="cid" placeholder="المعرّف (chem)" dir="ltr"><input id="cname" placeholder="الاسم"><input id="cicon" placeholder="أيقونة 🧪" value="📚"></div>
        <div class="acts" style="margin-top:8px"><button class="b gold" id="csave">إضافة تصنيف</button></div>
      </div>
      <div class="sec"><h3>📊 الاستعمال (7 أيام)</h3>
        <p style="font-size:13px;color:var(--mut)">${S.week_users} طالبًا · ${S.week_sessions} جلسة · ${S.week_hours} ساعة</p>
        <div class="bars">${S.by_room.map(r=>`<div><span style="width:40%;flex:none">${esc(r.name)}</span><i style="width:${Math.round(r.hours/maxH*45)}%"></i><b>${r.hours}h</b> · ${r.users}</div>`).join('') || '<div class="empty">لا استعمال بعد</div>'}</div>
      </div>`;
  }

  async function act(e){
    const t = e.target.closest('button'); if (!t || !D) return;
    const d = t.dataset;
    if (d.close) {
      const why = prompt('سبب الإغلاق (يُحفظ في السجل):', 'مخالفة قواعد السلوك'); if (why === null) return;
      await sb.rpc('ls_admin_room_close', { p_slug: d.close, p_closed: true, p_reason: why });
      await sb.functions.invoke('livekit-token', { body: { action:'close', room: d.close } }).catch(()=>{});
      say('أُغلقت الغرفة وأُخرج من فيها');
    } else if (d.open) { await sb.rpc('ls_admin_room_close', { p_slug: d.open, p_closed: false }); say('فُتحت الغرفة'); }
    else if (d.ban) {
      const days = prompt(`منع ${d.n} من الدراسة المباشرة لكم يومًا؟`, '7'); if (!days) return;
      await sb.rpc('ls_admin_ban', { p_uid: d.ban, p_days: +days || 7, p_reason: 'قرار الأستاذ' }); say('تم المنع');
    } else if (d.unban) { await sb.rpc('ls_admin_ban', { p_uid: d.unban, p_days: 0 }); say('رُفع المنع'); }
    else if (d.done) { await sb.rpc('ls_admin_report_done', { p_id: +d.done }); }
    else if (d.edit) {
      const r = D.rooms.find(x=>x.slug===d.edit);
      $('fslug').value = r.slug; $('fname').value = r.name; $('fcat').value = r.category; $('fkind').value = r.kind; $('fmax').value = r.max; $('fsort').value = r.sort;
      $('formt').textContent = '✏️ تعديل: ' + r.name; $('fslug').scrollIntoView({ block:'center' }); return;
    } else if (t.id === 'fsave') {
      const { data } = await sb.rpc('ls_admin_room_save', { p_slug: $('fslug').value.trim(), p_name: $('fname').value.trim(), p_category: $('fcat').value, p_kind: $('fkind').value, p_max: +$('fmax').value, p_sort: +$('fsort').value });
      say(data && data.ok ? 'حُفظت الغرفة' : 'تعذّر الحفظ: تأكد من المعرّف (حروف لاتينية صغيرة وأرقام و -)');
    } else if (d.cat) {
      const c = D.categories.find(x=>x.id===d.cat);
      await sb.rpc('ls_admin_category_save', { p_id: c.id, p_name: c.name, p_icon: c.icon, p_sort: c.sort, p_active: !c.active });
    } else if (t.id === 'csave') {
      const { data } = await sb.rpc('ls_admin_category_save', { p_id: $('cid').value.trim(), p_name: $('cname').value.trim(), p_icon: $('cicon').value.trim() || '📚', p_sort: D.categories.length + 1, p_active: true });
      say(data && data.ok ? 'أُضيف التصنيف' : 'تعذّر الحفظ');
    } else return;
    load();
  }

  function init(client){
    sb = client;
    $('tabs').onclick = e => { const b = e.target.closest('[data-tab]'); if (!b) return;
      document.querySelectorAll('#tabs .chip').forEach(c=>c.classList.toggle('on', c===b));
      $('stu').hidden = b.dataset.tab !== 'stu'; $('live').hidden = b.dataset.tab !== 'live';
      if (b.dataset.tab === 'live') load(); };
    $('live').onclick = act;
    if (location.hash === '#live') document.querySelector('[data-tab="live"]').click();
    setInterval(() => { if (!$('live').hidden) load(); }, 30000);
  }
  return { init };
})();
