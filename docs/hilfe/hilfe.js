// The list of guides (docs/hilfe, 2026-12-08): one place for the overview
// and the sidebar of every guide. ready: false = still being written.
const HILFE = [
  { role: 'admin', title: 'Ich richte Smile ein', text: 'Für alle, die einen Space anlegen: die Familie, den Verein, das Team.', guides: [
    { slug: 'erste-schritte', title: 'Erste Schritte: App holen und anmelden' },
    { slug: 'space-und-alben', title: 'Space und Alben anlegen' },
    { slug: 'einladen', title: 'Die Familie einladen' },
    { slug: 'frame-verbinden', title: 'Ein Tablet als Frame verbinden', ready: true },
    { slug: 'fernbedienung', title: 'Den Frame aus der Ferne steuern' },
    { slug: 'bedienstufen', title: 'Bedienstufen und Kindersperre' },
    { slug: 'co-admins', title: 'Co-Admins und Frame-Admins' },
    { slug: 'abo', title: 'Probezeit, Abo und Gutschein' },
    { slug: 'aufraeumen', title: 'Löschen, Papierkorb, Space abgeben' },
  ] },
  { role: 'member', title: 'Ich wurde eingeladen', text: 'Für alle, die mitmachen: Fotos schicken, Alben ansehen, Bescheid bekommen.', guides: [
    { slug: 'einladung-annehmen', title: 'Eine Einladung annehmen' },
    { slug: 'fotos-schicken', title: 'Fotos und Videos schicken' },
    { slug: 'alben-ansehen', title: 'Alben ansehen und Neuigkeiten' },
    { slug: 'ausblenden-loeschen', title: 'Ausblenden, löschen, melden' },
    { slug: 'konto', title: 'Profil, Sprache und Konto' },
  ] },
  { role: 'frame', title: 'Am Frame', text: 'Für alle, die vor dem Bilderrahmen sitzen – und die, die ihn aufstellen.', guides: [
    { slug: 'frame-bedienen', title: 'So bedient man den Frame' },
    { slug: 'lieblingsbilder', title: 'Lieblingsbilder und neue Fotos' },
    { slug: 'frame-aufstellen', title: 'Den Frame gut aufstellen' },
  ] },
];
const ICONS = {
  admin: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3 11.5 12 4l9 7.5"/><path d="M5.5 10v9.5h13V10"/><path d="M10 19.5v-5h4v5"/></svg>',
  member: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="9" cy="8" r="3.3"/><path d="M2.8 19.5c1.1-3.2 3.5-4.8 6.2-4.8s5.1 1.6 6.2 4.8"/><path d="M16 4.8a3.3 3.3 0 0 1 0 6.4M18 14.9c1.6.7 2.6 2.2 3.2 4.6"/></svg>',
  frame: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="2.5" y="5" width="19" height="13" rx="2"/><path d="m6 15 3.5-4 2.5 2.5 2-2 4 3.5"/><circle cx="15.5" cy="9" r="1.2"/></svg>',
};
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
// Where the guides are, seen from this page (the overview may sit elsewhere in a preview).
const P = document.body.dataset.hilfeBase || '';
const item = (g, current) => g.ready
  ? `<li><a href="${P}${g.slug}.html"${g.slug === current ? ' aria-current="page"' : ''}>${esc(g.title)}</a></li>`
  : `<li><span>${esc(g.title)}<small>bald</small></span></li>`;

// The overview: three cards.
const roles = document.getElementById('roles');
if (roles) roles.innerHTML = HILFE.map((r) => `<section class="role"><span class="ic">${ICONS[r.role]}</span><h2>${esc(r.title)}</h2><p>${esc(r.text)}</p><ul class="guides">${r.guides.map((g) => item(g)).join('')}</ul></section>`).join('');

// A guide: the sidebar with all guides, this one marked.
const side = document.getElementById('side');
if (side) side.innerHTML = `<a class="crumb" href="${document.body.dataset.overview || './'}">← Alle Anleitungen</a>` + HILFE.map((r) => `<h4>${esc(r.title)}</h4><ul class="guides">${r.guides.map((g) => item(g, document.body.dataset.guide)).join('')}</ul>`).join('');
