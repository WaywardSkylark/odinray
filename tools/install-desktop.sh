#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Install the built odinray for the current user: the program and its map compilers in
# ~/.local/opt/odinray, a command in ~/.local/bin, a menu entry and an icon. Never uses root.
# Run ./build.sh first; run this again to update. Remove with: tools/install-desktop.sh --remove
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
data=${XDG_DATA_HOME:-$HOME/.local/share}
app=$HOME/.local/opt/odinray
# Before 1.1 the program lived in ~/.local/share/odinray, where odinray keeps its settings
# (~/.local/share/odinray/odinray/settings.txt), so the program file blocked the settings folder.
old=$data/odinray
bin=$HOME/.local/bin
desktop=$data/applications/odinray.desktop
icons=$data/icons/hicolor

if [ "${1:-}" = "--remove" ]; then
    rm -rf "$app"
    [ -f "$old/odinray" ] && rm -f "$old/odinray" && rm -rf "$old/tools"
    rm -f "$bin/odinray" "$desktop"
    find "$icons" -name odinray.png -o -name odinray.svg | xargs -r rm -f
    echo "odinray removed"
    exit 0
fi

[ -x "$root/odinray" ] || { echo "tools/install-desktop.sh: build odinray first with ./build.sh" >&2; exit 1; }
mkdir -p "$app" "$bin" "$data/applications"
# Move out of the old place, leaving the settings folder free (a running copy keeps its file).
if [ -f "$old/odinray" ]; then rm -f "$old/odinray"; rm -rf "$old/tools"; fi

# Copy beside the old program and rename over it, so a running odinray is never overwritten.
cp "$root/odinray" "$app/odinray.new"
mv -f "$app/odinray.new" "$app/odinray"
if [ -d "$root/tools/bin" ]; then
    rm -rf "$app/tools.new"
    mkdir -p "$app/tools.new"
    cp -a "$root/tools/bin" "$app/tools.new/bin"
    # q3map2 finds its shared libraries in ../lib beside its own folder.
    [ -d "$root/tools/lib" ] && cp -a "$root/tools/lib" "$app/tools.new/lib"
    rm -rf "$app/tools"
    mv "$app/tools.new" "$app/tools"
fi
ln -sf "$app/odinray" "$bin/odinray"

mkdir -p "$icons/scalable/apps"
cp "$root/icons/odinray.svg" "$icons/scalable/apps/odinray.svg"
if command -v rsvg-convert >/dev/null 2>&1; then
    for size in 16 24 32 48 64 128 256; do
        mkdir -p "$icons/${size}x${size}/apps"
        rsvg-convert -w $size -h $size "$root/icons/odinray.svg" -o "$icons/${size}x${size}/apps/odinray.png"
    done
fi

cat > "$desktop" <<EOF
[Desktop Entry]
Type=Application
Name=odinray
GenericName=3D Modeler
Comment=Build 3D scenes, raytrace them and export game levels
Exec=$app/odinray %f
Path=$HOME
Icon=odinray
Terminal=false
Categories=Graphics;3DGraphics;
Keywords=3d;model;raytrace;quake;level;
StartupWMClass=odinray
EOF

command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database -q "$data/applications" || true
command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -q -t "$icons" || true
echo "odinray installed: $app (menu entry and the odinray command)"
