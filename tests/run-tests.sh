#!/bin/bash
# tests/run-tests.sh: test the packaging with a FAKE Claude .deb, offline.
#
# Runs inside an Arch Linux container as root:
#   docker run --rm -v "$PWD":/src:ro archlinux:base-devel bash /src/tests/run-tests.sh
# (needs no network; dependencies are skipped with -dd since the fake app needs none)
#
# It builds a tiny fake .deb shaped like Anthropic's, a fake signed apt
# repository, runs update.sh against it, builds the package with makepkg,
# and checks that:
#   - update.sh rejects a wrong key, a bad signature and a tampered index;
#   - the package swaps out an installed "claude-desktop" package cleanly;
#   - install, upgrade and removal leave a user's ~/.config/Claude and
#     ~/.claude exactly as they were;
#   - backup-claude-data.sh makes a complete copy.
# Nothing here downloads or contains Anthropic's real app.

set -euo pipefail
pass() { printf '  PASS  %s\n' "$*"; }
fail() { printf '  FAIL  %s\n' "$*"; exit 1; }

# Works offline: uses only what the archlinux:base-devel image already has.

useradd -m builder 2>/dev/null || true
work=/home/builder/work
rm -rf "$work"; mkdir -p "$work"
cp -r /src/. "$work/pkg"
rm -rf "$work/pkg/.git"
chown -R builder: "$work"

run_as() { su builder -c "$*"; }

# ---------- fake .deb ----------
mkdeb() { # mkdeb <version> <arch>
  local v=$1 a=$2 d="$work/deb-$v-$a"
  mkdir -p "$d/DEBIAN" "$d/usr/lib/claude-desktop" "$d/usr/bin" \
           "$d/usr/share/applications" "$d/usr/share/doc/claude-desktop" "$d/usr/share/lintian/overrides"
  printf '#!/bin/sh\necho fake claude %s "$@"\n' "$v" >"$d/usr/lib/claude-desktop/claude-desktop"
  chmod 755 "$d/usr/lib/claude-desktop/claude-desktop"
  printf 'fake sandbox\n' >"$d/usr/lib/claude-desktop/chrome-sandbox"
  ln -s ../lib/claude-desktop/claude-desktop "$d/usr/bin/claude-desktop"
  printf '[Desktop Entry]\nName=Claude\nExec=claude-desktop %%U\nType=Application\n' >"$d/usr/share/applications/claude-desktop.desktop"
  printf 'Fake copyright for tests\n' >"$d/usr/share/doc/claude-desktop/copyright"
  printf 'claude-desktop: fake\n' >"$d/usr/share/lintian/overrides/claude-desktop"
  printf 'Package: claude-desktop\nVersion: %s\nArchitecture: %s\nMaintainer: test\nDepends: libgtk-3-0, libnss3\nDescription: fake\n' "$v" "$a" >"$d/DEBIAN/control"
  printf '#!/bin/sh\necho POSTINST-RAN >/tmp/postinst-ran\n' >"$d/DEBIAN/postinst"; chmod 755 "$d/DEBIAN/postinst"
  # a .deb is an "ar" archive of: debian-binary, control.tar.xz, data.tar.xz
  local t="$work/debtmp-$v-$a"; rm -rf "$t"; mkdir -p "$t"
  printf '2.0\n' >"$t/debian-binary"
  tar --owner=0 --group=0 -C "$d/DEBIAN" -cJf "$t/control.tar.xz" .
  tar --owner=0 --group=0 -C "$d" --exclude=./DEBIAN -cJf "$t/data.tar.xz" .
  rm -f "$work/claude-desktop_${v}_${a}.deb"
  (cd "$t" && ar rc "$work/claude-desktop_${v}_${a}.deb" debian-binary control.tar.xz data.tar.xz)
}

# ---------- fake signed apt repo ----------
export GNUPGHOME="$work/signer"; mkdir -m 700 "$GNUPGHOME"
gpg --batch --quiet --passphrase '' --quick-gen-key 'Test Signer <test@example.invalid>' ed25519 sign never
FPR=$(gpg --with-colons --list-keys | awk -F: '$1=="fpr"{print $10; exit}')
repo="$work/repo"
mkrepo() { # mkrepo <version>
  local v=$1
  rm -rf "$repo"; mkdir -p "$repo/pool/main/c/claude-desktop"
  for a in amd64 arm64; do
    mkdeb "$v" "$a"
    cp "$work/claude-desktop_${v}_${a}.deb" "$repo/pool/main/c/claude-desktop/"
    mkdir -p "$repo/dists/stable/main/binary-$a"
    local f="pool/main/c/claude-desktop/claude-desktop_${v}_${a}.deb"
    {
      printf 'Package: claude-desktop\nVersion: 0.0.1\nArchitecture: %s\nFilename: pool/main/c/claude-desktop/claude-desktop_0.0.1_%s.deb\nSHA256: %064d\nDepends: old\n\n' "$a" "$a" 0
      printf 'Package: claude-desktop\nVersion: %s\nArchitecture: %s\nFilename: %s\nSHA256: %s\nDepends: libgtk-3-0, libnss3\n\n' \
        "$v" "$a" "$f" "$(sha256sum "$repo/$f" | cut -d' ' -f1)"
    } >"$repo/dists/stable/main/binary-$a/Packages"
  done
  {
    printf 'Origin: test\nSuite: stable\nSHA256:\n'
    for a in amd64 arm64; do
      local p="$repo/dists/stable/main/binary-$a/Packages"
      printf ' %s %s main/binary-%s/Packages\n' "$(sha256sum "$p" | cut -d' ' -f1)" "$(stat -c %s "$p")" "$a"
    done
  } >"$repo/dists/stable/Release"
  gpg --batch --yes --clearsign -o "$repo/dists/stable/InRelease" "$repo/dists/stable/Release"
  gpg --batch --yes --armor --export "$FPR" >"$work/key.asc"
}
chown -R builder: "$work"

upd() { # extra env... ; runs update.sh as builder
  su builder -c "cd $work/pkg && env -u GITHUB_OUTPUT CLAUDE_TEST=1 CLAUDE_APT_BASE=file://$repo CLAUDE_KEY_URL=file://$work/key.asc CLAUDE_KEY_FPR=$FPR $* ./update.sh"
}

echo "== update.sh"
mkrepo 20.1.0; chown -R builder: "$work"
upd >/dev/null || fail "update.sh on a good repo"
grep -q '^_debver=20.1.0' "$work/pkg/PKGBUILD" || fail "PKGBUILD version not updated"
grep -q "sha256sums_x86_64=('$(sha256sum "$work/claude-desktop_20.1.0_amd64.deb" | cut -d' ' -f1)')" "$work/pkg/PKGBUILD" \
  || fail "amd64 hash not written"
[[ -s $work/pkg/.SRCINFO ]] || fail ".SRCINFO not written"
pass "picks newest version and its signed hashes"

cp "$work/pkg/PKGBUILD" "$work/PKGBUILD.good"
if upd CLAUDE_KEY_FPR=0000000000000000000000000000000000000000 >/dev/null 2>&1; then fail "accepted wrong key"; fi
cmp -s "$work/pkg/PKGBUILD" "$work/PKGBUILD.good" || fail "PKGBUILD changed after a failed check"
pass "rejects a key with the wrong fingerprint"

cp "$repo/dists/stable/InRelease" "$work/InRelease.bak"
sed -i 's/^Origin: test/Origin: evil/' "$repo/dists/stable/InRelease"
if upd >/dev/null 2>&1; then fail "accepted tampered InRelease"; fi
cp "$work/InRelease.bak" "$repo/dists/stable/InRelease"
pass "rejects a release file whose signature does not match"

cp "$repo/dists/stable/main/binary-amd64/Packages" "$work/Packages.bak"
sed -i 's/^SHA256: [0-9a-f]\{64\}$/SHA256: '"$(printf 'f%.0s' {1..64})"'/' "$repo/dists/stable/main/binary-amd64/Packages"
if upd >/dev/null 2>&1; then fail "accepted tampered Packages"; fi
cp "$work/Packages.bak" "$repo/dists/stable/main/binary-amd64/Packages"
pass "rejects a package list that does not match the signed hash"

# ---------- build ----------
echo "== makepkg"
cp "$work/claude-desktop_20.1.0_amd64.deb" "$work/pkg/"
chown -R builder: "$work"
run_as "cd $work/pkg && makepkg -f --nodeps >/dev/null 2>&1" || { run_as "cd $work/pkg && makepkg -f --nodeps"; fail "makepkg"; }
pkgfile=$(ls "$work"/pkg/claude-desktop-arch-20.1.0-1-x86_64.pkg.tar.*)
pass "package builds: $(basename "$pkgfile")"

list=$(pacman -Qlpq "$pkgfile")
grep -qx '/usr/bin/claude-desktop' <<<"$list" || fail "launcher missing"
grep -q '^/usr/share/lintian' <<<"$list" && fail "lintian files left in"
grep -qE '^/(home|root|etc)/' <<<"$list" && fail "package ships files outside /usr"
pacman -Qip "$pkgfile" | grep -q 'Conflicts With.*claude-desktop' || fail "conflicts missing"
pacman -Qip "$pkgfile" | grep -q 'Provides.*claude-desktop' || fail "provides missing"
bsdtar -tf "$pkgfile" | grep -qx '.INSTALL' && fail "package has an install script"
pass "contents: launcher present, Debian leftovers gone, nothing outside /usr, no install script"

# ---------- install over an existing claude-desktop, user data untouched ----------
echo "== install / swap / remove with user data"
# a stand-in for the AUR package the user has now
old="$work/old"; mkdir -p "$old"
cat >"$old/PKGBUILD" <<'EOF'
pkgname=claude-desktop
pkgver=19.0.0
pkgrel=1
arch=(any)
package() { install -Dm755 /dev/null "$pkgdir/usr/lib/claude-desktop/claude-desktop"; install -d "$pkgdir/usr/bin"; ln -s ../lib/claude-desktop/claude-desktop "$pkgdir/usr/bin/claude-desktop"; }
EOF
chown -R builder: "$old"
run_as "cd $old && makepkg -f >/dev/null 2>&1"
pacman -U --noconfirm "$old"/claude-desktop-19.0.0-1-any.pkg.tar.* >/dev/null

u=/home/alice
useradd -m alice
mkdir -p $u/.config/Claude/vm_bundles $u/.claude/projects
echo '{"theme":"dark"}' >$u/.config/Claude/config.json
echo 'chat-cache' >$u/.config/Claude/Local\ Storage.db
dd if=/dev/zero of=$u/.config/Claude/vm_bundles/rootfs.img bs=1 count=0 seek=50M 2>/dev/null
echo 'memory' >$u/.claude/CLAUDE.md
echo 'session' >$u/.claude/projects/s1.jsonl
echo '{}' >$u/.claude.json
chown -R alice: $u
snap() { (cd $u && find .config/Claude .claude .claude.json -exec stat -c '%n %s %Y %a' {} \; | sort; cat .config/Claude/config.json .claude/CLAUDE.md) | sha256sum; }
before=$(snap)

# backup first, like the README says
su alice -c "cd ~ && bash /src/backup-claude-data.sh" >/dev/null || fail "backup script"
b=$(ls -d $u/Documents/claude-desktop-backup-*)
[[ $(find "$b" -name .claude -type d | wc -l) -eq 1 ]] || fail "backup nested a folder"
cmp -s $u/.claude/CLAUDE.md "$b/.claude/CLAUDE.md" && cmp -s $u/.config/Claude/config.json "$b/.config/Claude/config.json" \
  && [[ -f $b/.claude.json && -f $b/.config/Claude/vm_bundles/rootfs.img && -f $b/RESTORE.txt ]] || fail "backup incomplete"
sleep 1; su alice -c "bash /src/backup-claude-data.sh --skip-vm" >/dev/null || fail "backup --skip-vm"
[[ -n $(ls -d $u/Documents/claude-desktop-backup-* | while read -r d; do [[ -e $d/.config/Claude/vm_bundles ]] || echo "$d"; done) ]] || fail "--skip-vm still copied vm_bundles"
pass "backup script copies everything (and --skip-vm skips the VM images)"
rm -rf $u/Documents   # keep the before/after snapshot about the app data only

pacman -Udd "$pkgfile" < <(yes) >/dev/null || fail "pacman -U over existing claude-desktop"
pacman -Q claude-desktop-arch >/dev/null || fail "new package not installed"
pacman -Q claude-desktop 2>/dev/null | grep -q '^claude-desktop ' && fail "old package still installed"
[[ ! -e /tmp/postinst-ran ]] || fail "Debian postinst ran"
out=$(su alice -c "WAYLAND_DISPLAY=wayland-0 claude-desktop --x")
[[ $out == "fake claude 20.1.0 --ozone-platform=wayland --x" ]] || fail "launcher output: $out"
out=$(su alice -c "claude-desktop --x")
[[ $out == "fake claude 20.1.0 --x" ]] || fail "launcher output on X11: $out"
echo '--enable-foo # comment' >$u/.config/claude-desktop-flags.conf; chown alice: $u/.config/claude-desktop-flags.conf
out=$(su alice -c "WAYLAND_DISPLAY=w claude-desktop --ozone-platform=x11")
[[ $out == "fake claude 20.1.0 --enable-foo --ozone-platform=x11" ]] || fail "launcher flags/override: $out"
rm $u/.config/claude-desktop-flags.conf
[[ $(snap) == "$before" ]] || fail "user data changed after swap"
pass "replaces the installed claude-desktop; launcher works; user data unchanged"

# upgrade
mkrepo 20.2.0; chown -R builder: "$work"
upd >/dev/null || fail "update.sh second version"
cp "$work/claude-desktop_20.2.0_amd64.deb" "$work/pkg/"; chown -R builder: "$work"
run_as "cd $work/pkg && makepkg -f --nodeps >/dev/null 2>&1" || fail "makepkg 20.2.0"
pacman -Udd --noconfirm "$work"/pkg/claude-desktop-arch-20.2.0-1-x86_64.pkg.tar.* >/dev/null || fail "upgrade"
[[ $(snap) == "$before" ]] || fail "user data changed after upgrade"
pass "upgrade keeps user data"

pacman -Rdd --noconfirm claude-desktop-arch >/dev/null || fail "remove"
[[ $(snap) == "$before" ]] || fail "user data changed after removal"
pass "removal keeps user data"

command -v namcap >/dev/null && { echo "== namcap (informational)"; namcap "$work/pkg/PKGBUILD" || true; }
echo "All tests passed."
