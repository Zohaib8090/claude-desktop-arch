# claude-desktop-arch (Unofficial)

> **Unofficial community package.** This project is not made by, affiliated
> with, or endorsed by Anthropic. "Claude" and "Claude Desktop" are
> trademarks of Anthropic. The app itself is Anthropic's proprietary
> software, downloaded straight from Anthropic's own servers when you build.
> Use it at your own risk. For support with the app, go to Anthropic; for
> problems with this packaging, open an issue here.

An Arch Linux package for the Claude Desktop app, built from **Anthropic's
official Linux `.deb`**. This repo contains only a recipe (`PKGBUILD`) and a
few small scripts. It does **not** contain the app, the `.deb`, any binaries,
or any Anthropic logos or icons.

## Install or update in one command

You need an **Arch-based system** (Arch, Manjaro, EndeavourOS, CachyOS, Garuda,
Zohara OS ...) on x86_64 or ARM64, an internet connection, and your normal
user account with `sudo`. Open a terminal and paste:

```bash
curl -fsSL https://raw.githubusercontent.com/Zohaib8090/claude-desktop-arch/HEAD/install.sh | bash
```

That's it. The same command works for all three cases:

- **Fresh install:** it installs Claude Desktop. Open **Claude** from your app
  menu and sign in.
- **You already have the AUR / Chaotic-AUR `claude-desktop`:** pacman asks
  *"Remove claude-desktop? [y/N]"*: type `y`. Your chats, settings and
  sign-in are kept. To be extra safe, add `-s -- --backup` to make a copy of
  your Claude data in `~/Documents` first:
  ```bash
  curl -fsSL https://raw.githubusercontent.com/Zohaib8090/claude-desktop-arch/HEAD/install.sh | bash -s -- --backup
  ```
- **Updating later:** run the same command again. If you already have the
  newest version it says so and does nothing.

It asks for your password (for `sudo`) and to confirm the install. Quit
Claude Desktop before it finishes, then open it again.

What the command does: it downloads this repo's recipe into a temporary
folder, checks Anthropic's GPG-signed repository for the newest version,
downloads the app from **Anthropic's own server** (`downloads.claude.ai`, about
200 MB), checks its SHA-256, builds the package and installs it with pacman,
then deletes the temporary folder. Nothing comes from this repo but the
recipe. You can read [`install.sh`](install.sh) before running it, or run it
from a copy of the repo instead:

```bash
git clone https://github.com/Zohaib8090/claude-desktop-arch
cd claude-desktop-arch
./install.sh
```

**Not on Arch?** On Ubuntu or Debian, use Anthropic's official package:
[Claude Desktop on Linux](https://code.claude.com/docs/en/desktop-linux).
On Fedora and other distributions there is no Claude Desktop yet; the Claude
Code command-line tool works there.

## How the packaging works, in plain words

Anthropic ships Claude Desktop for Ubuntu/Debian as a `.deb` file. Arch can't
install `.deb` files directly, so this package converts it:

1. **Nothing is rebuilt from source.** Claude Desktop's source code isn't
   public, and we don't need it. The `.deb` already contains the finished app.
2. `makepkg` **downloads the `.deb`** from Anthropic's apt repository
   (`downloads.claude.ai`), the same place Ubuntu users get it from.
3. It **checks the SHA-256** of the download against the value in `PKGBUILD`.
   `update.sh` takes that value from Anthropic's **GPG-signed** repository
   index, after checking the signing key's fingerprint
   (`31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE`, published in
   [Anthropic's Linux docs](https://code.claude.com/docs/en/desktop-linux)).
4. It **unpacks** the `.deb` (it's just an archive) and copies the app's files
   into an Arch package. The `.deb`'s own install scripts are **not** run:
   they only add an apt repository and an Ubuntu AppArmor rule, which Arch
   doesn't have.
5. A few **small Arch fixes**: a launcher that turns on native Wayland (no
   blurry window), links so Cowork finds `virtiofsd` and the UEFI firmware at
   the paths it expects, and removal of Debian-only leftovers.
6. `pacman` installs the result like any other package.

## Your data is safe

- The package **never reads, writes or deletes anything in your home
  folder**, on install, upgrade or removal. There is no install script at
  all. Your chats, memory, settings and sign-in stay where they are:
  - `~/.config/Claude`: the desktop app's data (settings, local chat cache,
    Cowork files in `vm_bundles/`)
  - `~/.claude` and `~/.claude.json`: Claude Code's sessions, memory files and
    settings (the desktop app's Code tab uses these too)
  - your keyring (KWallet / GNOME Keyring): your sign-in
- It uses the **same app paths** as the AUR / Chaotic-AUR `claude-desktop`
  package (`/usr/lib/claude-desktop`, `/usr/bin/claude-desktop`), and it
  declares `provides`/`conflicts`/`replaces claude-desktop`, so pacman
  removes the old package and installs this one in one step, with no
  leftovers. The app finds your existing data exactly as before.
- The tests (below) check all of this: they swap out a stand-in
  `claude-desktop`, upgrade, and remove the package, and compare a user's
  `~/.config/Claude` and `~/.claude` before and after. They must be
  identical.

Still, **make a backup before you switch.** It costs a minute:

```bash
./backup-claude-data.sh
```

It copies whatever exists of `~/.config/Claude`, `~/.claude`,
`~/.claude.json` and `~/.config/claude-desktop-flags.conf` into a new folder
`~/Documents/claude-desktop-backup-<date>_<time>`, checks the copy, and
writes a `RESTORE.txt` there. It never deletes anything. Quit Claude Desktop
first (including the tray icon). If Cowork's VM images make it too big, use
`./backup-claude-data.sh --skip-vm` (the app downloads a fresh VM image if
it's missing).

## Switching from the AUR / Chaotic-AUR package, step by step

The one command above does all of this for you. If you'd rather do it by hand:

```bash
# 1. Quit Claude Desktop completely.

# 2. Get this repo
git clone https://github.com/Zohaib8090/claude-desktop-arch
cd claude-desktop-arch

# 3. Back up your data (see above)
./backup-claude-data.sh

# 4. Point the PKGBUILD at Anthropic's newest version (signature-checked)
./update.sh

# 5. Build and install. pacman asks to remove the old claude-desktop: answer y
makepkg -si

# 6. Open Claude Desktop and check your chats and settings are there.
```

After this, `yay`/`paru` stop offering the AUR `claude-desktop`, because it's
no longer installed. If you have the Chaotic-AUR repo enabled, it won't swap
it back either.

## Updates

A GitHub Action (`.github/workflows/check-update.yml`) checks Anthropic's
repository every 6 hours. When there's a new version it runs `update.sh`,
test-builds the real package in a clean Arch container, and **opens a pull
request**. Nothing is merged automatically. If Anthropic changed the app's
dependencies, the PR says so, so you can check `depends=()`.

After you merge a PR, on your laptop:

```bash
git pull
makepkg -si
```

One-time GitHub setting for the Action: **Settings > Actions > General >
Workflow permissions >** tick **Allow GitHub Actions to create and approve
pull requests**.

You can also update by hand at any time with `./update.sh && makepkg -si`.

## Files

| File | What it does |
| --- | --- |
| `PKGBUILD` | The recipe `makepkg` follows |
| `.SRCINFO` | Machine-readable summary of the PKGBUILD |
| `claude-desktop-launcher.sh` | Installed as `/usr/bin/claude-desktop`; adds Wayland support and reads optional flags from `~/.config/claude-desktop-flags.conf` |
| `install.sh` | One-command install, switch and update (see the top of this page) |
| `update.sh` | Finds the newest version and its hashes in Anthropic's signed apt index |
| `backup-claude-data.sh` | Backs up your Claude data to `~/Documents` |
| `tests/run-tests.sh` | Offline tests with a fake `.deb` and a fake signed repo |
| `tests/test-install.sh` | Offline tests for `install.sh` |

## Tests

```bash
docker run --rm --network none -v "$PWD":/src:ro archlinux:base-devel \
  bash /src/tests/run-tests.sh
docker run --rm --network none -v "$PWD":/src:ro archlinux:base-devel \
  bash /src/tests/test-install.sh
```

They need no network and never touch the real app. They check that
`update.sh` rejects a wrong key, a bad signature and a tampered index; that
the package builds, has no install script and nothing outside `/usr`; that it
swaps out an existing `claude-desktop`; that install, upgrade and removal
leave user data identical; and that the backup script makes a complete copy.

## Tips

- **Extra Electron flags**: put them in `~/.config/claude-desktop-flags.conf`,
  one or more per line (`#` starts a comment).
- **Signed out every launch on Hyprland, niri and similar**: add
  `--password-store=gnome-libsecret` (or `--password-store=kwallet6` on KDE)
  to that file.
- **Cowork** needs hardware virtualization turned on in your firmware, and
  `/dev/kvm`.

## License

The packaging files in this repo (PKGBUILD, scripts, tests, workflows) are
MIT-licensed; see `LICENSE`. Claude Desktop itself is proprietary software
owned by Anthropic and is not covered by this license.
