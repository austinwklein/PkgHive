/* PkgHive theme engine: light/dark + one hue/vibrance pair -> whole palette.
   Foreground colors are computed (WCAG contrast), never hand-picked. */
(function () {
  const KEY = 'pkghive-theme';
  const PRESETS = [
    { n: 'Honey', h: 43, s: 92 }, { n: 'Mint', h: 152, s: 62 }, { n: 'Ocean', h: 212, s: 86 },
    { n: 'Violet', h: 265, s: 78 }, { n: 'Rose', h: 342, s: 80 }, { n: 'Slate', h: 215, s: 14 },
  ];
  let st = Object.assign({ mode: 'auto', h: 43, s: 92 }, JSON.parse(localStorage.getItem(KEY) || '{}'));
  const q = new URLSearchParams(location.search); if (q.get('theme')) st.mode = q.get('theme'); if (q.get('h')) st.h = +q.get('h'); if (q.get('s')) st.s = +q.get('s');

  const hsl2rgb = (h, s, l) => {
    s /= 100; l /= 100;
    const k = n => (n + h / 30) % 12, a = s * Math.min(l, 1 - l);
    const f = n => l - a * Math.max(-1, Math.min(k(n) - 3, 9 - k(n), 1));
    return [f(0), f(8), f(4)];
  };
  const lum = ([r, g, b]) => {
    const c = v => v <= .03928 ? v / 12.92 : Math.pow((v + .055) / 1.055, 2.4);
    return .2126 * c(r) + .7152 * c(g) + .0722 * c(b);
  };
  const ratio = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p); return (x + .05) / (y + .05); };
  const INK = [.04, .07, .06], WHITE = [1, 1, 1];

  function isDark() {
    return st.mode === 'dark' || (st.mode === 'auto' && matchMedia('(prefers-color-scheme: dark)').matches);
  }
  const info = {};
  function apply() {
    const r = document.documentElement, dark = isDark();
    r.dataset.theme = dark ? 'dark' : 'light';
    r.style.setProperty('--h', st.h); r.style.setProperty('--s', st.s + '%');
    // text/icon color placed ON the accent: whichever of ink/white contrasts more
    const acc = hsl2rgb(st.h, st.s, 58);
    const onInk = ratio(acc, INK), onWhite = ratio(acc, WHITE);
    r.style.setProperty('--on-accent', onInk >= onWhite ? 'hsl(160 30% 7%)' : '#fff');
    info.onAccent = Math.max(onInk, onWhite);
    // accent used AS text on cards: walk lightness until AA (4.5:1) against the card surface
    const card = dark ? hsl2rgb(st.h, 18, 11) : WHITE;
    let l = dark ? 62 : 40;
    while (ratio(hsl2rgb(st.h, st.s, l), card) < 4.5 && l > 8 && l < 94) l += dark ? 2 : -2;
    r.style.setProperty('--accent-text', `hsl(${st.h} ${st.s}% ${l}%)`);
    info.accentText = ratio(hsl2rgb(st.h, st.s, l), card);
  }
  function save() { localStorage.setItem(KEY, JSON.stringify(st)); }
  apply();
  matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => { if (st.mode === 'auto') apply(); });

  function badge(v) { return `${v.toFixed(1)}:1 ${v >= 7 ? 'AAA' : v >= 4.5 ? 'AA' : 'low'}`; }

  window.buildThemeControls = function (el) {
    el.innerHTML = `
      <div class="tc-row"><span class="tc-l">Mode</span><div class="seg" data-k="mode">
        ${['light', 'dark', 'auto'].map(m => `<span data-v="${m}">${m[0].toUpperCase() + m.slice(1)}</span>`).join('')}</div></div>
      <div class="tc-row"><span class="tc-l">Accent</span><div class="swatches">
        ${PRESETS.map(p => `<button class="sw" data-h="${p.h}" data-s="${p.s}" title="${p.n}" style="background:hsl(${p.h} ${p.s}% 58%)"></button>`).join('')}</div></div>
      <div class="tc-row"><span class="tc-l">Hue</span><input type="range" class="hue" min="0" max="360" data-k="h"></div>
      <div class="tc-row"><span class="tc-l">Vibrance</span><input type="range" class="vib" min="8" max="100" data-k="s"></div>
      <div class="tc-ratio"><span>Text on accent <b data-r="on"></b></span><span>Accent text on cards <b data-r="txt"></b></span></div>`;
    const refresh = () => {
      el.querySelectorAll('.seg span').forEach(s => s.classList.toggle('on', s.dataset.v === st.mode));
      el.querySelectorAll('.sw').forEach(s => s.classList.toggle('on', +s.dataset.h === st.h && +s.dataset.s === st.s));
      el.querySelector('[data-k=h]').value = st.h; el.querySelector('[data-k=s]').value = st.s;
      el.querySelector('.vib').style.setProperty('--vh', st.h);
      el.querySelector('[data-r=on]').textContent = badge(info.onAccent);
      el.querySelector('[data-r=txt]').textContent = badge(info.accentText);
    };
    el.addEventListener('click', e => {
      const m = e.target.closest('.seg span'), w = e.target.closest('.sw');
      if (m) st.mode = m.dataset.v;
      if (w) { st.h = +w.dataset.h; st.s = +w.dataset.s; }
      if (m || w) { apply(); save(); refresh(); document.dispatchEvent(new Event('themechange')); }
    });
    el.addEventListener('input', e => {
      if (e.target.dataset.k) { st[e.target.dataset.k] = +e.target.value; apply(); save(); refresh(); }
    });
    refresh();
  };

  document.addEventListener('DOMContentLoaded', () => {
    const btn = document.getElementById('themeBtn'), pop = document.getElementById('themePop');
    if (btn && pop) {
      buildThemeControls(pop);
      btn.addEventListener('click', e => { e.stopPropagation(); pop.classList.toggle('open'); });
      document.addEventListener('click', e => { if (!pop.contains(e.target)) pop.classList.remove('open'); });
    }
    const inline = document.getElementById('appearance');
    if (inline) buildThemeControls(inline);
  });
})();
