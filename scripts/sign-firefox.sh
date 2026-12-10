#!/bin/zsh
# Gets the Firefox build signed by Mozilla as a private ("unlisted") add-on, so
# regular Firefox can install it permanently. Nothing is published on
# addons.mozilla.org; you just download the signed .xpi.
#
#   ./scripts/sign-firefox.sh           sign the current version
#   ./scripts/sign-firefox.sh --bump    bump the patch version first (needed for every re-sign)
#
# Needs AMO API credentials (free): https://addons.mozilla.org/developers/addon/api/key/
# Put them in ~/.config/browser-memory/amo.env (outside this project):
#   export WEB_EXT_API_KEY="user:12345:67"
#   export WEB_EXT_API_SECRET="…"
set -euo pipefail

ROOT=${0:A:h:h}
CREDS="$HOME/.config/browser-memory/amo.env"
OUT="$ROOT/dist/firefox-signed"

[[ -f "$CREDS" ]] && source "$CREDS"
if [[ -z "${WEB_EXT_API_KEY:-}" || -z "${WEB_EXT_API_SECRET:-}" ]]; then
    echo "Missing AMO API credentials." >&2
    echo "Create them at https://addons.mozilla.org/developers/addon/api/key/ and save them in $CREDS:" >&2
    echo '  export WEB_EXT_API_KEY="user:…"' >&2
    echo '  export WEB_EXT_API_SECRET="…"' >&2
    exit 1
fi

if [[ "${1:-}" == "--bump" ]]; then
    # One version for every browser, so the builds stay in step.
    python3 - "$ROOT"/platforms/*/manifest.json <<'PY'
import json, sys
for path in sys.argv[1:]:
    m = json.load(open(path))
    major, minor, patch = (int(x) for x in m["version"].split("."))
    m["version"] = f"{major}.{minor}.{patch + 1}"
    with open(path, "w") as f:
        json.dump(m, f, indent=4)
        f.write("\n")
print("version →", m["version"])
PY
fi

VERSION=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$ROOT/platforms/firefox/manifest.json")
existing=("$OUT"/*-"$VERSION".xpi(N))
if (( ${#existing} )); then
    echo "Version $VERSION is already signed ($existing[1]). Mozilla signs each version only once." >&2
    echo "Rerun with --bump to sign a new version." >&2
    exit 1
fi

"$ROOT/scripts/build.sh" firefox

# web-ext crashes on Node 25+, so run it under Node 22 LTS (fetched by npx if needed).
WEB_EXT=(npx --yes -p node@22 -p web-ext@10 web-ext)

echo "→ Linting"
"${WEB_EXT[@]}" lint --source-dir "$ROOT/dist/firefox" --no-config-discovery --warnings-as-errors

echo "→ Submitting version $VERSION for signing (unlisted; usually takes a minute or two)"
mkdir -p "$OUT"
"${WEB_EXT[@]}" sign --channel=unlisted \
    --source-dir "$ROOT/dist/firefox" --artifacts-dir "$OUT" \
    --no-config-discovery

SIGNED=$(ls -t "$OUT"/*.xpi | head -1)
echo "✓ Signed: $SIGNED"
echo "  Install it: drag it onto a Firefox window, or about:addons → ⚙︎ → Install Add-on From File…"
