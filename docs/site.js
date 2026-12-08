// Header and footer of every page on smileapp.app (2026-12-08), so all pages
// look the same and every page links Impressum, Datenschutz and
// Nutzungsbedingungen. A page sets on <body>: data-lang (de|en), data-base
// (path to the site root, e.g. "./" or "../") and data-page (its menu entry).
(function () {
  const body = document.body;
  const lang = body.dataset.lang === 'en' ? 'en' : 'de';
  const base = body.dataset.base || './';
  const page = body.dataset.page || '';
  const home = lang === 'en' ? base + 'en/' : base;
  // The same page in the other language, if there is one (data-alt).
  const alt = body.dataset.alt;
  const T = {
    de: {
      nav: [['so', "So geht's"], ['app', 'Die App'], ['frame', 'Der Frame'], ['preise', 'Preise'], ['hilfe', 'Hilfe']],
      other: 'English', otherHref: alt || base + 'en/', menu: 'Menü', signIn: 'Anmelden', admin: 'Verwaltung',
      about: 'Familienfotos teilen – und auf jedem Tablet als Bilderrahmen zeigen.',
      cols: [
        ['Smile', [["So geht's", home + '#so'], ['Hilfe und Anleitungen', base + 'hilfe/'], ['Preise', home + '#preise'], ['Fragen', home + '#fragen'], ['Smile für Android', 'https://play.google.com/store/apps/details?id=com.smile.smile_app']]],
        ['Rechtliches', [['Impressum', base + 'impressum.html'], ['Datenschutz', base + 'datenschutz.html'], ['Nutzungsbedingungen', base + 'nutzungsbedingungen.html'], ['Konto löschen', base + 'konto-loeschen.html']]],
        ['Kontakt', [['admin@skygraphy.com', 'mailto:admin@skygraphy.com'], ['Verwaltung', base + 'verwaltung.html'], ['English', base + 'en/']]],
      ],
      base: ['© 2026 Skygraphy Copter Technologies e.U. · Waldgasse 13, 3400 Klosterneuburg', 'Fotos auf dieser Seite: gemeinfrei (CC0), Namen erfunden. Preise inkl. MwSt.'],
    },
    en: {
      nav: [['so', 'How it works'], ['app', 'The app'], ['frame', 'The Frame'], ['preise', 'Pricing'], ['hilfe', 'Help']],
      other: 'Deutsch', otherHref: alt || base, menu: 'Menu', signIn: 'Sign in', admin: 'Admin',
      about: 'Share family photos – and show them on any tablet as a photo frame.',
      cols: [
        ['Smile', [['How it works', home + '#so'], ['Help and guides', base + 'en/help/'], ['Pricing', home + '#preise'], ['FAQ', home + '#fragen'], ['Smile for Android', 'https://play.google.com/store/apps/details?id=com.smile.smile_app']]],
        ['Legal', [['Legal notice', base + 'en/legal-notice.html'], ['Privacy', base + 'en/privacy.html'], ['Terms of use', base + 'en/terms.html'], ['Delete account', base + 'en/delete-account.html']]],
        ['Contact', [['admin@skygraphy.com', 'mailto:admin@skygraphy.com'], ['Admin', base + 'verwaltung.html'], ['Deutsch', base]]],
      ],
      base: ['© 2026 Skygraphy Copter Technologies e.U. · Waldgasse 13, 3400 Klosterneuburg, Austria', 'Photos on this page: public domain (CC0), names made up. Prices incl. VAT.'],
    },
  }[lang];
  const S = '<svg viewBox="20 20 60 60" aria-hidden="true"><path fill="#fff" d="M50.47 74Q44.64 74 40.31 72.24Q35.98 70.49 33.56 66.91Q31.15 63.33 31.05 57.94L41.69 57.94Q41.84 60.2 42.93 61.73Q44.01 63.27 45.91 64.04Q47.8 64.81 50.35 64.81Q52.64 64.81 54.3 64.18Q55.96 63.55 56.85 62.42Q57.75 61.29 57.75 59.79Q57.75 58.44 56.92 57.5Q56.09 56.56 54.42 55.84Q52.76 55.11 50.19 54.55L45.23 53.39Q39.18 52.01 35.73 48.87Q32.27 45.73 32.27 40.46Q32.27 36.13 34.63 32.87Q36.98 29.61 41.07 27.8Q45.17 26 50.47 26Q55.9 26 59.88 27.84Q63.87 29.67 66.06 32.95Q68.26 36.23 68.32 40.56L57.69 40.56Q57.47 38.02 55.62 36.6Q53.76 35.19 50.44 35.19Q48.24 35.19 46.74 35.77Q45.23 36.35 44.48 37.37Q43.73 38.39 43.73 39.71Q43.73 41.15 44.57 42.14Q45.42 43.13 46.99 43.79Q48.56 44.45 50.63 44.92L54.67 45.86Q58.06 46.58 60.71 47.82Q63.36 49.06 65.2 50.78Q67.04 52.51 67.99 54.77Q68.95 57.03 68.95 59.82Q68.95 64.24 66.74 67.43Q64.53 70.61 60.4 72.31Q56.27 74 50.47 74Z"/></svg>';
  const person = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><circle cx="12" cy="8.5" r="3.8"/><path d="M4.5 20c1.3-3.6 4.2-5.4 7.5-5.4s6.2 1.8 7.5 5.4"/></svg>';
  const burger = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 7h16M4 12h16M4 17h16"/></svg>';
  const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
  // "Hilfe" is its own section (docs/hilfe, 2026-12-08), the rest are parts of the home page.
  const navLinks = T.nav.map(([id, label]) => id === 'hilfe'
    ? `<a href="${base}${lang === 'en' ? 'en/help/' : 'hilfe/'}"${page === 'help' ? ' aria-current="page"' : ''}>${esc(label)}</a>`
    : `<a href="${page === 'home' ? '#' + id : home + '#' + id}">${esc(label)}</a>`).join('');

  // Signed in to the Verwaltung on this browser: the icon shows the initial.
  let who = '';
  try {
    for (let i = 0; i < localStorage.length; i++) {
      const k = localStorage.key(i);
      if (/^sb-.*-auth-token$/.test(k)) who = (JSON.parse(localStorage.getItem(k))?.user?.email || '').slice(0, 1).toUpperCase();
    }
  } catch (_) {}

  const head = document.createElement('header');
  head.className = 'site-head';
  head.innerHTML = `<div class="wrap">
    <a class="brand" href="${home}" aria-label="Smile"><span class="mark">${S}</span><span class="word">S<b>m</b>ile</span></a>
    <nav class="site-nav" aria-label="${esc(T.menu)}">${navLinks}</nav>
    <div class="head-right">
      <a class="lang" href="${T.otherHref}" lang="${lang === 'de' ? 'en' : 'de'}">${T.other}</a>
      <a class="icon-btn${who ? ' signed-in' : ''}" href="${base}verwaltung.html" title="${esc(who ? T.admin : T.signIn)}" aria-label="${esc(who ? T.admin : T.signIn)}">${who ? esc(who) : person}</a>
      <button class="icon-btn menu-btn" type="button" aria-label="${esc(T.menu)}" aria-expanded="false">${burger}</button>
    </div></div>
    <nav class="menu-panel" aria-label="${esc(T.menu)}">${navLinks}<a href="${T.otherHref}" lang="${lang === 'de' ? 'en' : 'de'}">${T.other}</a></nav>`;
  body.prepend(head);
  // A language chosen by hand sticks (the home page sends non-German browsers to /en/ otherwise).
  head.querySelectorAll('.lang, .menu-panel a[lang]').forEach((a) => a.addEventListener('click', () => { try { localStorage.setItem('smile-lang', lang === 'de' ? 'en' : 'de'); } catch (_) {} }));
  const btn = head.querySelector('.menu-btn'), panel = head.querySelector('.menu-panel');
  btn.addEventListener('click', () => { const open = panel.classList.toggle('open'); btn.setAttribute('aria-expanded', String(open)); });
  panel.addEventListener('click', (e) => { if (e.target.closest('a')) { panel.classList.remove('open'); btn.setAttribute('aria-expanded', 'false'); } });
  const onScroll = () => head.classList.toggle('scrolled', window.scrollY > 8);
  addEventListener('scroll', onScroll, { passive: true }); onScroll();

  const foot = document.createElement('footer');
  foot.className = 'site-foot';
  foot.innerHTML = `<div class="wrap">
    <div class="about"><a class="brand" href="${home}"><span class="mark">${S}</span><span class="word">S<b>m</b>ile</span></a><p>${esc(T.about)}</p></div>
    ${T.cols.map(([h, links]) => `<div><h4>${esc(h)}</h4><ul>${links.map(([l, href]) => `<li><a href="${href}">${esc(l)}</a></li>`).join('')}</ul></div>`).join('')}
    <div class="base"><span>${esc(T.base[0])}</span>${page === 'home' ? `<span>${esc(T.base[1])}</span>` : ''}</div></div>`;
  const gap = document.createElement('div');
  gap.className = 'foot-gap';
  body.append(gap, foot);
})();
