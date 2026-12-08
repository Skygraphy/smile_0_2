// Writes the help guides docs/hilfe/<slug>.html from anleitungen.js and adds
// their pictures to docs/hilfe/bilder.json; then cuts the pictures:
//   node tools/hilfe/build.js && node tools/testsuite/hilfe_bilder.js
// (frame-verbinden.html is written by hand and only keeps its own entries.)
const fs = require('fs'), path = require('path');
const root = path.join(__dirname, '..', '..');
const help = path.join(root, 'docs', 'hilfe');
const out = path.join(root, 'tools', 'testsuite', 'out');
const guides = require('./anleitungen.js');

const bilderFile = path.join(help, 'bilder.json');
const bilder = JSON.parse(fs.readFileSync(bilderFile, 'utf8'));
// Pictures of generated guides are rebuilt from scratch.
for (const k of Object.keys(bilder)) if (guides.some((g) => k.startsWith(g.slug + '-'))) delete bilder[k];

const steps = {};
const deviceOf = (ch, title) => {
  steps[ch] ??= JSON.parse(fs.readFileSync(path.join(out, ch, 'steps.json'), 'utf8')).steps;
  const s = steps[ch].find((x) => x.title === title);
  if (!s) throw new Error(`Schritt „${title}“ fehlt in ${ch}`);
  return s.device === 'S26' ? 'ph' : 'tb';
};
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
// The first sentence of a guide's intro, as the hint under a link.
const short = (g) => (g.intro || '').replace(/<[^>]+>/g, '').split(/(?<=[.!?:])s/)[0];
const byslug = Object.fromEntries(guides.map((g) => [g.slug, g]));
byslug['frame-verbinden'] = { title: 'Ein Tablet als Frame verbinden', intro: 'So wird ein Tablet zum Bilderrahmen.' };

for (const g of guides) {
  let n = 0;
  const shots = (list) => {
    if (!list || !list.length) return '';
    return `<div class="shots">${list.map(([ch, title, cap]) => {
      const name = `${g.slug}-${++n}.jpg`;
      bilder[name] = { ch, step: title };
      const kind = deviceOf(ch, title);
      return `<figure class="${kind}"><img src="img/${name}" alt="${esc(cap)}" loading="lazy"><figcaption>${esc(cap)}</figcaption></figure>`;
    }).join('')}</div>`;
  };
  const body = [
    `<div class="crumb"><a href="./">Hilfe</a> › ${esc(g.role)}</div>`,
    `<h1>${esc(g.title)}</h1>`,
    `<p class="intro">${g.intro}</p>`,
    `<div class="meta"><span>⏱ ${esc(g.time)}</span><span>👤 ${esc(g.who)}</span></div>`,
    g.need ? `<div class="need"><h3>Das brauchst du</h3><ul>${g.need.map((x) => `<li>${x}</li>`).join('')}</ul></div>` : '',
    ...g.steps.map((s, i) => `<section class="step"><span class="n">${i + 1}</span><div>
      <span class="where${s.where === 'tablet' ? ' tab' : ''}">${s.where === 'tablet' ? 'Am Tablet' : 'Am Handy'}</span>
      <h2>${esc(s.h)}</h2>
      ${s.p.map((p) => `<p>${p}</p>`).join('\n      ')}
      ${shots(s.img)}
    </div></section>`),
    g.tips ? `<div class="box tip"><h3>✓ Gut zu wissen</h3><ul>${g.tips.map((x) => `<li>${x}</li>`).join('')}</ul>${shots(g.tipImg)}</div>` : '',
    g.fix ? `<div class="box fix"><h3>Wenn etwas nicht klappt</h3><ul>${g.fix.map((x) => `<li>${x}</li>`).join('')}</ul>${shots(g.fixImg)}</div>` : '',
    g.next ? `<h2 style="font-size:20px;margin:0 0 4px">Wie geht es weiter?</h2><div class="next">${g.next.map(([slug, label]) => `<a href="${slug}.html"><b>${esc(label)}</b><small>${esc(short(byslug[slug]))}</small></a>`).join('')}</div>` : '',
  ].filter(Boolean).join('\n    ');
  const plain = g.intro.replace(/<[^>]+>/g, '');
  const html = `<!doctype html>
<html lang="de">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>${esc(g.title)} – Smile Hilfe</title>
<meta name="description" content="${esc(plain)}">
<meta name="theme-color" content="#0E0C0C">
<link rel="icon" type="image/png" href="../favicon.png">
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700;800&display=swap">
<link rel="stylesheet" href="../site.css">
<link rel="stylesheet" href="hilfe.css">
</head>
<!-- Written by tools/hilfe/build.js from tools/hilfe/anleitungen.js: change it there. -->
<body data-lang="de" data-base="../" data-page="help" data-guide="${g.slug}">
<div class="wrap guide">
  <nav class="side" id="side" aria-label="Alle Anleitungen"></nav>
  <article class="art">
    ${body}
  </article>
</div>
<script src="hilfe.js"></script>
<script src="../site.js"></script>
</body>
</html>
`;
  fs.writeFileSync(path.join(help, g.slug + '.html'), html);
}
fs.writeFileSync(bilderFile, JSON.stringify(bilder, null, 2) + '\n');
console.log(`${guides.length} Anleitungen, ${Object.keys(bilder).filter((k) => !k.startsWith('_')).length} Bilder in der Liste`);
