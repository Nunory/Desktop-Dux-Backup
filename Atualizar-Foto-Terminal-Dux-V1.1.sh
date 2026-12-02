#!/usr/bin/env bash
set -euo pipefail
if [[ $EUID == 0 ]]; then echo "Execute como usuário normal, sem sudo."; exit 1; fi
cfg="${XDG_CONFIG_HOME:-$HOME/.config}"
if [[ -d "$cfg/dms/plugins/terminalPhoto" ]]; then base="$cfg/dms"; elif [[ -d "$cfg/DankMaterialShell/plugins/terminalPhoto" ]]; then base="$cfg/DankMaterialShell"; elif [[ -d "$cfg/dms" ]]; then base="$cfg/dms"; elif [[ -d "$cfg/DankMaterialShell" ]]; then base="$cfg/DankMaterialShell"; else echo "Dux/Dank não localizado."; exit 1; fi
if ! python3 -c 'from PIL import Image, ImageOps' 2>/dev/null; then
  sudo pacman -S --needed python python-pillow
fi
python3 -c 'from PIL import Image, ImageOps'
dir="$base/plugins/terminalPhoto"
if [[ -d "$dir" ]]; then
  state="${XDG_STATE_HOME:-$HOME/.local/state}/terminal-photo/backups"
  mkdir -p "$state"
  previous=$(mktemp -d "$state/v1-XXXXXXXX")
  cp -a "$dir/." "$previous/"
  printf 'Cópia da versão anterior: %s\n' "$previous"
fi
mkdir -p "$dir"
cat > "$dir/plugin.json" <<'PAYLOAD_0'
{
  "id": "terminalPhoto",
  "name": "Foto do Terminal",
  "description": "Troque e enquadre a imagem do Fastfetch nas configurações do Dux.",
  "version": "1.1.0",
  "author": "Desktop Dux",
  "icon": "image",
  "type": "daemon",
  "component": "./TerminalPhoto.qml",
  "settings": "./TerminalPhotoSettings.qml",
  "permissions": [
    "settings_read",
    "settings_write",
    "process"
  ]
}
PAYLOAD_0
cat > "$dir/TerminalPhoto.qml" <<'PAYLOAD_1'
import QtQuick
import qs.Modules.Plugins

PluginComponent {}
PAYLOAD_1
cat > "$dir/TerminalPhotoSettings.qml" <<'PAYLOAD_2'
import QtQuick
import QtQuick.Controls as QQC
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Modals.FileBrowser
import qs.Modules.Plugins

PluginSettings {
    id: root
    pluginId: "terminalPhoto"
    property string sourcePath: ""
    property string previewPath: ""
    property real zoom: 1.0
    property real posX: 0.5
    property real posY: 0.5
    property bool dirty: false
    property bool busy: false
    property bool failed: false
    property string statusText: "A imagem atual é carregada automaticamente."
    property string operation: "current"
    readonly property string helperPath: decodeURIComponent(Qt.resolvedUrl("image_helper.py").toString().replace(/^file:\/\//, ""))
    readonly property bool photoReady: photo.status === Image.Ready && sourcePath !== ""
    function fileUrl(path) {
        return path ? "file://" + path.split("/").map(s => encodeURIComponent(s)).join("/") : "";
    }
    function localPath(path) {
        return path.startsWith("file://") ? decodeURIComponent(path.replace(/^file:\/\//, "")) : path;
    }
    function runTask(action, args) {
        if (busy) return;
        operation = action;
        busy = true; failed = false;
        worker.command = ["python3", helperPath, action].concat(args);
        worker.running = true;
    }
    function adjustZoom(value) {
        if (!photoReady || busy) return;
        const next = Math.max(1, Math.min(4, Math.round(value * 100) / 100));
        if (next !== zoom) { zoom = next; dirty = true; }
    }
    function resetFrame() {
        if (!photoReady || busy) return;
        if (zoom !== 1 || posX !== 0.5 || posY !== 0.5) dirty = true;
        zoom = 1; posX = 0.5; posY = 0.5;
    }
    function refreshPhoto(data) {
        sourcePath = data.source;
        previewPath = "";
        previewPath = data.preview;
        zoom = 1; posX = 0.5; posY = 0.5;
    }
    Component.onCompleted: Qt.callLater(() => root.runTask("current", []))

    Process {
        id: worker
        stdout: StdioCollector { id: output; waitForEnd: true }
        stderr: StdioCollector { id: errors; waitForEnd: true }
        onExited: code => {
            root.busy = false;
            if (code !== 0) {
                root.failed = true;
                root.statusText = errors.text.trim() || "Não foi possível processar a imagem.";
                return;
            }
            try {
                const data = JSON.parse(output.text);
                const action = root.operation;
                root.refreshPhoto(data);
                root.dirty = action === "prepare";
                root.statusText = action === "save" ? "Foto salva. Abra um novo terminal para visualizar." : action === "prepare" ? "Ajuste o enquadramento e salve." : "Selecione outra foto para personalizar o terminal.";
            } catch (e) {
                root.failed = true; root.statusText = "Resposta inválida do editor: " + e;
            }
        }
    }
    LazyLoader {
        id: pickerLoader
        active: false
        FileBrowserModal {
            browserTitle: "Selecionar foto do terminal"
            browserIcon: "image"
            browserType: "terminalPhoto"
            fileExtensions: ["*.png", "*.jpg", "*.jpeg", "*.webp", "*.bmp", "*.gif", "*.tif", "*.tiff", "*.PNG", "*.JPG", "*.JPEG", "*.WEBP"]
            onFileSelected: path => {
                close();
                root.runTask("prepare", [root.localPath(String(path))]);
            }
        }
    }
    // Componentes locais com as cores dinâmicas do próprio shell.
    component PhotoButton: QQC.Button {
        id: button
        property bool primary: false
        implicitHeight: 36
        hoverEnabled: true
        opacity: enabled ? 1 : 0.42
        padding: 8
        contentItem: Text {
            text: button.text
            color: button.primary ? Theme.primaryText : Theme.surfaceText
            font.pixelSize: 13
            font.weight: Font.Medium
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
        background: Rectangle {
            radius: 3
            color: button.primary ? (button.down ? Qt.darker(Theme.primary,1.15) : button.hovered ? Qt.lighter(Theme.primary,1.08) : Theme.primary) : (button.down || button.hovered ? Theme.surfaceVariant : "transparent")
            border.width: button.primary ? 0 : 1
            border.color: button.activeFocus ? Theme.primary : Qt.rgba(Theme.outline.r,Theme.outline.g,Theme.outline.b,0.45)
        }
    }
    Column {
        width: parent.width
        spacing: 12
        Text {
            text: "Imagem do Fastfetch"
            color: Theme.surfaceText
            font.pixelSize: 17
            font.weight: Font.DemiBold
        }
        Text {
            width: parent.width
            text: "512 × 512 px · PNG · salvo localmente"
            color: Theme.surfaceVariantText
            font.pixelSize: 12
        }
        Rectangle {
            id: frame
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(240, parent.width - 12)
            height: width
            color: Theme.surfaceVariant
            clip: true
            Image {
                id: photo
                cache: false
                asynchronous: true
                source: root.fileUrl(root.previewPath)
                readonly property real scaleToFill: sourceSize.width > 0 && sourceSize.height > 0 ? Math.max(frame.width/sourceSize.width, frame.height/sourceSize.height) : 1
                width: sourceSize.width * scaleToFill * root.zoom
                height: sourceSize.height * scaleToFill * root.zoom
                x: -Math.max(0,width-frame.width)*root.posX
                y: -Math.max(0,height-frame.height)*root.posY
                smooth: true
                mipmap: true
            }
            Text {
                anchors.centerIn: parent
                visible: photo.status !== Image.Ready
                text: root.busy ? "Carregando…" : "Nenhuma imagem"
                color: Theme.surfaceVariantText
                font.pixelSize: 13
            }
            MouseArea {
                anchors.fill: parent
                enabled: root.photoReady && !root.busy
                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                preventStealing: true
                property real startX
                property real startY
                property real oldX
                property real oldY
                onPressed: mouse => { startX=mouse.x; startY=mouse.y; oldX=root.posX; oldY=root.posY; }
                onPositionChanged: mouse => {
                    if (!pressed) return;
                    const dx=photo.width-frame.width, dy=photo.height-frame.height;
                    if (dx>0.5) root.posX=Math.max(0,Math.min(1,oldX-(mouse.x-startX)/dx));
                    if (dy>0.5) root.posY=Math.max(0,Math.min(1,oldY-(mouse.y-startY)/dy));
                    if (root.posX!==oldX || root.posY!==oldY) root.dirty=true;
                }
                onWheel: wheel => { root.adjustZoom(root.zoom+(wheel.angleDelta.y>0 ? 0.1 : -0.1)); wheel.accepted=true; }
            }
            Rectangle {
                anchors.fill: parent
                color: "transparent"
                border.width: 1
                border.color: Theme.outline
                opacity: 0.55
            }
        }
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 6
            PhotoButton { width: 38; text: "−"; enabled: root.photoReady && !root.busy && root.zoom>1; onClicked: root.adjustZoom(root.zoom-0.1) }
            Text { width: 66; height: 36; text: Math.round(root.zoom*100)+"%"; color: Theme.surfaceText; font.pixelSize: 13; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter }
            PhotoButton { width: 38; text: "+"; enabled: root.photoReady && !root.busy && root.zoom<4; onClicked: root.adjustZoom(root.zoom+0.1) }
            PhotoButton { width: 88; text: "Centralizar"; enabled: root.photoReady && !root.busy; onClicked: root.resetFrame() }
        }
        Text {
            width: parent.width
            text: "Role para ampliar. Arraste a foto para posicionar."
            color: Theme.surfaceVariantText
            font.pixelSize: 12
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
        }
        Row {
            width: parent.width
            spacing: 8
            PhotoButton {
                width: (parent.width-8)/2
                text: "Selecionar foto"
                enabled: !root.busy
                onClicked: { pickerLoader.active=true; if (pickerLoader.item) pickerLoader.item.open(); }
            }
            PhotoButton {
                width: (parent.width-8)/2
                primary: true
                text: root.busy && root.operation === "save" ? "Salvando…" : "Salvar foto"
                enabled: root.photoReady && root.dirty && !root.busy
                onClicked: root.runTask("save", [root.sourcePath,String(root.zoom),String(root.posX),String(root.posY)])
            }
        }
        Text {
            width: parent.width
            text: root.statusText
            color: root.failed ? Theme.error : Theme.surfaceVariantText
            font.pixelSize: 12
            wrapMode: Text.WordWrap
        }
    }
}
PAYLOAD_2
cat > "$dir/image_helper.py" <<'PAYLOAD_3'
#!/usr/bin/env python3
"""Backend local do plugin, sem interface gráfica nem alterações no Ghostty."""
import json, math, os, re, shutil, sys, tempfile, time
from pathlib import Path
from PIL import Image, ImageOps

SIZE = 512
CFG = Path(os.environ.get('XDG_CONFIG_HOME') or Path.home()/'.config')/'fastfetch'
DEST = CFG/'images'/'logo.png'
CACHE = Path(os.environ.get('XDG_CACHE_HOME') or Path.home()/'.cache')/'terminal-photo'

def load(path):
    with Image.open(path) as im:
        if im.width*im.height > 60_000_000:
            raise ValueError('Imagem acima de 60 megapixels.')
        return ImageOps.exif_transpose(im).convert('RGBA')

def crop(im, zoom, x, y):
    if not all(map(math.isfinite, (zoom,x,y))):
        raise ValueError('Enquadramento inválido.')
    w,h=im.size
    side=min(w,h)/max(1,min(4,zoom))
    left=(w-side)*max(0,min(1,x)); top=(h-side)*max(0,min(1,y))
    return im.resize((SIZE,SIZE),Image.Resampling.LANCZOS,box=(left,top,left+side,top+side))

def prepare(path):
    im=load(path)
    im.thumbnail((2048,2048),Image.Resampling.LANCZOS)
    CACHE.mkdir(parents=True,exist_ok=True,mode=0o700)
    # Cache temporário: não acumular prévias antigas indefinidamente.
    for p in CACHE.glob('preview-*.png'):
        try:
            if time.time()-p.stat().st_mtime>86400: p.unlink()
        except OSError: pass
    fd,tmp=tempfile.mkstemp(prefix='preview-',suffix='.png',dir=CACHE); os.close(fd)
    try: im.save(tmp,format='PNG')
    except Exception:
        Path(tmp).unlink(missing_ok=True); raise
    return {'source':str(path),'preview':tmp}

def save(path,zoom,x,y):
    config=CFG/'config.jsonc'
    if not config.is_file() or not re.search(r'"source"\s*:\s*"[^"\n]*logo\.png"',config.read_text(encoding='utf-8')):
        raise ValueError('Fastfetch não está configurado para logo.png. Nada foi alterado.')
    result=crop(load(path),zoom,x,y)
    DEST.parent.mkdir(parents=True,exist_ok=True)
    fd,tmp=tempfile.mkstemp(prefix='.logo-',suffix='.png',dir=DEST.parent); os.close(fd)
    try:
        result.save(tmp,format='PNG',optimize=True)
        if DEST.is_file(): shutil.copy2(DEST,DEST.with_name('logo.previous.png'))
        os.chmod(tmp,0o644); os.replace(tmp,DEST)
    finally: Path(tmp).unlink(missing_ok=True)
    return {'source':str(DEST),'preview':str(DEST)}

def main():
    action=sys.argv[1]
    if action=='current':
        result={'source':str(DEST),'preview':str(DEST)} if DEST.is_file() else {'source':'','preview':''}
    elif action=='prepare': result=prepare(Path(sys.argv[2]))
    elif action=='save': result=save(Path(sys.argv[2]),*map(float,sys.argv[3:6]))
    else: raise ValueError('Operação inválida.')
    print(json.dumps(result,ensure_ascii=False))

if __name__=='__main__':
    try: main()
    except Exception as exc:
        print(str(exc),file=sys.stderr); sys.exit(1)
PAYLOAD_3
# O editor antigo não é mais utilizado. Já está preservado na cópia de segurança.
rm -f -- "$dir/editor.py"
printf '\nFoto do Terminal V1.1 instalada em %s\n' "$dir"
printf 'Execute dms restart e abra Configurações > Plugins > Foto do Terminal.\n'
