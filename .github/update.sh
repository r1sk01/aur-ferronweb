#!/usr/bin/env bash
set -euo pipefail

upstream=https://github.com/ferronweb/ferron.git
stable=$(curl -fsSL --retry 5 https://dl.ferron.sh/latest2.ferron)
rc=$(curl -fsSL --retry 5 https://dl.ferron.sh/latest3.ferron)
if [[ ! $stable =~ ^2\.[0-9]+\.[0-9]+$ || ! $rc =~ ^3\.[0-9]+\.[0-9]+-rc\.[0-9]+$ ]]; then
    echo "Unexpected Ferron release: stable=$stable rc=$rc" >&2
    exit 1
fi

clone() {
    local delay
    for delay in 2 5; do
        git clone -q --single-branch --branch "$1" "$2" "$3" && return
        sleep "$delay"
    done
    git clone -q --single-branch --branch "$1" "$2" "$3"
}

clone develop-3.x "$upstream" ferron
gitver=$(
    srcdir=$PWD
    source packages/ferron-git/PKGBUILD
    pkgver
)
if [[ ! $gitver =~ ^[0-9][a-zA-Z0-9.]*\.r[0-9]+\.g[0-9a-f]+$ ]]; then
    echo "Invalid ferron-git version: $gitver" >&2
    exit 1
fi

stage() {
    sed -i "s/^pkgrel=.*/pkgrel=$1/" PKGBUILD
    makepkg --printsrcinfo > .SRCINFO
    test -s .SRCINFO
    cp PKGBUILD "$pkg.install" .SRCINFO "$repo/"
    git -C "$repo" add PKGBUILD "$pkg.install" .SRCINFO
}

prepare() (
    local pkg=$1 target=$2 repo="$PWD/aur/$1"
    echo "Preparing $pkg $target"
    clone master "https://aur.archlinux.org/$pkg.git" "$repo"
    cd "packages/$pkg"
    local current rel remote remote_rel
    current=$(sed -n 's/^pkgver=//p' PKGBUILD)
    rel=$(sed -n 's/^pkgrel=//p' PKGBUILD)
    remote=$(sed -n 's/^pkgver=//p' "$repo/PKGBUILD")
    remote_rel=$(sed -n 's/^pkgrel=//p' "$repo/PKGBUILD")
    if [[ -z $current || -z $remote || ! $rel =~ ^[1-9][0-9]*$ || ! $remote_rel =~ ^[1-9][0-9]*$ ]]; then
        echo "$pkg: invalid local or AUR version metadata" >&2
        exit 1
    fi
    if [[ $(vercmp "$target" "$remote") = -1 || $(vercmp "$target" "$current") = -1 ]]; then
        echo "$pkg: refusing downgrade from local $current or AUR $remote to $target" >&2
        exit 1
    fi

    if [[ $current != "$target" ]]; then
        sed -i "s/^pkgver=.*/pkgver=$target/" PKGBUILD
        rel=1
        if [[ $pkg = ferron-bin ]]; then
            git -C ../../ferron fetch -q origin "refs/tags/$target:refs/tags/$target"
            commit=$(git -C ../../ferron rev-parse --verify "refs/tags/$target^{commit}")
            sed -i "s/^_commit=.*/_commit=$commit/" PKGBUILD
        fi
        case $pkg in
            ferron|ferron-bin|ferron-rc) updpkgsums ;;
        esac
    fi

    if [[ $target = "$remote" && $rel -le $remote_rel ]]; then
        rel=$remote_rel
    fi
    stage "$rel"
    if git -C "$repo" diff --cached --quiet; then
        return
    fi

    # A retry after a failed push already has the next release in GitHub
    if [[ $target = "$remote" && $rel -eq $remote_rel ]]; then
        stage "$((rel + 1))"
    fi
    case $pkg in
        ferron|ferron-bin|ferron-rc) makepkg --source --nocolor ;;
    esac
    git -C "$repo" diff --cached --stat
)

prepare ferron "$stable"
prepare ferron-bin "$stable"
prepare ferron-rc "${rc/-/}"
prepare ferron-git "$gitver"
prepare ferronweb "$stable"
