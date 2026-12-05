#!/bin/bash
# Write manifest.plist and install.html for an itms-services:// install link of the ad-hoc
# Tetsu .ipa (TSK-703). scripts/release-ipados.sh -a -m <url> calls it. It writes files only;
# it publishes nothing.
#
# Usage: scripts/ipados/make-manifest.sh <https base URL> <ipa file> <output folder>
#   The .ipa, manifest.plist and install.html must all be uploaded to <https base URL>/.
#   The bundle ID and the version come from the Info.plist inside the .ipa.
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }

(( $# == 3 )) || die "usage: $0 <https base URL> <ipa file> <output folder>"
base="${1%/}" ipa="$2" out="$3"
[[ "$base" == https://?* ]] || die "the base URL must start with https:// (iPadOS installs only over HTTPS): $1"
[[ -f "$ipa" ]] || die "no such .ipa: $ipa"
mkdir -p "$out"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
unzip -q -o "$ipa" 'Payload/*.app/Info.plist' -d "$tmp"
info="$(find "$tmp/Payload" -maxdepth 2 -name Info.plist | head -1)"
[[ -n "$info" ]] || die "no Payload/*.app/Info.plist in $ipa"
bundle_id="$(plutil -extract CFBundleIdentifier raw -o - "$info")"
bundle_version="$(plutil -extract CFBundleVersion raw -o - "$info")"
title="$(plutil -extract CFBundleDisplayName raw -o - "$info" 2>/dev/null \
	|| plutil -extract CFBundleName raw -o - "$info")"

# Escape &, < and > for XML and HTML.
esc() { local s="${1//&/&amp;}"; s="${s//</&lt;}"; printf '%s' "${s//>/&gt;}"; }

ipa_url="$base/$(basename "$ipa")"
manifest_url="$base/manifest.plist"

manifest="$out/manifest.plist"
cat > "$manifest" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>items</key>
	<array>
		<dict>
			<key>assets</key>
			<array>
				<dict>
					<key>kind</key>
					<string>software-package</string>
					<key>url</key>
					<string>$(esc "$ipa_url")</string>
				</dict>
			</array>
			<key>metadata</key>
			<dict>
				<key>bundle-identifier</key>
				<string>$(esc "$bundle_id")</string>
				<key>bundle-version</key>
				<string>$(esc "$bundle_version")</string>
				<key>kind</key>
				<string>software</string>
				<key>title</key>
				<string>$(esc "$title")</string>
			</dict>
		</dict>
	</array>
</dict>
</plist>
EOF
plutil -lint -s "$manifest" || die "$manifest is not a valid plist"

link="itms-services://?action=download-manifest&url=$manifest_url"
cat > "$out/install.html" <<EOF
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Install $(esc "$title") $(esc "$bundle_version")</title>
<style>
	body { background: #111; color: #eee; font: 18px -apple-system, sans-serif; margin: 3em auto; max-width: 32em; padding: 0 1em; }
	a.install { display: inline-block; background: #3a6ea5; color: #fff; padding: .7em 1.4em; border-radius: .5em; text-decoration: none; }
	p.note { color: #aaa; font-size: 15px; }
</style>
</head>
<body>
<h1>$(esc "$title") $(esc "$bundle_version")</h1>
<p><a class="install" href="$(esc "$link")">Install on this iPad</a></p>
<p class="note">Open this page in Safari on the iPad. The iPad must be registered in the developer team.</p>
</body>
</html>
EOF

echo "==> Wrote $manifest"
echo "==> Wrote $out/install.html"
echo "    Upload $(basename "$ipa"), manifest.plist and install.html to $base/"
echo "    Install link: $link"
