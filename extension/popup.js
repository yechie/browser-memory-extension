const api = globalThis.browser ?? globalThis.chrome;
const REFRESH_MS = 2000;
const MAX_ROWS = 14;
const $ = (id) => document.getElementById(id);

function fmt(bytes) {
    if (bytes == null) return "—";
    const gb = bytes / 1024 ** 3;
    if (gb >= 1) return `${gb.toFixed(gb >= 10 ? 1 : 2)} GB`;
    return `${Math.round(bytes / 1024 ** 2)} MB`;
}

function prettyName(p) {
    if (p.kind !== "Helper") return p.kind;
    return p.name.replace(/^com\.apple\.(Safari|WebKit)\./, "").replace(/\.xpc$/, "");
}

// Small DOM helper (no innerHTML, which store reviewers flag).
function el(tag, className, ...children) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    node.append(...children);
    return node;
}

function svgEl(tag, attrs) {
    const node = document.createElementNS("http://www.w3.org/2000/svg", tag);
    for (const [k, v] of Object.entries(attrs)) node.setAttribute(k, v);
    return node;
}

function showNotice(text) {
    $("notice").hidden = !text;
    $("notice").textContent = text || "";
}

function send(message) {
    if (globalThis.browser) return browser.runtime.sendMessage(message);
    return new Promise((resolve, reject) => chrome.runtime.sendMessage(message, (reply) =>
        chrome.runtime.lastError ? reject(new Error(chrome.runtime.lastError.message)) : resolve(reply)));
}

// Safari serves extension pages from safari-web-extension://; Orion and Chrome use chrome-extension://, Firefox (and Orion) moz-extension://.
// Which build target to suggest when the native host is missing.
function hostBrowser() {
    const ua = navigator.userAgent;
    if (/Firefox\//.test(ua)) return "firefox";
    if (/Chrome\//.test(ua)) return "chrome";
    return "orion";
}

function usesNativeHost() {
    return location.protocol !== "safari-web-extension:";
}

function renderSnapshot(snap, tabCount) {
    const { browser: target, system, processes } = snap;
    $("label").textContent = `${target.name} is using`;
    $("legend-browser").textContent = target.name;

    if (!snap.perProcessAvailable) {
        $("total").textContent = "—";
        $("meta").textContent = target.running === false ? `${target.name} process not found` : "Per-process memory unavailable";
        showNotice(`Couldn't read ${target.name}'s processes. For Safari, rebuild with the entitlements in native/Extension.entitlements.`);
    } else {
        $("total").textContent = fmt(target.totalBytes);
        const webContent = processes.filter((p) => p.kind === "Web Content").length;
        const parts = [`${webContent} web content process${webContent === 1 ? "" : "es"}`];
        if (tabCount != null) parts.push(`${tabCount} tab${tabCount === 1 ? "" : "s"}`);
        $("meta").textContent = parts.join(" · ");
        showNotice(snap.attributedByResponsiblePid ? "" :
            `Could not attribute WebKit processes to ${target.name}, so the total may include other WebKit apps (Mail, etc.).`);
    }

    // System bar
    const total = system.totalBytes || 1;
    const used = system.usedBytes ?? 0;
    const browserBytes = snap.perProcessAvailable ? Math.min(target.totalBytes, used) : 0;
    $("seg-safari").style.width = `${(browserBytes / total) * 100}%`;
    $("seg-other").style.width = `${(Math.max(used - browserBytes, 0) / total) * 100}%`;
    $("sys-text").textContent = `${fmt(used)} of ${fmt(total)} used`;

    // Process list
    $("proc-count").textContent = `${processes.length} total`;
    const max = processes[0]?.bytes || 1;
    const list = $("processes");
    list.replaceChildren(
        ...processes.slice(0, MAX_ROWS).map((p) => {
            const fill = el("div");
            fill.style.width = `${(p.bytes / max) * 100}%`;
            return el("li", "",
                el("span", "name", prettyName(p), el("span", "pid", String(p.pid))),
                el("span", "bytes", fmt(p.bytes)),
                el("div", "bar", fill));
        })
    );
    if (processes.length > MAX_ROWS) {
        const rest = processes.slice(MAX_ROWS);
        const li = document.createElement("li");
        li.className = "more";
        li.textContent = `+${rest.length} more (${fmt(rest.reduce((s, p) => s + p.bytes, 0))})`;
        list.append(li);
    }
}

function renderTrend(history) {
    const points = history.map((h) => ({ t: h.t, v: h.total ?? h.safari })).filter((h) => h.v > 0);
    if (points.length < 2) { $("trend-card").hidden = true; return; }
    $("trend-card").hidden = false;

    const W = 300, H = 56, pad = 3;
    const t0 = points[0].t, t1 = points[points.length - 1].t;
    const values = points.map((p) => p.v);
    const lo = Math.min(...values), hi = Math.max(...values);
    const span = hi - lo || hi * 0.1 || 1;
    const x = (t) => ((t - t0) / (t1 - t0 || 1)) * W;
    const y = (v) => H - pad - ((v - lo) / span) * (H - pad * 2);

    const line = points.map((p) => `${x(p.t).toFixed(1)},${y(p.v).toFixed(1)}`).join(" ");
    $("trend").replaceChildren(
        svgEl("polygon", { class: "area", points: `0,${H} ${line} ${W},${H}` }),
        svgEl("polyline", { class: "line", points: line }));
    $("trend-range").textContent = `${fmt(lo)} – ${fmt(hi)}`;
}

async function refresh() {
    try {
        const [result, tabs, history] = await Promise.all([
            send({ type: "sample" }),
            Promise.resolve(api.tabs?.query({})).catch(() => null),
            send({ type: "history" }),
        ]);
        if (result?.error) throw new Error(result.error);
        renderSnapshot(result.snapshot, tabs ? tabs.length : null);
        renderTrend(history || []);
    } catch (err) {
        $("meta").textContent = "Could not read memory";
        const hint = !usesNativeHost()
            ? "Make sure the Browser Memory app has been opened at least once."
            : `Install the native host with ./scripts/build.sh ${hostBrowser()}, then reload the extension.`;
        showNotice(`Native helper error: ${err.message || err}. ${hint}`);
    }
}

refresh();
setInterval(refresh, REFRESH_MS);
