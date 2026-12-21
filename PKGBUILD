# Maintainer: Zohaib Baig (Zohaib8090 on GitHub)
#
# UNOFFICIAL community package. Not made, affiliated with or endorsed by
# Anthropic. "Claude" is a trademark of Anthropic.
#
# How it works: nothing is compiled. makepkg downloads Anthropic's own
# Debian package (.deb) from Anthropic's apt repository, checks its SHA-256,
# and copies the files inside it into an Arch package. The .deb's install
# scripts are NOT run: they only register an apt repository and an Ubuntu
# AppArmor rule, neither of which exists on Arch.
#
# This package never reads, writes or deletes anything in your home folder.
# Your chats, memory and settings in ~/.config/Claude and ~/.claude stay
# exactly where they are on install, upgrade and removal.

pkgname=claude-desktop-arch
_upstream=claude-desktop
_debver=19.39161.7   # Anthropic's version string, exactly as in their repo
pkgver=19.39161.7    # same, made safe for pacman (update.sh keeps both in sync)
pkgrel=1
pkgdesc="(Unofficial) Arch package of Anthropic's Claude Desktop app, repackaged from the official .deb"
arch=('x86_64' 'aarch64')
url="https://github.com/Zohaib8090/claude-desktop-arch"
license=('LicenseRef-Proprietary')

# Drop-in replacement for the AUR / Chaotic-AUR "claude-desktop" package:
# same files in the same places, so pacman swaps one for the other.
provides=('claude-desktop')
conflicts=('claude-desktop' 'claude-desktop-bin' 'claude-desktop-appimage')
replaces=('claude-desktop')

# Translated from the .deb's Depends: line, plus libraries the Electron
# binaries link directly. alsa-lib is only "Recommends" on Debian but
# Chromium needs it for sound.
depends=('alsa-lib' 'at-spi2-core' 'bubblewrap' 'cairo' 'dbus' 'expat'
         'gcc-libs' 'glib2' 'glibc' 'gtk3' 'hicolor-icon-theme' 'libcap-ng'
         'libcups' 'libdrm' 'libnotify' 'libpipewire' 'libseccomp' 'libsecret'
         'libx11' 'libxcb' 'libxcomposite' 'libxdamage' 'libxext' 'libxfixes'
         'libxkbcommon' 'libxrandr' 'libxtst' 'mesa' 'nspr' 'nss' 'pango'
         'socat' 'systemd-libs' 'util-linux-libs' 'virtiofsd'
         'xdg-desktop-portal' 'xdg-utils')
# Cowork runs in a QEMU virtual machine (Debian "Recommends").
depends_x86_64=('qemu-system-x86' 'edk2-ovmf')
optdepends_aarch64=('qemu-system-aarch64: Cowork virtual machine'
                    'edk2-aarch64: UEFI firmware for the Cowork virtual machine')
optdepends=('kwallet: keep your sign-in saved on KDE Plasma'
            'gnome-keyring: keep your sign-in saved on GNOME and others'
            'libayatana-appindicator: tray icon'
            'openssh: SSH for remote sessions'
            'xdg-desktop-portal-kde: file pickers on KDE Plasma'
            'xdg-desktop-portal-gtk: file pickers on GTK desktops')

# Prebuilt Electron binaries: stripping can break them and gains nothing.
options=('!strip' '!debug')

# No .install file on purpose: nothing runs on install, upgrade or removal.

_pool="https://downloads.claude.ai/claude-desktop/apt/stable/pool/main/c/${_upstream}"
source=("${_upstream}-launcher.sh")
source_x86_64=("${_upstream}_${_debver}_amd64.deb::${_pool}/${_upstream}_${_debver}_amd64.deb")
source_aarch64=("${_upstream}_${_debver}_arm64.deb::${_pool}/${_upstream}_${_debver}_arm64.deb")
# Run ./update.sh before building: it re-reads the version and the .deb
# hashes from Anthropic's GPG-signed repository index and writes them here.
# (Current values: 19.39161.7, read by update.sh from Anthropic's signed index on 2026-12-21.)
sha256sums=('fab699dddb80e4992ac0c98b2c452539e758d024253fcb8827d13ee1b12ea0b4')
sha256sums_x86_64=('e16e367db914e2976f631c686d8faeb0572fc1f78382d10f33526883730c6dba')
sha256sums_aarch64=('6bc863db5da0664feb3811e27d04a9afe6ae617d3ed7516b092d773bc7d44ac7')

package() {
  # makepkg already unpacked the .deb (an "ar" archive) into $srcdir:
  # debian-binary, control.tar.* (metadata, unused) and data.tar.* (the files).
  local data
  data=$(find "$srcdir" -maxdepth 1 -name 'data.tar.*' -print -quit)
  [[ -n $data ]] || { echo "data.tar.* not found in the .deb" >&2; return 1; }
  bsdtar -xpf "$data" -C "$pkgdir"

  # Refuse to package anything outside system paths. A .deb that tried to
  # drop files into /home, /root or /etc/skel would be rejected here.
  local bad
  bad=$(cd "$pkgdir" && find . -mindepth 1 -maxdepth 1 ! -name usr ! -name opt ! -name etc -printf '%P\n')
  [[ -z $bad ]] || { echo "Unexpected top-level paths in .deb: $bad" >&2; return 1; }
  if [[ -d $pkgdir/etc ]]; then
    # Only Debian/apt files are allowed under /etc; drop them (apt does not exist here).
    rm -rf "$pkgdir/etc/apt" "$pkgdir/etc/apparmor.d" "$pkgdir/etc/default"
    rmdir "$pkgdir/etc" 2>/dev/null || {
      echo "Unexpected files under /etc in .deb:" >&2
      find "$pkgdir/etc" >&2
      return 1
    }
  fi

  # Upstream's /usr/bin/claude-desktop is a bare symlink to Electron. Replace
  # it with a launcher that turns on native Wayland when you're on Wayland.
  rm -f "$pkgdir/usr/bin/${_upstream}"
  install -Dm755 "${_upstream}-launcher.sh" "$pkgdir/usr/bin/${_upstream}"

  # Chromium's setuid sandbox helper (only a fallback on Arch kernels).
  if [[ -f $pkgdir/usr/lib/${_upstream}/chrome-sandbox ]]; then
    chmod 4755 "$pkgdir/usr/lib/${_upstream}/chrome-sandbox"
  fi

  # Debian-only leftovers.
  rm -rf "$pkgdir/usr/share/lintian" "$pkgdir/usr/share/keyrings"

  # Cowork looks for its VM tools at Debian paths. Point them at Arch's.
  if [[ ! -e $pkgdir/usr/bin/virtiofsd ]]; then
    ln -s ../lib/virtiofsd "$pkgdir/usr/bin/virtiofsd"
  fi
  if [[ $CARCH == x86_64 ]]; then
    install -d "$pkgdir/usr/share/edk2"
    ln -s x64/OVMF_CODE.4m.fd "$pkgdir/usr/share/edk2/OVMF_CODE_4M.fd"
    ln -s x64/OVMF_VARS.4m.fd "$pkgdir/usr/share/edk2/OVMF_VARS_4M.fd"
  fi

  # Arch puts non-standard licenses under /usr/share/licenses.
  if [[ -f $pkgdir/usr/share/doc/${_upstream}/copyright ]]; then
    install -Dm644 "$pkgdir/usr/share/doc/${_upstream}/copyright" \
      "$pkgdir/usr/share/licenses/$pkgname/LICENSE"
  fi
}
