#!/bin/bash
# Makes a demo project, then drives the app through every screen. Pictures go to $1.
cd "$(dirname "$0")/.." || exit 2
export SHOT_DIR="${1:?folder for the pictures}"; mkdir -p "$SHOT_DIR"
export DEMO="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/rootstock-demo.XXXXXX")" && pwd -P)"
export ROOTSTOCK_TRASH="$DEMO/trash"; mkdir "$ROOTSTOCK_TRASH"
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=commit.gpgsign GIT_CONFIG_VALUE_0=false GIT_CONFIG_KEY_1=protocol.file.allow GIT_CONFIG_VALUE_1=always
g() { git -C "$DEMO/garden" "$@"; }
new() { git init -q -b main "$DEMO/$1"; git -C "$DEMO/$1" config user.name "Demo User"; git -C "$DEMO/$1" config user.email demo@example.com; }
new seeds; echo "tomato" > "$DEMO/seeds/list.txt"; git -C "$DEMO/seeds" add .; git -C "$DEMO/seeds" commit -qm "Seed list"
new soil; echo "loam" > "$DEMO/soil/types.txt"; git -C "$DEMO/soil" add .; git -C "$DEMO/soil" commit -qm "Soil types"
new garden; cd "$DEMO/garden"
seq 1 40 | sed 's/^/bed /' > plan.txt; printf 'water: 30\nlight: 6\n\n\n\n\nprune: no\n' > care.yml; git add .; git commit -qm "Lay out the beds"
git submodule add -q "$DEMO/seeds" lib/seeds; git submodule add -q "$DEMO/soil" lib/soil; git commit -qm "Add seed and soil libraries"
git switch -qc clash; sed -i.b 's/30/45/; s/prune: no/prune: spring/' care.yml; rm care.yml.b; git commit -qam "Water more in summer"
git switch -q main; git switch -qc trellis; echo "beans" > trellis.txt; git add .; git commit -qm "Add a trellis"; echo peas >> trellis.txt; git commit -qam "Grow peas too"
git switch -q main; sed -i.b 's/30/20/; s/prune: no/prune: autumn/' care.yml; rm care.yml.b; git commit -qam "Water less by default"
git merge -q --no-ff -m "Merge trellis" trellis; git tag -a v1.0 -m one; git branch old-idea HEAD~1
git worktree add -q -b greenhouse ../garden-greenhouse; echo "glass" > ../garden-greenhouse/glass.txt; git -C ../garden-greenhouse add .; git -C ../garden-greenhouse commit -qm "Start the greenhouse"
git worktree add -q -b orchard ../garden-orchard; git -C ../garden-orchard submodule --quiet update --init lib/seeds
echo tmp > n.txt; git stash push -qu -m "Half an idea"
sed -i.b 's/^bed 3$/bed 3: carrots/; s/^bed 35$/bed 35: kale/' plan.txt; rm plan.txt.b; echo "buy string" > notes.txt
cd - > /dev/null
"${GODOT:-godot}" --path . -s tests/tour.gd
echo "in the stand-in trash: $(ls "$DEMO/trash" | wc -l)"
echo "clones of each submodule:"; find "$DEMO"/garden* -name objects -type d | grep modules | sed "s|$DEMO/||"
g submodule status; git -C "$DEMO/garden-orchard" submodule status
rm -rf "$DEMO"
