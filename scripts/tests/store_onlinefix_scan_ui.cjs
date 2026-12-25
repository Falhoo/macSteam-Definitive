const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync('macsteam-app/Sources/MacsteamApp/Resources/hubcap-store.js', 'utf8');
class Element {
    constructor(tag) {
        this.tag = tag; this.children = []; this.listeners = {}; this.style = {};
        this.isConnected = false; this.attributes = {};
    }
    append(...kids) {
        this.children.push(...kids);
        kids.forEach(kid => { kid.parent = this; kid.isConnected = this.isConnected; });
    }
    appendChild(kid) { this.append(kid); return kid; }
    after(kid) {
        const at = this.parent.children.indexOf(this);
        this.parent.children.splice(at + 1, 0, kid);
        kid.parent = this.parent; kid.isConnected = this.isConnected;
    }
    prepend(kid) {
        this.children.unshift(kid); kid.parent = this; kid.isConnected = this.isConnected;
    }
    remove() {
        this.isConnected = false;
        if (this.parent) this.parent.children.splice(this.parent.children.indexOf(this), 1);
    }
    setAttribute(key, value) { this.attributes[key] = value; }
    getAttribute(key) { return this.attributes[key]; }
    addEventListener(name, fn) {
        this.listeners[name] = ev => fn(ev || {
            preventDefault() {}, stopPropagation() {}, stopImmediatePropagation() {},
        });
    }
    querySelector(selector) {
        const match = node => selector.startsWith('.')
            ? node.className?.split(' ').includes(selector.slice(1).split(':')[0]) : node.tag === selector;
        for (const child of this.children) {
            if (match(child)) return child;
            const found = child.querySelector(selector);
            if (found) return found;
        }
        return null;
    }
    querySelectorAll(tag) {
        const result = [];
        const walk = node => {
            if (node.tag === tag) result.push(node);
            (node.children || []).forEach(walk);
        };
        walk(this);
        return result;
    }
}
const flush = () => new Promise(resolve => setImmediate(resolve));
const text = node => (node.textContent || '') + (node.children || []).map(text).join('');

function page(name = 'Portal 2', status = { inList: true, fixInstalled: false, gameInstalled: true }) {
    const host = new Element('purchase'); host.isConnected = true;
    const head = new Element('head'); head.isConnected = true;
    const title = new Element('div'); title.className = 'game_area_purchase_game';
    host.append(title);
    const sent = [], events = {};
    let mutation;
    const heading = { textContent: name };
    const document = {
        title: `${name} on Steam`, head,
        querySelector: selector => selector.startsWith('.apphub_AppName') ? heading
            : selector.startsWith('#game_area_purchase') || selector.includes('.game_area_purchase_game:not(')
                ? host : null,
        createElement: tag => new Element(tag),
        getElementById: id => document.head.children.find(c => c.id === id) || null,
        createTextNode: value => { const n = new Element('#text'); n.textContent = value; return n; },
    };
    const window = {
        macsteamHubcap: raw => sent.push(JSON.parse(raw)),
        addEventListener: (kind, fn) => (events[kind] ||= []).push(fn),
    };
    const context = vm.createContext({
        window, document, location: new URL('https://store.steampowered.com/app/620/Portal_2/'),
        setTimeout, clearTimeout, setInterval: () => 0,
        MutationObserver: class { constructor(fn) { mutation = fn; } observe() {} },
    });
    vm.runInContext(source, context);
    const requests = action => sent.filter(r => r.action === action);
    const answer = async (action, reply) => {
        const req = requests(action).at(-1);
        assert.ok(req, `expected a ${action} request, got ${sent.map(r => r.action)}`);
        const index = sent.indexOf(req);
        sent.splice(index, 1);
        window.__macsteamHubcap.reply(req.id, reply); await flush(); await flush();
    };
    const card = () => host.children.find(c => c.id === 'macsteam-onlinefix');
    const verdict = () => card().querySelectorAll('div').find(c => c.getAttribute('role') === 'status'
        && c.getAttribute('aria-live') === 'polite');
    const update = () => mutation?.();
    return { host, title, heading, sent, events, requests, answer, card, verdict, update, window, context };
}

(async () => {
    for (const name of ['Portal 2', 'No Fix Title']) {
        const p = page(name);
        await p.answer('onlinefix-status', { inList: true, fixInstalled: true, gameInstalled: false,
            nativeMacBuild: true });
        assert.equal(p.requests('onlinefix-probe').length, 1,
            'Store load starts exactly one online-fix.me lookup');
        assert.equal(p.requests('onlinefix-probe')[0].name, name,
            'the lookup uses the title from the Store page');
        const initial = text(p.card());
        assert.match(initial, /native macOS build/,
            'the card renders, but does not hide the online-fix.me result in a native or incomplete state');
        assert.doesNotMatch(initial, /converts|converted|dylib/i,
            'the native card no longer promises a DLL-to-dylib converter');
        const node = p.verdict();
        assert.match(text(node), /Checking online-fix\.me/,
            'the scan shows that it is checking while the request is pending');
        if (name === 'Portal 2') {
            const beforeMutation = p.requests('onlinefix-status').length;
            p.update();
            assert.equal(p.requests('onlinefix-status').length, beforeMutation,
                'a DOM mutation on the same app does not refetch the OnlineFix card');
            await p.answer('onlinefix-probe', { state: 'available', available: true, gdk: false,
                folder: 'Portal 2', message: '' });
            assert.equal(p.verdict(), node, 'the answer updates in place without replacing the card');
            assert.match(text(p.verdict()), /OnlineFix is available on online-fix\.me/);
            assert.doesNotMatch(text(p.verdict()), /No OnlineFix/);
            assert.equal(p.requests('onlinefix-status').length, 1,
                'an available probe refreshes status once, not in a loop');
            await p.answer('onlinefix-status', { inList: true, fixInstalled: true, gameInstalled: false,
                nativeMacBuild: true });
            assert.equal(p.requests('onlinefix-status').length, 0,
                'rendering a cached available verdict does not ask for status again');
        } else {
            await p.answer('onlinefix-probe', { state: 'unavailable', available: false, gdk: false,
                folder: '', message: 'No OnlineFix archive was found on online-fix.me for this game.' });
            assert.match(text(p.verdict()), /No OnlineFix archive was found/,
                'an absent archive is announced even when the fix and the native build are installed');
            assert.doesNotMatch(text(p.verdict()), /available on online-fix/);
        }
    }

    const gdkPeak = page('PEAK', { inList: false, fixInstalled: false, gameInstalled: true });
    await gdkPeak.answer('onlinefix-status', { inList: false, fixInstalled: false, gameInstalled: true,
        gdkRestricted: false });
    await gdkPeak.answer('onlinefix-probe', { state: 'gdk_only', available: false, gdk: true,
        folder: 'PEAK', message: '' });
    assert.match(text(gdkPeak.verdict()), /OnlineFix is available on online-fix\.me for this game\./,
        'a GDK package for a game that signs in through Steam/Photon (PEAK) is just an available fix');
    assert.doesNotMatch(text(gdkPeak.card()), /this game will launch but u cant sign in due to microsoft sign in stuff/,
        'PEAK does not show the Microsoft sign-in notice just because its fix is a GDK package');
    const peakInstall = gdkPeak.card().querySelectorAll('button')
        .find(button => text(button).includes('Install'));
    assert.ok(peakInstall, 'PEAK still has an Install button');
    assert.equal(peakInstall.disabled, false,
        'PEAK can be installed without ticking Show me anyway');

    const gdkSignIn = page('Minecraft Dungeons', { inList: false, fixInstalled: false,
        gameInstalled: true, gdkRestricted: true });
    await gdkSignIn.answer('onlinefix-status', { inList: false, fixInstalled: false,
        gameInstalled: true, gdkRestricted: true });
    await gdkSignIn.answer('onlinefix-probe', { state: 'gdk_only', available: false, gdk: true,
        folder: 'Minecraft Dungeons', message: '' });
    assert.match(text(gdkSignIn.verdict()), /this game will launch but u cant sign in due to microsoft sign in stuff/,
        'a game that requires Microsoft sign-in shows the Xbox Live sign-in notice');
    assert.match(text(gdkSignIn.card()), /this game will launch but u cant sign in due to microsoft sign in stuff/,
        'the OnlineFix card for a Microsoft sign-in game shows the notice');
    assert.doesNotMatch(text(gdkSignIn.card()), /Show me anyway|aint gonna connect|only has a GDK package/,
        'the sign-in card keeps the old warning and Show me anyway tick removed');
    const signInInstall = gdkSignIn.card().querySelectorAll('button')
        .find(button => text(button).includes('Install'));
    assert.ok(signInInstall, 'a Microsoft sign-in game has an Install button');
    assert.equal(signInInstall.disabled, false,
        'a Microsoft sign-in game can be installed without ticking Show me anyway');

    const error = page('Connection Interrupted');
    await error.answer('onlinefix-status', { inList: true, fixInstalled: false, gameInstalled: true });
    await error.answer('onlinefix-probe', { error: 'offline' });
    assert.match(text(error.verdict()), /the game doesnt have a fix on onlinefix\.me/);
    assert.doesNotMatch(text(error.card()), /No OnlineFix archive was found/,
        'a failed check is never presented as proof that the game has no fix');
    const retry = error.verdict().querySelector('button');
    retry.listeners.click();
    await flush();
    assert.equal(error.requests('onlinefix-probe').length, 1,
        'Try again starts another lookup');
    await error.answer('onlinefix-probe', { state: 'unavailable', available: false, gdk: false,
        folder: '', message: 'No OnlineFix archive was found on online-fix.me for this game.' });
    assert.match(text(error.verdict()), /No OnlineFix archive was found/);
    assert.equal(error.verdict().querySelector('button'), null,
        'the Try again control is removed after a definite answer');

    const titleless = page('', { inList: false, fixInstalled: false, gameInstalled: false });
    await titleless.answer('onlinefix-status', { inList: false, fixInstalled: false, gameInstalled: false });
    assert.equal(titleless.requests('onlinefix-probe')[0]?.name, 'App 620',
        'a Store page without a heading still looks up an identifiable game');
    assert.equal(titleless.verdict().hidden, false,
        'the fallback lookup result is visible rather than leaving an empty line');
    await titleless.answer('onlinefix-probe', { state: 'unavailable', available: false, gdk: false,
        folder: '', message: 'No OnlineFix archive was found on online-fix.me for this game.' });
    assert.match(text(titleless.verdict()), /No OnlineFix archive was found/);

    const late = page('Portal 2');
    await late.answer('onlinefix-status', { inList: true, fixInstalled: false, gameInstalled: true });
    const pending = late.requests('onlinefix-probe').length;
    late.heading.textContent = 'New Name';
    late.update();
    assert.equal(late.requests('onlinefix-probe').length, pending,
        'the current title does not send a duplicate lookup while the first one is pending');
    await late.answer('onlinefix-probe', { state: 'unavailable', available: false, gdk: false,
        folder: '', message: 'No OnlineFix archive was found on online-fix.me for this game.' });
    assert.equal(late.requests('onlinefix-probe').length, 1,
        'a title that changed during the lookup triggers the new lookup after the first finishes');
    assert.equal(late.requests('onlinefix-probe')[0].name, 'New Name');

    const navigation = page('Portal 2');
    await navigation.answer('onlinefix-status', { inList: true, fixInstalled: false, gameInstalled: true });
    const firstQuestion = navigation.requests('onlinefix-probe')[0];
    assert.ok(firstQuestion, 'the first app starts scanning when its page loads');
    navigation.context.location.pathname = '/app/621/Second_Page/';
    navigation.events.popstate.forEach(fn => fn());
    assert.equal(navigation.requests('onlinefix-probe').length, 1,
        'changing apps during a scan does not issue two lookups at once');
    assert.equal(navigation.requests('status').at(-1).appID, 621,
        'same-document navigation rechecks the new app');
    navigation.window.__macsteamHubcap.reply(firstQuestion.id, {
        state: 'available', available: true, gdk: false, folder: 'Portal 2', message: '' });
    await flush(); await flush();
    const queued = navigation.requests('onlinefix-probe')[0];
    assert.ok(queued, 'the app selected while the old lookup finishes is scanned next');
    await navigation.answer('onlinefix-status', { inList: true, fixInstalled: false, gameInstalled: true });
    await navigation.answer('onlinefix-probe', { state: 'unavailable', available: false, gdk: false,
        folder: '', message: 'No OnlineFix archive was found on online-fix.me for this game.' });
    console.log('Store OnlineFix scan UI: passed (on-load scan, available, unavailable, GDK package vs Microsoft sign-in, error retry, all install states)');
    process.exit(0); // pending status/scan requests keep timers alive
})().catch(error => { console.error(error); process.exit(1); });
