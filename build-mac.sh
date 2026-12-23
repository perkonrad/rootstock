#!/bin/bash
# Builds build/Rootstock.app. Needs Godot 4.7 with its export templates installed.
cd "$(dirname "$0")" || exit 2
mkdir -p build
rm -rf build/Rootstock.app
"${GODOT:-godot}" --headless --path . --import > /dev/null 2>&1
"${GODOT:-godot}" --headless --path . --export-release macOS build/Rootstock.app || exit 1
codesign --verify --deep --strict build/Rootstock.app && echo "Built build/Rootstock.app"
