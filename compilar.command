#!/bin/zsh
set -eu
cd -- "${0:A:h}"
mkdir -p 'Launchpad Clássico.app/Contents/MacOS' 'Launchpad Clássico.app/Contents/Resources'
xcrun swiftc -module-cache-path .build-cache -target arm64-apple-macos14.0 main.swift -o 'Launchpad Clássico.app/Contents/MacOS/LaunchpadClassico' -framework AppKit -framework Carbon -framework QuartzCore -framework CoreImage -O
cp Info.plist 'Launchpad Clássico.app/Contents/Info.plist'
cp AppIcon.icns 'Launchpad Clássico.app/Contents/Resources/AppIcon.icns'
xattr -cr 'Launchpad Clássico.app'
codesign --force --deep --sign - 'Launchpad Clássico.app'
print 'Compilação concluída.'
