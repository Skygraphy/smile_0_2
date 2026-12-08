// Writes the help guides in both languages and their picture list:
//   node tools/hilfe/build.js && node tools/testsuite/hilfe_bilder.js
//   German:  docs/hilfe/<slug>.html     (texts: anleitungen.js)
//   English: docs/en/help/<slug>.html   (texts: anleitungen.en.js; same
//            steps and pictures as German, pictures from docs/hilfe/img)
//   docs/hilfe/liste.js: the guide list for the overview and the sidebar.
//   docs/hilfe/bilder.json: picture -> testsuite chapter + step title (+crop).
const fs = require('fs'), path = require('path');
const root = path.join(__dirname, '..', '..');
const out = path.join(root, 'tools', 'testsuite', 'out');
const de = require('./anleitungen.js');
const en = require('./anleitungen.en.js');

const L = {
  de: { dir: path.join(root, 'docs', 'hilfe'), img: 'img/', base: '../', overview: 'Hilfe', handy: 'Am Handy', tablet: 'Am Tablet',
    need: 'Das brauchst du', tips: '✓ Gut zu wissen', fix: 'Wenn etwas nicht klappt', next: 'Wie geht es weiter?', suffix: 'Smile Hilfe',
    note: '' },
  en: { dir: path.join(root, 'docs', 'en', 'help'), img: '../../hilfe/img/', base: '../../', overview: 'Help', handy: 'On the phone', tablet: 'On the tablet',
    need: 'What you need', tips: '✓ Good to know', fix: 'If something does not work', next: 'What next?', suffix: 'Smile Help',
    note: '<p class="langnote">The pictures show the German version of the app; the English one looks the same with English words.</p>' },
};
const ROLES = {
  de: { 'Ich richte Smile ein': ['admin', 'Für alle, die einen Space anlegen: die Familie, den Verein, das Team.'],
    'Ich wurde eingeladen': ['member', 'Für alle, die mitmachen: Fotos schicken, Alben ansehen, Bescheid bekommen.'],
    'Am Frame': ['frame', 'Für alle, die vor dem Bilderrahmen sitzen – und die, die ihn aufstellen.'] },
  en: { "I'm setting up Smile": ['admin', 'For everyone creating a Space: the family, the club, the team.'],
    'I was invited': ['member', 'For everyone joining in: sending photos, viewing albums, getting notified.'],
    'On the Frame': ['frame', 'For everyone sitting in front of the photo frame – and those who set it up.'] },
};

const steps = {};
const deviceOf = (ch, title) => {
  steps[ch] ??= JSON.parse(fs.readFileSync(path.join(out, ch, 'steps.json'), 'utf8')).steps;
  const s = steps[ch].find((x) => x.title === title);
  if (!s) throw new Error(`Schritt „${title}“ fehlt in ${ch}`);
  return s.device === 'S26' ? 'ph' : 'tb';
};
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const plain = (s) => String(s).replace(/<[^>]+>/g, '');
const firstSentence = (s) => plain(s).split(/(?<=[.!?:])\s/)[0];

// The English guides: German structure, English words.
function english(g) {
  const t = en[g.slug];
  if (!t) throw new Error(`englischer Text fehlt: ${g.slug}`);
  if (t.steps.length !== g.steps.length) throw new Error(`${g.slug}: ${t.steps.length} statt ${g.steps.length} Schritte`);
  const caps = (imgs, c, where) => (imgs || []).map((x, i) => {
    if (!c || c[i] === undefined) throw new Error(`${g.slug}: Bildunterschrift fehlt (${where} ${i + 1})`);
    return [x[0], x[1], c[i], x[3]];
  });
  return { ...g, ...t, steps: g.steps.map((s, i) => ({ ...s, h: t.steps[i].h, p: t.steps[i].p, img: caps(s.img, t.steps[i].cap, 'Schritt ' + (i + 1)) })),
    tipImg: caps(g.tipImg, t.tipCap, 'Tipp'), fixImg: caps(g.fixImg, t.fixCap, 'Fix'),
    next: (g.next || []).map(([slug], i) => [slug, t.next[i]]) };
}

const bilder = { _info: 'Bilder der Hilfe aus der Testsuite (tools/testsuite/hilfe_bilder.js): Name -> Kapitel, Schritt-Titel, Zuschnitt (x,y,w,h). Geschrieben von tools/hilfe/build.js.' };
const lists = { de: [], en: [] };

for (const lang of ['de', 'en']) {
  const T = L[lang];
  fs.mkdirSync(T.dir, { recursive: true });
  const guides = lang === 'de' ? de : de.map(english);
  const bySlug = Object.fromEntries(guides.map((g) => [g.slug, g]));
  for (const g of guides) {
    let n = 0;
    const shots = (list) => {
      if (!list || !list.length) return '';
      return `<div class="shots">${list.map(([ch, title, cap, crop]) => {
        const name = `${g.slug}-${++n}.jpg`;
        if (lang === 'de') bilder[name] = crop ? { ch, step: title, crop } : { ch, step: title };
        const kind = deviceOf(ch, title) + (crop ? ' small' : '');
        return `<figure class="${kind}"><img src="${T.img}${name}" alt="${esc(cap)}" loading="lazy"><figcaption>${esc(cap)}</figcaption></figure>`;
      }).join('')}</div>`;
    };
    const body = [
      `<div class="crumb"><a href="./">${T.overview}</a> › ${esc(g.role)}</div>`,
      `<h1>${esc(g.title)}</h1>`,
      `<p class="intro">${g.intro}</p>`,
      `<div class="meta"><span>⏱ ${esc(g.time)}</span><span>👤 ${esc(g.who)}</span></div>`,
      T.note,
      g.need ? `<div class="need"><h3>${T.need}</h3><ul>${g.need.map((x) => `<li>${x}</li>`).join('')}</ul></div>` : '',
      ...g.steps.map((s, i) => `<section class="step"><span class="n">${i + 1}</span><div>
      <span class="where${s.where === 'tablet' ? ' tab' : ''}">${s.where === 'tablet' ? T.tablet : T.handy}</span>
      <h2>${esc(s.h)}</h2>
      ${s.p.map((p) => `<p>${p}</p>`).join('\n      ')}
      ${shots(s.img)}
    </div></section>`),
      g.tips ? `<div class="box tip"><h3>${T.tips}</h3><ul>${g.tips.map((x) => `<li>${x}</li>`).join('')}</ul>${shots(g.tipImg)}</div>` : '',
      g.fix ? `<div class="box fix"><h3>${T.fix}</h3><ul>${g.fix.map((x) => `<li>${x}</li>`).join('')}</ul>${shots(g.fixImg)}</div>` : '',
      g.next ? `<h2 class="next-h">${T.next}</h2><div class="next">${g.next.map(([slug, label]) => `<a href="${slug}.html"><b>${esc(label)}</b><small>${esc(firstSentence(bySlug[slug].intro))}</small></a>`).join('')}</div>` : '',
    ].filter(Boolean).join('\n    ');
    const other = lang === 'de' ? `../en/help/${g.slug}.html` : `../../hilfe/${g.slug}.html`;
    fs.writeFileSync(path.join(T.dir, g.slug + '.html'), `<!doctype html>
<html lang="${lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>${esc(g.title)} – ${T.suffix}</title>
<meta name="description" content="${esc(plain(g.intro))}">
<meta name="theme-color" content="#0E0C0C">
<link rel="icon" type="image/png" href="${T.base}favicon.png">
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700;800&display=swap">
<link rel="stylesheet" href="${T.base}site.css">
<link rel="stylesheet" href="${T.base}hilfe/hilfe.css">
</head>
<!-- Written by tools/hilfe/build.js from tools/hilfe/anleitungen${lang === 'en' ? '.en' : ''}.js: change it there. -->
<body data-lang="${lang}" data-base="${T.base}" data-page="help" data-guide="${g.slug}" data-alt="${other}">
<div class="wrap guide">
  <nav class="side" id="side" aria-label="${lang === 'de' ? 'Alle Anleitungen' : 'All guides'}"></nav>
  <article class="art">
    ${body}
  </article>
</div>
<script src="${T.base}hilfe/liste.js"></script>
<script src="${T.base}hilfe/hilfe.js"></script>
<script src="${T.base}site.js"></script>
</body>
</html>
`);
    // Grouped by role, in the order the guides come.
    let group = lists[lang].find((r) => r.title === g.role);
    if (!group) lists[lang].push(group = { role: ROLES[lang][g.role][0], title: g.role, text: ROLES[lang][g.role][1], guides: [] });
    group.guides.push({ slug: g.slug, title: g.title });
  }
}
fs.writeFileSync(path.join(L.de.dir, 'bilder.json'), JSON.stringify(bilder, null, 2) + '\n');
fs.writeFileSync(path.join(L.de.dir, 'liste.js'), `// Written by tools/hilfe/build.js: the guides by role, for the overview and the sidebar.\nwindow.HILFE = ${JSON.stringify(lists, null, 1)};\n`);
console.log(`${de.length} Anleitungen je Sprache, ${Object.keys(bilder).length - 1} Bilder`);
