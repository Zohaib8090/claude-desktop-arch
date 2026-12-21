#!/bin/bash
# backup-claude-data.sh: copy your Claude Desktop data to a safe folder
# BEFORE you switch packages. It only reads your data and writes a new
# backup folder. It never deletes, moves or changes anything.
#
# What it copies (whatever exists):
#   ~/.config/Claude                    the desktop app's data: settings, local
#                                       chat cache, Cowork files, extensions
#   ~/.claude  and  ~/.claude.json      Claude Code's sessions, memory files
#                                       and settings (used by the desktop app's
#                                       Code tab too)
#   ~/.config/claude-desktop-flags.conf your launcher flags, if you made one
#
# Where it goes: ~/Documents/claude-desktop-backup-<date>_<time> (a new folder each run)
#
# Usage:
#   ./backup-claude-data.sh             back up everything
#   ./backup-claude-data.sh --skip-vm   skip the Cowork VM images in
#                                       ~/.config/Claude/vm_bundles (can be
#                                       10-20 GB; the app downloads a fresh
#                                       one if it is missing)

set -euo pipefail

[[ $EUID -ne 0 ]] || { echo "Run this as your normal user, not with sudo." >&2; exit 1; }

skip_vm=0
[[ ${1:-} == --skip-vm ]] && skip_vm=1

home=${HOME:?HOME is not set}
dest="$home/Documents/claude-desktop-backup-$(date +%Y-%m-%d_%H%M%S)"
[[ ! -e $dest ]] || { echo "$dest already exists; wait a second and run again." >&2; exit 1; }

if pgrep -f '/usr/lib/claude-desktop/' >/dev/null 2>&1; then
  echo "Claude Desktop is running. Quit it first (including the tray icon)," >&2
  echo "so its databases are not copied half-written. Then run this again." >&2
  exit 1
fi

items=(.config/Claude .claude .claude.json .config/claude-desktop-flags.conf)
found=()
for i in "${items[@]}"; do
  [[ -e $home/$i ]] && found+=("$i")
done
if (( ${#found[@]} == 0 )); then
  echo "Found none of: ${items[*]} in $home. Nothing to back up." >&2
  echo "Check with:  ls -a ~/.config | grep -i claude" >&2
  exit 1
fi

echo "Will copy into $dest:"
for i in "${found[@]}"; do
  printf '  ~/%-38s %s\n' "$i" "$(du -sh "$home/$i" 2>/dev/null | cut -f1)"
done
(( skip_vm )) && echo "  (skipping ~/.config/Claude/vm_bundles)"

free_kb=$(df -Pk "$home" | awk 'NR==2{print $4}')
need_kb=0
for i in "${found[@]}"; do
  if (( skip_vm )) && [[ $i == .config/Claude ]]; then
    kb=$(du -sk --exclude=vm_bundles "$home/$i" | cut -f1)
  else
    kb=$(du -sk "$home/$i" | cut -f1)
  fi
  need_kb=$(( need_kb + kb ))
done
if (( need_kb > free_kb )); then
  echo "Not enough free space: need about $((need_kb/1024)) MB, have $((free_kb/1024)) MB." >&2
  echo "Try --skip-vm, or free some space." >&2
  exit 1
fi

mkdir -p "$dest"
for i in "${found[@]}"; do
  mkdir -p "$dest/$(dirname "$i")"
  if (( skip_vm )) && [[ $i == .config/Claude ]]; then
    # copy everything except vm_bundles
    mkdir -p "$dest/$i"
    (cd "$home/$i" && find . -mindepth 1 -maxdepth 1 ! -name vm_bundles -exec cp -a --sparse=always {} "$dest/$i/" \;)
  else
    cp -a --sparse=always "$home/$i" "$dest/$i"
  fi
done

# Quick check that the copy is complete (file counts match).
for i in "${found[@]}"; do
  if (( skip_vm )) && [[ $i == .config/Claude ]]; then
    src_n=$(find "$home/$i" -path "$home/$i/vm_bundles" -prune -o -print | wc -l)
  else
    src_n=$(find "$home/$i" -print | wc -l)
  fi
  dst_n=$(find "$dest/$i" -print 2>/dev/null | wc -l)
  if [[ $src_n != "$dst_n" ]]; then
    echo "Warning: ~/$i has $src_n entries but the backup has $dst_n. Check it before switching." >&2
  fi
done

cat >"$dest/RESTORE.txt" <<EOF
Backup of Claude Desktop data made $(date) by backup-claude-data.sh.

To restore (with Claude Desktop closed), copy the folders back, for example:
  cp -a "$dest/.config/Claude" ~/.config/
  cp -a "$dest/.claude" ~/
Only do this if your data is actually missing; it overwrites what is there.

Your sign-in is kept in your keyring (KWallet / GNOME Keyring), not in this
backup, and switching packages does not touch the keyring.
EOF

echo
echo "Done. Backup is in: $dest"
du -sh "$dest" | cut -f1 | sed 's/^/Total size: /'
