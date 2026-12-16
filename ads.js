/* Zoryn ads: shared by the home page, /advertise and /admin.
   Paste a YouTube or Instagram link, this works out what it is and builds the card. */
(function () {
  const CFG = window.ZORYN_CONFIG || {};
  const KINDS = {
    yt_video:   { label: 'YouTube video',     short: 'YouTube',   verb: 'Watch' },
    yt_channel: { label: 'YouTube channel',   short: 'YouTube',   verb: 'Subscribe' },
    ig_reel:    { label: 'Instagram reel',    short: 'Instagram', verb: 'Watch' },
    ig_profile: { label: 'Instagram profile', short: 'Instagram', verb: 'Follow' }
  };
  const esc = s => String(s == null ? '' : s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const ID11 = /^[A-Za-z0-9_-]{11}$/;

  /* Turn any pasted YouTube / Instagram link into { kind, url, id|handle }. Returns null if not supported. */
  function parse(input) {
    let s = String(input || '').trim();
    if (!s) return null;
    if (!/^https?:\/\//i.test(s)) s = 'https://' + s.replace(/^\/+/, '');
    let u; try { u = new URL(s); } catch (e) { return null; }
    const h = u.hostname.toLowerCase().replace(/^(www\.|m\.|music\.)/, '');
    const parts = u.pathname.split('/').filter(Boolean);
    const vid = id => ({ kind: 'yt_video', id, url: 'https://www.youtube.com/watch?v=' + id });
    if (h === 'youtu.be') return ID11.test(parts[0] || '') ? vid(parts[0]) : null;
    if (h === 'youtube.com') {
      const v = u.searchParams.get('v') || '';
      if (parts[0] === 'watch' && ID11.test(v)) return vid(v);
      if (['shorts', 'embed', 'live', 'v'].includes(parts[0]) && ID11.test(parts[1] || '')) return vid(parts[1]);
      if (parts[0] && parts[0][0] === '@' && parts[0].length > 1) return { kind: 'yt_channel', handle: decodeURIComponent(parts[0]), url: 'https://www.youtube.com/' + parts[0] };
      if (['channel', 'c', 'user'].includes(parts[0]) && parts[1]) return { kind: 'yt_channel', handle: decodeURIComponent(parts[1]), url: 'https://www.youtube.com/' + parts[0] + '/' + parts[1] };
      return null;
    }
    if (h === 'instagram.com') {
      if (['reel', 'reels', 'p', 'tv'].includes(parts[0]) && /^[A-Za-z0-9_-]{5,}$/.test(parts[1] || ''))
        return { kind: 'ig_reel', id: parts[1], url: 'https://www.instagram.com/' + (parts[0] === 'reels' ? 'reel' : parts[0]) + '/' + parts[1] + '/' };
      if (/^[A-Za-z0-9._]{1,30}$/.test(parts[0] || '') && !['explore', 'accounts', 'direct', 'stories', 'about', 'developer'].includes(parts[0].toLowerCase()))
        return { kind: 'ig_profile', handle: parts[0], url: 'https://www.instagram.com/' + parts[0] + '/' };
    }
    return null;
  }

  const defaultTitle = p => p.kind === 'ig_reel' ? 'Instagram reel' : p.kind === 'yt_video' ? 'YouTube video'
    : (p.kind === 'ig_profile' || /^@/.test(p.handle || '')) ? '@' + String(p.handle).replace(/^@/, '') : 'YouTube channel';

  /* Best effort title + channel name for YouTube videos (free, no key). Everything else returns {}. */
  async function lookup(p) {
    if (!p || p.kind !== 'yt_video') return {};
    try {
      const r = await fetch('https://noembed.com/embed?url=' + encodeURIComponent(p.url));
      const j = await r.json();
      return { title: j.title || '', author: j.author_name || '' };
    } catch (e) { return {}; }
  }

  /* Thumbnail: your uploaded image first, then YouTube's own thumbnail, then the channel / profile picture. */
  function thumbFor(ad) {
    const p = parse(ad.url); if (!p) return { src: '', round: false };
    if (/^https:\/\//.test(ad.thumb_url || '')) return { src: ad.thumb_url, round: false };
    if (p.kind === 'yt_video') return { src: 'https://i.ytimg.com/vi/' + p.id + '/hqdefault.jpg', round: false };
    if (p.kind === 'yt_channel' && /^@/.test(p.handle)) return { src: 'https://unavatar.io/youtube/' + encodeURIComponent(p.handle.replace(/^@/, '')) + '?fallback=false', round: true };
    if (p.kind === 'ig_profile') return { src: 'https://unavatar.io/instagram/' + encodeURIComponent(p.handle) + '?fallback=false', round: true };
    return { src: '', round: false };
  }

  const GLYPH = {
    YouTube: '<svg viewBox="0 0 24 24" width="34" height="34" fill="currentColor" aria-hidden="true"><path d="M23 7.2a3 3 0 0 0-2.1-2.1C19 4.6 12 4.6 12 4.6s-7 0-8.9.5A3 3 0 0 0 1 7.2C.5 9.1.5 12 .5 12s0 2.9.5 4.8a3 3 0 0 0 2.1 2.1c1.9.5 8.9.5 8.9.5s7 0 8.9-.5a3 3 0 0 0 2.1-2.1c.5-1.9.5-4.8.5-4.8s0-2.9-.5-4.8zM9.8 15.1V8.9l5.4 3.1-5.4 3.1z"/></svg>',
    Instagram: '<svg viewBox="0 0 24 24" width="34" height="34" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><rect x="3" y="3" width="18" height="18" rx="5"/><circle cx="12" cy="12" r="4"/><circle cx="17.3" cy="6.7" r="1" fill="currentColor" stroke="none"/></svg>'
  };

  function css() {
    if (document.getElementById('zad-css')) return;
    const s = document.createElement('style'); s.id = 'zad-css';
    s.textContent = `
.zads{display:grid;grid-template-columns:repeat(auto-fill,minmax(min(100%,230px),1fr));gap:14px;margin:18px 0}
.zad{display:flex;flex-direction:column;border:1px solid var(--line,var(--ln,rgba(255,255,255,.22)));border-radius:14px;overflow:hidden;background:var(--card,rgba(255,255,255,.07));color:inherit;text-decoration:none;transition:transform .18s,box-shadow .18s}
.zad:hover{transform:translateY(-3px);box-shadow:0 10px 26px rgba(0,0,0,.28)}
.zad-m{position:relative;aspect-ratio:16/9;display:grid;place-items:center;overflow:hidden;color:#fff;background:#222}
.zad-yt .zad-m{background:linear-gradient(135deg,#ff3b3b,#8a0f1f)}
.zad-ig .zad-m{background:linear-gradient(135deg,#feda75,#fa7e1e 28%,#d62976 58%,#962fbf 80%,#4f5bd5)}
.zad-m img{position:absolute;inset:0;width:100%;height:100%;object-fit:cover}
.zad-m.round img{position:relative;inset:auto;width:46%;height:auto;aspect-ratio:1;border-radius:50%;border:3px solid rgba(255,255,255,.9);box-shadow:0 4px 18px rgba(0,0,0,.35)}
.zad-m .zad-ph{opacity:.9}
.zad-m.round .zad-ph{display:none}
.zad-m img + .zad-ph{display:none}
.zad-b{position:absolute;left:8px;top:8px;font:700 11px/1 system-ui,sans-serif;padding:6px 8px;border-radius:6px;background:rgba(0,0,0,.62);color:#fff;letter-spacing:.02em}
.zad-p{position:absolute;right:8px;bottom:8px;width:34px;height:34px;border-radius:50%;background:rgba(0,0,0,.6);display:grid;place-items:center}
.zad-p:after{content:"";margin-left:3px;border-left:11px solid #fff;border-top:7px solid transparent;border-bottom:7px solid transparent}
.zad-t{display:grid;gap:3px;padding:12px 14px 14px}
.zad-t b{font-size:15px;line-height:1.3;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden;word-break:break-word}
.zad-t small{opacity:.72;font-size:12.5px}
.zad-t i{font-style:normal;font-weight:700;font-size:13px;margin-top:4px}
.zad-empty{border-style:dashed;justify-content:center;text-align:center;min-height:190px;padding:20px;gap:6px}
.zad-empty b{font-size:17px}.zad-empty span{opacity:.78;font-size:14px}.zad-empty i{font-style:normal;font-weight:800;margin-top:6px}
`;
    document.head.appendChild(s);
  }

  const fmt = n => n >= 1e6 ? (n / 1e6).toFixed(1).replace(/\.0$/, '') + 'M' : n >= 1e3 ? (n / 1e3).toFixed(1).replace(/\.0$/, '') + 'K' : String(n);

  /* One ad card. `ad` = { id, kind, url, title, by_name, thumb_url } */
  function cardHtml(ad, opts) {
    css();
    const p = parse(ad.url); if (!p) return '';
    const k = KINDS[p.kind], t = thumbFor(ad);
    const title = ad.title || defaultTitle(p);
    const vid = p.kind === 'yt_video' || p.kind === 'ig_reel';
    const img = t.src ? `<img class="zad-img" src="${esc(t.src)}" alt="" loading="lazy" referrerpolicy="no-referrer">` : '';
    return `<a class="zad ${k.short === 'YouTube' ? 'zad-yt' : 'zad-ig'}" href="${esc(p.url)}" target="_blank" rel="noopener sponsored nofollow"${ad.id && !(opts && opts.preview) ? ` data-ad="${esc(ad.id)}"` : ''}>
      <div class="zad-m${t.round ? ' round' : ''}">${img}<span class="zad-ph">${GLYPH[k.short]}</span><span class="zad-b">${k.short}</span>${vid ? '<span class="zad-p"></span>' : ''}</div>
      <div class="zad-t"><b>${esc(title)}</b><small>${esc(ad.by_name ? 'by ' + ad.by_name + ' · ' : '')}${Number(ad.views) > 0 ? fmt(Number(ad.views)) + (Number(ad.views) === 1 ? ' view · ' : ' views · ') : ''}${Number(ad.clicks) > 0 ? fmt(Number(ad.clicks)) + (Number(ad.clicks) === 1 ? ' tap · ' : ' taps · ') : ''}Sponsored</small><i>${k.verb} →</i></div></a>`;
  }

  const emptyCard = () => `<a class="zad zad-empty" href="/advertise"><b>Your video could be here</b><span>YouTube videos and channels, Instagram reels and profiles.</span><i>Advertise on Zoryn →</i></a>`;

  let cache = null;
  async function fetchActive() {
    if (cache && Date.now() - cache.t < 60000) return cache.d;
    if (!CFG.SUPABASE_URL) return [];
    try {
      const r = await fetch(CFG.SUPABASE_URL + '/rest/v1/ads?select=id,kind,url,title,by_name,thumb_url,views,clicks&order=sort.desc,id.desc&limit=60', { headers: { apikey: CFG.SUPABASE_ANON_KEY } });
      if (!r.ok) throw 0;
      const d = await r.json();
      cache = { t: Date.now(), d: Array.isArray(d) ? d : [] };
      return cache.d;
    } catch (e) { return []; }
  }

  /* Fill an element with live ads. Always ends with a "your video could be here" card so visitors find /advertise. */
  async function mount(el, o) {
    if (!el) return;
    css(); el.classList.add('zads');
    const max = (o && o.max) || 8;
    const ads = (await fetchActive()).slice(0, max);
    el.innerHTML = ads.map(a => cardHtml(a)).join('') + emptyCard();
    watch(el);
  }

  /* Views: counted when an ad is at least half on screen. Once per ad per visitor session. */
  /* Each browser gets a random visitor id. The database keeps one view and one tap per visitor per ad. */
  function visitor() {
    try {
      let v = localStorage.getItem('zad_vid');
      if (!v || v.length < 16) {
        v = (window.crypto && crypto.randomUUID) ? crypto.randomUUID() : Date.now().toString(36) + Math.random().toString(36).slice(2) + Math.random().toString(36).slice(2) + Math.random().toString(36).slice(2);
        localStorage.setItem('zad_vid', v);
      }
      return v;
    } catch (e) { return null; }
  }
  const seen = new Set(); let queue = [], vt = null, io = null;
  try { JSON.parse(localStorage.getItem('zad_seen') || '[]').forEach(i => seen.add(i)); } catch (e) {}
  function sendViews() {
    vt = null; const ids = queue.splice(0, 24);
    const v = visitor();
    if (!ids.length || !CFG.SUPABASE_URL || !v) return;
    try { localStorage.setItem('zad_seen', JSON.stringify([...seen])); } catch (e) {}
    fetch(CFG.SUPABASE_URL + '/rest/v1/rpc/ad_view', { method: 'POST', keepalive: true, headers: { apikey: CFG.SUPABASE_ANON_KEY, 'Content-Type': 'application/json' }, body: JSON.stringify({ p_ids: ids, p_vid: v }) }).catch(() => {});
  }
  function watch(root) {
    if (!('IntersectionObserver' in window)) return;
    io = io || new IntersectionObserver(es => es.forEach(en => {
      if (!en.isIntersecting) return;
      io.unobserve(en.target);
      const id = Number(en.target.dataset.ad);
      if (!id || seen.has(id)) return;
      seen.add(id); queue.push(id); clearTimeout(vt); vt = setTimeout(sendViews, 1200);
    }), { threshold: 0.5 });
    root.querySelectorAll('a.zad[data-ad]').forEach(a => io.observe(a));
  }
  window.addEventListener('pagehide', () => { if (queue.length) sendViews(); });

  function trackClick(e) {
    const a = e.target.closest && e.target.closest('a.zad[data-ad]'); if (!a || !CFG.SUPABASE_URL) return;
    const id = Number(a.dataset.ad), v = visitor(); if (!id || !v) return;
    fetch(CFG.SUPABASE_URL + '/rest/v1/rpc/ad_click', { method: 'POST', keepalive: true, headers: { apikey: CFG.SUPABASE_ANON_KEY, 'Content-Type': 'application/json' }, body: JSON.stringify({ p_id: id, p_vid: v }) }).catch(() => {});
  }
  document.addEventListener('click', trackClick);
  document.addEventListener('auxclick', e => { if (e.button === 1) trackClick(e); });
  /* If a thumbnail fails to load, drop it and show the coloured platform card instead. */
  document.addEventListener('error', e => {
    const i = e.target;
    if (i && i.classList && i.classList.contains('zad-img')) { const m = i.parentNode; i.remove(); if (m) m.classList.remove('round'); }
  }, true);

  window.ZorynAds = { KINDS, parse, defaultTitle, lookup, thumbFor, cardHtml, emptyCard, fetchActive, mount, css };
})();
