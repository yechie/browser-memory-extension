# Browser Memory: Safari, Orion, Chrome and Firefox extension

A toolbar extension that shows how much memory your browser is using:

<img src="docs/popup.png" width="340" alt="The Browser Memory popup in Safari: 3.84 GB in use, a bar comparing Safari with the Mac's 8 GB of memory, a trend line, and a list of Safari's processes with their memory use">

- **Badge** on the toolbar button with the current total (e.g. `4.2G`), green/amber/red by share of your Mac's RAM. The icon's bars light up to match: one green bar under 30%, two amber bars up to 50%, all three red above that. Safari always draws the badge red and the icon in monochrome, so there the level is shown by how many bars are solid; Orion, Chrome and Firefox show the colours. Updated every minute.
- **Popup** with the browser total, how it compares to your Mac's used and free memory, a 2-hour trend line, and a per-process breakdown (the browser itself, each Web Content process, GPU, Networking and helpers). Refreshes every 2 s while open.

The numbers are each process's *physical footprint*, the same number as Activity Monitor's Memory column.

## How it works

Browser extension APIs can't see process memory, so a small native program does the measuring and the extension asks it over **native messaging**. The JavaScript, the popup and the memory code are shared. Only the native "bridge" differs:

```
                      ┌─ Safari:                   SafariWebExtensionHandler.swift (app extension, sandboxed)  ┐
popup ─▶ background ──┤                                                                                        ├─▶ MemorySampler.swift
                      └─ Orion / Chrome / Firefox: browser-memory-host (stdio native host)                    ┘
```

[native/MemorySampler.swift](native/MemorySampler.swift) does four things:

1. It finds the browser's main process.
2. It attributes the browser's helper processes to it using the "responsible process" lookup that Activity Monitor also relies on. This keeps Mail and other WebKit apps out of the total.
   - Orion ships its own WebKit, so its helpers are named `com.apple.WebKit.WebContent.Orion` and so on.
   - Chrome gives every helper nearly the same name (`Google Chrome Helper (…)`), so each one is labeled from the flags it was launched with (`--type=renderer`, `--utility-sub-type=network…`). That splits them into Web Content, Extension, Graphics, Networking, Storage, Audio and Utility.
   - Firefox's helpers (`plugin-container`, `Firefox GPU Helper`) end their arguments with a process type: `tab`, `gpu`, `socket`, `rdd` or `utility`. Those become Web Content, Graphics, Networking, Media and Utility.
3. It reads each process's footprint with `proc_pid_rusage`.
4. It reads system-wide memory from `host_statistics64`.

**Sandboxing:** Safari extensions must be sandboxed, and the default sandbox blocks reading other processes' memory. [native/Extension.entitlements](native/Extension.entitlements) adds a read-only `process-info` exception, which is fine for personal or Developer ID builds but not for the Mac App Store. Orion, Chrome and Firefox don't sandbox native hosts, so ours needs no exception.

**One host for three browsers:** the same `browser-memory-host` serves Orion, Chrome and Firefox. It reports on whichever browser launched it, found by walking up its parent processes.

## Build (no Xcode needed)

```sh
./scripts/build.sh            # all browsers
./scripts/build.sh safari     # just Safari
./scripts/build.sh orion      # just Orion
./scripts/build.sh chrome     # just Chrome
./scripts/build.sh firefox    # just Firefox
```

Everything is compiled with the Command Line Tools (`swiftc`) and signed ad-hoc.

### Safari

The build installs `~/Applications/Browser Memory.app`. Then, in Safari:

1. **Settings → Advanced →** check **"Show features for web developers"**.
2. **Develop → Allow Unsigned Extensions** (asks for your password; **Safari resets this every time it quits**).
3. **Settings → Extensions →** enable **Browser Memory**.
4. If the button is hidden, use **View → Customize Toolbar**.

After you change the code, rerun the build, then turn the extension off and on (or restart Safari).

### Orion

The build:
- installs the native host at `~/Library/Application Support/BrowserMemory/browser-memory-host`;
- registers it in `~/Library/Application Support/Orion/NativeMessagingHosts/local.browsermemory.host.json` (and in `Orion RC` if that's installed);
- puts the extension in `dist/orion/`, plus a zipped copy, `dist/browser-memory-orion.zip`.

Then, in Orion, open **Tools → Extensions** (or the Extensions settings) and install the extension from `dist/orion` or the zip. After you change the code, rerun `./scripts/build.sh orion` and reload the extension.

The Orion build uses Manifest V2, which Orion supports more completely than V3. The manifest sets a fixed `key` (Chrome-style ID `oblphjjelecjmpldjjpkmhkngnappbkg`) and a Firefox-style ID (`browser-memory-a332e6a8@local`). The host manifest allows both, because Orion can run either kind of extension.

**If the popup says "Native helper error" in Orion**, Orion may have given the extension a different ID than the two above. Open the popup's Web Inspector, check `location.origin`, and add that origin with a trailing `/` to `allowed_origins` in the host JSON. Then restart Orion.

### Chrome

The build installs the same native host as Orion and registers it in `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/local.browsermemory.host.json` (and for Beta, Dev and Canary if they're installed). It puts the extension in `dist/chrome/` (Manifest V3; Chrome no longer accepts V2).

Then, in Chrome:

1. Open `chrome://extensions` and turn on **Developer mode** (top right).
2. Click **Load unpacked** and choose `dist/chrome`.
3. Pin **Browser Memory** from the puzzle-piece menu.

The manifest's `key` gives the extension the fixed ID `oblphjjelecjmpldjjpkmhkngnappbkg`, which is the one ID the host manifest allows. After you change the code, rerun `./scripts/build.sh chrome` and click the reload icon on the extension's card.

### Firefox

The build installs the same native host and puts the extension in `dist/firefox/`. It also packs it as `dist/browser-memory-firefox.xpi`, and Firefox can load that file directly. The extension ID is `browser-memory-a332e6a8@local`.

The host has to be registered in `~/Library/Application Support/Mozilla/NativeMessagingHosts/local.browsermemory.host.json`. If that folder is owned by `root` (some installers, such as VPN apps, create it that way), the build can't write there. It prints a one-line `sudo install …` command for you to run once.

Then, in Firefox:

1. Open `about:debugging#/runtime/this-firefox`.
2. Click **Load Temporary Add-on…** and choose `dist/browser-memory-firefox.xpi` (or `dist/firefox/manifest.json`).

A temporary add-on is removed when Firefox quits. To install it permanently, see the next section.

### Installing in Firefox permanently

Release Firefox only installs add-ons that Mozilla has signed. Signing is free, and as an **unlisted** add-on nothing is published: Mozilla runs automated checks, signs it, and you download the `.xpi`.

1. Sign in at [addons.mozilla.org](https://addons.mozilla.org) (a free Firefox account) and create API credentials at <https://addons.mozilla.org/developers/addon/api/key/>.
2. Save them outside this project, in `~/.config/browser-memory/amo.env`:
   ```sh
   export WEB_EXT_API_KEY="user:12345:67"
   export WEB_EXT_API_SECRET="…"
   ```
3. Run `./scripts/sign-firefox.sh`. It builds, runs Mozilla's linter, uploads, and saves the signed file in `dist/firefox-signed/`.
4. Drag that `.xpi` onto a Firefox window, or open `about:addons` → ⚙︎ → **Install Add-on From File…**.

Mozilla signs each version only once. When you change the code, run `./scripts/sign-firefox.sh --bump`, which raises the patch version in every manifest, and install the new file over the old one.

`web-ext` crashes on Node 25+, so the script runs it under Node 22 LTS through `npx`.

Alternatives that skip signing: Firefox **Developer Edition**, **Nightly** or **ESR** can install the unsigned `dist/browser-memory-firefox.xpi` permanently after you set `xpinstall.signatures.required` to `false` in `about:config`.

### Checking the host on its own

```sh
~/Library/Application\ Support/BrowserMemory/browser-memory-host --print orion    # or chrome, firefox, safari
```

### Making Safari permanent (no "Allow Unsigned Extensions")

Sign it with an Apple Development certificate. You can get one for free with an Apple ID in Xcode → Settings → Accounts. Then change the `codesign --sign -` lines in `build_safari` in [scripts/build.sh](scripts/build.sh) to `--sign "Apple Development: …"`.

## Layout

| Path | What |
|---|---|
| [extension/](extension/) | Shared web extension: `background.js`, popup UI, icons |
| [platforms/safari/manifest.json](platforms/safari/manifest.json) | Safari manifest (MV3) |
| [platforms/orion/manifest.json](platforms/orion/manifest.json) | Orion manifest (MV2) |
| [platforms/chrome/manifest.json](platforms/chrome/manifest.json) | Chrome manifest (MV3, service worker) |
| [platforms/firefox/manifest.json](platforms/firefox/manifest.json) | Firefox manifest (MV3, event page) |
| [native/MemorySampler.swift](native/MemorySampler.swift) | Shared memory sampler (Safari, Orion, Chrome and Firefox targets) |
| [native/SafariWebExtensionHandler.swift](native/SafariWebExtensionHandler.swift) | Safari native-messaging handler |
| [native/NativeHost.swift](native/NativeHost.swift) | Native-messaging host for Orion, Chrome and Firefox (stdio) |
| [native/App.swift](native/App.swift) | Small containing app Safari requires; shows whether the extension is enabled |
| [native/*.entitlements](native/) | Sandbox entitlements for the Safari app and extension |
| [scripts/build.sh](scripts/build.sh) | Build, sign and install |
| [scripts/sign-firefox.sh](scripts/sign-firefox.sh) | Get the Firefox build signed by Mozilla (unlisted) |
| [scripts/make-icons.py](scripts/make-icons.py) | Generates the PNG icons |

## Limitations

- None of the browsers lets an extension see which tab runs in which process, so the breakdown is per process, not per tab.
- The tab count in the popup covers all windows.

## License

[MIT](LICENSE)
