(() => {
    'use strict';
    if (location.protocol !== 'https:' || location.hostname !== 'store.steampowered.com' || window.__macsteamHubcap) return;
    let appID = 0;
    const pending = new Map();
    let sequence = 0;
    let state = 'checking';
    let busy = false;
    let fixBusy = false;
    let root, button, libraryButton, restartSteamButton, removeButton, message, titlePrefix, fixesRoot, buttonHost, brandSpan;
    // The player's own Steam licence for the page's app, from the store session.
    let owned = false;
    // Steam itself already has the app in this account's library, including a
    // copy shared through Steam Families. The bridge asks Steam's live UI.
    let steamOwned = false;
    const ownershipCache = new Map();
    // Free to play: nothing to unlock, and no reason to add it to a library that
    // already lists it.
    let freeGame = false;
    const freeCache = new Map();
    // Whether macSteam has this app in its config, which is what the Remove button acts on.
    let configured = false;
    let onlineRoot, onlineButton, onlineStatus, onlineDesc, onlineNote, onlineChoices, onlineConfirmRow;
    let onlineVerdictNode, onlineVerdictRetry;
    // Inline percentage bar shown in the card while an install runs.
    let onlineProgress, onlineProgressFill, onlineProgressLabel;
    // Shown for the whole install: the download and unpack are tied to this page.
    let onlineInstallGuard = null;
    // Set while an install response is being applied, so stale progress cannot
    // bring the bar back after completion.
    let onlineInstallTerminal = false;
    // Tick "Show me anyway": the install runs only when it is on.
    let onlineConfirmed = false;
    let onlineGdk = false;
    let onlineFree = false;
    let onlineOverlay = false;
    // Native macOS build: OnlineFix patches the game's own Photon files; an
    // unpatchable native build gets the Windows-version switch.
    let onlineNative = false;
    // Whether the native Mac bundle can take the Photon app-id / game patch.
    let onlineMacPatchable = false;
    // Only poll while the player asked to switch to the Windows build; a Mac card
    // left open otherwise must not fetch status every few seconds.
    let onlineWaitingForWindows = false;
    // A Mac build whose only fix is the AppID 480 routing, and that routing is on.
    let onlineRouteInstalled = false;
    // What online-fix.me has for this page's game, checked on page load for
    // both installed and uninstalled titles. Only a completed check replaces
    // the current state; a failed request can be retried on the same page.
    // This page can serve one app at a time; a full page load starts a fresh
    // scan so changes on online-fix.me are seen on the next visit.
    let onlineScan = { state: 'checking', available: false, gdk: false,
                       message: '', folder: '' };
    let onlineProbeName = '';
    let onlineProbeBusy = false;
    let onlineProbeForceQueued = false;
    let onlineGameName = '';
    const onlineProbeCache = new Map();
    // MacGameFix: Mathias Kowoll's fix for this game, and the recomp build for the
    // titles that carry one. Both are installed by the macSteam app's copy of it,
    // so the buttons here are the same ones its own Game Fixes page has.
    let mgfRoot = null, mgfStatusLine = null, mgfNote = null, mgfBusy = false, mgfLoading = false;
    let mgfSignature = '';
    let onlineWindows = false;
    let onlineNativeTool = '';
    let onlineNativePoll = 0;
    let onlineNativeTimer = null;
    let onlineNativeWarning = null;
    let onlineRouteRow = null;
    let onlineReroute = null;
    let onlineBusy = false;
    let openingLibrary = false;
    let restarting = false;
    // After a Remove, a plain restart is what makes Steam drop the title.
    let removedNow = false;
    let resultReady = false;
    // A re-check that finds the same data must not rebuild a card: that would
    // replace the button under the pointer between mousedown and click, and the
    // click would be lost (the "click it twice" behaviour).
    let fixesSignature = '';
    let onlineSignature = '';
    let fixLoading = false;
    let onlineLoading = false;
    let onlineFixInstalled = false;
    let onlineGameInstalled = true;
    // Whether this game's online play uses Steam's relay network (SDR), and
    // whether it is set to start as itself instead of Spacewar.
    let onlineUsesSDR = false;
    let onlineKeepID = false;
    const bridge = window.macsteamHubcap;
    if (typeof bridge !== 'function') return;
    window.__macsteamHubcap = {
        reply(id, result) {
            const request = pending.get(id);
            if (!request) return;
            pending.delete(id);
            clearTimeout(request.timer);
            request.resolve(result);
        }
    };
    // The install's steps, one line each, so a minute of work reads as progress
    // instead of one sentence that never changes.
    function onlineFixStep(text) {
        if (!onlineStatus) return;
        if (onlineNote) onlineNote.hidden = true;
        onlineStatus.hidden = false;
        onlineStatus.style.color = '#acb2b8';
        let list = onlineStatus.querySelector('.of-steps');
        if (!list) {
            onlineStatus.textContent = '';
            list = document.createElement('div');
            list.className = 'of-steps';
            onlineStatus.appendChild(list);
        }
        const line = document.createElement('div');
        line.textContent = '· ' + text;
        line.style.cssText = 'font-size:12px;line-height:1.5;opacity:.85';
        list.appendChild(line);
        while (list.children.length > 10) list.removeChild(list.firstChild);
    }
    function showOnlineInstallGuard() {
        if (!onlineRoot) return;
        if (!onlineInstallGuard || !onlineInstallGuard.isConnected) {
            onlineInstallGuard = document.createElement('div');
            onlineInstallGuard.className = 'macsteam-onlinefix-install-guard';
            onlineInstallGuard.setAttribute('role', 'status');
            onlineInstallGuard.style.cssText = 'font-size:12px;color:#e8a54b;margin-top:8px;'
                + 'max-width:560px;line-height:1.45;font-weight:600';
            onlineRoot.appendChild(onlineInstallGuard);
        }
        onlineInstallGuard.hidden = false;
        onlineInstallGuard.textContent = 'Do not leave this page or open another game while the fix installs. '
            + 'The download and file copy are tied to this page; leaving can leave the install half-finished.';
    }
    function clearOnlineInstallGuard() {
        onlineInstallGuard?.remove();
        onlineInstallGuard = null;
    }
    function setOnlineProgress(fraction) {
        if (!onlineProgress || !onlineProgressFill || !onlineProgressLabel) return;
        const value = Number(fraction);
        if (!Number.isFinite(value)) return;
        const pct = Math.max(0, Math.min(100, Math.round(value * 100)));
        onlineProgress.hidden = false;
        onlineProgressFill.style.width = pct + '%';
        onlineProgressLabel.textContent = pct + '%';
    }
    function hideOnlineProgress() {
        if (onlineProgress) onlineProgress.hidden = true;
        if (onlineProgressFill) onlineProgressFill.style.width = '0%';
        if (onlineProgressLabel) onlineProgressLabel.textContent = '';
    }
    window.__macsteamOnlineFix = {
        progress(text, fraction) {
            if (onlineInstallTerminal) return;
            onlineFixStep(text);
            if (fraction !== undefined && fraction !== null) setOnlineProgress(fraction);
        },
        reset() {
            onlineInstallTerminal = false;
            if (!onlineStatus) return;
            onlineStatus.textContent = '';
            hideOnlineProgress();
        },
        // The install response is about to arrive. Ignore any late progress
        // events from the relay, but do not paint 100% here: if the reply is
        // delayed or lost, the card would otherwise look finished while still
        // showing the install guard forever. The reply handler shows completion
        // (or clears the bar on failure) itself.
        finish() {
            onlineInstallTerminal = true;
        }
    };
    function request(action, fixID, name, folder, extra) {
        return new Promise(resolve => {
            const id = `${appID}:${++sequence}`;
            // Installing an OnlineFix downloads and unpacks an archive; the
            // bridge replies after opening the library, so its timeout covers
            // Steam's startup and UI wait too.
            const timer = setTimeout(() => {
                pending.delete(id);
                resolve({ error: action === 'open-library'
                    ? 'macSteam did not answer. Quit and reopen macSteam Config, then try again.'
                    : 'macSteam did not respond. Open macSteam Config and try again.' });
            }, action === 'onlinefix-install' ? 180000
                : action === 'onlinefix-probe' ? 45000
                : action === 'open-library' ? 120000 : 180000);
            pending.set(id, { resolve, timer });
            bridge(JSON.stringify({ id, appID, action, fixID, name: name || '', folder: folder || '',
                confirmed: !!extra }));
        });
    }
    // Steam's own store page tells us the platforms it sells: a Mac icon means a
    // native build exists, and LuaTools' Windows fixes cannot patch it.
    function pageSaysNativeMac() {
        return !!document.querySelector(
            '.game_area_purchase_platform .platform_img.mac,'
            + ' .game_area_purchase_game_wrapper .platform_img.mac,'
            + ' .game_area_purchase .platform_img.mac');
    }
    // A game the player bought already belongs to them: the card must not offer to
    // add it, and must never offer to remove it. The store's own session knows.
    async function pageOwnsGame(id) {
        if (ownershipCache.has(id)) return ownershipCache.get(id);
        let answer = false;
        try {
            const controller = new AbortController();
            const timer = setTimeout(() => controller.abort(), 4000);
            const reply = await fetch('/dynamicstore/userdata/', {
                credentials: 'include', signal: controller.signal,
            });
            clearTimeout(timer);
            if (reply.ok) {
                const data = await reply.json();
                const apps = Array.isArray(data.rgOwnedApps) ? data.rgOwnedApps : [];
                answer = apps.includes(id);
            }
        } catch (error) {
            answer = false;
        }
        ownershipCache.set(id, answer);
        return answer;
    }
    // Whether Steam sells the app for nothing. A free game needs no unlock, so the
    // OnlineFix card warns and the add-to-library card stays away.
    async function pageGameIsFree(id) {
        if (freeCache.has(id)) return freeCache.get(id);
        let answer = false;
        try {
            const controller = new AbortController();
            const timer = setTimeout(() => controller.abort(), 4000);
            const reply = await fetch(`/api/appdetails?appids=${id}&filters=basic`, {
                credentials: 'include', signal: controller.signal,
            });
            clearTimeout(timer);
            if (reply.ok) {
                const data = await reply.json();
                const entry = data[String(id)];
                answer = !!(entry && entry.success && entry.data && entry.data.is_free);
            }
        } catch (error) {
            answer = false;
        }
        freeCache.set(id, answer);
        return answer;
    }
    // Whether the player asked to see LuaTools fixes for a game that also ships a
    // native macOS build, remembered across store pages.
    const NATIVE_FIXS_KEY = 'macsteam.showNativeMacFixes';
    function nativeFixesShown() {
        try { return localStorage.getItem(NATIVE_FIXS_KEY) === '1'; } catch (error) { return false; }
    }
    function setNativeFixesShown(shown) {
        try { localStorage.setItem(NATIVE_FIXS_KEY, shown ? '1' : '0'); } catch (error) {}
    }
    function gameName() {
        const node = document.querySelector('.apphub_AppName, #appHubAppName');
        const text = (node?.textContent || '').trim();
        if (text) return text;
        return (document.title || '').replace(/\s+on\s+Steam\s*$/i, '').trim();
    }
    function render() {
        if (!button) return;
        // A free game needs no macSteam action: it is in every library already.
        if (freeGame) {
            root.style.display = 'none';
            if (buttonHost) buttonHost.style.display = 'none';
            return;
        }
        // A bought game needs no macSteam action at all: the library already has it,
        // and Remove must stay out of reach of a real licence. The same applies to a
        // Steam Family-shared title, which Steam's live client reports as subscribed.
        if (owned || (!configured && steamOwned)) {
            root.style.display = '';
            if (buttonHost) buttonHost.style.display = 'none';
            if (button) button.style.display = 'none';
            titlePrefix.textContent = owned ? 'You own this game'
                : 'Already in your Steam library';
            if (brandSpan) brandSpan.style.display = 'none';
            message.hidden = true;
            if (removeButton) removeButton.style.display = 'none';
            if (libraryButton) libraryButton.style.display = 'none';
            if (restartSteamButton) restartSteamButton.style.display = 'none';
            return;
        }
        if (brandSpan) brandSpan.style.display = '';
        if (button) button.style.display = '';
        // Already installed: nothing to add or install, so the card says so and
        // offers no button. It is still shown, so the card is visibly there.
        root.style.display = '';
        if (buttonHost) buttonHost.style.display = state === 'installed' ? 'none' : '';
        if (state === 'installed') {
            titlePrefix.textContent = configured
                ? 'In your library, added with '
                : 'Already installed in your library';
            if (brandSpan) brandSpan.style.display = configured ? '' : 'none';
            message.hidden = !message.textContent;
            if (removeButton) removeButton.style.display = configured ? '' : 'none';
            // Open in Library belongs only to a game macSteam added, never to
            // one that was already installed in the player's own library.
            if (libraryButton) {
                libraryButton.style.display = configured ? '' : 'none';
                const label = libraryButton.querySelector('span');
                if (label && !openingLibrary) label.textContent = 'Open in Library';
            }
            if (restartSteamButton) {
                restartSteamButton.style.display = removedNow ? '' : 'none';
                const label = restartSteamButton.querySelector('span');
                if (label && !restarting) label.textContent = 'Restart Steam';
            }
            return;
        }
        message.hidden = !message.textContent;
        // With Steam closed the config write is the add: status reports configured
        // but not ready until the client next starts. Do not ask for an Install
        // click in that case; show the added state and Open in Library instead.
        const added = configured && !resultReady;
        titlePrefix.textContent = state === 'ready' ? 'Ready to install with ' :
            state === 'checking' ? 'Checking Steam library for ' :
            added ? 'Added to your library with ' : 'Add to library with ';
        if (libraryButton) {
            libraryButton.style.display = configured ? '' : 'none';
            const label = libraryButton.querySelector('span');
            if (label && !openingLibrary) label.textContent = 'Open in Library';
        }
        if (restartSteamButton) {
            restartSteamButton.style.display = removedNow ? '' : 'none';
            const label = restartSteamButton.querySelector('span');
            if (label && !restarting) label.textContent = 'Restart Steam';
        }
        if (removeButton) removeButton.style.display = configured ? '' : 'none';
        if (button) button.style.display = added ? 'none' : '';
        button.disabled = busy || state === 'checking';
        button.querySelector('span').textContent = busy ? 'Adding to library…' :
            state === 'ready' ? 'Install' : state === 'checking' ? 'Checking library…' : 'Add to library';
        button.setAttribute('aria-busy', String(busy));
    }
    async function refresh() {
        const requestedApp = appID;
        const result = await request('status', null, gameName());
        if (requestedApp !== appID) return;
        // Keep the "Added to your library" / "Removed from macSteam" prompt up: a
        // plain status refresh must not wipe it.
        const prompt = message.textContent || '';
        const keepPrompt = prompt.startsWith('Added to your library')
            || prompt.startsWith('Removed from macSteam');
        if (result.error) {
            state = 'add';
            message.textContent = result.error;
            steamOwned = !!(result.steamOwned && !configured);
        } else {
            configured = !!(result.configured || result.ready);
            resultReady = !!result.ready;
            state = result.installed ? 'installed' : result.ready ? 'ready' : 'add';
            steamOwned = !!(result.steamOwned && !configured);
            if (!keepPrompt) message.textContent = '';
        }
        if (ownershipCache.has(requestedApp)) {
            owned = ownershipCache.get(requestedApp);
        } else {
            owned = false;
            void pageOwnsGame(requestedApp).then(value => {
                if (appID !== requestedApp) return;
                owned = value;
                render();
            });
        }
        if (freeCache.has(requestedApp)) {
            freeGame = freeCache.get(requestedApp);
        } else {
            freeGame = false;
            void pageGameIsFree(requestedApp).then(value => {
                if (appID !== requestedApp) return;
                freeGame = value;
                render();
                if (value) void loadOnlineFix();
            });
        }
        render();
    }
    // Game fixes: a second card listing LuaTools fixes for this game.
    function removeFixes() {
        fixesRoot?.remove();
        fixesRoot = null;
        fixesSignature = '';
    }
    function actionButton(label, onClick) {
        const el = document.createElement('button');
        el.type = 'button';
        el.className = 'btn_grey_steamui btn_small';
        el.style.cssText = 'border:0;cursor:pointer;font:inherit;margin-left:6px';
        const text = document.createElement('span');
        text.textContent = label;
        el.appendChild(text);
        // The cards sit inside Steam's purchase area, whose own handlers can act
        // on a click they do not recognise. Claim both events before it sees them;
        // otherwise the first click goes nowhere and the second one works.
        el.addEventListener('mousedown', event => {
            event.stopPropagation();
        });
        el.addEventListener('click', event => {
            event.preventDefault();
            event.stopImmediatePropagation();
            onClick(event);
        });
        return el;
    }
    function renderFixes(result, statusText, statusColor) {
        if (!root?.isConnected) return;
        // The OnlineFix card already says a GDK game cannot be patched; a second card
        // offering a LuaTools patch for it would contradict that. Once the player
        // ticks "Show me anyway" both patches are on offer, so the card comes back.
        if (onlineGdk && !onlineConfirmed) {
            removeFixes();
            return;
        }
        // A LuaTools fix patches the game's Windows DLLs. When Steam ships a native
        // macOS build, that Mac app is what launches, so the fix has nothing to
        // patch: the card says so and keeps its fixes behind an opt-in checkbox, for
        // players who install the Windows build under NotProton instead.
        const nativeMac = !!(result.nativeMac || pageSaysNativeMac());
        const showRows = !nativeMac || nativeFixesShown();
        // Everything the card shows, so an unchanged re-check can leave it alone.
        const signature = JSON.stringify({
            text: statusText || '',
            color: statusColor || '',
            gameInstalled: !!result.gameInstalled,
            manifestInstalled: !!result.manifestInstalled,
            nativeMac,
            showRows,
            error: result.error || '',
            fixes: (result.fixes || []).map(f => [f.id, f.title, f.description,
                f.hasFix, f.hasManifest, f.applied, f.drifted, f.onlineFix]),
        });
        if (fixesRoot?.isConnected && signature === fixesSignature) return;
        removeFixes();
        fixesSignature = signature;
        // An OnlineFix-carrying fix is the OnlineFix card's business: it is not a
        // LuaTools fix, and listing it here as one says the game has a fix it does
        // not have. A game whose only fix is that one gets no LuaTools card at all.
        const luatoolsFixes = (result.fixes || []).filter(f => !f.onlineFix);
        if (result.error || !luatoolsFixes.length) { applyOnlineCard(); return; }
        fixesRoot = document.createElement('div');
        fixesRoot.id = 'macsteam-fixes';
        fixesRoot.className = 'game_area_purchase_game';
        const title = document.createElement('h2');
        title.className = 'title';
        title.textContent = 'Game fixes with LuaTools';
        fixesRoot.appendChild(title);
        if (nativeMac) {
            // The note is the point of the card: the fix exists, and why it does not
            // work here. The checkbox below is the one way to ask for it anyway.
            const note = document.createElement('div');
            note.textContent = 'A LuaTools fix for this game does exist, but this game '
                + 'includes a native macOS port so LuaTools\' fixes won\'t work.';
            note.style.cssText = 'color:#e8a54b;font-size:12px;margin:6px 0';
            fixesRoot.appendChild(note);
            const label = document.createElement('label');
            label.style.cssText = 'display:flex;align-items:flex-start;gap:6px;font-size:12px;'
                + 'color:#acb2b8;margin:0 0 6px;cursor:pointer';
            const box = document.createElement('input');
            box.type = 'checkbox';
            box.checked = showRows;
            box.style.cssText = 'margin:2px 0 0';
            // The card sits inside Steam's purchase area, whose handlers act on
            // clicks they do not recognise: claim them before it sees them.
            box.addEventListener('mousedown', event => event.stopPropagation());
            box.addEventListener('click', event => event.stopPropagation());
            box.addEventListener('change', () => {
                setNativeFixesShown(box.checked);
                // Rebuilt from the same reply; the signature now differs, so the
                // fix rows follow the checkbox.
                renderFixes(result, statusText, statusColor);
            });
            const text = document.createElement('span');
            text.textContent = 'Show the LuaTools fixes anyway, to install them for the '
                + 'Windows build under NotProton (Steam → Properties → Compatibility).';
            label.append(box, text);
            fixesRoot.appendChild(label);
        }
        // The fix rows live in their own box, so the note above stays put while they
        // are hidden.
        const rows = document.createElement('div');
        rows.style.display = showRows ? '' : 'none';
        fixesRoot.appendChild(rows);
        const status = document.createElement('div');
        status.setAttribute('role', 'status');
        status.setAttribute('aria-live', 'polite');
        status.style.cssText = 'font-size:12px;color:#acb2b8;margin:6px 0';
        if (statusColor) status.style.color = statusColor;
        const needsGame = !result.gameInstalled && luatoolsFixes.some(f => f.hasFix);
        status.textContent = statusText ||
            (needsGame ? 'You can only install game fixes AFTER you install the game!' : '');
        status.hidden = !status.textContent;
        rows.appendChild(status);
        for (const fix of luatoolsFixes) {
            const row = document.createElement('div');
            row.style.cssText = 'display:flex;align-items:center;justify-content:space-between;gap:12px;padding:8px 0;border-top:1px solid rgba(198,212,223,.12)';
            const info = document.createElement('div');
            const name = document.createElement('div');
            name.textContent = fix.title;
            name.style.cssText = 'color:#fff;font-size:14px';
            info.appendChild(name);
            if (fix.description) {
                const desc = document.createElement('div');
                desc.textContent = fix.description;
                desc.style.cssText = 'color:#acb2b8;font-size:12px;margin-top:2px';
                info.appendChild(desc);
            }
            if (fix.onlineFix) {
                const tag = document.createElement('div');
                tag.textContent = 'Includes the OnlineFix';
                tag.style.cssText = 'color:#a4d007;font-size:11px;margin-top:2px';
                info.appendChild(tag);
            }
            const actions = document.createElement('div');
            actions.style.cssText = 'white-space:nowrap';
            const run = async (action, button) => {
                if (fixBusy) return;
                fixBusy = true;
                const requestedApp = appID;
                const wasDisabled = new Set([...fixesRoot.querySelectorAll('button')].filter(b => b.disabled));
                fixesRoot.querySelectorAll('button').forEach(b => { b.disabled = true; });
                status.hidden = false;
                status.textContent = 'Working…';
                const reply = await request(action, fix.id);
                fixBusy = false;
                if (requestedApp !== appID) return;
                if (reply.error) {
                    fixesRoot.querySelectorAll('button').forEach(b => { b.disabled = wasDisabled.has(b); });
                    status.textContent = reply.error;
                    if (reply.permission) {
                        // macOS blocked the write: point the user at the right privacy pane.
                        const open = actionButton('Open ' + (reply.permissionTitle || 'Privacy Settings'),
                            () => request('fix-permissions', reply.permission));
                        open.style.marginLeft = '0';
                        open.style.display = 'block';
                        open.style.marginTop = '6px';
                        status.appendChild(open);
                    }
                    return;
                }
                renderFixes(reply, reply.message);
            };
            // The fix is installed here and now: macSteam downloads it and copies its files
            // into the game folder, so the row can say how it went when it is done.
            const installOnSteam = async fix => {
                if (fixBusy) return;
                fixBusy = true;
                const requestedApp = appID;
                const wasDisabled = new Set([...fixesRoot.querySelectorAll('button')].filter(b => b.disabled));
                fixesRoot.querySelectorAll('button').forEach(b => { b.disabled = true; });
                status.hidden = false;
                status.style.color = '#acb2b8';
                status.textContent = 'Installing the fix… this can take a minute.';
                const reply = await request('fix-install', fix.id);
                fixBusy = false;
                if (requestedApp !== appID) return;
                if (reply.error) {
                    fixesRoot.querySelectorAll('button').forEach(b => { b.disabled = wasDisabled.has(b); });
                    status.style.color = '#e8a54b';
                    status.textContent = 'The fixes failed to install — ' + reply.error;
                    if (reply.permission) {
                        // macOS blocked the write: point the user at the right privacy pane.
                        const open = actionButton('Open ' + (reply.permissionTitle || 'Privacy Settings'),
                            () => request('fix-permissions', reply.permission));
                        open.style.marginLeft = '0';
                        open.style.display = 'block';
                        open.style.marginTop = '6px';
                        status.appendChild(open);
                    }
                    return;
                }
                // Re-rendered first, so the row offers Undo and the message lands on the new card.
                renderFixes(reply, 'Fixes are successfully installed!', '#a4d007');
            };
            if (fix.hasManifest) {
                const b = actionButton(result.manifestInstalled ? 'Manifest installed' : 'Install manifest',
                    () => run('fix-manifest'));
                b.disabled = !!result.manifestInstalled;
                actions.appendChild(b);
            }
            if (fix.hasFix && (!fix.applied || fix.drifted)) {
                const b = actionButton(fix.drifted ? 'Reinstall fix' : 'Install fix',
                    () => installOnSteam(fix));
                b.disabled = !result.gameInstalled;
                actions.appendChild(b);
            }
            if (fix.applied) {
                actions.appendChild(actionButton(fix.drifted ? 'Remove fix' : 'Undo fix', () => run('fix-undo')));
            }
            if (fix.drifted) {
                const note = document.createElement('div');
                note.textContent = 'Some files changed since install (a game update?).';
                note.style.cssText = 'color:#e8a54b;font-size:12px;margin-top:2px';
                info.appendChild(note);
            }
            row.append(info, actions);
            rows.appendChild(row);
        }
        // A LuaTools fix that carries OnlineFix exists for the same game as the
        // OnlineFix card. Both write the same files, so only one may be installed.
        if (result.fixes.some(f => f.onlineFix)) {
            const warning = document.createElement('div');
            warning.style.cssText = 'font-size:12px;color:#e8a54b;margin-top:10px;'
                + 'max-width:560px;line-height:1.45';
            warning.textContent = 'Dont install both onlinefix and luatools, trust me, '
                + 'you dont wanna know, one at a time.';
            rows.appendChild(warning);
        }
        root.after(fixesRoot);
        applyOnlineCard();
    }
    async function loadFixes() {
        // One at a time: two overlapping answers would rebuild the card twice.
        if (fixLoading) return;
        fixLoading = true;
        const requestedApp = appID;
        const result = await request('fixes');
        fixLoading = false;
        if (requestedApp !== appID) return;
        renderFixes(result);
    }
    // OnlineFix: adds the game to the manager, installs its fix and routes it
    // through AppID 480.
    function removeOnlineFix() {
        onlineRoot?.remove();
        onlineRoot = null;
        onlineButton = null;
        onlineStatus = null;
        onlineDesc = null;
        onlineNote = null;
        onlineProgress = null;
        onlineProgressFill = null;
        onlineProgressLabel = null;
        onlineChoices = null;
        onlineInstallGuard = null;
        onlineConfirmRow?.remove();
        onlineConfirmRow = null;
        onlineNativeWarning = null;
        onlineRouteRow?.remove();
        onlineRouteRow = null;
        onlineReroute?.remove();
        onlineReroute = null;
        onlineVerdictRetry?.remove();
        onlineVerdictRetry = null;
        onlineSignature = '';
    }
    // When online-fix.me has no folder under the exact name, the reply carries the
    // similar ones: one button each, and picking one installs that folder's fix —
    // all without leaving the store page.
    // `confirmed` carries the player's yes through: picking a folder must not ask
    // the same question again.
    function renderOnlineChoices(choices, confirmed) {
        if (!onlineRoot) return;
        onlineChoices?.remove();
        onlineChoices = document.createElement('div');
        onlineChoices.style.cssText = 'display:flex;flex-wrap:wrap;align-items:center;'
            + 'gap:6px;margin-top:8px;max-width:560px';
        const label = document.createElement('span');
        label.textContent = 'Which one is this game?';
        label.style.cssText = 'color:#acb2b8;font-size:12px;margin-right:2px';
        onlineChoices.appendChild(label);
        for (const choice of choices) {
            const name = String(choice.name || '');
            if (!name) continue;
            const percent = Number(choice.percent);
            const text = Number.isFinite(percent) ? `${name} · ${percent}% match` : name;
            onlineChoices.appendChild(actionButton(text, () => installOnlineFix(name, confirmed)));
        }
        (onlineStatus?.isConnected ? onlineStatus : onlineRoot).after(onlineChoices);
    }
    function clearOnlineChoices() {
        onlineChoices?.remove();
        onlineChoices = null;
        onlineConfirmRow?.remove();
        onlineConfirmRow = null;
    }
    // One tick for every install the app warns about, GDK or post-check: nothing is
    // downloaded until it is on.
    function showConfirmCheckbox(parent, label) {
        onlineConfirmRow?.remove();
        onlineConfirmRow = document.createElement('label');
        onlineConfirmRow.style.cssText = 'display:flex;align-items:center;gap:6px;'
            + 'font-size:12px;color:#acb2b8;margin-top:6px;cursor:pointer;max-width:560px';
        const box = document.createElement('input');
        box.type = 'checkbox';
        box.checked = !!onlineConfirmed;
        box.addEventListener('change', () => {
            onlineConfirmed = box.checked;
            refreshOnlineButton();
            if (onlineNative) {
                if (onlineNativeWarning) onlineNativeWarning.hidden = !onlineConfirmed;
                const span = onlineButton?.querySelector('span');
                if (span) {
                    span.textContent = onlineConfirmed ? 'Install files anyway'
                        : 'Install Windows version';
                }
            }
            // The LuaTools card follows the tick: hidden with the advice, back on
            // offer once the player accepts that neither patch will work here.
            if (onlineGdk) {
                if (onlineConfirmed) {
                    void loadFixes();
                } else {
                    removeFixes();
                    applyOnlineCard();
                }
            }
        });
        const text = document.createElement('span');
        text.textContent = label
            || (onlineFree && !onlineGdk ? 'just show me anyway goddamn it' : 'Show me anyway');
        onlineConfirmRow.append(box, text);
        parent.appendChild(onlineConfirmRow);
    }
    // Hands the game to Steam's own compatibility setting, then lets it install the
    // Windows build. The callback means the tool is saved before the install starts.
    async function switchToWindowsBuild() {
        const requestedApp = appID;
        onlineWaitingForWindows = true;
        if (onlineStatus) {
            onlineStatus.hidden = false;
            onlineStatus.style.color = '#acb2b8';
            onlineStatus.textContent = 'Switching the game to NotProton…';
        }
        // Steam's own Compatibility API lives in its UI realm, so the bridge calls it
        // there. The page only asks; it never pretends the change happened.
        const reply = await request('onlinefix-windows');
        if (requestedApp !== appID || !onlineRoot) return;
        if (!reply.switched) {
            // Steam would not take the setting from us. It can still open its own
            // Properties dialog, where the Compatibility tab is the same setting.
            if (reply.opened) {
                if (onlineStatus) {
                    onlineStatus.style.color = '#a4d007';
                    onlineStatus.textContent = 'Opened the game’s Properties. On the '
                        + 'Compatibility tab choose “Force the use of a specific Steam Play '
                        + 'compatibility tool” → NotProton.';
                }
                onlineReroute?.remove();
                onlineReroute = actionButton('Check again', () => {
                    void loadOnlineFix();
                    scheduleWindowsPoll();
                });
                if (onlineStatus) onlineStatus.after(onlineReroute);
                scheduleWindowsPoll();
                return;
            }
            // Otherwise open the game's page, say exactly which menu holds it, and keep
            // watching the folder so the card flips as soon as the Windows build is there.
            location.href = 'steam://nav/games/details/' + appID;
            if (onlineStatus) {
                onlineStatus.style.color = '#e8a54b';
                onlineStatus.textContent = 'Steam did not let macSteam set it. Open the game’s '
                    + 'Properties (gear icon) → Compatibility → “Force the use of a specific '
                    + 'Steam Play compatibility tool” → NotProton, then press Check again.';
            }
            onlineReroute?.remove();
            onlineReroute = actionButton('Check again', () => {
                void loadOnlineFix();
                scheduleWindowsPoll();
            });
            if (onlineStatus) onlineStatus.after(onlineReroute);
            scheduleWindowsPoll();
            return;
        }
        // Steam installs one platform at a time; with the tool set, its install/verify
        // replaces the Mac files with the Windows depot.
        location.href = 'steam://validate/' + appID;
        scheduleWindowsPoll();
        if (onlineStatus) {
            onlineStatus.style.color = '#a4d007';
            onlineStatus.textContent = 'NotProton set. Steam will fetch the Windows build; '
                + 'this card updates when it is in the folder.';
        }
    }
    // Looks again every few seconds while the Windows build is downloading, so the
    // card turns into "OnlineFix WILL work" on its own.
    function scheduleWindowsPoll() {
        if (onlineNativeTimer) clearTimeout(onlineNativeTimer);
        onlineNativeTimer = null;
        if (!onlineWaitingForWindows || !onlineNative || onlineWindows
            || onlineNativePoll >= 120) return;
        onlineNativePoll += 1;
        const requestedApp = appID;
        onlineNativeTimer = setTimeout(() => {
            onlineNativeTimer = null;
            if (appID !== requestedApp || !onlineRoot?.isConnected) return;
            void loadOnlineFix();
            scheduleWindowsPoll();
        }, 5000);
    }
    function refreshOnlineButton() {
        if (!onlineButton) return;
        // A patchable native build patches its own files; an unpatchable one
        // switches Steam to the Windows build. Both work whenever the game is present.
        if (onlineNative) {
            onlineButton.disabled = !onlineGameInstalled;
            return;
        }
        onlineButton.disabled = !onlineGameInstalled
            || (!onlineConfirmed && (!!onlineGdk || !!onlineFree));
    }
    // Keeps the card's description and action in sync with the current state.
    function applyOnlineCard() {
        if (!onlineRoot) return;
        if (onlineDesc) {
            onlineDesc.textContent = onlineNative
                ? (!onlineMacPatchable
                    ? 'This is the native macOS build. Install Windows version opens the '
                      + 'game’s Properties and switches NotProton compatibility so Steam can '
                      + 'download the Windows build, where OnlineFix works.'
                    : (onlineFixInstalled
                        ? 'Installed. Its Photon app id is patched for OnlineFix and it runs '
                          + 'as AppID 480; uninstall restores the game’s own files.'
                        : 'This is the Mac build. Install detects its Photon app id and swaps '
                          + 'it for OnlineFix’s inside the game, so no Windows files are needed.'))
                : (onlineFixInstalled
                    ? (onlineKeepID
                        ? 'Installed. Launch the game from Steam, it runs as its own AppID.'
                        : 'Installed. Launch the game from Steam, it runs as AppID 480.')
                    : (onlineKeepID
                        ? 'Installs the game\'s fix and keeps its own Steam AppID, so Steam can '
                          + 'grant its relay network.'
                        : 'Installs the game\'s fix and runs its Steam session as AppID 480 '
                          + '(Spacewar).'));
        }
        if (onlineNote) {
            // Test results are no longer kept or shown on the card. Clear an old
            // node so a previously rendered diagnostic cannot survive a refresh.
            onlineNote.hidden = true;
            onlineNote.textContent = '';
        }
        if (onlineFixInstalled && !(onlineNative && !onlineMacPatchable)) {
            // A finished install reads 100%. This also replaces a stale partial
            // percentage left by the old progress bridge on a previously saved page.
            onlineInstallTerminal = true;
            setOnlineProgress(1);
        } else if (onlineProgress && !onlineProgress.hidden) {
            // Keep the bar where an in-flight install left it; the next step or
            // completion updates it again.
        }
        if (onlineButton) {
            const label = onlineNative && !onlineMacPatchable
                ? 'Install Windows version'
                : (onlineFixInstalled ? 'Reinstall' : 'Install');
            const titleNode = onlineButton.querySelector('span');
            if (titleNode.textContent !== label) titleNode.textContent = label;
            refreshOnlineButton();
        }
    }
    function renderOnlineFix(result) {
        if (!root?.isConnected) return;
        // Same numbers as the card already shows: keep the button the user is
        // pointing at instead of replacing it.
        const signature = JSON.stringify({
            inList: !!result.inList,
            fixInstalled: !!result.fixInstalled,
            gameInstalled: !!result.gameInstalled,
            usesSDR: !!result.usesSteamNetworking,
            keepID: !!result.keepRealAppID,
            photon: result.photonIssue || '',
            gdk: !!result.gdkRestricted || !!onlineGdk,
            overlayStub: !!result.overlayStub,
            free: !!freeGame,
            name: onlineProbeName,
            probe: [onlineScan.state, onlineScan.available, onlineScan.gdk,
                    onlineScan.message, onlineScan.folder],
            game: onlineGameName,
            nativeMac: !!result.nativeMacBuild,
            macPatchable: !!result.macPatchable,
            windows: !!result.windowsBuildInstalled,
            build: result.buildInUse || '',
            macAlso: !!result.macBuildInstalled,
        });
        if (onlineRoot?.isConnected && signature === onlineSignature) {
            applyOnlineCard();
            if (onlineNative) scheduleWindowsPoll();
            return;
        }
        removeOnlineFix();
        onlineSignature = signature;
        onlineRoot = document.createElement('div');
        onlineRoot.id = 'macsteam-onlinefix';
        onlineRoot.className = 'game_area_purchase_game';
        const title = document.createElement('h2');
        title.className = 'title';
        title.textContent = 'Use OnlineFix';
        onlineRoot.appendChild(title);
        const row = document.createElement('div');
        row.style.cssText = 'display:flex;align-items:center;justify-content:space-between;gap:12px;padding:8px 0';
        const info = document.createElement('div');
        const name = document.createElement('div');
        name.textContent = 'OnlineFix for ' + gameName();
        name.style.cssText = 'color:#fff;font-size:14px';
        const desc = document.createElement('div');
        desc.style.cssText = 'color:#acb2b8;font-size:12px;margin-top:2px;max-width:520px';
        onlineDesc = desc;
        onlineFixInstalled = !!result.fixInstalled;
        onlineGameInstalled = !!result.gameInstalled;
        onlineUsesSDR = !!result.usesSteamNetworking;
        onlineKeepID = !!result.keepRealAppID;
        onlineGdk = !!result.gdkRestricted || !!onlineGdk
            || !!(onlineScan && (onlineScan.gdk || onlineScan.state === 'gdk_only'))
            || !!onlineProbeCache.get(onlineProbeName)?.gdk;
        onlineFree = !!freeGame;
        onlineOverlay = !!result.overlayStub;
        // "Windows version installed" only means something for a game Steam also sells
        // a Mac build of; for a Windows-only game that is just the game. Which build is
        // in use comes from the fix's own record and Steam's compatibility setting, not
        // from the folder: a game that keeps both builds has lost nothing.
        const macCapable = !!result.nativeMacBuild || pageSaysNativeMac();
        const build = String(result.buildInUse || '');
        onlineWindows = build === 'windows' && macCapable;
        onlineNative = build === 'mac' || (build === '' && !!result.nativeMacBuild && !onlineWindows);
        onlineMacPatchable = !!result.macPatchable;
        onlineNativeTool = result.compatTool || '';
        // Native installs write the Photon patch into the game itself and record a
        // real FixRecord, so installed state comes from fixInstalled, not routing alone.
        onlineRouteInstalled = false;
        if (onlineWindows) {
            onlineWaitingForWindows = false;
            if (onlineNativeTimer) {
                clearTimeout(onlineNativeTimer);
                onlineNativeTimer = null;
            }
        }
        // A GDK game has no usable LuaTools patch either: its card would only offer
        // something that cannot work, so it stays down until the tick brings it back.
        if (onlineGdk) {
            if (onlineConfirmed) void loadFixes();
            else {
                removeFixes();
            }
        }
        info.append(name, desc);
        const actions = document.createElement('div');
        actions.style.cssText = 'white-space:nowrap';
        if (result.fixInstalled || onlineRouteInstalled) {
            // Installed fixes offer Uninstall and Reinstall only. There is no
            // automatic or manual test launch on the store card.
            const remove = actionButton('Uninstall', () => uninstallOnlineFix());
            actions.appendChild(remove);
        }
        // A routed Mac build has nothing to reinstall: Uninstall is the only action.
        if (onlineNative && onlineRouteInstalled) {
            onlineButton = null;
        } else {
            const label = onlineNative && !onlineMacPatchable
                ? 'Install Windows version'
                : (result.fixInstalled ? 'Reinstall' : 'Install');
            onlineButton = actionButton(label,
                () => onlineNative && !onlineMacPatchable
                    ? (void switchToWindowsBuild())
                    : installOnlineFix(undefined, onlineConfirmed));
            onlineButton.disabled = !result.gameInstalled;
            actions.appendChild(onlineButton);
            refreshOnlineButton();
        }
        row.append(info, actions);
        onlineRoot.appendChild(row);
        // A GDK game cannot be fixed by OnlineFix or LuaTools under Wine: the only
        // package needs the Xbox runtime. Say so up front, and keep the install
        // behind a tick so it is a deliberate choice, not a surprise. onlineGdk also
        // covers a game the probe found only a GDK archive for, before any install.
        if (onlineGdk) {
            const warning = document.createElement('div');
            warning.style.cssText = 'font-size:12px;color:#e8a54b;margin-top:8px;'
                + 'max-width:560px;line-height:1.45';
            warning.textContent = 'This game is like one of the few that aint gonna connect, try if you want ig tho';
            onlineRoot.appendChild(warning);
            showConfirmCheckbox(onlineRoot);
        } else {
            // The switch worked: the folder is the Windows build, which is what the
            // fix can patch. Say so before anything else.
            if (onlineWindows) {
                const ready = document.createElement('div');
                ready.style.cssText = 'font-size:12px;color:#a4d007;margin-top:8px;'
                    + 'max-width:560px;line-height:1.45';
                // Steam can leave the Mac bundle on disk after installing the Windows
                // build. Say both are there, so a `.app` sitting in the folder does not
                // read like the Mac build is the one that starts.
                ready.textContent = 'This version of your game is the Windows version, '
                    + 'OnlineFix WILL work, go ahead.'
                    + (result.macBuildInstalled
                        ? ' The Mac build is still in the folder, but the .exe is what starts.' : '');
                onlineRoot.appendChild(ready);
            }
            // A native macOS build takes no OnlineFix files; a free game needs no
            // unlock. Both can be true at once, so each gets its own line and the
            // free one keeps its tick.
            if (onlineNative) {
                const note = document.createElement('div');
                note.style.cssText = 'font-size:12px;color:#acb2b8;margin-top:8px;'
                    + 'max-width:560px;line-height:1.45';
                note.textContent = onlineMacPatchable
                    ? (result.fixInstalled
                        ? 'Installed. The game’s Photon app id is swapped for OnlineFix’s, so '
                          + 'no Windows files were added. Uninstall restores the game’s own files.'
                        : 'This is the Mac build. Install detects its Photon app id and swaps '
                          + 'it for OnlineFix’s inside the game; no Windows file is needed.')
                    : 'This is the native macOS build, and OnlineFix needs Windows game files. '
                      + 'Install Windows version opens the game’s Properties and switches '
                      + 'NotProton compatibility so Steam downloads the Windows build; then '
                      + 'OnlineFix installs there.';
                onlineRoot.appendChild(note);
            }
            if (onlineFree) {
                const warning = document.createElement('div');
                warning.style.cssText = 'font-size:12px;color:#a4d007;margin-top:8px;'
                    + 'max-width:560px;line-height:1.45';
                warning.textContent = 'This game is free and already works without OnlineFix.';
                onlineRoot.appendChild(warning);
                showConfirmCheckbox(onlineRoot);
            }
        }
        // R.E.P.O.'s Photon app is stored in the game's asset file. When OnlineFix's
        // default app is overloaded, a pair the player supplies can be written there,
        // the same patch the original OnlineFix Manager offers.
        // Check online-fix.me when this Store page's card is mounted,
        // regardless of whether the game is installed or what kind of build it
        // has. Show the current state immediately, then the scan's result.
        const verdict = document.createElement('div');
        verdict.id = 'macsteam-onlinefix-scan';
        verdict.setAttribute('role', 'status');
        verdict.setAttribute('aria-live', 'polite');
        verdict.style.cssText = 'font-size:12px;margin-top:8px;max-width:560px;'
            + 'line-height:1.45';
        verdict.hidden = true;
        onlineVerdictNode = verdict;
        onlineRoot.appendChild(verdict);
        ensureOnlineProbe(gameName());
        // The identity Steam starts this game with, for the games that can take fix
        // files. A Mac build is not one of them: its Install button is the routing,
        // so the card gets no separate route button for it.
        if (!result.gdkRestricted && !onlineNative) {
            const identity = document.createElement('div');
            identity.style.cssText = 'font-size:12px;margin-top:8px;max-width:560px;'
                + 'line-height:1.45';
            const text = document.createElement('div');
            let label;
            let run;
            if (!result.inList) {
                identity.style.color = '#acb2b8';
                text.textContent = 'Not in My Games yet. Add it with its real AppID by default; '
                    + 'you can switch to Spacewar (480) later if the fix needs it.';
                label = 'Add with real AppID';
                run = () => setOnlineKeepID(true);
            } else if (result.keepRealAppID) {
                identity.style.color = '#e8a54b';
                text.textContent = 'Starts as its own AppID ('
                    + appID + '). '
                    + (result.usesSteamNetworking
                        ? 'That is what a game on Steam\'s relay servers needs, and it '
                          + 'still matches players as Spacewar (480), so leave it on.'
                        : (result.fixInstalled
                            ? 'It still matches players as Spacewar (480); this only '
                              + 'changes what Steam reports for it.'
                            : 'Turning this off starts it as Spacewar (480), the identity an '
                              + 'OnlineFix would use.'));
                label = 'Use Spacewar (480)';
                run = () => setOnlineKeepID(false);
            } else {
                identity.style.color = '#a4d007';
                text.textContent = 'Starts as Spacewar (480), the identity an OnlineFix '
                    + 'matches players as.'
                    + (result.usesSteamNetworking
                        ? ' This game uses Steam\'s relay servers, which only exist for its '
                          + 'own AppID: if multiplayer waits forever, switch it back.'
                        : '');
                label = 'Use real AppID';
                run = () => setOnlineKeepID(true);
            }
            identity.appendChild(text);
            const button = actionButton(label, run);
            button.style.marginLeft = '0';
            button.style.marginTop = '6px';
            identity.appendChild(button);
            onlineRoot.appendChild(identity);
        }
        // Steam's macOS client cannot run NotProton's `NAME=value` launch prefix
        // once a game launches natively; it fails with OS error 260. The bridge
        // clears it through Steam before answering.
        if (result.launchOptionsFixed) {
            const cleared = document.createElement('div');
            cleared.style.cssText = 'font-size:11px;color:#a4d007;margin-top:8px;'
                + 'max-width:560px;line-height:1.4';
            cleared.textContent = 'Removed the Windows-only launch options that stopped this '
                + 'game from starting (OS error 260). It launches normally again.';
            onlineRoot.appendChild(cleared);
        }
        // OnlineFix's Photon support is a second patch that runs inside the game.
        // When one of its pieces is missing, the fix looks installed and the game
        // still fails with CustomAuthenticationError, so say what is missing here.
        if (result.photonIssue) {
            const photon = document.createElement('div');
            photon.style.cssText = 'font-size:12px;color:#e8a54b;margin-top:8px;'
                + 'max-width:560px;line-height:1.45';
            photon.textContent = result.photonIssue;
            onlineRoot.appendChild(photon);
        }
        onlineStatus = document.createElement('div');
        onlineStatus.className = 'macsteam-onlinefix-status';
        onlineStatus.setAttribute('role', 'status');
        // The verdict line above announces changes to the scan; letting this
        // second live region go first would announce "Checking" instead of an
        // install result that lands right after it.
        onlineStatus.setAttribute('aria-live', 'off');
        onlineStatus.style.cssText = 'font-size:12px;color:#acb2b8;margin-top:6px';
        if (!result.gameInstalled) {
            onlineStatus.style.color = '#e8a54b';
            onlineStatus.textContent = 'theres no folder right now, install the game first, then we can add the fix';
        }
        onlineStatus.hidden = !onlineStatus.textContent;
        onlineRoot.appendChild(onlineStatus);
        // A slim bar with the overall percentage; the detailed step list above
        // stays text-only so no separate window is ever needed.
        onlineProgress = document.createElement('div');
        onlineProgress.setAttribute('role', 'progressbar');
        onlineProgress.setAttribute('aria-valuemin', '0');
        onlineProgress.setAttribute('aria-valuemax', '100');
        onlineProgress.style.cssText = 'display:flex;align-items:center;gap:8px;margin-top:8px;max-width:560px';
        onlineProgress.hidden = true;
        const track = document.createElement('div');
        track.style.cssText = 'flex:1;height:8px;border-radius:4px;overflow:hidden;'
            + 'background:rgba(0,0,0,.35);border:1px solid rgba(255,255,255,.12)';
        onlineProgressFill = document.createElement('div');
        onlineProgressFill.style.cssText = 'height:100%;width:0%;border-radius:3px;'
            + 'background:linear-gradient(90deg,#a4d007,#66c0f4);transition:width .15s ease';
        onlineProgressFill.style.width = '0%';
        track.appendChild(onlineProgressFill);
        onlineProgressLabel = document.createElement('span');
        onlineProgressLabel.style.cssText = 'font-size:11px;color:#acb2b8;min-width:32px;'
            + 'text-align:right;font-variant-numeric:tabular-nums';
        onlineProgress.append(track, onlineProgressLabel);
        onlineRoot.appendChild(onlineProgress);
        onlineNote = document.createElement('div');
        onlineNote.style.cssText = 'font-size:12px;color:#a4d007;margin-top:6px;max-width:520px';
        onlineNote.hidden = true;
        onlineRoot.appendChild(onlineNote);
        (fixesRoot?.isConnected ? fixesRoot : root).after(onlineRoot);
        applyOnlineCard();
        if (onlineNative) scheduleWindowsPoll();
    }
    function normalizeProbeState(reply) {
        if (!reply || reply.state === 'error' || reply.error) {
            return { state: 'error', available: false, gdk: false,
                     message: reply?.message || reply?.error || 'Try again.' };
        }
        if (reply.state === 'available' || reply.state === 'unavailable'
            || reply.state === 'gdk_only' || reply.state === 'checking') {
            return reply;
        }
        return null;
    }
    function ensureOnlineProbe(name = gameName(), force = false) {
        const normalizedName = String(name || '').trim().toLowerCase();
        onlineGameName = name;
        if (!onlineRoot) return;
        if (!normalizedName) {
            if (onlineVerdictNode) {
                const fallbackName = appID ? 'App ' + appID : '';
                if (!fallbackName) return;
                name = fallbackName;
            } else return;
        }
        const lookupName = String(name || '').trim();
        const lookupKey = lookupName.toLowerCase();
        if (onlineVerdictNode) onlineVerdictNode.hidden = false;
        if (!force && onlineProbeName === lookupKey) {
            if (onlineScan.state === 'checking' && !onlineProbeBusy) {
                ensureOnlineProbe(lookupName, true);
                return;
            }
            paintOnlineVerdict();
            return;
        }
        const cached = force ? null : onlineProbeCache.get(lookupKey);
        if (cached) {
            onlineScan = { ...cached };
            onlineProbeName = lookupKey;
            if (onlineScan.state === 'available' || onlineScan.state === 'gdk_only') {
                onlineGdk = onlineGdk || onlineScan.gdk;
            }
            paintOnlineVerdict();
            return;
        }
        onlineScan = { state: 'checking', available: false, gdk: false, message: '' };
        onlineProbeName = lookupKey;
        paintOnlineVerdict();
        if (onlineProbeBusy) {
            onlineProbeForceQueued = true;
            return;
        }
        onlineProbeBusy = true;
        onlineProbeForceQueued = false;
        void request('onlinefix-probe', null, lookupName).then(reply => {
            onlineProbeBusy = false;
            const result = normalizeProbeState(reply);
            const scanned = result
                ? { state: result.state, available: !!result.available,
                    gdk: !!result.gdk, message: result.message || '',
                    folder: result.folder || '' }
                : { state: 'error', available: false, gdk: false,
                    message: 'online-fix.me returned an unexpected response. Try again.' };
            // A reply without any real state is a failed check, never a No.
            if (scanned.state === 'checking') {
                scanned.state = 'error';
                scanned.message = 'online-fix.me did not return a result. Try again.';
            }
            if (scanned.state === 'available' || scanned.state === 'unavailable'
                || scanned.state === 'gdk_only') {
                onlineProbeCache.set(lookupKey, { ...scanned });
            }
            // Page navigation may have cached another game while this lookup
            // was in flight. Only present the answer if that game is not one.
            if (onlineProbeName !== lookupKey) {
                const queued = onlineProbeForceQueued;
                onlineProbeForceQueued = false;
                if (!queued && onlineProbeCache.has(onlineProbeName)) return;
                ensureOnlineProbe(onlineGameName, queued);
                return;
            }
            onlineProbeForceQueued = false;
            onlineScan = scanned;
            if (onlineScan.state === 'available' || onlineScan.state === 'gdk_only') {
                onlineGdk = onlineGdk || onlineScan.gdk;
                paintOnlineVerdict();
                void loadOnlineFix();
            } else {
                paintOnlineVerdict();
            }
        });
    }
    function paintOnlineVerdict() {
        if (!onlineVerdictNode) return;
        const probe = onlineScan;
        let text = '';
        let color = '#acb2b8';
        if (!probe || probe.state === 'checking') {
            text = 'Checking online-fix.me for this game…';
        } else if (probe.state === 'error') {
            text = 'the game doesnt have a fix on onlinefix.me';
            color = '#e8a54b';
        } else if (probe.state === 'gdk_only') {
            text = 'OnlineFix on online-fix.me only has a GDK package for this game; '
                + 'it may not work.';
            color = '#e8a54b';
        } else if (probe.state === 'available') {
            text = 'OnlineFix is available on online-fix.me for this game.';
            color = '#a4d007';
        } else {
            text = probe.message || 'No OnlineFix archive was found on online-fix.me for this game.';
        }
        onlineVerdictNode.style.color = color;
        onlineVerdictNode.textContent = text;
        onlineVerdictNode.hidden = false;
        if (probe?.state === 'error' && !onlineVerdictRetry) {
            onlineVerdictRetry = actionButton('Try again', () => {
                onlineProbeCache.delete(onlineProbeName);
                ensureOnlineProbe(gameName(), true);
            });
            onlineVerdictRetry.style.marginLeft = '8px';
            onlineVerdictNode.appendChild(onlineVerdictRetry);
        } else if (probe?.state !== 'error' && onlineVerdictRetry) {
            onlineVerdictRetry.remove();
            onlineVerdictRetry = null;
        }
    }
    async function loadOnlineFix() {
        if (onlineBusy || onlineLoading) return;
        onlineLoading = true;
        const requestedApp = appID;
        const result = await request('onlinefix-status');
        onlineLoading = false;
        if (requestedApp !== appID) return;
        if (result.error || result.inList === undefined) {
            return;
        }
        renderOnlineFix(result);
    }
    async function uninstallOnlineFix() {
        if (onlineBusy) return;
        onlineBusy = true;
        onlineStatus.hidden = false;
        onlineStatus.style.color = '#acb2b8';
        onlineStatus.textContent = 'Removing the OnlineFix…';
        const reply = await request('onlinefix-uninstall');
        onlineBusy = false;
        if (!onlineRoot) return;
        if (reply.error) {
            onlineStatus.style.color = '#e8a54b';
            onlineStatus.textContent = 'Could not remove the OnlineFix — ' + reply.error;
            onlineBusy = false;
            return;
        }
        // The fix is gone, so the game may now need its own AppID: ask for the
        // fresh status instead of re-rendering the flags from before the install.
        const wasMac = onlineNative;
        await loadOnlineFix();
        onlineStatus.style.color = '#a4d007';
        onlineStatus.hidden = false;
        onlineStatus.textContent = wasMac
            ? 'Uninstalled. The Mac build starts as itself again, back to normal.'
            : (reply.message || 'OnlineFix removed.');
    }
    // Starts the game as itself (or back as Spacewar), which applies to the next
    // launch. Every game offers this, whatever its engine or fix.
    async function setOnlineKeepID(keep) {
        if (onlineBusy) return;
        onlineBusy = true;
        if (onlineStatus) {
            onlineStatus.hidden = false;
            onlineStatus.style.color = '#acb2b8';
            onlineStatus.textContent = 'Saving…';
        }
        const requestedApp = appID;
        const reply = await request(keep ? 'onlinefix-keep-id' : 'onlinefix-spacewar',
            null, gameName());
        onlineBusy = false;
        if (requestedApp !== appID || !onlineRoot) return;
        if (reply.error) {
            if (onlineStatus) {
                onlineStatus.style.color = '#e8a54b';
                onlineStatus.textContent = 'Could not change it: ' + reply.error;
            }
            return;
        }
        // Ask for the whole status again: re-rendering the few flags this reply
        // carries dropped the rest (GDK, overlay stub, Windows build, native), and
        // the card changed shape after one click.
        await loadOnlineFix();
        if (onlineStatus) {
            onlineStatus.style.color = '#a4d007';
            onlineStatus.hidden = false;
            onlineStatus.textContent = reply.message || (keep
                ? 'This game now starts as its own AppID.'
                : 'This game now starts as Spacewar (480).');
        }
    }
    // Routes a game that has no OnlineFix through AppID 480 anyway: macSteam starts
    // it as Spacewar, the identity a fix would have given it. No files are written.
    async function setOnlineRoute(on) {
        if (onlineBusy) return;
        onlineBusy = true;
        if (onlineStatus) {
            onlineStatus.hidden = false;
            onlineStatus.style.color = '#acb2b8';
            onlineStatus.textContent = 'Saving…';
        }
        const requestedApp = appID;
        const reply = await request('onlinefix-route', null, gameName(), null, on);
        onlineBusy = false;
        if (requestedApp !== appID || !onlineRoot) return;
        if (reply.error) {
            if (onlineStatus) {
                onlineStatus.style.color = '#e8a54b';
                onlineStatus.textContent = 'Could not route it: ' + reply.error;
            }
            return;
        }
        await loadOnlineFix();
        if (onlineStatus) {
            onlineStatus.style.color = '#a4d007';
            onlineStatus.hidden = false;
            onlineStatus.textContent = reply.message || (on
                ? 'This game now starts as Spacewar (480).'
                : 'This game now starts as its own AppID.');
        }
    }
    // `confirmed` is set when the player already said to install a fix the app
    // warned them about, so it does not ask twice.
    async function installOnlineFix(folderName, confirmed) {
        if (onlineBusy) return;
        // An unpatchable native Mac build switches Steam to the Windows version;
        // a patchable one goes straight through the normal native patch install.
        if (onlineNative && !onlineMacPatchable) {
            await switchToWindowsBuild();
            return;
        }
        if (!onlineButton) return;
        onlineBusy = true;
        const requestedApp = appID;
        const wasDisabled = onlineButton.disabled;
        onlineButton.disabled = true;
        clearOnlineChoices();
        onlineStatus.hidden = false;
        onlineStatus.style.color = '#acb2b8';
        window.__macsteamOnlineFix?.reset();
        showOnlineInstallGuard();
        // The probe already found this game's uploads folder on online-fix.me.
        // Hand it to the installer so it downloads straight away instead of
        // searching the site all over again.
        const detectedFolder = folderName
            || ((onlineScan && onlineScan.state === 'available' && onlineScan.folder)
                ? onlineScan.folder : '');
        onlineFixStep(detectedFolder
            ? `Installing OnlineFix from “${detectedFolder}”…`
            : (confirmed
                ? 'Downloading and installing the OnlineFix… this can take a minute.'
                : 'Starting the OnlineFix install…'));
        const reply = await request('onlinefix-install', null, gameName(), detectedFolder, confirmed);
        onlineBusy = false;
        // The install request is terminal even if a delayed progress event from
        // the handoff arrives before or after the next status fetch.
        onlineInstallTerminal = true;
        if (requestedApp !== appID || !onlineRoot) return;
        // The fix may not work: say why, and install only if the player still wants it.
        if (reply.confirmation) {
            clearOnlineInstallGuard();
            hideOnlineProgress();
            onlineButton.disabled = wasDisabled;
            onlineStatus.style.color = '#e8a54b';
            onlineStatus.textContent = reply.confirmation;
            showConfirmCheckbox(onlineStatus);
            return;
        }
        if (reply.error) {
            clearOnlineInstallGuard();
            hideOnlineProgress();
            onlineButton.disabled = wasDisabled;
            onlineStatus.style.color = '#e8a54b';
            onlineStatus.textContent = 'OnlineFix failed — ' + reply.error;
            return;
        }
        // Several uploads folders look like this game: ask here, not in the app.
        if (Array.isArray(reply.choices) && reply.choices.length) {
            clearOnlineInstallGuard();
            hideOnlineProgress();
            onlineButton.disabled = wasDisabled;
            onlineStatus.style.color = '#acb2b8';
            onlineStatus.textContent = reply.message || 'Pick the right match.';
            renderOnlineChoices(reply.choices, confirmed);
            return;
        }
        // A native build: the page switches Steam to NotProton and starts the Windows
        // download, so the fix has a folder it can work in.
        if (reply.windowsBuild) {
            clearOnlineInstallGuard();
            hideOnlineProgress();
            void switchToWindowsBuild();
            return;
        }
        clearOnlineInstallGuard();
        // The fix is in place now: ask for the fresh status rather than re-rendering
        // the flags from before the install. The install already ran with no window;
        // the card only reports the outcome.
        await loadOnlineFix();
        onlineInstallTerminal = true;
        setOnlineProgress(1);
        onlineStatus.style.color = '#a4d007';
        onlineStatus.hidden = false;
        onlineStatus.textContent = reply.message || 'OnlineFix installed.';
        if (onlineNote) onlineNote.hidden = true;
    }
    // A game added while Steam runs only gets its achievement list the next time
    // the client starts, so the card offers to do that here and open the game's
    // library page once Steam is back.
    // MacGameFix: a card of its own, only for the games it carries something for.
    function removeMacGameFix() {
        mgfRoot?.remove();
        mgfRoot = null;
        mgfStatusLine = null;
        mgfNote = null;
        mgfSignature = '';
    }
    function renderMacGameFix(result) {
        if (!root?.isConnected) return;
        const fix = result && result.present ? result : null;
        const recomp = result && result.recomp ? result.recomp : null;
        if (!fix && !recomp) {
            removeMacGameFix();
            return;
        }
        const signature = JSON.stringify({
            fix: fix ? [fix.title, fix.state, !!fix.installed, fix.blocked || ''] : null,
            recomp: recomp ? [recomp.title, !!recomp.installed, recomp.version || ''] : null,
        });
        // The same card, still saying the same thing: keep it (and its buttons)
        // rather than rebuilding under the pointer.
        if (mgfRoot?.isConnected && signature === mgfSignature) {
            if (mgfNote && result.message) mgfNote.textContent = result.message;
            return;
        }
        removeMacGameFix();
        mgfSignature = signature;
        mgfRoot = document.createElement('div');
        mgfRoot.id = 'macsteam-macgamefix';
        mgfRoot.className = 'game_area_purchase_game';
        const title = document.createElement('h2');
        title.className = 'title';
        title.textContent = 'Fix it with MacGameFix';
        const badge = document.createElement('span');
        badge.textContent = 'MacGameFix';
        badge.style.cssText = 'display:inline-block;margin-left:6px;padding:2px 8px;border:1px solid rgba(198,212,223,.28);border-radius:999px;color:#c6d4df;font-size:.72em;line-height:1.4;vertical-align:2px';
        title.appendChild(badge);
        mgfRoot.appendChild(title);

        const row = document.createElement('div');
        row.style.cssText = 'display:flex;align-items:center;justify-content:space-between;gap:12px;padding:8px 0';
        const info = document.createElement('div');
        const name = document.createElement('div');
        name.textContent = (fix ? fix.title : recomp.title);
        name.style.cssText = 'color:#fff;font-size:14px';
        info.appendChild(name);
        // What the fix is for, in the installer's own words: the symptom is the
        // part a player recognises, not the fix's name.
        if (fix && fix.symptom) {
            const symptom = document.createElement('div');
            symptom.textContent = fix.symptom;
            symptom.style.cssText = 'color:#acb2b8;font-size:12px;margin-top:2px;max-width:520px';
            info.appendChild(symptom);
        }
        if (recomp && recomp.summary && !fix) {
            const summary = document.createElement('div');
            summary.textContent = recomp.summary;
            summary.style.cssText = 'color:#acb2b8;font-size:12px;margin-top:2px;max-width:520px';
            info.appendChild(summary);
        }
        const actions = document.createElement('div');
        actions.style.cssText = 'white-space:nowrap';
        if (fix) {
            const label = fix.installed ? 'Remove fix' : 'Install fix';
            const button = actionButton(label, () => mgfRun(fix.installed ? 'mgf-remove' : 'mgf-install'));
            button.className = fix.installed ? 'btn_grey_steamui btn_small' : 'btn_green_steamui btn_medium';
            if (fix.blocked) {
                button.disabled = true;
                button.title = fix.blocked;
            } else {
                button.title = (fix.installed
                    ? 'Take the fix out and put the game\'s own files back.'
                    : 'Puts the fix in place. Nothing in CrossOver changes.')
                    + (fix.usesRows
                        ? '\n\nIt is switched on in NotProton\'s launch options, which Steam writes over '
                          + 'while it runs: Steam quits for a moment and starts again with the fix in place.'
                        : '');
            }
            actions.appendChild(button);
        }
        if (recomp) {
            const button = actionButton(recomp.installed ? 'Recomp again' : 'Recomp', () => mgfRun('mgf-recomp'));
            button.className = 'btn_grey_steamui btn_small';
            button.title = recomp.summary + '\n\nOpens its installer, which builds the game from the copy you own.';
            actions.appendChild(button);
        }
        const open = actionButton('Open macSteam', () => { void request('mgf-open'); });
        open.className = 'btn_grey_steamui btn_small';
        open.title = 'Show this game in macSteam\'s Game Fixes page.';
        actions.appendChild(open);
        row.append(info, actions);
        mgfRoot.appendChild(row);

        // How the fix stands, in the same words the app's page uses.
        mgfStatusLine = document.createElement('div');
        mgfStatusLine.setAttribute('role', 'status');
        mgfStatusLine.setAttribute('aria-live', 'polite');
        mgfStatusLine.style.cssText = 'font-size:12px;margin-top:6px;max-width:560px;line-height:1.45';
        if (fix) {
            mgfStatusLine.style.color = fix.blocked ? '#e8a54b'
                : fix.installed ? '#a4d007' : '#acb2b8';
            // MacGameFix's own word for the state ("Installed", "Not installed",
            // "An older build of the fix is in place..."), then where it goes.
            mgfStatusLine.textContent = fix.blocked
                ? fix.blocked
                : (fix.state || (fix.installed ? 'Installed' : 'Not installed'))
                    + (fix.usesRows
                        ? ' — its place is NotProton\'s launch options, so changing it needs Steam closed for a moment.'
                        : ' — beside the game, in its own folder.');
        } else if (recomp) {
            mgfStatusLine.style.color = recomp.installed ? '#a4d007' : '#acb2b8';
            mgfStatusLine.textContent = recomp.installed
                ? 'Built on this Mac' + (recomp.version ? ' (' + recomp.version + ')' : '') + '.'
                : 'Not built yet' + (recomp.version ? '; installer ' + recomp.version : '') + '.';
        }
        mgfRoot.appendChild(mgfStatusLine);
        mgfNote = document.createElement('div');
        mgfNote.style.cssText = 'font-size:12px;color:#a4d007;margin-top:6px;max-width:560px;line-height:1.45';
        mgfNote.hidden = !(result && result.message);
        if (result && result.message) mgfNote.textContent = result.message;
        mgfRoot.appendChild(mgfNote);
        // The installer's own instructions, when the fix has some.
        if (fix && fix.instructions) {
            const more = document.createElement('details');
            more.style.cssText = 'font-size:12px;color:#acb2b8;margin-top:6px;max-width:560px;line-height:1.45';
            const summary = document.createElement('summary');
            summary.textContent = 'Special instructions';
            summary.style.cssText = 'cursor:pointer;color:#66c0f4';
            const body = document.createElement('div');
            body.textContent = fix.instructions;
            body.style.cssText = 'white-space:pre-wrap;margin-top:4px';
            more.append(summary, body);
            mgfRoot.appendChild(more);
        }
        (onlineRoot?.isConnected ? onlineRoot : (fixesRoot?.isConnected ? fixesRoot : root)).after(mgfRoot);
    }
    async function loadMacGameFix() {
        if (mgfBusy || mgfLoading) return;
        mgfLoading = true;
        const requestedApp = appID;
        const result = await request('mgf');
        mgfLoading = false;
        if (requestedApp !== appID) return;
        if (result.error) {
            removeMacGameFix();
            return;
        }
        renderMacGameFix(result);
    }
    async function mgfRun(action) {
        if (mgfBusy) return;
        mgfBusy = true;
        if (mgfStatusLine) {
            mgfStatusLine.hidden = false;
            mgfStatusLine.style.color = '#acb2b8';
            mgfStatusLine.textContent = action === 'mgf-recomp'
                ? 'Getting its installer…'
                : action === 'mgf-remove' ? 'Taking the fix out…' : 'Installing the fix…';
        }
        const requestedApp = appID;
        const result = await request(action);
        mgfBusy = false;
        if (requestedApp !== appID) return;
        if (result.error) {
            if (mgfStatusLine) {
                mgfStatusLine.style.color = '#e8a54b';
                mgfStatusLine.textContent = 'MacGameFix could not do it: ' + result.error;
            }
            return;
        }
        if (result.restarting) {
            // Steam is about to quit and come back with the fix in place; this page
            // goes with it, so say what is happening and stop.
            if (mgfStatusLine) {
                mgfStatusLine.style.color = '#acb2b8';
                mgfStatusLine.textContent = result.message || 'Quitting Steam to change this fix…';
            }
            if (mgfNote) {
                mgfNote.hidden = false;
                mgfNote.textContent = 'Steam restarts on its own; this page comes back with the fix.';
            }
            return;
        }
        // Answer with the whole state again: the buttons change with it.
        mgfSignature = '';
        renderMacGameFix(result);
    }
    async function openLibrary(label) {
        if (openingLibrary) return;
        openingLibrary = true;
        if (libraryButton) libraryButton.disabled = true;
        if (label) label.textContent = 'Opening in Library…';
        message.hidden = false;
        message.style.color = '#acb2b8';
        message.textContent = "Opening this game's library page in Steam…";
        const reply = await request('open-library', null, gameName());
        openingLibrary = false;
        if (libraryButton) libraryButton.disabled = false;
        if (label) label.textContent = 'Open in Library';
        if (reply && reply.error) {
            message.style.color = '#e8a54b';
            message.textContent = `Could not open the library — ${reply.error}`;
        } else {
            message.style.color = '#acb2b8';
            message.textContent = "Opened this game's library page in Steam.";
        }
    }
    async function restartSteam(label) {
        if (restarting) return;
        restarting = true;
        if (restartSteamButton) restartSteamButton.disabled = true;
        if (label) label.textContent = 'Restarting Steam…';
        message.hidden = false;
        message.style.color = '#acb2b8';
        message.textContent = 'Restarting Steam. It drops the removed game from your library when it comes back.';
        const reply = await request('restart-plain', null, gameName());
        // The page normally goes away with Steam; if it did not, undo the state.
        restarting = false;
        if (restartSteamButton) restartSteamButton.disabled = false;
        if (label) label.textContent = 'Restart Steam';
        if (reply && reply.error) {
            message.style.color = '#e8a54b';
            message.textContent = `Could not restart Steam — ${reply.error}`;
        }
    }
    // Takes the game out of macSteam's config, so Steam stops showing it as
    // macSteam's and drops it from the library on the next refresh.
    async function removeGame() {
        if (busy) return;
        // Belt and braces: the button is hidden for an owned game, but a real
        // licence is never worth finding out about the hard way.
        if (await pageOwnsGame(appID)) {
            owned = true;
            render();
            return;
        }
        busy = true;
        if (removeButton) removeButton.disabled = true;
        render();
        const requestedApp = appID;
        const result = await request('remove');
        if (requestedApp !== appID) return;
        busy = false;
        if (removeButton) removeButton.disabled = false;
        message.hidden = false;
        if (result.error) {
            message.style.color = '#e8a54b';
            message.textContent = 'Could not remove it — ' + result.error;
        } else {
            configured = false;
            removedNow = true;
            resultReady = !!result.ready;
            state = result.installed ? 'installed' : result.ready ? 'ready' : 'add';
            message.style.color = '#acb2b8';
            message.textContent = 'Removed from macSteam. Restart Steam so it drops from your library.';
        }
        render();
    }
    async function clicked(event) {
        event.preventDefault();
        event.stopImmediatePropagation();
        if (busy) return;
        if (state === 'ready') {
            resultReady = true;
            // The card may have been built while Steam was still finishing an
            // install. Check again before handing over to steam://install: for a
            // game that is already on disk (including a family-shared copy with
            // an update required) that URL starts a fresh download.
            busy = true;
            render();
            const latest = await request('status', null, gameName());
            busy = false;
            if (latest && latest.installed) {
                configured = !!(latest.configured || latest.ready);
                state = 'installed';
                render();
                return;
            }
            if (latest && latest.error) {
                message.hidden = false;
                message.style.color = '#e8a54b';
                message.textContent = latest.error;
                render();
                return;
            }
            // Steam handles its own installation dialog and library location selection.
            location.href = `steam://install/${appID}`;
            return;
        }
        busy = true;
        message.textContent = '';
        render();
        const requestedApp = appID;
        const result = await request('add');
        if (requestedApp !== appID) return;
        busy = false;
        if (result.installed) {
            resultReady = !!result.ready;
            // The click may have been the first status check that knew the
            // title. The game was already on disk, so install() returned
            // without a download; show that instead of asking to try again.
            state = 'installed';
            configured = !!(result.configured || result.ready);
            steamOwned = false;
            removedNow = false;
            message.textContent = '';
        } else if (result.steamOwned && !(result.configured || result.ready)) {
            state = 'add';
            resultReady = false;
            configured = false;
            steamOwned = true;
            removedNow = false;
            message.textContent = result.error || 'Already in your Steam library.';
            message.style.color = '#acb2b8';
        } else if (result.ready || result.configured) {
            state = result.ready ? 'ready' : 'add';
            resultReady = !!result.ready;
            configured = !!(result.configured || result.ready);
            steamOwned = false;
            removedNow = false;
            message.textContent = "Added to your library. Open in Library when you are ready to play.";
            message.style.color = '#a4d007';
        } else {
            state = 'add';
            resultReady = false;
            steamOwned = !!(result.steamOwned && !configured);
            message.textContent = result.error || 'Steam has not confirmed the library refresh. Try again.';
            message.style.color = '#acb2b8';
        }
        render();
    }
    // Steam's .btn_green_steamui paints its green gradient and sizes the
    // label on the button's inner span. Both actions use that exact Steam
    // markup and style; keep the library action's outer wrapper aligned with
    // Install as Steam's own adjacent actions are.
    function ensureRestartButtonStyle() {
        if (document.getElementById('macsteam-restart-btn-style')) return;
        const style = document.createElement('style');
        style.id = 'macsteam-restart-btn-style';
        style.textContent =
            '.macsteam-restart-btn{background:rgba(103,112,123,.55)!important;' +
            'color:#dcdedf!important;text-shadow:none!important}' +
            '.macsteam-restart-btn:hover{background:#5c7080!important;color:#fff!important}' +
            '#macsteam-hubcap-purchase .btn_addtocart>button.macsteam-library-action{' +
                'display:inline-block;padding:1px!important;vertical-align:top!important;}' +
            '#macsteam-hubcap-purchase .btn_addtocart>button.macsteam-library-action>span{' +
                'box-sizing:border-box!important;padding:0 22px!important;}';
        document.head.appendChild(style);
    }
    function mount() {
        const match = location.pathname.match(/^\/app\/([1-9][0-9]*)(?:\/|$)/);
        const id = match ? Number(match[1]) : 0;
        const nextApp = Number.isSafeInteger(id) && id <= 2147483647 ? id : 0;
        if (nextApp !== appID) {
            root?.remove();
            root = null;
            buttonHost = null;
            libraryButton = null;
            restartSteamButton = null;
            removeButton = null;
            configured = false;
            resultReady = false;
            openingLibrary = false;
            restarting = false;
            removedNow = false;
            removeFixes();
            removeOnlineFix();
            removeMacGameFix();
            mgfBusy = false;
            mgfLoading = false;
            onlineFixInstalled = false;
            fixBusy = false;
            onlineBusy = false;
            fixLoading = false;
            onlineLoading = false;
            onlineConfirmed = false;
            onlineGdk = false;
            onlineFree = false;
            onlineOverlay = false;
            onlineNative = false;
            onlineMacPatchable = false;
            onlineWaitingForWindows = false;
            onlineNativeTool = '';
            onlineRouteInstalled = false;
            onlineProbeCache.clear();
            onlineVerdictRetry?.remove();
            onlineScan = { state: 'checking', available: false, gdk: false,
                           message: '', folder: '' };
            onlineProbeName = '';
            onlineProbeForceQueued = false;
            onlineGameName = '';
            onlineVerdictNode = null;
            onlineNativeWarning = null;
            onlineRouteRow = null;
            onlineConfirmRow = null;
            onlineInstallTerminal = false;
            onlineNativePoll = 0;
            onlineReroute?.remove();
            onlineReroute = null;
            if (onlineNativeTimer) {
                clearTimeout(onlineNativeTimer);
                onlineNativeTimer = null;
            }
            owned = false;
            steamOwned = false;
            freeGame = false;
            appID = nextApp;
            busy = false;
            state = 'checking';
        }
        if (!appID) return;
        // The card belongs at the top of the purchase block, right above the
        // editions and price rows. Steam often adds that block after the title, so a
        // card mounted during the fallback has to be moved once the block appears.
        // (The :not() guards keep our own cards from being picked as the host.)
        let host = document.querySelector('#game_area_purchase, .game_area_purchase, .game_area_purchase_game_wrapper, .game_area_purchase_game:not(#macsteam-hubcap-purchase):not(#macsteam-fixes)');
        let after = false;
        if (!host) {
            const header = document.querySelector('#game_highlights, .apphub_HomeHeaderContent, .page_title_area');
            if (header) { host = header; after = true; }
        }
        if (!host) host = document.querySelector('.page_content');
        if (!host) return;
        if (root) {
            const settled = after ? root.previousElementSibling === host
                                   : root.parentElement === host && host.firstElementChild === root;
            if (!settled) {
                if (after) host.after(root); else host.prepend(root);
            }
            // A different app is handled above by resetting the card, which
            // mounts it anew below. The same app's card is already loaded; DOM
            // mutations from Steam (or from our own updates) must not refetch it.
            return;
        }
        root = document.createElement('div');
        root.id = 'macsteam-hubcap-purchase';
        root.className = 'game_area_purchase_game';
        const title = document.createElement('h2');
        title.className = 'title';
        titlePrefix = document.createTextNode('Add to library with ');
        const brand = document.createElement('span');
        brandSpan = brand;
        brand.textContent = 'macSteam';
        brand.style.cssText = 'display:inline-block;margin-left:6px;padding:2px 8px;border:1px solid rgba(198,212,223,.28);border-radius:999px;color:#c6d4df;font-size:.72em;line-height:1.4;vertical-align:2px';
        title.append(titlePrefix, brand);
        const actions = document.createElement('div');
        actions.className = 'game_purchase_action';
        const background = document.createElement('div');
        background.className = 'game_purchase_action_bg';
        const buttonContainer = document.createElement('div');
        buttonContainer.className = 'btn_addtocart';
        buttonHost = buttonContainer;
        button = document.createElement('button');
        button.type = 'button';
        button.className = 'btn_green_steamui btn_medium';
        button.style.cssText = 'border:0;cursor:pointer;font:inherit';
        button.appendChild(document.createElement('span'));
        button.addEventListener('click', clicked);
        message = document.createElement('div');
        message.setAttribute('role', 'status');
        message.setAttribute('aria-live', 'polite');
        message.style.cssText = 'font-size:12px;color:#acb2b8;margin-top:8px;max-width:75%;white-space:pre-line';
        buttonContainer.appendChild(button);
        // Opening the library page does not quit or relaunch Steam. Build it
        // from the same green Steam markup as Install, not the grey Remove
        // button. Give it wider side padding in Steam's span styling so its
        // longer label fits at the same height without a custom fixed width.
        ensureRestartButtonStyle();
        libraryButton = document.createElement('button');
        libraryButton.type = 'button';
        libraryButton.className = button.className + ' macsteam-library-action';
        libraryButton.style.cssText = button.style.cssText
            + ';margin-left:2px;overflow:visible;max-width:none;';
        const libraryLabel = document.createElement('span');
        libraryLabel.textContent = 'Open in Library';
        libraryButton.appendChild(libraryLabel);
        const clickLibrary = event => {
            event.preventDefault();
            event.stopImmediatePropagation();
            void openLibrary(libraryLabel);
        };
        libraryButton.addEventListener('click', clickLibrary);
        libraryButton.addEventListener('mousedown', event => event.stopPropagation());
        libraryButton.style.display = 'none';
        libraryButton.title = "Open this game's library page in Steam";
        buttonContainer.appendChild(libraryButton);
        // A game macSteam put in the library can be taken back out here, the same
        // way the macSteam app's own Remove does it.
        removeButton = actionButton('Remove from Steam', () => { void removeGame(); });
        removeButton.style.marginLeft = '0';
        removeButton.style.marginTop = '0';
        removeButton.style.display = 'none';
        // After a removal, Steam keeps showing the title until its client starts
        // again. This button does that plain restart.
        restartSteamButton = document.createElement('button');
        restartSteamButton.type = 'button';
        restartSteamButton.className = button.className + ' macsteam-restart-btn';
        restartSteamButton.style.cssText =
            'border:0;cursor:pointer;font:inherit;margin-left:0;margin-top:0';
        const restartLabel = document.createElement('span');
        restartLabel.textContent = 'Restart Steam';
        restartSteamButton.appendChild(restartLabel);
        restartSteamButton.style.display = 'none';
        restartSteamButton.title = 'Restart Steam so it drops the removed game from your library';
        restartSteamButton.addEventListener('mousedown', event => event.stopPropagation());
        restartSteamButton.addEventListener('click', event => {
            event.preventDefault();
            event.stopImmediatePropagation();
            void restartSteam(restartLabel);
        });
        const footer = document.createElement('div');
        footer.style.cssText = 'display:flex;align-items:center;gap:8px;margin-top:8px;flex-wrap:wrap';
        footer.append(removeButton, restartSteamButton);
        background.appendChild(buttonContainer);
        actions.appendChild(background);
        root.append(title, message, actions, footer);
        if (after) host.after(root); else host.prepend(root);
        render();
        if (!busy) void refresh();
        void loadFixes();
        void loadOnlineFix();
        void loadMacGameFix();
    }
    new MutationObserver(() => {
        // mount() only repositions an existing card for the same app; it must not
        // refetch status/fixes/probe on every DOM mutation or the card loops.
        mount();
        if (!appID || !root?.isConnected) return;
        // The store may replace the title after the card first mounted. Check
        // the title that is now on the page, not a stale placeholder heading.
        if (gameName() !== onlineGameName) ensureOnlineProbe(gameName());
    }).observe(document, { childList: true, characterData: true, subtree: true });
    window.addEventListener('popstate', mount);
    // Returning from Steam's install dialog (or an uninstall) must update the card.
    window.addEventListener('focus', () => {
        if (!appID || !root?.isConnected) return;
        if (!busy) void refresh();
        // The game may have been updated, uninstalled or wiped while the user was away.
        if (!fixBusy) void loadFixes();
        if (!onlineBusy) void loadOnlineFix();
        if (gameName() !== onlineGameName) ensureOnlineProbe(gameName());
    });
    window.navigation?.addEventListener('currententrychange', mount);
    mount();
})();
