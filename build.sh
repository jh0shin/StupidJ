#!/bin/bash
set -eu
cd "$(dirname "$0")"
if [ ! -x .venv/bin/python ]; then
    /usr/bin/python3 -m venv .venv
fi
.venv/bin/python -m pip install --disable-pip-version-check -q -r research/requirements.txt
dest="StupidJ.app/Contents"
mkdir -p "$dest/MacOS" "$dest/Resources"
swiftc -O -target "$(uname -m)-apple-macos14.0" Sources/*.swift -o "$dest/MacOS/StupidJ"
./build-mirror.sh
if [[ -x .build/nano-mirror ]]; then
    cp .build/nano-mirror "$dest/Resources/"
    codesign --force -s - "$dest/Resources/nano-mirror"
else
    rm -f "$dest/Resources/nano-mirror"
fi
cp Sources/engine.py Sources/semantic.py "$dest/Resources/"
printf %s "$PWD/research/lab" > "$dest/Resources/lab-path"
printf '#!/bin/bash\nexec %q "$@"\n' "$PWD/.venv/bin/python" > "$dest/Resources/python"
chmod +x "$dest/Resources/python"
cat > "$dest/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.junho.StupidJ</string>
<key>CFBundleExecutable</key><string>StupidJ</string>
<key>CFBundleName</key><string>StupidJ</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force -s - "StupidJ.app"
