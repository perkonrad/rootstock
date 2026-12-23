#!/bin/sh
# Adds Rootstock to your applications menu, for this user only.
# Run with --remove to take it away again. Your settings and repositories are never touched.
set -e
here=$(cd "$(dirname "$0")" && pwd)
data="${XDG_DATA_HOME:-$HOME/.local/share}"
app="$data/rootstock-app"
if [ "$1" = "--remove" ]; then
	rm -f "$app/rootstock" "$app/rootstock.png" "$HOME/.local/bin/rootstock" "$data/applications/rootstock.desktop"
	rmdir "$app" 2>/dev/null || true
	echo "Rootstock was removed."
	exit 0
fi
command -v git >/dev/null || echo "Note: git isn't installed yet. Rootstock needs it."
mkdir -p "$app" "$HOME/.local/bin" "$data/applications"
cp "$here/rootstock" "$app/rootstock.new"
chmod 755 "$app/rootstock.new"
mv "$app/rootstock.new" "$app/rootstock"
cp "$here/rootstock.png" "$app/rootstock.png"
ln -sf "$app/rootstock" "$HOME/.local/bin/rootstock"
cat > "$data/applications/rootstock.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Rootstock
Comment=Look after the Git repositories on this computer
Exec="$app/rootstock"
Icon=$app/rootstock.png
Terminal=false
Categories=Development;RevisionControl;
StartupWMClass=Rootstock
EOF
command -v update-desktop-database >/dev/null && update-desktop-database "$data/applications" 2>/dev/null || true
echo "Installed. Look for Rootstock in your applications menu."
