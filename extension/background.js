// Background script (shared by Safari and Orion): asks the native side for a
// memory snapshot, keeps a short history (one sample per minute, last 2 hours)
// and shows the browser's current total on the toolbar badge.

const api = globalThis.browser ?? globalThis.chrome;
const action = api.action ?? api.browserAction;   // MV3 (Safari) / MV2 (Orion)

// Orion looks this name up in ~/Library/Application Support/Orion/NativeMessagingHosts/.
// Safari ignores it and talks to the extension's containing app instead.
const NATIVE_HOST = "local.browsermemory.host";

const HISTORY_KEY = "history";
const HISTORY_MAX = 120;          // samples
const HISTORY_MIN_GAP = 55_000;   // ms between stored samples
const ALARM = "sample";

async function nativeSnapshot() {
    const snap = await api.runtime.sendNativeMessage(NATIVE_HOST, { command: "memory" });
    if (!snap || snap.ok === false) throw new Error(snap?.error || "No response from native side");
    return snap;
}

function badgeText(bytes) {
    const gb = bytes / 1024 ** 3;
    if (gb >= 10) return `${Math.round(gb)}G`;
    if (gb >= 1) return `${gb.toFixed(1)}G`;
    return `${Math.round(bytes / 1024 ** 2)}M`;
}

// Load level from the browser's share of the Mac's memory. The badge takes the
// level's colour; the toolbar icon lights 1, 2 or 3 of its bars in that colour.
const LEVELS = {
    low:  { color: "#2f7d4f" },
    mid:  { color: "#e8a200" },
    high: { color: "#d93025" },
};

function loadLevel(snap) {
    const share = snap.browser.totalBytes / (snap.system.totalBytes || Infinity);
    return share > 0.5 ? "high" : share > 0.3 ? "mid" : "low";
}

// Safari draws toolbar icons in monochrome (and ignores badge colours), so it
// gets a glyph whose solid bars show the level instead of colour. Orion is also
// WebKit-based and gets the same treatment; like the popup, anything that is not
// Firefox or Chromium is taken to be WebKit.
const UA = globalThis.navigator?.userAgent ?? "";
const IS_WEBKIT = globalThis.location?.protocol === "safari-web-extension:"
    || !/Firefox\/|Chrome\//.test(UA);

function iconPaths(level) {
    const base = IS_WEBKIT ? "toolbar-safari" : "toolbar";
    const name = level ? `${base}-${level}` : base;
    return { 16: `images/${name}-16.png`, 32: `images/${name}-32.png` };
}

let shownIcon;   // avoid resetting the same icon every minute
let shownBadge = "";

// Set the badge globally and on every open tab. Safari does not always show a
// global badge (after a restart it stays hidden until the button is clicked),
// but it does show a tab's own badge. Listing tabs needs no "tabs" permission
// because only their ids are used.
async function applyBadge(text) {
    try { await action.setBadgeText({ text }); } catch (_) { /* cosmetic */ }
    if (!IS_WEBKIT || !api.tabs?.query) return;
    let tabs = [];
    try { tabs = await api.tabs.query({}); } catch (_) { return; }
    await Promise.all(tabs.map((tab) =>
        action.setBadgeText({ text, tabId: tab.id }).catch(() => {})));
}

// Safari also clears badges when the window, tab or page changes (the icon
// survives). Put the last text back then.
async function restoreBadge() {
    // Nothing remembered (the background script was unloaded and restarted):
    // take a fresh sample, which sets the badge.
    if (!shownBadge) { sampleSoon(500); return; }
    await applyBadge(shownBadge);
}

async function updateBadge(snap) {
    const level = snap.perProcessAvailable ? loadLevel(snap) : null;
    shownBadge = level ? badgeText(snap.browser.totalBytes) : "";
    await applyBadge(shownBadge);
    try {
        if (level && action.setBadgeBackgroundColor) {
            await action.setBadgeBackgroundColor({ color: LEVELS[level].color });
        }
    } catch (_) { /* badge is cosmetic */ }
    try {
        if (action.setIcon && shownIcon !== level) {
            await action.setIcon({ path: iconPaths(level) });
            shownIcon = level;
        }
    } catch (_) { /* icon is cosmetic */ }
}

async function record(snap) {
    if (!snap.perProcessAvailable) return;
    const { [HISTORY_KEY]: history = [] } = await api.storage.local.get(HISTORY_KEY);
    const last = history[history.length - 1];
    if (last && snap.timestamp - last.t < HISTORY_MIN_GAP) return;
    history.push({ t: snap.timestamp, total: snap.browser.totalBytes, used: snap.system.usedBytes });
    await api.storage.local.set({ [HISTORY_KEY]: history.slice(-HISTORY_MAX) });
}

async function sample() {
    const snap = await nativeSnapshot();
    await Promise.all([updateBadge(snap), record(snap)]);
    return snap;
}

// Create the minute alarm if it is missing. Runs every time the background
// script loads: Safari does not reliably send onInstalled/onStartup.
async function ensureAlarm() {
    try {
        if (await api.alarms.get(ALARM)) return;
    } catch (_) { /* fall through and create it */ }
    api.alarms.create(ALARM, { periodInMinutes: 1 });
}

// Re-sample shortly after tab activity, so the badge and icon follow new tabs
// instead of waiting for the next minute. Bursts of events collapse into one sample.
let pending;
function sampleSoon(delayMs) {
    clearTimeout(pending);
    pending = setTimeout(() => sample().catch(() => {}), delayMs);
}

api.runtime.onInstalled.addListener(() => { ensureAlarm(); sampleSoon(0); });
api.runtime.onStartup.addListener(() => { ensureAlarm(); sampleSoon(0); });
api.alarms.onAlarm.addListener((alarm) => { if (alarm.name === ALARM) sample().catch(() => {}); });

// Tab events need no "tabs" permission as long as URLs are not read.
// A new tab (e.g. a link opened in the background) loads without being viewed,
// and Safari may not report its loading progress. Follow its memory as it grows
// with a few samples over the next half minute; a newer tab restarts the series.
const NEW_TAB_SAMPLES_MS = [2000, 6000, 12000, 25000];
let newTabTimers = [];
function sampleSeries() {
    newTabTimers.forEach(clearTimeout);
    newTabTimers = NEW_TAB_SAMPLES_MS.map((ms) => setTimeout(() => sample().catch(() => {}), ms));
}

api.tabs?.onCreated?.addListener(() => sampleSeries());
api.tabs?.onRemoved?.addListener(() => sampleSoon(2000));
api.tabs?.onUpdated?.addListener((id, change) => {
    restoreBadge();
    if (change.status === "complete") sampleSoon(1500);
});
api.tabs?.onActivated?.addListener(() => restoreBadge());

// Coming back to the browser from another app: show the badge again and refresh it.
api.windows?.onFocusChanged?.addListener((windowId) => {
    if (windowId === api.windows.WINDOW_ID_NONE) return;
    restoreBadge();
    sampleSoon(500);
});

// On load: sample now, then a few more times in case Safari's toolbar was not
// ready to show the first badge.
ensureAlarm();
sampleSoon(0);
sampleSeries();

api.runtime.onMessage.addListener((message, _sender, sendResponse) => {
    let work;
    if (message?.type === "sample") {
        work = sample().then(
            (snapshot) => ({ snapshot }),
            (error) => ({ error: String(error?.message || error) })
        );
    } else if (message?.type === "history") {
        work = api.storage.local.get(HISTORY_KEY).then((r) => r[HISTORY_KEY] || []);
    } else {
        return false;
    }
    // Reply through sendResponse as well as the returned promise, so this works
    // in both promise-style (Safari, Firefox) and callback-style messaging.
    work.then(sendResponse);
    return true;
});
