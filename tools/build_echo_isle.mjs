#!/usr/bin/env node
// tools/build_echo_isle.mjs
// Chuyển mã three.js "Đảo Vọng Hải (Echo Isle)" thành các file dùng cho Godot:
//   • res/assets/models/echo_isle.glb        (một GLB duy nhất: địa hình chia ô, đường băng, nhà cửa, cây cối, chi tiết)
//   • res/assets/models/echo_isle_height.bin (lưới độ cao Float32 cho cỏ, minimap, độ sâu bờ biển)
// Chạy: node tools/build_echo_isle.mjs   (không cần thư viện ngoài)
//
// Quy ước:
//   • Toạ độ gốc của mã three.js giữ nguyên trong lúc dựng, nhân S = 4 khi xuất ra thế giới Godot (mét).
//   • Cây/cụm chi tiết được gom theo ô 120 m (mỗi ô là 1 node + tối đa vài primitive theo vật liệu)
//     để Godot tự tạo Mesh LOD, tự frustum/occlusion cull và đặt visibility_range theo tên node.
//   • Đường băng mới: dải phẳng 360 m × 36 m theo trục X tại z = 54 m (tâm đảo), mặt đường cao 16.86 m.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const OUT_GLB = path.join(ROOT, 'res/assets/models/echo_isle.glb');
const OUT_HEIGHT = path.join(ROOT, 'res/assets/models/echo_isle_height.bin');

// ============================================================ Hằng số bố cục
const S = 6.5;                    // 1 đơn vị three.js = 6.5 m (phóng to đảo)
const FLAT_H = 4.2;               // cao độ gốc của dải đường băng (16.8 m)
const RUNWAY = { cx: 0.0, cz: 13.5, len: 90.0, wid: 9.0 };      // theo đơn vị gốc: 360 x 36 m
const RUNWAY_CLEAR = { x0: -48.5, x1: 48.5, z0: 4.5, z1: 22.5 }; // vùng cấm cây/đá (đơn vị gốc)
const VILLAGE_DZ = -10.0;         // dời làng lên bắc để nhường chỗ đường băng
const TERRAIN = { w: 1092.0, d: 956.0, nx: 192, nz: 168, chunks: 4 }; // lưới địa hình thế giới (mét)
const CELL = 195.0;               // kích thước ô gom vật thể (mét)
const HEIGHT_RECT = { x: -552.0, z: -489.0, w: 1104.0, d: 978.0, step: 3.0 };

// ============================================================ Tiện ích toán / màu
function mulberry32(a) {
  return function () {
    a |= 0; a = (a + 0x6D2B79F5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
let rng = mulberry32(20261218);
const rnd = () => rng();

const I4 = () => [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1];
function mul(a, b) {
  const o = new Array(16);
  for (let r = 0; r < 4; r++) for (let c = 0; c < 4; c++)
    o[r * 4 + c] = a[r * 4] * b[c] + a[r * 4 + 1] * b[4 + c] + a[r * 4 + 2] * b[8 + c] + a[r * 4 + 3] * b[12 + c];
  return o;
}
const mulN = (...ms) => ms.reduce((a, b) => mul(a, b));
const T = (x, y, z) => { const m = I4(); m[3] = x; m[7] = y; m[11] = z; return m; };
const SC = (x, y = x, z = x) => { const m = I4(); m[0] = x; m[5] = y; m[10] = z; return m; };
function RX(a) { const c = Math.cos(a), s = Math.sin(a); return [1, 0, 0, 0, 0, c, -s, 0, 0, s, c, 0, 0, 0, 0, 1]; }
function RY(a) { const c = Math.cos(a), s = Math.sin(a); return [c, 0, s, 0, 0, 1, 0, 0, -s, 0, c, 0, 0, 0, 0, 1]; }
function RZ(a) { const c = Math.cos(a), s = Math.sin(a); return [c, -s, 0, 0, s, c, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]; }
function normalMat(m) {
  const a = m[0], b = m[1], c = m[2], d = m[4], e = m[5], f = m[6], g = m[8], h = m[9], i = m[10];
  return [e * i - f * h, -(d * i - f * g), d * h - e * g,
    -(b * i - c * h), a * i - c * g, -(a * h - b * g),
    b * f - c * e, -(a * f - c * d), a * e - b * d];
}

const srgbHex = (hex) => [((hex >> 16) & 255) / 255, ((hex >> 8) & 255) / 255, (hex & 255) / 255];
const toLin1 = (v) => (v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4));
const toLin = (c) => [toLin1(c[0]), toLin1(c[1]), toLin1(c[2])];
const L = (hex) => toLin(srgbHex(hex));
const lerpC = (a, b, t) => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t];
const mulC = (c, s) => [c[0] * s, c[1] * s, c[2] * s];
const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
const smoothstep = (a, b, x) => { const t = clamp((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t); };
const lerp = (a, b, t) => a + (b - a) * t;
function rgbToHsl(c) {
  const r = c[0], g = c[1], b = c[2];
  const mx = Math.max(r, g, b), mn = Math.min(r, g, b); let h = 0, s = 0; const l = (mx + mn) / 2;
  if (mx !== mn) {
    const d = mx - mn; s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn);
    if (mx === r) h = (g - b) / d + (g < b ? 6 : 0); else if (mx === g) h = (b - r) / d + 2; else h = (r - g) / d + 4;
    h /= 6;
  }
  return [h, s, l];
}
function hslToRgb(h, s, l) {
  if (s === 0) return [l, l, l];
  const hue = (p, q, t) => { if (t < 0) t += 1; if (t > 1) t -= 1; if (t < 1 / 6) return p + (q - p) * 6 * t; if (t < 1 / 2) return q; if (t < 2 / 3) return p + (q - p) * (2 / 3 - t) * 6; return p; };
  const q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q;
  return [hue(p, q, h + 1 / 3), hue(p, q, h), hue(p, q, h - 1 / 3)];
}
function offsetHSL(c, dh, ds, dl) { const [h, s, l] = rgbToHsl(c); return hslToRgb((h + dh + 1) % 1, clamp(s + ds, 0, 1), clamp(l + dl, 0, 1)); }

// ============================================================ Nhiễu & độ cao đảo (nguyên bản three.js + đường băng)
function hash2(x, z) { const s = Math.sin(x * 127.1 + z * 311.7) * 43758.5453123; return s - Math.floor(s); }
function vnoise(x, z) {
  const ix = Math.floor(x), iz = Math.floor(z), fx = x - ix, fz = z - iz;
  const ux = fx * fx * (3 - 2 * fx), uz = fz * fz * (3 - 2 * fz);
  const a = hash2(ix, iz), b = hash2(ix + 1, iz), c = hash2(ix, iz + 1), d = hash2(ix + 1, iz + 1);
  return a + (b - a) * ux + (c - a) * uz + (a - b - c + d) * ux * uz;
}
function fbm(x, z, o = 4) { let v = 0, amp = 0.5, freq = 1; for (let i = 0; i < o; i++) { v += amp * vnoise(x * freq, z * freq); freq *= 2.02; amp *= 0.5; } return v; }

function rawHeight(x, z) {
  const ex = x / 1.24, ez = z / 1.04, dist = Math.hypot(ex, ez);
  const warp = (fbm(x * 0.036 + 11.3, z * 0.036 + 7.1, 4) - 0.5) * 11.5;
  const effDist = dist + warp * 0.85;
  const islandMask = 1.0 - smoothstep(34, 62, effDist);
  let h = -3.8 + islandMask * 6.9;
  h += Math.exp(-(dist * dist) / (38.0 * 38.0)) * 2.2;
  h += (fbm(x * 0.065, z * 0.065, 4) - 0.48) * 2.8 * islandMask;
  h += (fbm(x * 0.14 + 5.2, z * 0.14 + 2.7, 3) - 0.5) * 0.75 * islandMask;
  const bayCenterDist = Math.hypot(x * 0.8, z - 44.0);
  h -= (1.0 - smoothstep(9.0, 27.0, bayCenterDist)) * 4.8;
  if (z > 18 && dist < 56) {
    const beachShelf = Math.exp(-Math.pow((z - 31.0) / 8.5, 2)) * Math.exp(-Math.pow(x / 28.0, 2));
    h = lerp(h, 1.15, beachShelf * 0.75);
  }
  const lhDist = Math.hypot(x - 29.0, z - 33.0);
  h += Math.exp(-(lhDist * lhDist) / (8.8 * 8.8)) * 5.8;
  if (x < -12 && z > -22 && z < 28) {
    const vMask = smoothstep(-52, -32, x) * (1 - smoothstep(-14, -4, x)) * smoothstep(-22, -8, z) * (1 - smoothstep(18, 28, z));
    if (vMask > 0.01) { const targetH = 3.2 + (fbm(x * 0.08, z * 0.08, 2) - 0.5) * 1.1; h = lerp(h, targetH, vMask * 0.58); }
  }
  const forestMask = 1.0 - smoothstep(10.0, 26.0, Math.hypot(x - 29.0, z - 2.0));
  h -= forestMask * 0.9;
  const ravineLine = Math.abs((z - 2.0) - (x - 28.0) * 0.3);
  const ravineMask = (1.0 - smoothstep(1.3, 4.4, ravineLine)) * smoothstep(20, 24, x) * (1 - smoothstep(35, 40, x));
  h -= ravineMask * 3.8;
  const northBluff = (1.0 - smoothstep(10, 24, Math.abs(x))) * smoothstep(-10, -24, z) * (1.0 - smoothstep(-29, -40, z));
  h += northBluff * 8.8;
  const poolDist = Math.hypot(x, z + 32.0);
  h = lerp(h, -0.75, (1.0 - smoothstep(4.5, 10.5, poolDist)) * 0.94);
  h = lerp(h, -5.0, smoothstep(52, 66, effDist));
  return h;
}

// Dải đường băng: phẳng tuyệt đối trong lõi, chuyển tiếp mềm ra ngoài.
function runwayMask(x, z) {
  const dx = Math.max(Math.abs(x) - 49.0, 0.0);
  const dz = Math.max(Math.max(z - 21.0, 6.0 - z), 0.0);
  return 1.0 - smoothstep(0.0, 5.5, Math.hypot(dx, dz));
}
function terrainH(x, z) { const h = rawHeight(x, z); return lerp(h, FLAT_H, runwayMask(x, z)); }
const inRunwayClear = (x, z) => x > RUNWAY_CLEAR.x0 && x < RUNWAY_CLEAR.x1 && z > RUNWAY_CLEAR.z0 && z < RUNWAY_CLEAR.z1;

// ============================================================ Lớp Geometry
class Geo {
  constructor(mat = 'IslandOpaque', col = [1, 1, 1]) {
    this.mat = mat; this.col = col; this.p = []; this.n = []; this.c = []; this.idx = [];
  }
  v(x, y, z, nx, ny, nz, col) {
    const k = this.p.length / 3;
    this.p.push(x, y, z);
    const l = Math.hypot(nx, ny, nz);
    if (l > 1e-12) { nx /= l; ny /= l; nz /= l; } else { nx = 0; ny = 1; nz = 0; }
    this.n.push(nx, ny, nz);
    const c = col || this.col;
    this.c.push(c[0], c[1], c[2]);
    return k;
  }
  t(a, b, c) { this.idx.push(a, b, c); }
  // Thêm tam giác, tự đảo thứ tự để pháp tuyến hình học cùng chiều với (hx,hy,hz).
  tf(a, b, c, hx, hy, hz) {
    const p = this.p;
    const ux = p[b * 3] - p[a * 3], uy = p[b * 3 + 1] - p[a * 3 + 1], uz = p[b * 3 + 2] - p[a * 3 + 2];
    const vx = p[c * 3] - p[a * 3], vy = p[c * 3 + 1] - p[a * 3 + 1], vz = p[c * 3 + 2] - p[a * 3 + 2];
    const cx = uy * vz - uz * vy, cy = uz * vx - ux * vz, cz = ux * vy - uy * vx;
    if (Math.abs(cx) + Math.abs(cy) + Math.abs(cz) < 1e-12) return; // tam giác suy biến (đỉnh nón/cầu)
    if (cx * hx + cy * hy + cz * hz >= 0) this.idx.push(a, b, c); else this.idx.push(a, c, b);
  }
  quad(pts, n, col) {
    const i = pts.map((p) => this.v(p[0], p[1], p[2], n[0], n[1], n[2], col));
    this.tf(i[0], i[1], i[2], n[0], n[1], n[2]); this.tf(i[0], i[2], i[3], n[0], n[1], n[2]);
  }
  // Nối tiếp geometry khác (đã cùng hệ toạ độ), nhân màu.
  add(g, tint) {
    const base = this.p.length / 3;
    const t = tint || [1, 1, 1];
    for (let i = 0; i < g.p.length; i += 3) {
      this.p.push(g.p[i], g.p[i + 1], g.p[i + 2]);
      this.n.push(g.n[i], g.n[i + 1], g.n[i + 2]);
      this.c.push(g.c[i] * t[0], g.c[i + 1] * t[1], g.c[i + 2] * t[2]);
    }
    for (const k of g.idx) this.idx.push(k + base);
    return this;
  }
}

function geoBox(w, h, d, col, mat = 'IslandOpaque') {
  const g = new Geo(mat, col), x = w / 2, y = h / 2, z = d / 2;
  g.quad([[-x, -y, z], [x, -y, z], [x, y, z], [-x, y, z]], [0, 0, 1]);
  g.quad([[x, -y, -z], [-x, -y, -z], [-x, y, -z], [x, y, -z]], [0, 0, -1]);
  g.quad([[x, -y, z], [x, -y, -z], [x, y, -z], [x, y, z]], [1, 0, 0]);
  g.quad([[-x, -y, -z], [-x, -y, z], [-x, y, z], [-x, y, -z]], [-1, 0, 0]);
  g.quad([[-x, y, z], [x, y, z], [x, y, -z], [-x, y, -z]], [0, 1, 0]);
  g.quad([[-x, -y, -z], [x, -y, -z], [x, -y, z], [-x, -y, z]], [0, -1, 0]);
  return g;
}

// Trụ / nón tròn xoay (trục Y, tâm ở gốc). rTop = 0 => nón.
function geoCyl(rTop, rBot, h, radial, heightSeg = 1, col = [1, 1, 1], mat = 'IslandOpaque', open = false, wobble = null) {
  const g = new Geo(mat, col), rows = [], nyRaw = rBot - rTop;
  for (let k = 0; k <= heightSeg; k++) {
    const t = k / heightSeg, y = -h / 2 + h * t, r = rBot + (rTop - rBot) * t, row = [];
    for (let j = 0; j <= radial; j++) {
      const th = (j / radial) * Math.PI * 2, ca = Math.cos(th), sa = Math.sin(th);
      let rr = r;
      if (wobble && y < 0.2) rr = r * (0.88 + 0.22 * Math.sin(th * 7 + wobble));
      row.push(g.v(ca * rr, y, sa * rr, ca * h, nyRaw, sa * h));
    }
    rows.push(row);
  }
  for (let k = 0; k < heightSeg; k++) for (let j = 0; j < radial; j++) {
    const a = rows[k][j], b = rows[k][j + 1], c = rows[k + 1][j], d = rows[k + 1][j + 1];
    const hx = g.n[a * 3] + g.n[b * 3] + g.n[c * 3] + g.n[d * 3];
    const hy = g.n[a * 3 + 1] + g.n[b * 3 + 1] + g.n[c * 3 + 1] + g.n[d * 3 + 1];
    const hz = g.n[a * 3 + 2] + g.n[b * 3 + 2] + g.n[c * 3 + 2] + g.n[d * 3 + 2];
    g.tf(a, b, c, hx, hy, hz); g.tf(b, d, c, hx, hy, hz);
  }
  if (!open) {
    for (const [r, yy, ny] of [[rTop, h / 2, 1], [rBot, -h / 2, -1]]) {
      if (r <= 1e-6) continue;
      const c = g.v(0, yy, 0, 0, ny, 0), ring = [];
      for (let j = 0; j <= radial; j++) { const th = (j / radial) * Math.PI * 2; ring.push(g.v(Math.cos(th) * r, yy, Math.sin(th) * r, 0, ny, 0)); }
      for (let j = 0; j < radial; j++) g.tf(c, ring[j], ring[j + 1], 0, ny, 0);
    }
  }
  return g;
}

function geoSphere(r, ws, hs, thetaStart = 0, thetaLen = Math.PI, phiStart = 0, phiLen = Math.PI * 2, col = [1, 1, 1], mat = 'IslandOpaque') {
  const g = new Geo(mat, col), rows = [];
  for (let iv = 0; iv <= hs; iv++) {
    const v = thetaStart + (thetaLen * iv) / hs, row = [];
    for (let iu = 0; iu <= ws; iu++) {
      const u = phiStart + (phiLen * iu) / ws;
      const x = -r * Math.cos(u) * Math.sin(v), y = r * Math.cos(v), z = r * Math.sin(u) * Math.sin(v);
      // Pháp tuyến của chỏm cầu (bán cầu) hướng ra xa tâm cầu như three.js
      row.push(g.v(x, y, z, x / r, y / r, z / r));
    }
    rows.push(row);
  }
  for (let iv = 0; iv < hs; iv++) for (let iu = 0; iu < ws; iu++) {
    const a = rows[iv][iu], b = rows[iv + 1][iu], c = rows[iv][iu + 1], d = rows[iv + 1][iu + 1];
    const hx = g.n[a * 3] + g.n[b * 3] + g.n[c * 3] + g.n[d * 3];
    const hy = g.n[a * 3 + 1] + g.n[b * 3 + 1] + g.n[c * 3 + 1] + g.n[d * 3 + 1];
    const hz = g.n[a * 3 + 2] + g.n[b * 3 + 2] + g.n[c * 3 + 2] + g.n[d * 3 + 2];
    g.tf(a, b, c, hx, hy, hz); g.tf(b, d, c, hx, hy, hz);
  }
  return g;
}

function geoTorus(R, r, radialSeg, tubularSeg, arc, col = [1, 1, 1], mat = 'IslandOpaque') {
  const g = new Geo(mat, col), grid = [];
  for (let i = 0; i <= radialSeg; i++) {
    const u = (i / radialSeg) * arc, row = [];
    for (let j = 0; j <= tubularSeg; j++) {
      const v = (j / tubularSeg) * Math.PI * 2;
      const x = (R + r * Math.cos(v)) * Math.cos(u), y = (R + r * Math.cos(v)) * Math.sin(u), z = r * Math.sin(v);
      row.push(g.v(x, y, z, Math.cos(v) * Math.cos(u), Math.cos(v) * Math.sin(u), Math.sin(v)));
    }
    grid.push(row);
  }
  for (let i = 0; i < radialSeg; i++) for (let j = 0; j < tubularSeg; j++) {
    const a = grid[i][j], b = grid[i + 1][j], c = grid[i + 1][j + 1], d = grid[i][j + 1];
    const hx = g.n[a * 3] + g.n[b * 3] + g.n[c * 3] + g.n[d * 3];
    const hy = g.n[a * 3 + 1] + g.n[b * 3 + 1] + g.n[c * 3 + 1] + g.n[d * 3 + 1];
    const hz = g.n[a * 3 + 2] + g.n[b * 3 + 2] + g.n[c * 3 + 2] + g.n[d * 3 + 2];
    g.tf(a, b, c, hx, hy, hz); g.tf(a, c, d, hx, hy, hz);
  }
  return g;
}

const ICO = (() => {
  const t = (1 + Math.sqrt(5)) / 2;
  const v = [[-1, t, 0], [1, t, 0], [-1, -t, 0], [1, -t, 0], [0, -1, t], [0, 1, t], [0, -1, -t], [0, 1, -t], [t, 0, -1], [t, 0, 1], [-t, 0, -1], [-t, 0, 1]]
    .map((a) => { const l = Math.hypot(...a); return a.map((x) => x / l); });
  const f = [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8], [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]];
  return { v, f };
})();
// Khối đa diện chia nhỏ, pháp tuyến phẳng (giống three.js sau computeVertexNormals trên geometry không index).
function geoIco(radius, detail, col, mat, displace) {
  const verts = ICO.v.map((v) => v.slice());
  let faces = ICO.f.map((f) => f.slice());
  for (let d = 0; d < detail; d++) {
    const cache = new Map(), nf = [];
    const mid = (a, b) => {
      const k = a < b ? a + '_' + b : b + '_' + a;
      if (cache.has(k)) return cache.get(k);
      const p = [(verts[a][0] + verts[b][0]), (verts[a][1] + verts[b][1]), (verts[a][2] + verts[b][2])];
      const l = Math.hypot(...p); verts.push(p.map((x) => x / l)); cache.set(k, verts.length - 1); return verts.length - 1;
    };
    for (const [a, b, c] of faces) { const ab = mid(a, b), bc = mid(b, c), ca = mid(c, a); nf.push([a, ab, ca], [b, bc, ab], [c, ca, bc], [ab, bc, ca]); }
    faces = nf;
  }
  const g = new Geo(mat, col);
  for (const [a, b, c] of faces) {
    const uvs = [verts[a], verts[b], verts[c]];
    let pts = uvs.map((u) => [u[0] * radius, u[1] * radius, u[2] * radius]);
    if (displace) pts = displace(pts, uvs, radius);
    const ux = pts[1][0] - pts[0][0], uy = pts[1][1] - pts[0][1], uz = pts[1][2] - pts[0][2];
    const vx = pts[2][0] - pts[0][0], vy = pts[2][1] - pts[0][1], vz = pts[2][2] - pts[0][2];
    const nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
    const nl = Math.hypot(nx, ny, nz) || 1;
    const i0 = g.v(pts[0][0], pts[0][1], pts[0][2], nx / nl, ny / nl, nz / nl);
    const i1 = g.v(pts[1][0], pts[1][1], pts[1][2], nx / nl, ny / nl, nz / nl);
    const i2 = g.v(pts[2][0], pts[2][1], pts[2][2], nx / nl, ny / nl, nz / nl);
    g.tf(i0, i1, i2, nx, ny, nz);
  }
  return g;
}

// Lưới tham số (nx × ny ô), pháp tuyến mượt tính theo diện tích.
function geoGrid(nx, ny, fn, col, mat, flag = 0) {
  const p = [], idx = [];
  for (let j = 0; j <= ny; j++) for (let i = 0; i <= nx; i++) { const q = fn(i / nx, j / ny); p.push(q[0], q[1], q[2]); }
  for (let j = 0; j < ny; j++) for (let i = 0; i < nx; i++) {
    const a = j * (nx + 1) + i, b = a + 1, c = a + nx + 1, d = c + 1;
    if (flag === 1) idx.push(a, b, c, b, d, c); else idx.push(a, c, b, b, c, d);
  }
  const n = new Array(p.length).fill(0);
  for (let k = 0; k < idx.length; k += 3) {
    const a = idx[k] * 3, b = idx[k + 1] * 3, c = idx[k + 2] * 3;
    const ux = p[b] - p[a], uy = p[b + 1] - p[a + 1], uz = p[b + 2] - p[a + 2];
    const vx = p[c] - p[a], vy = p[c + 1] - p[a + 1], vz = p[c + 2] - p[a + 2];
    const cx = uy * vz - uz * vy, cy = uz * vx - ux * vz, cz = ux * vy - uy * vx;
    for (const q of [a, b, c]) { n[q] += cx; n[q + 1] += cy; n[q + 2] += cz; }
    if (flag === 2) { // lật pháp tuyến (mặt hướng -Y)
      for (const q of [a, b, c]) { n[q] -= 2 * cx; n[q + 1] -= 2 * cy; n[q + 2] -= 2 * cz; }
    }
  }
  const g = new Geo(mat, col);
  g.p = p; g.n = n;
  for (let i = 0; i < p.length / 3; i++) g.c.push(col[0], col[1], col[2]);
  g.idx = idx;
  return g;
}

function geoCircle(radius, segs, col, mat) {
  const g = new Geo(mat, col);
  const c = g.v(0, 0, 0, 0, 0, 1), ring = [];
  for (let j = 0; j <= segs; j++) { const a = (j / segs) * Math.PI * 2; ring.push(g.v(Math.cos(a) * radius, Math.sin(a) * radius, 0, 0, 0, 1)); }
  for (let j = 0; j < segs; j++) g.tf(c, ring[j], ring[j + 1], 0, 0, 1);
  return g;
}

// Đùn đặc một đa giác 2D (x,y) theo trục Z từ 0..depth (thay ExtrudeGeometry; không bevel).
function geoPrism(points, depth, col, mat = 'IslandOpaque') {
  const g = new Geo(mat, col), n = points.length;
  let cx = 0, cy = 0; for (const p of points) { cx += p[0]; cy += p[1]; } cx /= n; cy /= n;
  for (const [z, nz] of [[0, -1], [depth, 1]]) {
    const c = g.v(cx, cy, z, 0, 0, nz), ring = points.map((p) => g.v(p[0], p[1], z, 0, 0, nz));
    for (let i = 0; i < n; i++) g.tf(c, ring[i], ring[(i + 1) % n], 0, 0, nz);
  }
  for (let i = 0; i < n; i++) {
    const a = points[i], b = points[(i + 1) % n];
    const dx = b[0] - a[0], dy = b[1] - a[1];
    let nx = dy, ny = -dx;
    const mx = (a[0] + b[0]) / 2 - cx, my = (a[1] + b[1]) / 2 - cy;
    if (nx * mx + ny * my < 0) { nx = -nx; ny = -ny; }
    g.quad([[a[0], a[1], 0], [b[0], b[1], 0], [b[0], b[1], depth], [a[0], a[1], depth]], [nx, ny, 0]);
  }
  return g;
}

// Ống tròn dọc theo đường cong Catmull-Rom (thay TubeGeometry).
function catmull(ctrl, t) {
  const n = ctrl.length - 1, f = Math.min(Math.floor(t * n), n - 1), u = t * n - f;
  const p0 = ctrl[Math.max(f - 1, 0)], p1 = ctrl[f], p2 = ctrl[f + 1], p3 = ctrl[Math.min(f + 2, n)];
  const o = [0, 0, 0];
  for (let k = 0; k < 3; k++) { const a = p0[k], b = p1[k], c = p2[k], d = p3[k]; o[k] = 0.5 * ((2 * b) + (-a + c) * u + (2 * a - 5 * b + 4 * c - d) * u * u + (-a + 3 * b - 3 * c + d) * u * u * u); }
  return o;
}
function geoTube(ctrl, tubularSeg, radius, radialSeg, col, mat = 'IslandOpaque') {
  const g = new Geo(mat, col), rings = [];
  let prev = null;
  for (let i = 0; i <= tubularSeg; i++) {
    const t = i / tubularSeg, p = catmull(ctrl, t), pa = catmull(ctrl, Math.max(t - 0.01, 0)), pb = catmull(ctrl, Math.min(t + 0.01, 1));
    let tx = pb[0] - pa[0], ty = pb[1] - pa[1], tz = pb[2] - pa[2];
    const tl = Math.hypot(tx, ty, tz) || 1; tx /= tl; ty /= tl; tz /= tl;
    let n = prev ? prev.slice() : (Math.abs(ty) < 0.9 ? [0, 1, 0] : [1, 0, 0]);
    const d = n[0] * tx + n[1] * ty + n[2] * tz; n[0] -= d * tx; n[1] -= d * ty; n[2] -= d * tz;
    const nl = Math.hypot(...n) || 1; n = n.map((v) => v / nl); prev = n;
    const b = [ty * n[2] - tz * n[1], tz * n[0] - tx * n[2], tx * n[1] - ty * n[0]];
    const row = [];
    for (let j = 0; j <= radialSeg; j++) {
      const a = (j / radialSeg) * Math.PI * 2, ca = Math.cos(a), sa = Math.sin(a);
      const dx = n[0] * ca + b[0] * sa, dy = n[1] * ca + b[1] * sa, dz = n[2] * ca + b[2] * sa;
      row.push(g.v(p[0] + dx * radius, p[1] + dy * radius, p[2] + dz * radius, dx, dy, dz));
    }
    rings.push(row);
  }
  for (let i = 0; i < tubularSeg; i++) for (let j = 0; j < radialSeg; j++) {
    const a = rings[i][j], b = rings[i + 1][j], c = rings[i + 1][j + 1], d = rings[i][j + 1];
    const hx = g.n[a * 3] + g.n[b * 3] + g.n[c * 3] + g.n[d * 3];
    const hy = g.n[a * 3 + 1] + g.n[b * 3 + 1] + g.n[c * 3 + 1] + g.n[d * 3 + 1];
    const hz = g.n[a * 3 + 2] + g.n[b * 3 + 2] + g.n[c * 3 + 2] + g.n[d * 3 + 2];
    g.tf(a, b, c, hx, hy, hz); g.tf(a, c, d, hx, hy, hz);
  }
  return g;
}

// ============================================================ Gom geometry vào node / vật liệu
const NODES = new Map();   // tên node -> Map(vật liệu -> {p,n,c,idx})
const ANIM_NODES = new Map(); // tên node động -> {translation:[x,y,z], yaw, mats}
function matsOf(name, anim = false) {
  if (anim) { if (!ANIM_NODES.has(name)) ANIM_NODES.set(name, { mats: new Map() }); return ANIM_NODES.get(name).mats; }
  if (!NODES.has(name)) NODES.set(name, new Map());
  return NODES.get(name);
}
function dstFor(mats, mat) {
  if (!mats.has(mat)) mats.set(mat, { p: [], n: [], c: [], idx: [] });
  return mats.get(mat);
}
function pushGeo(mats, g, M, tint) {
  const d = dstFor(mats, g.mat), base = d.p.length / 3, N = normalMat(M), t = tint || [1, 1, 1];
  for (let i = 0; i < g.p.length; i += 3) {
    const x = g.p[i], y = g.p[i + 1], z = g.p[i + 2];
    d.p.push(M[0] * x + M[1] * y + M[2] * z + M[3], M[4] * x + M[5] * y + M[6] * z + M[7], M[8] * x + M[9] * y + M[10] * z + M[11]);
    const nx = g.n[i], ny = g.n[i + 1], nz = g.n[i + 2];
    const ox = N[0] * nx + N[1] * ny + N[2] * nz, oy = N[3] * nx + N[4] * ny + N[5] * nz, oz = N[6] * nx + N[7] * ny + N[8] * nz;
    const ol = Math.hypot(ox, oy, oz) || 1;
    d.n.push(ox / ol, oy / ol, oz / ol);
    d.c.push(g.c[i] * t[0], g.c[i + 1] * t[1], g.c[i + 2] * t[2]);
  }
  for (const k of g.idx) d.idx.push(k + base);
}
const cellName = (prefix, wx, wz) => `${prefix}_${Math.floor(wx / CELL)}_${Math.floor(wz / CELL)}`;
// Vật thể đặt bằng ma trận theo đơn vị gốc -> tự nhân S, gom vào ô theo vị trí thế giới.
function addProp(prefix, Morig, ...geos) {
  const M = mul(SC(S), Morig);
  const mats = matsOf(cellName(prefix, M[3], M[11]));
  for (const g of geos) if (g) pushGeo(mats, g, M);
}
function addWorld(nodeName, Mworld, ...geos) {
  const mats = matsOf(nodeName);
  for (const g of geos) if (g) pushGeo(mats, g, Mworld);
}

// ============================================================ Bảng màu / vật liệu
const MAT = {
  Opaque: 'IslandOpaque', Foliage: 'IslandFoliage', Metal: 'IslandMetal', Emissive: 'IslandEmissive',
  Terrain: 'IslandTerrain', FXWater: 'FX_Water', FXBeam: 'FX_Beam', FXPool: 'FX_Pool', FXMist: 'FX_Mist',
};
const CL = {
  bark: L(0x5c4033), darkWood: L(0x473225), trimWood: L(0x6b4a35), stone: L(0x7e858c), mossy: L(0x5d7061),
  rope: L(0x3b2f2f), white: L(0xffffff),
};

// ============================================================ 1. ĐỊA HÌNH chia ô (vertex color theo mã gốc + màu đường băng)
function buildTerrain() {
  const nx = TERRAIN.nx, nz = TERRAIN.nz, cellX = TERRAIN.w / nx, cellZ = TERRAIN.d / nz;
  const x0 = -TERRAIN.w / 2, z0 = -TERRAIN.d / 2;
  const W = (i, j) => terrainH((x0 + i * cellX) / S, (z0 + j * cellZ) / S) * S;
  // Bảng độ cao đầy đủ (kể cả viền) để tính pháp tuyến ở mép ô.
  const hs = new Float32Array((nx + 1) * (nz + 1));
  for (let i = 0; i <= nx; i++) for (let j = 0; j <= nz; j++) hs[i * (nz + 1) + j] = W(i, j);
  const H = (i, j) => hs[clamp(i, 0, nx) * (nz + 1) + clamp(j, 0, nz)];

  const cDeepSea = srgbHex(0x286778), cWet = srgbHex(0xcab683), cSand = srgbHex(0xecd096), cSand2 = srgbHex(0xdfb878);
  const cSandNorth = srgbHex(0x6c757d), cRockA = srgbHex(0x525d69), cRockB = srgbHex(0x826f59), cRockMoss = srgbHex(0x3f6145);
  const cMeadow = srgbHex(0x6ea94e), cVillage = srgbHex(0x8cb058), cForest = srgbHex(0x2e6a40), cNorth = srgbHex(0x587a52), cPath = srgbHex(0xc2aa86);
  let triTotal = 0, vertTotal = 0;

  function colorAt(x, z, y, ny) {
    const n = fbm(x * 0.12 + 3.1, z * 0.12 + 8.2, 3);
    let c;
    if (y < -0.45) c = lerpC(cDeepSea, cWet, smoothstep(-3.0, -0.45, y));
    else if (y < 1.95) {
      c = lerpC(cSand, cSand2, n * 0.5);
      if (z < -18) c = lerpC(c, cSandNorth, 0.52);
    } else if (ny < 0.78) {
      const strata = Math.sin(y * 2.4 + n * 1.4) * 0.5 + 0.5;
      c = lerpC(cRockA, cRockB, strata * 0.7);
      if (x > 14 && z > -14 && z < 20) c = lerpC(c, cRockMoss, 0.45);
    } else {
      c = cMeadow;
      c = lerpC(c, cVillage, smoothstep(-2, -24, x) * 0.55);
      c = lerpC(c, cForest, smoothstep(4, 24, x) * 0.8);
      c = lerpC(c, cNorth, smoothstep(-8, -28, z) * 0.45);
      c = offsetHSL(c, 0, (n - 0.5) * 0.08, (n - 0.5) * 0.09);
    }
    // Lối mòn: bỏ qua trong vùng đường băng.
    if (!(Math.abs(x) < 50.0 && z > 4.0 && z < 22.5) && y > 1.7 && ny > 0.72) {
      const pathWest = Math.abs(x + 20.0 * Math.sin((z + 4) * 0.055)) < 1.65 && z > -10 && z < 34;
      const pathCross = Math.abs(z - 6.0 + Math.sin(x * 0.08) * 3.5) < 1.55 && x > -34 && x < 34;
      const pathNorth = Math.abs(x - Math.sin(z * 0.12) * 3.5) < 1.45 && z < 10 && z > -25;
      if (pathWest || pathCross || pathNorth) c = lerpC(c, cPath, 0.68);
    }
    return toLin(c);
  }

  const nc = TERRAIN.chunks;
  const cx = nx / nc, cz = nz / nc; // số ô mỗi chunk (chia hết)
  for (let chunkZ = 0; chunkZ < nc; chunkZ++) for (let chunkX = 0; chunkX < nc; chunkX++) {
    const i0 = chunkX * cx, j0 = chunkZ * cz, vx = cx + 1, vz = cz + 1;
    const g = new Geo(MAT.Terrain, [1, 1, 1]);
    for (let a = 0; a < vx; a++) for (let b = 0; b < vz; b++) {
      const i = i0 + a, j = j0 + b;
      const xw = x0 + i * cellX, zw = z0 + j * cellZ, yw = H(i, j);
      const nX = H(i - 1, j) - H(i + 1, j), nY = 2.0 * cellX, nZ = H(i, j - 1) - H(i, j + 1);
      const ny = nY / Math.hypot(nX, nY, nZ);
      const col = colorAt(xw / S, zw / S, yw / S, ny);
      g.v(xw, yw, zw, nX, nY, nZ, col);
    }
    for (let a = 0; a < cx; a++) for (let b = 0; b < cz; b++) {
      const p00 = a * vz + b, p10 = (a + 1) * vz + b, p01 = a * vz + b + 1, p11 = (a + 1) * vz + b + 1;
      // Hướng lên trên (CCW nhìn từ trên xuống, đúng quy ước glTF)
      g.idx.push(p00, p01, p10, p10, p01, p11);
    }
    triTotal += g.idx.length / 3; vertTotal += g.p.length / 3;
    const mats = matsOf(`Terrain_${chunkX}_${chunkZ}`);
    pushGeo(mats, g, I4());
  }
  return { triTotal, vertTotal };
}

// ============================================================ 2. ĐƯỜNG BĂNG (mặt nhựa, vạch kẻ, đèn) — toạ độ thế giới
function buildRunway() {
  const top = (FLAT_H * S) + 0.06;          // 16.86 m
  const zc = RUNWAY.cz * S;                 // 54 m
  const half = RUNWAY.len * S * 0.5;        // 180 m
  const halfW = RUNWAY.wid * S * 0.5;       // 18 m
  const yM = top + 0.02;
  const mats = matsOf('Runway');
  const asphalt = L(0x2a2d32), paint = L(0xe9e7dc), paintY = L(0xe2b93b);
  // Mặt nhựa + vai đường (vai tối hơn một chút để hoà vào cỏ)
  pushGeo(mats, geoBox(half * 2, 0.12, halfW * 2, asphalt), T(0, top - 0.06, zc));
  pushGeo(mats, geoBox(half * 2, 0.10, halfW * 2 + 3.0, L(0x3a3d3f)), T(0, top - 0.062, zc));
  // Vạch tim đường (nét đứt)
  for (let x = -half + 12; x <= half - 12; x += 24) {
    pushGeo(mats, geoBox(14, 0.03, 0.9, paint), T(x + 7, yM, zc));
  }
  // Vạch mép
  for (const dz of [-halfW + 1.4, halfW - 1.4]) pushGeo(mats, geoBox(half * 2 - 6, 0.03, 0.8, paint), T(0, yM, zc + dz));
  // Vạch ngưỡng hai đầu (kiểu "phím đàn")
  for (const sx of [-1, 1]) {
    for (let k = 0; k < 6; k++) {
      const z = zc + (k - 2.5) * 5.6;
      pushGeo(mats, geoBox(20, 0.03, 2.2, paint), T(sx * (half - 16), yM, z));
    }
    // Vạch chặn cuối (threshold bar)
    pushGeo(mats, geoBox(1.2, 0.03, 23.0, paint), T(sx * (half - 30), yM, zc));
    // Mũi tên chỉ hướng: 2 vạch vàng chéo đơn giản
    pushGeo(mats, geoBox(9, 0.03, 0.7, paintY), mul(T(sx * 90, yM, zc), RY(0.5)));
    pushGeo(mats, geoBox(9, 0.03, 0.7, paintY), mul(T(sx * 90, yM, zc), RY(-0.5)));
  }
  // Đèn mép đường (vật liệu tự phát sáng)
  const lampW = L(0xfff0c4), lampG = L(0x39ff7a), lampR = L(0xff3b2f);
  for (let x = -half + 15; x <= half - 15; x += 30) {
    for (const dz of [-halfW - 1.2, halfW + 1.2]) {
      pushGeo(mats, geoBox(0.7, 0.35, 0.7, lampW, MAT.Emissive), T(x, top + 0.2, zc + dz));
      pushGeo(mats, geoBox(0.25, 0.5, 0.25, CL.stone), T(x, top - 0.1, zc + dz));
    }
  }
  for (let k = 0; k < 6; k++) {
    const z = zc + (k - 2.5) * 5.4;
    pushGeo(mats, geoBox(0.7, 0.35, 0.7, lampG, MAT.Emissive), T(half + 1.5, top + 0.2, z));
    pushGeo(mats, geoBox(0.7, 0.35, 0.7, lampR, MAT.Emissive), T(-half - 1.5, top + 0.2, z));
  }
  return { top, zc, half, halfW };
}

// ============================================================ 3. VẬT THỂ (chuyển nguyên từ mã three.js, đơn vị gốc)
function createRock(scale = 1, mossy = false) {
  const col = mossy ? CL.mossy : CL.stone;
  return geoIco(scale, 2, col, MAT.Opaque, (pts, uvs) => pts.map((p, k) => {
    const v = uvs[k], vx = v[0] * scale, vy = v[1] * scale, vz = v[2] * scale;
    const d = 0.78 + fbm(vx * 1.4 + scale * 3.1, vz * 1.4 + vy * 0.9, 2) * 0.42;
    return [vx * d * 1.12, vy * d * 0.68, vz * d * 0.98];
  }));
}

function createPalm(scale = 1) {
  const geos = [];
  const leanX = (rnd() - 0.5) * 2.2 * scale, leanZ = (rnd() - 0.5) * 1.6 * scale;
  const pts = [];
  for (let i = 0; i <= 10; i++) { const t = i / 10; pts.push([Math.pow(t, 1.6) * leanX, t * 7.2 * scale, Math.pow(t, 1.6) * leanZ]); }
  geos.push(geoTube(pts, 18, 0.25 * scale, 10, CL.bark));
  for (let r = 1; r < 10; r++) {
    const p = catmull(pts, r / 10);
    geos.push(mulGeo(geoTorus((0.28 - r * 0.01) * scale, 0.04 * scale, 4, 10, Math.PI * 2, CL.darkWood), mul(T(p[0], p[1], p[2]), RX(Math.PI / 2))));
  }
  const top = pts[pts.length - 1];
  const frondCol = L(0x3b9142), nFronds = 11;
  for (let i = 0; i < nFronds; i++) {
    const ang = (i / nFronds) * Math.PI * 2 + (rnd() - 0.5) * 0.2, len = (2.8 + rnd() * 0.9) * scale;
    const g = geoGrid(4, 8, (u, v) => {
      const fy = v * len, nt = fy / len, wrap = Math.sin(nt * Math.PI);
      const x = (u - 0.5) * 0.95 * scale * wrap;
      // Đảo dấu độ cong trục Z để lá dừa xòe ngang rồi rủ cong xuống dưới thay vì vểnh ngược lên trời.
      const z = Math.pow(nt, 1.75) * 1.55 * scale;
      return [x, fy, z];
    }, frondCol, MAT.Foliage);
    const M = mulN(T(top[0], top[1], top[2]), RY(ang), RX(1.18 + (i % 3) * 0.20));
    geos.push(mulGeo(g, M));
  }
  const cocoCol = L(0x5c3a21);
  for (let c = 0; c < 4; c++) {
    const a = c * 1.55;
    geos.push(mulGeo(geoSphere(0.2 * scale, 10, 8, 0, Math.PI, 0, Math.PI * 2, cocoCol), T(top[0] + Math.cos(a) * 0.3 * scale, top[1] - 0.2 * scale, top[2] + Math.sin(a) * 0.3 * scale)));
  }
  return geos;
}
function mulGeo(g, M) { const out = new Geo(g.mat, g.col); copyGeo(g, out, M); return out; }
function copyGeo(src, dst, M) {
  const N = normalMat(M), base = dst.p.length / 3;
  for (let i = 0; i < src.p.length; i += 3) {
    const x = src.p[i], y = src.p[i + 1], z = src.p[i + 2];
    dst.p.push(M[0] * x + M[1] * y + M[2] * z + M[3], M[4] * x + M[5] * y + M[6] * z + M[7], M[8] * x + M[9] * y + M[10] * z + M[11]);
    const nx = src.n[i], ny = src.n[i + 1], nz = src.n[i + 2];
    let ox = N[0] * nx + N[1] * ny + N[2] * nz, oy = N[3] * nx + N[4] * ny + N[5] * nz, oz = N[6] * nx + N[7] * ny + N[8] * nz;
    const ol = Math.hypot(ox, oy, oz) || 1;
    dst.n.push(ox / ol, oy / ol, oz / ol);
    dst.c.push(src.c[i], src.c[i + 1], src.c[i + 2]);
  }
  for (const k of src.idx) dst.idx.push(k + base);
}

function createPine(scale = 1, tint = 0x2e6e3e) {
  const geos = [mulGeo(geoCyl(0.18 * scale, 0.36 * scale, 2.5 * scale, 12, 1, CL.bark), T(0, 1.2 * scale, 0))];
  const fCol = L(tint);
  for (let i = 0; i < 5; i++) {
    const cone = geoCyl(0, (2.05 - i * 0.32) * scale, (1.85 - i * 0.14) * scale, 14, 3, fCol, MAT.Opaque, false, i);
    geos.push(mulGeo(cone, T(0, (1.9 + i * 0.92) * scale, 0)));
  }
  return geos;
}

function createAncientTree(scale = 1) {
  const geos = [];
  geos.push(mulGeo(geoCyl(0.58 * scale, 1.15 * scale, 5.2 * scale, 16, 1, CL.bark), T(0, 2.4 * scale, 0)));
  for (let r = 0; r < 6; r++) {
    const a = (r / 6) * Math.PI * 2 + rnd() * 0.25;
    const ctrl = [
      [Math.cos(a) * 0.65 * scale, 1.15 * scale, Math.sin(a) * 0.65 * scale],
      [Math.cos(a) * 1.45 * scale, 0.55 * scale, Math.sin(a) * 1.45 * scale],
      [Math.cos(a) * 2.25 * scale, -0.05 * scale, Math.sin(a) * 2.25 * scale],
    ];
    geos.push(geoTube(ctrl, 10, 0.22 * scale, 8, CL.bark));
  }
  const canopyColors = [0x245939, 0x2c6e44, 0x388250, 0x439359];
  const offsets = [[0, 5.7, 0, 2.75], [1.7, 4.9, 1.0, 1.9], [-1.6, 5.1, -0.8, 2.05], [0.3, 4.8, -1.8, 1.85], [-1.0, 4.6, 1.5, 1.65]];
  offsets.forEach(([ox, oy, oz, rad], idx) => {
    const g = geoIco(rad * scale, 2, L(canopyColors[idx % 4]), MAT.Opaque, (pts, uvs) => pts.map((p, k) => {
      const v = uvs[k], vx = v[0] * rad * scale, vy = v[1] * rad * scale, vz = v[2] * rad * scale;
      const n = 0.85 + 0.28 * fbm(vx * 0.8 + idx * 5, vz * 0.8 + vy * 0.5, 2);
      return [vx * n, vy * n * 0.72, vz * n];
    }));
    geos.push(mulGeo(g, T(ox * scale, oy * scale, oz * scale)));
  });
  return geos;
}

function createOak(scale = 1) {
  const geos = [mulGeo(geoCyl(0.24 * scale, 0.42 * scale, 2.9 * scale, 12, 1, CL.bark), T(0, 1.4 * scale, 0))];
  const fCol = L(0x4c9442);
  for (const [x, y, z, r] of [[0, 3.6, 0, 1.65], [0.95, 3.1, 0.5, 1.15], [-0.9, 3.2, -0.45, 1.2], [0.15, 3.0, -0.9, 1.05]]) {
    geos.push(mulGeo(geoIco(r * scale, 2, fCol, MAT.Opaque), mulN(T(x * scale, y * scale, z * scale), SC(1, 0.78, 1))));
  }
  return geos;
}

function createCrate(scale = 1) {
  return [
    geoBox(0.86 * scale, 0.86 * scale, 0.86 * scale, L(0x9c6e44)),
    mulGeo(geoBox(0.9 * scale, 0.14 * scale, 0.9 * scale, CL.darkWood), T(0, 0.36 * scale, 0)),
    mulGeo(geoBox(0.9 * scale, 0.14 * scale, 0.9 * scale, CL.darkWood), T(0, -0.36 * scale, 0)),
  ];
}

function createBarrel(scale = 1) {
  const geos = [];
  // Lathe: 5 điểm (bán kính, cao độ) xoay quanh Y
  const prof = [[0.01, 0], [0.32 * scale, 0], [0.41 * scale, 0.45 * scale], [0.32 * scale, 0.9 * scale], [0.01, 0.9 * scale]];
  const g = new Geo(MAT.Opaque, L(0x7c4f2b)), seg = 18, rows = [];
  for (const [r, y] of prof) { const row = []; for (let j = 0; j <= seg; j++) { const a = (j / seg) * Math.PI * 2; row.push(g.v(Math.cos(a) * r, y, Math.sin(a) * r, 0, 1, 0)); } rows.push(row); }
  for (let i = 0; i < rows.length - 1; i++) for (let j = 0; j < seg; j++) {
    const a = rows[i][j], b = rows[i][j + 1], c = rows[i + 1][j], d = rows[i + 1][j + 1];
    // Pháp tuyến mượt của thành thùng: hướng chéo ra ngoài theo độ dốc profile
    const hx = g.p[a * 3] + g.p[b * 3] + g.p[c * 3] + g.p[d * 3], hz = g.p[a * 3 + 2] + g.p[b * 3 + 2] + g.p[c * 3 + 2] + g.p[d * 3 + 2];
    const ny = (i === 0 ? -0.6 : 0.25);
    setSmoothNormals(g, a, b, c, d, hx, ny, hz);
    g.tf(a, b, c, hx, ny, hz); g.tf(b, d, c, hx, ny, hz);
  }
  geos.push(g);
  const bandCol = L(0x2c3035);
  const bandMat = MAT.Metal;
  for (const by of [0.18, 0.45, 0.72]) {
    const rad = by === 0.45 ? 0.415 * scale : 0.365 * scale;
    geos.push(mulGeo(geoTorus(rad, 0.028 * scale, 6, 16, Math.PI * 2, bandCol, bandMat), mul(T(0, by * scale, 0), RX(Math.PI / 2))));
  }
  return geos;
}
function setSmoothNormals(g, a, b, c, d, hx, hy, hz) {
  for (const i of [a, b, c, d]) {
    const px = g.p[i * 3], pz = g.p[i * 3 + 2];
    const nx = px * (hx >= 0 ? 1 : -1) + hx * 0.15, nz = pz * (hz >= 0 ? 1 : -1) + hz * 0.15;
    const l = Math.hypot(nx, hy, nz) || 1;
    g.n[i * 3] = nx / l; g.n[i * 3 + 1] = hy / l; g.n[i * 3 + 2] = nz / l;
  }
}

function createLantern(scale = 1) {
  return [
    geoSphere(0.24 * scale, 12, 10, 0, Math.PI, 0, Math.PI * 2, L(0xffedd5), MAT.Emissive),
    mulGeo(geoCyl(0.16 * scale, 0.2 * scale, 0.08 * scale, 12, 1, CL.darkWood), T(0, 0.28 * scale, 0)),
  ];
}

function createCottage(w, d, h, roofColor = 0xc95232) {
  const geos = [];
  const add = (g, y = 0, x = 0, z = 0) => { geos.push(mulGeo(g, T(x, y, z))); };
  add(geoBox(w + 0.55, 1.25, d + 0.55, CL.stone), 0.25);
  add(geoBox(w, h, d, L(0xf4e7ce)), 0.85 + h / 2);
  for (const [cx, cz] of [[-w / 2, -d / 2], [w / 2, -d / 2], [-w / 2, d / 2], [w / 2, d / 2]]) add(geoBox(0.16, h + 0.08, 0.16, CL.trimWood), 0.85 + h / 2, cx, cz);
  add(geoBox(w + 0.1, 0.14, d + 0.1, CL.trimWood), 0.85 + h * 0.42);
  // Mái dốc đất nung
  const ry = 0.85 + h - 0.05, roofW = w + 0.85, roofD = d + 0.9, gableH = h * 0.62;
  const roofC = srgbHex(roofColor);
  const roof = geoPrism([[-roofW / 2, 0], [0, gableH], [roofW / 2, 0]], roofD, toLin(roofC));
  geos.push(mulGeo(roof, mulN(T(0, ry, 0), T(0, 0, -roofD / 2))));
  const tileCol = toLin(mulC(roofC, 0.84));
  for (let r = -3; r <= 3; r++) {
    const frac = Math.abs(r) / 3.5;
    geos.push(mulGeo(geoCyl(0.06, 0.06, roofD + 0.14, 6, 1, tileCol), mulN(T(r * (roofW / 7.2), ry + gableH * (1 - frac), 0), RX(Math.PI / 2))));
  }
  geos.push(mulGeo(geoCyl(0.14, 0.14, roofD + 0.35, 8, 1, L(0x9b3b24)), mulN(T(0, ry + gableH + 0.08, 0), RX(Math.PI / 2))));
  add(geoBox(0.62, 1.8, 0.62, CL.stone), ry + gableH * 0.72, w * 0.28, -d * 0.22);
  add(geoBox(0.8, 0.18, 0.8, CL.darkWood), ry + gableH * 0.72 + 0.92, w * 0.28, -d * 0.22);
  // Cửa sổ + hộp hoa
  const flowerCols = [L(0xf43f5e), L(0xfacc15)];
  for (const wx of [-w * 0.27, w * 0.27]) {
    add(geoBox(0.86, 0.92, 0.14, CL.darkWood), 0.85 + h * 0.56, wx, d / 2 + 0.02);
    add(geoBox(0.68, 0.74, 0.16, L(0xfef3c7), MAT.Emissive), 0.85 + h * 0.56, wx, d / 2 + 0.04);
    add(geoBox(0.92, 0.22, 0.28, CL.trimWood), 0.85 + h * 0.56 - 0.52, wx, d / 2 + 0.15);
    const fc = flowerCols[Math.floor(rnd() * 2)];
    add(geoSphere(0.14, 8, 6, 0, Math.PI, 0, Math.PI * 2, fc), 0.85 + h * 0.56 - 0.36, wx - 0.2, d / 2 + 0.16);
    add(geoSphere(0.14, 8, 6, 0, Math.PI, 0, Math.PI * 2, fc), 0.85 + h * 0.56 - 0.36, wx + 0.2, d / 2 + 0.16);
  }
  // Cửa ra vào + bậc thềm
  add(geoBox(1.02, 1.48, 0.18, CL.darkWood), 0.85 + 0.72, 0, d / 2 + 0.02);
  add(geoBox(0.82, 1.32, 0.2, CL.trimWood), 0.85 + 0.66, 0, d / 2 + 0.04);
  add(geoBox(1.35, 0.22, 0.58, CL.stone), 0.88, 0, d / 2 + 0.28);
  return geos;
}

// ============================================================ Dựng toàn cảnh
function buildScene() {
  const stats = { tris: 0 };
  const terrainStats = buildTerrain();
  const rw = buildRunway();

  // ---------- 6. Vịnh Cảng Gió (bến cá, thuyền, hải đăng)
  // Cầu gỗ
  const pierZ = 33.5;
  for (let i = 0; i < 20; i++) {
    const z = pierZ + i * 0.88;
    addProp('Props', mulN(T(0, 1.05, z), RY((rnd() - 0.5) * 0.03)), geoBox(3.8, 0.22, 0.78, L(i % 2 === 0 ? 0x7c5838 : 0x6b4b30)));
    if (i % 4 === 0) for (const px of [-1.65, 1.65]) {
      addProp('Props', T(px, -0.1, z), geoCyl(0.22, 0.25, 4.1, 12, 1, CL.darkWood));
      addProp('Props', T(px, 1.96, z), geoSphere(0.23, 10, 8, 0, Math.PI, 0, Math.PI * 2, CL.trimWood));
    }
  }
  for (const g of createCrate(0.95)) addProp('Props', T(-1.15, 1.58, 37.5), g);
  for (const g of createCrate(0.75)) addProp('Props', mulN(T(-1.05, 2.38, 37.4), RY(0.4)), g);
  for (const g of createBarrel(0.95)) addProp('Props', T(1.2, 1.15, 42.5), g);
  for (const g of createBarrel(0.88)) addProp('Props', T(1.15, 1.15, 43.4), g);
  addProp('Props', T(1.65, 2.45, 50.2), geoCyl(0.08, 0.11, 2.8, 10, 1, CL.darkWood));
  for (const g of createLantern(1.25)) addProp('Props', T(1.65, 3.85, 50.2), g);

  // Thuyền buồm (node động: nhấp nhô trên nước)
  const boatConfigs = [
    { x: -10.5, z: 48.0, rot: 0.48, hullColor: 0x7c3e26, sailColor: 0xfff8eb },
    { x: 9.2, z: 51.5, rot: -0.62, hullColor: 0x265c78, sailColor: 0xfde68a },
    { x: -18.5, z: 53.0, rot: 1.02, hullColor: 0x6b4428, sailColor: 0xfed7aa },
  ];
  boatConfigs.forEach((cfg, idx) => {
    const name = `Boat_${idx}`;
    const an = ANIM_NODES.get(name) || (matsOf(name, true), ANIM_NODES.get(name));
    an.translation = [cfg.x * S, 0.05 * S, cfg.z * S]; an.yaw = cfg.rot;
    const mats = an.mats;
    // Vỏ thuyền: đa giác cong (quadratic -> 8 đoạn) đùn dày 0.85
    const hull = [];
    const quadSeg = (a, c, b, n) => { for (let i = 0; i <= n; i++) { const t = i / n; hull.push([(1 - t) * (1 - t) * a[0] + 2 * (1 - t) * t * c[0] + t * t * b[0], (1 - t) * (1 - t) * a[1] + 2 * (1 - t) * t * c[1] + t * t * b[1]]); } };
    quadSeg([0, 2.9], [1.35, 1.4], [1.15, -1.6], 8);
    hull.push([0.82, -2.35], [-0.82, -2.35], [-1.15, -1.6]);
    quadSeg([-1.15, -1.6], [-1.35, 1.4], [0, 2.9], 8);
    const hullGeo = geoPrism(hull.filter((p, i) => i === 0 || Math.hypot(p[0] - hull[i - 1][0], p[1] - hull[i - 1][1]) > 1e-4), 0.85, L(cfg.hullColor));
    const geoList = [
      mulGeo(hullGeo, mul(T(0, 0.72, 0), RX(Math.PI / 2))),
      mulGeo(geoBox(1.75, 0.15, 3.6, L(0xb99367)), T(0, 0.72, -0.2)),
      mulGeo(geoBox(1.25, 0.75, 1.2, CL.trimWood), T(0, 1.12, -1.1)),
      mulGeo(geoCyl(0.08, 0.12, 5.4, 12, 1, CL.darkWood), T(0, 3.3, 0.35)),
    ];
    const sail = geoGrid(12, 12, (u, v) => {
      const sx = (u - 0.5) * 2.6, sy = (v - 0.5) * 3.5;
      const z = Math.cos((sx / 1.4) * Math.PI * 0.5) * Math.cos((sy / 1.9) * Math.PI * 0.5) * 0.58;
      return [sx, sy, z];
    }, L(cfg.sailColor), MAT.Foliage);
    geoList.push(mulGeo(sail, mulN(T(0.95, 3.45, 0.35), RY(0.36))));
    for (const g of geoList) pushGeo(mats, g, SC(S));
  });

  // Giàn phơi lưới + lửa trại
  const rX = -11.5, rZ = 31.0, rY = terrainH(rX, rZ);
  for (const px of [-1.7, 1.7]) addProp('Props', mulN(T(rX, rY, rZ), RY(0.38), T(px, 1.3, 0)), geoCyl(0.08, 0.11, 2.7, 10, 1, L(0xb0965c)));
  addProp('Props', mulN(T(rX, rY, rZ), RY(0.38), mulN(T(0, 2.45, 0), RZ(Math.PI / 2))), geoCyl(0.07, 0.07, 3.7, 10, 1, L(0xb0965c)));

  const campX = 9.5, campZ = 30.8, campY = terrainH(campX, campZ);
  for (let i = 0; i < 8; i++) {
    const a = (i / 8) * Math.PI * 2;
    addProp('Details', mulN(T(campX, campY, campZ), T(Math.cos(a) * 0.78, 0.12, Math.sin(a) * 0.78)), createRock(0.28, false));
  }
  addProp('Props', mulN(T(campX, campY, campZ), T(0, 0.58, 0)), geoCyl(0, 0.42, 1.25, 12, 1, L(0xff7b00), MAT.Emissive));

  // Hải Đăng (node riêng để frustum/occlusion cull + occluder)
  const lhX = 29.0, lhZ = 33.0, lhY = terrainH(lhX, lhZ);
  {
    const mats = matsOf('Lighthouse');
    const base = T(lhX * S, (lhY - 0.5) * S, lhZ * S), M = (lm) => mul(base, mul(SC(S), lm));
    pushGeo(mats, geoCyl(3.0, 3.8, 3.0, 24, 1, CL.mossy), M(T(0, 1.3, 0)));
    pushGeo(mats, geoCyl(1.75, 2.65, 12.2, 28, 1, L(0xeee8dc)), M(T(0, 7.9, 0)));
    pushGeo(mats, geoCyl(2.14, 2.34, 2.4, 28, 1, L(0xc24936)), M(T(0, 8.8, 0)));
    pushGeo(mats, geoCyl(2.55, 2.15, 0.55, 28, 1, CL.darkWood), M(T(0, 14.0, 0)));
    pushGeo(mats, geoTorus(2.42, 0.07, 8, 28, Math.PI * 2, CL.darkWood), M(mul(T(0, 14.85, 0), RX(Math.PI / 2))));
    for (let i = 0; i < 12; i++) { const a = (i / 12) * Math.PI * 2; pushGeo(mats, geoCyl(0.05, 0.05, 0.72, 6, 1, CL.darkWood), M(T(Math.cos(a) * 2.42, 14.5, Math.sin(a) * 2.42))); }
    pushGeo(mats, geoCyl(1.48, 1.48, 2.25, 24, 1, L(0xfff8c4), MAT.Emissive), M(T(0, 15.35, 0)));
    pushGeo(mats, geoSphere(1.92, 24, 14, 0, Math.PI / 2, 0, Math.PI * 2, L(0x334155), MAT.Metal), M(T(0, 16.45, 0)));
    // Chùm đèn quét (node động xoay quanh trục Y)
    const an = ANIM_NODES.get('LighthouseBeam') || (matsOf('LighthouseBeam', true), ANIM_NODES.get('LighthouseBeam'));
    an.translation = [lhX * S, (lhY - 0.5 + 15.35) * S, lhZ * S]; an.yaw = 0.0;
    const beamCol = [1.0, 0.88, 0.55]; // màu chính do vật liệu unlit quyết định
    for (const s of [1, -1]) {
      // Nón mở: đỉnh tại gốc, đáy bán kính 6 ở x = ±38
      const cone = geoCyl(6.0, 0.0, 38.0, 20, 1, beamCol, MAT.FXBeam, true);
      const Mc = mulN(SC(S), T(s * 19.0, 0, 0), RZ(s * Math.PI / 2));
      pushGeo(an.mats, cone, Mc);
    }
  }

  // Dừa bãi biển
  for (const [px, pz] of [[-28, 30], [-22, 28], [-15, 27], [-7, 26.5], [14, 28.5], [20, 30.5], [34, 25], [-34, 32]]) {
    const py = terrainH(px, pz);
    if (py > 0.3) for (const g of createPalm(0.95 + rnd() * 0.42)) addProp('Trees', mulN(T(px, py - 0.15, pz), RY(rnd() * Math.PI * 2)), g);
  }

  // ---------- 7. Làng Mái Ngói (dời lên bắc VILLAGE_DZ)
  const houseSpecs = [
    { x: -20.5, z: 14.0, w: 4.6, d: 3.8, h: 3.0, rot: 0.32, roof: 0xc95232 },
    { x: -29.5, z: 11.5, w: 4.2, d: 3.5, h: 2.7, rot: 0.62, roof: 0xd96b38 },
    { x: -24.5, z: 4.0, w: 5.0, d: 4.0, h: 3.3, rot: 0.18, roof: 0xb84228 },
    { x: -34.0, z: 2.0, w: 4.0, d: 3.4, h: 2.6, rot: 0.78, roof: 0xcc5c35 },
    { x: -21.0, z: -4.5, w: 4.4, d: 3.6, h: 2.9, rot: 0.45, roof: 0xd15d2c },
    { x: -30.5, z: -7.5, w: 4.0, d: 3.4, h: 2.7, rot: 0.85, roof: 0xc44b2f },
    { x: -16.0, z: 2.5, w: 3.9, d: 3.2, h: 2.6, rot: -0.35, roof: 0xd46234 },
  ];
  for (const hs of houseSpecs) {
    const z = hs.z + VILLAGE_DZ, y = terrainH(hs.x, z);
    for (const g of createCottage(hs.w, hs.d, hs.h, hs.roof)) addProp('Props', mulN(T(hs.x, y - 0.35, z), RY(hs.rot)), g);
  }
  const stallColors = [0xe11d48, 0x0ea5e9, 0xf59e0b, 0x10b981];
  [[-18.0, 9.2], [-23.8, 9.6], [-26.5, 16.2], [-22.5, 1.0]].forEach(([sx, sz0], i) => {
    const sz = sz0 + VILLAGE_DZ, sy = terrainH(sx, sz);
    const M = mulN(T(sx, sy, sz), RY(0.3 + i * 0.45));
    addProp('Props', M, mulGeo(geoBox(2.6, 0.9, 1.4, CL.darkWood), T(0, 0.45, 0)));
    addProp('Props', M, mulGeo(geoBox(2.9, 0.16, 1.9, L(stallColors[i % 4])), mulN(T(0, 2.05, 0), RX(0.2))));
    for (const px of [-1.15, 1.15]) addProp('Props', M, mulGeo(geoCyl(0.06, 0.06, 2.05, 8, 1, CL.darkWood), T(px, 1.0, 0.58)));
  });
  const vz = (z) => z + VILLAGE_DZ;
  const lA = [-20.5, terrainH(-20.5, vz(14)) + 3.9, vz(14)], lB = [-24.5, terrainH(-24.5, vz(4)) + 3.9, vz(4)], lC = [-21.0, terrainH(-21, vz(-4.5)) + 3.9, vz(-4.5)];
  for (const [A, B] of [[lA, lB], [lB, lC]]) {
    for (let t = 0.2; t <= 0.81; t += 0.2) {
      const p = [lerp(A[0], B[0], t), lerp(A[1], B[1], t) - Math.sin(t * Math.PI) * 0.65, lerp(A[2], B[2], t)];
      for (const g of createLantern(0.95)) addProp('Details', T(p[0], p[1], p[2]), g);
    }
  }
  // Cối xay gió (thân tĩnh + cánh quay)
  const wmX = -37.5, wmZ = 8.0 + VILLAGE_DZ, wmY = terrainH(wmX, wmZ);
  addProp('Props', mulN(T(wmX, wmY - 0.5, wmZ), RY(0.55), T(0, 5.1, 0)), geoCyl(1.65, 2.75, 10.6, 20, 1, L(0xe6d8c3)));
  addProp('Props', mulN(T(wmX, wmY - 0.5, wmZ), RY(0.55), T(0, 11.8, 0)), geoCyl(0, 2.3, 2.9, 20, 1, L(0xb5442b)));
  {
    const an = ANIM_NODES.get('WindmillBlades') || (matsOf('WindmillBlades', true), ANIM_NODES.get('WindmillBlades'));
    const baseM = mulN(T(wmX, wmY - 0.5, wmZ), RY(0.55));
    const pivot = [baseM[0] * 0 + baseM[1] * 9 + baseM[2] * 2.15 + baseM[3], baseM[4] * 0 + baseM[5] * 9 + baseM[6] * 2.15 + baseM[7], baseM[8] * 0 + baseM[9] *9 + baseM[10] * 2.15 + baseM[11]];
    an.translation = [pivot[0] * S, pivot[1] * S, pivot[2] * S]; an.yaw = 0.55;
    for (let i = 0; i < 4; i++) {
      const arm = RZ((i * Math.PI) / 2);
      pushGeo(an.mats, mulGeo(geoBox(0.2, 5.8, 0.2, CL.darkWood), T(0, 2.9, 0)), mul(SC(S), arm));
      const sail = geoGrid(4, 8, (u, v) => [(u - 0.5) * 1.5, (v - 0.5) * 4.3, 0], L(0xfef3c7), MAT.Foliage);
      pushGeo(an.mats, mulGeo(sail, mulN(T(0.76, 3.4, 0.08))), mul(SC(S), arm));
    }
  }
  // Cột cờ
  const fpX = -15.5, fpZ = 12.0 + VILLAGE_DZ, fpY = terrainH(fpX, fpZ);
  addProp('Props', T(fpX, fpY + 2.2, fpZ), geoCyl(0.06, 0.09, 4.6, 10, 1, CL.darkWood));
  addProp('Props', T(fpX + 0.95, fpY + 3.9, fpZ), geoGrid(8, 2, (u, v) => [(u - 0.5) * 1.9, (v - 0.5) * 1.0, 0], L(0xef4444), MAT.Foliage));

  // ---------- 8. Rừng Sương Mù
  for (const [tx, tz] of [[20, -6], [26, -10], [32, -5], [36, 3], [31, 10], [24, 14], [19, 6], [39, -3], [28, 18], [21, -14], [35, 14], [25, 2], [41, 6]]) {
    const ty = terrainH(tx, tz);
    if (ty > 0.6 && !inRunwayClear(tx, tz)) for (const g of createAncientTree(0.88 + rnd() * 0.5)) addProp('Trees', mulN(T(tx, ty - 0.3, tz), RY(rnd() * Math.PI * 2)), g);
  }
  const archX = 22.8, archZ = 5.5, archY = terrainH(archX, archZ);
  {
    const M = mulN(T(archX, archY - 0.2, archZ), RY(-0.6));
    addProp('Props', M, mulGeo(geoTorus(2.15, 0.52, 10, 24, Math.PI, CL.mossy), T(0, 2.6, 0)));
    for (const px of [-2.15, 2.15]) addProp('Props', M, mulGeo(geoBox(1.1, 2.8, 1.1, CL.mossy), T(px, 1.4, 0)));
  }
  const brStart = [24.5, terrainH(24.5, -1.5) + 0.55, -1.5], brEnd = [32.5, terrainH(32.5, 4.8) + 0.55, 4.8];
  for (let i = 0; i <= 18; i++) {
    const t = i / 18;
    const p = [lerp(brStart[0], brEnd[0], t), lerp(brStart[1], brEnd[1], t) - Math.sin(t * Math.PI) * 1.15, lerp(brStart[2], brEnd[2], t)];
    const yaw = Math.atan2(brEnd[0] - p[0], brEnd[2] - p[2]);
    addProp('Props', mulN(T(p[0], p[1], p[2]), RY(yaw)), geoBox(2.05, 0.18, 0.48, CL.darkWood));
  }
  for (let i = 0; i < 32; i++) {
    const mx = 19.0 + rnd() * 21.0, mz = -9.0 + rnd() * 24.0, my = terrainH(mx, mz);
    if (my > 0.7 && my < 9.0 && !inRunwayClear(mx, mz)) {
      addProp('Details', T(mx, my + 0.24, mz), geoCyl(0.07, 0.11, 0.48, 8, 1, L(0xd1fae5)));
      addProp('Details', T(mx, my + 0.44, mz), geoSphere(0.28 + rnd() * 0.16, 12, 8, 0, Math.PI / 2, 0, Math.PI * 2, L(0x34d399), MAT.Emissive));
    }
  }
  // Màn sương rừng (mặt mỏng trong suốt)
  addProp('Props', mulN(T(28.5, 4.1, 2.5), RX(-Math.PI / 2)), geoCircle(20, 28, [0.83, 0.96, 0.92], MAT.FXMist));

  // ---------- 9. Thác Đá Bắc
  {
    const wf = geoGrid(16, 20, (u, v) => [(u - 0.5) * 7.0, (v - 0.5) * 12.2, 0], [0.73, 0.9, 0.99], MAT.FXWater);
    addProp('Props', mulN(T(0, 5.8, -26.4), RX(-0.2)), wf);
  }
  addProp('Props', mulN(T(0, 0.24, -32.0), RX(-Math.PI / 2)), geoCircle(8.6, 36, [0.13, 0.83, 0.93], MAT.FXPool));
  for (let i = 0; i < 14; i++) {
    const a = (i / 14) * Math.PI * 2;
    if (Math.sin(a) > 0.52) continue;
    const r = 8.4 + rnd() * 3.2, bx = Math.cos(a) * r, bz = -32.0 + Math.sin(a) * r;
    addProp('Props', T(bx, Math.max(0.25, terrainH(bx, bz)) + 0.15, bz), createRock(1.25 + rnd() * 1.1, true));
  }

  // ---------- 10. Đồng cỏ giữa đảo: cây, hoa (hoa thật do OpenGrass phủ), đá tảng
  for (let i = 0; i < 74; i++) {
    const a = rnd() * Math.PI * 2, r = 4.0 + rnd() * 42.0, tx = Math.cos(a) * r * 1.18, tz = Math.sin(a) * r * 0.96;
    if (tz > 22 && Math.abs(tx) < 26) continue;
    if (tx < -12 && tx > -42 && tz > -22 && tz < 8) continue;           // làng (đã dời bắc)
    if (tz < -22 && Math.abs(tx) < 12) continue;
    if (tx > 18 && tz > -14 && tz < 16) continue;
    if (inRunwayClear(tx, tz)) continue;
    const ty = terrainH(tx, tz);
    if (ty > 2.2) {
      const pine = rnd() > 0.45;
      const geos = pine ? createPine(0.85 + rnd() * 0.55) : createOak(0.82 + rnd() * 0.45);
      for (const g of geos) addProp('Trees', mulN(T(tx, ty - 0.25, tz), RY(rnd() * Math.PI * 2)), g);
    }
  }
  for (let i = 0; i < 48; i++) {
    const a = rnd() * Math.PI * 2, r = 18 + rnd() * 44, rx = Math.cos(a) * r * 1.18, rz = Math.sin(a) * r * 0.98;
    const ry = terrainH(rx, rz);
    if (ry > -1.0 && ry < 10.0 && !inRunwayClear(rx, rz)) addProp('Props', T(rx, ry + 0.1, rz), createRock(0.8 + rnd() * 1.45, ry > 1.8));
  }
  void rw;
  stats.tris = terrainStats.triTotal;
  return stats;
}

// ============================================================ 4. GHI GLB
const MATERIALS = [
  { name: 'IslandTerrain', pbr: { baseColorFactor: [1, 1, 1, 1], metallicFactor: 0.0, roughnessFactor: 0.94 } },
  { name: 'IslandOpaque', pbr: { baseColorFactor: [1, 1, 1, 1], metallicFactor: 0.0, roughnessFactor: 0.86 } },
  { name: 'IslandFoliage', pbr: { baseColorFactor: [1, 1, 1, 1], metallicFactor: 0.0, roughnessFactor: 0.82 }, doubleSided: true },
  { name: 'IslandMetal', pbr: { baseColorFactor: [1, 1, 1, 1], metallicFactor: 0.62, roughnessFactor: 0.36 } },
  { name: 'IslandEmissive', pbr: { baseColorFactor: [1, 1, 1, 1], metallicFactor: 0.0, roughnessFactor: 0.4, emissiveFactor: [1.0, 0.62, 0.28] } },
  { name: 'FX_Water', pbr: { baseColorFactor: [0.45, 0.78, 0.96, 0.78], metallicFactor: 0.0, roughnessFactor: 0.15 }, doubleSided: true, alphaMode: 'BLEND', unlit: true },
  { name: 'FX_Beam', pbr: { baseColorFactor: [1.0, 0.86, 0.5, 0.16], metallicFactor: 0.0, roughnessFactor: 1.0 }, doubleSided: true, alphaMode: 'BLEND', unlit: true },
  { name: 'FX_Pool', pbr: { baseColorFactor: [0.13, 0.78, 0.88, 0.84], metallicFactor: 0.0, roughnessFactor: 0.12 }, alphaMode: 'BLEND', unlit: true },
  { name: 'FX_Mist', pbr: { baseColorFactor: [0.85, 0.96, 0.93, 0.14], metallicFactor: 0.0, roughnessFactor: 1.0 }, doubleSided: true, alphaMode: 'BLEND', unlit: true },
];
const MAT_INDEX = new Map(MATERIALS.map((m, i) => [m.name, i]));

function writeGLB(outPath) {
  const json = {
    asset: { version: '2.0', generator: 'windward-horizon tools/build_echo_isle.mjs' },
    scene: 0, scenes: [{ name: 'EchoIsle', nodes: [0] }],
    nodes: [{ name: 'EchoIsle', children: [] }],
    meshes: [], materials: [], accessors: [], bufferViews: [], buffers: [],
  };
  for (const m of MATERIALS) {
    const mat = { name: m.name, pbrMetallicRoughness: m.pbr };
    if (m.doubleSided) mat.doubleSided = true;
    if (m.alphaMode) mat.alphaMode = m.alphaMode;
    if (m.unlit) mat.extensions = { KHR_materials_unlit: {} };
    json.materials.push(mat);
  }
  const chunks = []; let byteLen = 0;
  const stats = { nodes: 0, meshes: 0, prims: 0, verts: 0, tris: 0 };
  function align() { const pad = (4 - (byteLen % 4)) % 4; if (pad) { chunks.push(Buffer.alloc(pad)); byteLen += pad; } }
  function addView(buf, target) {
    align(); const off = byteLen; chunks.push(buf); byteLen += buf.length;
    const v = { buffer: 0, byteOffset: off, byteLength: buf.length };
    if (target) v.target = target;
    json.bufferViews.push(v); return json.bufferViews.length - 1;
  }
  function addAcc(view, compType, count, type, opts = {}) {
    const a = { bufferView: view, componentType: compType, count, type };
    if (opts.normalized) a.normalized = true;
    if (opts.minmax) { a.min = opts.minmax[0]; a.max = opts.minmax[1]; }
    json.accessors.push(a); return json.accessors.length - 1;
  }
  function addMesh(name, mats) {
    const prims = [];
    for (const [matName, d] of mats) {
      const vc = d.p.length / 3;
      if (vc === 0 || d.idx.length === 0) continue;
      const pos = new Float32Array(d.p), nrm = new Float32Array(d.n), col = new Uint8Array(vc * 4);
      const mn = [Infinity, Infinity, Infinity], mx = [-Infinity, -Infinity, -Infinity];
      for (let i = 0; i < vc; i++) {
        for (let k = 0; k < 3; k++) { const v = pos[i * 3 + k]; if (v < mn[k]) mn[k] = v; if (v > mx[k]) mx[k] = v; }
        col[i * 4] = Math.round(clamp(d.c[i * 3], 0, 1) * 255);
        col[i * 4 + 1] = Math.round(clamp(d.c[i * 3 + 1], 0, 1) * 255);
        col[i * 4 + 2] = Math.round(clamp(d.c[i * 3 + 2], 0, 1) * 255);
        col[i * 4 + 3] = 255;
      }
      const aPos = addAcc(addView(Buffer.from(pos.buffer), 34962), 5126, vc, 'VEC3', { minmax: [mn, mx] });
      const aNrm = addAcc(addView(Buffer.from(nrm.buffer), 34962), 5126, vc, 'VEC3');
      const aCol = addAcc(addView(Buffer.from(col.buffer), 34962), 5121, vc, 'VEC4', { normalized: true });
      let idxBuf, compType;
      if (vc <= 65535) { idxBuf = Buffer.from(new Uint16Array(d.idx).buffer); compType = 5123; }
      else { idxBuf = Buffer.from(new Uint32Array(d.idx).buffer); compType = 5125; }
      const aIdx = addAcc(addView(idxBuf, 34963), compType, d.idx.length, 'SCALAR');
      prims.push({ attributes: { POSITION: aPos, NORMAL: aNrm, COLOR_0: aCol }, indices: aIdx, material: MAT_INDEX.get(matName) });
      stats.prims++; stats.verts += vc; stats.tris += d.idx.length / 3;
    }
    if (prims.length === 0) return -1;
    json.meshes.push({ name, primitives: prims });
    return json.meshes.length - 1;
  }
  // Node tĩnh (hình học đã ở toạ độ thế giới, không cần transform)
  const names = [...NODES.keys()].sort();
  for (const name of names) {
    const mi = addMesh(name, NODES.get(name));
    if (mi < 0) continue;
    json.nodes.push({ name, mesh: mi });
    json.nodes[0].children.push(json.nodes.length - 1);
    stats.nodes++; stats.meshes++;
  }
  // Node động: chỉ có translation + quay quanh Y (runtime quay thêm quanh trục cục bộ)
  for (const [name, an] of ANIM_NODES) {
    const mi = addMesh(name, an.mats);
    if (mi < 0) continue;
    const node = { name, mesh: mi, translation: an.translation };
    if (Math.abs(an.yaw) > 1e-9) node.rotation = [0, Math.sin(an.yaw / 2), 0, Math.cos(an.yaw / 2)];
    json.nodes.push(node);
    json.nodes[0].children.push(json.nodes.length - 1);
    stats.nodes++; stats.meshes++;
  }
  if (Object.keys(MATERIALS[5]).length && true) json.extensionsUsed = ['KHR_materials_unlit'];
  json.buffers.push({ byteLength: byteLen });
  align();
  let jsonBuf = Buffer.from(JSON.stringify(json), 'utf8');
  const jpad = (4 - (jsonBuf.length % 4)) % 4;
  if (jpad) jsonBuf = Buffer.concat([jsonBuf, Buffer.alloc(jpad, 0x20)]);
  const binBuf = Buffer.concat(chunks);
  const header = Buffer.alloc(12);
  header.writeUInt32LE(0x46546C67, 0); header.writeUInt32LE(2, 4); header.writeUInt32LE(12 + 8 + jsonBuf.length + 8 + binBuf.length, 8);
  const jh = Buffer.alloc(8); jh.writeUInt32LE(jsonBuf.length, 0); jh.writeUInt32LE(0x4E4F534A, 4);
  const bh = Buffer.alloc(8); bh.writeUInt32LE(binBuf.length, 0); bh.writeUInt32LE(0x004E4942, 4);
  fs.writeFileSync(outPath, Buffer.concat([header, jh, jsonBuf, bh, binBuf]));
  return stats;
}

// ============================================================ 5. GHI BẢNG ĐỘ CAO
function writeHeightBin(outPath) {
  const nx = Math.round(HEIGHT_RECT.w / HEIGHT_RECT.step) + 1, nz = Math.round(HEIGHT_RECT.d / HEIGHT_RECT.step) + 1;
  const buf = new Float32Array(nx * nz);
  let mn = Infinity, mx = -Infinity;
  for (let j = 0; j < nz; j++) for (let i = 0; i < nx; i++) {
    const x = HEIGHT_RECT.x + i * HEIGHT_RECT.step, z = HEIGHT_RECT.z + j * HEIGHT_RECT.step;
    const h = terrainH(x / S, z / S) * S;
    buf[j * nx + i] = h; if (h < mn) mn = h; if (h > mx) mx = h;
  }
  fs.writeFileSync(outPath, Buffer.from(buf.buffer));
  return { nx, nz, mn, mx };
}

// ============================================================ Chạy
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const sceneStats = buildScene();
  const glbStats = writeGLB(OUT_GLB);
  const hStats = writeHeightBin(OUT_HEIGHT);
  console.log(`[echo_isle] GLB ${path.relative(ROOT, OUT_GLB)}: ${(fs.statSync(OUT_GLB).size / 1048576).toFixed(2)} MB, nodes=${glbStats.nodes} meshes=${glbStats.meshes} prims=${glbStats.prims} verts=${glbStats.verts} tris=${Math.round(glbStats.tris)}`);
  console.log(`[echo_isle] height ${hStats.nx}x${hStats.nz} range ${hStats.mn.toFixed(2)}..${hStats.mx.toFixed(2)} m -> ${path.relative(ROOT, OUT_HEIGHT)}`);
  // Kiểm tra nhanh vài mốc
  const rwH = terrainH(0, 13.5) * S, lhH = terrainH(29, 33) * S, bayH = terrainH(0, 44) * S, bluffH = terrainH(0, -26) * S;
  console.log(`[echo_isle] check: runway=${rwH.toFixed(2)} lighthouse=${lhH.toFixed(2)} bay=${bayH.toFixed(2)} bluff=${bluffH.toFixed(2)} (terrainTris=${sceneStats.tris})`);
}
