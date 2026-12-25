// "Paper swallows": dusk over a rooftop with one lit loft window. The birds are the ones from the
// icon, folded from paper; they circle and glide home to the light. Drawn on a 2D canvas.

const BODY = new Path2D('M170,557 C254.8,558.6 331.9,566.8 414,574.2 C458.8,523.9 495.7,467.1 428.1,396.4 C387.5,354 325.2,313.4 265,283 C415.1,290.9 583,326.7 668,443 C677,421 700,405.6 730,400.3 C760.9,394.8 789,406.2 808,434.2 C823.3,438.4 838.1,440.8 853,447 C839,451.8 825.5,454.1 811,458 C760.1,474.6 747.5,503.1 760,540 C726.7,608.2 668.9,651.9 594.4,666 C517.7,680.5 456.4,633.4 381.8,648.6 C312.2,662.8 247.3,696.7 180,723 C226.9,685.7 274.8,655 325,618 C277,591.6 221.4,577.1 170,557 Z');
const WING = new Path2D('M387,605 C472.9,537 567.8,491.8 668,443 C662.2,461.2 660.5,477.7 659,496 C566.7,532.5 477.4,568.7 387,605 Z');
const THROAT = new Path2D('M811,458 C778.3,462.6 738.5,468.1 716.1,494.1 C697.9,515.5 700.5,560 680,591 C711.1,584.9 736.6,563.6 760,540 C775.5,511.1 788.1,482.6 811,458 Z');
const LOOP = 24; // seconds
const TAU = Math.PI * 2;

const seeded = (n) => { let s = n; return () => { s = (s * 16807) % 2147483647; return s / 2147483647; }; };

/** `text`: where words sit on a narrow screen ('top' or 'bottom'); on a wide one they are on the right. */
export function loftScene(host, { text = 'bottom' } = {}) {
  const canvas = document.createElement('canvas');
  host.replaceChildren(canvas);
  const g = canvas.getContext('2d');
  const still = matchMedia('(prefers-reduced-motion: reduce)');
  const rnd = seeded(41);
  const stars = Array.from({ length: 90 }, () => ({ x: rnd(), y: rnd() ** 1.6, r: 0.5 + rnd() * 1, p: rnd() * TAU, k: 1 + Math.floor(rnd() * 4) }));
  // Far birds are small, slow and dim; near ones larger. Whole laps per loop, so there is no seam.
  const birds = Array.from({ length: 9 }, (_, i) => { const near = (i + 1) / 9; return { near, a: rnd() * TAU, laps: i % 3 === 0 ? 2 : 1, rx: 0.08 + rnd() * 0.16, ry: 0.07 + rnd() * 0.13, cx: 0.26 + rnd() * 0.1, cy: 0.2 + rnd() * 0.22, flap: rnd() * TAU, dx: 0, dy: 0 }; });
  const pointer = { x: -1e4, y: -1e4 };
  let W = 0;
  let H = 0;
  let ground = null;
  let raf = 0;
  let last = 0;
  let t = 7;

  // The part of the picture the flock keeps to: [x, width, y, height].
  let sky = [0, 1, 0, 1];
  const place = (b, a) => [
    (sky[0] + (b.cx + Math.cos(a) * b.rx) * sky[1]) * W,
    (sky[2] + (b.cy + Math.sin(a) * b.ry + Math.sin(a * 2) * 0.03) * sky[3]) * H,
  ];

  const size = () => {
    const r = Math.min(devicePixelRatio || 1, 2);
    W = host.clientWidth;
    H = host.clientHeight;
    if (!W || !H) return;
    sky = W > 820 ? [0, 1, 0, 1] : text === 'top' ? [-0.05, 1.7, 0.55, 0.2] : [-0.05, 1.7, 0, 0.62];
    canvas.width = W * r;
    canvas.height = H * r;
    g.setTransform(r, 0, 0, r, 0, 0);
    ground = document.createElement('canvas');
    ground.width = canvas.width;
    ground.height = canvas.height;
    const k = ground.getContext('2d');
    k.setTransform(r, 0, 0, r, 0, 0);
    drawGround(k, W, H);
    draw();
  };

  const draw = () => {
    g.drawImage(ground, 0, 0, W, H);
    for (const s of stars) {
      g.globalAlpha = 0.25 + 0.45 * (0.5 + 0.5 * Math.sin((t / LOOP) * TAU * s.k + s.p));
      g.fillStyle = '#FCF3DF';
      g.fillRect(s.x * W, s.y * H * 0.5, s.r, s.r);
    }
    g.globalAlpha = 1;
    const unit = Math.min(W, H * 1.3);
    for (const b of birds) {
      const a = b.a + (t / LOOP) * TAU * b.laps;
      const at = place(b, a);
      const x = at[0] + b.dx;
      const y = at[1] + b.dy;
      const vx = -Math.sin(a) * b.rx * W;
      const vy = (Math.cos(a) * b.ry + Math.cos(a * 2) * 0.06) * H;
      const left = vx < 0;
      const s = (unit * (0.028 + b.near * 0.062)) / 683;
      const beat = 0.82 + 0.18 * Math.sin((t / LOOP) * TAU * (18 + Math.round(b.near * 6)) + b.flap) * (0.35 + 0.65 * Math.max(0, -Math.sin(a)));
      g.save();
      g.translate(x, y);
      g.rotate(Math.max(-0.6, Math.min(0.6, Math.atan2(vy, Math.abs(vx)))) * (left ? -1 : 1));
      g.scale(left ? -s : s, s * beat);
      g.translate(-512, -500);
      g.globalAlpha = 0.35 + b.near * 0.65;
      g.fillStyle = '#FCF3DF';
      g.fill(BODY);
      g.fillStyle = '#C9BFA9';
      g.fill(WING);
      g.fillStyle = '#C75125';
      g.fill(THROAT);
      g.restore();
    }
  };

  const tick = (now) => {
    raf = requestAnimationFrame(tick);
    const dt = Math.min(0.05, (now - last) / 1000);
    last = now;
    t = (t + dt) % LOOP;
    for (const b of birds) { // birds near the pointer swing out of its way and drift back
      const a = b.a + (t / LOOP) * TAU * b.laps;
      const [x, y] = place(b, a);
      const d = Math.hypot(x - pointer.x, y - pointer.y) || 1;
      const push = Math.max(0, 1 - d / 190) * 90 * b.near;
      const ease = 1 - Math.exp(-(push ? 7 : 2) * dt);
      b.dx += (((x - pointer.x) / d) * push - b.dx) * ease;
      b.dy += (((y - pointer.y) / d) * push - b.dy) * ease;
    }
    draw();
  };
  const run = () => { cancelAnimationFrame(raf); if (!still.matches && !document.hidden && W) { last = performance.now(); raf = requestAnimationFrame(tick); } else if (W) draw(); };
  const move = (e) => { const r = canvas.getBoundingClientRect(); pointer.x = e.clientX - r.left; pointer.y = e.clientY - r.top; };
  const watch = new ResizeObserver(size);
  watch.observe(host);
  size();
  run();
  addEventListener('pointermove', move);
  document.addEventListener('visibilitychange', run);
  still.addEventListener('change', run);
  return () => { cancelAnimationFrame(raf); watch.disconnect(); removeEventListener('pointermove', move); document.removeEventListener('visibilitychange', run); still.removeEventListener('change', run); };
}

/** Sky, far roofs, and the near gable with its lit window: everything that does not move. */
function drawGround(k, W, H) {
  const sky = k.createLinearGradient(0, 0, 0, H);
  sky.addColorStop(0, '#111831');
  sky.addColorStop(0.5, '#192241');
  sky.addColorStop(0.78, '#3A3553');
  sky.addColorStop(1, '#8A4B45');
  k.fillStyle = sky;
  k.fillRect(0, 0, W, H);

  const roofs = (y, step, h, color, seed) => {
    const r = seeded(seed);
    k.fillStyle = color;
    k.beginPath();
    k.moveTo(-10, H);
    let x = -step * r();
    k.lineTo(x, y);
    while (x < W + step) {
      const w = step * (0.6 + r() * 0.8);
      const top = y - h * (0.4 + r() * 0.6);
      k.lineTo(x + w / 2, top);
      if (r() > 0.5) { const c = x + w * 0.68; const cy = top + (y - top) * 0.36; k.lineTo(c, cy); k.lineTo(c, cy - h * 0.3); k.lineTo(c + w * 0.09, cy - h * 0.3); k.lineTo(c + w * 0.09, cy + (y - top) * 0.18); }
      k.lineTo(x + w, y);
      x += w;
    }
    k.lineTo(W + step * 2, H);
    k.fill();
  };
  roofs(H * 0.8, 110, 46, '#2A2B49', 7);
  roofs(H * 0.87, 170, 70, '#1D2341', 19);

  // The loft: a broad gable, low and off centre, with the only light in the picture.
  const cx = W * 0.36;
  const top = H * 0.6;
  const half = Math.max(W * 0.42, 300);
  const base = H * 1.06;
  k.fillStyle = '#0E142A';
  k.beginPath();
  k.moveTo(cx - half, base);
  k.lineTo(cx, top);
  k.lineTo(cx + half, base);
  k.fill();
  k.save();
  k.clip();
  k.strokeStyle = 'rgba(252,243,223,.055)';
  k.lineWidth = 1;
  for (let y = top + 16, n = 0; y < H; y += 15, n += 1) for (let x = cx - half - (n % 2) * 13; x < cx + half; x += 26) { k.beginPath(); k.arc(x, y, 13, 0.1, Math.PI - 0.1); k.stroke(); }
  k.restore();
  k.lineWidth = 5;
  k.lineCap = 'round';
  k.strokeStyle = '#27305A';
  k.beginPath();
  k.moveTo(cx - half, base);
  k.lineTo(cx, top);
  k.lineTo(cx + half, base);
  k.stroke();

  const s = Math.max(24, Math.min(H * 0.062, 52));
  const wy = top + (base - top) * 0.42;
  const spill = k.createRadialGradient(cx, wy, s * 0.6, cx, wy, s * 3.4);
  spill.addColorStop(0, 'rgba(252,211,68,.26)');
  spill.addColorStop(1, 'rgba(252,211,68,0)');
  k.fillStyle = spill;
  k.fillRect(cx - s * 4, wy - s * 4, s * 8, s * 8);
  k.fillStyle = '#060A18';
  k.beginPath();
  k.arc(cx, wy, s * 1.16, 0, TAU);
  k.fill();
  const lamp = k.createLinearGradient(0, wy - s, 0, wy + s);
  lamp.addColorStop(0, '#FCD344');
  lamp.addColorStop(1, '#F0A73C');
  k.fillStyle = lamp;
  k.beginPath();
  k.arc(cx, wy, s, 0, TAU);
  k.fill();
  k.save();
  k.clip();
  k.fillStyle = '#7A4A1E'; // a shelf of notebooks behind the glass
  [[-0.62, 0.16, 0.5], [-0.44, 0.12, 0.42], [-0.3, 0.16, 0.56], [0.2, 0.14, 0.46], [0.36, 0.18, 0.38]].forEach(([x, w, h]) => k.fillRect(cx + x * s, wy + s * (0.62 - h), w * s, h * s));
  k.fillRect(cx - s, wy + s * 0.62, s * 2, s * 0.09);
  k.restore();
  k.strokeStyle = '#060A18';
  k.lineWidth = Math.max(3, s * 0.1);
  k.beginPath();
  k.moveTo(cx, wy - s);
  k.lineTo(cx, wy + s);
  k.moveTo(cx - s, wy);
  k.lineTo(cx + s, wy);
  k.stroke();

  // One swallow already home, on the ridge.
  k.save();
  k.translate(cx + half * 0.13, top + (base - top) * 0.13 - 11);
  k.scale(0.045, 0.045);
  k.translate(-512, -500);
  k.fillStyle = '#FCF3DF';
  k.fill(BODY);
  k.fillStyle = '#C9BFA9';
  k.fill(WING);
  k.fillStyle = '#C75125';
  k.fill(THROAT);
  k.restore();
}
