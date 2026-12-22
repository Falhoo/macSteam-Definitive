const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync('macsteam-app/Sources/MacsteamApp/Resources/hubcap-store.js', 'utf8');

class Element {
    constructor(tag) { this.tag = tag; this.children = []; this.listeners = {}; this.style = {}; this.isConnected = false; }
    append(...children) { this.children.push(...children); children.forEach(c => { c.isConnected = this.isConnected; c.parent = this; }); }
    appendChild(child) { this.append(child); return child; }
    prepend(child) { this.children.unshift(child); child.isConnected = true; child.parent = this; }
    remove() { this.isConnected = false; if (this.parent) this.parent.children.splice(this.parent.children.indexOf(this), 1); }
    setAttribute(key, value) { this[key] = value; }
    addEventListener(name, action) { this.listeners[name] = action; }
    replaceWith(child) {
        const at = this.parent.children.indexOf(this);
        this.parent.children.splice(at, 1, child);
        child.parent = this.parent; child.isConnected = this.isConnected; this.isConnected = false;
    }
    insertBefore(child, next) {
        this.children.splice(this.children.indexOf(next), 0, child);
        child.parent = this; child.isConnected = this.isConnected;
    }
    // Depth-first in document order, like the DOM: a direct child is only the
    // answer if no earlier sibling's subtree holds a match.
    querySelector(selector) {
        const matches = c => selector.startsWith('.') ? c.className?.split(' ').includes(selector.slice(1).split(':')[0]) : c.tag === selector;
        for (const child of this.children) {
            if (matches(child)) return child;
            const nested = child.querySelector(selector);
            if (nested) return nested;
        }
        return null;
    }
    querySelectorAll(tag) { const out = []; const walk = n => { if (n.tag === tag) out.push(n); (n.children || []).forEach(walk); }; walk(this); return out; }
}
function page(url = 'https://store.steampowered.com/app/620/Portal_2/') {
    const host = new Element('purchase');
    host.isConnected = true;
    const card = new Element('div'); card.className = 'game_area_purchase_game';
    const title = new Element('h2'); title.textContent = 'Buy Portal 2';
    const platforms = new Element('platforms');
    const original = new Element('div'); original.className = 'game_purchase_action';
    card.append(title, platforms, original); host.append(card);
    const requests = [];
    let mutation;
    const location = new URL(url);
    const events = {};
    const window = {
        location,
        macsteamHubcap: text => {
            const request = JSON.parse(text);
            // Builds that also carry the game-fixes card ask separately; this test is about the
            // Add/Install card, so those requests are answered with "no fixes".
            if (request.action === 'fixes') { setImmediate(() => window.__macsteamHubcap.reply(request.id, { fixes: [] })); return; }
            // The OnlineFix, LuaTools-fixes and MacGameFix cards are separate too:
            // this test is about the Add/Install card, so they are told there is
            // nothing to show there.
            if (request.action === 'onlinefix-status' || request.action === 'mgf'
                || request.action === 'fixes') {
                setImmediate(() => window.__macsteamHubcap.reply(request.id, { error: 'not checked' }));
                return;
            }
            requests.push(request);
        },
        addEventListener(name, fn) { (events[name] ||= []).push(fn); } };
    const head = new Element('head');
    const document = { documentElement: null, head, querySelector: () => host, createElement: tag => new Element(tag),
        getElementById: id => head.children.find(child => child.id === id) || null,
        createTextNode: text => { const node = new Element('#text'); node.textContent = text; return node; } };
    const context = vm.createContext({ window, document, location, setTimeout, clearTimeout,
        MutationObserver: class { constructor(callback) { mutation = callback; } observe(target) { assert.equal(target, document); } } });
    vm.runInContext(source, context);
    return { host, title, platforms, original, requests, window, events, location, context, mutation: () => mutation?.(),
        reply: result => { const request = requests.shift(); assert.ok(request); window.__macsteamHubcap.reply(request.id, result); } };
}
const flush = () => new Promise(resolve => setImmediate(resolve));
(async () => {
    const p = page();
    assert.equal(p.requests[0].action, 'status');
    assert.equal(p.requests[0].appID, 620);
    p.reply({ configured: false, ready: false });
    await flush();
    let button = p.host.children[0].querySelector('button');
    assert.equal(button.querySelector('span').textContent, 'Add to library');
    assert.equal(p.host.children.length, 2, 'macSteam card is added above the untouched Steam purchase card');
    assert.equal(p.host.children[1].children[0], p.title, 'original game title retained');
    assert.equal(p.host.children[1].children[1], p.platforms, 'original platform icons retained');
    let stopped = false;
    const adding = button.listeners.click({ preventDefault() {}, stopImmediatePropagation() { stopped = true; } });
    assert.ok(stopped, 'purchase click must not reach Steam purchase handlers');
    assert.equal(p.requests[0].action, 'add');
    assert.equal(button.disabled, true);
    await button.listeners.click({ preventDefault() {}, stopImmediatePropagation() {} });
    assert.equal(p.requests.length, 1, 'double clicks cannot duplicate downloads');
    p.reply({ ready: true });
    await adding;
    assert.equal(button.querySelector('span').textContent, 'Install');
    assert.equal(p.location.href, 'https://store.steampowered.com/app/620/Portal_2/', 'adding must keep the current Store document');
    const installing = button.listeners.click({ preventDefault() {}, stopImmediatePropagation() {} });
    assert.equal(p.requests[0].action, 'status', 'Install checks the folder before Steam downloads it again');
    p.reply({ ready: true, installed: false });
    await installing;
    assert.equal(p.location.href, 'steam://install/620');

    // With Steam closed the add succeeds as a config write: status reports
    // configured but not ready until the client starts. The card must not ask
    // for an Install click; it shows the added state and Open in Library.
    const closed = page('https://store.steampowered.com/app/621/');
    closed.reply({ configured: false, ready: false }); await flush();
    button = closed.host.children[0].querySelector('button');
    const closedAdd = button.listeners.click({ preventDefault() {}, stopImmediatePropagation() {} });
    closed.reply({ configured: true, ready: false }); await closedAdd; await flush();
    assert.equal(button.style.display, 'none', 'configured-only game hides Add/Install');
    const closedLibrary = closed.host.children[0].querySelectorAll('button')
        .find(b => b.children[0].textContent === 'Open in Library');
    assert.ok(closedLibrary, 'configured-only game offers Open in Library');
    assert.notEqual(closedLibrary.style.display, 'none');
    assert.ok(closed.host.children[0].children.some(c => c.textContent
        && c.textContent.startsWith('Added to your library')), 'configured-only add shows the added prompt');

    // An added game offers to open its library page, next to Install: the card
    // asks macSteam for it and leaves the page to Steam.
    const library = p.host.children[0].querySelectorAll('button')
        .find(b => b.children[0].textContent === 'Open in Library');
    assert.ok(library, 'added games offer “Open in Library”');
    assert.notEqual(library.style.display, 'none', 'the library button is shown once added');
    assert.equal(library.className, 'btn_green_steamui btn_medium',
        'Open in Library uses the same medium green action style as Install');
    assert.equal(library.parent, p.host.children[0].querySelector('button').parent,
        'Open in Library shares Install’s inline purchase action strip');
    assert.equal(library.style.marginLeft, undefined,
        'the inline strip controls the spacing instead of an override');
    const restartStyles = p.context.document.head.children.find(e => e.id === 'macsteam-restart-btn-style')?.textContent || '';
    assert.match(restartStyles, /\.game_purchase_action\{display:flex!important;justify-content:flex-end!important;\}/,
        'the compact action row is anchored to the right edge of the purchase area');
    assert.match(restartStyles, /\.game_purchase_action>\.game_purchase_action_bg\{[^}]*margin-left:auto!important;margin-right:0!important;padding:5px!important;border:0!important;border-radius:6px!important;background:#000!important;box-shadow:none!important;\}/,
        'the price box is a compact rounded black frame inset five pixels around the buttons');
    assert.match(restartStyles, /\.game_purchase_action>\.game_purchase_action_bg>\.btn_addtocart\{[^}]*display:flex!important;align-items:stretch!important;flex-wrap:nowrap!important;[^}]*padding:0!important;margin:0!important;gap:5px!important;background:none!important;\}/,
        'the inset buttons have a matching five-pixel gap and no extra padding around them');
    const actionCSS = restartStyles.match(/\.btn_addtocart>button\{[^}]+\}/)?.[0] || '';
    assert.match(actionCSS, /appearance:none!important;.*height:62px!important;min-height:62px!important;.*padding:0 14px!important;.*border:0!important;border-radius:2px!important;/,
        'each action shares the reference tall panel size and small corner radius');
    assert.match(actionCSS, /font-size:14px!important;font-weight:400!important;.*text-shadow:0 1px 1px rgba\(0,0,0,\.5\)!important;/,
        'the label uses a regular 14px size with a slight dark shadow');
    assert.match(restartStyles, /button\.btn_green_steamui\{background:linear-gradient\(60deg,#1c8a00 0%,#75b022 85%\)!important;background-color:#75b022!important;color:#fff!important;\}/,
        'green button panels are painted on the actual button in the reference shade');
    assert.match(restartStyles, /button\.btn_green_steamui:hover\{background:linear-gradient\(60deg,#219100 0%,#83c52a 85%\)!important;background-color:#83c52a!important;color:#fff!important;\}/,
        'green buttons retain a visible hover surface');
    assert.match(restartStyles, /button\.btn_green_steamui>span\{position:static!important;display:block!important;width:auto!important;height:auto!important;.*padding:0!important;.*color:inherit!important;background:transparent!important;.*border:0!important;box-shadow:none!important;.*text-shadow:inherit!important;/,
        'the inner label wrapper adds no visible box and inherits the button text shadow');
    assert.match(restartStyles, /button\.btn_green_steamui:hover>span\{background:transparent!important;\}/,
        'hovering does not reintroduce a second inner label box');
    assert.equal(/width:100%/.test(restartStyles), false, 'neither button wrapper nor button spans the card');
    const openingLibrary = library.listeners.click({ preventDefault() {}, stopImmediatePropagation() {} });
    assert.equal(p.requests.at(-1).action, 'open-library', 'the button asks Steam to open the library page');
    assert.equal(library.disabled, true, 'a second click cannot ask to open it twice');
    p.reply({ opened: true }); await openingLibrary; await flush();
    assert.equal(library.querySelector('span').textContent, 'Open in Library');
    assert.equal(p.location.href, 'steam://install/620', 'opening the library does not navigate the page itself');

    // A game macSteam put in the library can be taken back out from the card.
    const remove = p.host.children[0].querySelectorAll('button')
        .find(b => b.children[0].textContent === 'Remove from Steam');
    assert.ok(remove, 'the card offers “Remove from Steam”');
    assert.notEqual(remove.style.display, 'none', 'the remove button is shown for a game macSteam added');
    const removing = remove.listeners.click({ preventDefault() {}, stopImmediatePropagation() {} });
    await flush();
    assert.equal(p.requests.at(-1).action, 'remove', 'the button asks macSteam to remove the game');
    p.reply({ configured: false, ready: false }); await removing; await flush();
    assert.equal(remove.style.display, 'none', 'the remove button goes away once the game is out');
    assert.ok(p.host.children[0].children.some(c => c.textContent
        && c.textContent.startsWith('Removed from macSteam')), 'the card says the game was removed');

    assert.equal(library.style.display, 'none', 'the library button hides after removal');

    // A game that was already in the library when the page opened gets the same
    // Open in Library button as one added on this page.
    const already = page();
    already.reply({ configured: true, ready: true });
    await flush();
    const alreadyLibrary = already.host.children[0].querySelectorAll('button')
        .find(b => b.children[0].textContent === 'Open in Library');
    assert.ok(alreadyLibrary, 'the card offers Open in Library for an added game');
    assert.equal(alreadyLibrary.style.display, '', 'an already-added game can open its library page');

    const failed = page();
    failed.reply({ ready: false }); await flush();
    button = failed.host.children[0].querySelector('button');
    const operation = button.listeners.click({ preventDefault() {}, stopImmediatePropagation() {} });
    failed.reply({ error: 'Download failed' }); await operation;
    assert.equal(button.querySelector('span').textContent, 'Add to library');
    assert.equal(button.disabled, false);
    assert.equal(failed.host.children[0].children.find(c => c.role === 'status').textContent, 'Download failed');
    vm.runInContext(source, failed.context);
    assert.equal(failed.host.children.length, 2, 'reinjection must not duplicate controls');
    failed.location.pathname = '/app/400/Portal/';
    failed.mutation();
    assert.equal(failed.requests[0].appID, 400, 'same-document navigation updates the AppID');
    failed.reply({ ready: true }); await flush();
    assert.equal(failed.host.children[0].querySelector('button').querySelector('span').textContent, 'Install');
    // An already-installed game keeps its card (it is the game's hub), but says it is
    // already in the library and hides the install button.
    const text = el => (el.textContent ?? '') + (el.children || []).map(text).join('');
    const owned = page();
    owned.reply({ configured: true, ready: true, installed: true }); await flush();
    const ownedCard = owned.host.children[0];
    assert.match(text(ownedCard), /In your library, added with/, 'installed game says where it is');
    assert.ok(!ownedCard.querySelectorAll('button').some(b => b.querySelector('span')?.textContent === 'Install'));
    assert.equal(ownedCard.querySelector('.btn_addtocart').style.display, 'none',
        'installed game hides the install button');
    assert.ok(ownedCard.querySelectorAll('button').some(b => b.children[0]?.textContent === 'Open in Library'),
        'installed game offers Open in Library');
    assert.ok(!/Ready to install/.test(text(ownedCard)), 'no visible "Ready to install" text');
    owned.events.focus.forEach(fn => fn());
    assert.equal(owned.requests[0].action, 'status', 'focus re-checks the install state');
    owned.reply({ configured: true, ready: true, installed: false }); await flush();
    assert.equal(ownedCard.querySelector('.btn_addtocart').style.display, '', 'uninstalling brings the button back');
    assert.ok(ownedCard.querySelectorAll('button').some(b => b.querySelector('span')?.textContent === 'Install'));
    owned.events.focus.forEach(fn => fn());
    owned.reply({ configured: true, ready: true, installed: true }); await flush();
    assert.equal(ownedCard.querySelector('.btn_addtocart').style.display, 'none', 'installing hides the button again');
    const foreign = page('https://example.com/app/620/');
    assert.equal(foreign.requests.length, 0);
    assert.equal(foreign.host.children[0].querySelector('.game_purchase_action'), foreign.original);
    const home = page('https://store.steampowered.com/');
    assert.equal(home.requests.length, 0);
    home.location.pathname = '/app/1234567/'; home.mutation();
    assert.equal(home.requests[0].appID, 1234567);
    home.reply({ ready: false }); await flush();
    console.log('Store UI: passed (Add → Install, installed card keeps its hub, native install URL, duplicate clicks, errors, reinjection, navigation, origin, Open in Library)');
})().catch(error => { console.error(error); process.exit(1); });
