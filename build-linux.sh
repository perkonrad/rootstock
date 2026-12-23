#!/bin/bash
# Builds Rootstock for Linux, on any system. Needs Godot 4.7 with its export templates installed.
cd "$(dirname "$0")" || exit 2
"${GODOT:-godot}" --headless --path . --import > /dev/null 2>&1
for arch in x86_64 arm64; do
  dir="build/linux-$arch/rootstock"
  rm -rf "build/linux-$arch" "build/rootstock-linux-$arch.tar.gz"
  mkdir -p "$dir"
  "${GODOT:-godot}" --headless --path . --export-release "Linux $arch" "$dir/rootstock" || exit 1
  [ -s "$dir/rootstock" ] || { echo "No program was built for $arch"; exit 1; }
  chmod 755 "$dir/rootstock"
  cp packaging/install.sh packaging/rootstock.png README.md "$dir/"
  COPYFILE_DISABLE=1 tar -C "build/linux-$arch" -czf "build/rootstock-linux-$arch.tar.gz" rootstock || exit 1
  echo "Built build/rootstock-linux-$arch.tar.gz"
done
