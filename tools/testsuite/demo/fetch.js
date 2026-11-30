// Searches Openverse for CC0 / public-domain photos and downloads candidates.
const fs = require('fs');
const queries = { meer:'sunset sea', blumen:'flowers garden', apfel:'apples', laterne:'christmas lights', see:'lake mountains', kinder:'children playing outdoors', grill:'barbecue' };
(async () => {
  const meta = {};
  for (const [k, q] of Object.entries(queries)) { await new Promise(r=>setTimeout(r,5000));
    const r = await fetch(`https://api.openverse.org/v1/images/?q=${encodeURIComponent(q)}&license=cc0,pdm&extension=jpg&size=large&page_size=6&mature=false`, { headers: { 'user-agent': 'smile-demo/1.0' } });
    const j = await r.json();
    let i = 0;
    for (const x of j.results || []) {
      try {
        const img = await fetch(x.url, { headers: { 'user-agent': 'smile-demo/1.0' } });
        if (!img.ok) continue;
        const name = `${k}_${++i}.jpg`;
        fs.writeFileSync('cand/' + name, Buffer.from(await img.arrayBuffer()));
        meta[name] = { title: x.title, license: x.license, creator: x.creator, source: x.foreign_landing_url, url: x.url };
      } catch {}
      if (i >= 4) break;
    }
    console.log(k, i);
  }
  const old=JSON.parse(fs.readFileSync('cand/meta.json'));Object.assign(old,meta);fs.writeFileSync('cand/meta.json', JSON.stringify(old, null, 1));
})();
