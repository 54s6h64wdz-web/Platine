/* =========================================================
   Platine — moteur de scratch (AudioWorklet)
   Lit le son échantillon par échantillon à une vitesse variable,
   y compris en marche arrière.
   - hold  : doigt posé sur le disque → tape stop (freinage jusqu'à l'arrêt).
   - follow: le disque tourne sous le doigt → le son suit le doigt.
             Les positions du doigt arrivent par à-coups (60 à 120 fois
             par seconde, avec du « tremblé ») : on les relie par des
             segments droits, avec un petit retard (35 ms) pour toujours
             avoir le point suivant, puis on lisse deux fois la trajectoire.
             La vitesse (= la hauteur du son) devient une courbe douce
             au lieu d'une suite de marches.
   - spin  : doigt relâché : le plateau garde son élan puis revient
             doucement à la vitesse de lecture (moteur de platine)
             ou s'arrête (si la lecture était en pause).
   ========================================================= */
class ScratchProcessor extends AudioWorkletProcessor {
  constructor() {
    super();
    this.ch = null; this.len = 0; this.bsr = sampleRate;
    this.mode = 'idle'; this.pos = 0; this.v = 0; this.target = 0; this.tv = 0;
    this.loop = null; this.g = 0; this.gTarget = 0; this.stopping = false;
    this.cnt = 0; this.settled = true; this.ended = false;
    this.hpX = [0, 0]; this.hpY = [0, 0];            // anti-continu (évite le « pop » doigt immobile)
    this.D = 0.035; this.q = []; this.qi = 0; this.clk = 0; this.latest = 0; this.s1 = 0; this.s2 = 0; this.glide = null;
    this.port.onmessage = e => this.onMsg(e.data);
  }
  ks() { const C = this.cfg || {}, sm = C.smooth ?? 0.05; return sm <= 0 ? 1 : 1 - Math.exp(-1 / (sampleRate * sm / 3)); }
  onMsg(d) {
    const k = this.bsr / sampleRate;                 // échantillons du son par échantillon de sortie
    switch (d.type) {
      case 'load': this.ch = d.channels; this.len = d.channels[0].length; this.bsr = d.sampleRate; break;
      case 'start':
        this.pos = d.pos * this.bsr; this.target = this.pos; this.v = (d.rate || 0) * k;
        this.cfg = d.cfg || {};                        // réglages de la platine (Paramètres)
        this.vmax = (this.cfg.cap || d.vmax || 2) * k;
        this.brake = k / (Math.max(0.03, this.cfg.tapeStop || 0.28) * sampleRate);   // tape stop : ×1 → 0 en 0,28 s par défaut
        this.mode = 'hold'; this.gTarget = 1; this.stopping = false; this.loop = d.loop; this.ended = false;
        this.glide = null; this.q = []; this.qi = 0;
        break;
      case 'drag': {                                 // d.pts : [[instant du doigt (s), rotation depuis le toucher (s de son)], …]
        const P = d.pts; if (!P || !P.length) break;
        if (this.mode === 'hold' || this.mode === 'spin') {
          this.anchor = this.pos - P[0][1] * this.bsr; this.mode = 'follow';
          this.q = []; this.qi = 0; this.clk = P[0][0] - this.D;
          this.s2 = this.pos; this.s1 = this.pos + this.v / this.ks(); this.s0 = this.s1 + this.v / this.ks();   // on part avec la vitesse du moment (pas de cassure)
        }
        if (this.mode !== 'follow') break;
        const q = this.q;
        for (const [t, dl] of P) if (!q.length || t > q[q.length - 1][0]) q.push([t, this.anchor + dl * this.bsr]);
        if (q.length > 64) { const cut = q.length - 32; q.splice(0, cut); this.qi = Math.max(0, this.qi - cut); }
        this.latest = q[q.length - 1][0];
        break;
      }
      case 'release':                                // lancer : vitesse de départ donnée par le geste
        if (d.cfg) { this.cfg = d.cfg; this.vmax = (d.cfg.cap || 2) * k; }
        if (typeof d.v0 === 'number') {
          if (this.mode === 'follow') this.glide = { v: d.v0 * k, n: Math.round(0.04 * sampleRate) };   // on rejoint l'élan en douceur
          else this.v = d.v0 * k;
        }
        this.mode = 'spin'; this.tv = d.targetRate * k; this.loop = d.loop; this.settled = false; break;
      case 'target': this.tv = d.targetRate * k; this.settled = false; break;
      case 'stop': this.gTarget = 0; this.stopping = true; break;
      case 'unload': this.ch = null; this.len = 0; this.mode = 'idle'; this.g = 0; break;   // libère la mémoire
    }
  }
  process(inputs, outputs) {
    const out = outputs[0], n = out[0].length;
    if (!this.ch || (this.mode === 'idle' && this.g < 1e-4)) { for (const o of out) o.fill(0); return true; }
    const sr = sampleRate, bsr = this.bsr;
    const kSlew = 1 - Math.exp(-1 / (sr * 0.08)), follow = 1 / (sr * 0.07), vmax = this.vmax || 2 * bsr / sr;
    const one = bsr / sr;                            // vitesse ×1 (échantillons du son par échantillon de sortie)
    const C = this.cfg || {};
    const acc = (this.tv === 0 ? (C.brake || 0.7) : (C.torque || 0.45)) * one / sr;   // couple du moteur : 0,45× par seconde (frein : 0,7×/s)
    const near = 0.18 * one, kEase = 1 - Math.exp(-1 / (sr * Math.max(0.02, C.ease ?? 0.35)));     // arrivée en douceur
    const kG = 1 - Math.exp(-1 / (sr * 0.004));
    const a = 0.995, L = this.loop, nc = this.ch.length, last = this.len - 2;
    const ks = this.ks(), dt = 1 / sr, q = this.q;
    if (this.mode === 'follow' && this.latest - this.clk > 3 * this.D) this.clk = this.latest - this.D;   // trop de retard : on rattrape
    for (let i = 0; i < n; i++) {
      if (this.mode === 'hold') {                     // tape stop
        this.v = Math.abs(this.v) <= this.brake ? 0 : this.v - this.brake * Math.sign(this.v);
        this.pos += this.v;
      } else if (this.mode === 'follow') {            // le son suit le doigt, trajectoire lissée
        this.clk += dt;
        let tgt;
        if (!q.length) tgt = this.s2;
        else if (this.clk <= q[0][0]) tgt = q[0][1];
        else {
          while (this.qi < q.length - 2 && q[this.qi + 1][0] <= this.clk) this.qi++;
          const A = q[this.qi], B = q[this.qi + 1];
          tgt = !B || this.clk >= B[0] ? (B || A)[1] : A[1] + (B[1] - A[1]) * (this.clk - A[0]) / (B[0] - A[0]);
          if (B && this.clk >= B[0]) this.qi = q.length - 1;
        }
        this.s0 += (tgt - this.s0) * ks; this.s1 += (this.s0 - this.s1) * ks; this.s2 += (this.s1 - this.s2) * ks;
        let st = this.s2 - this.pos;
        st = st > vmax ? vmax : st < -vmax ? -vmax : st;
        this.v = st; this.pos += st;
      }
      else if (this.mode === 'spin' && this.glide) {   // juste après le lâcher : on rejoint l'élan du lancer en 40 ms
        this.v += (this.glide.v - this.v) / Math.max(1, this.glide.n);
        if (--this.glide.n <= 0) { this.v = this.glide.v; this.glide = null; }
        if (this.v > vmax) this.v = vmax; else if (this.v < -vmax) this.v = -vmax;
        this.pos += this.v;
      }
      else if (this.mode === 'spin') {
        // Plateau lourd : il garde son élan dans le sens du lancer, et le moteur
        // (couple limité) le ramène lentement et régulièrement à la vitesse réglée,
        // avec une arrivée en douceur sur la fin.
        const diff = this.tv - this.v;
        if (Math.abs(diff) > near) this.v += (diff > 0 ? acc : -acc);
        else this.v += diff * kEase;
        if (this.tv === 0 && Math.abs(this.v) < 0.003 * one) this.v = 0;
        if (this.v > vmax) this.v = vmax; else if (this.v < -vmax) this.v = -vmax;
        this.pos += this.v;
      }
      if (this.mode === 'follow') {}                 // au doigt : pas de saut de boucle (le doigt garde la main)
      else if (L && this.v > 0 && this.pos >= L[1] * bsr) this.pos -= (L[1] - L[0]) * bsr;     // boucle active
      else if (L && this.v < 0 && this.pos < L[0] * bsr) this.pos += (L[1] - L[0]) * bsr;  // boucle en reverse
      if (this.pos < 0) {
        this.pos = 0;
        if (this.mode === 'spin' && this.v < 0 && this.tv < 0 && !this.ended) { this.ended = true; this.port.postMessage({ type: 'end' }); }
        if (this.mode === 'spin' && this.v < 0) this.v = 0;
      }
      if (this.pos > last) {
        this.pos = last;
        if (this.mode === 'spin' && this.v > 0 && !this.ended) { this.ended = true; this.port.postMessage({ type: 'end' }); }
        if (this.mode === 'spin') this.v = 0;
      }
      this.g += (this.gTarget - this.g) * kG;
      const p = this.pos, i0 = p | 0, f = p - i0;
      for (let c = 0; c < out.length; c++) {
        const d = this.ch[c < nc ? c : nc - 1];
        const x = d[i0] + (d[i0 + 1] - d[i0]) * f;
        const cc = c & 1, y = x - this.hpX[cc] + a * this.hpY[cc];
        this.hpX[cc] = x; this.hpY[cc] = y;
        out[c][i] = y * this.g;
      }
    }
    if (this.stopping && this.g < 1e-3) { this.mode = 'idle'; this.stopping = false; this.g = 0; }
    if (this.mode === 'spin' && !this.settled) {
      const tol = this.tv === 0 ? 1e-9 : 0.01 * Math.abs(this.tv);
      if (Math.abs(this.v - this.tv) <= tol) {
        this.settled = true; this.v = this.tv;
        this.port.postMessage({ type: 'settled', pos: this.pos / bsr, rate: this.tv * sr / bsr, time: currentTime });
      }
    }
    if ((++this.cnt & 3) === 0 && this.mode !== 'idle') this.port.postMessage({ type: 'pos', pos: this.pos / bsr, rate: this.v * sr / bsr, time: currentTime });
    return true;
  }
}
registerProcessor('scratch', ScratchProcessor);
