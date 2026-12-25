#!/usr/bin/env python3
"""Adds a built IPA to altstore-source.json, which SideStore and AltStore read.

    breeze-next/tool/add-ios-version.py Breeze.ipa https://.../Breeze.ipa

The second argument is where people will download that same file from. The
version numbers, size and permissions are read from the IPA itself.
"""
import datetime, json, pathlib, plistlib, re, sys, zipfile

if len(sys.argv) != 3 or not sys.argv[2].startswith('https://'):
    sys.exit(__doc__)
ipa, url = pathlib.Path(sys.argv[1]), sys.argv[2]
with zipfile.ZipFile(ipa) as z:
    name = next(n for n in z.namelist() if re.fullmatch(r'Payload/[^/]+\.app/Info\.plist', n))
    info = plistlib.loads(z.read(name))

path = pathlib.Path(__file__).resolve().parents[2] / 'altstore-source.json'
source = json.loads(path.read_text())
app = source['apps'][0]
if info['CFBundleIdentifier'] != app['bundleIdentifier']:
    sys.exit(f"The IPA is {info['CFBundleIdentifier']}, the source lists {app['bundleIdentifier']}.")
entry = {
    'version': info['CFBundleShortVersionString'],
    'buildVersion': info['CFBundleVersion'],
    'date': datetime.date.today().isoformat(),
    'downloadURL': url,
    'size': ipa.stat().st_size,
    'minOSVersion': info.get('MinimumOSVersion', '15.0'),
}
same = lambda v: (v['version'], v['buildVersion']) == (entry['version'], entry['buildVersion'])
# The first one listed is the one offered as the update.
app['versions'] = [entry] + [v for v in app['versions'] if not same(v)]
app['appPermissions']['privacy'] = {k: v for k, v in sorted(info.items()) if k.endswith('UsageDescription')}
path.write_text(json.dumps(source, indent=2, ensure_ascii=False) + '\n')
print(f"Added {entry['version']} ({entry['buildVersion']}) to {path.name}. Commit and push it once the IPA is downloadable.")
