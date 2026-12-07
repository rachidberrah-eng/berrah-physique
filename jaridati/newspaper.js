/* جريدتي التذكارية — NewspaperTemplate + NewspaperRenderer
   رسم حتمي على Canvas بدقة 2480×3508 (A4 بدقة 300 نقطة في البوصة)، بدون أي خدمة خارجية. */
(function (global) {
  'use strict';

  const INK = '#1d1914';
  const PAPER = '#efe6d2';
  const MONTHS = ['جانفي','فيفري','مارس','أفريل','ماي','جوان','جويلية','أوت','سبتمبر','أكتوبر','نوفمبر','ديسمبر'];
  const DAYS = ['الأحد','الإثنين','الثلاثاء','الأربعاء','الخميس','الجمعة','السبت'];

  /* ---------- NewspaperTemplate: المحتوى العام (بدون إنجازات أو نتائج مختلَقة) ---------- */
  const NewspaperTemplate = {
    masthead: 'جريدة براح',
    subtitle: 'إصدار تذكاري خاص',
    edition: 'طبعة خاصة',
    footer: 'BERRAH SCHOOL — berrah.app',
    headlines: [
      ['جيلٌ يصنع المستقبل', 'بالعلم والمثابرة'],
      ['طلبة اليوم', 'علماء الغد'],
      ['بالعلم نرتقي', 'وبالمثابرة نصل'],
      ['الطريق إلى النجاح', 'يبدأ بخطوة واحدة']
    ],
    articles: [
      { t: 'قيمة العلم', b: 'العلم نورٌ يضيء طريق صاحبه، وكل درس نفهمه اليوم يفتح لنا بابا جديدا في الغد. ليس المهم أن نحفظ كثيرا، بل أن نفهم بعمق، وأن نسأل دائما: لماذا؟ وكيف؟ فبالسؤال بدأت كل الاكتشافات الكبرى.' },
      { t: 'المثابرة سرّ النجاح', b: 'لا يصل إلى القمة من يتوقّف عند أول عقبة. النجاح ثمرة جهد يومي صغير ومتواصل: تمرين بعد تمرين، وصفحة بعد صفحة. ومن جعل التعب طريقا إلى هدفه، وجد في نهايته فرحة تستحق كل لحظة.' },
      { t: 'الفيزياء لغة الكون', b: 'من سقوط تفاحة إلى دوران الكواكب، ومن شحن مكثّفة إلى تفكّك نواة، تشرح الفيزياء العالم بقوانين بسيطة وجميلة. من يتعلّم هذه اللغة يرى الأشياء من حوله بعين جديدة، ويكتشف النظام الخفي في كل ظاهرة.' },
      { t: 'رسالة إلى طالب العلم', b: 'ثق بنفسك، ونظّم وقتك، ولا تخجل من الخطأ؛ فالخطأ معلّمٌ صادق. اجعل لكل يوم هدفا صغيرا، وكافئ نفسك عند تحقيقه. وتذكّر أن الطريق طويل، لكنك لست وحدك فيه.' },
      { t: 'سرّ التعلّم الحقيقي', b: 'الفهم لا يأتي من القراءة وحدها، بل من المحاولة والتطبيق. حين تحلّ مسألة بنفسك، يصبح الدرس جزءا منك. فاقرأ، ثم جرّب، ثم علّم غيرك؛ فمن علّم ثبّت ما تعلّمه.' }
    ],
    quotes: [
      ['الخيال أهم من المعرفة.', 'ألبرت أينشتاين'],
      ['لا شيء في الحياة يجب أن نخشاه، بل يجب فقط أن نفهمه.', 'ماري كوري'],
      ['إن كنت قد رأيت أبعد من غيري، فلأنني وقفت على أكتاف العمالقة.', 'إسحاق نيوتن'],
      ['اطلبوا العلم من المهد إلى اللحد.', 'حكمة مأثورة']
    ],
    equations: ['E = mc²', 'ΣF = m·a', 'A = λ·N', 'τ = RC', 'T²/r³ = Cte']
  };

  /* ---------- رسوم منقوشة (SVG خطوط فقط) ---------- */
  const S = 'fill="none" stroke="' + INK + '" stroke-linecap="round" stroke-linejoin="round"';
  function hatch(x1, y1, x2, y2, n, dx) { let p = ''; for (let i = 0; i < n; i++) { const t = i / (n - 1); p += 'M' + (x1 + (x2 - x1) * t) + ' ' + y1 + ' l' + dx + ' ' + (y2 - y1) + ' '; } return p; }
  const ART = {
    books: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 300 220"><g ' + S + ' stroke-width="3">' +
      '<rect x="30" y="150" width="240" height="34" rx="4"/><rect x="45" y="116" width="210" height="34" rx="4"/><rect x="25" y="82" width="230" height="34" rx="4"/>' +
      '<path d="M40 150v34M255 150v34M60 116v34M240 116v34M40 82v34M240 82v34" stroke-width="2"/>' +
      '<path d="' + hatch(70, 158, 200, 176, 14, 0) + '" stroke-width="1.2"/><path d="' + hatch(80, 90, 210, 108, 14, 0) + '" stroke-width="1.2"/>' +
      '<path d="M150 82 C120 40 70 40 40 52 L40 82 M150 82 C180 40 230 40 260 52 L260 82 M150 82 V48"/>' +
      '<path d="M60 58 C90 50 120 54 140 66 M60 68 C90 60 120 64 140 76 M240 58 C210 50 180 54 160 66 M240 68 C210 60 180 64 160 76" stroke-width="1.3"/></g></svg>',
    globe: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 220 240"><g ' + S + ' stroke-width="3">' +
      '<circle cx="110" cy="100" r="78"/><ellipse cx="110" cy="100" rx="35" ry="78"/><ellipse cx="110" cy="100" rx="64" ry="78" stroke-width="1.5"/>' +
      '<path d="M32 100h156M42 62h136M42 138h136" stroke-width="1.6"/><path d="M110 22v156"/>' +
      '<path d="M48 36 A92 92 0 0 1 190 150" stroke-width="2.5"/><path d="M110 178v26M70 214h80M85 204h50"/>' +
      '<path d="M80 70 C95 60 120 66 125 80 C130 95 112 104 100 98 C88 92 72 88 80 70Z M126 118 C140 112 152 124 146 140 C138 150 126 142 126 118Z" stroke-width="2"/>' +
      '<path d="' + hatch(84, 74, 120, 94, 7, -6) + '" stroke-width="1"/></g></svg>',
    flask: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 240"><g ' + S + ' stroke-width="3">' +
      '<path d="M78 20h44M85 20v70L30 200c-6 12 2 20 14 20h112c12 0 20-8 14-20L115 90V20"/>' +
      '<path d="M52 158h96"/><path d="' + hatch(50, 162, 150, 214, 16, -10) + '" stroke-width="1.2"/>' +
      '<circle cx="90" cy="140" r="6" stroke-width="2"/><circle cx="108" cy="118" r="4" stroke-width="2"/><circle cx="98" cy="100" r="3" stroke-width="2"/>' +
      '<path d="M120 46h12M120 62h8M120 78h12" stroke-width="2"/></g></svg>',
    atom: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 240 240"><g ' + S + ' stroke-width="3">' +
      '<ellipse cx="120" cy="120" rx="100" ry="36"/><ellipse cx="120" cy="120" rx="100" ry="36" transform="rotate(60 120 120)"/><ellipse cx="120" cy="120" rx="100" ry="36" transform="rotate(120 120 120)"/>' +
      '<circle cx="120" cy="120" r="14"/><path d="M110 112l20 16M110 128l20-16" stroke-width="1.5"/>' +
      '<circle cx="220" cy="120" r="7"/><circle cx="70" cy="33" r="7"/><circle cx="70" cy="207" r="7"/></g></svg>',
    telescope: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 260 240"><g ' + S + ' stroke-width="3">' +
      '<path d="M30 110 L190 40 L206 74 L46 144 Z"/><path d="M190 40 L230 24 L244 58 L206 74"/><path d="M30 110 L18 116 L32 148 L46 144"/>' +
      '<path d="' + hatch(60, 100, 180, 60, 10, 14) + '" stroke-width="1.2"/>' +
      '<path d="M120 100 L80 225 M120 100 L160 225 M120 100 V225 M95 180h50"/>' +
      '<path d="M215 10l4 8 8 1-6 6 2 8-8-4-8 4 2-8-6-6 8-1z" stroke-width="1.6"/></g></svg>',
    pendulum: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 240"><g ' + S + ' stroke-width="3">' +
      '<path d="M30 20h140M100 20 L140 170"/><circle cx="145" cy="186" r="20"/><path d="' + hatch(130, 176, 160, 196, 6, -4) + '" stroke-width="1.2"/>' +
      '<path d="M100 20 L100 190" stroke-dasharray="6 8" stroke-width="1.5"/><path d="M100 70 A50 50 0 0 0 118 66" stroke-width="2"/>' +
      '<path d="M60 220 C80 206 120 206 140 220" stroke-width="2"/><path d="' + hatch(36, 10, 164, 20, 14, -6) + '" stroke-width="1.2"/></g></svg>'
  };

  function loadSvg(svg) {
    return new Promise(function (res, rej) {
      const im = new Image();
      im.onload = function () { res(im); };
      im.onerror = rej;
      im.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svg);
    });
  }

  let artCache = null;
  function loadArt() {
    if (artCache) return artCache;
    const keys = Object.keys(ART);
    artCache = Promise.all(keys.map(function (k) { return loadSvg(ART[k]); })).then(function (ims) {
      const o = {}; keys.forEach(function (k, i) { o[k] = ims[i]; }); return o;
    });
    return artCache;
  }

  function fontsReady() {
    const list = ['700 80px AmiriJ', '400 40px AmiriJ', '700 40px CairoJ'];
    return Promise.all(list.map(function (f) { return document.fonts.load(f, 'جريدة براح Berrah'); })).then(function () { return document.fonts.ready; });
  }

  function dateStr(d) { return DAYS[d.getDay()] + ' ' + d.getDate() + ' ' + MONTHS[d.getMonth()] + ' ' + d.getFullYear(); }

  /* ---------- أدوات رسم ---------- */
  function wrap(ctx, text, maxW) {
    const words = text.split(/\s+/).filter(Boolean), out = []; let cur = '';
    for (const w of words) { const t = cur ? cur + ' ' + w : w; if (ctx.measureText(t).width > maxW && cur) { out.push(cur); cur = w; } else cur = t; }
    if (cur) out.push(cur); return out;
  }
  function justifyLine(ctx, line, xRight, y, width) {
    const words = line.split(' ');
    if (words.length < 3) { ctx.textAlign = 'right'; ctx.fillText(line, xRight, y); return; }
    const total = words.reduce(function (s, w) { return s + ctx.measureText(w).width; }, 0);
    const gap = (width - total) / (words.length - 1);
    if (gap > ctx.measureText(' ').width * 3) { ctx.textAlign = 'right'; ctx.fillText(line, xRight, y); return; }
    let x = xRight; ctx.textAlign = 'right';
    for (const w of words) { ctx.fillText(w, x, y); x -= ctx.measureText(w).width + gap; }
  }
  function para(ctx, text, xRight, y, w, size, lh, maxY) {
    ctx.font = '400 ' + size + 'px AmiriJ';
    const L = wrap(ctx, text, w);
    for (let i = 0; i < L.length; i++) {
      if (maxY && y + size * lh > maxY) break;
      y += size * lh;
      if (i < L.length - 1) justifyLine(ctx, L[i], xRight, y, w); else { ctx.textAlign = 'right'; ctx.fillText(L[i], xRight, y); }
    }
    return y;
  }
  function rule(ctx, x1, x2, y, w) { ctx.lineWidth = w; ctx.beginPath(); ctx.moveTo(x1, y); ctx.lineTo(x2, y); ctx.stroke(); }
  function vrule(ctx, x, y1, y2, w) { ctx.lineWidth = w; ctx.beginPath(); ctx.moveTo(x, y1); ctx.lineTo(x, y2); ctx.stroke(); }
  function dbl(ctx, x1, x2, y, s) { rule(ctx, x1, x2, y, 7 * s); rule(ctx, x1, x2, y + 14 * s, 2.5 * s); }

  /* ---------- الورق القديم ---------- */
  function paper(ctx, W, H, seed) {
    let r = seed || 7; const rnd = function () { r = (r * 16807) % 2147483647; return (r - 1) / 2147483646; };
    ctx.fillStyle = PAPER; ctx.fillRect(0, 0, W, H);
    const nw = Math.round(W / 4), nh = Math.round(H / 4), n = document.createElement('canvas');
    n.width = nw; n.height = nh; const nc = n.getContext('2d'), id = nc.createImageData(nw, nh), d = id.data;
    for (let i = 0; i < nw * nh; i++) { const v = rnd(); const a = v < 0.5 ? 0 : 1; const k = Math.floor(rnd() * 40);
      d[4 * i] = a ? 255 : 90; d[4 * i + 1] = a ? 250 : 70; d[4 * i + 2] = a ? 235 : 40; d[4 * i + 3] = k; }
    nc.putImageData(id, 0, 0);
    ctx.save(); ctx.globalAlpha = 0.55; ctx.imageSmoothingEnabled = true; ctx.drawImage(n, 0, 0, W, H); ctx.restore();
    for (let i = 0; i < 5; i++) {
      const x = rnd() * W, y = rnd() * H, rad = (0.08 + rnd() * 0.18) * W;
      const g = ctx.createRadialGradient(x, y, rad * 0.2, x, y, rad);
      g.addColorStop(0, 'rgba(150,115,60,0.10)'); g.addColorStop(0.7, 'rgba(150,115,60,0.04)'); g.addColorStop(1, 'rgba(150,115,60,0)');
      ctx.fillStyle = g; ctx.fillRect(0, 0, W, H);
    }
    const v = ctx.createRadialGradient(W / 2, H / 2, W * 0.35, W / 2, H / 2, W * 0.95);
    v.addColorStop(0, 'rgba(90,60,20,0)'); v.addColorStop(1, 'rgba(90,60,20,0.28)');
    ctx.fillStyle = v; ctx.fillRect(0, 0, W, H);
    const f = ctx.createLinearGradient(0, H * 0.5 - 30, 0, H * 0.5 + 30);
    f.addColorStop(0, 'rgba(0,0,0,0)'); f.addColorStop(0.5, 'rgba(70,50,20,0.10)'); f.addColorStop(1, 'rgba(0,0,0,0)');
    ctx.fillStyle = f; ctx.fillRect(0, H * 0.5 - 30, W, 60);
  }

  /* ---------- صورة بنمط الجرائد (رمادي + نقاط halftone خفيفة) ---------- */
  function newsPhoto(src, crop, w, h, cell) {
    const c = document.createElement('canvas'); c.width = w; c.height = h; const g = c.getContext('2d');
    g.fillStyle = '#ddd'; g.fillRect(0, 0, w, h);
    if (src) {
      const base = Math.max(w / src.width, h / src.height) * (crop ? crop.scale : 1);
      const dw = src.width * base, dh = src.height * base;
      const ox = (w - dw) / 2 + (crop ? crop.x * w : 0), oy = (h - dh) / 2 + (crop ? crop.y * h : 0);
      g.drawImage(src, ox, oy, dw, dh);
    }
    const id = g.getImageData(0, 0, w, h), p = id.data, L = new Float32Array(w * h);
    for (let i = 0; i < w * h; i++) { let v = 0.299 * p[4 * i] + 0.587 * p[4 * i + 1] + 0.114 * p[4 * i + 2]; v = (v - 128) * 1.18 + 128; L[i] = Math.max(0, Math.min(255, v)); }
    const ink = [29, 25, 20], pap = [239, 230, 210];
    for (let i = 0; i < w * h; i++) { const t = L[i] / 255; p[4 * i] = ink[0] + (pap[0] - ink[0]) * t; p[4 * i + 1] = ink[1] + (pap[1] - ink[1]) * t; p[4 * i + 2] = ink[2] + (pap[2] - ink[2]) * t; p[4 * i + 3] = 255; }
    g.putImageData(id, 0, 0);
    // طبقة نقاط halftone خفيفة فوق الصورة (لا تغيّر ملامح الوجه)
    g.save(); g.globalAlpha = 0.33; g.fillStyle = 'rgb(29,25,20)';
    const ang = Math.PI / 4, ca = Math.cos(ang), sa = Math.sin(ang), R = Math.hypot(w, h);
    for (let u = -R; u < R; u += cell) for (let v = -R; v < R; v += cell) {
      const x = w / 2 + u * ca - v * sa, y = h / 2 + u * sa + v * ca;
      if (x < 0 || y < 0 || x >= w || y >= h) continue;
      const lum = L[(y | 0) * w + (x | 0)] / 255, rad = (1 - lum) * cell * 0.62;
      if (rad > 0.4) { g.beginPath(); g.arc(x, y, rad, 0, 6.2832); g.fill(); }
    }
    g.restore();
    return c;
  }

  /* ---------- NewspaperRenderer ---------- */
  function NewspaperRenderer() {}
  NewspaperRenderer.prototype.render = function (opts) {
    const W = 2480, H = 3508, s = 1, M = 150;
    const cv = opts.canvas || document.createElement('canvas'); cv.width = W; cv.height = H;
    const ctx = cv.getContext('2d'); const T = NewspaperTemplate; const sel = opts.variant || 0;
    const art = opts.art;
    paper(ctx, W, H, 11 + sel);
    ctx.fillStyle = INK; ctx.strokeStyle = INK; ctx.direction = 'rtl'; ctx.textBaseline = 'alphabetic';

    // شريط علوي
    let y = 120;
    ctx.font = '700 40px CairoJ'; ctx.textAlign = 'right'; ctx.fillText(T.subtitle, W - M, y + 20);
    ctx.textAlign = 'left'; ctx.fillText('العدد التذكاري', M, y + 20);
    y += 50; rule(ctx, M, W - M, y, 3);

    // الأذنان + اسم الجريدة
    y += 30;
    const earW = 330, earH = 230;
    ctx.lineWidth = 4; ctx.strokeRect(W - M - earW, y + 20, earW, earH); ctx.lineWidth = 1.5; ctx.strokeRect(W - M - earW + 12, y + 32, earW - 24, earH - 24);
    ctx.strokeRect(M, y + 20, earW, earH); ctx.lineWidth = 4; ctx.strokeRect(M, y + 20, earW, earH);
    ctx.lineWidth = 1.5; ctx.strokeRect(M + 12, y + 32, earW - 24, earH - 24);
    ctx.textAlign = 'center'; ctx.font = '700 58px AmiriJ'; ctx.fillText(T.edition, W - M - earW / 2, y + 125);
    ctx.font = '700 34px CairoJ'; ctx.fillText('★ ★ ★', W - M - earW / 2, y + 195);
    ctx.save(); ctx.direction = 'ltr'; ctx.font = '700 40px CairoJ'; ctx.fillText('BERRAH', M + earW / 2, y + 115); ctx.fillText('SCHOOL', M + earW / 2, y + 165);
    ctx.font = '700 26px CairoJ'; ctx.fillText('berrah.app', M + earW / 2, y + 215); ctx.restore(); ctx.direction = 'rtl';
    ctx.font = '700 270px AmiriJ'; ctx.textAlign = 'center'; ctx.fillText(T.masthead, W / 2, y + 215);
    y += 330;

    // خط التاريخ
    dbl(ctx, M, W - M, y, 1);
    y += 24;
    ctx.font = '700 40px CairoJ'; ctx.textAlign = 'right'; ctx.fillText(dateStr(opts.date || new Date()), W - M, y + 50);
    ctx.textAlign = 'center'; ctx.fillText('ذكرى سنة الدراسة · BERRAH SCHOOL', W / 2, y + 50);
    ctx.textAlign = 'left'; ctx.fillText('الثمن: ابتسامة', M, y + 50);
    y += 78; rule(ctx, M, W - M, y, 2.5); rule(ctx, M, W - M, y + 10, 7);
    y += 40;

    // العنوان الرئيسي
    const hl = T.headlines[sel % T.headlines.length];
    ctx.textAlign = 'center'; ctx.font = '700 180px AmiriJ'; ctx.fillText(hl[0], W / 2, y + 175);
    ctx.font = '700 140px AmiriJ'; ctx.fillText(hl[1], W / 2, y + 385);
    y += 450;
    const name = (opts.name || '').trim();
    ctx.font = '400 54px AmiriJ';
    ctx.fillText(name ? '«' + name + '» في صورة تذكارية من أيام الدراسة' : 'صورة تذكارية من أيام الدراسة في BERRAH SCHOOL', W / 2, y + 40);
    y += 80; rule(ctx, M + 400, W - M - 400, y, 2.5);
    y += 40;

    // الأعمدة + الصورة
    const top = y, gut = 50, colW = 520, photoW = W - 2 * M - 2 * colW - 4 * gut, photoX = M + colW + 2 * gut, photoH = Math.round(photoW * 1.12);
    const photo = newsPhoto(opts.photo, opts.crop, photoW, photoH, 12);
    ctx.lineWidth = 8; ctx.strokeRect(photoX - 22, top - 22, photoW + 44, photoH + 44);
    ctx.lineWidth = 2.5; ctx.strokeRect(photoX - 10, top - 10, photoW + 20, photoH + 20);
    ctx.drawImage(photo, photoX, top);
    ctx.font = '400 40px AmiriJ'; ctx.textAlign = 'center';
    ctx.fillText(name ? name + ' — صورة تذكارية' : 'صورة تذكارية — BERRAH SCHOOL', photoX + photoW / 2, top + photoH + 85);
    const bottomCols = top + photoH + 110;
    vrule(ctx, photoX - gut - 2, top, bottomCols, 2);
    vrule(ctx, photoX + photoW + gut + 2, top, bottomCols, 2);

    const A = T.articles, order = [sel % A.length, (sel + 1) % A.length, (sel + 2) % A.length, (sel + 3) % A.length];
    function article(a, xR, yy, maxY) {
      ctx.font = '700 66px AmiriJ'; ctx.textAlign = 'right';
      const tl = wrap(ctx, a.t, colW); for (const l of tl) { yy += 76; ctx.fillText(l, xR, yy); }
      yy += 18; rule(ctx, xR - colW, xR, yy, 2.5); yy += 6;
      return para(ctx, a.b, xR, yy, colW, 44, 1.6, maxY);
    }
    const rX = W - M, lX = M + colW;
    let ry = article(A[order[0]], rX, top - 30, bottomCols);
    ry += 40; rule(ctx, rX - colW + 80, rX - 80, ry, 1.5); ry += 10;
    article(A[order[1]], rX, ry, bottomCols);
    let ly = article(A[order[2]], lX, top - 30, bottomCols);
    ly += 40; rule(ctx, lX - colW + 80, lX - 80, ly, 1.5); ly += 10;
    // صندوق اقتباس في العمود الأيسر
    const q = T.quotes[sel % T.quotes.length];
    ly += 30; const qTop = ly;
    ctx.font = '700 150px AmiriJ'; ctx.textAlign = 'center'; ctx.fillText('»', lX - colW / 2, ly + 120);
    ly = para(ctx, q[0], lX - 20, ly + 140, colW - 40, 50, 1.55, bottomCols - 80);
    ctx.font = '700 38px CairoJ'; ctx.textAlign = 'center'; ly += 70; ctx.fillText('— ' + q[1], lX - colW / 2, ly);
    ctx.lineWidth = 3; ctx.strokeRect(lX - colW, qTop, colW, ly - qTop + 40);

    // شريط الرسوم المنقوشة
    y = bottomCols + 30; dbl(ctx, M, W - M, y, 1); y += 40;
    const bandH = 250, keys = ['books', 'globe', 'flask', 'atom', 'telescope', 'pendulum'];
    const slot = (W - 2 * M) / keys.length;
    keys.forEach(function (k, i) {
      const im = art && art[k]; if (!im) return;
      const vb = im.width / im.height, hh = bandH - 40, ww = Math.min(slot - 40, hh * vb);
      const cx = W - M - slot * i - slot / 2;
      ctx.drawImage(im, cx - ww / 2, y + 10, ww, ww / vb);
    });
    ctx.save(); ctx.direction = 'ltr'; ctx.font = 'italic 400 44px AmiriJ'; ctx.globalAlpha = 0.85; ctx.textAlign = 'center';
    T.equations.forEach(function (e, i) { ctx.fillText(e, M + (W - 2 * M) * (i + 0.5) / T.equations.length, y + bandH + 20); });
    ctx.restore(); ctx.direction = 'rtl';
    y += bandH + 55; rule(ctx, M, W - M, y, 2.5);

    // صف سفلي: مقال + اقتباسان
    y += 30;
    const bW = (W - 2 * M - 2 * gut) / 3, bot = H - 250;
    const a4 = A[order[3]];
    ctx.font = '700 60px AmiriJ'; ctx.textAlign = 'right'; ctx.fillText(a4.t, W - M, y + 70);
    rule(ctx, W - M - bW, W - M, y + 92, 2.5);
    para(ctx, a4.b, W - M, y + 100, bW, 38, 1.55, bot);
    [T.quotes[(sel + 1) % T.quotes.length], T.quotes[(sel + 2) % T.quotes.length]].forEach(function (qq, i) {
      const xR = W - M - (bW + gut) * (i + 1);
      vrule(ctx, xR + gut / 2, y + 10, bot, 2);
      ctx.font = '700 46px CairoJ'; ctx.textAlign = 'center'; ctx.fillText(i ? 'من أقوال العلماء' : 'حكمة العدد', xR - bW / 2, y + 66);
      const yy = para(ctx, '«' + qq[0] + '»', xR - 30, y + 110, bW - 60, 46, 1.55, bot - 60);
      ctx.font = '700 38px CairoJ'; ctx.textAlign = 'center'; ctx.fillText('— ' + qq[1], xR - bW / 2, Math.min(yy + 70, bot - 10));
    });

    // التذييل
    dbl(ctx, M, W - M, H - 220, 1);
    ctx.save(); ctx.direction = 'ltr'; ctx.textAlign = 'center'; ctx.font = '700 58px CairoJ'; ctx.fillText(T.footer, W / 2, H - 120); ctx.restore();
    return cv;
  };

  /* نسخة قصص إنستغرام 1080×1920 */
  NewspaperRenderer.prototype.story = function (paperCanvas) {
    const c = document.createElement('canvas'); c.width = 1080; c.height = 1920; const g = c.getContext('2d');
    g.fillStyle = '#0D1B2A'; g.fillRect(0, 0, 1080, 1920);
    const w = 1000, h = Math.round(w * paperCanvas.height / paperCanvas.width), x = 40, y = Math.round((1920 - h) / 2) + 20;
    g.save(); g.shadowColor = 'rgba(0,0,0,0.6)'; g.shadowBlur = 40; g.shadowOffsetY = 12; g.fillStyle = '#000'; g.fillRect(x, y, w, h); g.restore();
    g.drawImage(paperCanvas, x, y, w, h);
    g.direction = 'rtl'; g.textAlign = 'center'; g.fillStyle = '#E8B54A'; g.font = '700 64px AmiriJ'; g.fillText('جريدتي التذكارية', 540, y - 60);
    g.fillStyle = '#ffffff'; g.font = '700 34px CairoJ'; g.save(); g.direction = 'ltr'; g.fillText('BERRAH SCHOOL — berrah.app', 540, y + h + 80); g.restore();
    return c;
  };

  global.NewspaperTemplate = NewspaperTemplate;
  global.NewspaperRenderer = NewspaperRenderer;
  global.NewspaperAssets = { loadArt: loadArt, fontsReady: fontsReady };
})(window);
