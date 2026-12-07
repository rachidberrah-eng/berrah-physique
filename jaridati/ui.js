/* جريدتي التذكارية — CameraCapture, PhotoUploader, PhotoCropper, NewspaperPreview, ExportControls */
(function () {
  'use strict';
  const $ = function (id) { return document.getElementById(id); };
  const steps = ['s-start', 's-cam', 's-crop', 's-load', 's-done'];
  function go(id) { steps.forEach(function (s) { $(s).classList.toggle('on', s === id); }); window.scrollTo(0, 0); }
  function showErr(el, msg) { el.textContent = msg; el.classList.add('on'); }
  function clearErr(el) { el.textContent = ''; el.classList.remove('on'); }

  /* ---------- حالة مؤقتة في الذاكرة فقط ---------- */
  const state = { img: null, url: null, crop: { scale: 1, x: 0, y: 0 }, paper: null, variant: 0 };

  /* ---------- CameraCapture ---------- */
  const CameraCapture = {
    stream: null,
    open: function () {
      clearErr($('e-start'));
      if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
        showErr($('e-start'), 'الكاميرا غير متاحة في هذا المتصفح. اختر صورة من الهاتف بدلا منها.'); return;
      }
      navigator.mediaDevices.getUserMedia({ video: { facingMode: 'user', width: { ideal: 1920 }, height: { ideal: 1920 } }, audio: false })
        .then(function (s) {
          CameraCapture.stream = s; const v = $('video'); v.srcObject = s;
          v.play().catch(function () {}); go('s-cam');
        })
        .catch(function (e) {
          const m = (e && e.name === 'NotAllowedError') ? 'لم يُسمح باستعمال الكاميرا. يمكنك السماح بها من إعدادات المتصفح، أو اختيار صورة من الهاتف.' : 'تعذّر تشغيل الكاميرا. اختر صورة من الهاتف بدلا منها.';
          showErr($('e-start'), m);
        });
    },
    stop: function () {
      if (CameraCapture.stream) { CameraCapture.stream.getTracks().forEach(function (t) { t.stop(); }); CameraCapture.stream = null; }
      $('video').srcObject = null;
    },
    shoot: function () {
      const v = $('video'); if (!v.videoWidth) return;
      const c = document.createElement('canvas'); c.width = v.videoWidth; c.height = v.videoHeight;
      const g = c.getContext('2d'); g.translate(c.width, 0); g.scale(-1, 1); g.drawImage(v, 0, 0);
      CameraCapture.stop();
      c.toBlob(function (b) { PhotoUploader.fromBlob(b); }, 'image/jpeg', 0.95);
    }
  };

  /* ---------- PhotoUploader ---------- */
  const PhotoUploader = {
    pick: function () { clearErr($('e-start')); $('file').value = ''; $('file').click(); },
    fromBlob: function (blob) {
      if (!blob || !/^image\//.test(blob.type || 'image/')) { showErr($('e-start'), 'الملف ليس صورة. اختر صورة أخرى.'); go('s-start'); return; }
      PhotoUploader.release();
      state.url = URL.createObjectURL(blob);
      const im = new Image();
      im.onload = function () { state.img = im; state.crop = { scale: 1, x: 0, y: 0 }; $('zoom').value = 1; go('s-crop'); PhotoCropper.draw(); };
      im.onerror = function () { showErr($('e-start'), 'تعذّرت قراءة الصورة. جرّب صورة أخرى.'); go('s-start'); };
      im.src = state.url;
    },
    release: function () { if (state.url) { URL.revokeObjectURL(state.url); state.url = null; } state.img = null; }
  };

  /* ---------- PhotoCropper (سحب + تكبير بالشريط أو بإصبعين) ---------- */
  const PhotoCropper = {
    cv: $('cropcv'), pts: new Map(), last: null, pinch: null,
    size: function () { const r = $('cropbox').getBoundingClientRect(); const dpr = Math.min(2, window.devicePixelRatio || 1); return { w: Math.round(r.width * dpr), h: Math.round(r.height * dpr) }; },
    draw: function () {
      if (!state.img) return;
      const s = PhotoCropper.size(), c = PhotoCropper.cv; c.width = s.w; c.height = s.h;
      const g = c.getContext('2d'), im = state.img, cr = state.crop;
      const base = Math.max(s.w / im.width, s.h / im.height) * cr.scale, dw = im.width * base, dh = im.height * base;
      g.fillStyle = '#222'; g.fillRect(0, 0, s.w, s.h);
      g.filter = 'grayscale(1) contrast(1.15)';
      g.drawImage(im, (s.w - dw) / 2 + cr.x * s.w, (s.h - dh) / 2 + cr.y * s.h, dw, dh);
      g.filter = 'none';
    },
    clamp: function () {
      const s = PhotoCropper.size(), im = state.img, cr = state.crop;
      const base = Math.max(s.w / im.width, s.h / im.height) * cr.scale;
      const mx = Math.max(0, (im.width * base - s.w) / 2) / s.w, my = Math.max(0, (im.height * base - s.h) / 2) / s.h;
      cr.x = Math.max(-mx, Math.min(mx, cr.x)); cr.y = Math.max(-my, Math.min(my, cr.y));
    },
    bind: function () {
      const box = $('cropbox');
      box.addEventListener('pointerdown', function (e) { box.setPointerCapture(e.pointerId); PhotoCropper.pts.set(e.pointerId, { x: e.clientX, y: e.clientY }); PhotoCropper.pinch = null; });
      box.addEventListener('pointermove', function (e) {
        if (!PhotoCropper.pts.has(e.pointerId) || !state.img) return;
        const prev = PhotoCropper.pts.get(e.pointerId), r = box.getBoundingClientRect();
        PhotoCropper.pts.set(e.pointerId, { x: e.clientX, y: e.clientY });
        if (PhotoCropper.pts.size === 2) {
          const a = Array.from(PhotoCropper.pts.values()), d = Math.hypot(a[0].x - a[1].x, a[0].y - a[1].y);
          if (PhotoCropper.pinch) { state.crop.scale = Math.max(1, Math.min(3, state.crop.scale * d / PhotoCropper.pinch)); $('zoom').value = state.crop.scale; }
          PhotoCropper.pinch = d;
        } else {
          state.crop.x += (e.clientX - prev.x) / r.width; state.crop.y += (e.clientY - prev.y) / r.height;
        }
        PhotoCropper.clamp(); PhotoCropper.draw();
      });
      function up(e) { PhotoCropper.pts.delete(e.pointerId); if (PhotoCropper.pts.size < 2) PhotoCropper.pinch = null; }
      box.addEventListener('pointerup', up); box.addEventListener('pointercancel', up);
      $('zoom').addEventListener('input', function () { state.crop.scale = parseFloat($('zoom').value); PhotoCropper.clamp(); PhotoCropper.draw(); });
      window.addEventListener('resize', PhotoCropper.draw);
    }
  };

  /* ---------- NewspaperPreview ---------- */
  const renderer = new window.NewspaperRenderer();
  const NewspaperPreview = {
    make: function () {
      if (!state.img) { go('s-start'); return; }
      go('s-load');
      const name = $('useName').checked ? $('name').value.trim() : '';
      Promise.all([window.NewspaperAssets.fontsReady(), window.NewspaperAssets.loadArt()]).then(function (r) {
        return new Promise(function (res) { setTimeout(function () { res(r[1]); }, 30); });
      }).then(function (art) {
        state.paper = renderer.render({ photo: state.img, crop: { scale: state.crop.scale, x: state.crop.x, y: state.crop.y }, name: name, art: art, variant: state.variant, date: new Date() });
        state.variant++;
        $('out').src = state.paper.toDataURL('image/jpeg', 0.85);
        clearErr($('e-done')); go('s-done');
      }).catch(function () { showErr($('e-start'), 'حدث خطأ أثناء إنشاء الجريدة. أعد المحاولة.'); go('s-start'); });
    }
  };

  /* ---------- ExportControls ---------- */
  function fname(ext) { const d = new Date(); return 'jaridati-berrah-' + d.getFullYear() + (d.getMonth() + 1) + d.getDate() + '.' + ext; }
  function download(blob, name) { const u = URL.createObjectURL(blob), a = document.createElement('a'); a.href = u; a.download = name; document.body.appendChild(a); a.click(); a.remove(); setTimeout(function () { URL.revokeObjectURL(u); }, 4000); }
  function toBlob(c, type, q) { return new Promise(function (res) { c.toBlob(res, type, q); }); }
  const ExportControls = {
    png: function () { toBlob(state.paper, 'image/png').then(function (b) { download(b, fname('png')); }); },
    jpg: function () { toBlob(state.paper, 'image/jpeg', 0.92).then(function (b) { download(b, fname('jpg')); }); },
    story: function () { toBlob(renderer.story(state.paper), 'image/jpeg', 0.92).then(function (b) { download(b, 'story-' + fname('jpg')); }); },
    pdf: function () {
      if (!window.jspdf) { showErr($('e-done'), 'مكتبة PDF لم تُحمَّل بعد. أعد المحاولة بعد لحظة.'); return; }
      const pdf = new window.jspdf.jsPDF({ unit: 'mm', format: 'a4', compress: true });
      pdf.addImage(state.paper.toDataURL('image/jpeg', 0.92), 'JPEG', 0, 0, 210, 297);
      download(pdf.output('blob'), fname('pdf'));
    },
    askShare: function () { $('m-share').classList.add('on'); },
    share: function () {
      $('m-share').classList.remove('on');
      toBlob(state.paper, 'image/jpeg', 0.92).then(function (b) {
        const f = new File([b], fname('jpg'), { type: 'image/jpeg' });
        if (navigator.canShare && navigator.canShare({ files: [f] })) {
          navigator.share({ files: [f], title: 'جريدتي التذكارية', text: 'BERRAH SCHOOL — berrah.app' }).catch(function () {});
        } else { download(b, fname('jpg')); showErr($('e-done'), 'المشاركة المباشرة غير مدعومة في هذا المتصفح؛ حُمّلت الجريدة لتشاركها بنفسك.'); }
      });
    },
    wipe: function () {
      CameraCapture.stop(); PhotoUploader.release();
      if (state.paper) { state.paper.width = state.paper.height = 0; state.paper = null; }
      $('out').removeAttribute('src'); const c = PhotoCropper.cv; c.width = c.height = 0;
      $('useName').checked = false; $('name').value = ''; $('name').disabled = true;
      go('s-start');
    }
  };

  /* ---------- الربط ---------- */
  $('b-cam').onclick = CameraCapture.open;
  $('b-pick').onclick = PhotoUploader.pick;
  $('file').onchange = function (e) { const f = e.target.files[0]; if (f) PhotoUploader.fromBlob(f); };
  $('b-shot').onclick = CameraCapture.shoot;
  $('b-camclose').onclick = function () { CameraCapture.stop(); go('s-start'); };
  $('useName').onchange = function () { $('name').disabled = !this.checked; if (this.checked) $('name').focus(); };
  $('b-make').onclick = NewspaperPreview.make;
  $('b-del1').onclick = ExportControls.wipe; $('b-del2').onclick = ExportControls.wipe;
  $('b-dl').onclick = ExportControls.png; $('b-jpg').onclick = ExportControls.jpg; $('b-pdf').onclick = ExportControls.pdf; $('b-story').onclick = ExportControls.story;
  $('b-share').onclick = ExportControls.askShare; $('m-yes').onclick = ExportControls.share; $('m-no').onclick = function () { $('m-share').classList.remove('on'); };
  $('b-retry').onclick = function () { if (state.img) { go('s-crop'); PhotoCropper.draw(); } else go('s-start'); };
  document.addEventListener('visibilitychange', function () { if (document.hidden) CameraCapture.stop(); });
  window.addEventListener('pagehide', function () { CameraCapture.stop(); });
  PhotoCropper.bind();
  window.NewspaperAssets.loadArt(); window.NewspaperAssets.fontsReady();
})();
