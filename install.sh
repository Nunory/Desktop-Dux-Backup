#!/usr/bin/env bash
set -euo pipefail
umask 077
if (( EUID == 0 )); then echo 'Execute como usuario normal, sem sudo.' >&2; exit 1; fi
command -v pacman >/dev/null || { echo 'Requer Arch Linux ou derivado com pacman.' >&2; exit 1; }
command -v curl >/dev/null || { echo 'Instale curl antes de continuar.' >&2; exit 1; }
[[ -r /dev/tty && -w /dev/tty ]] || { echo 'Execute em um terminal interativo.' >&2; exit 1; }
base='https://github.com/Nunory/Desktop-Dux-Backup/releases/download/v2.3.8'
installer='Backup-Desktop-Dux-V2.3.8.sh'
archive='desktop-backup.tar.gz'
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
for file in SHA256SUMS "$installer" "$archive"; do
  printf '\nBaixando %s...\n' "$file"
  curl --fail --location --show-error --retry 3 --proto '=https' --proto-redir '=https' -o "$tmp/$file" "$base/$file"
done
for file in "$installer" "$archive"; do
  expected=$(awk -v n="$file" '$2==n {print $1}' "$tmp/SHA256SUMS")
  [[ $expected =~ ^[[:xdigit:]]{64}$ ]] || { echo "Checksum invalido: $file" >&2; exit 1; }
  actual=$(sha256sum "$tmp/$file"); actual=${actual%% *}
  [[ ${actual,,} == ${expected,,} ]] || { echo "Falha de integridade: $file" >&2; exit 1; }
done
bash -n "$tmp/$installer"
gzip -t "$tmp/$archive"
echo 'Downloads verificados. Iniciando restauracao V2.3.8.'
bash "$tmp/$installer" restore "$tmp/$archive" </dev/tty
