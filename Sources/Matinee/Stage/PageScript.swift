import MatineeCore

/// Reads a web page. It runs in a world of its own next to the page: the page cannot see it or change what it says.
enum PageScript {
    /// The words for secret fields are the same ones the safety rules use.
    static let source = raw.replacingOccurrences(of: "%SECRET%", with: JSONValue.string(ElementFacts.secretWords).serialized())

    private static let raw = #"""
    (() => {
      const M = window.__matinee ??= { n: 0, refs: new Map(), ids: new WeakMap() };
      const clean = s => (s || '').replace(/\s+/g, ' ').trim();
      const ref = e => { let r = M.ids.get(e); if (!r) { r = 'e' + (++M.n); M.ids.set(e, r) } M.refs.set(r, new WeakRef(e)); return r };
      const get = r => { const e = M.refs.get(r)?.deref(); return e && e.isConnected ? e : null };
      const shown = e => { const s = getComputedStyle(e); if (s.visibility !== 'visible' || s.display === 'none' || +s.opacity < .05) return false; const b = e.getBoundingClientRect(); return b.width > 5 && b.height > 5 };
      const name = e => {
        const by = e.getAttribute('aria-labelledby'); let n = clean(e.getAttribute('aria-label')) || (by ? clean(by.split(/\s+/).map(i => document.getElementById(i)?.innerText || '').join(' ')) : '');
        if (!n && 'labels' in e && e.labels?.length) n = clean(e.labels[0].innerText);
        if (!n && /^(INPUT|TEXTAREA|SELECT)$/.test(e.tagName)) n = clean(e.placeholder || e.title || (/submit|button|reset/.test(e.type) ? e.value : '') || e.name);
        if (!n) n = clean(e.innerText) || clean(e.title) || clean(e.querySelector('img[alt]')?.alt) || clean(e.querySelector('svg title')?.textContent);
        return n.slice(0, 90)
      };
      const role = e => e.getAttribute('role') || ({ A: 'link', BUTTON: 'button', SELECT: 'menu', TEXTAREA: 'field', SUMMARY: 'button', CANVAS: 'drawing area', VIDEO: 'video' })[e.tagName] || (e.tagName === 'INPUT' ? (/checkbox|radio|range/.test(e.type) ? e.type : /submit|button|reset|image/.test(e.type) ? 'button' : 'field') : e.isContentEditable ? 'field' : 'button');
      const round = (e, b) => { const r = parseFloat(getComputedStyle(e).borderTopLeftRadius) || 0; return Math.min(Math.max(r, 6), Math.min(b.width, b.height) / 2) };
      const box = e => { const b = e.getBoundingClientRect(); return { x: b.x, y: b.y, w: b.width, h: b.height, r: round(e, b) } };
      const SECRET = new RegExp(%SECRET%, 'i');
      const deep = (x, y) => { let t = document.elementFromPoint(x, y); while (t?.shadowRoot) { const i = t.shadowRoot.elementFromPoint(x, y); if (!i || i === t) break; t = i } return t };
      const KNOWN = /^(en|de|fr|es|pt|it|nl|ms|id|zh|ja|ko|ru|ar)\b/i;
      const hint = e => /^(INPUT|TEXTAREA|SELECT)$/.test(e.tagName) || e.isContentEditable ? [e.name, e.id, e.placeholder, e.getAttribute('aria-label'), e.labels?.[0]?.innerText].filter(x => typeof x === 'string').join(' ').slice(0, 300) : '';
      const secretive = e => e.type === 'password' || /password|one-time-code|^cc-/.test(e.autocomplete || '') || (/^(INPUT|TEXTAREA)$/.test(e.tagName) && !/^(button|submit|reset|image|checkbox|radio|file|range|color)$/.test(e.type) && SECRET.test(hint(e)));
      /* Chats have no form: the buttons right beside the field say what Enter does. */
      const beside = e => { if (e.closest('form')) return ''; for (let x = e.parentElement, i = 0; x && x !== document.body && i < 6; x = x.parentElement, i++) { const b = [...x.querySelectorAll('button,[role=button]')]; if (b.length) return b.slice(0, 12).map(name).join(' | ').slice(0, 400) } return '' };
      const facts = e => {
        const f = e.closest('form'), q = f && [...f.elements], send = f?.querySelector('[type=submit],button:not([type])'), t = (e.getAttribute('type') || '').toLowerCase();
        return { role: e.getAttribute('role') || '', name: name(e), tag: e.tagName.toLowerCase(), type: t, autocomplete: e.getAttribute('autocomplete') || '', href: e.closest('a')?.href || '',
          formSubmitName: send ? name(send) : '', formHasPassword: !!q?.some(x => x.type === 'password'), formHasPayment: !!q?.some(x => /^cc-/.test(x.autocomplete || '') || (x.type !== 'password' && /card|cvc|cvv|kart|carte|iban/i.test(hint(x)) && secretive(x))),
          formIsSearch: !!f && (f.getAttribute('role') === 'search' || /(^|[^a-z])search(form|box|bar|input|[^a-z]|$)/i.test((f.getAttribute('action') || '') + ' ' + f.className + ' ' + (f.id || '')) || q.some(x => x.type === 'search')),
          submitsForm: !!f && (e === send || (e.tagName === 'BUTTON' && (!t || t === 'submit')) || (e.tagName === 'INPUT' && /submit|image/.test(t))), editable: e.isContentEditable, hint: hint(e), beside: /^(INPUT|TEXTAREA)$/.test(e.tagName) || e.isContentEditable ? beside(e) : '', foreign: !!document.documentElement.lang && !KNOWN.test(document.documentElement.lang) }
      };
      const covered = e => {
        const b = e.getBoundingClientRect(), under = (x, y) => { if (x < 0 || y < 0 || x > innerWidth || y > innerHeight) return false; const t = deep(x, y); return !!t && t !== e && !e.contains(t) && !t.contains(e) && !(t.closest('label')?.control === e) };
        if (!under(b.x + b.width / 2, b.y + b.height / 2)) return false;
        /* Words may lie on the middle of an empty canvas. It is still a place to draw. */
        return e.tagName !== 'CANVAS' || ![[.3, .35], [.7, .35], [.3, .7], [.7, .7], [.5, .8]].some(([x, y]) => deep(b.x + b.width * x, b.y + b.height * y) === e);
      };
      const SEL = 'a[href],button,input:not([type=hidden]),textarea,select,summary,canvas,[role=button],[role=link],[role=tab],[role=menuitem],[role=switch],[role=checkbox],[role=radio],[role=option],[role=textbox],[role=combobox],[role=slider],[contenteditable=""],[contenteditable=true]';
      const all = (root, sel, out = []) => { for (const e of root.querySelectorAll(sel)) out.push(e); for (const e of root.querySelectorAll('*')) if (e.shadowRoot && out.length < 3000) all(e.shadowRoot, sel, out); return out };
      M.look = () => {
        const things = [], seen = new Set();
        for (const e of all(document, SEL)) {
          if (things.length > 400) break; if (!shown(e) || e.disabled || covered(e)) continue;
          const n = name(e), b = box(e), k = n + '|' + Math.round(b.x / 4) + '|' + Math.round(b.y / 4); if ((!n && e.tagName !== 'CANVAS') || seen.has(k)) continue; seen.add(k);
          if (e.tagName === 'CANVAS' && (b.w < 300 || b.h < 200)) continue;
          const secret = secretive(e);
          things.push({ ref: ref(e), role: role(e), name: n, value: secret ? '' : clean(e.tagName === 'SELECT' ? e.selectedOptions[0]?.text : /checkbox|radio/.test(e.type || '') ? (e.checked ? 'on' : 'off') : e.value || e.getAttribute('aria-pressed') || e.getAttribute('aria-selected') || '').slice(0, 60), box: b, facts: facts(e) })
        }
        const heads = [...document.querySelectorAll('h1,h2,h3')].filter(shown).slice(0, 40).map(e => ({ ref: ref(e), role: e.tagName.toLowerCase(), name: clean(e.innerText).slice(0, 120), box: box(e) })).filter(h => h.name);
        const meta = n => clean(document.querySelector(`meta[name="${n}"],meta[property="${n}"]`)?.content), d = document.scrollingElement || document.documentElement;
        return { title: clean(document.title), address: location.href, site: meta('og:site_name') || meta('application-name'), about: (meta('description') || meta('og:description')).slice(0, 400), words: clean((document.body?.innerText || '').slice(0, 12000)).slice(0, 5000), things, heads, top: d.scrollTop, height: d.scrollHeight,
          frames: [...document.querySelectorAll('iframe')].filter(f => { const b = f.getBoundingClientRect(); return b.width > 60 && b.height > 40 && shown(f) }).map(f => f.src), widget: !!document.querySelector('.g-recaptcha,.h-captcha,.cf-turnstile') }
      };
      /* What a press at this place would really hit, and whether that is the thing meant. */
      M.at = (x, y, r) => {
        const t = deep(x, y); if (!t) return null;
        const e = r && get(r), up = (n, sel) => { for (let i = n; i; i = i.parentElement || i.getRootNode().host || null) if (i.matches?.(sel)) return i; return null };
        const holds = (a, b) => { for (let i = b; i; i = i.parentNode || i.host || null) if (i === a) return true; return false };
        const use = up(t, SEL + ',label,iframe,frame,object,embed,[onclick]') || t, f = facts(use);
        if (!f.name || use === t && !use.matches(SEL)) f.name = clean(t.innerText).length < 60 ? clean(t.innerText) || clean(t.getAttribute('aria-label')) || f.name : '';
        return { facts: f, same: !e || t === e || holds(e, t) || holds(t, e) || (up(t, 'label')?.control === e) }
      };
      M.find = r => { const e = get(r); if (!e || !shown(e)) return null; return { ref: r, role: role(e), name: name(e), box: box(e), facts: facts(e) } };
      /* What takes the wheel over this thing, and how far to turn it. */
      // How far the page has to roll to show a thing well. 0 when it cannot: bars that stay in place, or a page that has no more to give. Rolling there anyway would move something else, like a drawing.
      M.way = r => {
        const e = get(r); if (!e) return null;
        const b = e.getBoundingClientRect(), H = innerHeight; if (b.top > 70 && b.bottom < H - 40) return 0;
        const dy = b.height > H * .6 ? b.top - 90 : b.top + b.height / 2 - H * .46, root = document.scrollingElement || document.documentElement;
        const can = x => { const left = dy < 0 ? x.scrollTop : x.scrollHeight - x.clientHeight - x.scrollTop; return left > 2 ? Math.sign(dy) * Math.min(Math.abs(dy), left) : 0 };
        for (let x = e; x && x !== document.body && x !== root; x = x.parentElement || (x.getRootNode().host || null)) {
          const c = getComputedStyle(x); if (c.position === 'fixed') return 0;
          if (x !== e && /auto|scroll/.test(c.overflowY) && x.scrollHeight > x.clientHeight + 4) { const n = can(x); if (n) return n }
          if (c.position === 'sticky' && b.top >= 0 && b.bottom <= H) return 0;
        }
        return can(root);
      };
      M.jump = r => { get(r)?.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' }) };
      M.empty = () => { const e = document.activeElement; if (!e) return; if (e.select && e.value) { e.select(); return true } if (e.isContentEditable && e.innerText.trim()) { getSelection().selectAllChildren(e); return true } return false };
      M.holds = () => { let e = document.activeElement; while (e?.shadowRoot?.activeElement) e = e.shadowRoot.activeElement; if (!e || e === document.body) return null; return facts(e) };
      /* The colours a site is known by: large coloured buttons first, then its theme colour. */
      M.colours = () => {
        const score = new Map(), add = (c, n) => { const m = /rgba?\((\d+), (\d+), (\d+)(?:, ([\d.]+))?/.exec(c); if (!m || (m[4] !== undefined && +m[4] < .5)) return; const [r, g, b] = [+m[1], +m[2], +m[3]], hi = Math.max(r, g, b), lo = Math.min(r, g, b); if (hi < 50 || (hi - lo) / hi < .28) return; const k = `rgb(${r}, ${g}, ${b})`; score.set(k, (score.get(k) || 0) + n) };
        for (const e of [...document.querySelectorAll('a,button,[role=button]')].slice(0, 300)) { if (!shown(e)) continue; const b = e.getBoundingClientRect(); add(getComputedStyle(e).backgroundColor, Math.min(4000, b.width * b.height) / 1000 + 1) }
        for (const e of [...document.querySelectorAll('header svg,nav svg,header a,h1 span,h1 em')].slice(0, 80)) { const s = getComputedStyle(e); add(s.fill, .8); add(s.color, .5) }
        const t = document.querySelector('meta[name=theme-color]')?.content; if (t) { const d = document.createElement('i'); d.style.color = t; document.body.append(d); add(getComputedStyle(d).color, 6); d.remove() }
        return [...score].sort((a, b) => b[1] - a[1]).slice(0, 6).map(x => x[0])
      };
      M.icons = () => [...document.querySelectorAll('link[rel~=apple-touch-icon],link[rel=apple-touch-icon-precomposed],link[rel~=icon],link[rel="mask-icon"]')].filter(l => l.rel !== 'mask-icon').map(l => ({ href: l.href, size: l.rel.includes('apple') ? 180 : /svg/.test(l.type + l.href) ? 170 : parseInt(l.sizes?.value) || 16 })).sort((a, b) => b.size - a.size).slice(0, 5).map(l => l.href);
      /* Cookie questions: the most private answer, or out of sight. Chat bubbles are only hidden. */
      M.tidy = () => {
        let did = 0; const no = /^(reject|decline|deny|refuse|only necessary|necessary only|essential only|reject all|decline all|only essential|use necessary cookies only|reject optional|continue without accepting|no,? thanks|dismiss|close|×|✕)/i;
        for (const e of all(document, 'div,section,aside,dialog,form')) {
          const s = getComputedStyle(e); if (s.position !== 'fixed' && s.position !== 'sticky' && e.tagName !== 'DIALOG') continue; if (!shown(e)) continue; const t = clean(e.innerText).slice(0, 900); if (!/cookie|consent|gdpr|privacy choices/i.test(t) || t.length > 850) continue;
          const b = [...e.querySelectorAll('button,a,[role=button]')].find(x => no.test(clean(x.innerText || x.getAttribute('aria-label')))); if (b) { b.click(); did++ } else { e.style.setProperty('display', 'none', 'important'); did++ }
        }
        for (const e of document.querySelectorAll('iframe[title*=chat i],iframe[id*=intercom],#intercom-container,.intercom-lightweight-app,#hubspot-messages-iframe-container,#crisp-chatbox,.drift-frame-controller')) e.style.setProperty('display', 'none', 'important');
        document.documentElement.style.scrollbarWidth = 'none';
        return did
      };
      /* Private things stay off the film: signed-in names and mail addresses are blurred. */
      M.hide = () => {
        const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT); let n, k = 0; const at = [];
        while ((n = w.nextNode()) && k < 20000) { k++; if (/[\w.+-]{2,}@[\w-]+\.\w{2,}/.test(n.data) && !n.parentElement.closest('a[href^="mailto:"],input,textarea,script,style')) at.push(n.parentElement) }
        for (const e of at) if (clean(e.innerText).length < 200) e.style.filter = 'blur(6px)';
        return at.length
      };
      return true
    })()
    """#
}
