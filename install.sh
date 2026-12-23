#!/bin/bash
# install.sh: install or update Claude Desktop on an Arch-based system,
# using this UNOFFICIAL package (not made or endorsed by Anthropic).
#
#   curl -fsSL https://raw.githubusercontent.com/Zohaib8090/claude-desktop-arch/HEAD/install.sh | bash
#
# What it does, in order:
#   1. checks this is an Arch-based system (pacman + makepkg) and that you
#      are a normal user, not root;
#   2. installs the build tools if they are missing (base-devel), with sudo;
#   3. downloads this repo's recipe (PKGBUILD + scripts) into a temporary
#      folder; no git needed;
#   4. runs update.sh, which reads Anthropic's GPG-signed apt index and picks
#      the newest version and its SHA-256;
#   5. if you already have that version, stops; otherwise builds the package
#      with makepkg (the app itself is downloaded from Anthropic's server,
#      downloads.claude.ai, and checked against that SHA-256) and installs it.
#      If an older claude-desktop package (AUR / Chaotic-AUR) is installed,
#      pacman asks to replace it: answer y.
#   6. deletes the temporary folder.
# It never touches your home folder's Claude data (~/.config/Claude, ~/.claude).
#
# Options:  --backup   back up your Claude data to ~/Documents first
#           --force    rebuild even if you already have the newest version

# Everything is inside main(), so a half-downloaded script runs nothing.
main() {
  set -euo pipefail

  local repo=${CLAUDE_ARCH_TARBALL:-https://github.com/Zohaib8090/claude-desktop-arch/archive/HEAD.tar.gz}
  local backup=0 force=0 arg
  for arg in "$@"; do
    case $arg in
      --backup) backup=1 ;;
      --force) force=1 ;;
      -h | --help) sed -n '2,26p' "${BASH_SOURCE[0]:-/dev/null}" 2>/dev/null || true; return 0 ;;
      *) echo "Unknown option: $arg (use --backup or --force)" >&2; return 1 ;;
    esac
  done

  say() { printf '\033[1m==> %s\033[0m\n' "$*"; }
  die() { printf '\033[1;31mError:\033[0m %s\n' "$*" >&2; exit 1; }

  echo "Claude Desktop for Arch Linux (unofficial package, not affiliated with Anthropic)"
  echo

  # 1. Arch-based?
  if ! command -v pacman >/dev/null; then
    cat >&2 <<'EOF'
This installer is for Arch Linux and Arch-based systems (Manjaro, EndeavourOS,
CachyOS, Garuda, Zohara OS ...). This system has no pacman.

  - Ubuntu / Debian: use Anthropic's official package instead:
      https://code.claude.com/docs/en/desktop-linux
  - Fedora and others: Claude Desktop isn't available yet; the Claude Code
    command-line tool works there.
EOF
    exit 1
  fi
  [[ $EUID -ne 0 ]] || die "run this as your normal user, not with sudo. It asks for your password when it needs it."
  case $(uname -m) in x86_64 | aarch64) ;; *) die "only x86_64 and aarch64 are supported (this is $(uname -m))." ;; esac

  # 2. Build tools
  local missing=()
  local t
  for t in makepkg curl gpg bsdtar fakeroot sudo; do command -v "$t" >/dev/null || missing+=("$t"); done
  if (( ${#missing[@]} )); then
    command -v sudo >/dev/null || die "missing: ${missing[*]}. Install base-devel as root first: pacman -S --needed base-devel curl gnupg"
    say "Installing build tools (base-devel, curl, gnupg)"
    sudo pacman -S --needed --noconfirm base-devel curl gnupg
  fi

  # 3. Recipe into a temp folder
  local work
  work=$(mktemp -d "${TMPDIR:-/tmp}/claude-desktop-arch.XXXXXX")
  # shellcheck disable=SC2064  # expand now: $work is local to main()
  trap "rm -rf -- $(printf '%q' "$work")" EXIT
  say "Downloading the package recipe"
  curl -fsSL --proto '=https,file' "$repo" | tar -xz -C "$work" --strip-components=1 \
    || die "could not download $repo"
  [[ -f $work/PKGBUILD && -x $work/update.sh ]] || die "the downloaded recipe looks incomplete."

  # Optional backup
  if (( backup )); then
    say "Backing up your Claude data to ~/Documents (VM images skipped)"
    bash "$work/backup-claude-data.sh" --skip-vm
  fi

  # 4. Newest signed version
  say "Checking Anthropic's signed repository for the newest version"
  (cd "$work" && ./update.sh) || die "update.sh stopped (see above). Nothing was installed."
  local newest installed=""
  newest=$(sed -n 's/^pkgver=\([^ ]*\).*/\1/p' "$work/PKGBUILD")
  local rel; rel=$(sed -n 's/^pkgrel=\([^ ]*\).*/\1/p' "$work/PKGBUILD")
  installed=$(pacman -Q claude-desktop-arch 2>/dev/null | awk '{print $2}') || true

  if [[ -n $installed && $installed == "$newest-$rel" ]] && (( ! force )); then
    say "You already have the newest version ($installed). Nothing to do."
    return 0
  fi
  if [[ -n $installed ]]; then
    echo "Installed: $installed  ->  newest: $newest-$rel"
  elif pacman -Q claude-desktop >/dev/null 2>&1; then
    echo "Found the AUR / Chaotic-AUR claude-desktop ($(pacman -Q claude-desktop | awk '{print $2}'))."
    echo "pacman will ask to remove it and install this package in its place: answer y."
    echo "Your chats, settings and sign-in are kept."
  fi

  if pgrep -f '/usr/lib/claude-desktop/' >/dev/null 2>&1; then
    echo
    echo "Claude Desktop is running. Quit it (tray icon too) before the install finishes,"
    echo "then open it again afterwards."
  fi

  # 5. Build + install
  say "Building claude-desktop-arch $newest (downloads about 200 MB from Anthropic)"
  # When run as "curl ... | bash", our stdin is the pipe, so pacman's
  # questions would get no answer. Read them from the terminal instead.
  local -a build=(makepkg -si --needed)
  # shellcheck disable=SC2206
  build+=(${CLAUDE_ARCH_MAKEPKG_FLAGS:-})
  if [[ ! -t 0 ]] && { : </dev/tty; } 2>/dev/null; then
    (cd "$work" && "${build[@]}" </dev/tty) || die "build or install failed (see above)."
  else
    (cd "$work" && "${build[@]}") || die "build or install failed (see above)."
  fi

  echo
  say "Done: $(pacman -Q claude-desktop-arch 2>/dev/null || echo 'claude-desktop-arch installed')"
  echo "Open Claude from your app menu, or run: claude-desktop"
  echo "To update later, run the same command again."
}

main "$@"
