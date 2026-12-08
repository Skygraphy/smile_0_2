// Pictures of the help pages (docs/hilfe) from the latest testsuite run:
//   node hilfe_bilder.js
// docs/hilfe/bilder.json names each picture by chapter and step title (not
// number, numbers shift), optionally cropped. Phones 360 px wide, tablets
// 720 px, JPEG.
const fs = require('fs'), path = require('path'), { execFileSync } = require('child_process');
const ffmpeg = require('ffmpeg-static');
const out = path.join(__dirname, 'out');
const help = path.join(__dirname, '..', '..', 'docs', 'hilfe');
const list = JSON.parse(fs.readFileSync(path.join(help, 'bilder.json'), 'utf8'));
let n = 0;
for (const [name, p] of Object.entries(list)) {
  if (name.startsWith('_')) continue;
  const steps = JSON.parse(fs.readFileSync(path.join(out, p.ch, 'steps.json'), 'utf8')).steps;
  const s = steps.find((x) => x.title === p.step);
  if (!s) throw new Error(`${name}: Schritt „${p.step}“ fehlt in ${p.ch}`);
  const tablet = s.device !== 'S26';
  const vf = [p.crop ? `crop=${p.crop[2]}:${p.crop[3]}:${p.crop[0]}:${p.crop[1]}` : null, `scale=${tablet && !p.crop ? 720 : 360}:-1`].filter(Boolean).join(',');
  execFileSync(ffmpeg, ['-loglevel', 'error', '-y', '-i', path.join(out, p.ch, s.image), '-vf', vf, '-q:v', '4', path.join(help, 'img', name)]);
  n++;
}
console.log(`${n} Bilder in docs/hilfe/img`);
