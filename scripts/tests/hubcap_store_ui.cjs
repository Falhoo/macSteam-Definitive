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
    const initialLibrary = p.host.children[0].querySelectorAll('button')
        .find(b => b.children[0].textContent === 'Open in Library');
    assert.ok(initialLibrary, 'the card carries the library action once built');
    assert.equal(initialLibrary.style.display, 'none',
        'Open in Library is hidden before the game has been added');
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
    const closedBeforeAdd = closed.host.children[0].querySelectorAll('button')
        .find(b => b.children[0].textContent === 'Open in Library');
    assert.equal(closedBeforeAdd.style.display, 'none',
        'a game that has not been added does not offer Open in Library');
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
    const install = p.host.children[0].querySelector('button');
    assert.ok(install, 'Install action is present beside Open in Library');
    assert.equal(library.className, `${install.className} macsteam-library-action`,
        'Open in Library uses Steam’s exact green button class plus a layout-only hook');
    assert.equal(library.style.cssText, `${install.style.cssText};margin-left:2px;overflow:visible;max-width:none;`,
        'Open in Library keeps Install’s exact inline button style with only alignment and overflow overrides');
    assert.equal(library.children[0].tag, 'span', 'the button wraps its label in the span Steam styles');
    assert.equal(library.children[0].textContent, 'Open in Library');
    assert.equal(library.children[0].style.background, undefined,
        'no inline layer overrides the green gradient Steam draws on the library label span');
    assert.equal(library.parent, install.parent, 'both actions share Steam’s purchase action container');
    assert.equal(library.listeners.mousedown({ stopPropagation() {} }), undefined,
        'the library action keeps its click from reaching the purchase container');
    const restartStyles = p.context.document.head.children.find(e => e.id === 'macsteam-restart-btn-style')?.textContent || '';
    assert.match(restartStyles, /\.macsteam-library-action\{display:inline-block;padding:1px!important;vertical-align:top!important;\}/,
        'the library button uses the same top-aligned outer box as Steam’s green action');
    assert.equal(/\.macsteam-library-action\{[^}]*display\s*:\s*inline-block\s*!important/.test(restartStyles), false,
        'the stylesheet never overrides the button’s inline display:none when it is hidden');
    assert.match(restartStyles, /\.macsteam-library-action>span\{box-sizing:border-box!important;padding:0 22px!important;\}/,
        'extra horizontal padding makes room for the longer label while keeping its height');
    assert.equal(/\.btn_green_steamui[^}]*\{[^}]*background/.test(restartStyles), false,
        'the override never erases or repaints the shared green Steam surface');
    assert.equal(/display\s*:\s*none[^}]*\.macsteam-library-action|\.macsteam-library-action[^{]*\{[^}]*display\s*:\s*none/.test(restartStyles), false,
        'the override does not hide the label span or action');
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
    const beforeRemoveRestart = p.host.children[0].querySelectorAll('button')
        .find(b => b.children[0].textContent === 'Restart Steam');
    assert.ok(beforeRemoveRestart, 'the card carries a restart action');
    assert.equal(beforeRemoveRestart.style.display, 'none',
        'the restart action is hidden before a removal');
    const removing = remove.listeners.click({ preventDefault() {}, stopImmediatePropagation() {} });
    await flush();
    assert.equal(p.requests.at(-1).action, 'remove', 'the button asks macSteam to remove the game');
    p.reply({ configured: false, ready: false }); await removing; await flush();
    assert.equal(remove.style.display, 'none', 'the remove button goes away once the game is out');
    assert.ok(p.host.children[0].children.some(c => c.textContent
        && c.textContent.startsWith('Removed from macSteam')), 'the card says the game was removed');

    assert.equal(library.style.display, 'none', 'the library button hides after removal');

    const restartSteam = p.host.children[0].querySelectorAll('button')
        .find(b => b.children[0].textContent === 'Restart Steam');
    assert.ok(restartSteam, 'the card offers Restart Steam after a removal');
    assert.notEqual(restartSteam.style.display, 'none',
        'the restart button is shown after removing the game');
    const restarting = restartSteam.listeners.click({ preventDefault() {}, stopImmediatePropagation() {} });
    assert.equal(p.requests.at(-1).action, 'restart-plain',
        'the restart button asks for a plain Steam restart');
    assert.equal(restartSteam.disabled, true, 'a second click cannot ask for another restart');
    p.reply({ restarting: true }); await restarting; await flush();
    assert.equal(restartSteam.querySelector('span').textContent, 'Restart Steam');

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
    // A Steam Family-shared game is already in the library: the card must offer no
    // Add or Remove action, even though it is not a direct store purchase.
    const family = page('https://store.steampowered.com/app/220440/');
    family.reply({ configured: false, ready: false, installed: false, steamOwned: true }); await flush();
    const familyCard = family.host.children[0];
    assert.match(text(familyCard), /Already in your Steam library/);
    assert.ok(!familyCard.querySelectorAll('button').some(b => b.querySelector('span')?.textContent === 'Add to library'));
    assert.equal(familyCard.querySelector('.btn_addtocart').style.display, 'none');
    const familyRemove = familyCard.querySelectorAll('button')
        .find(b => b.querySelector('span')?.textContent === 'Remove from Steam');
    assert.ok(familyRemove && familyRemove.style.display === 'none',
        'Remove stays hidden for a Steam Family game');

    // If the bridge still refuses an Add because Steam reports the family licence
    // (stale button), the reply turns the card into the already-owned state.
    const race = page('https://store.steampowered.com/app/220440/');
    race.reply({ configured: false, ready: false }); await flush();
    const raceButton = race.host.children[0].querySelector('button');
    const raceAdd = raceButton.listeners.click({ preventDefault() {}, stopImmediatePropagation() {} });
    race.reply({ configured: false, ready: false, steamOwned: true, error: 'This game is already in your Steam library (including Steam Family sharing). macSteam did not add a second copy.' });
    await raceAdd; await flush();
    assert.match(text(race.host.children[0]), /Already in your Steam library/);
    assert.equal(race.host.children[0].querySelector('.btn_addtocart').style.display, 'none');

    // A game macSteam itself added also gets a subscribed answer from Steam because
    // macSteam unlocks it. Configured status stays authoritative: Remove remains.
    const configuredOwned = page('https://store.steampowered.com/app/620/');
    configuredOwned.reply({ configured: true, ready: false, installed: false, steamOwned: true }); await flush();
    const configuredCard = configuredOwned.host.children[0];
    assert.match(text(configuredCard), /Added to your library with/);
    assert.ok(configuredCard.querySelectorAll('button').some(b => b.querySelector('span')?.textContent === 'Remove from Steam'));

    const foreign = page('https://example.com/app/620/');
    assert.equal(foreign.requests.length, 0);
    assert.equal(foreign.host.children[0].querySelector('.game_purchase_action'), foreign.original);
    const home = page('https://store.steampowered.com/');
    assert.equal(home.requests.length, 0);
    home.location.pathname = '/app/1234567/'; home.mutation();
    assert.equal(home.requests[0].appID, 1234567);
    home.reply({ ready: false }); await flush();
    console.log('Store UI: passed (Add → Install, installed card keeps its hub, native install URL, duplicate clicks, errors, reinjection, navigation, origin, Open in Library, Restart after remove)');
})().catch(error => { console.error(error); process.exit(1); });
