// Store-page game-fixes card: which buttons show for not applied / applied / drifted fixes,
// and the privacy-settings button when macOS blocks the write.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync('macsteam-app/Sources/MacsteamApp/Resources/hubcap-store.js', 'utf8');

class Element {
    constructor(tag) { this.tag = tag; this.children = []; this.listeners = {}; this.style = {}; this.isConnected = false; }
    append(...kids) { kids.forEach(k => { this.children.push(k); k.parent = this; k.isConnected = this.isConnected; }); }
    appendChild(kid) { this.append(kid); return kid; }
    after(node) { const at = this.parent.children.indexOf(this); this.parent.children.splice(at + 1, 0, node); node.parent = this.parent; node.isConnected = this.isConnected; }
    prepend(kid) { this.children.unshift(kid); kid.parent = this; kid.isConnected = this.isConnected; }
    remove() { this.isConnected = false; if (this.parent) this.parent.children.splice(this.parent.children.indexOf(this), 1); }
    setAttribute(key, value) { this[key] = value; }
    getAttribute(key) { return this[key]; }
    addEventListener(name, fn) {
        // A real click always carries an event; supply one when the test fires it.
        this.listeners[name] = ev => fn(ev ?? {
            preventDefault() {}, stopPropagation() {}, stopImmediatePropagation() {},
        });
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
const flush = () => new Promise(resolve => setImmediate(resolve));

function page() {
    const events = {}, sent = [];
    const host = new Element('purchase'); host.isConnected = true;
    const window = { macsteamHubcap: text => sent.push(JSON.parse(text)), addEventListener(n, f) { (events[n] ||= []).push(f); } };
    const head = new Element('head');
    const document = { title: 'Portal 2 on Steam', head,
        // Only the purchase block is on this fake page: the store's platform icons
        // would be found here too if every selector answered.
        querySelector: selector => selector.startsWith('#game_area_purchase')
            || selector.includes('.game_area_purchase_game:not(') ? host : null,
        createElement: t => new Element(t),
        getElementById: id => head.children.find(child => child.id === id) || null,
        createTextNode: t => { const n = new Element('#text'); n.textContent = t; return n; } };
    const context = vm.createContext({ window, document, location: new URL('https://store.steampowered.com/app/620/Portal_2/'),
        setTimeout, clearTimeout, setInterval: () => 0,
        // Trees that also carry the Add/Install card observe the document.
        MutationObserver: class { observe() {} } });
    vm.runInContext(source, context);
    const answer = async (action, reply) => {
        const i = sent.findIndex(r => r.action === action);
        assert.ok(i >= 0, `expected a ${action} request, saw ${JSON.stringify(sent.map(r => r.action))}`);
        const [request] = sent.splice(i, 1);
        window.__macsteamHubcap.reply(request.id, reply); await flush();
    };
    const card = () => host.children.find(c => c.id === 'macsteam-fixes');
    const buttons = () => card() ? card().querySelectorAll('button') : [];
    const labels = () => buttons().map(b => b.children[0].textContent).sort();
    // The status line sits inside the card's rows box, so search the whole card.
    const status = () => card().querySelectorAll('div').find(c => c.getAttribute?.('role') === 'status');
    const focus = () => events.focus.forEach(fn => fn());
    return { sent, answer, buttons, labels, status, focus, host, window };
}
const oneFix = flags => ({ gameInstalled: true, manifestInstalled: false,
    fixes: [{ id: 'f1', title: 'Online fix', hasFix: true, hasManifest: false, ...flags }] });

(async () => {
    const p = page();
    await p.answer('fixes', oneFix({ applied: false }));
    assert.deepEqual(p.labels(), ['Install fix'], 'not applied: Install only');

    // "Install fix" installs from the page itself and reports the outcome.
    const installing = p.buttons()[0].listeners.click();
    assert.equal(p.sent.at(-1).action, 'fix-install');
    assert.equal(p.status().textContent, 'Installing the fix… this can take a minute.');
    await p.answer('fix-install', oneFix({ applied: false }));
    await installing; await flush();
    assert.equal(p.status().textContent, 'Fixes are successfully installed!');

    // A failure says so, so nobody waits on a download that is not coming.
    p.focus(); await p.answer('fixes', oneFix({ applied: false }));
    const failing = p.buttons()[0].listeners.click();
    await p.answer('fix-install', { error: 'lua.tools returned HTTP 503.' });
    await failing; await flush();
    assert.equal(p.status().textContent,
        'The fixes failed to install — lua.tools returned HTTP 503.');

    p.focus(); await p.answer('fixes', oneFix({ applied: true, drifted: false }));
    assert.deepEqual(p.labels(), ['Undo fix'], 'applied: Undo only');
    p.focus(); await p.answer('fixes', oneFix({ applied: true, drifted: true }));
    assert.deepEqual(p.labels(), ['Reinstall fix', 'Remove fix'], 'files overwritten by a game update: Reinstall and Remove');
    p.focus(); await p.answer('fixes', oneFix({ applied: false }));
    assert.deepEqual(p.labels(), ['Install fix'], 'Undo disappears once the fix is gone (game deleted)');

    // Undo writes into the game folder as well, so a blocked write still offers the pane.
    p.focus(); await p.answer('fixes', oneFix({ applied: true, drifted: false }));
    const undoing = p.buttons()[0].listeners.click();
    assert.equal(p.sent.at(-1).action, 'fix-undo');
    await p.answer('fix-undo', { error: 'macOS is blocking macSteam', permission: 'Privacy_AllFiles', permissionTitle: 'Full Disk Access' });
    await undoing; await flush();
    assert.ok(p.labels().includes('Open Full Disk Access'), 'offers the privacy pane');
    p.buttons().find(b => b.children[0].textContent === 'Open Full Disk Access').listeners.click();
    assert.deepEqual([p.sent.at(-1).action, p.sent.at(-1).fixID], ['fix-permissions', 'Privacy_AllFiles']);

    // A LuaTools fix carrying the OnlineFix is left to the OnlineFix card, which
    // stays a normal Install with no recommendation text.
    const rec = page();
    await rec.answer('fixes', { gameInstalled: true, manifestInstalled: false,
        fixes: [{ id: 'online-fix:1', title: 'Online Fix', onlineFix: true,
            hasFix: true, hasManifest: false, applied: false },
        { id: 'f1', title: 'Denuvo fix', hasFix: true, hasManifest: false, applied: false }] });
    await rec.answer('onlinefix-status', { inList: false, fixInstalled: false, gameInstalled: true });
    const text = el => (el.textContent ?? '') + (el.children || []).map(text).join('');
    const online = rec.host.children.find(c => c.id === 'macsteam-onlinefix');
    assert.ok(online, 'the OnlineFix card is shown');
    assert.doesNotMatch(text(online), /recommend|Online Fix for this game|Install anyway/i,
        'the OnlineFix card carries no recommendation text');
    assert.ok(online.querySelectorAll('button').some(b => b.children[0].textContent === 'Install'),
        'the OnlineFix card is a plain Install');
    assert.ok(rec.host.children.find(c => c.id === 'macsteam-fixes'),
        'the LuaTools card still shows the game\'s regular fixes');

    // A re-check that comes back with the same data must leave the card alone:
    // rebuilding it replaces the button under the pointer and the click is lost.
    const fixesCard = () => rec.host.children.find(c => c.id === 'macsteam-fixes');
    const before = fixesCard();
    rec.focus();
    await rec.answer('fixes', { gameInstalled: true, manifestInstalled: false,
        fixes: [{ id: 'online-fix:1', title: 'Online Fix', onlineFix: true,
            hasFix: true, hasManifest: false, applied: false },
        { id: 'f1', title: 'Denuvo fix', hasFix: true, hasManifest: false, applied: false }] });
    assert.equal(fixesCard(), before, 'an unchanged re-check keeps the same card and buttons');

    // Clicks are claimed from Steam's purchase handlers, or the first one goes nowhere.
    let stopped = false, prevented = false;
    fixesCard().querySelectorAll('button')[0].listeners.mousedown({
        stopPropagation() { stopped = true; },
    });
    assert.ok(stopped, 'mousedown does not reach Steam');
    fixesCard().querySelectorAll('button')[0].listeners.click({
        preventDefault() { prevented = true; },
        stopPropagation() {},
        stopImmediatePropagation() { stopped = true; },
    });
    assert.ok(prevented && stopped, 'click is claimed before Steam sees it');

    // Without one, the card is a plain Install with no recommendation.
    const plain = page();
    await plain.answer('fixes', { gameInstalled: true, manifestInstalled: false,
        fixes: [{ id: 'f1', title: 'Denuvo fix', hasFix: true, hasManifest: false, applied: false }] });
    await plain.answer('onlinefix-status', { inList: true, fixInstalled: false, gameInstalled: true });
    const plainOnline = plain.host.children.find(c => c.id === 'macsteam-onlinefix');
    assert.ok(plainOnline.querySelectorAll('button').some(b => b.children[0].textContent === 'Install'),
        'no OnlineFix in LuaTools: the card installs normally');
    assert.doesNotMatch(text(plainOnline), /recommend/, 'no recommendation without a LuaTools OnlineFix');

    // The OnlineFix install card shows an inline percentage bar instead of a
    // separate installer window, and hides it once the install finishes or fails.
    const progressPage = page();
    await progressPage.answer('fixes', { gameInstalled: true, manifestInstalled: false,
        fixes: [{ id: 'f1', title: 'Denuvo fix', hasFix: true, hasManifest: false, applied: false }] });
    await progressPage.answer('onlinefix-status', { inList: true, fixInstalled: false, gameInstalled: true });
    await progressPage.answer('onlinefix-probe', { available: true, gdk: false });
    await flush();
    const onlineCard = progressPage.host.children.find(c => c.id === 'macsteam-onlinefix');
    assert.ok(onlineCard, 'OnlineFix card rendered for the progress test');
    const installButton = onlineCard.querySelectorAll('button')
        .find(b => b.children[0].textContent === 'Install');
    assert.ok(installButton, 'Install button is present');
    const installingOnline = installButton.listeners.click();
    const installRequest = progressPage.sent.find(r => r.action === 'onlinefix-install');
    assert.ok(installRequest, 'clicking Install starts the OnlineFix install request');
    await flush();
    progressPage.sent.splice(progressPage.sent.indexOf(installRequest), 1);
    const progressCard = progressPage.host.children.find(c => c.id === 'macsteam-onlinefix');
    const bar = progressCard.querySelectorAll('div').find(c => c.role === 'progressbar');
    assert.ok(bar, 'OnlineFix card has a progress bar');
    assert.equal(bar.hidden, true, 'progress bar starts hidden');
    progressPage.window.__macsteamOnlineFix.progress('Downloading fix.rar… 50% (5 MB)', 0.21);
    assert.equal(bar.hidden, false, 'progress bar appears when progress arrives');
    assert.equal(bar.querySelectorAll('span')[0].textContent, '21%', 'percentage label matches');
    assert.equal(bar.querySelectorAll('div').find(c => c.style.width).style.width, '21%', 'bar fill width matches');
    progressPage.window.__macsteamHubcap.reply(installRequest.id,
        { installed: true, message: 'OnlineFix installed for Buckshot Roulette. Launch it from Steam.' });
    await flush(); await flush();
    const statusRequests = progressPage.sent.filter(r => r.action === 'onlinefix-status');
    assert.ok(statusRequests.length >= 1, 'success refreshes the card status');
    progressPage.window.__macsteamHubcap.reply(statusRequests.at(-1).id,
        { inList: true, fixInstalled: true, gameInstalled: true,
          lastOnlineCheck: 'OF060: The install test never showed a window.' });
    await installingOnline; await flush();
    // The post-install state has been refreshed from the fresh status (which
    // contains the stale test verdict in this fixture). Check the live card
    // no longer displays it, and still exposes the two requested action labels.
    const refreshedCard = progressPage.host.children.find(c => c.id === 'macsteam-onlinefix');
    assert.doesNotMatch(text(refreshedCard), /OF060/i, 'no stale saved test verdict is shown');
    const refreshedBar = refreshedCard.querySelectorAll('div').find(c => c.role === 'progressbar');
    assert.equal(refreshedBar.hidden, false, 'progress bar stays visible at 100% when the install finishes');
    assert.equal(refreshedBar.querySelectorAll('span')[0].textContent, '100%', 'percentage label reads 100%');
    assert.equal(refreshedBar.querySelectorAll('div').find(c => c.style.width).style.width, '100%', 'bar fill is full');
    // A late relay line from the handoff must not pull the bar back to 68%.
    progressPage.window.__macsteamOnlineFix.progress('Editing the game files…', 0.68);
    assert.equal(refreshedBar.hidden, false, 'bar remains visible after late progress');
    assert.equal(refreshedBar.querySelectorAll('span')[0].textContent, '100%', 'late progress cannot lower the completed bar');
    const onlineButtons = refreshedCard.querySelectorAll('button').map(b => b.children[0].textContent);
    assert.ok(onlineButtons.includes('Install again') && onlineButtons.includes('Uninstall'),
        'installed card offers Install again and Uninstall');
    assert.ok(!onlineButtons.includes('Reinstall'), 'the primary action is the requested Install again');
    assert.ok(!onlineButtons.some(label => /test/i.test(label)),
        'installed card has no Test online button');
    assert.doesNotMatch(text(refreshedCard), /Test online|OF060|OF114/i,
        'the card text carries no test controls or test diagnostics');

    // Celeste-like case: the page-open probe checks the site automatically;
    // when there is no archive, Install sets Spacewar routing only (no installer
    // window or error), and the installed route can be uninstalled or installed again.
    const noFix = page();
    await noFix.answer('onlinefix-status', { inList: false, fixInstalled: false, gameInstalled: true });
    const noFixProbe = noFix.sent.find(r => r.action === 'onlinefix-probe');
    assert.ok(noFixProbe, 'opening the card automatically asks online-fix.me about the game');
    const probedRequests = [...noFix.sent];
    noFix.sent.splice(0);
    noFix.window.__macsteamHubcap.reply(noFixProbe.id, { available: false, gdk: false });
    await flush(); await flush();
    // A second card render can refresh status or ask for the same probe again;
    // use the answer shape to settle its reply without remapping old request ids.
    for (const request of noFix.sent) {
        if (request.action === 'onlinefix-status') {
            noFix.window.__macsteamHubcap.reply(request.id,
                { inList: false, fixInstalled: false, gameInstalled: true });
        } else if (request.action === 'onlinefix-probe') {
            noFix.window.__macsteamHubcap.reply(request.id, { available: false, gdk: false });
        }
    }
    await flush(); await flush();
    noFix.sent.splice(0);
    const noFixCard = noFix.host.children.find(c => c.id === 'macsteam-onlinefix');
    assert.ok(probedRequests.length >= 1 && noFixCard, 'the probe answered without a windowed install');
    assert.match(text(noFixCard), /No OnlineFix folder was found/);
    assert.match(text(noFixCard), /AppID 480 \(Spacewar\)/);
    assert.equal(noFix.sent.filter(r => r.action === 'onlinefix-install').length, 0,
        'opening a no-fix page does not start the installer');
    const cf = noFixCard.querySelectorAll('button').find(b => b.children[0].textContent === 'Install');
    assert.ok(cf, 'the card provides Install');
    const installRouteOnly = cf.listeners.click();
    const spacewar = noFix.sent.find(r => r.action === 'onlinefix-route');
    assert.equal(spacewar.confirmed, true, 'Install asks the bridge to route as Spacewar');
    assert.equal(noFix.sent.filter(r => r.action === 'onlinefix-install').length, 0,
        'no-fix Install does not require the windowed installer or hit its handoff error');
    noFix.window.__macsteamHubcap.reply(spacewar.id, { inList: true, fixInstalled: false,
        gameInstalled: true, keepRealAppID: false,
        message: 'This game now starts as Spacewar (480). Restart Steam and launch it again.' });
    await flush(); await flush();
    const routedRefresh = noFix.sent.find(r => r.action === 'onlinefix-status');
    assert.ok(routedRefresh, 'Spacewar setup refreshes the card status');
    noFix.window.__macsteamHubcap.reply(routedRefresh.id, { inList: true, fixInstalled: false,
        gameInstalled: true, keepRealAppID: false });
    await flush(); await flush();
    await installRouteOnly; await flush();
    const routedCard = noFix.host.children.find(c => c.id === 'macsteam-onlinefix');
    assert.ok(routedCard.querySelectorAll('button').some(b => b.children[0].textContent === 'Uninstall'),
        'a no-fix Spacewar route offers Uninstall');
    assert.ok(routedCard.querySelectorAll('button').some(b => b.children[0].textContent === 'Install again'),
        'an installed route offers Install again');
    assert.match(routedCard.querySelectorAll('div').find(c => c.getAttribute?.('role') === 'status').textContent,
        /no OnlineFix files/);
    assert.match(text(routedCard), /no game files are changed/i);
    noFix.sent.splice(0);
    const installAgain = routedCard.querySelectorAll('button')
        .find(b => b.children[0].textContent === 'Install again');
    const repeatingRoute = installAgain.listeners.click();
    const againRoute = noFix.sent.find(r => r.action === 'onlinefix-route');
    assert.ok(againRoute, 'Install again repeats the Spacewar-only route');
    assert.equal(noFix.sent.filter(r => r.action === 'onlinefix-install').length, 0);
    noFix.window.__macsteamHubcap.reply(againRoute.id, { inList: true, fixInstalled: false,
        gameInstalled: true, keepRealAppID: false });
    await flush(); await flush();
    const againRefresh = noFix.sent.find(r => r.action === 'onlinefix-status');
    assert.ok(againRefresh, 'Install again refreshes the Spacewar route status');
    noFix.window.__macsteamHubcap.reply(againRefresh.id, { inList: true, fixInstalled: false,
        gameInstalled: true, keepRealAppID: false });
    await flush(); await flush();
    await repeatingRoute; await flush(); await flush();
    const repeatedCard = noFix.host.children.find(c => c.id === 'macsteam-onlinefix');
    const removeRoute = repeatedCard.querySelectorAll('button')
        .find(b => b.children[0].textContent === 'Uninstall');
    assert.ok(removeRoute, 'Uninstall remains available after Install again');
    noFix.sent.splice(0);
    const removingRoute = removeRoute.listeners.click();
    const uninstallRequest = noFix.sent.find(r => r.action === 'onlinefix-uninstall');
    assert.ok(uninstallRequest, 'Uninstall calls the OnlineFix uninstall bridge action');
    noFix.window.__macsteamHubcap.reply(uninstallRequest.id,
        { message: 'No OnlineFix files were recorded for Celeste.' });
    await flush(); await flush();
    const afterUninstall = noFix.sent.find(r => r.action === 'onlinefix-status');
    assert.ok(afterUninstall, 'Uninstall fetches the fresh status');
    noFix.window.__macsteamHubcap.reply(afterUninstall.id,
        { inList: false, fixInstalled: false, gameInstalled: true });
    await flush(); await flush();
    await removingRoute; await flush();
    const removedCard = noFix.host.children.find(c => c.id === 'macsteam-onlinefix');
    assert.equal(removedCard.querySelectorAll('button').find(b => b.children[0].textContent === 'Install').disabled,
        false, 'after uninstall the game can be routed again');
    assert.ok(!removedCard.querySelectorAll('button').some(b => b.children[0].textContent === 'Uninstall'),
        'after uninstall there is no stale Uninstall button');
    assert.ok(removedCard.querySelectorAll('div').find(c => c.role === 'progressbar').hidden,
        'uninstall hides the old 100% install progress bar');

    const failedProbe = page();
    await failedProbe.answer('onlinefix-status', { inList: true,
        fixInstalled: false, gameInstalled: true });
    const errorProbeRequest = failedProbe.sent.find(r => r.action === 'onlinefix-probe');
    assert.ok(errorProbeRequest, 'temporary-error scenario asks the probe on page open');
    failedProbe.sent.splice(0);
    failedProbe.window.__macsteamHubcap.reply(errorProbeRequest.id,
        { error: 'Temporary HTTP failure' });
    await flush(); await flush();
    const failedProbeRefresh = failedProbe.sent.find(r => r.action === 'onlinefix-status');
    assert.ok(failedProbeRefresh, 'the probe failure reloads the card with its message');
    failedProbe.window.__macsteamHubcap.reply(failedProbeRefresh.id,
        { inList: true, fixInstalled: false, gameInstalled: true });
    await flush(); await flush();
    const failedProbeCard = failedProbe.host.children.find(c => c.id === 'macsteam-onlinefix');
    assert.match(text(failedProbeCard), /Could not check online-fix\.me/);
    const retryButton = failedProbeCard.querySelectorAll('button')
        .find(b => b.children[0].textContent === 'Install');
    assert.ok(retryButton && !retryButton.disabled, 'temporary probe failures do not disable Install');
    retryButton.listeners.click();
    assert.ok(failedProbe.sent.some(r => r.action === 'onlinefix-install'),
        'an uncertain probe retries the archive check instead of routing every network failure');

    // Opening the page on an already-installed fix also reads 100%.
    const donePage = page();
    await donePage.answer('fixes', { gameInstalled: true, manifestInstalled: false,
        fixes: [{ id: 'f1', title: 'Denuvo fix', hasFix: true, hasManifest: false, applied: false }] });
    await donePage.answer('onlinefix-status', { inList: true, fixInstalled: true, gameInstalled: true });
    await donePage.answer('onlinefix-probe', { available: true, gdk: false });
    const doneCard = donePage.host.children.find(c => c.id === 'macsteam-onlinefix');
    const doneButtons = doneCard.querySelectorAll('button').map(b => b.children[0].textContent);
    assert.ok(doneButtons.includes('Install again') && doneButtons.includes('Uninstall'),
        'opening an already-installed fix reads Install again, with Uninstall alongside');
    const doneBar = doneCard.querySelectorAll('div').find(c => c.role === 'progressbar');
    assert.equal(doneBar.hidden, false, 'installed card shows its progress bar');
    assert.equal(doneBar.querySelectorAll('span')[0].textContent, '100%', 'installed card reads 100%');
    assert.ok(!doneCard.querySelectorAll('button').some(b => /test/i.test(b.children[0].textContent)),
        'installed card has no test button');

    // No game folder yet: the card says to install the game first instead of
    // appending the missing-folder and probe messages together.
    const noFolder = page();
    await noFolder.answer('fixes', { gameInstalled: false, manifestInstalled: false, fixes: [] });
    await noFolder.answer('onlinefix-status', { inList: false, fixInstalled: false, gameInstalled: false });
    const noFolderCard = noFolder.host.children.find(c => c.id === 'macsteam-onlinefix');
    assert.ok(noFolderCard, 'OnlineFix card is shown without a game folder');
    const noFolderStatus = noFolderCard.querySelectorAll('div').find(c => c.getAttribute?.('role') === 'status');
    assert.equal(noFolderStatus.textContent,
        'theres no folder right now, install the game first, then we can add the fix');
    assert.equal(noFolderStatus.style.color, '#e8a54b', 'the missing-folder message is orange');
    assert.doesNotMatch(text(noFolderCard), /No OnlineFix folder was found/,
        'the probe message does not pile on while the game folder is missing');
    assert.ok(noFolderCard.querySelectorAll('button').find(b => b.children[0].textContent === 'Install').disabled,
        'Install is disabled without a game folder');

    const failPage = page();
    await failPage.answer('fixes', { gameInstalled: true, manifestInstalled: false,
        fixes: [{ id: 'f1', title: 'Denuvo fix', hasFix: true, hasManifest: false, applied: false }] });
    await failPage.answer('onlinefix-status', { inList: true, fixInstalled: false, gameInstalled: true });
    await failPage.answer('onlinefix-probe', { available: true, gdk: false });
    const failCard = failPage.host.children.find(c => c.id === 'macsteam-onlinefix');
    const failInstall = failCard.querySelectorAll('button')
        .find(b => b.children[0].textContent === 'Install');
    const failingOnline = failInstall.listeners.click();
    const failRequest = failPage.sent.find(r => r.action === 'onlinefix-install');
    const failBar = failCard.querySelectorAll('div').find(c => c.role === 'progressbar');
    failPage.window.__macsteamOnlineFix.progress('Extracting fix.rar… 50%', 0.47);
    assert.equal(failBar.hidden, false, 'progress bar visible during extraction');
    failPage.window.__macsteamHubcap.reply(failRequest.id,
        { error: 'Extraction failed: bad password' });
    await flush(); await failingOnline;
    assert.equal(failBar.hidden, true, 'progress bar hides on failure');
    const failStatus = failCard.querySelectorAll('div').find(c => c.getAttribute?.('role') === 'status');
    assert.match(failStatus.textContent, /OnlineFix failed — Extraction failed/);

    // Native builds: patchable bundles still route installs, while an unpatchable
    // bundle offers the Properties/NotProton Windows build switch in one button.
    const macStatus = { inList: true, fixInstalled: false, gameInstalled: true,
        nativeMacBuild: true, macPatchable: false, windowsBuildInstalled: false,
        buildInUse: 'mac', compatTool: 'notproton-1.0.1' };
    const windows = page();
    await windows.answer('onlinefix-status', macStatus);
    await windows.answer('onlinefix-probe', { available: true, gdk: false });
    const windowsCard = windows.host.children.find(c => c.id === 'macsteam-onlinefix');
    const windowsButtons = windowsCard.querySelectorAll('button')
        .filter(b => b.children[0].textContent === 'Install Windows version');
    assert.equal(windowsButtons.length, 1, 'native unpatchable Mac offers one Windows switch button');
    assert.match(text(windowsCard), /Properties/);
    const switching = windowsButtons[0].listeners.click();
    await windows.answer('onlinefix-windows', { switched: true, opened: false,
        compatTool: 'notproton-1.0.1' });
    await switching; await flush();
    assert.match(windowsCard.querySelectorAll('div').find(c => c.getAttribute?.('role') === 'status').textContent,
        /NotProton set/);

    const fallback = page();
    await fallback.answer('onlinefix-status', macStatus);
    await fallback.answer('onlinefix-probe', { available: true, gdk: false });
    const fallbackButton = fallback.host.children.find(c => c.id === 'macsteam-onlinefix')
        .querySelectorAll('button').find(b => b.children[0].textContent === 'Install Windows version');
    const fallbackSwitch = fallbackButton.listeners.click();
    await fallback.answer('onlinefix-windows', { switched: false, opened: true });
    await fallbackSwitch; await flush();
    assert.match(fallback.host.children.find(c => c.id === 'macsteam-onlinefix')
        .querySelectorAll('div').find(c => c.getAttribute?.('role') === 'status').textContent,
        /Opened the game’s Properties/);

    const macPatchable = page();
    await macPatchable.answer('onlinefix-status', { ...macStatus, inList: false,
        macPatchable: true, buildInUse: 'mac' });
    await macPatchable.answer('onlinefix-probe', { available: true, gdk: false });
    const patchableCard = macPatchable.host.children.find(c => c.id === 'macsteam-onlinefix');
    assert.ok(patchableCard.querySelectorAll('button').some(b => b.children[0].textContent === 'Install'),
        'patchable Mac build retains the normal route Install button');
    assert.ok(!patchableCard.querySelectorAll('button')
        .some(b => b.children[0].textContent === 'Install Windows version'),
        'patchable Mac build does not get the Windows fallback');

    console.log('Store fixes UI: passed (install outcome, undo/reinstall states, stale Undo gone, privacy button, OnlineFix tag, inline percentage bar reaches 100%, native Windows switch)');
    process.exit(0);   // unanswered bridge requests keep timers alive
})().catch(error => { console.error(error); process.exit(1); });
