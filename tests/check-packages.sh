#!/bin/bash
# Resolve the scripts' literal RPM package names and Flatpak IDs in a fresh Fedora container.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

level=${1:-error}
case $level in error | warning) ;; *) echo "Usage: $0 [error|warning]" >&2; exit 2 ;; esac
[ $# -le 1 ] || { echo "Usage: $0 [error|warning]" >&2; exit 2; }
[ -e /run/.containerenv ] || [ -e /.dockerenv ] ||
    { echo "This test changes package repositories: run it in a throwaway Fedora container." >&2; exit 2; }
[ "$(id -u)" -eq 0 ] || { echo "Run this test as root inside the container." >&2; exit 2; }
rel=$(rpm -E %fedora)
echo "==> Fedora $rel: adding repos"
dnf -y -q install dnf5-plugins
# RPM Fusion publishes a release package only once a Fedora release is branched; before that the URL gives 403
if ! dnf -y -q install \
    "https://download1.rpmfusion.org/free/fedora/rpmfusion-free-release-$rel.noarch.rpm" \
    "https://download1.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-$rel.noarch.rpm"; then
    [ "$level" = warning ] || exit 1
    echo "::warning::RPM Fusion has no release package for Fedora $rel yet; its packages show as missing below"
fi
grep -hoP 'copr enable -y \K\S+' scripts/*.sh | while read -r c; do dnf -y -q copr enable "$c"; done
grep -hoP -- '--from-repofile=\K\S+' scripts/*.sh |
    while read -r r; do dnf -y -q config-manager addrepo --from-repofile="$r"; done
if ! dnf -y -q install --repofrompath "terra,https://repos.fyralabs.com/terra$rel" \
    --setopt="terra.gpgkey=https://repos.fyralabs.com/terra$rel/key.asc" terra-release; then
    [ "$level" = warning ] || exit 1
    echo "::warning::Terra has no repository for Fedora $rel yet; its packages show as missing below"
fi
# Match the setup's repository package restrictions.
grep -hoP "config-manager setopt '\K[^']+" scripts/*.sh |
    while read -r opt; do dnf -y -q config-manager setopt "$opt" || [ "$level" = warning ]; done
dnf -y -q makecache

echo "==> Fedora $rel: resolving packages"
missing=0
# The scripts install these only after checking the repo has them, so a lagging repo is a warning.
guarded=$(grep -ohP 'repoquery --available \K[a-z0-9][a-z0-9._+-]*' scripts/*.sh | sort -u) || guarded=""
for p in $(sed ':a;/\\$/{N;s/\\\n//;ba}' scripts/*.sh | grep -oP 'dnf install -y \K.*' |
           tr ' ' '\n' | grep -E '^[a-z0-9][a-z0-9._+-]*$' | sort -u); do
    # -y: makecache does not always import Terra's key; unanswered, the prompt drops the repo
    dnf -y -q repoquery --available "$p" | grep . >/dev/null && continue
    if grep -qx -- "$p" <<<"$guarded"; then
        echo "::warning::not available on Fedora $rel, skipped by the script that installs it: $p"
    else
        echo "::$level::not available on Fedora $rel: $p"
        missing=1
    fi
done

echo "==> Flathub: resolving Flatpak IDs"
for id in $(sed ':a;/\\$/{N;s/\\\n//;ba}' scripts/*.sh | grep -oP 'flatpak install -y (--system )?flathub \K.*' |
            tr ' ' '\n' | grep -E '^[A-Za-z0-9_.-]+$' | sort -u); do
    curl -fsS -o /dev/null --max-time 30 "https://flathub.org/api/v2/appstream/$id" ||
        { echo "::$level::not on Flathub: $id"; missing=1; }
done
[ "$level" = warning ] && exit 0
exit $missing
