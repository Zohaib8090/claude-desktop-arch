#!/bin/bash
# tests/test-install.sh: test install.sh offline with a FAKE Claude .deb.
#
#   docker run --rm --network none -v "$PWD":/src:ro archlinux:base-devel bash /src/tests/test-install.sh
#
# Checks that install.sh:
#   - refuses to run on a system without pacman, and as root;
#   - does a fresh install as a normal user;
#   - says "nothing to do" when the newest version is already installed;
#   - updates when a newer version appears;
#   - replaces an installed "claude-desktop" package;
#   - leaves ~/.config/Claude and ~/.claude untouched, and --backup copies them.
# Dependencies are skipped (-dd) because the fake app needs none and there is
# no network.

set -euo pipefail
pass() { printf '  PASS  %s\n' "$*"; }
fail() { printf '  FAIL  %s\n' "$*"; exit 1; }

work=/opt/t; rm -rf "$work"; mkdir -p "$work"
id alice >/dev/null 2>&1 || useradd -m alice
echo 'alice ALL=(ALL) NOPASSWD: ALL' >/etc/sudoers.d/alice

# pacman wrapper: skip dependency checks and say yes to replacing a conflicting package
cat >/usr/local/bin/pacman-test <<'EOF'
#!/bin/bash
for a in "$@"; do [[ $a == -U ]] && exec /usr/bin/pacman "$@" -dd --ask 4; done
exec /usr/bin/pacman "$@"
EOF
chmod 755 /usr/local/bin/pacman-test

# the recipe as a tarball, like GitHub's archive/HEAD.tar.gz
mkdir -p "$work/src/claude-desktop-arch-HEAD"
(cd /src && tar --exclude=./.git -cf - .) | tar -xf - -C "$work/src/claude-desktop-arch-HEAD"
tar -czf "$work/recipe.tar.gz" -C "$work/src" claude-desktop-arch-HEAD

# fake signing key, fake .debs, fake apt repo
export GNUPGHOME="$work/signer"; mkdir -m 700 "$GNUPGHOME"
gpg --batch --quiet --passphrase '' --quick-gen-key 'Test Signer <test@example.invalid>' ed25519 sign never 2>/dev/null
FPR=$(gpg --with-colons --list-keys | awk -F: '$1=="fpr"{print $10; exit}')
repo="$work/repo"; srcdest="$work/srcdest"; mkdir -p "$srcdest"
mkdeb() { # <version> <arch>
  local v=$1 a=$2 d="$work/deb-$v-$a" t="$work/debtmp-$v-$a"
  rm -rf "$d" "$t"; mkdir -p "$d/DEBIAN" "$d/usr/lib/claude-desktop" "$d/usr/bin" "$d/usr/share/doc/claude-desktop" "$t"
  printf '#!/bin/sh\necho fake claude %s "$@"\n' "$v" >"$d/usr/lib/claude-desktop/claude-desktop"
  chmod 755 "$d/usr/lib/claude-desktop/claude-desktop"
  printf 'x\n' >"$d/usr/lib/claude-desktop/chrome-sandbox"
  ln -s ../lib/claude-desktop/claude-desktop "$d/usr/bin/claude-desktop"
  printf 'Fake copyright\n' >"$d/usr/share/doc/claude-desktop/copyright"
  printf 'Package: claude-desktop\nVersion: %s\nArchitecture: %s\nDepends: libnss3\n' "$v" "$a" >"$d/DEBIAN/control"
  printf '2.0\n' >"$t/debian-binary"
  tar --owner=0 --group=0 -C "$d/DEBIAN" -cJf "$t/control.tar.xz" .
  tar --owner=0 --group=0 -C "$d" --exclude=./DEBIAN -cJf "$t/data.tar.xz" .
  (cd "$t" && ar rc "$srcdest/claude-desktop_${v}_${a}.deb" debian-binary control.tar.xz data.tar.xz)
}
mkrepo() { # <version>
  local v=$1 a f p
  rm -rf "$repo"
  for a in amd64 arm64; do
    mkdeb "$v" "$a"
    mkdir -p "$repo/dists/stable/main/binary-$a"
    f="pool/main/c/claude-desktop/claude-desktop_${v}_${a}.deb"
    printf 'Package: claude-desktop\nVersion: %s\nArchitecture: %s\nFilename: %s\nSHA256: %s\nDepends: libnss3\n\n' \
      "$v" "$a" "$f" "$(sha256sum "$srcdest/claude-desktop_${v}_${a}.deb" | cut -d' ' -f1)" \
      >"$repo/dists/stable/main/binary-$a/Packages"
  done
  {
    printf 'Origin: test\nSuite: stable\nSHA256:\n'
    for a in amd64 arm64; do
      p="$repo/dists/stable/main/binary-$a/Packages"
      printf ' %s %s main/binary-%s/Packages\n' "$(sha256sum "$p" | cut -d' ' -f1)" "$(stat -c %s "$p")" "$a"
    done
  } >"$repo/dists/stable/Release"
  gpg --batch --yes --clearsign -o "$repo/dists/stable/InRelease" "$repo/dists/stable/Release" 2>/dev/null
  gpg --batch --yes --armor --export "$FPR" >"$work/key.asc"
}
chmod -R a+rX "$work"; chown -R alice: "$srcdest"

inst() { # run install.sh as alice like "curl | bash"; extra args passed through
  su alice -c "cd ~ && env CLAUDE_TEST=1 CLAUDE_APT_BASE=file://$repo CLAUDE_KEY_URL=file://$work/key.asc \
    CLAUDE_KEY_FPR=$FPR CLAUDE_ARCH_TARBALL=file://$work/recipe.tar.gz SRCDEST=$srcdest PACMAN=pacman-test \
    CLAUDE_ARCH_MAKEPKG_FLAGS='--nodeps --noconfirm' bash -s -- $*" </src/install.sh
}

# user data to protect
u=/home/alice
mkdir -p $u/.config/Claude $u/.claude
echo '{"theme":"dark"}' >$u/.config/Claude/config.json
echo 'memory' >$u/.claude/CLAUDE.md
chown -R alice: $u
snap() { (cd $u && find .config/Claude .claude -type f -exec sha256sum {} \; | sort) | sha256sum; }
before=$(snap)

echo "== install.sh"
nopac=$work/nopacman-bin; mkdir -p "$nopac"
for b in /usr/bin/*; do [[ $(basename "$b") == pacman ]] || ln -sf "$b" "$nopac/"; done
out=$(su alice -c "env PATH=$nopac bash /src/install.sh" 2>&1) && fail "ran without pacman"
grep -q "Ubuntu / Debian" <<<"$out" || fail "no help for other distros: $out"
pass "refuses without pacman and points other distros elsewhere"

out=$(bash /src/install.sh 2>&1) && fail "ran as root"
grep -q "not with sudo" <<<"$out" || fail "root message: $out"
pass "refuses to run as root"

mkrepo 30.1.0; chmod -R a+rX "$work"; chown -R alice: "$srcdest"
inst >"$work/log1" 2>&1 || { cat "$work/log1"; fail "fresh install"; }
[[ $(pacman -Q claude-desktop-arch) == "claude-desktop-arch 30.1.0-1" ]] || fail "not installed"
[[ $(su alice -c 'claude-desktop --x') == "fake claude 30.1.0 --x" ]] || fail "app does not start"
[[ -z $(ls /tmp | grep claude-desktop-arch) ]] || fail "temp folder left behind"
pass "fresh install of the newest signed version"

inst >"$work/log2" 2>&1 || { cat "$work/log2"; fail "second run"; }
grep -q "already have the newest version" "$work/log2" || { cat "$work/log2"; fail "rebuilt needlessly"; }
pass "second run says there is nothing to do"

mkrepo 30.2.0; chmod -R a+rX "$work"; chown -R alice: "$srcdest"
inst >"$work/log3" 2>&1 || { cat "$work/log3"; fail "update"; }
[[ $(pacman -Q claude-desktop-arch) == "claude-desktop-arch 30.2.0-1" ]] || fail "not updated"
pass "updates when Anthropic publishes a newer version"

# replace an AUR-style claude-desktop
pacman -Rdd --noconfirm claude-desktop-arch >/dev/null
old="$work/old"; mkdir -p "$old"
cat >"$old/PKGBUILD" <<'EOF'
pkgname=claude-desktop
pkgver=19.0.0
pkgrel=1
arch=(any)
package() { install -Dm755 /dev/null "$pkgdir/usr/lib/claude-desktop/claude-desktop"; install -d "$pkgdir/usr/bin"; ln -s ../lib/claude-desktop/claude-desktop "$pkgdir/usr/bin/claude-desktop"; }
EOF
chown -R alice: "$old"
su alice -c "cd $old && makepkg -f >/dev/null 2>&1"
pacman -U --noconfirm "$old"/claude-desktop-19.0.0-1-any.pkg.tar.* >/dev/null
inst --backup >"$work/log4" 2>&1 || { cat "$work/log4"; fail "replace AUR package"; }
grep -q "Found the AUR" "$work/log4" || fail "did not mention the AUR package"
pacman -Q claude-desktop-arch >/dev/null || fail "new package not installed"
[[ -z $(pacman -Qq | grep -x claude-desktop) ]] || fail "old package still installed"
ls -d $u/Documents/claude-desktop-backup-* >/dev/null || fail "--backup made no backup"
pass "replaces the AUR claude-desktop, with --backup"

rm -rf $u/Documents
[[ $(snap) == "$before" ]] || fail "user data changed"
pass "user data unchanged through install, update and replace"
echo "All install tests passed."
