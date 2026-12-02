#!/usr/bin/env bash
set -euo pipefail
umask 077
# V2.3.12: integra Hyprimate Settings 1.4; preserva as correcoes da V2.3.11.
if (( EUID == 0 )); then echo 'Execute como seu usuario normal, sem sudo.' >&2; exit 1; fi
mode=${1:-}
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cfg=${XDG_CONFIG_HOME:-$HOME/.config}
state=${XDG_STATE_HOME:-$HOME/.local/state}
cache=${XDG_CACHE_HOME:-$HOME/.cache}
share=${XDG_DATA_HOME:-$HOME/.local/share}
configs=(hypr ghostty fastfetch fish environment.d matugen gtk-3.0 gtk-4.0 qt5ct qt6ct Kvantum)
copy_item() {
  local src=$1 dst=$2
  if [[ -d $src ]]; then mkdir -p -- "$dst"; cp -a -- "$src/." "$dst/"; printf '  Salvo: %s\n' "$src"
  elif [[ -f $src ]]; then mkdir -p -- "$(dirname "$dst")"; cp -L --preserve=mode,timestamps -- "$src" "$dst"; printf '  Salvo: %s\n' "$src"; fi
}
# Install the upstream store without adding third-party pacman repositories.
# Each step checks failure explicitly because restore treats this feature as optional.
install_cachyos_store() (
  local src="$work/cachyos-store-src" pkgdir="$work/cachyos-store-pkg" version digest ref
  echo 'Instalando CachyOS Package Installer...'
  sudo pacman -S --needed --noconfirm flatpak fuse2 pacman-contrib polkit archlinux-appstream-data kimageformats qt6-wayland || return 1
  if command -v cachyos-pi >/dev/null; then
    echo 'Loja ja instalada.'
  elif pacman -Si cachyos-packageinstaller >/dev/null 2>&1; then
    sudo pacman -S --needed --noconfirm cachyos-packageinstaller || return 1
  else
    sudo pacman -S --needed --noconfirm base-devel cmake git ninja qt6-base qt6-declarative qt6-tools appstream-qt elfutils vulkan-headers || return 1
    # Prefer an exact release tag if upstream publishes one. The documented develop
    # branch is the fallback; report its commit and actual version rather than guessing.
    ref=develop
    for candidate in v2.0.2 2.0.2; do
      if git ls-remote --exit-code --tags https://github.com/CachyOS/packageinstaller.git "refs/tags/$candidate" >/dev/null 2>&1; then ref=$candidate; break; fi
    done
    git clone --depth=1 --branch "$ref" https://github.com/CachyOS/packageinstaller.git "$src" || return 1
    git -C "$src" rev-parse HEAD || return 1
    version=$(python - "$src/CMakeLists.txt" <<'PYSTORE'
import re,sys
from pathlib import Path
m=re.search(r'project\s*\(\s*cachyos-pi\s+VERSION\s+([0-9]+(?:\.[0-9]+)+)\b',Path(sys.argv[1]).read_text(),re.I)
if not m: raise SystemExit('Versao da loja nao identificada.')
print(m.group(1))
PYSTORE
    ) || return 1
    [[ $version =~ ^[0-9]+(\.[0-9]+)+$ ]] || return 1
    echo "Compilando versao $version (referencia $ref), com dois processos para limitar uso de RAM."
    mkdir -p "$pkgdir" || return 1
    git -C "$src" archive --format=tar.gz --prefix=packageinstaller/ HEAD > "$pkgdir/source.tar.gz" || return 1
    digest=$(sha256sum "$pkgdir/source.tar.gz") || return 1
    digest=${digest%% *}
    # Local package recipe: builds as the user, stages into pkgdir, installs through pacman.
    cat > "$pkgdir/PKGBUILD" <<'PKGSTORE'
pkgname=cachyos-packageinstaller
pkgver=@VERSION@
pkgrel=1
pkgdesc='CachyOS Package Installer (built locally from upstream source)'
arch=('x86_64')
url='https://github.com/CachyOS/packageinstaller'
license=('GPL-3.0-only')
depends=('qt6-base' 'qt6-declarative' 'qt6-wayland' 'appstream-qt' 'archlinux-appstream-data' 'polkit' 'elfutils' 'kimageformats' 'pacman')
makedepends=('cmake' 'ninja' 'git' 'qt6-tools' 'vulkan-headers')
optdepends=('paru: AUR support' 'flatpak: Flatpak support' 'fuse2: AppImage support' 'pacman-contrib: update checks')
source=('source.tar.gz')
sha256sums=('@SHA256@')
build() {
  cmake -S "$srcdir/packageinstaller" -B "$srcdir/build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr -DBUILD_TESTING=OFF
  cmake --build "$srcdir/build" --parallel 2
}
package() {
  DESTDIR="$pkgdir" cmake --install "$srcdir/build"
}
PKGSTORE
    sed -i -e "s/@VERSION@/$version/" -e "s/@SHA256@/$digest/" "$pkgdir/PKGBUILD" || return 1
    (cd "$pkgdir" && makepkg -si --needed --noconfirm) || return 1
  fi
  command -v cachyos-pi >/dev/null || return 1
  # Upstream uses paru for AUR review/builds, not yay. Keep existing helpers.
  if ! command -v paru >/dev/null; then
    if pacman -Si paru >/dev/null 2>&1; then
      sudo pacman -S --needed --noconfirm paru || return 1
    elif command -v yay >/dev/null; then
      yay -S --needed --noconfirm --answerclean None --answerdiff None --answeredit None --noremovemake paru-bin || return 1
    else
      echo 'Loja instalada, mas suporte AUR requer paru. Instale paru separadamente.' >&2
      return 1
    fi
  fi
  echo 'CachyOS Package Installer instalado. Abra pelo menu ou execute cachyos-pi.'
  echo 'AUR, Flatpak e AppImage podem ser ativados nas configuracoes da loja.'
)
# Reset only wallpaper selection/state, not widgets or unrelated DMS settings.
# Operates on the temporary extracted backup, never on the original archive.
reset_dms_wallpaper() {
  python - "$1" <<'PYWALL'
from pathlib import Path
import json, re, sys
root = Path(sys.argv[1])
keys = {
    'wallpaper', 'wallpaperpath', 'wallpaperpaths', 'monitorwallpapers',
    'wallpaperpermonitor', 'permonitorwallpapers', 'wallpaperspermonitor',
    'wallpaperhistory', 'wallpaperfolder', 'wallpaperdirectory', 'wallpaperfolders',
    'wallpaperdirectories', 'wallpapercustompath', 'customwallpaperpath',
    'lastwallpaper', 'lastwallpaperpath', 'currentwallpaper', 'currentwallpaperpath',
    'lockscreenwallpaperpath', 'lockscreenwallpaper', 'disablebuiltinwallpapers',
    'wallpaperrandomize', 'wallpaperrotation', 'wallpaperrotationenabled',
    'wallpapercycling', 'wallpapercyclingenabled',
    'wallpaperplaylist', 'wallpaperplaylists', 'wallpaperslideshow',
    'wallpaperslideshowenabled', 'wallpaperenginepath', 'wallpaperenginelibrarypath',
}
def norm(k): return re.sub(r'[^a-z0-9]', '', k.lower())
def image_ref(v):
    return isinstance(v, str) and (v.startswith(('/', 'file://', 'we:', '~/')) or bool(re.search(r'\.(png|jpe?g|webp|gif|bmp|avif|mp4|webm)(?:$|[?#])', v, re.I)))
def contains_ref(v):
    if isinstance(v, dict): return any(contains_ref(x) for x in v.values())
    if isinstance(v, list): return any(contains_ref(x) for x in v)
    return image_ref(v)
def clean(v):
    if isinstance(v, list): return [clean(x) for x in v]
    if not isinstance(v, dict): return v
    out = {}
    for k, val in v.items():
        n = norm(k)
        if n in keys: continue
        # Cover newer selection fields containing actual image paths, while
        # retaining wallpaper widget settings, fill modes and unrelated options.
        if ('wallpaper' in n or ('matugen' in n and 'source' in n) or n in {'themesource','themesourcepath','sourcecolorimage','sourceimage','colorsourceimage'}) and contains_ref(val):
            continue
        out[k] = clean(val)
    return out
for name in ('dms', 'DankMaterialShell'):
    cfg = root/'user/config'/name
    state = root/'user/state'/name
    if cfg.is_symlink() or state.is_symlink(): continue
    candidates = [cfg/'settings.json', state/'session.json']
    if (cfg/'config.d').is_dir() and not (cfg/'config.d').is_symlink():
        candidates += sorted((cfg/'config.d').glob('*.json'))
    for p in candidates:
        if p.is_symlink():
            raise SystemExit(f'Configuracao DMS por link simbolico; revise: {p}')
        if not p.is_file(): continue
        data = json.loads(p.read_text(encoding='utf-8'))
        if not isinstance(data, dict): raise SystemExit(f'Configuracao DMS invalida: {p}')
        new = clean(data)
        if new != data:
            p.write_text(json.dumps(new, ensure_ascii=False, indent=2)+'\n', encoding='utf-8')
            print(f'Wallpaper: selecao antiga removida de {p.name}')
print('Wallpaper: DMS usara seus valores padrao; escolha outra imagem depois do login.')
PYWALL
}
# DMS supports one power profile provider at a time. Never remove an existing one.
install_power_services() {
  local provider='' service=''
  sudo pacman -S --needed --noconfirm upower || return 1
  sudo systemctl start upower.service || return 1
  if pacman -Q power-profiles-daemon >/dev/null 2>&1; then
    provider=power-profiles-daemon; service=power-profiles-daemon.service
  elif pacman -Q tuned >/dev/null 2>&1; then
    provider=tuned
    if ! pacman -Q tuned-ppd >/dev/null 2>&1; then
      echo 'TuneD existente preservado; instale tuned-ppd para integrar os perfis ao DMS.' >&2
      return 1
    fi
    sudo systemctl enable --now tuned.service || return 1
    service=tuned-ppd.service
  elif pacman -Q tlp >/dev/null 2>&1; then
    provider=tlp
    if ! pacman -Q tlp-pd >/dev/null 2>&1; then
      echo 'TLP existente preservado; instale tlp-pd para integrar os perfis ao DMS.' >&2
      return 1
    fi
    service=tlp-pd.service
  else
    sudo pacman -S --needed --noconfirm power-profiles-daemon || return 1
    provider=power-profiles-daemon; service=power-profiles-daemon.service
  fi
  sudo systemctl enable --now "$service" || return 1
  systemctl is-active --quiet "$service" || return 1
  echo "Gerenciamento de energia ativo: $provider; UPower instalado."
}
# Quick Capture needs an external recording backend; install both for real PCs and VMs.
install_capture_tools() {
  local pkg failed=0
  for pkg in wf-recorder ffmpeg gpu-screen-recorder; do
    if ! sudo pacman -S --needed --noconfirm "$pkg"; then
      printf 'Aviso: falha ao instalar %s.\n' "$pkg" >&2
      failed=1
    fi
  done
  if ! command -v wf-recorder >/dev/null && ! command -v gpu-screen-recorder >/dev/null; then
    echo 'Nenhum backend de gravacao disponivel.' >&2
    return 1
  fi
  if ((failed)); then return 1; fi
  echo 'Quick Capture: gravadores GPU e CPU e FFmpeg instalados.'
}
# Install applications from configured repositories first, then the AUR.
install_desktop_package() {
  local pkg=$1
  if pacman -Q "$pkg" >/dev/null 2>&1; then return 0; fi
  if pacman -Si "$pkg" >/dev/null 2>&1; then
    sudo pacman -S --needed --noconfirm "$pkg"; return $?
  fi
  if ! command -v yay >/dev/null && ! command -v paru >/dev/null; then
    if pacman -Si yay >/dev/null 2>&1; then
      sudo pacman -S --needed --noconfirm yay || return 1
    else
      git clone --depth=1 https://aur.archlinux.org/yay-bin.git "$work/apps-yay-bin" || return 1
      (cd "$work/apps-yay-bin" && makepkg -si --needed --noconfirm) || return 1
    fi
  fi
  if command -v yay >/dev/null; then
    yay -S --needed --noconfirm --answerclean None --answerdiff None --answeredit None --noremovemake "$pkg"
  else
    paru -S --needed --noconfirm --skipreview "$pkg"
  fi
}
install_edge() {
  echo 'Instalando Microsoft Edge Stable (binario oficial empacotado para Arch)...'
  [[ $(uname -m) == x86_64 ]] || { echo 'Edge Stable: este instalador suporta x86_64.' >&2; return 1; }
  install_desktop_package microsoft-edge-stable-bin || return 1
  command -v microsoft-edge-stable >/dev/null || return 1
}
# Fetch the official latest release asset, checking the published SHA256 when available.
download_spicetify_asset() {
  local repo=$1 pattern=$2 output=$3 info="$work/release-${1##*/}.json" details url digest
  curl --proto '=https' --tlsv1.2 -fsSL --retry 3 "https://api.github.com/repos/$repo/releases/latest" -o "$info" || return 1
  details=$(python - "$info" "$repo" "$pattern" <<'PYASSET'
import json,re,sys
from pathlib import Path
j=json.loads(Path(sys.argv[1]).read_text()); repo,pattern=sys.argv[2:]
assets=[a for a in j['assets'] if re.fullmatch(pattern,a['name'])]
if len(assets)!=1: raise SystemExit('Asset oficial nao identificado.')
a=assets[0]; url=a['browser_download_url']; digest=a.get('digest') or '-'
if not url.startswith('https://github.com/'+repo+'/releases/download/'): raise SystemExit('URL inesperada.')
if digest!='-' and not re.fullmatch(r'sha256:[a-fA-F0-9]{64}',digest): raise SystemExit('Digest inesperado.')
print(url); print(digest)
PYASSET
  ) || return 1
  url=${details%%$'\n'*}; digest=${details##*$'\n'}
  curl --proto '=https' --tlsv1.2 -fsSL --retry 3 "$url" -o "$output" || return 1
  if [[ $digest != - ]]; then
    printf '%s  %s\n' "${digest#sha256:}" "$output" | sha256sum -c - || return 1
  else
    echo 'Aviso: release sem digest SHA256 publicado pela API; download HTTPS oficial.'
  fi
}
install_spotify_marketplace() {
  local appstate="$state/desktop-dux-spotify" spcfg="${SPICETIFY_CONFIG:-$cfg/spicetify}" launcher="$HOME/.local/bin/desktop-dux-spotify" source_desktop=/usr/share/applications/spotify.desktop
  local dest_desktop="$share/applications/spotify.desktop" exe='' uid
  [[ $(uname -m) == x86_64 ]] || { echo 'Spotify nativo: este instalador suporta x86_64.' >&2; return 1; }
  echo 'Instalando Spotify e preparando Spicetify Marketplace...'
  sudo pacman -S --needed --noconfirm curl tar unzip acl gnupg python util-linux || return 1
  install_desktop_package spotify || return 1
  [[ -x /usr/bin/spotify && -d /opt/spotify/Apps && -f $source_desktop ]] || { echo 'Layout Spotify nativo nao reconhecido.' >&2; return 1; }
  uid=$(id -u)
  # Do not grant write access to every local user. No permission changes outside Spotify.
  sudo setfacl -m "u:$uid:rwX" /opt/spotify || return 1
  sudo setfacl -R -P -m "u:$uid:rwX" /opt/spotify/Apps || return 1
  mkdir -p "$appstate" "$HOME/.local/bin" "$share/applications" "$spcfg/CustomApps" || return 1
  if [[ -x $HOME/.spicetify/spicetify ]]; then exe="$HOME/.spicetify/spicetify"
  elif command -v spicetify >/dev/null; then exe=$(command -v spicetify)
  else
    download_spicetify_asset spicetify/cli 'spicetify-[0-9]+\.[0-9]+\.[0-9]+-linux-amd64\.tar\.gz' "$work/spicetify.tar.gz" || return 1
    mkdir -p "$HOME/.spicetify" || return 1
    tar --no-same-owner --no-same-permissions -xzf "$work/spicetify.tar.gz" -C "$HOME/.spicetify" || return 1
    exe="$HOME/.spicetify/spicetify"
  fi
  [[ -x $exe ]] && "$exe" --version || return 1
  if [[ ! -e $HOME/.local/bin/spicetify && ! -L $HOME/.local/bin/spicetify && $exe != "$HOME/.local/bin/spicetify" ]]; then
    ln -s "$exe" "$HOME/.local/bin/spicetify" || return 1
  fi
  # Persistent PATH for both supported shells; immediate path for child scripts.
  export PATH="$(dirname "$exe"):$HOME/.local/bin:$PATH"
  python - "$HOME" "$cfg" <<'PYPATH'
from pathlib import Path
import sys
home,cfg=map(Path,sys.argv[1:]); marker='# Desktop-Dux: PATH Spicetify'
p=home/'.bashrc'
if p.is_symlink() and not p.resolve().is_relative_to(home.resolve()): raise SystemExit('bashrc externo')
s=p.read_text() if p.exists() else ''
if marker not in s:
    with p.open('a') as f: f.write('\n'+marker+'\nexport PATH="$HOME/.spicetify:$HOME/.local/bin:$PATH"\n')
p=cfg/'fish/conf.d/91-desktop-dux-spicetify.fish'; p.parent.mkdir(parents=True,exist_ok=True)
if p.is_symlink() or (p.exists() and not p.read_text().startswith(marker)): raise SystemExit('Arquivo Fish existente nao gerenciado')
p.write_text(marker+'\nfish_add_path "$HOME/.spicetify" "$HOME/.local/bin"\n')
PYPATH
  [[ $? == 0 ]] || return 1
  # Download/extract in advance, without overwriting an existing Marketplace.
  if [[ ! -f $spcfg/CustomApps/marketplace/manifest.json ]]; then
    download_spicetify_asset spicetify/marketplace 'marketplace\.zip' "$work/marketplace.zip" || return 1
    unzip -q "$work/marketplace.zip" -d "$work/marketplace" || return 1
    [[ -f $work/marketplace/marketplace-dist/manifest.json ]] || { echo 'Estrutura do Marketplace inesperada.' >&2; return 1; }
    if [[ -e $spcfg/CustomApps/marketplace || -L $spcfg/CustomApps/marketplace ]]; then
      mv "$spcfg/CustomApps/marketplace" "$appstate/marketplace-anterior-$(date +%s%N)" || return 1
    fi
    mv "$work/marketplace/marketplace-dist" "$spcfg/CustomApps/marketplace" || return 1
  fi
  if [[ ! -f $spcfg/Themes/marketplace/color.ini ]]; then
    mkdir -p "$spcfg/Themes/marketplace" || return 1
    curl --proto '=https' --tlsv1.2 -fsSL --retry 3 https://raw.githubusercontent.com/spicetify/marketplace/main/resources/color.ini -o "$spcfg/Themes/marketplace/color.ini" || return 1
  fi
  # Record actual paths without sourcing untrusted configuration or requiring shell PATH.
  printf '%s\n' "$exe" > "$appstate/exe" || return 1
  printf '%s\n' "$spcfg" > "$appstate/config" || return 1
  printf '%s\n' "$cfg/spotify/prefs" > "$appstate/prefs" || return 1
  if [[ -L $launcher || ( -e $launcher && $(head -n 2 "$launcher" | tail -n 1) != '# Desktop-Dux Spotify launcher' ) ]]; then
    echo 'Lancador pessoal existente preservado.' >&2; return 1
  fi
  cat > "$launcher" <<'SPOTLAUNCH'
#!/usr/bin/env bash
# Desktop-Dux Spotify launcher
set -u
state=${XDG_STATE_HOME:-$HOME/.local/state}/desktop-dux-spotify
if [[ ! -r $state/exe || ! -r $state/config || ! -r $state/prefs ]]; then exec /usr/bin/spotify "$@"; fi
IFS= read -r exe < "$state/exe"
IFS= read -r SPICETIFY_CONFIG < "$state/config"
IFS= read -r prefs < "$state/prefs"
export SPICETIFY_CONFIG
export PATH="$(dirname "$exe"):$PATH"
finish_marketplace() (
  [[ -s $prefs && -x $exe ]] || return 1
  pgrep -u "$UID" -x spotify >/dev/null && return 1
  exec 9>"$state/apply.lock" || return 1
  flock -n 9 || return 1
  [[ ! -f $state/pending ]] && return 0
  pgrep -u "$UID" -x spotify >/dev/null && return 1
  "$exe" config spotify_path /opt/spotify || return 1
  "$exe" config prefs_path "$prefs" || return 1
  "$exe" config inject_css 1 || return 1
  "$exe" config replace_colors 1 || return 1
  theme=$("$exe" config current_theme) || return 1
  if [[ -z $theme ]]; then "$exe" config current_theme marketplace || return 1; fi
  "$exe" config custom_apps marketplace || return 1
  # First use or a stock Spotify update: backup and apply as usual.
  local output
  if output=$("$exe" backup apply 2>&1); then
    printf '%s\n' "$output"
  else
    printf '%s\n' "$output"
    # Already patched: only recover from the specific existing-backup error.
    if [[ $output == *'After clearing backup, Spotify cannot be backed up again'* ]]; then
      echo 'Spotify ja modificado: reaplicando com o backup existente.'
      "$exe" apply || return 1
    else
      return 1
    fi
  fi
  rm -f "$state/pending"
)
if [[ ${1:-} == --desktop-dux-configure ]]; then
  [[ ! -f $state/pending ]] && exit 0
  finish_marketplace >> "$state/marketplace.log" 2>&1
  exit $?
fi
if [[ -f $state/pending ]]; then
  finish_marketplace >> "$state/marketplace.log" 2>&1 || true
fi
if [[ ! -f $state/pending ]]; then exec /usr/bin/spotify "$@"; fi
# First use creates prefs. Never kill a user's Spotify session; finish once it closes.
/usr/bin/spotify "$@"
result=$?
if [[ -f $state/pending ]]; then
  finish_marketplace >> "$state/marketplace.log" 2>&1 || true
fi
exit "$result"
SPOTLAUNCH
  [[ $? == 0 ]] || return 1
  chmod 700 "$launcher" || return 1
  # Preserve the packaged menu entry and URI handler, replacing only its main Exec.
  python - "$source_desktop" "$dest_desktop" "$launcher" <<'PYDESKTOP'
from pathlib import Path
import re,sys,shutil
src,dst,launcher=map(Path,sys.argv[1:]); marker='# Desktop-Dux Spotify launcher'
if dst.is_symlink(): raise SystemExit('Lancador Spotify pessoal e link; preservado')
if dst.exists() and marker not in dst.read_text():
    backup=dst.with_name('spotify.desktop.desktop-dux-original')
    if not backup.exists(): shutil.copy2(dst,backup)
# Desktop Exec quoting: escape special chars, then escape backslashes for desktop-file syntax.
path=str(launcher).replace('%','%%')
path=re.sub(r'(["`$\\])',r'\\\1',path).replace('\\','\\\\')
lines=src.read_text().splitlines(); in_main=False; replaced=False
for i,line in enumerate(lines):
    if line.startswith('['): in_main=line=='[Desktop Entry]'
    if in_main and line.startswith('Exec='):
        match=re.match(r'Exec=(?:/usr/bin/)?spotify(?:\s+(.*))?$',line)
        if not match: raise SystemExit('Exec Spotify inesperado: '+line)
        lines[i]='Exec="'+path+'"'+(' '+match.group(1) if match.group(1) else '')
        replaced=True
if not replaced: raise SystemExit('Exec Spotify ausente')
dst.write_text(marker+'\n'+'\n'.join(lines)+'\n')
PYDESKTOP
  [[ $? == 0 ]] || return 1
  touch "$appstate/pending" || return 1
  if [[ -s $cfg/spotify/prefs ]] && ! pgrep -u "$UID" -x spotify >/dev/null; then
    if "$launcher" --desktop-dux-configure; then
      echo 'Spotify Marketplace aplicado.'; return 0
    fi
    echo "Aviso: aplicacao pendente; veja $appstate/marketplace.log" >&2
  fi
  echo 'Spotify e Marketplace preparados. Abra Spotify pelo menu; se for a primeira vez, entre na conta e feche o app. A configuracao sera aplicada automaticamente ao fechar ou na proxima abertura.'
}

# Install the approved DMS integration verbatim; compile native code for the installed Hyprland.
# No native plugin autoload: the DMS toggle owns it, including unloading and wobble restoration.
install_hyprimate() (
  local dmsdir=$1 dest stage saved conf binary cachebase fresh=0 update_ok=1
  command -v Hyprland >/dev/null || { echo 'Hyprland ausente; Hyprimate nao se aplica.' >&2; return 1; }
  echo 'Instalando Hyprimate + Hyprimate Settings 1.4.0...'
  sudo pacman -S --needed --noconfirm base-devel git cmake ninja meson cpio pkgconf nlohmann-json libpng libglvnd lua hyprpm hyprwayland-scanner python util-linux || return 1
  sudo -v || return 1
  cachebase="/var/cache/hyprpm/$(id -un)"
  # hyprpm builds against local installed headers; some versions cannot reload without a running compositor.
  if ! hyprpm update; then
    echo 'Aviso: hyprpm update retornou erro; verificando se a compilacao pode prosseguir.' >&2
    update_ok=0
  fi
  shopt -s nullglob
  local candidates=("$cachebase"/*/hyprimate.so)
  if (( ${#candidates[@]} == 0 )); then
    # Author-approved upstream only; do not answer other package prompts globally.
    printf 'y\n' | hyprpm add https://github.com/JustinBacher/hyprimate || return 1
    candidates=("$cachebase"/*/hyprimate.so)
    fresh=1
  elif (( ! update_ok )); then
    echo 'Atualizacao dos headers/plugins nao confirmada; evitando reutilizar biblioteca antiga.' >&2
    return 1
  fi
  if (( ${#candidates[@]} != 1 )); then
    echo 'Biblioteca Hyprimate ausente ou ambigua; confira hyprpm.' >&2; return 1
  fi
  binary=${candidates[0]}
  [[ -s $binary && -r $binary ]] || return 1
  # On an existing install, disable hyprpm autoload. Never enable here.
  # A newly added plugin is disabled by default in hyprpm.
  if (( ! fresh )) && ! hyprpm disable hyprimate; then
    echo 'Aviso: nao foi possivel confirmar a desativacao do carregamento pelo hyprpm.' >&2
    return 1
  fi
  [[ -d $dmsdir ]] || { echo 'Configuracao do Dank nao encontrada.' >&2; return 1; }
  dest="$dmsdir/plugins/hyprimateSettings"
  mkdir -p -- "$state" "$dmsdir/plugins" || return 1
  saved=$(mktemp -d "$state/hyprimate-backup.XXXXXXXX") || return 1
  stage=$(mktemp -d "$work/hyprimate-settings.XXXXXXXX") || return 1
  cat > "$stage/plugin.json" <<'DUX_HYPRIMATE_FILE_0'
{
  "id": "hyprimateSettings",
  "name": "Hyprimate Settings",
  "description": "Animações do Hyprland com cores personalizadas e controle de troca de áreas de trabalho.",
  "version": "1.4.0",
  "author": "Nunory",
  "type": "daemon",
  "component": "./Daemon.qml",
  "settings": "./Settings.qml",
  "icon": "material:animation",
  "permissions": [
    "settings_read",
    "settings_write"
  ],
  "requires_dms": ">=2.0.0"
}
DUX_HYPRIMATE_FILE_0
  [[ -s "$stage/plugin.json" ]] || return 1
  cat > "$stage/Settings.qml" <<'DUX_HYPRIMATE_FILE_1'
import QtQuick
import QtQuick.Controls as C
import qs.Common
import qs.Widgets
import qs.Modules.Plugins

PluginSettings {
    id: root
    pluginId: "hyprimateSettings"

    component ResetSlider: Column {
        id: item
        property var settings
        property string settingKey
        property string label
        property int defaultValue
        property int minimum: 0
        property int maximum: 100
        width: parent.width
        spacing: 3
        function resetValue() {
            control.value = defaultValue
            settings.saveValue(settingKey, defaultValue)
        }
        Component.onCompleted: {
            var n = Number(settings.loadValue(settingKey, defaultValue))
            control.value = isFinite(n) ? Math.max(minimum, Math.min(maximum, n)) : defaultValue
        }
        Row {
            width: parent.width
            spacing: 8
            StyledText {
                width: Math.max(0, parent.width - resetButton.width - numberText.width - 16)
                anchors.verticalCenter: parent.verticalCenter
                text: item.label
                color: Theme.surfaceText
            }
            C.ToolButton {
                id: resetButton
                width: 40
                height: 36
                hoverEnabled: true
                text: "↺"
                font.pixelSize: 20
                onClicked: item.resetValue()
                C.ToolTip.visible: hovered
                C.ToolTip.delay: 350
                C.ToolTip.text: "Redefinir para o padrão (" + item.defaultValue + "%)"
                background: Rectangle {
                    radius: 5
                    color: resetButton.hovered ? Theme.primary : "transparent"
                    opacity: resetButton.hovered ? 0.18 : 0
                }
                contentItem: Text {
                    text: resetButton.text
                    color: Theme.surfaceText
                    font: resetButton.font
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
            }
            StyledText {
                id: numberText
                width: 60
                horizontalAlignment: Text.AlignRight
                anchors.verticalCenter: parent.verticalCenter
                text: Math.round(control.value) + "%"
                color: Theme.surfaceText
            }
        }
        C.Slider {
            id: control
            width: parent.width
            height: 34
            from: item.minimum
            to: item.maximum
            stepSize: 1
            onMoved: item.settings.saveValue(item.settingKey, Math.round(value))
            background: Rectangle {
                x: control.leftPadding
                y: control.topPadding + (control.availableHeight - height) / 2
                width: control.availableWidth
                height: 12
                radius: 4
                color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.20)
                Rectangle {
                    width: control.visualPosition * parent.width
                    height: parent.height
                    radius: 4
                    color: Theme.primary
                }
            }
            handle: Rectangle {
                x: control.leftPadding + control.visualPosition * (control.availableWidth - width)
                y: control.topPadding + (control.availableHeight - height) / 2
                width: 5
                height: 25
                radius: 2
                color: Theme.primary
            }
        }
    }

    StyledText {
        width: parent.width
        text: "Hyprimate"
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Font.Bold
        color: Theme.surfaceText
    }
    StyledText {
        width: parent.width
        text: "Ative ou desative o Hyprimate pelo interruptor na lista de plugins. As preferências são salvas automaticamente."
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        wrapMode: Text.WordWrap
    }
    SelectionSetting {
        id: windowChoice
        settingKey: "windowStyle"
        label: "Efeito das janelas"
        defaultValue: "liquid"
        options: [
            {label: "Líquido", value: "liquid"},
            {label: "Tecido", value: "cloth"},
            {label: "Papel", value: "paper"},
            {label: "Fumaça", value: "smoke"}
        ]
        Component.onCompleted: {
            if (["liquid", "cloth", "paper", "smoke"].indexOf(value) < 0) {
                value = "liquid"
                root.saveValue("windowStyle", "liquid")
            }
        }
    }
    ToggleSetting {
        settingKey: "openEnabled"
        label: "Ao abrir janelas"
        defaultValue: true
    }
    ToggleSetting {
        settingKey: "closeEnabled"
        label: "Ao fechar janelas"
        defaultValue: true
    }
    ToggleSetting {
        settingKey: "moveEnabled"
        label: "Ao movimentar janelas"
        description: "Quando suportado pelo efeito."
        defaultValue: true
    }
    Column {
        width: parent.width
        visible: windowChoice.value === "liquid"
        height: visible ? implicitHeight : 0
        spacing: 8
        StyledText {
            width: parent.width
            text: "Líquido"
            font.pixelSize: Theme.fontSizeMedium
            font.weight: Font.Bold
            color: Theme.primary
        }
        ResetSlider {
            id: liquidStrengthControl
            settings: root
            settingKey: "liquidStrength"
            label: "Intensidade"
            defaultValue: 65
            minimum: 0
            maximum: 150
        }
        ResetSlider {
            id: liquidViscosityControl
            settings: root
            settingKey: "liquidViscosity"
            label: "Viscosidade"
            defaultValue: 75
            minimum: 0
            maximum: 100
        }
        ResetSlider {
            id: liquidElasticityControl
            settings: root
            settingKey: "liquidElasticity"
            label: "Elasticidade"
            defaultValue: 50
            minimum: 0
            maximum: 100
        }
        ResetSlider {
            id: liquidMomentumControl
            settings: root
            settingKey: "liquidMomentum"
            label: "Inércia"
            defaultValue: 50
            minimum: 0
            maximum: 100
        }
        C.Button {
            text: "↺ Redefinir efeito completo"
            onClicked: {
                liquidStrengthControl.resetValue()
                liquidViscosityControl.resetValue()
                liquidElasticityControl.resetValue()
                liquidMomentumControl.resetValue()
            }
        }
    }
    Column {
        width: parent.width
        visible: windowChoice.value === "cloth"
        height: visible ? implicitHeight : 0
        spacing: 8
        StyledText {
            width: parent.width
            text: "Tecido"
            font.pixelSize: Theme.fontSizeMedium
            font.weight: Font.Bold
            color: Theme.primary
        }
        ResetSlider {
            id: clothStrengthControl
            settings: root
            settingKey: "clothStrength"
            label: "Intensidade"
            defaultValue: 65
            minimum: 0
            maximum: 150
        }
        ResetSlider {
            id: clothGravityControl
            settings: root
            settingKey: "clothGravity"
            label: "Gravidade"
            defaultValue: 100
            minimum: 0
            maximum: 300
        }
        ResetSlider {
            id: clothFlutterControl
            settings: root
            settingKey: "clothFlutter"
            label: "Ondulação"
            defaultValue: 50
            minimum: 0
            maximum: 100
        }
        C.Button {
            text: "↺ Redefinir efeito completo"
            onClicked: {
                clothStrengthControl.resetValue()
                clothGravityControl.resetValue()
                clothFlutterControl.resetValue()
            }
        }
    }
    Column {
        width: parent.width
        visible: windowChoice.value === "paper"
        height: visible ? implicitHeight : 0
        spacing: 8
        StyledText {
            width: parent.width
            text: "Papel"
            font.pixelSize: Theme.fontSizeMedium
            font.weight: Font.Bold
            color: Theme.primary
        }
        ResetSlider {
            id: paperCrumpleControl
            settings: root
            settingKey: "paperCrumple"
            label: "Amassamento"
            defaultValue: 60
            minimum: 0
            maximum: 100
        }
        ResetSlider {
            id: paperFoldsControl
            settings: root
            settingKey: "paperFolds"
            label: "Densidade de dobras"
            defaultValue: 55
            minimum: 0
            maximum: 100
        }
        ResetSlider {
            id: paperShadingControl
            settings: root
            settingKey: "paperShading"
            label: "Sombreamento"
            defaultValue: 70
            minimum: 0
            maximum: 100
        }
        C.Button {
            text: "↺ Redefinir efeito completo"
            onClicked: {
                paperCrumpleControl.resetValue()
                paperFoldsControl.resetValue()
                paperShadingControl.resetValue()
            }
        }
    }
    Column {
        width: parent.width
        visible: windowChoice.value === "smoke"
        height: visible ? implicitHeight : 0
        spacing: 8
        StyledText {
            width: parent.width
            text: "Fumaça"
            font.pixelSize: Theme.fontSizeMedium
            font.weight: Font.Bold
            color: Theme.primary
        }
        ToggleSetting {
            id: smokeFollowToggle
            settingKey: "smokeFollowTheme"
            label: "Seguir cor do tema"
            description: "Usar automaticamente a cor principal do Dank."
            defaultValue: true
        }
        ColorSetting {
            visible: !smokeFollowToggle.value
            settingKey: "smokeCustomColor"
            label: "Cor da fumaça"
            description: "Clique na cor para abrir a paleta."
            defaultValue: "#ffffff"
        }
        ResetSlider {
            id: smokeStrengthControl
            settings: root
            settingKey: "smokeStrength"
            label: "Intensidade"
            defaultValue: 85
            minimum: 0
            maximum: 150
        }
        ResetSlider {
            id: smokeTurbulenceControl
            settings: root
            settingKey: "smokeTurbulence"
            label: "Turbulência"
            defaultValue: 65
            minimum: 0
            maximum: 100
        }
        ResetSlider {
            id: smokeTrailControl
            settings: root
            settingKey: "smokeTrail"
            label: "Rastro"
            defaultValue: 65
            minimum: 0
            maximum: 100
        }
        ResetSlider {
            id: smokeDensityControl
            settings: root
            settingKey: "smokeDensity"
            label: "Densidade"
            defaultValue: 100
            minimum: 25
            maximum: 200
        }
        C.Button {
            text: "↺ Redefinir efeito completo"
            onClicked: {
                smokeStrengthControl.resetValue()
                smokeTurbulenceControl.resetValue()
                smokeTrailControl.resetValue()
                smokeDensityControl.resetValue()
            }
        }
    }
    ToggleSetting {
        id: workspaceEffectsToggle
        settingKey: "workspaceEffectsEnabled"
        label: "Efeitos ao trocar de área de trabalho"
        description: "Win + 1, Win + 2 etc. Desligado: usa a transição nativa do Hyprland, sem efeitos do Hyprimate."
        defaultValue: true
    }
    SelectionSetting {
        visible: workspaceEffectsToggle.value
        settingKey: "workspaceStyle"
        label: "Áreas de trabalho"
        description: "Transição adicional. Padrão mantém a transição nativa com os efeitos de janela habilitados."
        defaultValue: "native"
        options: [
            {label: "Padrão do Hyprland", value: "native"},
            {label: "Rotação", value: "rotation"},
            {label: "Cubo 3D", value: "cube"},
            {label: "Planetas", value: "planet_hop"},
            {label: "Lava", value: "lava"}
        ]
    }
}
DUX_HYPRIMATE_FILE_1
  [[ -s "$stage/Settings.qml" ]] || return 1
  cat > "$stage/Daemon.qml" <<'DUX_HYPRIMATE_FILE_2'
import QtQuick
import Quickshell
import qs.Common
import qs.Modules.Plugins
import "Config.js" as Config

PluginComponent {
    id: root
    readonly property string controller: decodeURIComponent(Qt.resolvedUrl("Control.sh").toString().replace(/^file:\/\//, ""))
    readonly property string token: String(Date.now()) + "-" + Math.floor(Math.random() * 1000000000)
    // QML tracks the theme color as a dependency even when the settings page is closed.
    readonly property color accentColor: Theme.primary
    property string wanted: Config.build(pluginData, accentColor)
    property string applied: ""
    property bool busy: false
    property bool ready: false
    property int attempts: 0

    onWantedChanged: {
        attempts = 0
        if (ready) applyTimer.restart()
    }
    Component.onCompleted: {
        ready = true
        applyTimer.restart()
    }
    Component.onDestruction: {
        Quickshell.execDetached(["bash", controller, "off", token])
    }
    Timer {
        id: applyTimer
        interval: 350
        repeat: false
        onTriggered: root.applySettings()
    }
    Timer {
        id: retryTimer
        interval: 2000
        repeat: false
        onTriggered: root.applySettings()
    }
    function applySettings() {
        if (!ready || busy || wanted === applied) return
        busy = true
        var request = wanted
        Proc.runCommand("hyprimateSettings.apply", ["bash", controller, "on", token, request], function(stdout, exitCode) {
            root.busy = false
            if (exitCode === 0 && /^ok\s*$/i.test(String(stdout).trim())) {
                root.applied = request
                root.attempts = 0
                if (root.wanted !== request) applyTimer.restart()
            } else {
                root.attempts++
                console.warn("Hyprimate Settings: " + stdout)
                if (root.attempts < 5) retryTimer.restart()
                else if (root.wanted !== request) applyTimer.restart()
            }
        })
    }
}
DUX_HYPRIMATE_FILE_2
  [[ -s "$stage/Daemon.qml" ]] || return 1
  cat > "$stage/Config.js" <<'DUX_HYPRIMATE_FILE_3'
// Convert only known, validated preferences to Lua; no user-provided Lua or shell code.
function choice(value, allowed, fallback) {
    return allowed.indexOf(value) >= 0 ? value : fallback;
}
function percent(value, fallback, low, high) {
    var n = (value === undefined || value === null || value === '') ? fallback : Number(value);
    if (!isFinite(n)) n = fallback;
    return Math.max(low, Math.min(high, n)) / 100;
}
function flag(value, fallback) {
    return value === true || value === false ? value : fallback;
}
// Hyprimate expects a numeric ARGB color. Validate all color inputs.
// The manual color is independent of the theme and is always opaque.
function colorHex(color, fallback) {
    function channel(v) {
        if (typeof v !== 'number' || !isFinite(v)) return null;
        return ('0' + Math.round(Math.max(0, Math.min(1, v)) * 255).toString(16)).slice(-2);
    }
    if (color !== undefined && color !== null) {
        var r = channel(color.r), g = channel(color.g), b = channel(color.b);
        if (r !== null && g !== null && b !== null) return '0xff' + r + g + b;
        var text = String(color).trim();
        if (/^#[0-9a-f]{6}$/i.test(text)) return '0xff' + text.slice(1).toLowerCase();
        if (/^#[0-9a-f]{8}$/i.test(text)) return '0xff' + text.slice(3).toLowerCase();
    }
    return fallback;
}
function smokeColor(follow, accent, custom) {
    return flag(follow, true) ? colorHex(accent, '0x00000000') : colorHex(custom, '0xffffffff');
}
function build(data, accent) {
    var d = data || {};
    var style = choice(d.windowStyle, ['liquid','cloth','paper','smoke'], 'liquid');
    var ws = choice(d.workspaceStyle, ['native','rotation','cube','planet_hop','lava'], 'native');
    var active = true;
    // Preserve the V1.3 behaviour until the user switches workspace effects off.
    var workspaceEffects = flag(d.workspaceEffectsEnabled, true);
    var n = function(key, def, min, max) { return percent(d[key], def, min, max); };
    var fields = [];
    var options = {
        liquid: [['strength',n('liquidStrength',65,0,150)],['viscosity',n('liquidViscosity',75,0,100)],['elasticity',n('liquidElasticity',50,0,100)],['momentum',n('liquidMomentum',50,0,100)]],
        cloth: [['strength',n('clothStrength',65,0,150)],['gravity',n('clothGravity',100,0,300)],['flutter',n('clothFlutter',50,0,100)]],
        paper: [['crumpliness',n('paperCrumple',60,0,100)],['fold_density',n('paperFolds',55,0,100)],['shading',n('paperShading',70,0,100)]],
        smoke: [['strength',n('smokeStrength',85,0,150)],['turbulence',n('smokeTurbulence',65,0,100)],['trail',n('smokeTrail',65,0,100)],['density',n('smokeDensity',100,25,200)],['color',smokeColor(d.smokeFollowTheme,accent,d.smokeCustomColor)]]
    };
    // Only write the selected style's options, avoiding unrelated config changes.
    var vals = options[style].map(function(pair) { return pair[0]+'='+pair[1]; }).join(',');
    var opt = vals ? ',options={'+style+'={'+vals+'}}' : '';
    return 'hl.config({'+(active ? 'decoration={wobble={enabled=false}},' : '')+'plugin={hyprimate={window={enabled='+active+',during_workspace_switch=false,style="'+style+'",open={enabled='+flag(d.openEnabled,true)+'},close={enabled='+flag(d.closeEnabled,true)+'},movement={enabled='+flag(d.moveEnabled,true)+',workspace_movement='+workspaceEffects+'}'+opt+'},workspace={enabled='+(active && workspaceEffects && ws !== 'native')+',style="'+(ws === 'native'?'rotation':ws)+'"}}}})';
}
DUX_HYPRIMATE_FILE_3
  [[ -s "$stage/Config.js" ]] || return 1
  cat > "$stage/Control.sh" <<'DUX_HYPRIMATE_FILE_4'
#!/usr/bin/env bash
# Only the DMS daemon owns the native plugin. No sudo in the graphical session.
set -euo pipefail
umask 077
[[ $# -ge 2 && $2 =~ ^[0-9]+-[0-9]+$ ]] || exit 2
mode=$1 token=$2
[[ -n ${XDG_RUNTIME_DIR:-} && -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] || exit 1
[[ $HYPRLAND_INSTANCE_SIGNATURE =~ ^[a-zA-Z0-9_-]+$ ]] || exit 1
state="$XDG_RUNTIME_DIR/hyprimate-settings/$HYPRLAND_INSTANCE_SIGNATURE"
mkdir -p -- "$state"
exec 9>"$state/lock"
flock -x 9
so="/var/cache/hyprpm/$(id -un)/hyprimate/hyprimate.so"
# If upstream renames its repository directory, accept one unique matching binary.
if [[ ! -f $so ]]; then
    shopt -s nullglob
    candidates=(/var/cache/hyprpm/"$(id -un)"/*/hyprimate.so)
    if (( ${#candidates[@]} == 1 )); then so=${candidates[0]}; fi
fi
loaded() { hyprctl plugin list | grep -Eq '^[[:space:]]*Plugin hyprimate([[:space:]]|$)'; }
# The baseline is captured before switching wobble off; no unrelated animation config is changed.
restore_wobble() {
    local old
    old=$(cat "$state/wobble" 2>/dev/null || true)
    if [[ $old == true || $old == false ]]; then
        hyprctl eval "hl.config({decoration={wobble={enabled=$old}}})" >/dev/null
    else
        hyprctl reload >/dev/null
    fi
    rm -f -- "$state/wobble"
}
capture_wobble() {
    local old
    old=$(hyprctl -j getoption decoration:wobble:enabled 2>/dev/null | python3 -c 'import json,sys; d=json.load(sys.stdin); v=d.get("int",d.get("bool")); print("true" if v in (1,True) else "false" if v in (0,False) else "")' 2>/dev/null || true)
    printf '%s\n' "$old" >"$state/wobble"
}
case $mode in
 on)
    [[ $# == 3 && -f $so && -r $so ]] || { echo 'Biblioteca Hyprimate não encontrada; execute hyprpm update.'; exit 1; }
    [[ ! -e $state/retired-$token ]] || exit 1
    # Preserve the pre-plugin baseline across daemon reloads.
    [[ -f $state/wobble ]] || capture_wobble
    printf '%s\n' "$token" >"$state/owner"
    hyprctl eval 'hl.config({decoration={wobble={enabled=false}}})' >/dev/null
    if ! loaded; then
        hyprctl plugin load "$so" >/dev/null || { restore_wobble; rm -f "$state/owner"; exit 1; }
    fi
    if ! loaded; then restore_wobble; rm -f "$state/owner"; echo 'Hyprimate não carregado; confira a compatibilidade dos headers.'; exit 1; fi
    result=$(hyprctl eval "$3")
    if [[ $result != ok ]]; then echo "$result"; exit 1; fi
    echo ok
    ;;
 off)
    touch "$state/retired-$token"
    # A late destruction from an older daemon must not unload a newer instance.
    [[ $(cat "$state/owner" 2>/dev/null || true) == "$token" ]] || exit 0
    if loaded; then
        hyprctl plugin unload "$so" >/dev/null || true
        if loaded; then
            # Fail-safe if unload is rejected; native animations remain available.
            hyprctl eval 'hl.config({plugin={hyprimate={window={enabled=false,open={enabled=false},close={enabled=false},movement={enabled=false}},workspace={enabled=false}}}})' >/dev/null
        fi
    fi
    restore_wobble
    rm -f -- "$state/owner"
    ;;
 *) exit 2 ;;
esac
DUX_HYPRIMATE_FILE_4
  [[ -s "$stage/Control.sh" ]] || return 1
  bash -n "$stage/Control.sh" || return 1
  python -m json.tool "$stage/plugin.json" >/dev/null || return 1
  conf="$cfg/hypr/hyprland.lua"
  if [[ -f $conf && ! -L $conf ]]; then
    cp -p -- "$conf" "$saved/hyprland.lua" || return 1
    # Remove only known V1.0 overrides, preserving other plugins and native DMS animation settings.
    python - "$conf" <<'PYHYPRCLEAN' || return 1
import re,sys
from pathlib import Path
p=Path(sys.argv[1]); s=p.read_text()
s=re.sub(r'(?m)^-- HYPRIMATE SETTINGS \(managed startup\)\n[\s\S]*?^-- END HYPRIMATE SETTINGS[^\S\n]*\n?', '',s)
old='''hl.config({
    decoration = { wobble = { enabled = false } }
})

hl.on("hyprland.start", function()
    hl.exec_cmd("hyprpm reload -n")
end)'''
s=s.replace(old,'''hl.on("hyprland.start", function()
    hl.exec_cmd("hyprpm reload -n")
end)''')
p.write_text(s)
PYHYPRCLEAN
  fi
  if [[ -e $dest || -L $dest ]]; then mv -- "$dest" "$saved/" || return 1; fi
  if ! mkdir -p -- "$dest" || ! cp -a -- "$stage/." "$dest/"; then
    rm -rf -- "$dest"
    if [[ -e $saved/hyprimateSettings || -L $saved/hyprimateSettings ]]; then mv -- "$saved/hyprimateSettings" "$dest"; fi
    return 1
  fi
  echo 'Hyprimate Settings 1.4 instalado. Ative pelo interruptor Configuracoes > Plugins do Dank.'
  echo 'A configuracao de cores nativa do Dank nao foi modificada.'
)

if [[ $mode == apps ]]; then
  command -v pacman >/dev/null || { echo "Este modo requer Arch Linux ou derivado." >&2; exit 1; }
  echo "Instala Edge e Spotify (AUR quando necessario), Spicetify e Marketplace oficiais, com permissao de escrita Spotify para este usuario."
  read -r -p "Instalar aplicativos agora? [s/N] " answer
  [[ $answer == [sS] ]] || exit 0
  sudo -v
  sudo pacman -Syu --needed --noconfirm base-devel git python curl
  failed=0
  install_edge || failed=1
  install_spotify_marketplace || failed=1
  exit "$failed"
elif [[ $mode == capture ]]; then
  command -v pacman >/dev/null || { echo 'Este modo requer Arch Linux ou derivado.' >&2; exit 1; }
  sudo -v
  sudo pacman -Syu --noconfirm
  install_capture_tools
elif [[ $mode == power ]]; then
  command -v pacman >/dev/null || { echo 'Este modo requer Arch Linux ou derivado.' >&2; exit 1; }
  sudo -v
  sudo pacman -Syu --noconfirm
  install_power_services
elif [[ $mode == store ]]; then
  command -v pacman >/dev/null || { echo 'Este modo requer Arch Linux ou derivado.' >&2; exit 1; }
  echo 'Instala a loja oficial, atualiza o sistema e pode instalar paru-bin do AUR sem revisao manual.'
  read -r -p 'Instalar a loja agora? [s/N] ' answer
  [[ $answer == [sS] ]] || exit 0
  sudo -v
  sudo pacman -Syu --needed --noconfirm base-devel git python
  install_cachyos_store
elif [[ $mode == backup ]]; then
  out=${2:-$HOME/Backup-Desktop-Dux-$(date +%Y%m%d-%H%M%S).tar.gz}
  [[ ! -e $out ]] || { echo 'O arquivo de destino ja existe.' >&2; exit 1; }
  root=$work/desktop-dux; mkdir -p "$root/meta" "$root/user/config" "$root/system"
  printf '%s\n' "$HOME" > "$root/meta/home.txt"
  for n in "${configs[@]}"; do copy_item "$cfg/$n" "$root/user/config/$n"; done
  for n in dms DankMaterialShell; do
    # Skip the old compatibility link if the new location exists.
    if [[ $n == DankMaterialShell && -L $cfg/$n && -d $cfg/dms ]]; then continue; fi
    copy_item "$cfg/$n" "$root/user/config/$n"
    for f in session.json plugins; do copy_item "$state/$n/$f" "$root/user/state/$n/$f"; done
    copy_item "$share/$n/plugins" "$root/user/data/$n/plugins"
    # Do not copy wallpaper collections, clipboard databases or general caches.
    for f in wallpapers Wallpapers wallpaper; do rm -rf -- "$root/user/config/$n/$f"; done
  done
  reset_dms_wallpaper "$root"
  copy_item "$share/fonts" "$root/user/data/fonts"
  copy_item "$HOME/.fonts" "$root/user/home/.fonts"
  if command -v pacman >/dev/null; then
    pacman -Qqe > "$root/meta/pacotes-explicitos.txt"
    pacman -Qqem > "$root/meta/pacotes-externos.txt"
    pacman -Q > "$root/meta/pacotes-versoes.txt"
  fi
  if command -v dms >/dev/null; then dms --version > "$root/meta/dms-versao.txt" 2>&1 || true; fi
  paths=()
  for p in /etc/sddm.conf /etc/sddm.conf.d /usr/share/sddm/themes/silent; do [[ ! -e $p ]] || paths+=("${p#/}"); done
  if ((${#paths[@]})); then
    echo 'Lendo o tema e a configuracao do SDDM (sudo)...'
    sudo tar -C / -cf - "${paths[@]}" | tar --no-same-owner -C "$root/system" -xf -
  fi
  tar -C "$work" -czf "$work/backup.tar.gz" desktop-dux
  gzip -t "$work/backup.tar.gz"
  mkdir -p -- "$(dirname "$out")"
  install -m 600 -- "$work/backup.tar.gz" "$out"
  echo "Backup criado: $out"
  echo 'Guarde fora do disco que sera formatado. O arquivo pode conter configuracoes privadas.'
elif [[ $mode == restore ]]; then
  archive=${2:-}
  auto_restore=0
  bongo_cat=0
  for arg in "${@:3}"; do
    case "$arg" in
      --yes|-y) auto_restore=1 ;;
      --bongo-cat|-b) bongo_cat=1 ;;
      *) echo "Opcao desconhecida: $arg" >&2; exit 1 ;;
    esac
  done
  [[ -f $archive ]] || { echo 'Informe o arquivo .tar.gz criado pelo backup.' >&2; exit 1; }
  echo 'Restaure apenas seu proprio backup confiavel. Este modo instala pacotes e restaura configuracoes.'
  echo 'Use um TTY (Ctrl+Alt+F3) depois de encerrar sua sessao grafica.'
  if pgrep -u "$UID" -x Hyprland >/dev/null || pgrep -u "$UID" -x niri >/dev/null || pgrep -u "$UID" -x mango >/dev/null || pgrep -u "$UID" -x plasmashell >/dev/null || systemctl --user is-active --quiet dms.service 2>/dev/null; then
    echo 'Sessao grafica ou DMS ainda em execucao. Encerre a sessao antes de restaurar.' >&2; exit 1
  fi
  command -v pacman >/dev/null || { echo 'Este modo requer Arch Linux ou derivado com pacman.' >&2; exit 1; }
  command -v systemctl >/dev/null && [[ -d /run/systemd/system ]] || { echo 'Este modo requer systemd.' >&2; exit 1; }
  gzip -t "$archive"
  tar --no-same-owner --no-same-permissions -C "$work" -xzf "$archive"
  root=$work/desktop-dux
  [[ -f $root/meta/home.txt && -d $root/user/config ]] || { echo 'Formato de backup invalido.' >&2; exit 1; }
  oldhome=$(cat "$root/meta/home.txt")
  if [[ $oldhome != "$HOME" ]]; then
    echo "O backup usa $oldhome; os caminhos serao adaptados para $HOME."
    echo 'O arquivo original nao sera alterado. Arquivos pessoais ausentes do backup nao serao recriados.'
  fi
  echo 'Sera feita uma atualizacao completa do sistema (pacman -Syu) e instalacao automatica de dependencias.'
  echo 'Pacotes AUR (yay-bin, paru-bin, SilentSDDM, Spotify, Edge e dependencias) poderao ser instalados sem revisao manual do PKGBUILD.'
  echo 'Confirme apenas se confia nesses pacotes. As verificacoes de integridade e assinaturas continuam ativas.'
  if (( auto_restore )); then
    echo 'Escolha manual do compositor e terminal; demais etapas automaticas. SilentSDDM sera ativado no final.'
  else
    echo 'O instalador do Dux sera interativo se DMS/Hyprland ainda nao estiverem instalados.'
    echo 'Escolha Hyprland, Ghostty, recursos opcionais desejados e NAO selecione Dux Greeter.'
    echo 'O SilentSDDM sera instalado e o gerenciador de login sera trocado somente no final, com confirmacao.'
  fi
  echo 'O shell original sera preservado; Fastfetch automatico em Bash e Fish.'
  echo 'As pastas pessoais XDG serao configuradas no idioma atual; GVFS e UDisks2 serao instalados.'
  echo 'A loja CachyOS sera instalada sem adicionar repositorios do CachyOS ao Arch.'
  echo 'Edge Stable, Spotify e Marketplace serao instalados; Spotify pode precisar da primeira abertura para aplicar o tema.'
  echo 'Wallpaper padrao do DMS; UPower e perfis de energia serao configurados.'
  echo 'Hyprimate Settings 1.4 sera instalado para Hyprland (plugin de terceiros compilado pelo hyprpm).'
  echo 'A regra udev do teclado AULA WIN60HE (2e3c:c365) sera configurada para acesso WebHID.'
  echo 'Ao terminar com sucesso, o computador sera reiniciado automaticamente em 10 segundos (Ctrl+C para cancelar).'
  if (( ! auto_restore )); then
    read -r -p 'Instalar e restaurar agora? [s/N] ' answer
    [[ $answer == [sS] ]] || exit 0
  fi
  selected_compositor=hyprland
  selected_terminal=ghostty
  compositor_exe=Hyprland
  if (( auto_restore )); then
    echo 'Escolha o compositor (Hyprland e o do seu backup):'
    printf '  1) Hyprland [padrao]\n  2) Niri\n  3) Mango\n'
    while true; do
      read -r -p 'Compositor [1/2/3]: ' choice || exit 1
      case "$choice" in
        1|'') selected_compositor=hyprland; compositor_exe=Hyprland; break ;;
        2) selected_compositor=niri; compositor_exe=niri; break ;;
        3) selected_compositor=mango; compositor_exe=mango; break ;;
        *) echo 'Escolha 1, 2 ou 3.' ;;
      esac
    done
    echo 'Escolha o terminal (Ghostty e o do seu backup):'
    printf '  1) Ghostty [padrao]\n  2) Kitty\n  3) Alacritty\n'
    while true; do
      read -r -p 'Terminal [1/2/3]: ' choice || exit 1
      case "$choice" in
        1|'') selected_terminal=ghostty; break ;;
        2) selected_terminal=kitty; break ;;
        3) selected_terminal=alacritty; break ;;
        *) echo 'Escolha 1, 2 ou 3.' ;;
      esac
    done
    if [[ $selected_compositor != hyprland || $selected_terminal != ghostty ]]; then
      echo 'Aviso: o backup foi criado para Hyprland + Ghostty. A configuracao do compositor sera a padrao do Dux; personalizacoes gerais do DMS serao restauradas.'
    fi
  fi
  current_user=$(id -un)
  previous_shell=$(getent passwd "$current_user" | cut -d: -f7)
  [[ -n $previous_shell ]] || { echo 'Nao foi possivel identificar o shell atual.' >&2; exit 1; }
  sudo -v
  sudo pacman -Syu --needed --noconfirm curl git base-devel python less libinput-tools
  if (( bongo_cat )); then
    echo 'Bongo Cat: grupo input autorizado pela opcao --bongo-cat; acesso amplo a eventos de teclado.'
    if ! id -nG "$current_user" | grep -qw input; then
      sudo usermod -aG input "$current_user"
    fi
  elif ! id -nG "$current_user" | grep -qw input; then
    echo 'Bongo Cat: libinput instalado; permissao de teclado nao concedida (opcao --bongo-cat).'
  fi
  if [[ $oldhome != "$HOME" ]]; then
    python - "$root" "$oldhome" "$HOME" <<'PYHOME'
from pathlib import Path
import os, re, sys, json
from urllib.parse import quote

root = Path(sys.argv[1])
old, new = sys.argv[2:4]
for home in (old, new):
    if not home.startswith('/') or home == '/' or os.path.normpath(home) != home or any(c in home for c in '\r\n\x00'):
        raise SystemExit(f'Diretorio HOME invalido: {home!r}')
if old == new:
    print('Mesmo HOME; nenhuma migracao necessaria.')
    sys.exit(0)
# Do not replace other users with a similar prefix (e.g. /home/joao2).
forms = [(old, new), (quote(old, safe='/'), quote(new, safe='/')),
         (json.dumps(old, ensure_ascii=True)[1:-1], json.dumps(new, ensure_ascii=True)[1:-1]),
         (old.replace('/', r'\/'), new.replace('/', r'\/'))]
forms = list(dict.fromkeys(forms))
patterns = {src: dst for src, dst in forms if src != dst}
pattern = re.compile('(?:' + '|'.join(re.escape(s) for s in sorted(patterns, key=len, reverse=True)) + r')(?=$|[^\w.~-])')
def migrate(value):
    return pattern.sub(lambda m: patterns[m.group()], value)
files = links = 0
skipped = []
# Only the user payload and the saved SDDM theme are restored; leave metadata intact.
for base in (root/'user', root/'system/usr/share/sddm/themes/silent'):
    if not base.is_dir() or base.is_symlink():
        continue
    for folder, dirs, names in os.walk(base, followlinks=False):
        for name in dirs + names:
            p = Path(folder)/name
            if p.is_symlink():
                target = os.readlink(p)
                mapped = migrate(target)
                if mapped != target:
                    p.unlink(); p.symlink_to(mapped); links += 1
                continue
            if not p.is_file():
                continue
            raw = p.read_bytes()
            if not any(src.encode('utf-8') in raw for src in patterns):
                continue
            try:
                if b'\x00' in raw: raise UnicodeError('binary')
                original = raw.decode('utf-8')
            except UnicodeError:
                skipped.append(str(p.relative_to(root))); continue
            changed = migrate(original)
            if changed != original:
                p.write_bytes(changed.encode('utf-8')); files += 1
print(f'Migracao de HOME: {old} -> {new}')
print(f'Arquivos de texto adaptados: {files}; links simbolicos: {links}')
if skipped:
    print('Aviso: arquivos binarios ou nao UTF-8 com referencias antigas nao foram alterados:')
    for p in skipped: print('  '+p)
PYHOME
  fi
  reset_dms_wallpaper "$root"
  if ! command -v dms >/dev/null || ! command -v "$compositor_exe" >/dev/null || ! command -v "$selected_terminal" >/dev/null || [[ $selected_compositor != hyprland || $selected_terminal != ghostty ]]; then
    curl --proto '=https' --tlsv1.2 -fL https://install.duxlabs.dev -o "$work/dux-install.sh"
    if (( auto_restore )); then
      echo "Executando instalador oficial do Dux: $selected_compositor + $selected_terminal..."
      sudo -v
      sh "$work/dux-install.sh" -c "$selected_compositor" -t "$selected_terminal" --dux-files --replace-configs "$selected_compositor,$selected_terminal" --privesc sudo -y
    else
      echo 'Abrindo instalador oficial interativo do Dux...'
      sh "$work/dux-install.sh"
    fi
  else
    echo 'Dux, compositor e terminal ja instalados. Pulando instalador.'
  fi
  command -v dms >/dev/null && command -v "$compositor_exe" >/dev/null || { echo 'Dux ou compositor selecionado ausente. Rode novamente apos concluir o instalador.' >&2; exit 1; }
  # Install only missing utilities; do not replace existing alternatives.
  # Required desktop infrastructure, including on a Minimal installation.
  required=(xdg-user-dirs udisks2 gvfs gvfs-smb)
  for pkg in "$selected_terminal" fastfetch fish; do command -v "$pkg" >/dev/null || required+=("$pkg"); done
  if ! command -v sddm >/dev/null; then required+=(sddm); fi
  if ((${#required[@]})); then sudo pacman -S --needed --noconfirm "${required[@]}"; fi
  # Restore known optional plugin dependencies only if present in the old package list.
  # Never bulk-install an old distro's explicit package list.
  optional_failed=()
  if ! install_capture_tools; then
    optional_failed+=(quick-capture)
    echo 'Aviso: dependencias de gravacao incompletas.' >&2
  fi
  if ! install_power_services; then
    optional_failed+=(energia)
    echo 'Aviso: gerenciamento de energia incompleto. Confira os servicos.' >&2
  fi
  for pkg in songrec cava cups-pk-helper libsecret python libnotify ttf-jetbrains-mono-nerd matugen; do
    if [[ -f $root/meta/pacotes-versoes.txt ]] && grep -qE "^${pkg} " "$root/meta/pacotes-versoes.txt" && ! pacman -Q "$pkg" >/dev/null 2>&1; then
      if pacman -Si "$pkg" >/dev/null 2>&1; then
        sudo pacman -S --needed --noconfirm "$pkg" || optional_failed+=("$pkg")
      else optional_failed+=("$pkg"); fi
    fi
  done
  if ! pacman -Q sddm-silent-theme >/dev/null 2>&1 && ! pacman -Q sddm-silent-theme-git >/dev/null 2>&1; then
    if pacman -Si sddm-silent-theme >/dev/null 2>&1; then
      sudo pacman -S --needed --noconfirm sddm-silent-theme
    else
      if command -v yay >/dev/null; then aur=yay
      elif command -v paru >/dev/null; then aur=paru
      elif pacman -Si yay >/dev/null 2>&1; then sudo pacman -S --needed --noconfirm yay; aur=yay
      else
        echo 'Instalando yay-bin do AUR como usuario normal, sem menu de revisao...'
        git clone --depth=1 https://aur.archlinux.org/yay-bin.git "$work/yay-bin"
        (cd "$work/yay-bin"; makepkg -si --needed --noconfirm)
        aur=yay
      fi
      # Options apply to this invocation only; never change the user's AUR configuration.
      if [[ $aur == yay ]]; then
        yay -S --needed --noconfirm --answerclean None --answerdiff None --answeredit None --noremovemake sddm-silent-theme
      else
        paru -S --needed --noconfirm --skipreview sddm-silent-theme
      fi
    fi
  fi
  if ! install_cachyos_store; then
    optional_failed+=(cachyos-packageinstaller/paru)
    echo 'Aviso: instalacao da loja incompleta. A restauracao do desktop continua.' >&2
  fi
  # Ensure installer has not opened a graphical session before copying files.
  if pgrep -u "$UID" -x Hyprland >/dev/null || pgrep -u "$UID" -x niri >/dev/null || pgrep -u "$UID" -x mango >/dev/null || pgrep -u "$UID" -x plasmashell >/dev/null; then
    echo 'Encerre a sessao grafica e execute o restore novamente.' >&2; exit 1
  fi
  if systemctl --user is-active --quiet dms.service 2>/dev/null; then systemctl --user stop dms.service; fi
  rollback=$(mktemp -d "$HOME/Desktop-Dux-antes-restaurar-XXXXXXXX")
  # Restore selected paths, retaining the destination's existing files separately.
  restore_item() {
    local src=$1 dst=$2 key=$3
    [[ -e $src || -L $src ]] || return 0
    mkdir -p -- "$(dirname "$dst")" "$(dirname "$rollback/$key")"
    if [[ -e $dst || -L $dst ]]; then mv -- "$dst" "$rollback/$key"; fi
    cp -a -- "$src" "$dst"
    echo "  Restaurado: $dst"
  }
  for n in "${configs[@]}"; do
    if [[ $n == hypr && ( $selected_compositor != hyprland || $selected_terminal != ghostty ) ]]; then
      echo 'Configuracao Hyprland do backup nao aplicada: escolha diferente da combinacao original.'
      continue
    fi
    if [[ $n == ghostty && $selected_terminal != ghostty ]]; then continue; fi
    restore_item "$root/user/config/$n" "$cfg/$n" "config/$n"
  done
  # Create the standard directories as the destination user, never as root.
  # Do not force a reset of existing custom XDG directory mappings.
  echo 'Configurando as pastas pessoais XDG...'
  mkdir -p -- "$cfg"
  for xdg_file in user-dirs.dirs user-dirs.locale; do
    copy_item "$cfg/$xdg_file" "$rollback/config/$xdg_file"
  done
  XDG_CONFIG_HOME="$cfg" xdg-user-dirs-update
  for xdg_kind in DESKTOP DOWNLOAD TEMPLATES PUBLICSHARE DOCUMENTS MUSIC PICTURES VIDEOS; do
    xdg_path=$(XDG_CONFIG_HOME="$cfg" xdg-user-dir "$xdg_kind")
    if [[ -n $xdg_path && $xdg_path != "$HOME" && -d $xdg_path ]]; then
      printf '  %s: %s\n' "$xdg_kind" "$xdg_path"
    else
      echo "Aviso: $xdg_kind nao tem pasta XDG propria; confira as preferencias existentes."
    fi
  done
  # UDisks2 is D-Bus activated (no enable needed); GVFS starts in the user session.
  sudo systemctl start udisks2.service
  echo 'Integracao de discos e rede instalada; GVFS sera ativado na sessao grafica quando solicitado.'
  # Preserve the account shell; Fish remains installed as an optional shell.
  printf '%s\n' "$previous_shell" > "$rollback/shell-anterior.txt"
  # If the upstream installer changed it, restore the original shell only.
  if [[ $(getent passwd "$current_user" | cut -d: -f7) != "$previous_shell" ]]; then
    sudo usermod -s "$previous_shell" "$current_user"
  fi
  [[ $(getent passwd "$current_user" | cut -d: -f7) == "$previous_shell" ]] || { echo 'Nao foi possivel preservar o shell original.' >&2; exit 1; }
  echo "Shell original preservado: $previous_shell"
  # Keep existing Bash startup files and save any file that will be modified.
  python - "$HOME" "$rollback" <<'PYBASHFETCH'
from pathlib import Path
import re, shutil, sys
home, rollback = map(Path, sys.argv[1:])
begin = '# >>> Desktop-Dux: Fastfetch automatico >>>'
end = '# <<< Desktop-Dux: Fastfetch automatico <<<'
block = begin + r'''
if [[ $- == *i* && -z ${__desktop_dux_fastfetch_shown:-} ]]; then
    if command -v fastfetch >/dev/null 2>&1; then
        __desktop_dux_fastfetch_shown=1
        fastfetch || true
    fi
fi
''' + end + '\n'
call = re.compile(r'(?:^|;|&&|\|\||\bthen\s+)\s*(?:command\s+)?(?:/usr/bin/)?fastfetch(?=\s|;|$)')
managed = re.compile(re.escape(begin) + r'.*?' + re.escape(end) + r'\n?', re.S)
def read(p):
    if p.is_symlink() and not p.resolve().is_relative_to(home.resolve()):
        raise SystemExit(f'Arquivo de inicializacao aponta para fora do HOME: {p}')
    return p.read_text(encoding='utf-8') if p.exists() else ''
def has_call(text):
    return any(call.search(line.split('#', 1)[0]) for line in managed.sub('', text).splitlines())
def add(p):
    text = read(p)
    if has_call(text):
        print(f'Fastfetch ja configurado: {p}')
        return
    if begin in text and end in text:
        print(f'Fastfetch automatico ja configurado: {p}')
        return
    if p.exists():
        dest = rollback / 'home' / p.name
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(p, dest)
    with p.open('a', encoding='utf-8') as f:
        f.write(('\n' if text and not text.endswith('\n') else '') + '\n' + block)
    print(f'Fastfetch automatico configurado: {p}')
rc = home / '.bashrc'
add(rc)
# A login shell reads only the first of these files. The ordinary Arch
# .bash_profile sources .bashrc. If no profile does that, source .bashrc
# when interactive, without changing noninteractive shell behavior.
profiles = [home / n for n in ('.bash_profile', '.bash_login', '.profile')]
profile = next((p for p in profiles if p.is_file()), profiles[0])
text = read(profile)
source_rc = re.compile(r'(?:^|[;&]\s*|\bthen\s+)(?:\s*)(?:source|\.)\s+[^\n;#]*\.bashrc\b', re.M)
if not source_rc.search(text) and not has_call(text):
    marker = '# Desktop-Dux: carregar bashrc no Bash interativo de login'
    if marker not in text:
        if profile.exists():
            dest = rollback / 'home' / profile.name
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(profile, dest)
        with profile.open('a', encoding='utf-8') as f:
            f.write(('\n' if text and not text.endswith('\n') else '') + '\n' + marker + '\n' + 'if [ -n "${BASH_VERSION:-}" ]; then\n    case $- in *i*) [ ! -r "$HOME/.bashrc" ] || . "$HOME/.bashrc" ;; esac\nfi\n')
        print(f'Inicializacao Bash de login configurada: {profile}')
PYBASHFETCH
  python - "$cfg/fish" <<'PYFASTFETCH'
from pathlib import Path
import re, sys
base = Path(sys.argv[1])
base.mkdir(parents=True, exist_ok=True)
conf = base / 'config.fish'
# Do not modify arbitrary symlink targets outside the restored Fish directory.
if conf.is_symlink() and not conf.resolve().is_relative_to(base.resolve()):
    raise SystemExit('config.fish aponta para fora da pasta Fish; revise antes de restaurar.')
managed = base / 'conf.d' / '90-desktop-dux-fastfetch.fish'
# Recognize ordinary invocations, including an inline conditional after a semicolon.
# Ignore comments, aliases and function declarations, which are not startup calls.
call = re.compile(r'(?:^|;)\s*(?:(?:command|exec|and|or)\s+)?(?:/usr/bin/)?fastfetch(?=\s|;|$)')
candidates = [conf, *sorted((base / 'conf.d').glob('*.fish'))]
for p in candidates:
    if p == managed or not p.is_file():
        continue
    if any(call.search(line.split('#', 1)[0]) for line in p.read_text(encoding='utf-8').splitlines()):
        # Remove only a managed duplicate left by an earlier version.
        if managed.is_file() and not managed.is_symlink() and managed.read_text().startswith('# Desktop-Dux: Fastfetch automatico\n'):
            managed.unlink()
        print('Fastfetch ja configurado no Fish: '+str(p))
        break
else:
    managed.parent.mkdir(parents=True, exist_ok=True)
    if managed.is_symlink() or (managed.exists() and not managed.read_text().startswith('# Desktop-Dux: Fastfetch automatico\n')):
        raise SystemExit('Arquivo de inicializacao Fastfetch ja existe e nao pertence ao instalador.')
    managed.write_text('# Desktop-Dux: Fastfetch automatico\nif status is-interactive; and command -q fastfetch\n    fastfetch\nend\n', encoding='utf-8')
    print('Fastfetch automatico configurado para sessoes interativas do Fish.')
PYFASTFETCH
  if ! install_edge; then
    optional_failed+=(microsoft-edge-stable-bin)
    echo 'Aviso: Edge nao instalado; restauracao continua.' >&2
  fi
  if ! install_spotify_marketplace; then
    optional_failed+=(spotify-marketplace)
    echo 'Aviso: Spotify/Marketplace incompleto; restauracao continua.' >&2
  fi
  # Match the path used by the newly installed DMS, preserving its compatibility link.
  target=''
  if [[ -d $cfg/dms && ! -L $cfg/dms ]]; then target=dms
  elif [[ -d $cfg/DankMaterialShell && ! -L $cfg/DankMaterialShell ]]; then target=DankMaterialShell; fi
  for n in DankMaterialShell dms; do
    [[ -d $root/user/config/$n ]] || continue
    dest=${target:-$n}
    if [[ -n $target && $n != "$target" && -d $root/user/config/$target ]]; then continue; fi
    if [[ $n != "$dest" ]]; then echo "Aviso: migrando a configuracao $n para $dest; confira a compatibilidade de versao."; fi
    restore_item "$root/user/config/$n" "$cfg/$dest" "config/$dest"
    for f in session.json plugins; do restore_item "$root/user/state/$n/$f" "$state/$dest/$f" "state/$dest/$f"; done
    # Do not reuse colors cached for the old personal wallpaper.
    if [[ -e $cache/$dest/dms-colors.json || -L $cache/$dest/dms-colors.json ]]; then
      mkdir -p -- "$rollback/cache/$dest"
      mv -- "$cache/$dest/dms-colors.json" "$rollback/cache/$dest/dms-colors.json"
    fi
    restore_item "$root/user/data/$n/plugins" "$share/$dest/plugins" "data/$dest/plugins"
  done
  # Install after restoring the DMS directory, so the old archive cannot overwrite the extension.
  if [[ $selected_compositor == hyprland ]]; then
    hyprimate_dmsdir="$cfg/dms"
    if [[ ! -d $hyprimate_dmsdir && -d $cfg/DankMaterialShell ]]; then hyprimate_dmsdir="$cfg/DankMaterialShell"; fi
    if ! install_hyprimate "$hyprimate_dmsdir"; then
      optional_failed+=(hyprimate)
      echo 'Aviso: Hyprimate nao concluido. As demais configuracoes do desktop continuam.' >&2
    fi
  else
    echo 'Hyprimate ignorado: disponivel somente no Hyprland.'
  fi
  # Merge user fonts instead of removing new fonts.
  for pair in data/fonts home/.fonts; do
    src=$root/user/$pair; [[ -d $src ]] || continue
    if [[ $pair == data/fonts ]]; then dst=$share/fonts; else dst=$HOME/.fonts; fi
    copy_item "$dst" "$rollback/$pair"
    mkdir -p "$dst"; cp -a "$src/." "$dst/"
  done
  command -v fc-cache >/dev/null && fc-cache -f || true
  # Preserve the exact installed theme files from the backup, including its own background.
  sysbackup=$(sudo mktemp -d /var/tmp/sddm-antes-restaurar-XXXXXXXX)
  if [[ -d /usr/share/sddm/themes/silent ]]; then sudo cp -a /usr/share/sddm/themes/silent "$sysbackup/"; fi
  if [[ -f /etc/sddm.conf ]]; then sudo cp -a /etc/sddm.conf "$sysbackup/"; fi
  if [[ -d /etc/sddm.conf.d ]]; then sudo cp -a /etc/sddm.conf.d "$sysbackup/"; fi
  previous=$(readlink /etc/systemd/system/display-manager.service || true)
  printf '%s\n' "$previous" | sudo tee "$sysbackup/display-manager-anterior.txt" >/dev/null
  theme="$root/system/usr/share/sddm/themes/silent"
  if [[ -d $theme ]]; then
    # The theme is executable QML. Only accept trusted backups; reject escaping symlinks.
    while IFS= read -r -d '' link; do
      resolved=$(realpath -m -- "$link")
      [[ $resolved == "$theme/"* ]] || { echo "Link externo no tema: $link" >&2; exit 1; }
    done < <(find "$theme" -type l -print0)
    [[ -f $theme/metadata.desktop && -f $theme/Main.qml ]] || { echo 'Tema incompleto no backup.' >&2; exit 1; }
    sudo rm -rf -- /usr/share/sddm/themes/silent
    sudo cp -a -- "$theme" /usr/share/sddm/themes/silent
    sudo chown -hR root:root /usr/share/sddm/themes/silent
    # The private backup uses umask 077; the unprivileged SDDM greeter needs read access.
    sudo chmod -R a+rX,go-w /usr/share/sddm/themes/silent
    echo 'Tema Silent original restaurado.'
  else
    echo 'Tema nao encontrado no backup. Sera usado o SilentSDDM instalado, sem as personalizacoes antigas.'
  fi
  # Set only the documented theme-related keys, preserving machine-specific settings.
  # /etc/sddm.conf has precedence over snippets in /etc/sddm.conf.d.
  sudo python - <<'PYCONF'
from pathlib import Path
import re
p = Path('/etc/sddm.conf')
lines = p.read_text().splitlines() if p.exists() else []
settings = {'General': {'InputMethod':'qtvirtualkeyboard','GreeterEnvironment':'QML2_IMPORT_PATH=/usr/share/sddm/themes/silent/components/,QT_IM_MODULE=qtvirtualkeyboard'}, 'Theme': {'Current':'silent'}}
seen = set(); result=[]; section=None
for line in lines:
    m=re.match(r'^\s*\[([^]]+)\]\s*$',line)
    if m:
        if section in settings:
            for k,v in settings[section].items():
                if (section,k) not in seen: result.append(f'{k}={v}'); seen.add((section,k))
        section=m.group(1); result.append(line); continue
    if section in settings:
        key=line.split('=',1)[0].strip() if '=' in line else ''
        if key in settings[section]:
            if (section,key) not in seen: result.append(f'{key}={settings[section][key]}'); seen.add((section,key))
            continue
    result.append(line)
if section in settings:
    for k,v in settings[section].items():
        if (section,k) not in seen: result.append(f'{k}={v}'); seen.add((section,k))
for sec, values in settings.items():
    missing=[(k,v) for k,v in values.items() if (sec,k) not in seen]
    if missing: result.extend(['',f'[{sec}]',*(f'{k}={v}' for k,v in missing)])
p.write_text('\n'.join(result)+'\n')
PYCONF
  # V2.1: grant the active local session access to the WIN60HE only.
  # Reapply the exact rule verified on the original system; no chmod 666 or global HID permission.
  echo 'Configurando acesso ao software web do teclado AULA WIN60HE...'
  keyboard_rule=/etc/udev/rules.d/70-aula-win60he.rules
  printf '%s\n' 'SUBSYSTEM=="hidraw", ATTRS{idVendor}=="2e3c", ATTRS{idProduct}=="c365", TAG+="uaccess"' > "$work/70-aula-win60he.rules"
  sudo install -d -m 755 /etc/udev/rules.d
  if sudo test -e "$keyboard_rule" || sudo test -L "$keyboard_rule"; then
    if ! sudo cmp -s "$work/70-aula-win60he.rules" "$keyboard_rule"; then
      sudo cp -a -- "$keyboard_rule" "$sysbackup/70-aula-win60he.rules.anterior"
    fi
  fi
  sudo install -o root -g root -m 644 -- "$work/70-aula-win60he.rules" "$keyboard_rule"
  sudo udevadm control --reload-rules
  sudo udevadm trigger --subsystem-match=hidraw
  echo 'Regra WIN60HE instalada. O teclado pode ser reconectado se necessario.'
  cp -a "$root/meta" "$rollback/referencia-backup"
  if [[ -d $root/system/etc ]]; then cp -a "$root/system/etc" "$rollback/referencia-sddm"; fi
  echo "Configuracoes anteriores: $rollback"
  echo "Backup de configuracoes SDDM: $sysbackup"
  if ((${#optional_failed[@]})); then printf 'Dependencias opcionais pendentes: %s\n' "${optional_failed[*]}"; fi
  echo 'Recomendado: teste o tema em uma sessao grafica antes de trocar o login:'
  echo '  cd /usr/share/sddm/themes/silent && ./test.sh'
  echo 'Nenhum gerenciador de login em execucao sera encerrado agora.'
  if (( auto_restore )); then
    answer=s
  else
    read -r -p 'Ativar SDDM para o proximo boot? [s/N] ' answer
  fi
  if [[ $answer == [sS] ]]; then
    sudo systemctl enable --force sddm.service
    [[ $(basename "$(readlink /etc/systemd/system/display-manager.service)") == sddm.service ]] || { echo 'Nao foi possivel confirmar a troca de login.' >&2; exit 1; }
    if (( auto_restore )); then sudo systemctl set-default graphical.target; fi
    echo 'SDDM ativado para o proximo boot.' 
    if [[ -n $previous && $(basename "$previous") != sddm.service ]]; then
      echo "Para voltar ao login anterior pelo TTY: sudo systemctl enable --force $(basename "$previous")"
    fi
  else
    echo 'Gerenciador atual preservado. Para ativar depois do teste: sudo systemctl enable --force sddm.service'
  fi
  echo 'Restauracao concluida.'
  if ((${#optional_failed[@]})); then
    echo 'Reinicio automatico suspenso: ha dependencias opcionais pendentes.'
    echo 'Confira os avisos acima e reinicie manualmente com sudo reboot quando estiver pronto.'
  else
    echo 'O sistema sera reiniciado automaticamente em 10 segundos. Ctrl+C cancela o reinicio.'
    sudo -v
    for ((seconds=10; seconds>0; seconds--)); do
      printf '\rReiniciando em %2d s... ' "$seconds"
      sleep 1
    done
    printf '\n'
    # Remove temporary extracted data before requesting shutdown; keep rollback backups.
    rm -rf -- "$work"
    if ! sudo systemctl reboot; then
      echo 'Nao foi possivel solicitar o reinicio. Execute sudo reboot manualmente.' >&2
      exit 1
    fi
  fi

else
  echo 'Uso:'
  echo '  bash Backup-Desktop-Dux-V2.3.12.sh backup [arquivo.tar.gz]'
  echo '  bash Backup-Desktop-Dux-V2.3.12.sh restore arquivo.tar.gz [--yes] [--bongo-cat]'
  echo '  bash Backup-Desktop-Dux-V2.3.12.sh store'
  echo '  bash Backup-Desktop-Dux-V2.3.12.sh power'
  echo '  bash Backup-Desktop-Dux-V2.3.12.sh apps'
  echo '  bash Backup-Desktop-Dux-V2.3.12.sh capture'
  exit 1
fi
