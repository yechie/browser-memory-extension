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

async function updateBadge(snap) {
    try {
        await action.setBadgeText({ text: snap.perProcessAvailable ? badgeText(snap.browser.totalBytes) : "" });
        if (action.setBadgeBackgroundColor) {
            const share = snap.browser.totalBytes / (snap.system.totalBytes || Infinity);
            const color = share > 0.5 ? "#d93025" : share > 0.3 ? "#e8a200" : "#2f7d4f";
            await action.setBadgeBackgroundColor({ color });
        }
    } catch (_) { /* badge is cosmetic */ }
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

function ensureAlarm() {
    api.alarms.create(ALARM, { periodInMinutes: 1 });
}

api.runtime.onInstalled.addListener(() => { ensureAlarm(); sample().catch(() => {}); });
api.runtime.onStartup.addListener(() => { ensureAlarm(); sample().catch(() => {}); });
api.alarms.onAlarm.addListener((alarm) => { if (alarm.name === ALARM) sample().catch(() => {}); });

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
