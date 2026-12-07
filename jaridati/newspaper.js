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
    const list = ['700 80px AmiriJ', '400 40px AmiriJ', '700 40px CairoJ', '900 40px CairoJ'];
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
    const W = 2480, H = 3508, M = 120;
    const RED = '#C8102E', NAVY = '#0D1B2A', GOLD = '#E8B54A', TXT = '#16181d', GREY = '#5a6270';
    const cv = opts.canvas || document.createElement('canvas'); cv.width = W; cv.height = H;
    const ctx = cv.getContext('2d'); const T = NewspaperTemplate; const sel = opts.variant || 0, art = opts.art || {};
    const name = (opts.name || '').trim(), d = opts.date || new Date();
    // ورق الجرائد: أبيض مائل قليلا + حبيبات خفيفة
    ctx.fillStyle = '#f8f6f1'; ctx.fillRect(0, 0, W, H);
    (function grain() { const nw = 620, nh = 877, n = document.createElement('canvas'); n.width = nw; n.height = nh; const g = n.getContext('2d'), id = g.createImageData(nw, nh), p = id.data;
      for (let i = 0; i < nw * nh; i++) { const v = Math.random() < 0.5 ? 0 : 255; p[4 * i] = p[4 * i + 1] = p[4 * i + 2] = v; p[4 * i + 3] = Math.random() * 14; }
      g.putImageData(id, 0, 0); ctx.drawImage(n, 0, 0, W, H); })();
    ctx.direction = 'rtl'; ctx.textBaseline = 'alphabetic';
    const F = function (w, s, f) { return w + ' ' + s + 'px ' + (f || 'CairoJ'); };
    function txt(t, x, y, font, color, align) { ctx.font = font; ctx.fillStyle = color; ctx.textAlign = align || 'right'; ctx.fillText(t, x, y); }
    function box(x, y, w, h, c) { ctx.fillStyle = c; ctx.fillRect(x, y, w, h); }
    function paraC(t, xR, y, w, size, lh, color, maxY, font) { ctx.fillStyle = color; ctx.font = font || F('400', size, 'AmiriJ'); const L = wrap(ctx, t, w);
      for (let i = 0; i < L.length; i++) { if (maxY && y + size * lh > maxY) break; y += size * lh; const cut = maxY && i < L.length - 1 && y + size * lh > maxY; if (cut) { ctx.textAlign = 'right'; ctx.fillText(L[i].replace(/[،,.؛]?$/, '') + '…', xR, y); break; } if (i < L.length - 1) justifyLine(ctx, L[i], xR, y, w); else { ctx.textAlign = 'right'; ctx.fillText(L[i], xR, y); } } return y; }
    function icon(k, cx, cy, r) { ctx.fillStyle = '#ffffff'; ctx.beginPath(); ctx.arc(cx, cy, r, 0, 6.2832); ctx.fill(); const im = art[k]; if (!im) return; const vb = im.width / im.height, s = r * 1.3, w = vb >= 1 ? s : s * vb, h = vb >= 1 ? s / vb : s; ctx.drawImage(im, cx - w / 2, cy - h / 2, w, h); }

    // 1) شريط العناوين العلوية
    const teas = [[RED, '#ffffff', '#ffd9de', 'ملف خاص', 'كيف تحضّر للبكالوريا بثقة؟', 'books'], [NAVY, '#ffffff', GOLD, 'علوم', 'الفيزياء لغة الكون', 'atom'], [GOLD, NAVY, '#7a4f06', 'حكمة العدد', 'العلماء يتكلّمون إليك', 'telescope']];
    const tw = (W - 2 * M - 60) / 3, ty = 80, th = 250;
    teas.forEach(function (t, i) { const xR = W - M - i * (tw + 30); box(xR - tw, ty, tw, th, t[0]);
      icon(t[5], xR - tw + 135, ty + th / 2, 100);
      txt(t[3], xR - 35, ty + 75, F('700', 40), t[2]);
      ctx.font = F('900', 56); const L = wrap(ctx, t[4], tw - 300); L.slice(0, 2).forEach(function (l, j) { txt(l, xR - 35, ty + 150 + j * 70, F('900', 56), t[1]); }); });

    // 2) الترويسة
    const my = 380, mh = 330, bw = 1080;
    box(W - M - bw, my, bw, mh, RED);
    txt('جريدة', W - M - bw + 50, my + 95, F('900', 72), '#ffffff', 'left');
    txt('براح', W - M - 60, my + 250, F('900', 250), '#ffffff');
    box(W - M - bw, my + mh - 18, bw, 18, NAVY);
    const lx = W - M - bw - 60;
    txt('يومية تعليمية · إصدار تذكاري خاص', lx, my + 70, F('900', 54), NAVY);
    txt(DAYS[d.getDay()] + ' ' + d.getDate() + ' ' + MONTHS[d.getMonth()] + ' ' + d.getFullYear() + ' م', lx, my + 150, F('700', 46), TXT);
    let hij = ''; try { hij = new Intl.DateTimeFormat('ar-DZ-u-ca-islamic-umalqura', { day: 'numeric', month: 'long', year: 'numeric' }).format(d); } catch (e) {}
    if (hij) txt(hij, lx, my + 215, F('700', 40), GREY);
    txt('العدد التذكاري · الثمن: 20 دج', lx, my + 285, F('700', 40), TXT);
    ctx.save(); ctx.translate(M + 170, my + 165); ctx.rotate(-0.12); ctx.strokeStyle = RED; ctx.lineWidth = 8; ctx.strokeRect(-150, -70, 300, 140); ctx.lineWidth = 3; ctx.strokeRect(-136, -56, 272, 112);
    ctx.textAlign = 'center'; ctx.fillStyle = RED; ctx.font = F('900', 52); ctx.fillText('طبعة خاصة', 0, 20); ctx.restore();

    // 3) شريط الأقسام
    const ny = my + mh + 25; box(M, ny, W - 2 * M, 80, NAVY);
    const secs = ['الصفحة الأولى', 'تعليم', 'علوم', 'بكالوريا', 'مجتمع', 'تكنولوجيا', 'ثقافة'];
    const sw = (W - 2 * M) / secs.length;
    secs.forEach(function (s, i) { const cx = W - M - sw * i - sw / 2; txt(s, cx, ny + 55, F('700', 38), i === 0 ? GOLD : '#ffffff', 'center'); if (i) { box(W - M - sw * i - 1, ny + 18, 2, 44, 'rgba(232,181,74,0.6)'); } });

    // 4) العنوان الرئيسي
    let y = ny + 120;
    ctx.font = F('900', 46); const kw = ctx.measureText('ملف خاص').width + 60;
    box(W - M - kw, y, kw, 76, RED); txt('ملف خاص', W - M - 30, y + 55, F('900', 46), '#ffffff');
    const hl = T.headlines[sel % T.headlines.length];
    txt('عدد تذكاري خاص بطلبة BERRAH SCHOOL', W - M - kw - 30, y + 58, F('700', 46), GREY);
    y += 76;
    [hl[0], hl[1]].forEach(function (l, j) { ctx.font = F('900', 170); let fs = 170; while (ctx.measureText(l).width > W - 2 * M && fs > 100) { fs -= 10; ctx.font = F('900', fs); } y += 200; txt(l, W - M, y, F('900', fs), j ? RED : TXT); });
    y += 30; box(W - M - 300, y, 300, 10, RED); y += 20;
    y = paraC(name ? '«' + name + '» على الصفحة الأولى في عدد تذكاري خاص من أيام الدراسة في BERRAH SCHOOL.' : 'عدد تذكاري خاص من أيام الدراسة في BERRAH SCHOOL، يحتفي بطالب العلم وبالمثابرة على طريق النجاح.', W - M, y, W - 2 * M, 54, 1.5, GREY);
    y += 50;

    // 5) الصورة + العمود الجانبي
    const pw = 1300, ph = 1240, px = W - M - pw, top = y;
    const ph0 = document.createElement('canvas'); ph0.width = pw; ph0.height = ph; const pg = ph0.getContext('2d');
    pg.fillStyle = '#ccd'; pg.fillRect(0, 0, pw, ph);
    if (opts.photo) { const src = opts.photo, cr = opts.crop, base = Math.max(pw / src.width, ph / src.height) * (cr ? cr.scale : 1), dw = src.width * base, dh = src.height * base;
      pg.drawImage(src, (pw - dw) / 2 + (cr ? cr.x * pw : 0), (ph - dh) / 2 + (cr ? cr.y * ph : 0), dw, dh); }
    const pid = pg.getImageData(0, 0, pw, ph), pp = pid.data;
    for (let i = 0; i < pw * ph; i++) { for (let c = 0; c < 3; c++) { let v = pp[4 * i + c]; v = (v - 128) * 1.06 + 128 + (Math.random() - 0.5) * 10; pp[4 * i + c] = v < 0 ? 0 : v > 255 ? 255 : v; } }
    pg.putImageData(pid, 0, 0);
    ctx.drawImage(ph0, px, top);
    if (name) { ctx.font = F('900', 52); const nw = ctx.measureText(name).width + 70; box(px + pw - nw - 30, top + ph - 120, nw, 86, RED); txt(name, px + pw - 65, top + ph - 58, F('900', 52), '#ffffff'); }
    box(px, top + ph, pw, 90, NAVY);
    txt(name ? name + ' — صورة تذكارية من أيام الدراسة' : 'صورة تذكارية من أيام الدراسة — BERRAH SCHOOL', W - M - 30, top + ph + 60, F('700', 40), '#ffffff');
    const colR = px - 50, colW = colR - M, colBottom = top + ph + 90;
    box(M, top, colW, 90, RED); txt('أخبار قصيرة', colR - 30, top + 63, F('900', 52), '#ffffff');
    const briefs = [['المراجعة المنتظمة', 'ساعة كل يوم أنفع من سهرة طويلة قبل الامتحان.'], ['النوم والتركيز', 'النوم الكافي يقوّي الذاكرة ويرفع التركيز في القسم.'], ['تمرين اليوم', 'حلّ تمرينا واحدا كل يوم، ثم صحّحه بنفسك.'], ['اسأل دائما', 'السؤال نصف العلم؛ لا تتردّد في طرح ما لم تفهمه.']];
    let sy = top + 110;
    briefs.forEach(function (b, i) { box(colR - 22, sy + 22, 22, 22, RED); txt(b[0], colR - 45, sy + 46, F('900', 46), TXT);
      sy = paraC(b[1], colR - 45, sy + 50, colW - 45, 42, 1.5, GREY); sy += 26; if (i < briefs.length - 1) { box(M, sy, colW, 2, '#d6d2c8'); sy += 20; } });
    const q = T.quotes[sel % T.quotes.length], qy = Math.max(sy + 20, colBottom - 430);
    box(M, qy, colW, colBottom - qy, NAVY);
    txt('حكمة العدد', colR - 40, qy + 70, F('900', 44), GOLD);
    let qe = paraC('«' + q[0] + '»', colR - 40, qy + 90, colW - 80, 52, 1.5, '#ffffff', colBottom - 80, F('700', 52, 'AmiriJ'));
    txt('— ' + q[1], colR - 40, Math.min(qe + 70, colBottom - 30), F('700', 38), GOLD);

    // 6) الصف السفلي: مقالان + الطقس في القسم
    y = colBottom + 60;
    const footY = H - 170, cw3 = (W - 2 * M - 100) / 3;
    const A = T.articles, arts = [A[sel % A.length], A[(sel + 2) % A.length]], cols = [[RED, 'تعليم'], [NAVY, 'علوم']];
    arts.forEach(function (a, i) { const xR = W - M - i * (cw3 + 50); box(xR - cw3, y, cw3, 10, cols[i][0]);
      txt(cols[i][1], xR, y + 70, F('900', 38), cols[i][0]); txt(a.t, xR, y + 145, F('900', 58), TXT);
      paraC(a.b, xR, y + 160, cw3, 40, 1.55, '#2b2f36', footY - 30);
      if (i === 0) box(xR - cw3 - 26, y + 30, 2, footY - y - 70, '#d6d2c8'); });
    const wx = M, wy = y, ww = cw3, wh = footY - y - 40;
    box(wx, wy, ww, wh, '#fff3d6'); box(wx, wy, ww, 10, GOLD);
    txt('الطقس في القسم', wx + ww - 40, wy + 80, F('900', 50), NAVY);
    const scx = wx + 170, scy = wy + 250; ctx.fillStyle = GOLD; ctx.beginPath(); ctx.arc(scx, scy, 70, 0, 6.2832); ctx.fill();
    ctx.strokeStyle = GOLD; ctx.lineWidth = 12; ctx.lineCap = 'round'; for (let k = 0; k < 8; k++) { const a = k * Math.PI / 4; ctx.beginPath(); ctx.moveTo(scx + Math.cos(a) * 95, scy + Math.sin(a) * 95); ctx.lineTo(scx + Math.cos(a) * 125, scy + Math.sin(a) * 125); ctx.stroke(); }
    txt('100°', wx + ww - 40, wy + 290, F('900', 120), RED);
    txt('درجة الحماس', wx + ww - 40, wy + 350, F('700', 38), NAVY);
    paraC('سماء صافية بالمعرفة، ورياح خفيفة من التمارين، واحتمال نجاح مرتفع جدا.', wx + ww - 40, wy + 400, ww - 80, 40, 1.55, '#2b2f36', wy + wh - 20);

    // 7) التذييل
    box(0, footY, W, H - footY, NAVY);
    ctx.save(); ctx.direction = 'ltr'; ctx.textAlign = 'center'; ctx.fillStyle = '#ffffff'; ctx.font = F('900', 60); ctx.fillText(T.footer, W / 2, footY + 105); ctx.restore();
    box(M, footY + 30, 330, 110, '#ffffff'); let bx = M + 20; let s2 = 9 + sel;
    while (bx < M + 310) { s2 = (s2 * 9301 + 49297) % 233280; const bw2 = 3 + (s2 % 4) * 3; box(bx, footY + 42, bw2, 70, '#000'); bx += bw2 + 4 + (s2 % 3) * 3; }
    ctx.save(); ctx.direction = 'ltr'; ctx.font = F('700', 20); ctx.fillStyle = '#000'; ctx.textAlign = 'center'; ctx.fillText('BERRAH · 2027', M + 165, footY + 132); ctx.restore();
    txt('ص 1', W - M, footY + 105, F('900', 52), GOLD);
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
