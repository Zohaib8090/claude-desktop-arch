#!/bin/bash
# update.sh: point the PKGBUILD at the newest Claude Desktop release.
#
# It reads Anthropic's apt repository, the same place Ubuntu users update
# from, and checks every step:
#   1. downloads Anthropic's public signing key and checks its fingerprint
#      against the one pinned below (published in Anthropic's Linux docs);
#   2. downloads the repository's InRelease file and checks its GPG signature
#      with that key;
#   3. downloads the package lists and checks their SHA-256 against InRelease;
#   4. takes the newest claude-desktop version and its .deb SHA-256 from
#      those lists and writes them into the PKGBUILD.
# If any check fails it stops and changes nothing.
#
# It never downloads the app itself and never touches your home folder
# (apart from a temporary folder it deletes when it finishes).
#
# Usage: ./update.sh            update PKGBUILD (and .SRCINFO if makepkg exists)
#        ./update.sh --check    only print what it would do

set -euo pipefail
cd "$(dirname "$0")"

BASE=${CLAUDE_APT_BASE:-https://downloads.claude.ai/claude-desktop/apt/stable}
KEY_URL=${CLAUDE_KEY_URL:-https://downloads.claude.ai/claude-desktop/key.asc}
# Fingerprint from https://code.claude.com/docs/en/desktop-linux
FPR=${CLAUDE_KEY_FPR:-31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE}
PKG=claude-desktop

check_only=0
[[ ${1:-} == --check ]] && check_only=1

die() { echo "update.sh: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null || die "missing command: $1"; }
need curl; need gpg; need sha256sum; need awk; need sed

tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export GNUPGHOME="$tmp/gnupg"
mkdir -m 700 "$GNUPGHOME"

# CLAUDE_TEST=1 also allows file:// URLs (used only by tests/run-tests.sh).
proto='=https'; [[ -n ${CLAUDE_TEST:-} ]] && proto='=https,file'
fetch() { curl -fsSL --proto "$proto" -o "$2" "$1" || die "download failed: $1"; }

# 1. Signing key
fetch "$KEY_URL" "$tmp/key.asc"
gpg --batch --quiet --import "$tmp/key.asc" 2>/dev/null || die "key did not import"
fprs=$(gpg --batch --with-colons --fingerprint | awk -F: '$1=="fpr"{print $10}' | sort -u)
primary=$(gpg --batch --with-colons --list-keys | awk -F: '$1=="pub"{getline; print $10}')
[[ $primary == "$FPR" ]] || die "signing key fingerprint is $primary, expected $FPR. Stopping."
[[ $(gpg --batch --with-colons --list-keys | awk -F: '$1=="pub"' | wc -l) -eq 1 ]] \
  || die "key file holds more than one key. Stopping."

# 2. Signed release file
fetch "$BASE/dists/stable/InRelease" "$tmp/InRelease"
gpg --batch --status-fd 3 --output "$tmp/Release" --decrypt "$tmp/InRelease" \
  3>"$tmp/status" 2>"$tmp/gpg.err" || { cat "$tmp/gpg.err" "$tmp/status" >&2; die "InRelease signature check failed. Stopping."; }
grep -q "^\[GNUPG:\] GOODSIG" "$tmp/status" || die "InRelease is not correctly signed. Stopping."
signer=$(awk '$2=="VALIDSIG"{print $NF}' "$tmp/status" | tail -n1)
echo "$fprs" | grep -qx "$signer" || die "InRelease signed by unexpected key $signer. Stopping."
[[ $(awk '$2=="VALIDSIG"{print $12}' "$tmp/status" | tail -n1) == "$FPR" ]] \
  || die "InRelease not signed by Anthropic's key. Stopping."

# Hash of a file as listed in the SHA256 section of Release
release_sha() {
  awk -v f="$1" '
    /^SHA256:/ {s=1; next}
    /^[^ ]/    {s=0}
    s && $3==f {print $1; exit}' "$tmp/Release"
}

# 3 + 4. Package lists, newest version per architecture
declare -A ver sha
for deb_arch in amd64 arm64; do
  rel="main/binary-$deb_arch/Packages"
  want=$(release_sha "$rel")
  [[ -n $want ]] || die "$rel not listed in Release"
  fetch "$BASE/dists/stable/$rel" "$tmp/Packages.$deb_arch"
  got=$(sha256sum "$tmp/Packages.$deb_arch" | cut -d' ' -f1)
  [[ $got == "$want" ]] || die "$rel hash mismatch (got $got, signed $want). Stopping."

  # One line per claude-desktop stanza: version<TAB>filename<TAB>sha256<TAB>depends
  awk -v pkg="$PKG" -v RS= -F'\n' '
    {
      p=v=f=h=d=""
      for (i=1;i<=NF;i++) {
        if ($i ~ /^Package: /)  p=substr($i,10)
        if ($i ~ /^Version: /)  v=substr($i,10)
        if ($i ~ /^Filename: /) f=substr($i,11)
        if ($i ~ /^SHA256: /)   h=substr($i,9)
        if ($i ~ /^Depends: /)  d=substr($i,10)
      }
      if (p==pkg) printf "%s\t%s\t%s\t%s\n", v, f, h, d
    }' "$tmp/Packages.$deb_arch" | sort -t$'\t' -k1,1V | tail -n1 >"$tmp/latest.$deb_arch"

  IFS=$'\t' read -r v f h d <"$tmp/latest.$deb_arch" || die "no $PKG in $rel"
  [[ $v =~ ^[0-9A-Za-z.+~:-]+$ ]] || die "odd version string: $v"
  [[ $h =~ ^[0-9a-f]{64}$ ]] || die "odd sha256 for $deb_arch: $h"
  [[ $f == "pool/main/c/$PKG/${PKG}_${v#*:}_${deb_arch}.deb" ]] \
    || die "unexpected file path $f. Stopping."
  ver[$deb_arch]=$v
  sha[$deb_arch]=$h
  [[ $deb_arch == amd64 ]] && echo "$d" | tr ',' '\n' | sed 's/^ *//' | sort >"$tmp/depends.new"
done

[[ ${ver[amd64]} == "${ver[arm64]}" ]] \
  || die "amd64 (${ver[amd64]}) and arm64 (${ver[arm64]}) versions differ; try again later."

debver=${ver[amd64]#*:}            # drop a Debian epoch if one ever appears
pkgver=${debver//-/_}              # pacman forbids '-' in pkgver
pkgver=${pkgver//\~/_}

current=$(sed -n 's/^_debver=\([^ ]*\).*/\1/p' PKGBUILD)
launcher_sha=$(sha256sum claude-desktop-launcher.sh | cut -d' ' -f1)

echo "Anthropic's newest version: $debver (this PKGBUILD: $current)"
echo "  amd64 sha256: ${sha[amd64]}"
echo "  arm64 sha256: ${sha[arm64]}"

deps_changed=0
if [[ -f upstream-depends.txt ]] && ! diff -u upstream-depends.txt "$tmp/depends.new" >"$tmp/depends.diff"; then
  deps_changed=1
  echo "Upstream Depends: changed. Review the PKGBUILD depends=() line:"
  cat "$tmp/depends.diff"
fi

if (( check_only )); then exit 0; fi

sed -i \
  -e "s/^_debver=[^ ]*/_debver=$debver/" \
  -e "s/^pkgver=[^ ]*/pkgver=$pkgver/" \
  -e "s/^sha256sums=(.*)/sha256sums=('$launcher_sha')/" \
  -e "s/^sha256sums_x86_64=(.*)/sha256sums_x86_64=('${sha[amd64]}')/" \
  -e "s/^sha256sums_aarch64=(.*)/sha256sums_aarch64=('${sha[arm64]}')/" \
  PKGBUILD
if [[ $current != "$debver" ]]; then
  sed -i 's/^pkgrel=.*/pkgrel=1/' PKGBUILD
fi
cp "$tmp/depends.new" upstream-depends.txt

if command -v makepkg >/dev/null; then
  makepkg --printsrcinfo >.SRCINFO
fi

if [[ -n ${GITHUB_OUTPUT:-} ]]; then
  {
    echo "version=$debver"
    echo "changed=$([[ $current != "$debver" ]] && echo true || echo false)"
    echo "deps_changed=$deps_changed"
  } >>"$GITHUB_OUTPUT"
fi
echo "PKGBUILD now points at $debver."
