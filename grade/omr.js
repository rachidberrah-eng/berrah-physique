// Berrah School answer-sheet reader (runs fully in the browser, no upload).
// Finds the 4 corner squares, maps sheet millimetres to photo pixels with a homography,
// reads the QR (student) and measures how dark each bubble is.
'use strict';
const OMR = (() => {
  const S = { page:[210,297], markers:[[15,15],[195,15],[15,282],[195,282]], marker_size:12, qr:[24,30,30],
    rows:10, row_y0:100, row_dy:16,
    cols:[{first:1,bub_x:[172,160,148,136]},{first:11,bub_x:[82,70,58,46]}], bub_r:4 };

  function toGray(img, maxDim){
    const sc = Math.min(1, maxDim / Math.max(img.width, img.height));
    const w = Math.round(img.width*sc), h = Math.round(img.height*sc);
    const c = document.createElement('canvas'); c.width = w; c.height = h;
    const x = c.getContext('2d', { willReadFrequently:true }); x.drawImage(img, 0, 0, w, h);
    const d = x.getImageData(0, 0, w, h).data, g = new Uint8ClampedArray(w*h);
    for (let i = 0, j = 0; i < g.length; i++, j += 4) g[i] = (d[j]*299 + d[j+1]*587 + d[j+2]*114) / 1000;
    return { g, w, h, canvas:c };
  }
  // dark = darker than the local mean of a large window minus an offset (copes with shadows)
  function darkMask(G){
    const { g, w, h } = G, I = new Float64Array((w+1)*(h+1));
    for (let y = 0; y < h; y++){ let s = 0; for (let x = 0; x < w; x++){ s += g[y*w+x]; I[(y+1)*(w+1)+x+1] = I[y*(w+1)+x+1] + s; } }
    const r = Math.max(8, Math.round(Math.min(w, h) * 0.07)), m = new Uint8Array(w*h);
    for (let y = 0; y < h; y++){ const y0 = Math.max(0, y-r), y1 = Math.min(h, y+r+1);
      for (let x = 0; x < w; x++){ const x0 = Math.max(0, x-r), x1 = Math.min(w, x+r+1);
        const s = I[y1*(w+1)+x1] - I[y0*(w+1)+x1] - I[y1*(w+1)+x0] + I[y0*(w+1)+x0];
        m[y*w+x] = g[y*w+x] < s/((y1-y0)*(x1-x0)) * 0.6 ? 1 : 0; } }
    return m;
  }
  function blobs(m, w, h){
    const lab = new Int32Array(w*h), out = [], st = new Int32Array(w*h); let n = 0;
    for (let i = 0; i < w*h; i++){ if (!m[i] || lab[i]) continue; n++;
      let sp = 0, area = 0, x0 = w, x1 = 0, y0 = h, y1 = 0, sx = 0, sy = 0; st[sp++] = i; lab[i] = n;
      while (sp){ const p = st[--sp], x = p % w, y = (p - x) / w; area++; sx += x; sy += y;
        if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y;
        if (x > 0 && m[p-1] && !lab[p-1]){ lab[p-1] = n; st[sp++] = p-1; }
        if (x < w-1 && m[p+1] && !lab[p+1]){ lab[p+1] = n; st[sp++] = p+1; }
        if (y > 0 && m[p-w] && !lab[p-w]){ lab[p-w] = n; st[sp++] = p-w; }
        if (y < h-1 && m[p+w] && !lab[p+w]){ lab[p+w] = n; st[sp++] = p+w; } }
      const bw = x1-x0+1, bh = y1-y0+1;
      out.push({ area, bw, bh, cx: sx/area, cy: sy/area, fill: area/(bw*bh), ar: bw/bh }); }
    return out;
  }
  function findMarkers(G){
    const { w, h } = G, md = Math.min(w, h);
    const c = blobs(darkMask(G), w, h).filter(b => b.fill > 0.78 && b.ar > 0.6 && b.ar < 1.6 && Math.max(b.bw, b.bh) > md*0.025 && Math.max(b.bw, b.bh) < md*0.14);
    if (c.length < 4) return null;
    // four candidates that best fit the corners of the sheet, by sums/differences of coordinates
    const pick = f => c.reduce((a, b) => f(b) > f(a) ? b : a);
    const tl = pick(b => -(b.cx + b.cy)), br = pick(b => b.cx + b.cy), tr = pick(b => b.cx - b.cy), bl = pick(b => b.cy - b.cx);
    if (new Set([tl, tr, bl, br]).size < 4) return null;
    return [tl, tr, bl, br].map(b => [b.cx, b.cy]);
  }
  // homography from 4 point pairs (src mm -> dst px)
  function homography(src, dst){
    const A = [], B = [];
    for (let i = 0; i < 4; i++){ const [x, y] = src[i], [u, v] = dst[i];
      A.push([x, y, 1, 0, 0, 0, -u*x, -u*y]); B.push(u); A.push([0, 0, 0, x, y, 1, -v*x, -v*y]); B.push(v); }
    for (let i = 0; i < 8; i++){ let p = i; for (let k = i+1; k < 8; k++) if (Math.abs(A[k][i]) > Math.abs(A[p][i])) p = k;
      [A[i], A[p]] = [A[p], A[i]]; [B[i], B[p]] = [B[p], B[i]];
      for (let k = 0; k < 8; k++) if (k !== i){ const f = A[k][i] / A[i][i]; for (let j = i; j < 8; j++) A[k][j] -= f*A[i][j]; B[k] -= f*B[i]; } }
    const H = B.map((b, i) => b / A[i][i]); H.push(1);
    return (x, y) => { const d = H[6]*x + H[7]*y + 1; return [(H[0]*x + H[1]*y + H[2]) / d, (H[3]*x + H[4]*y + H[5]) / d]; };
  }
  const px = (G, x, y) => { x = Math.round(x); y = Math.round(y); return (x < 0 || y < 0 || x >= G.w || y >= G.h) ? 255 : G.g[y*G.w + x]; };
  // rectified grayscale crop of a sheet area (mm) -> ImageData for jsQR
  function crop(G, map, x0, y0, wmm, hmm, ppm){
    const W = Math.round(wmm*ppm), Hh = Math.round(hmm*ppm), out = new Uint8ClampedArray(W*Hh*4);
    for (let j = 0; j < Hh; j++) for (let i = 0; i < W; i++){ const [u, v] = map(x0 + i/ppm, y0 + j/ppm), k = (j*W+i)*4, val = px(G, u, v);
      out[k] = out[k+1] = out[k+2] = val; out[k+3] = 255; }
    return { data: out, width: W, height: Hh };
  }
  function read(img, nq){
    const G = toGray(img, 1600), mk = findMarkers(G);
    if (!mk) return { error: 'markers' };
    const map = homography(S.markers, mk);
    // paper white: brightest typical value between the rows
    const white = []; for (let k = 0; k < 40; k++){ const [u, v] = map(100 + (k % 10), 92 + Math.floor(k/10)*0.5); white.push(px(G, u, v)); }
    white.sort((a, b) => a - b); const W = white[Math.floor(white.length*0.7)] || 230;
    const answers = [], fills = [];
    for (const col of S.cols) for (let i = 0; i < S.rows; i++){
      const q = col.first + i; if (q > nq) continue; const y = S.row_y0 + i*S.row_dy;
      const f = col.bub_x.map(x => { let dark = 0, n = 0; const r = S.bub_r*0.62;
        for (let a = -r; a <= r; a += r/4) for (let b = -r; b <= r; b += r/4){ if (a*a + b*b > r*r) continue;
          const [u, v] = map(x + a, y + b); if (px(G, u, v) < W*0.55) dark++; n++; }
        return dark / n; });
      fills[q-1] = f;
      const order = f.map((v, k) => [v, k]).sort((a, b) => b[0] - a[0]);
      answers[q-1] = order[0][0] < 0.35 ? '' : order[1][0] > 0.35 && order[1][0] > order[0][0]*0.6 ? '*' : 'ABCD'[order[0][1]];
    }
    let student = null;
    if (window.jsQR){ const qc = crop(G, map, S.qr[0]-3, S.qr[1]-3, S.qr[2]+6, S.qr[2]+6, 6), r = jsQR(qc.data, qc.width, qc.height);
      if (r && /^BS\|/.test(r.data)){ const p = r.data.split('|'); student = { code: p[1], name: p.slice(2).join('|') }; } }
    return { answers, fills, student, map, G, S };
  }
  return { read, S };
})();
