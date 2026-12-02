#!/usr/bin/env bash
set -euo pipefail
umask 077
if (( EUID == 0 )); then echo 'Execute como usuario normal, sem sudo.' >&2; exit 1; fi
command -v pacman >/dev/null || { echo 'Requer Arch Linux ou derivado com pacman.' >&2; exit 1; }
command -v curl >/dev/null || { echo 'Instale curl antes de continuar.' >&2; exit 1; }
[[ -r /dev/tty && -w /dev/tty ]] || { echo 'Execute em um terminal interativo.' >&2; exit 1; }
args=(--yes)
for arg in "$@"; do
  case "$arg" in
    -b|--bongo-cat) args+=(--bongo-cat) ;;
    *) echo "Opcao desconhecida: $arg" >&2; exit 1 ;;
  esac
done
base='https://github.com/Nunory/Desktop-Dux-Backup/releases/download/v2.3.8'
raw='https://raw.githubusercontent.com/Nunory/Desktop-Dux-Backup/main'
installer='Backup-Desktop-Dux-V2.3.24.sh'
archive='desktop-backup.tar.gz'
installer_sha='29dc12ba2683af41d9f9d61442f5bb73c72866945bc34595123d7c7303322e4d'
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
download() {
  printf '\nBaixando %s...\n' "$2"
  curl --fail --location --show-error --retry 3 --proto '=https' --proto-redir '=https' -o "$tmp/$2" "$1"
}
download "$raw/$installer" "$installer"
download "$base/SHA256SUMS" SHA256SUMS
download "$base/$archive" "$archive"
check_sha() {
  local file=$1 expected=$2 actual
  [[ $expected =~ ^[[:xdigit:]]{64}$ ]] || { echo "Checksum invalido: $file" >&2; exit 1; }
  actual=$(sha256sum "$tmp/$file"); actual=${actual%% *}
  [[ ${actual,,} == ${expected,,} ]] || { echo "Falha de integridade: $file" >&2; exit 1; }
}
check_sha "$installer" "$installer_sha"
expected=$(awk -v n="$archive" '$2==n {print $1}' "$tmp/SHA256SUMS")
check_sha "$archive" "$expected"
bash -n "$tmp/$installer"
gzip -t "$tmp/$archive"
echo 'Downloads verificados. Iniciando restauracao automatica V2.3.24.'
bash "$tmp/$installer" restore "$tmp/$archive" "${args[@]}" </dev/tty
