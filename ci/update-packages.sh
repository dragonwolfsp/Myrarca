#!/bin/bash
# Step 2 of the update workflow. Compares what nvchecker found upstream (new_ver.json) with the
# version each package last saw (pkgs/<name>/.nvver) and updates the PKGBUILD and .SRCINFO of
# every package that moved. Lists them in updated.txt. Doesn't touch git; the next step does.
#
# Runs as root in an Arch container on GitHub Actions; PKGBUILD code runs as "builder".
set -euo pipefail
cd "$(dirname "$0")/.."

: > updated.txt
[ -f new_ver.json ] || { echo "nvchecker produced no new_ver.json"; exit 0; }
id builder >/dev/null 2>&1 || useradd -m builder

srcinfo_field() { awk -F' = ' -v k="$2" '{sub(/^[ \t]+/, "", $1)} $1 == k {print $2}' "$1"; }

update_one() {
    local name=$1 new=$2 dir="pkgs/$1" work
    local -a tools

    # Tools the PKGBUILD needs just to download and check its sources (e.g. minisign).
    mapfile -t tools < <(srcinfo_field "$dir/.SRCINFO" makedepends)
    [ ${#tools[@]} -eq 0 ] || pacman -S --noconfirm --needed "${tools[@]}"

    # Work on a copy, so a failed update leaves the folder untouched.
    work=$(mktemp -d)
    cp -r "$dir/." "$work/"
    chown -R builder: "$work"

    if grep -q '^pkgver()' "$work/PKGBUILD"; then
        # The PKGBUILD works its version out itself (like paperback-git): download the sources
        # and let makepkg rewrite pkgver=. Nothing is compiled.
        (cd "$work" && runuser -u builder -- makepkg --nobuild --nodeps --noconfirm) || return 1
    else
        # A normal release: set the new version and recompute the checksums.
        sed -i -e "s/^pkgver=.*/pkgver=$new/" -e 's/^pkgrel=.*/pkgrel=1/' "$work/PKGBUILD"
        (cd "$work" && runuser -u builder -- updpkgsums) || return 1
    fi
    (cd "$work" && runuser -u builder -- makepkg --printsrcinfo) > "$work/.SRCINFO.new" || return 1

    cp "$work/PKGBUILD" "$dir/PKGBUILD"
    cp "$work/.SRCINFO.new" "$dir/.SRCINFO"
    echo "$new" > "$dir/.nvver"
    rm -rf "$work"
}

for name in $(jq -r '.data | keys[]' new_ver.json); do
    dir="pkgs/$name"
    [ -f "$dir/PKGBUILD" ] || { echo "--- $name: in nvchecker.toml but there's no $dir/PKGBUILD"; continue; }

    new=$(jq -r --arg n "$name" '.data[$n].version' new_ver.json)
    old=$(cat "$dir/.nvver" 2>/dev/null || true)
    [ "$new" = "$old" ] && continue

    echo "=== $name: ${old:-(none)} -> $new"
    if update_one "$name" "$new"; then
        echo "$name $new" >> updated.txt
    else
        echo "!!! $name: update failed, leaving it as it is (see above)"
    fi
done

echo "Updated: $(wc -l < updated.txt) package(s)"
