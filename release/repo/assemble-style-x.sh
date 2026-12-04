#!/usr/bin/env bash
# Assemble the pinned Style-X payload from local inputs; do not install or start it.
set -euo pipefail
umask 022

readonly inir_revision=8b5f92a763f02a39f9081675cca7abef5f6832f8
readonly hub_revision=d3808141bf8eb714961bded9304d9392557692c4
readonly family_source=families/iris
readonly family_destination=modules/iris

usage() {
  printf 'Usage: %s TARGET [INIR_CHECKOUT [INIR_HUB_CHECKOUT [INPUT_DIR]]]\n' "${0##*/}"
  printf 'TARGET must be new, with an existing parent outside Git worktrees or ignored by Ryoku Git.\n'
  printf 'By default, sources are ../iNiR and local/inir-hub relative to the Ryoku checkout.\n'
  printf 'INPUT_DIR defaults to local/style-x-inputs; see style-x-inputs.tsv for URLs and hashes.\n'
}

fail() {
  printf '%s: %s\n' "${0##*/}" "$*" >&2
  exit 1
}

if [[ "${1:-}" == --help ]]; then
  usage
  exit 0
fi
if (( $# < 1 || $# > 4 )); then
  usage >&2
  exit 2
fi

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
inir=${2:-"$root/../iNiR"}
hub=${3:-"$root/local/inir-hub"}
inputs=${4:-"$root/local/style-x-inputs"}
arch=$(uname -m)
case "$arch" in
  x86_64|aarch64) ;;
  *) fail "no pinned Style-X colour solver for $arch" ;;
esac
while read -r platform digest filename _; do
  [[ "$platform" == any || "$platform" == "$arch" ]] || continue
  (cd -- "$inputs" && printf '%s  %s\n' "$digest" "$filename" | sha256sum --check --status) ||
    fail "missing or mismatched $inputs/$filename (see release/repo/style-x-inputs.tsv)"
done < "$root/release/repo/style-x-inputs.tsv"
parent=$(realpath -e -- "$(dirname -- "$1")")
target="$parent/$(basename -- "$1")"

# Use local Git objects, never a dirty checkout, a replacement, or a promisor remote.
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR
export GIT_NO_REPLACE_OBJECTS=1 GIT_NO_LAZY_FETCH=1 GIT_ATTR_NOSYSTEM=1
export LC_ALL=C
[[ -d "$parent" ]] || fail "not a directory: $parent"
if [[ "$parent" == "$root" || "$parent" == "$root/"* ]]; then
  [[ $(git -C "$parent" rev-parse --show-toplevel) == "$root" ]] &&
    git -C "$root" check-ignore -q -- "$parent" &&
    git -C "$root" check-ignore -q -- "$target" ||
    fail "destination and its parent must be ignored by Ryoku Git: $target"
elif git -C "$parent" rev-parse --git-dir >/dev/null 2>&1; then
  fail "destination must be outside other Git worktrees: $parent"
fi
[[ ! -e "$target" && ! -L "$target" ]] || fail "destination already exists: $target"

extract_pin() {
  local checkout=$1 revision=$2 destination=$3
  shift 3
  [[ $(git -C "$checkout" cat-file -t "$revision" 2>/dev/null) == commit ]] ||
    fail "commit $revision is unavailable in local checkout $checkout"
  git -C "$checkout" -c core.attributesFile=/dev/null -c tar.umask=0022 \
    archive --format=tar "$revision" -- "$@" |
    tar -x --no-same-owner -C "$destination"
}
stage=$(mktemp -d -- "$parent/.style-x.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
base="$stage/inir"
plugins="$stage/hub"
payload="$stage/payload"
mkdir -- "$base" "$plugins"
extract_pin "$inir" "$inir_revision" "$base"
extract_pin "$hub" "$hub_revision" "$plugins" "$family_source"

[[ $(<"$base/VERSION") == 3.1.2 ]] || fail 'unexpected iNiR version'
family="$plugins/$family_source"
jq -e --arg provides "$family_destination" \
  '.id == "iris" and .kind == "family" and .version == "2.33.87" and .provides == $provides' \
  "$family/plugin.json" >/dev/null || fail 'unexpected iRiS family manifest'
# The Hub's root MIT license only applies to its tools and templates.
jq -e '.license == "GPL-3.0-only"' "$family/hub.json" >/dev/null ||
  fail 'unexpected iRiS family license'

source "$base/sdata/lib/runtime-payload.sh"
runtime_payload copy --root "$base" --target "$payload"
# The copy policy omits the root QML module descriptor and GPL license and notice.
cp -p -- "$base/qmldir" "$base/LICENSE" "$base/NOTICE" "$payload/"
[[ ! -e "$payload/$family_destination" && ! -L "$payload/$family_destination" ]] ||
  fail "base payload already contains $family_destination"
cp -a -- "$family" "$payload/$family_destination"
port="$root/ryoku/shell/quickshell/inir/port"
patch --batch --forward --fuzz=0 -p1 -d "$payload" < "${port%/port}/patches/style-x-orbit.patch" > /dev/null ||
  fail 'could not apply the Style-X Orbit port'
install -m 644 -- "$port/orbit/"*.qml "$payload/$family_destination/orbit/"
for view in IrisDesktopOrbit OrbitGrid OrbitWorkspace OrbitWindow OrbitCapture; do
  printf '%s 1.0 %s.qml\n' "$view" "$view" >> "$payload/$family_destination/orbit/qmldir"
done
patch --batch --forward --fuzz=0 -p1 -d "$payload" < "$port/shelf.patch" > /dev/null ||
  fail 'could not apply the Style-X Shelf port'
patch --batch --forward --fuzz=0 -p1 -d "$payload" < "$port/vitals.patch" > /dev/null ||
  fail 'could not apply the Style-X Vitals port'
patch --batch --forward --fuzz=0 -p1 -d "$payload" < "$port/weather.patch" > /dev/null ||
  fail 'could not apply the Style-X Weather port'
patch --batch --forward --fuzz=0 -p1 -d "$payload" < "$port/writer.patch" > /dev/null ||
  fail 'could not apply the Style-X Writer sidebar port'
install -m 644 -- "$port/IslandDestinationRail.qml" "$payload/modules/iris/bar/island/"
printf '%s\n' 'IslandDestinationRail 1.0 IslandDestinationRail.qml' >> "$payload/modules/iris/bar/island/qmldir"
install -m 644 -- "$root/ryoku/shell/quickshell/inir/scripts/detect_sensors.py" "$payload/scripts/detect_sensors.py"

# Keep stock services for private compositor APIs. Neutral Style-X surfaces
# consume the Code-Zero provider and persist dock pins via the shell daemon.
mkdir -- "$payload/ryokuPort"
install -d -- "$payload/ryokuPort/media" "$payload/scripts/lyrics"
install -m 644 -- "$port/media/"{*.qml,qmldir} "$payload/ryokuPort/media/"
install -d -- "$payload/ryokuPort/notifications"
install -m 644 -- "$port/notifications/"{*.qml,qmldir,Presentation.js} "$payload/ryokuPort/notifications/"
install -m 644 -- "${port%/port}/scripts/lyrics/lyrics.py" "$payload/scripts/lyrics/"
accel="inir-accel-0.1.6-$arch"
mkdir -- "$payload/ryokuPort/bin" "$payload/ryokuPort/licenses" "$payload/ryokuPort/fonts"
tar -xOf "$inputs/$accel.tar.gz" "$accel/inir-accel" > "$payload/ryokuPort/bin/inir-accel"
chmod 755 "$payload/ryokuPort/bin/inir-accel"
for license in LICENSE LICENSE-GPL; do
  tar -xOf "$inputs/$accel.tar.gz" "$accel/$license" > "$payload/ryokuPort/licenses/inir-accel.$license"
done
unzip -p "$inputs/roboto-flex-fonts.zip" 'roboto-flex-fonts/fonts/variable/*.ttf' > "$payload/ryokuPort/fonts/RobotoFlex.ttf"
printf '%s  %s\n' a55c1e67f6dcf27f2bb71dc3e4c03d3abcbc5054411aac943b2f94985195825e \
  "$payload/ryokuPort/fonts/RobotoFlex.ttf" | sha256sum --check --status ||
  fail 'unexpected Roboto Flex variable font'
install -m 644 -- "$inputs/"{Gabarito,Oxanium}.ttf "$payload/ryokuPort/fonts/"
install -m 644 -- "$inputs/"{RobotoFlex,Gabarito,Oxanium}.OFL.txt "$payload/ryokuPort/licenses/"
install -m 644 -- "$root/NOTICE" "$payload/NOTICE.Code-Zero"
install -m 644 -- "$port/Shelf.qml" "$payload/services/deferred/Shelf.qml"
install -d -- "$payload/ryokuPort/vitals" "$payload/scripts/style-x-vitals"
install -m 644 -- "$port/vitals/"{*.qml,qmldir,Format.js} "$payload/ryokuPort/vitals/"
install -m 644 -- "$port/vitals/"{sample,hardware_metrics,io_metrics}.py "$payload/scripts/style-x-vitals/"
install -d -- "$payload/ryokuPort/weather"
install -m 644 -- "$port/weather/"{*.qml,qmldir} "$payload/ryokuPort/weather/"
install -m 644 -- "$port/weather/Forecast.js" "$payload/services/IslandForecast.js"
install -m 644 -- "$root/ryoku/shell/quickshell/shell/services/Clipboard.qml" "$payload/ryokuPort/RyokuClipboard.qml"
install -d -- "$payload/ryokuPort/lib"
install -m 644 -- "$root/ryoku/shell/quickshell/shell/services/Recorder.qml" "$payload/ryokuPort/RyokuRecorder.qml"
install -m 644 -- "$root/ryoku/shell/quickshell/shell/services/lib/screens.js" "$payload/ryokuPort/lib/"
install -m 644 -- "$port/RecorderStatus.qml" "$payload/services/RecorderStatus.qml"
# The package is launched by ryoku-shell, not by the upstream installer or unit.
rm -- "$payload/setup" "$payload/assets/systemd/inir.service"
rm -- "$payload/scripts/videos/record.sh" "$payload/scripts/videos/recorder-pids.sh"
cp -a -- "$root/ryoku/shell/quickshell/ryoshot" "$payload/ryoshot"
install -m 644 -- "$port/"{IrisWm,IrisDockPins,IrisShellIpc,IrisWallpaper,IrisDesktopWallpaper}.qml "$payload/ryokuPort/"
install -m 644 -- "$port/IrisAppAppearance.qml" "$payload/ryokuPort/"
install -m 644 -- "$port/"{IrisWriterIpc.qml,WriterRecords.js} "$payload/ryokuPort/"
install -m 644 -- "$port/"Iris{RyokuSettingsState,ShellSettings,DisplaySettings,DesktopSettings,DesktopLists,ShortcutSettings,UpdateSettings,LockSettings,WallpaperSettings,PowerSettings,AnimationSettings,RecordingSettings,DictationSettings}.qml "$payload/ryokuPort/"
install -m 644 -- "$port/"IrisVoxtype{,Shortcut,Bubble,Activity}.qml "$payload/ryokuPort/"
install -Dm644 -- "$port/voxtype/control.py" "$payload/ryokuPort/voxtype/control.py"
install -m 644 -- "$root/ryoku/wm/hyprland/style_x_voice.py" "$payload/ryokuPort/voxtype/"
install -m 644 -- "$root/ryoku/wm/hyprland/qml/ConfigReloadBridge.qml" "$payload/ryokuPort/IrisVoxtypeReloadBridge.qml"
install -m 644 -- "$port/"{IrisCodeZeroUpdates,IrisReleaseNotes}.qml "$payload/ryokuPort/"
install -m 644 -- "$port/"{IrisGamingBoot.qml,gaming-boot-status.py} "$payload/ryokuPort/"
install -m 644 -- "$port/"Iris{DisplayLayout,DesktopDocument,DesktopInputChoices,DesktopTransaction,DesktopList}.qml "$payload/ryokuPort/"
install -m 644 -- "$port/"IrisShortcut{Binding,Capture}.qml "$payload/ryokuPort/"
install -m 644 -- "$port/"IrisQuickApps{Settings,Page}.qml "$payload/ryokuPort/"
install -m 644 -- "$port/"IrisAppMenu*.qml "$payload/ryokuPort/"
install -d -- "$payload/ryokuPort/XLiquid"
install -m 644 -- "$root/ryoku/assets/brand/x-liquid/"{XLiquidIcon.qml,x-mark.svg,x-glass.svg} "$payload/ryokuPort/XLiquid/"
install -m 644 -- "$root/ryoku/ui/AppPicker.qml" "$payload/ryokuPort/IrisAppPicker.qml"
install -m 644 -- "$port/"IrisNetwork{Settings,Wifi,Bluetooth,Hotspot,Phone,IpEditor,Secret,Import,Vpn}.qml "$payload/ryokuPort/"
install -m 644 -- "$port/"Iris{PrivacySettings,WindowPrivacy,Streamer,StreamerApps,HotspotFirewall}.qml "$payload/ryokuPort/"
install -m 644 -- "$port/"Iris{ProfileSettings,ProfileTransfer,ImportSettings,RashinSettings,FastfetchSettings,FastfetchEmblems,FastfetchModules,FastfetchPreview,StoreSettings}.qml "$payload/ryokuPort/"
install -m 644 -- "$port/"{PrismOrganization.js,IrisDisplayTransaction.qml} "$payload/ryokuPort/"
install -m 644 -- "$port/"Prism{Category,Subnav}.qml "$payload/$family_destination/prism/parts/"
printf '%s\n' 'PrismCategory 1.0 PrismCategory.qml' 'PrismSubnav 1.0 PrismSubnav.qml' \
  >> "$payload/$family_destination/prism/parts/qmldir"
install -d -- "$payload/ryokuPort/ryokuSettings/"{Singletons,schema,lib}
install -m 644 -- "$root/ryoku/hub/quickshell/Singletons/"{Host,Settings,ProviderSchema,NetworkTopic}.qml \
  "$payload/ryokuPort/ryokuSettings/Singletons/"
printf '%s\n' 'singleton Host Host.qml' 'singleton Settings Settings.qml' \
  'singleton ProviderSchema ProviderSchema.qml' \
  'singleton NetworkTopic NetworkTopic.qml' \
  > "$payload/ryokuPort/ryokuSettings/Singletons/qmldir"
install -m 644 -- "$root/ryoku/hub/quickshell/schema/"{WindowSettings,InputPage,GlobalPage,RecordingPage}.js \
  "$payload/ryokuPort/ryokuSettings/schema/"
install -m 644 -- "$root/ryoku/hub/quickshell/pages/lib/arrange.js" "$payload/ryokuPort/ryokuSettings/lib/"
install -m 644 -- "$root/ryoku/hub/quickshell/Combos.js" "$payload/ryokuPort/ryokuSettings/lib/"
install -m 644 -- "$root/ryoku/hub/quickshell/barstudio/Subshells.js" "$payload/ryokuPort/ryokuSettings/lib/"
native_wall="$root/ryoku/shell/quickshell/shell/modules/wallpaper"
install -d -- "$payload/ryokuPort/nativeWallpaper/Singletons"
install -m 644 -- "$native_wall/"{Wallpaper.qml,WallpaperFrame.qml,WallpaperFramedPlane.qml,Backdrop.qml,ScenePointer.qml,reveal.frag.qsb} \
  "$payload/ryokuPort/nativeWallpaper/"
install -m 644 -- "$native_wall/Singletons/"{Motion.qml,qmldir,OverviewBackdropConfig.qml} "$payload/ryokuPort/nativeWallpaper/Singletons/"
install -d -- "$payload/ryokuPort/nativeWallpaper/skwd"
install -m 644 -- "$native_wall/skwd/"* "$payload/ryokuPort/nativeWallpaper/skwd/"
install -m 644 -- "$root/ryoku/shell/quickshell/shell/services/Polkit.qml" "$payload/ryokuPort/RyokuPolkit.qml"
install -m 644 -- "$port/"{IrisPolkitIsland.qml,IrisPolkitPresentation.qml,PolkitContour.js} "$payload/ryokuPort/"
install -m 755 -- "$root/ryoku/wm/hyprland/style-x-launch.py" "$payload/launch"
install -m 644 -- "$root/ryoku/shell/quickshell/shell/services/SessionActions.qml" "$payload/ryokuPort/RyokuSessionActions.qml"
printf '%s\n' 'module qs.ryokuPort' 'singleton IrisWm 1.0 IrisWm.qml' \
  'singleton IrisDockPins 1.0 IrisDockPins.qml' 'IrisShellIpc 1.0 IrisShellIpc.qml' \
  'singleton RyokuClipboard 1.0 RyokuClipboard.qml' \
  'singleton RyokuRecorder 1.0 RyokuRecorder.qml' \
  'singleton RyokuPolkit 1.0 RyokuPolkit.qml' \
  'IrisPolkitIsland 1.0 IrisPolkitIsland.qml' \
  'singleton IrisPolkitPresentation 1.0 IrisPolkitPresentation.qml' \
  'singleton RyokuSessionActions 1.0 RyokuSessionActions.qml' \
  'singleton IrisGamingBoot 1.0 IrisGamingBoot.qml' \
  'singleton IrisWallpaper 1.0 IrisWallpaper.qml' \
  'IrisDesktopWallpaper 1.0 IrisDesktopWallpaper.qml' \
  'IrisAppAppearance 1.0 IrisAppAppearance.qml' \
  'IrisWriterIpc 1.0 IrisWriterIpc.qml' \
  'singleton IrisRyokuSettingsState 1.0 IrisRyokuSettingsState.qml' \
  'singleton IrisShellSettings 1.0 IrisShellSettings.qml' \
  'singleton IrisDisplaySettings 1.0 IrisDisplaySettings.qml' \
  'singleton IrisDesktopSettings 1.0 IrisDesktopSettings.qml' \
  'singleton IrisDesktopLists 1.0 IrisDesktopLists.qml' \
  'singleton IrisPowerSettings 1.0 IrisPowerSettings.qml' \
  'singleton IrisAnimationSettings 1.0 IrisAnimationSettings.qml' \
  'singleton IrisRecordingSettings 1.0 IrisRecordingSettings.qml' \
  'singleton IrisDictationSettings 1.0 IrisDictationSettings.qml' \
  'singleton IrisVoxtype 1.0 IrisVoxtype.qml' \
  'IrisVoxtypeShortcut 1.0 IrisVoxtypeShortcut.qml' \
  'IrisVoxtypeBubble 1.0 IrisVoxtypeBubble.qml' \
  'IrisVoxtypeActivity 1.0 IrisVoxtypeActivity.qml' \
  'IrisVoxtypeReloadBridge 1.0 IrisVoxtypeReloadBridge.qml' \
  'singleton IrisNetworkSettings 1.0 IrisNetworkSettings.qml' \
  'singleton IrisPrivacySettings 1.0 IrisPrivacySettings.qml' \
  'singleton IrisStreamer 1.0 IrisStreamer.qml' \
  'IrisStreamerApps 1.0 IrisStreamerApps.qml' \
  'IrisWindowPrivacy 1.0 IrisWindowPrivacy.qml' \
  'IrisHotspotFirewall 1.0 IrisHotspotFirewall.qml' \
  'singleton IrisProfileSettings 1.0 IrisProfileSettings.qml' \
  'singleton IrisImportSettings 1.0 IrisImportSettings.qml' \
  'singleton IrisFastfetchSettings 1.0 IrisFastfetchSettings.qml' \
  'singleton IrisRashinSettings 1.0 IrisRashinSettings.qml' \
  'singleton IrisStoreSettings 1.0 IrisStoreSettings.qml' \
  'IrisNetworkWifi 1.0 IrisNetworkWifi.qml' \
  'IrisNetworkBluetooth 1.0 IrisNetworkBluetooth.qml' \
  'IrisNetworkHotspot 1.0 IrisNetworkHotspot.qml' \
  'IrisNetworkPhone 1.0 IrisNetworkPhone.qml' \
  'IrisNetworkVpn 1.0 IrisNetworkVpn.qml' \
  'singleton IrisShortcutSettings 1.0 IrisShortcutSettings.qml' \
  'IrisShortcutCapture 1.0 IrisShortcutCapture.qml' \
  'IrisShortcutBinding 1.0 IrisShortcutBinding.qml' \
  'singleton IrisQuickAppsSettings 1.0 IrisQuickAppsSettings.qml' \
  'IrisQuickAppsPage 1.0 IrisQuickAppsPage.qml' \
  'singleton IrisAppMenuStore 1.0 IrisAppMenuStore.qml' \
  'IrisAppMenu 1.0 IrisAppMenu.qml' \
  'IrisAppMenuActions 1.0 IrisAppMenuActions.qml' \
  'IrisAppMenuTile 1.0 IrisAppMenuTile.qml' \
  'IrisAppMenuIcon 1.0 IrisAppMenuIcon.qml' \
  'singleton IrisAppMenuSettings 1.0 IrisAppMenuSettings.qml' \
  'IrisAppMenuSettingsPage 1.0 IrisAppMenuSettingsPage.qml' \
  'IrisAppPicker 1.0 IrisAppPicker.qml' \
  'singleton IrisUpdateSettings 1.0 IrisUpdateSettings.qml' \
  'singleton IrisCodeZeroUpdates 1.0 IrisCodeZeroUpdates.qml' \
  'singleton IrisLockSettings 1.0 IrisLockSettings.qml' \
  'singleton IrisWallpaperSettings 1.0 IrisWallpaperSettings.qml' \
  'IrisDesktopDocument 1.0 IrisDesktopDocument.qml' \
  'IrisDesktopTransaction 1.0 IrisDesktopTransaction.qml' \
  'IrisDisplayTransaction 1.0 IrisDisplayTransaction.qml' \
  'IrisDesktopInputChoices 1.0 IrisDesktopInputChoices.qml' > "$payload/ryokuPort/qmldir"
python3 - "$payload" "$port/pt_BR" <<'PY'
from pathlib import Path
import json
import re
import sys
import runpy

payload = Path(sys.argv[1])
family = payload / "modules/iris"

def patch(relative, changes, *, replace_service=False, port_import=True, root=family):
    path = root / relative
    text = path.read_text()
    if replace_service:
        if "NiriService." not in text:
            raise SystemExit(f"{path}: missing NiriService calls")
        text = text.replace("NiriService.", "IrisWm.")
    if port_import:
        changes = [("import qs.services\n", "import qs.services\nimport qs.ryokuPort\n"), *changes]
    for old, new in changes:
        if text.count(old) != 1:
            raise SystemExit(f"{path}: expected unique overlay anchor: {old!r}")
        text = text.replace(old, new, 1)
    path.write_text(text)

def replace_launcher_block(text, start, end, replacement):
    if text.count(start) != 1 or text.count(end) != 1:
        raise SystemExit(f"scripts/inir: expected unique launcher boundaries {start!r}, {end!r}")
    begin = text.index(start)
    finish = text.index(end, begin + len(start))
    return text[:begin] + replacement + text[finish:]

launcher = payload / "scripts/inir"
text = launcher.read_text()
text = replace_launcher_block(text, "# The inir binary (", 'qs_bin="/usr/bin/qs"', "")
text = replace_launcher_block(text, "resolve_config_dir() {\n", "\nlist_instances() {\n", '''resolve_config_dir() {
    if [[ -n "$config_dir" && "$(canonicalize_path "$config_dir")" != "$launcher_root" ]]; then
        echo "This helper only targets the packaged Style-X runtime: $launcher_root" >&2
        exit 1
    fi
    config_dir="$launcher_root"
}
''')
text = replace_launcher_block(text, "ensure_running_instance() {\n", "\nensure_running_instance_for_ipc() {\n", '''ensure_running_instance() {
    import_running_instance_environment "$1" >/dev/null 2>&1 || true
    has_instances "$1" && return 0
    echo "Style-X is not running here; check ryoku-shell.service." >&2
    return 1
}
''')
text = replace_launcher_block(text, "case \"$command_name\" in\n    install)\n", "    logs)\n        require_qs\n", '''case "$command_name" in
    start|stop|run|restart|kill|install|repair|setup|service|compositor|cleanup-orphans|doctor|update|reinstall|rollback|my-changes|uninstall|config|info|backup|status|webengine)
        echo "Style-X is managed by ryoku-shell.service. Use 'ryoku-shell reload' or Prism Updates." >&2
        exit 1
        ;;
''')
text = replace_launcher_block(text, "    repair)\n", "    path)\n", "")
text = replace_launcher_block(text, "    setup)\n        while", "    version)\n        show_version", "")
text = replace_launcher_block(text, "    # --debug restarts the shell", "    # --full decodes", '''    if [[ "${1:-}" == "--debug" ]]; then
        echo "Debug relaunch is not supported by the Style-X helper; use journalctl --user -u ryoku-shell.service." >&2
        return 1
    fi

''')
launcher.write_text(text)
patch("scripts/inir", [
    ('''    local setup_dir
    setup_dir="$(resolve_setup_dir)"
    local colors_dir="$setup_dir/scripts/colors"''', '''    local colors_dir="$launcher_root/scripts/colors"'''),
], root=payload, port_import=False)
(payload / "scripts/restart-shell.sh").write_text("#!/usr/bin/env bash\nexec ryoku-shell reload\n")
patch("services/MemoryPressureService.qml", [
    ('[Quickshell.shellPath("scripts/inir"), "service", "restart"]', '["ryoku-shell", "reload"]'),
], root=payload, port_import=False)

patch("modules/common/Directories.qml", [
    ('    property string recordScriptPath: `${Directories.scriptsPath}/videos/record.sh`\n', ""),
    ('    property string recorderPidsScriptPath: `${Directories.scriptsPath}/videos/recorder-pids.sh`\n', ""),
], root=payload, port_import=False)
patch("services/GlobalActions.qml", [
    ('''            keywords: ["record", "screen", "video", "capture", "wf-recorder", "audio", "microphone", "mic"],
            execute: () => {
                const args = ["bash", Directories.recordScriptPath]
                if (RecorderStatus.isRecording)
                    args.push("--stop")
                else
                    args.push("--fullscreen", "--sound")
                Quickshell.execDetached(args)
                RecorderStatus.scheduleQuickCheck()
            }''', '''            keywords: ["record", "screen", "video", "capture", "audio", "microphone", "mic"],
            execute: () => RecorderStatus.toggle()'''),
], root=payload, port_import=False)
patch("modules/shared/regionSelector/RegionSelectorRouter.qml", [
    ('''    function record(): void { open(RegionSelection.SnipAction.Record, RegionSelection.SelectionMode.RectCorners) }
    function recordWithSound(): void { open(RegionSelection.SnipAction.RecordWithSound, RegionSelection.SelectionMode.RectCorners) }''',
     '''    function record(): void { root.recordRegion(false) }
    function recordWithSound(): void { root.recordRegion(true) }
    function recordRegion(withAudio: bool): void {
        if (RecorderStatus.isRecording) { RecorderStatus.stop(); return }
        root.open(withAudio ? RegionSelection.SnipAction.RecordWithSound : RegionSelection.SnipAction.Record,
            RegionSelection.SelectionMode.RectCorners)
    }'''),
], root=payload, port_import=False)
patch("modules/shared/regionSelector/RegionSelection.qml", [
    ("root.preparationDone = !checkRecordingProc.running;", "root.preparationDone = true;"),
    ('''    property bool recordingShouldStop: false
    Process {
        id: checkRecordingProc
        running: isRecording
        command: [Directories.recorderPidsScriptPath]
        onExited: (exitCode, exitStatus) => {
            root.preparationDone = !screenshotProc.running
            root.recordingShouldStop = (exitCode === 0);
        }
    }
''', ""),
    ('''        if (root.isRecording && root.recordingShouldStop) {
            Quickshell.execDetached([Directories.recordScriptPath, "--stop"]);
            root.dismiss();
            return;
        }
''', ""),
    ('''        // wf-recorder takes slurp's geometry: logical units in the global layout, not this
        // output's physical pixels (#304: off on a second monitor or at any scale but 1).
        const outputLogical = root.useNiri ? NiriService.outputs?.[root.screen.name]?.logical : null
        const recordX = Math.round(root.regionX + (outputLogical?.x ?? root.monitorOffsetX))
        const recordY = Math.round(root.regionY + (outputLogical?.y ?? root.monitorOffsetY))
        const slurpRegion = `${recordX},${recordY} ${Math.round(root.regionWidth)}x${Math.round(root.regionHeight)}`
''', ""),
    ('''            case RegionSelection.SnipAction.Record:
                snipProc.command = ["bash", "-c", `${Directories.recordScriptPath} --region '${slurpRegion}'`]
                break;
            case RegionSelection.SnipAction.RecordWithSound:
                snipProc.command = ["bash", "-c", `${Directories.recordScriptPath} --region '${slurpRegion}' --sound`]
                break;''', '''            case RegionSelection.SnipAction.Record:
            case RegionSelection.SnipAction.RecordWithSound: {
                const width = Math.round(root.regionWidth), height = Math.round(root.regionHeight)
                const x = Math.round(root.regionX + root.screen.x), y = Math.round(root.regionY + root.screen.y)
                const withAudio = root.action === RegionSelection.SnipAction.RecordWithSound
                Quickshell.execDetached(["rm", "-f", "--", root.screenshotPath])
                root.dismiss()
                if (width > 0 && height > 0) RecorderStatus.start(`${width}x${height}+${x}+${y}`, withAudio)
                return
            }'''),
    ('''        if (root.action === RegionSelection.SnipAction.Record
                || root.action === RegionSelection.SnipAction.RecordWithSound)
            RecorderStatus.scheduleQuickCheck();
''', ""),
], root=payload, port_import=False)
patch("regionSelector/IrisOptionsToolbar.qml", [
    ('{ action: RegionSelection.SnipAction.Record, icon: "videocam"', '{ action: RegionSelection.SnipAction.RecordWithSound, icon: "videocam"'),
    ('return root.action === RegionSelection.SnipAction.RecordWithSound ? 4 : 0',
     'return root.action === RegionSelection.SnipAction.Record ? 4 : 0'),
], port_import=False)
patch("modules/shared/recordingOsd/RecordingOsd.qml", [
    ('''    function stopRecording(): void {
        Quickshell.execDetached([Directories.recordScriptPath, "--stop"])
        RecorderStatus.scheduleQuickCheck()
    }''', '    function stopRecording(): void { RecorderStatus.stop() }'),
    ("    function startHideTimer(): void {", "    Component.onCompleted: if (RecorderStatus.isRecording) root.startHideTimer()\n\n    function startHideTimer(): void {"),
], root=payload, port_import=False)
patch("modules/shared/overlay/OverlayContext.qml", [
    ('                if (root._check) RecorderStatus.scheduleQuickCheck()\n', ""),
    ('''    property bool _check: false
    // `check`: the recorder's state is read again right after (a recording starts or stops).
    function afterClose(command: list<string>, check: bool): void {''', '    function afterClose(command: list<string>): void {'),
    ('            root._check = check\n', ""),
    ('            if (check) RecorderStatus.scheduleQuickCheck()\n', ""),
    ('"region", "screenshot"], false)', '"region", "screenshot"])'),
    ('"grim - | wl-copy"], false)', '"grim - | wl-copy"])'),
    ('"region", "recordWithSound"], true)', '"region", "recordWithSound"])'),
    ('root.afterClose([Directories.recordScriptPath, "--fullscreen", "--sound"], true)',
     'root.afterClose(RecorderStatus.startCommand("", true))'),
    ('''    function stopRecording(): void {
        Quickshell.execDetached([Directories.recordScriptPath, "--stop"])
        RecorderStatus.scheduleQuickCheck()
    }''', '    function stopRecording(): void { RecorderStatus.stop() }'),
], root=payload, port_import=False)
patch("modules/shared/overlay/recorder/Recorder.qml", [
    ('''    readonly property string savePath: {
        const configured = String(Config.getNestedValue("screenRecord.savePath", ""))
        if (configured.length > 0) return configured
        const videos = FileUtils.trimFileProtocol(Directories.videos)
        return videos || `${FileUtils.trimFileProtocol(Directories.home)}/Videos`
    }''', '    readonly property string savePath: RecorderStatus.recordingsDirectory'),
    ('            Config.setNestedValue(root.folderTarget === "screenshots" ? "regionSelector.savePath" : "screenRecord.savePath", path)',
     '''            if (root.folderTarget === "screenshots") Config.setNestedValue("regionSelector.savePath", path)
            else RecorderStatus.setRecordingsDirectory(path)'''),
], root=payload, port_import=False)
for view in ("bar/island/IslandActivityPage.qml", "bar/island/IslandLiveGrid.qml"):
    patch(view, [('Quickshell.execDetached([Directories.recordScriptPath, "--stop"])\n                RecorderStatus.scheduleQuickCheck()',
                  "RecorderStatus.stop()")], port_import=False)
patch("control/IrisControlGrid.qml", [
    ('ctl.recording ? Translation.tr("Recording") : Translation.tr("With sound")',
     '''ctl.recording ? Translation.tr("Recording")
                : RecorderStatus.configuredAudioMode === "none" ? Translation.tr("No audio")
                : RecorderStatus.configuredAudioMode === "microphone" ? Translation.tr("Microphone")
                : RecorderStatus.configuredAudioMode === "both" ? Translation.tr("System and microphone") : Translation.tr("System audio")'''),
    ('''                const args = ["bash", Directories.recordScriptPath]
                args.push(...(ctl.recording ? ["--stop"] : ["--fullscreen", "--sound"]))
                Quickshell.execDetached(args)
                RecorderStatus.scheduleQuickCheck()''', "                RecorderStatus.toggle()"),
], port_import=False)

patch("services/ResourceUsage.qml", [
    ("    property real cpuUsage: 0\n", '''    property real cpuUsage: 0
    property bool vitalsWatching: false
    property var vitalsCpu: null
    property var vitalsMemory: null
'''),
    ("        swapFree = Number(textMeminfo.match(/SwapFree: *(\\d+)/)?.[1] ?? 0);\n", '''        swapFree = Number(textMeminfo.match(/SwapFree: *(\\d+)/)?.[1] ?? 0);
        if (root.vitalsWatching) {
            const field = key => {
                const match = textMeminfo.match(new RegExp("^" + key + ":\\\\s+(\\\\d+)", "m"));
                return match ? Number(match[1]) * 1024 : null;
            };
            const free = field("MemFree"), available = field("MemAvailable");
            const cached = field("Cached"), buffers = field("Buffers");
            const reclaim = field("SReclaimable"), shmem = field("Shmem");
            const cache = [cached, buffers, reclaim, shmem].every(v => v !== null) && free !== null
                ? Math.max(0, Math.min(memoryTotal * 1024 - free, cached + buffers + reclaim - shmem)) : null;
            root.vitalsMemory = memoryTotal > 0 ? {
                total: memoryTotal * 1024, free, available, cache,
                used: available === null ? null : Math.max(0, memoryTotal * 1024 - available),
                occupied: cache === null ? null : memoryTotal * 1024 - free - cache,
                swapTotal: field("SwapTotal"), swapFree: field("SwapFree")
            } : null;
        }
'''),
    ("        if (cpuLine) {\n", "        let sampled = false;\n        if (cpuLine) {\n"),
    ("                cpuUsage = totalDiff > 0 && idleDiff >= 0 ?",
     "                sampled = totalDiff > 0 && idleDiff >= 0 && idleDiff <= totalDiff;\n                cpuUsage = totalDiff > 0 && idleDiff >= 0 ?"),
    ("const stats = match[2].trim().split(/\\s+/).map(Number);",
     "const stats = match[2].trim().split(/\\s+/, 8).map(Number);"),
    ("                if (totalDiff > 0)\n                    usage",
     "                if (totalDiff > 0 && idleDiff >= 0 && idleDiff <= totalDiff)\n                    usage"),
    ("        root.cpuCoreUsage = nextCoreUsage.map(core => core.usage);\n", '''        root.cpuCoreUsage = nextCoreUsage.map(core => core.usage);
        if (root.vitalsWatching)
            root.vitalsCpu = { usage: sampled ? root.cpuUsage : null, cores: nextCoreUsage };
'''),
], port_import=False, root=payload)

patch("bar/island/IslandBarZones.qml", [
    ("CompositorService.isNiri && !zones.taken(kind)", "IrisWm.windowWorkspaceMap && !zones.taken(kind)"),
    ("ws.is_active || used[i] || i < all.length - 1",
     'ws.is_active || used[i] || IrisWm.workspaceModel !== "dynamic" || i < all.length - 1'),
], replace_service=True)
patch("bar/island/IslandDesktopPage.qml", [
    ("property var workspaces: CompositorService.isNiri", "property var workspaces: IrisWm.windowWorkspaceMap"),
], replace_service=True)
patch("bar/island/IslandWorkspaces.qml", [
    ("anchors.rightMargin: Math.round(10 * strip.d)", "anchors.rightMargin: overview.visible ? Math.round(10 * strip.d) : 0"),
    ("visible: card.canBring", "visible: card.canBring && IrisWm.moveWindowWithoutFollow"),
    ("id: overview\n", "id: overview\n        visible: IrisWm.nativeOverview\n"),
    ("implicitWidth: Math.round(58 * strip.d)", "implicitWidth: visible ? Math.round(58 * strip.d) : 0"),
], replace_service=True)
patch("bar/IrisBar.qml", [
    ("sourceComponent: IrisOrbit { screen: barWindow.screen }",
     "sourceComponent: IrisWm.desktopOrbit ? desktopOrbit : stripOrbit"),
    ("                IrisBanners {\n",
     '''                Component { id: desktopOrbit; IrisDesktopOrbit { screen: barWindow.screen } }
                Component { id: stripOrbit; IrisOrbit { screen: barWindow.screen } }

                IrisBanners {
'''),
    ("NiriService.inOverview && barWindow.fullscreenHere\n                    && barWindow.takesKeys && !CompositorConfig.overviewTopTakesKeys",
     '''barWindow.fullscreenHere && ((IrisWm.desktopOrbit && (orbitLoader.item?.present ?? false))
                    || (IrisWm.inOverview && barWindow.takesKeys && !CompositorConfig.overviewTopTakesKeys))'''),
    ('''                // An outbound Shelf drag must be able to reach the application below this layer.
                mask: Shelf.draggingOut || barWindow.canvasSuppressed || barWindow.carded ? emptyRegion''',
     '''                readonly property bool bubbleGrabHere: IrisState.bubbleGripScreen === barWindow.hostedOutput
                Region { id: bubbleGripRegion; width: barWindow.width; height: barWindow.height }
                // Retain pointer input on the original chassis without changing keyboard focus.
                // Hyprland releases pressed buttons when this layer takes exclusive keyboard focus.
                mask: Shelf.draggingOut || barWindow.canvasSuppressed || barWindow.carded ? emptyRegion
                    : barWindow.bubbleGrabHere ? bubbleGripRegion'''),
    ("import qs.services\n", "import qs.services\nimport Ryoku.Ui.Singletons as RyokuUi\n"),
    ('''            if ((extra && place === "off") || (!extra && place === "island")) {
                updates[path + (extra ? ".enable" : ".place")] = extra ? false : "island"''',
     '''            if (place === "island") {
                updates[path + ".place"] = "island"
            } else if (extra && place === "off") {
                // Keep the saved position so the extra can be re-enabled there.'''),
    ('`off` (extras)', '`off` (extras; `island` is also supported)'),
    ("    function islandAllowed(screen: var): bool {\n",
     '    function islandAllowed(screen: var): bool {\n        if (!RyokuUi.Tokens.barEnabledFor(screen?.name ?? "")) return false\n'),
    ('''            if (extra && place !== "off") updates[path + ".enable"] = true
            Config.setNestedValues(updates)''', '''            if (extra) IrisPieces.writeExtraPlacement(slot, place !== "off", updates[path + ".place"], updates)
            else Config.setNestedValues(updates)'''),
    ("CompositorService.isNiri && GameMode.hasFullscreenOnOutput(chassisShown.screenName)", "IrisWm.hasFullscreenOnOutput(chassisShown.screenName)"),
    ('fullscreenHere: GameMode.hasFullscreenOnOutput(barWindow.screen?.name ?? "")',
     'fullscreenHere: IrisWm.hasFullscreenOnOutput(barWindow.screen?.name ?? "")'),
    ("NiriService.currentOutput ||", "IrisWm.currentOutput ||"),
    ("const output = NiriService.currentOutput", "const output = IrisWm.currentOutput"),
    ('''if (!(root.options?.revealOnEmpty ?? true) || !CompositorService.isNiri) return false
                    const active = (NiriService.allWorkspaces ?? []).find(ws => ws.output === barWindow.screen?.name && ws.is_active)
                    return active !== undefined && !(NiriService.windows ?? []).some(w => w.workspace_id === active.id)''',
     '''return (root.options?.revealOnEmpty ?? true) && IrisWm.workspaceIsEmpty(barWindow.screen?.name ?? "")'''),
    ('''    // The update overlay is Material's; under iRiS its details live in the New iNiR card.
    Connections {
        target: ShellUpdates
        function onOverlayOpenChanged(): void {
            if (!ShellUpdates.overlayOpen) return
            ShellUpdates.closeOverlay()
            if (!ShellUpdates.hasUpdate && !ShellUpdates.isUpdating) {
                GlobalStates.openSettingsAt("about", "")
                return
            }
            IrisState.bubbleCardRequest = ""
            IrisState.bubbleCardRequest = "shellUpdate"
        }
    }
''', ""),
    ('''TaskbarApps.togglePin(appId)
                const lower = appId.toLowerCase()
                return (Config.options?.apps?.pinned ?? []).some(p => String(p).toLowerCase() === lower) ? "pinned" : "unpinned"''',
     '''if (!IrisDockPins.ready) return "Dock settings unavailable"
                return TaskbarApps.togglePin(appId) ? "pin requested" : "unpin requested"'''),
])
patch("bar/IrisIsland.qml", [
    ("            id: bubblePointer\n", "            id: bubblePointer\n            captureChassis: true\n"),
    ("                            id: pieceGrip\n", "                            id: pieceGrip\n                            captureChassis: true\n"),
    ('''if (root.rightSatelliteRest && IrisStyle.cluster && root.trailingKind === kind) return true''',
     '''if (IrisStyle.cluster && root.trailingKind === kind
                && (root.rightSatelliteRest || root.floatingSlots.includes("right"))) return true'''),
    ("import qs.modules.iris.style\n", "import qs.modules.iris.style\nimport qs.ryokuPort.vitals\nimport qs.ryokuPort.weather\nimport qs.ryokuPort.media\n"),
    ('Translation.tr("Recording saved"), root.clockText(root.lastRecordingSeconds)',
     'Translation.tr("Recording ended"), root.clockText(root.lastRecordingSeconds)'),
    ('''            : (root.effectivePage === "activity" ? root.pageWidth * 384 / 440 : root.pageWidth) * root.d''',
     '''            : (root.effectivePage === "vitals" ? Math.max(680, root.pageWidth)
                : root.effectivePage === "weather" ? Math.max(800, root.pageWidth)
                : root.effectivePage === "media" && IslandMediaState.enabled ? Math.max(680, root.pageWidth)
                : root.effectivePage === "activity" ? root.pageWidth * 384 / 440 : root.pageWidth) * root.d'''),
    ('''                            asynchronous: !cardPage.current
                            sourceComponent: Flickable {
                                width: cardLoader.width
                                implicitHeight: Math.min(Math.round(520 * root.d), cardContent.implicitHeight)
                                contentHeight: cardContent.implicitHeight
                                clip: true
                                IrisCardContent {
                                    id: cardContent
                                    width: parent.width
                                    kind: cardPage.name
                                    screenName: root.targetScreen?.name ?? ""
                                    contentActive: cardPage.current && root.visualExpanded
                                    bodyRadius: chassis.openRadius
                                    bodyInset: root.padding
                                    onNavigate: root.expanded = false
                                }
                            }''', '''                            asynchronous: !cardPage.current
                            sourceComponent: cardPage.name === "vitals" ? vitalsPage
                                : cardPage.name === "weather" ? weatherPage : standardCard
                            Component {
                                id: vitalsPage
                                VitalsPage {
                                    width: cardLoader.width
                                    monitoring: cardPage.current && root.visualExpanded
                                    availableHeight: Math.max(0, (root.targetScreen?.height ?? 720) - 160 * root.d)
                                    plateRadius: IrisStyle.concentric(chassis.openRadius, root.padding, IrisStyle.radiusRow)
                                }
                            }
                            Component {
                                id: weatherPage
                                WeatherIslandPage {
                                    width: cardLoader.width
                                    pageActive: cardPage.current && root.visualExpanded
                                    availableHeight: Math.max(0, (root.targetScreen?.height ?? 720) - 150 * root.d)
                                    plateRadius: IrisStyle.concentric(chassis.openRadius, root.padding, IrisStyle.radiusRow)
                                }
                            }
                            Component {
                                id: standardCard
                                Flickable {
                                    width: cardLoader.width
                                    implicitHeight: Math.min(Math.round(520 * root.d), cardContent.implicitHeight)
                                    contentHeight: cardContent.implicitHeight
                                    clip: true
                                    IrisCardContent {
                                        id: cardContent
                                        width: parent.width
                                        kind: cardPage.name
                                        screenName: root.targetScreen?.name ?? ""
                                        contentActive: cardPage.current && root.visualExpanded
                                        bodyRadius: chassis.openRadius
                                        bodyInset: root.padding
                                        onNavigate: root.expanded = false
                                    }
                                }
                            }'''),
    ('''fullscreenCovered: CompositorService.isNiri
        && GameMode.hasFullscreenOnOutput(root.targetScreen?.name ?? "")
        && !NiriService.inOverview''',
     '''fullscreenCovered: IrisWm.hasFullscreenOnOutput(root.targetScreen?.name ?? "") && !IrisWm.inOverview'''),
])
patch("notificationPopup/IrisBanners.qml", [
    ("CompositorService.isNiri && GameMode.hasFullscreenOnOutput(root.screenName) && !NiriService.inOverview",
     "IrisWm.hasFullscreenOnOutput(root.screenName) && !IrisWm.inOverview"),
])
patch("onScreenDisplay/IrisOSD.qml", [
    ('''fullscreen: CompositorService.isNiri
        && GameMode.hasFullscreenOnOutput(root.screen?.name ?? "") && !NiriService.inOverview''',
     '''fullscreen: IrisWm.hasFullscreenOnOutput(root.screen?.name ?? "") && !IrisWm.inOverview'''),
])
patch("dock/IrisDock.qml", [
    ('''if (!root.revealOnEmpty || !CompositorService.isNiri) return false
                const active = (NiriService.allWorkspaces ?? []).find(ws => ws.output === root.screen?.name && ws.is_active)
                return active !== undefined && !(NiriService.windows ?? []).some(w => w.workspace_id === active.id)''',
     '''return root.revealOnEmpty && IrisWm.workspaceIsEmpty(root.screen?.name ?? "")'''),
    ('''fullscreenCovered: CompositorService.isNiri
                && GameMode.hasFullscreenOnOutput(root.screen?.name ?? "")
                && !NiriService.inOverview''',
     '''fullscreenCovered: IrisWm.hasFullscreenOnOutput(root.screen?.name ?? "") && !IrisWm.inOverview'''),
    ('(root.screen?.name ?? "") === (GlobalStates.focusedScreen?.name ?? "")',
     '(root.screen?.name ?? "") === IrisWm.currentOutput'),
    ('property string focusedAppId: String(NiriService.activeWindow?.app_id ?? "")',
     'property string focusedAppId: String(IrisWm.activeWindow?.app_id ?? "")'),
])
patch("stage/IrisStage.qml", [
    ('''if (!root.autoHide || !(root.options?.revealOnEmpty ?? true) || !CompositorService.isNiri) return false
        const active = (NiriService.allWorkspaces ?? []).find(ws => ws.output === root.screenName && ws.is_active)
        return active !== undefined && !(NiriService.windows ?? []).some(w => w.workspace_id === active.id)''',
     '''return root.autoHide && (root.options?.revealOnEmpty ?? true) && IrisWm.workspaceIsEmpty(root.screenName)'''),
])
patch("components/IrisBubbleFace.qml", [
    ('String(NiriService.keyboardLayoutNames[NiriService.currentKeyboardLayoutIndex] ?? "")', "IrisWm.keyboardLayout"),
    ("(NiriService.allWorkspaces ?? []).filter", "IrisWm.allWorkspaces.filter"),
    ("readonly property int count: Updates.count", "readonly property int count: IrisCodeZeroUpdates.updateAvailable ? 1 : 0"),
    ('root.kind === "updates" ? Updates.count : 0', 'root.kind === "updates" && IrisCodeZeroUpdates.updateAvailable ? 1 : 0'),
])
patch("critical/IrisVerbs.qml", [
    ("NiriService.focusWorkspaceDown()", "IrisWm.focusWorkspaceDown()"),
    ("NiriService.focusWorkspaceUp()", "IrisWm.focusWorkspaceUp()"),
])
patch("services/TaskbarApps.qml", [
    ("        function onPinnedChanged() { root.scheduleAppsRebuild() }\n", ""),
    ('''    Connections {
        target: CompositorService''',
     '''    Connections {
        target: IrisDockPins
        function onPinsChanged() { root.scheduleAppsRebuild() }
    }

    Connections {
        target: CompositorService'''),
    ("const pinned = Config.options?.apps?.pinned ?? []", "const pinned = IrisDockPins.pins"),
    ('''Config.setNestedValue(["apps", "pinned"], next)''', '''IrisDockPins.setPins(next)
        return !exists'''),
    ("const pinnedApps = Config.options?.apps?.pinned ?? []", "const pinnedApps = IrisDockPins.pins"),
], root=payload)
patch("dock/IrisDockOrder.qml", [
    ("(Config.options?.apps?.pinned ?? []).some", "IrisDockPins.pins.some"),
    ("Array.from(Config.options?.apps?.pinned ?? [])", "IrisDockPins.pins"),
    ('''Config.setNestedValue(["apps", "pinned"], rest)''', "IrisDockPins.setPins(rest)"),
])
patch("settings/IrisDockPinned.qml", [
    ("(Config.options?.apps?.pinned ?? []).map(String)", "IrisDockPins.pins.map(String)"),
    ('Config.setNestedValue("apps.pinned", next)', "IrisDockPins.setPins(next)"),
    ('Config.setNestedValue("apps.pinned", rest)', "IrisDockPins.setPins(rest)"),
    ('property string keyed: ""', '''property string keyed: ""
    onPinnedChanged: if (keyed.length) root.refocus(keyed)'''),
])
patch("orbit/IrisOrbit.qml", [
    ("    onVisibleChanged: if (!visible) root.query = \"\"\n",
     '''    Connections {
        target: IrisState
        function onOrbitQueryChanged(): void {
            if (!root.wanted || !IrisState.orbitQuery.length) return;
            root.query = IrisState.orbitQuery;
            IrisState.orbitQuery = "";
            root.focusMatch(root.bestMatch());
            root.focusInput();
        }
    }

    onVisibleChanged: if (!visible) root.query = ""
'''),
], port_import=False)
patch("IrisConfigSchema.qml", [
    ('''    property JsonObject orbit: JsonObject {
        property bool enable: false''', '''    property JsonObject orbit: JsonObject {
        property bool enable: true
        property string previewMode: "balanced"'''),
], port_import=False)
defaults_file = payload / "defaults/config.json"
defaults = json.loads(defaults_file.read_text())
defaults["iris"]["orbit"].update(enable=True, previewMode="balanced")
defaults_file.write_text(json.dumps(defaults, ensure_ascii=False, indent=4) + "\n")

orbit_options = family / "settings/IrisOptions.qml"
orbit_text = orbit_options.read_text()
hidden_on_desktop = {"previewAge", "peek", "showRecent", "recentCount", "showActions", "thumbSize", "scroll", "keys"}
orbit_rows = []
for row in orbit_text.splitlines(keepends=True):
    if 'section: "orbit"' in row:
        path = re.search(r'path: "iris\.orbit\.(\w+)"', row)
        if path and path[1] == "enable":
            row = row.replace("fallback: false", "fallback: true")
        if path and path[1] in hidden_on_desktop and "showIf:" not in row:
            row = row.replace('section: "orbit",', 'section: "orbit", showIf: () => !IrisWm.desktopOrbit,')
        if path and path[1] == "previews":
            orbit_rows.append(row)
            row = '''        { section: "orbit", group: "Orbit", label: "Preview mode",
            description: "Inactive workspaces use stills. All captures stop when Orbit closes.",
            path: "iris.orbit.previewMode", kind: "choice", fallback: "balanced",
            showIf: () => IrisWm.desktopOrbit, visibleWhen: "iris.orbit.previews",
            choices: [{label:"Static",value:"static",glyph:"image"},
                {label:"Balanced (10–15 FPS)",value:"balanced",glyph:"slow_motion_video"},
                {label:"Live (up to 30 FPS)",value:"live",glyph:"motion_photos_on"}] },
'''
    orbit_rows.append(row)
orbit_options.write_text("".join(orbit_rows).replace("import qs.services\n", "import qs.services\nimport qs.ryokuPort\n", 1))
patch("services/Battery.qml", [
    ('Config.options?.battery?.chargeLimit?.enable ?? false', 'false'),
    ('Config.options?.battery?.low ?? 20', 'IrisShellSettings.batteryAlerts.warningPercent ?? 25'),
    ('Config.options?.battery?.critical ?? 10', 'IrisShellSettings.batteryAlerts.criticalPercent ?? 10'),
    ('if (!root.isLowAndNotCharging || root.isCriticalAndNotCharging) return',
     'if (!root.isLowAndNotCharging || root.isCriticalAndNotCharging || IrisShellSettings.batteryAlerts.enabled === false || IrisShellSettings.batteryAlerts.warningEnabled === false) return'),
    ('if (!root.isCriticalAndNotCharging) return',
     'if (!root.isCriticalAndNotCharging || IrisShellSettings.batteryAlerts.enabled === false || IrisShellSettings.batteryAlerts.criticalEnabled === false) return'),
], root=payload)
patch("modules/shared/background/Background.qml", [
    ("HyprlandData.windowList.filter(win => win.monitor == monitor?.id && win.workspace.id >= 0)",
     "(HyprlandData.windowList ?? []).filter(win => win.monitor == monitor?.id && (win.workspace?.id ?? -1) >= 0)"),
], root=payload, port_import=False)
patch("services/DesktopWidgetLayout.qml", [
    ("import qs.modules.common\n", "import qs.modules.common\nimport Ryoku.Ui.Singletons as RyokuUi\n"),
    ("        const rawConfigured = Config.options?.background?.widgets?.screenList ?? []",
     "        if (!RyokuUi.Tokens.widgetsEnabledFor(name)) return false\n        const rawConfigured = Config.options?.background?.widgets?.screenList ?? []"),
], root=payload, port_import=False)
patch("style/IrisStyle.qml", [
    ("import qs.modules.common\n", "import qs.modules.common\nimport Ryoku.Ui.Singletons as RyokuUi\n"),
    ("readonly property real settingsDensity: root.density",
     "readonly property real settingsDensity: root.density * RyokuUi.Tokens.uiScaleFor(IrisWm.currentOutput)"),
    ('''            .concat(["Medium", "Bold", "ExtraBold"].map(weight => root.ownFace(`archivo/ArchivoSemiExpanded-${weight}`)))''',
     '''            .concat(["Medium", "Bold", "ExtraBold"].map(weight => root.ownFace(`archivo/ArchivoSemiExpanded-${weight}`)))
            .concat(["RobotoFlex", "Gabarito", "Oxanium"].map(face => Quickshell.shellPath(`ryokuPort/fonts/${face}.ttf`)))'''),
])
patch("style/IrisWashi.qml", [
    ('    readonly property string cachePath: `${Directories.stateUserPath}/generated/iris-washi.json`',
     '''    readonly property string cacheDir: `${Directories.genericCachePath}/ryoku/style-x`
    readonly property string cachePath: `${root.cacheDir}/iris-washi.json`'''),
    ('''            primary: root.appsWearPalette ? String(root.wallpaperSeeds?.primary ?? "") : root.hex(Appearance.colors.colPrimary),
            secondary: root.appsWearPalette ? String(root.wallpaperSeeds?.secondary ?? "") : root.hex(Appearance.colors.colSecondary),
            tertiary: root.appsWearPalette ? String(root.wallpaperSeeds?.tertiary ?? "") : root.hex(Appearance.colors.colTertiary),
            background: root.appsWearPalette ? String(root.wallpaperSeeds?.background ?? root.hex(Appearance.m3colors.m3background))
                : root.hex(Appearance.m3colors.m3background)''',
     '''            primary: root.hex(Appearance.colors.colPrimary),
            secondary: root.hex(Appearance.colors.colSecondary),
            tertiary: root.hex(Appearance.colors.colTertiary),
            background: root.hex(Appearance.m3colors.m3background)'''),
    ('''    // While the apps wear this palette, the Material colours are its own output: the wallpaper's seeds come from the
    // generator's record of them (iris-seeds.json), or "theme" would read back the accent it handed over.
    readonly property bool appsWearPalette: !root.followsTheme && String(ThemeService.currentTheme ?? "auto") === "auto"
        && Boolean(root.appearance?.materialForApps ?? true)
    readonly property var wallpaperSeeds: {
        try { return JSON.parse(root.seedsFile.text()) } catch (e) { return null }
    }
    readonly property FileView seedsFile: FileView {
        path: `${Directories.stateUserPath}/generated/iris-seeds.json`
        watchChanges: true
        printErrors: false
        onFileChanged: this.reload()
    }

''', ""),
    ('''        solver.command = [Quickshell.shellPath("scripts/lib/accel-run"), "washi", "--request", root.requestJson, "--out", root.cachePath]''',
     '''        solver.command = ["sh", "-c", 'umask 077; { [ -d "$1" ] || mkdir -p -- "$1"; } && exec "$2" washi --request "$3" --out "$4"',
            "sh", root.cacheDir, Quickshell.shellPath("ryokuPort/bin/inir-accel"), root.requestJson, root.cachePath]'''),
], port_import=False)
patch("settings/IrisThemes.qml", [
    ('''    readonly property var excludedPaths: ["iris.bar.position", "iris.dock.launcher", "iris.appearance.surfaces.cards.header",''',
     '''    readonly property var excludedPaths: ["iris.bar.position", "iris.bar.openingPage", "iris.controlCenter.opens",
        "iris.dock.launcher", "iris.appearance.surfaces.cards.header",'''),
    ('''        { path: "iris.appearance.preset", fallback: "iris" },''',
     '''        { path: "iris.appearance.preset", fallback: "iris" },
        { path: "iris.appearance.theme.rim", fallback: true },
        { path: "iris.appearance.theme.edges", fallback: "light" },'''),
], port_import=False)
patch("ShellIrisPanelsImpl.qml", [
    ("    IrisAppsSync {}", """    IrisAppsSync {}
    IrisAppAppearance { active: Config.ready && IrisGate.official }"""),
    ("import Quickshell\n", "import Quickshell\nimport Ryoku.Ui.Singletons as RyokuUi\n"),
    ("import qs.modules.iris.polkit\n", ""),
    ('''        extraCondition: !(GlobalStates.barOpen
            && (Config.options?.enabledPanels ?? []).includes("irisBar"))
        source: Plugins.baseUrl("modules/shared/recordingOsd/RecordingOsd.qml")''',
     '''        extraCondition: (Config.options?.screenRecord?.recordingOsd?.alwaysShow ?? false)
            || Config.options?.iris?.bar?.activities?.record === false
            || IrisFrame.islandAutoHide
            || IrisWm.hasFullscreenOnOutput(IrisWm.currentOutput)
            || !RyokuUi.Tokens.barEnabledFor(IrisWm.currentOutput)
            || !(GlobalStates.barOpen && (Config.options?.enabledPanels ?? []).includes("irisBar"))
        source: Plugins.baseUrl("modules/shared/recordingOsd/RecordingOsd.qml")'''),
    ('''    DeferredPanelLoader {
        identifier: "irisLock"
        extraCondition: Config.options?.iris?.modules?.lock ?? true
        component: Lock {}
    }

''', ""),
    ('''    DeferredPanelLoader {
        identifier: "irisPolkit"
        extraCondition: Config.options?.iris?.modules?.polkit ?? true
        component: IrisPolkit {}
    }''', ""),
], port_import=True)
patch("services/Idle.qml", [
    ("if (!inhibit) _startSwayidleDelayed.start()", 'if (!inhibit && Quickshell.env("RYOKU_SHIMA_MANAGED") !== "1") _startSwayidleDelayed.start()'),
], root=payload, port_import=False)
patch("shell.qml", [
    ("    property var _powerProfilePersistence: PowerProfilePersistence\n", ""),
    ("    property var _fontSyncService\n", ""),
    ("    property var _shellUpdatesService\n", ""),
    ("    property var _autostartService\n", ""),
    ("        root._shellUpdatesService = ShellUpdates\n", ""),
    ("        root._autostartService = Autostart\n", ""),
    ("        root._fontSyncService = FontSyncService\n", ""),
    ("        FirstRunExperience.load();\n", ""),
    ("        ConflictKiller.load();\n", ""),
], root=payload, port_import=False)
patch("services/qmldir", [
    ("singleton ShellUpdates 1.0 ShellUpdates.qml\n", ""),
    ("singleton Updates 1.0 Updates.qml\n", ""),
], root=payload, port_import=False)
for obsolete in ("services/ShellUpdates.qml", "services/Updates.qml",
                 "modules/shared/shellUpdate/qmldir", "modules/shared/shellUpdate/ShellUpdateOverlay.qml"):
    (payload / obsolete).unlink()
patch("modules/shared/mascot/MascotCompanion.qml", [
    ('''        if (Updates.available && Updates.count >= 25)
            out.push({ key: "updates-waiting", pose: "package-lifter", edge: "right", arg: Updates.count })
''', ""),
    ("target: ShellUpdates", "target: IrisCodeZeroUpdates"),
    ("function onHasUpdateChanged()", "function onAvailableChanged()"),
    ("if (ShellUpdates.hasUpdate)", "if (IrisCodeZeroUpdates.available)"),
], root=payload)
patch("modules/common/ConfigOptions.qml", [
    ('''        property JsonObject recordingOsd: JsonObject {
            property bool autoHide: false''', '''        property JsonObject recordingOsd: JsonObject {
            property bool alwaysShow: false
            property bool autoHide: false'''),
    ("    property JsonObject updates: JsonObject {", '''    property JsonObject codeZeroUpdates: JsonObject {
        property string interval: "hourly"
        property bool notify: true
    }
    property JsonObject updates: JsonObject {'''),
], root=payload, port_import=False)
# The base-runtime migrations target a newer family schema than the pinned
# iRiS controls and renderer still use.
patch("modules/common/functions/ConfigMigrations.js", [
    ('''    // Intensity moves every colour, not the widgets' alone, so it lives with the accent.
    ["iris.widgets.vibrance", "iris.appearance.intensity"],
''', ""),
    ('''// Widget colour said more than it did: the solve took 78 % of Dark's and Ink's value and 68 % of Light's. The key
// now holds what the widgets wear (widgetColour), so the person's widgets keep the colour they had.
function _honestWidgets(obj) {
    let changed = false;
    for (const [mode, scale] of [["dark", 0.78], ["ink", 0.78], ["light", 0.68]]) {
        const tune = _get(obj, "iris.appearance.tune." + mode);
        if (!_isObject(tune) || tune.widgets === undefined) continue;
        const value = Number(tune.widgets);
        if (tune.widgetColour === undefined && Number.isFinite(value))
            tune.widgetColour = Math.max(40, Math.min(160, Math.round(value * scale / 5) * 5));
        delete tune.widgets;
        changed = true;
    }
    return changed;
}

''', ""),
    ("    changed = _honestWidgets(obj) || changed;\n", ""),
], root=payload, port_import=False)
patch("modules/common/Directories.qml", [
    ('property string shellConfig: `${Directories.configPath}/illogical-impulse`',
     'property string shellConfig: Quickshell.env("RYOKU_STYLE_X_CONFIG_DIR") || `${Directories.configPath}/illogical-impulse`'),
    ('property string generatedMaterialThemePath: `${Directories.stateUserPath}/generated/colors.json`',
     'property string generatedMaterialThemePath: `${Directories.genericCachePath}/ryoku/colors.json`'),
], root=payload, port_import=False)
patch("services/ThemeService.qml", [
    ('readonly property bool defaultApplyExternal: !isStandaloneSettingsWindow',
     'readonly property bool defaultApplyExternal: false'),
    ('function applyCurrentTheme(applyExternal = defaultApplyExternal): void {',
     'function applyCurrentTheme(): void {\n        const applyExternal = false;'),
    ('''            // Force full regeneration from wallpaper (includes terminals, GTK, etc)
            const themingPath = Wallpapers.currentThemingWallpaperPath()
            const paletteType = Config.options?.appearance?.palette?.type ?? "auto"
            const command = [Directories.wallpaperSwitchScriptPath, "--noswitch"]
            if (paletteType !== "auto")
                command.push("--type", paletteType)
            if (themingPath && themingPath.length > 0)
                command.push("--image", themingPath)
            Quickshell.execDetached(command);''', "            MaterialThemeLoader.reapplyTheme();"),
], root=payload, port_import=False)
patch("services/MaterialThemeLoader.qml", [
    ('readonly property bool defaultApplyExternal: (Quickshell.env("INIR_STANDALONE_WINDOW") ?? "") !== "1"',
     'readonly property bool defaultApplyExternal: false'),
    ("Appearance.m3colors.m3background.hslLightness < 0.5", "Qt.color(json.background).hslLightness < 0.5"),
    ("        path: Qt.resolvedUrl(root.filePath)\n", "        path: Qt.resolvedUrl(root.filePath)\n        printErrors: false\n"),
], root=payload, port_import=False)
patch("modules/common/functions/Session.qml", [
    ("import qs.services\n", "import qs.services\nimport qs.ryokuPort\n"),
    ('''Quickshell.execDetached([Quickshell.shellPath("scripts/inir"), "lock", "activate"]);''',
     '''RyokuSessionActions.run("lock");'''),
    ('''if (Config.options?.idle?.lockBeforeSleep !== false) {
            lock()
            _suspendTimer.restart()
        } else {
            powerAction(["suspend"])
        }''', '''RyokuSessionActions.run("suspend");'''),
    ('''if (CompositorService.isNiri) {
            NiriService.quit();
            return;
        }

        closeAllWindows();
        Quickshell.execDetached(["pkill", "-i", "Hyprland"]);''',
     '''RyokuSessionActions.run("logout");'''),
    ('''closeAllWindows();
        powerAction(["poweroff"])''', '''RyokuSessionActions.run("shutdown");'''),
    ('''closeAllWindows();
        powerAction(["reboot"])''', '''RyokuSessionActions.run("reboot");'''),
    ('''        closeAllWindows();
        powerAction(["reboot", "--firmware-setup"])''',
     '''        throw new Error("Style-X: firmware reboot is not supported by the session daemon");'''),
    ('''        lock();
        _hibernateMonitorsOffTimer.restart()
        _hibernateTimer.restart()''',
     '''        throw new Error("Style-X: hibernation is not supported by the session guard");'''),
    ('''readonly property bool canHibernate: _hibernateCapability === "yes"''',
     '''readonly property bool canHibernate: false'''),
    ('''readonly property bool showHibernateAction: !hibernateCapabilityKnown || canHibernate''',
     '''readonly property bool showHibernateAction: false'''),
], root=payload, port_import=False)
patch("background/IrisBackground.qml", [
    ('''        // Fit and center leave bars:''', '''        IrisDesktopWallpaper { anchors.fill: parent; screen: panel.modelData }

        // Fit and center leave bars:'''),
    ("property bool externalWallpaper: AwwwBackend.supportsVisibleMainWallpaper(\n            panel.configuredPath, panel.fillMode, false, false)\n            && !Wallpapers.internalPreviewActive && !Wallpapers.glyphs",
     "property bool externalWallpaper: true"),
    ("visible: panel.gif && status", "visible: !panel.externalWallpaper && panel.gif && status"),
    ('source: panel.gif ? "file://"', 'source: !panel.externalWallpaper && panel.gif ? "file://"'),
    ("visible: panel.video\n                source: panel.video ?", "visible: !panel.externalWallpaper && panel.video\n                source: visible ?"),
])
patch("modules/shared/background/Background.qml", [
    ('''                id: wallpaperContainer
''', '''                id: wallpaperContainer
                visible: false
'''),
    ('''            // Wallpaper container - used as reference for blur and widgets''', '''            IrisDesktopWallpaper {
                id: nativeDesktopWallpaper
                anchors.fill: parent
                screen: bgRoot.screen
                onWallpaperPathChanged: bgRoot.wallpaperLayerRevision++
                onGradeUpdated: bgRoot.wallpaperLayerRevision++
            }

            // Wallpaper container - used as reference for blur and widgets'''),
    ('''        readonly property Item wallpaperLayer: glyphsLoader.item
            ?? (bgRoot.externalMainWallpaperActive ? null : textureLoader.item ?? wallpaperContainer)''',
     '''        readonly property Item wallpaperLayer: glyphsLoader.item ?? nativeDesktopWallpaper'''),
    ('''            // The family's texture over the wallpaper (its parts `wallpaper.leak`, `wallpaper.afterglow`).
            FamilyPart {
                id: textureLoader
                z: 0.5
                anchors.fill: wallpaperContainer
                when: bgRoot.irisTextureActive && bgRoot._familyOwnsScreen
                readonly property bool leak: bgRoot.irisTexture === "leak"
                part: leak ? "wallpaper.leak" : "wallpaper.afterglow"
                // The light alone never shows the picture: a video under it needs no redraw.
                props: leak ? ({ source: wallpaperContainer, picture: bgRoot.wallpaperPathRaw,
                        live: (bgRoot.wallpaperIsVideo || bgRoot.wallpaperIsGif) && Config.options?.iris?.appearance?.leak?.backdrop !== "light" })
                    : ({ source: wallpaperContainer, live: bgRoot.wallpaperIsVideo || bgRoot.wallpaperIsGif })
                Connections {
                    target: textureLoader.item
                    ignoreUnknownSignals: true
                    function onShown(): void { bgRoot.wallpaperLayerRevision++ }
                }
            }

''', ""),
    ("(textureLoader.item ?? wallpaperContainer)", "nativeDesktopWallpaper"),
    ("bgRoot.wallpaperIsVideo && videoWallpaper.shouldPlay && textureLoader.item === null", "nativeDesktopWallpaper.moving"),
    ('''source: glyphsLoader.item ?? textureLoader.item ?? (bgRoot.wallpaperIsVideo ? videoWallpaper
                            : bgRoot.wallpaperIsGif ? gifWallpaper : wallpaper)''',
     '''source: bgRoot.wallpaperLayer'''),
    ("screenName: bgRoot.screenName, wallpaperPath: bgRoot.wallpaperPath",
     "screenName: bgRoot.screenName, wallpaperPath: nativeDesktopWallpaper.wallpaperPath"),
], root=payload)
patch("services/AwwwBackend.qml", [
    ('''readonly property bool enabled: (Config.options?.background?.backend?.provider ?? "awww") === provider''',
     '''readonly property bool enabled: false'''),
], root=payload, port_import=False)
patch("background/IrisDesktopActions.qml", [
    ('run: screen => root.inir(["restart"])',
     'run: screen => Quickshell.execDetached(["ryoku-shell", "reload"])'),
    ('run: screen => root.inir(["region", "screenshot"])',
     'run: screen => Quickshell.execDetached(["ryoku-shell", "screenshot"])'),
    ('Wallpapers.nextWallpaper(Appearance.m3colors.darkmode, screen)', 'IrisWallpaper.request("next", "", screen)'),
    ('Wallpapers.nextWallpaper(Appearance.m3colors.darkmode, screenName)', 'IrisWallpaper.request("next", "", screenName)'),
    ('''GlobalStates.wallpaperSelectorTargetMonitor = screenName
                    GlobalActions.runLauncher(["wallpaperSelector", "toggle"])''',
     '''IrisWallpaper.request("ui", "", screenName)'''),
])
patch("GlobalStates.qml", [
    ("    onWallpaperSelectorOpenChanged: {\n", '''    onWallpaperSelectorOpenChanged: {
        if (wallpaperSelectorOpen) {
            IrisWallpaper.request("ui", "", wallpaperSelectorTargetMonitor || IrisWm.currentOutput);
            wallpaperSelectorOpen = false;
            return;
        }
'''),
    ("    onWallpaperLauncherOpenChanged: {\n", '''    onWallpaperLauncherOpenChanged: {
        if (wallpaperLauncherOpen) {
            IrisWallpaper.request("ui", "", wallpaperSelectorTargetMonitor || IrisWm.currentOutput);
            wallpaperLauncherOpen = false;
            return;
        }
'''),
    ("    onCoverflowSelectorOpenChanged: {\n", '''    onCoverflowSelectorOpenChanged: {
        if (coverflowSelectorOpen) {
            IrisWallpaper.request("ui", "", wallpaperSelectorTargetMonitor || IrisWm.currentOutput);
            coverflowSelectorOpen = false;
            return;
        }
'''),
], root=payload)
patch("services/Wallpapers.qml", [
    ('''readonly property bool autoWallpaperEnabled: Config.options?.background?.autoWallpaper?.enable ?? false''',
     '''readonly property bool autoWallpaperEnabled: false'''),
    ("return root.currentThemingWallpaperPath()", "return root.desktopWallpaperPath()"),
    ('''readonly property bool desktopShowsBackdrop: !root.activeOwnBackground && root.useBackdropWallpaper''',
     '''readonly property bool desktopShowsBackdrop: false'''),
    ('''        if (root.desktopShowsBackdrop)
            return currentWallpaperPathForTarget("backdrop", monitorName)
        const own = root.activeOwnBackground
        const outputOwn = WallpaperListener.multiMonitorEnabled && monitorName
            ? (WallpaperListener.effectivePerMonitor[monitorName]?.path ?? "") : ""
        if (own && !(own.useMainWallpaper ?? true) && !outputOwn)
            return own.wallpaperPath || currentMainWallpaperPath(monitorName)
        return currentMainWallpaperPath(monitorName)''',
     '''        return IrisWallpaper.currentPath(monitorName)'''),
    ('''function currentMainWallpaperPath(monitorName = ""): string {
        const targetMonitor = monitorName || (WallpaperListener.multiMonitorEnabled ? WallpaperListener.getFocusedMonitor() : "")
        if (WallpaperListener.multiMonitorEnabled && targetMonitor) {
            const data = WallpaperListener.effectivePerMonitor[targetMonitor] ?? null
            if (data && data.path)
                return data.path
        }
        return Config.options?.background?.wallpaperPath ?? ""''',
     '''function currentMainWallpaperPath(monitorName = ""): string {
        return IrisWallpaper.currentPath(monitorName)'''),
    ('''const perMonitor = (Config.options?.background?.multiMonitor?.enable ?? false) ? monitorName : ""
        selectProc.select(filePath, darkMode, perMonitor, target)''',
     '''const path = FileUtils.trimFileProtocol(filePath);
        if (path.length) IrisWallpaper.request("set", path, monitorName);'''),
], root=payload)
options = family / "settings/IrisOptions.qml"
rows = options.read_text().splitlines(keepends=True)
# Remove the old writers, including the multiline transition choices table.
start = next(i for i, line in enumerate(rows) if 'group: "Wallpaper shuffle"' in line)
end = next(i for i, line in enumerate(rows) if 'path: "iris.wallpaper.liveQuality"' in line) + 1
rows[start:end] = [
    '        { section: "wallpaper", group: "Library", label: "Manage wallpapers", kind: "action", button: "Open", run: () => { GlobalStates.settingsOverlayOpen = false; IrisWallpaper.request("ui", "", IrisWm.currentOutput) } },\n',
]
options.write_text("".join(line for line in rows if 'target: "places", group: "Wallpaper gallery"' not in line))
patch("settings/IrisOptions.qml", [], port_import=True)

# Prism is Style-X's settings surface. The original family components and
# options are adapted from snowarch/inir-hub at hub_revision (GPL-3.0-only).
patch("ShellIrisPanelsImpl.qml", [
    ('''    // Prism, iRiS's Settings since 11-06: every area of iRiS Settings is a page of it.
    readonly property bool prismOn: (Config.options?.iris?.appearance?.settingsPanel ?? "prism") === "prism"
''', ""),
    ("extraCondition: root.prismOn && !root.settingsWindowed", "extraCondition: !root.settingsWindowed"),
    ("extraCondition: root.prismOn && root.settingsWindowed", "extraCondition: root.settingsWindowed"),
    ('''    OnDemandPanelLoader {
        identifier: "irisSettings"
        requireEnabledPanel: false
        open: GlobalStates.settingsOverlayOpen
        // Only the host in use is kept: switching hosts builds the other once.
        extraCondition: !root.prismOn && !root.settingsWindowed
        keep: true
        keepMs: root.settingsKeepMs
        closeGraceMs: 0
        component: IrisSettingsOverlay {}
    }

''', ""),
    ('''    OnDemandPanelLoader {
        identifier: "irisSettingsWindow"
        requireEnabledPanel: false
        open: GlobalStates.settingsOverlayOpen
        extraCondition: !root.prismOn && root.settingsWindowed
        keep: true
        keepMs: root.settingsKeepMs
        closeGraceMs: 0
        component: IrisSettingsWindow {}
    }
''', ""),
])
patch("prism/PrismRequests.qml", [
    ("if (group.length > 0) PrismState.pickGroup(wanted, group)",
     "if (group.length > 0) PrismState.pickGroup(wanted, PrismModel.groupAlias(wanted, group))"),
], port_import=False)
patch("prism/model/PrismModel.qml", [
    ('import qs.services\n', 'import qs.services\nimport "../../../../ryokuPort/PrismOrganization.js" as Organization\n'),
    ('''    // The sidebar's captions, in order; a page's group comes from its area's cluster in IrisOptions.
    // The compositor in use has one group under its own name (his 11-10: "todo bajo una sola categoría del compositor
    // en uso"): screens, layout, windows, glass, movement and input, each a page; nothing of it lives anywhere else.
    readonly property string compositorGroup: CompositorConfig.compositorName.length > 0 ? CompositorConfig.compositorName : "Compositor"
    readonly property var groups: ["Shell", "Desktop", root.compositorGroup, "Tools", "System", "iNiR"]
    readonly property var clusterGroups: ({ "-1": "Shell", "0": "Shell", "1": "Desktop", "2": "Tools", "3": "System", "4": "iNiR", "5": root.compositorGroup })
''', '''    readonly property var groups: Organization.categories.map(category => category.title)
    function groupAlias(page: string, group: string): string { return Organization.groupAlias(page, group) }
'''),
    ('''            const cluster = Number(dress.cluster ?? base?.cluster ?? 4)
            out.push({
                pageId: id,
                name: String(dress.name ?? base?.title ?? id),
                group: root.clusterGroups[String(cluster)] ?? "iNiR",
                glyph: String(dress.glyph ?? base?.icon ?? "circle"),
                tint: String(dress.tint ?? "grey"),
                lead: Array.from(dress.lead ?? []),
                view: dress.view ? Qt.resolvedUrl("../../settings/" + dress.view) : "",
                subtitle: String(dress.subtitle ?? base?.subtitle ?? ""),
                order: Number(dress.order ?? 0),
                cluster: cluster,''', '''            const meta = Organization.pageMeta(id) ?? {}
            out.push({
                pageId: id,
                name: String(meta.name ?? dress.name ?? base?.title ?? id),
                group: meta.group ?? root.groups[root.groups.length - 1],
                glyph: String(meta.glyph ?? dress.glyph ?? base?.icon ?? "circle"),
                tint: String(meta.tint ?? dress.tint ?? "grey"),
                lead: Array.from(meta.lead ?? dress.lead ?? []),
                view: dress.view ? Qt.resolvedUrl("../../settings/" + dress.view) : "",
                subtitle: String(meta.subtitle ?? dress.subtitle ?? base?.subtitle ?? ""),
                keywords: Array.from(meta.keywords ?? []),
                order: meta.order ?? Number.MAX_SAFE_INTEGER,'''),
    ('''        // The compositor's pages stand together after the desktop's, in their own order, wherever their areas sit.
        const own = out.filter(page => page.cluster === 5).sort((a, b) => a.order - b.order)
        const rest = out.filter(page => page.cluster !== 5)
        const at = rest.reduce((last, page, i) => page.cluster <= 1 ? i : last, -1) + 1
        return rest.slice(0, at).concat(own, rest.slice(at))''',
     '        return out.sort((a, b) => root.groups.indexOf(a.group) - root.groups.indexOf(b.group) || a.order - b.order)'),
    ('section: String(spec.group ?? ""),', 'section: Organization.rowGroup(String(spec.section ?? ""), String(spec.group ?? ""), path),'),
    ('        for (const row of root.rowsOf(id)) {', '        for (const row of root.rowsOf(id)) {\n            if (row.spec?.footerOwned) continue'),
    ('''        return out
    }
    // A page's groups with every row''', '''        for (const group of out) Organization.orderRows(id, group.rows)
        return out.sort((a, b) => Organization.groupOrder(id, a.title) - Organization.groupOrder(id, b.title))
    }
    // A page's groups with every row'''),
    ('if (row.page !== id || !(row.virtual || IrisOptions.fits(row.spec))) continue',
     'if (row.page !== id || row.spec?.footerOwned || !(row.virtual || IrisOptions.fits(row.spec))) continue'),
    ('''        return out
    }
    // A long page is read''', '''        return out.sort((a, b) => Organization.groupOrder(id, a.title) - Organization.groupOrder(id, b.title))
    }
    // A long page is read'''),
    ('            pageNames[page.pageId] = both(String(page.name ?? ""))',
     '            pageNames[page.pageId] = [page.name, ...page.keywords].map(both).join(" ")'),
    ('title: both(row.section), rows: []', 'title: [row.section, ...Organization.legacyGroups(row.page, row.section)].map(both).join(" "), rows: []'),
    ('                group: both(String(row.section ?? "")),',
     '                group: both(row.section) + " " + both(String(row.spec?.group ?? "")),'),
    ('lead: ["panelFamily", "time.format"]', 'lead: ["panelFamily", "ryoku.general.clock_format_24_h"]'),
    ('lead: ["screenRecord.audioMode", "regionSelector.annotation.useSatty"]',
     'lead: ["ryoku.record.audioMode", "regionSelector.annotation.useSatty"]'),
    ('lead: ["light.night.colorTemperature"]', 'lead: ["ryoku.display.night.temperature"]'),
    ('view: "IrisShortcutsPage.qml", ', ""),
    ('{ id: "movement", groups: ["Movement"] }',
     '{ id: "movement", groups: ["Movement", "Animation curves", "Animation overrides"] },\n            { id: "appoverrides", groups: ["App overrides"] }'),
    ('groups: ["Mouse", "Trackpad", "Pointer", "Hot corners"]', 'groups: ["Mouse", "Trackpad", "Pointer", "Hot corners", "Touch gestures"]'),
    ("        for (const section of IrisOptions.sections) {",
     "        for (const section of IrisOptions.sections.concat([IrisUpdateSettings.page, IrisDesktopLists.page, IrisPowerSettings.page, IrisNetworkSettings.page, IrisPrivacySettings.page, IrisDictationSettings.page, IrisDictationSettings.audioPage, IrisDictationSettings.servicePage, IrisProfileSettings.page, IrisImportSettings.page, IrisFastfetchSettings.page, IrisRashinSettings.page, IrisStoreSettings.page, IrisStoreSettings.stylePage, IrisQuickAppsSettings.page, IrisAppMenuSettings.page])) {\n            if (section.available === false) continue"),
    ("        let designPlaced = false\n", ""),
    ('''        for (const spec of IrisOptions.settings) {''', '''        const own = IrisOptions.settings.filter(spec => !root.designRowOf(spec)
            && !["language.ui", "time.format"].includes(spec.path)
            && !String(spec.path ?? "").startsWith("light.night.")
            && !["battery.low", "battery.critical", "battery.chargeLimit.enable", "battery.chargeLimit.threshold"].includes(spec.path)
            && !String(spec.path ?? "").startsWith("idle.")
            && !(spec.section === "desktop" && ["Live wallpapers", "Behind windows", "Scaling", "Parallax", "Glyph art"].includes(spec.group))
            && !(spec.section === "sources" && ["Updates", "New iNiR"].includes(spec.group))
            && spec.id !== "nightLight"
            && !(spec.section === "capture" && spec.group === "Recording")
            && !(spec.section === "display" && (spec.comp || ["Screen", "Colour", "Workspaces"].includes(spec.group)))
            && !IrisDesktopSettings.replaces(spec))
        for (const spec of own.concat(IrisShellSettings.rows, IrisDisplaySettings.rows, IrisDesktopSettings.rows,
                                      IrisDesktopLists.rows, IrisShortcutSettings.rows, IrisQuickAppsSettings.rows, IrisUpdateSettings.rows,
                                      IrisAppMenuSettings.rows,
                                      IrisLockSettings.rows, IrisWallpaperSettings.rows, IrisPowerSettings.rows,
                                      IrisAnimationSettings.rows, IrisRecordingSettings.rows, IrisNetworkSettings.rows,
                                      IrisPrivacySettings.rows,
                                      IrisDictationSettings.rows, IrisProfileSettings.rows, IrisFastfetchSettings.rows,
                                      IrisRashinSettings.rows, IrisImportSettings.rows, IrisStoreSettings.rows)) {'''),
    ('''            if (root.designRowOf(spec)) {
                if (!designPlaced) { out.push(root.designRow); designPlaced = true }
                continue
            }
''', ""),
    ('''        if (id !== "display") return []
        const _ = CompositorConfig.revision
        const screen = CompositorConfig.output
        const size = CompositorConfig.resolutionLabel(screen)
        if (!screen || size.length === 0) return []
        const rate = CompositorConfig.rateLabel(screen.current_rate_string)
        const out = [{ fact: true, say: size, label: [CompositorConfig.screenName(screen), rate].filter(part => part.length > 0).join(" · ") }]
        // What this very screen can do beyond the plain picture: its rows are on the page only because it can.
        const can = [screen.hdr_supported === true ? "HDR" : "", screen.vrr_supported === true ? "VRR" : ""].filter(part => part.length > 0)
        if (can.length > 0) out.push({ fact: true, say: can.join(" · "), label: Translation.tr("This screen can") })
        return out''', '''        if (id !== "display") return []
        return IrisDisplaySettings.liveOutputs.filter(screen => !screen.disabled).slice(0, 2)
            .map(screen => ({ fact: true, say: screen.mode || `${screen.width}×${screen.height}`, label: screen.name }))'''),
    ('''        if (row.kind === "action") { row.spec.run?.(); return }
        IrisOptions.commit''', '''        if (row.kind === "action") { row.spec.run?.(); return }
        if (row.spec.set) { row.spec.set(root.stored(row, value)); return }
        IrisOptions.commit'''),
    ("!row.spec.path || row.spec.comp", "!row.spec.path || row.spec.set || row.spec.comp"),
    ("&& IrisOptions.changed(row.spec)", "&& !row.spec.set && IrisOptions.changed(row.spec)"),
    ("&& IrisOptions.modified(row.spec)", "&& !row.spec.set && IrisOptions.modified(row.spec)"),
    ('''    function say(row: var, value: var): string {
''', '''    function say(row: var, value: var): string {
        if (row.kind === "info") return String(value ?? "")
'''),
    ("row.page === id && !root.virtual(row)", "row.page === id && root.restorable(row)"),
    ("!row.virtual && IrisOptions.pinValue(row.spec)", "!row.virtual && !row.spec.set && IrisOptions.pinValue(row.spec)"),
    ('row.virtual ? "" : IrisOptions.pinValue(row.spec)', 'row.virtual || row.spec.set ? "" : IrisOptions.pinValue(row.spec)'),
    ("            if (!root.shown(hit.row)) continue",
     "            if (hit.row.spec?.searchable === false || !root.shown(hit.row)) continue"),
])
patch("prism/PrismPanel.qml", [
    ('    Component.onCompleted: PrismModel.watching = root.watching', '''    Component.onCompleted: {
        PrismModel.watching = root.watching
        if (PrismState.groupOf[PrismState.page]) groupLater.restart()
    }'''),
    ('    readonly property var shownSections: root.parts[root.partIndex] ?? []', '''    readonly property var shownSections: root.parts[root.partIndex] ?? []
    readonly property string shownGroupKey: root.shownSections.map(section => section.title).join("\\n")
    onShownGroupKeyChanged: {
        if (root.heldGroup && root.heldGroup === root.group) groupLater.restart()
    }'''),
    ('            groups: root.sections.length > 1 ? root.groups : []\n            currentGroup: root.currentGroup\n', ''),
    ('            onPickGroup: title => root.showGroup(title)\n', ''),
    ('({ title: section.title, changed: section.rows.some(row => PrismModel.changed(row)) })',
     '({ title: section.title })'),
    ('''        if (centre.contentY >= centre.contentHeight - centre.height - 2)''',
     '''        if (centre.contentHeight > centre.height && centre.contentY >= centre.contentHeight - centre.height - 2)'''),
    ('''        root.flashPath = row.path
        reachLater.restart()''', '''        if (row.spec?.footerOwned) {
            root.flashPath = ""
            Qt.callLater(monitorTransaction.focusAction, row.path)
            return
        }
        root.flashPath = row.path
        reachLater.restart()'''),
    ('''        Flickable {
            id: centre''', '''        PageTop {
            id: pageTop
            anchors.left: sidebar.right
            anchors.right: parent.right
            anchors.leftMargin: PrismTheme.dp(24)
            anchors.rightMargin: root.railWidth + PrismTheme.dp(24)
        }

        Flickable {
            id: centre'''),
    ('''            anchors.rightMargin: root.railWidth
            height: parent.height
            contentHeight: content.implicitHeight''', '''            anchors.rightMargin: root.railWidth
            anchors.top: pageTop.bottom
            anchors.bottom: transactions.top
            contentHeight: content.implicitHeight'''),
    ('''                PageTop { width: content.width }

                PrismHero {
                    visible: !PrismState.searching && !root.changesView && root.page.pageId !== "wallpaper"''',
     '''                Item { width: 1; height: PrismTheme.dp(12) }

                PrismHero {
                    visible: !PrismState.searching && !root.changesView && (root.page.pageId === "general" || root.page.pageId === "appearance")'''),
    ('Item { visible: !PrismState.searching && !root.changesView; width: 1; height: PrismTheme.dp(34) }',
     'Item { visible: !PrismState.searching && !root.changesView; width: 1; height: PrismTheme.dp(10) }'),
    ('''                        PrismSection {
                            width: parent.width
                            // The page's name stands once over the page: every group repeating it was noise (his 11-10).
                            eyebrow: ""
                            title: Translation.tr(sectionBox.modelData.title)
                            rows: sectionBox.modelData.rows
                            heads: sectionBox.index === 0
                            firstNumber: 1
                            flashPath: root.flashPath
                            note: root.paged ? String(root.sections.findIndex(section => section.title === sectionBox.modelData.title) + 1).padStart(2, "0") + " / " + String(root.sections.length).padStart(2, "0") : ""
                        }
                        Item { width: 1; height: PrismTheme.dp(36) }''', '''                        Rectangle {
                            width: parent.width
                            implicitHeight: sectionCard.implicitHeight + PrismTheme.dp(28)
                            radius: PrismTheme.dp(18)
                            color: PrismTheme.fill
                            border.width: 1
                            border.color: PrismTheme.line

                            PrismSection {
                                id: sectionCard
                                x: PrismTheme.dp(16)
                                y: PrismTheme.dp(14)
                                width: parent.width - PrismTheme.dp(32)
                                title: Translation.tr(sectionBox.modelData.title)
                                rows: sectionBox.modelData.rows
                                heads: false
                                flashPath: root.flashPath
                            }
                        }
                        Item { width: 1; height: PrismTheme.dp(16) }'''),
    ('''            height: parent.height
            PageTop {
                id: hostedTop
                x: PrismTheme.dp(32)
                width: parent.width - PrismTheme.dp(64)
            }
            Loader {
                anchors.top: hostedTop.bottom
                anchors.bottom: parent.bottom''',
     '''            anchors.top: pageTop.bottom
            anchors.bottom: transactions.top
            Loader {
                anchors.top: parent.top
                anchors.bottom: parent.bottom'''),
    ('            reach: PrismTheme.dp(36)', '            reach: PrismTheme.dp(16)'),
    ('''        Item { width: 1; height: PrismTheme.dp(18) }
        PrismHeading {''', '''        Item { width: 1; height: PrismTheme.dp(8) }
        PrismHeading {'''),
    ('''                : root.changesView ? Translation.tr("Changes") : Translation.tr(root.page.name)
        }
        Item { width: 1; height: PrismTheme.dp(18) }''', '''                : root.changesView ? Translation.tr("Changes") : Translation.tr(root.page.name)
            link: !PrismState.searching && !root.changesView
                && !["general", "appearance", "wallpaper"].includes(root.page.pageId)
                && PrismModel.restorableOf(root.page.pageId) > 0 ? Translation.tr("Restore defaults") : ""
            onLinkClicked: PrismModel.restore(root.page.pageId)
        }
        PrismText {
            width: parent.width
            visible: !PrismState.searching && !root.changesView && text.length > 0
            text: Translation.tr(root.page.subtitle)
            topPadding: PrismTheme.dp(4)
            wrapMode: Text.Wrap
            color: PrismTheme.ink2
            font.pixelSize: PrismTheme.body
        }
        Item { width: 1; height: PrismTheme.dp(10) }
        PrismSubnav {
            visible: root.groups.length > 1
            width: parent.width
            sections: root.groups
            current: root.currentGroup
            onPicked: title => root.showGroup(title)
        }
        Item { width: 1; height: PrismTheme.dp(8) }
        Rectangle { width: parent.width; height: 1; color: PrismTheme.line }'''),
    ('''        IrisSettingsIsland {
''', '''        Column {
            id: transactions
            x: centre.x
            anchors.bottom: parent.bottom
            width: centre.width
            z: 21

            IrisDisplayTransaction {
                id: monitorTransaction
                width: parent.width
                active: root.active
                displayPage: root.page.pageId === "display"
            }
            IrisDesktopTransaction {
                width: parent.width
                active: root.active && !root.hosted
            }
        }

        IrisSettingsIsland {
'''),
    ("y: Math.round(body.height - height - PrismTheme.dp(22))",
     "y: Math.round(transactions.y - height - PrismTheme.dp(22))"),
])
patch("prism/parts/PrismRow.qml", [
    ('    readonly property bool hovered: hover.hovered',
     '    readonly property bool viewOnly: !root.showPage && root.spec.viewOnly === true\n    readonly property bool hovered: hover.hovered'),
    ('height: line.height - PrismTheme.dp(6)', 'height: Math.max(0, line.height - PrismTheme.dp(6))'),
    ('visible: opacity > 0\n        Behavior on opacity', 'visible: !root.viewOnly && opacity > 0\n        Behavior on opacity'),
    ('        id: line\n        width: parent.width\n        height: Math.max(',
     '        id: line\n        visible: !root.viewOnly\n        width: parent.width\n        height: root.viewOnly ? 0 : Math.max('),
    ('(slot.active ? slot.height + PrismTheme.dp(16) : 0)',
     '(slot.active ? slot.height + PrismTheme.dp(root.viewOnly ? 12 : 16) : 0)'),
    ('    readonly property string below: {\n', '    readonly property string below: {\n        if (root.showPage && root.spec.viewOnly === true) return ""\n'),
    ('            width: PrismTheme.dp(30)\n            anchors.verticalCenter: parent.verticalCenter\n            text: String(root.number)',
     '            visible: root.showPage\n            width: visible ? PrismTheme.dp(30) : 0\n            anchors.verticalCenter: parent.verticalCenter\n            text: String(root.number)'),
    ('            tint: PrismModel.page(root.row.page).tint', '''            tint: PrismModel.page(root.row.page).tint
            size: PrismTheme.dp(root.showPage ? 34 : 28)
            quiet: !root.showPage'''),
    ('            width: PrismTheme.dp(56)\n            layoutDirection: Qt.RightToLeft',
     '            width: implicitWidth\n            layoutDirection: Qt.RightToLeft'),
    ('root.below === "faces" || root.below === "themes"', 'root.below === "faces" || root.below === "themes" || root.spec.fullWidth === true'),
    ('        if (root.kind === "list" && root.spec.view) return "view"',
     '        if (root.spec.view && (root.kind === "list" || root.spec.expanded?.())) return "view"'),
    ('        if (root.kind === "action") return "action"',
     '        if (root.kind === "info") return "now"\n        if (root.kind === "action") return "action"'),
    ('''                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
            PrismText {
                width: parent.width
                visible: text.length > 0''', '''                font.weight: Font.DemiBold
                wrapMode: Text.Wrap
            }
            PrismText {
                width: parent.width
                visible: text.length > 0'''),
    ('''                font.pixelSize: PrismTheme.small
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight''', '''                font.pixelSize: PrismTheme.small
                wrapMode: Text.Wrap'''),
    ('''                text: root.note
                color: PrismTheme.ink3
                font.pixelSize: PrismTheme.caption
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight''', '''                text: root.spec.plainNote === true ? root.note : Translation.tr(root.note)
                textFormat: Text.PlainText
                color: PrismTheme.ink3
                font.pixelSize: PrismTheme.caption
                wrapMode: Text.Wrap'''),
    ('''            wrapMode: Text.WordWrap
            // No elide: with it the text's own height answers to the line it sizes (a loop), and four lines hold every description.
            maximumLineCount: 4
            elide: Text.ElideNone''', '''            wrapMode: Text.Wrap'''),
    ('root.aboutShown ? about.implicitHeight + PrismTheme.dp(20) : 0)',
     'root.aboutShown ? about.implicitHeight + PrismTheme.dp(20) : 0, contentHeight + PrismTheme.dp(12))\n        readonly property real contentHeight: ["action", "now", "choice"].includes(root.inline) ? kind.implicitHeight : 0'),
    ('''            glyph: String(root.spec.buttonGlyph ?? "")
            text: Translation.tr(String(root.spec.button ?? root.row.label))''', '''            glyph: String(root.spec.buttonGlyph ?? "")
            maxWidth: root.controlWidth
            text: root.spec.buttonLabel ? root.spec.buttonLabel() : Translation.tr(String(root.spec.button ?? root.row.label))'''),
    ('''            text: root.kind === "list" ? String(IrisOptions.say(root.spec, root.value) || "") : PrismModel.say(root.row, root.value)
            color: PrismTheme.ink2''', '''            width: root.controlWidth
            wrapMode: Text.Wrap
            horizontalAlignment: Text.AlignRight
            text: root.kind === "list" ? Translation.tr(String(IrisOptions.say(root.spec, root.value) || "")) : PrismModel.say(root.row, root.value)
            color: PrismTheme.ink2'''),
], port_import=False)
patch("prism/parts/PrismSection.qml", [
    ('root.width < PrismTheme.dp(980)', '!root.showPage || root.width < PrismTheme.dp(980)'),
    ('entry.part.length > 0 && (entry.index === 0',
     'entry.part.length > 0 && Translation.tr(entry.part) !== root.title && (entry.index === 0'),
], port_import=False)
patch("prism/parts/PrismThumb.qml", [
    ('    gradient: Gradient {', '''    property bool quiet: false
    color: Qt.alpha(PrismTheme.tint(root.tint), PrismTheme.light ? 0.13 : 0.18)
    gradient: quiet ? null : tintGradient
    Gradient {
        id: tintGradient'''),
    ('        color: PrismTheme.paper', '        color: root.quiet ? PrismTheme.ink : PrismTheme.paper'),
], port_import=False)
patch("prism/controls/PrismText.qml", [
    ('''    elide: Text.ElideRight
    maximumLineCount: 1''', '''    elide: wrapMode === Text.NoWrap ? Text.ElideRight : Text.ElideNone
    maximumLineCount: wrapMode === Text.NoWrap ? 1 : 2147483647'''),
], port_import=False)
patch("prism/controls/PrismChoice.qml", [
    ('    implicitHeight: PrismTheme.dp(32)', '    implicitHeight: root.folded ? Math.max(PrismTheme.dp(32), foldText.implicitHeight + PrismTheme.dp(10)) : PrismTheme.dp(32)'),
    ("root.folded ? foldRow.implicitWidth + PrismTheme.dp(26) : root.wanted",
     "root.folded ? Math.min(root.room, metrics.advanceWidth(foldText.text) + foldChevron.implicitWidth + foldRow.spacing + PrismTheme.dp(26)) : root.wanted"),
    ('''            text: root.chosen >= 0 ? root.names[root.chosen] : String(root.current ?? "")''', '''            id: foldText
            width: Math.max(0, root.width - foldChevron.width - foldRow.spacing - PrismTheme.dp(26))
            wrapMode: Text.Wrap
            text: root.names[root.chosen] ?? String(root.current ?? "")'''),
    ('            text: "expand_more"', '            id: foldChevron\n            text: "expand_more"'),
], port_import=False)
patch("prism/controls/PrismChips.qml", [
    ('''            implicitWidth: label.implicitWidth + PrismTheme.dp(28)
            implicitHeight: PrismTheme.dp(30)''', '''            implicitWidth: Math.min(root.width, labelSize.advanceWidth + PrismTheme.dp(28))
            implicitHeight: Math.max(PrismTheme.dp(30), label.implicitHeight + PrismTheme.dp(8))
            TextMetrics { id: labelSize; text: label.text; font: label.font }'''),
    ('                text: Translation.tr(chip.modelData.label)', '''                width: Math.max(0, parent.width - PrismTheme.dp(28))
                wrapMode: Text.Wrap
                horizontalAlignment: Text.AlignHCenter
                text: Translation.tr(chip.modelData.label)'''),
], port_import=False)
patch("prism/controls/PrismPill.qml", [
    ('    property bool enabled_: true', '    property bool enabled_: true\n    property real maxWidth: Infinity'),
    ('    signal clicked()', '''    signal clicked()
    activeFocusOnTab: enabled && enabled_
    Accessible.role: Accessible.Button
    Accessible.name: text
    Accessible.onPressAction: if (root.enabled_) root.clicked()
    Keys.onReturnPressed: if (root.enabled_) root.clicked()
    Keys.onSpacePressed: if (root.enabled_) root.clicked()'''),
    ('        color: root.background', '''        color: root.background
        border.width: root.activeFocus ? 1 : 0
        border.color: root.tone === "solid" || root.tone === "art" ? root.ink : PrismTheme.accent'''),
    ('''    implicitHeight: PrismTheme.dp(34)
    implicitWidth: row.implicitWidth + PrismTheme.dp(root.glyph.length > 0 ? 30 : 36)''', '''    readonly property real horizontalPadding: PrismTheme.dp(root.glyph.length > 0 ? 30 : 36)
    readonly property real iconWidth: root.glyph.length > 0 ? icon.implicitWidth + row.spacing : 0
    implicitHeight: Math.max(PrismTheme.dp(34), row.implicitHeight + PrismTheme.dp(10))
    implicitWidth: Math.min(root.maxWidth, labelSize.advanceWidth + root.iconWidth + root.horizontalPadding)
    TextMetrics { id: labelSize; text: label.text; font: label.font }'''),
    ('            text: root.glyph', '            id: icon\n            text: root.glyph'),
    ('            text: root.text', '''            id: label
            width: Math.max(0, root.width - root.horizontalPadding - root.iconWidth)
            wrapMode: Text.Wrap
            horizontalAlignment: Text.AlignHCenter
            text: root.text'''),
], port_import=False)
patch("prism/parts/PrismNavItem.qml", [
    ('    signal trailingClicked()', '''    signal trailingClicked()
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: text
    Accessible.onPressAction: root.clicked()
    Keys.onReturnPressed: root.clicked()
    Keys.onSpacePressed: root.clicked()'''),
    ('area.containsMouse || tailArea.containsMouse ? PrismTheme.fill : "transparent"',
     'root.activeFocus || area.containsMouse || tailArea.containsMouse ? PrismTheme.fillHover : "transparent"'),
    ('        Behavior on color', '        border.width: root.activeFocus ? 1 : 0\n        border.color: PrismTheme.accent\n        Behavior on color'),
    ('    implicitHeight: PrismTheme.dp(30)', '    implicitHeight: Math.max(PrismTheme.dp(30), label.implicitHeight + PrismTheme.dp(8))'),
    ('        text: root.text', '        id: label\n        wrapMode: Text.Wrap\n        text: root.text'),
], port_import=False)
patch("prism/parts/PrismHeading.qml", [
    ('            text: root.eyebrow', '            wrapMode: Text.Wrap\n            text: root.eyebrow'),
    ('            text: root.title', '            wrapMode: Text.Wrap\n            text: root.title'),
], port_import=False)
patch("prism/parts/PrismPlaces.qml", [
    ('Math.max(2, Math.floor((width + spacing)', 'Math.max(1, Math.floor((width + spacing)'),
    ('                height: PrismTheme.dp(56)', '                height: Math.max(PrismTheme.dp(56), caption.implicitHeight + PrismTheme.dp(18))'),
    ('''                Column {
                    anchors.left: thumb.right''', '''                Column {
                    id: caption
                    anchors.left: thumb.right'''),
    ('''                        text: Translation.tr(tile.modelData.name)
                        elide: Text.ElideRight''', '''                        text: Translation.tr(tile.modelData.name)
                        wrapMode: Text.Wrap'''),
    ('''                        text: tile.isPage ? Translation.tr("Page") : Translation.tr(PrismModel.page(tile.modelData.page).name)
                        elide: Text.ElideRight''', '''                        text: tile.isPage ? Translation.tr("Page") : Translation.tr(PrismModel.page(tile.modelData.page).name)
                        wrapMode: Text.Wrap'''),
], port_import=False)
patch("prism/parts/PrismNextGroup.qml", [
    ('    implicitHeight: PrismTheme.dp(104)', '''    implicitHeight: Math.max(PrismTheme.dp(104), (back.visible ? backCaption.implicitHeight : 0) + PrismTheme.dp(24),
        aheadCaption.implicitHeight + PrismTheme.dp(24))'''),
    ('''        Column {
            anchors.left: backGlyph.right''', '''        Column {
            id: backCaption
            anchors.left: backGlyph.right'''),
    ('''        Column {
            anchors.left: parent.left''', '''        Column {
            id: aheadCaption
            anchors.left: parent.left'''),
    ('''                text: Translation.tr(root.previous)
                elide: Text.ElideRight''', '''                text: Translation.tr(root.previous)
                wrapMode: Text.Wrap'''),
    ('''                text: Translation.tr(root.ahead)
                elide: Text.ElideRight''', '''                text: Translation.tr(root.ahead)
                wrapMode: Text.Wrap'''),
    ('''                text: root.then.join("  ·  ")
                elide: Text.ElideRight''', '''                text: root.then.join("  ·  ")
                wrapMode: Text.Wrap'''),
], port_import=False)
patch("prism/parts/PrismRail.qml", [
    ('Qt.locale().toString(DateTime.clock.date, "ddd d MMM")', 'Translation.locale.toString(DateTime.clock.date, Translation.tr("ddd d MMM"))'),
    ('readonly property real rowHeight: PrismTheme.dp(54)', 'readonly property real rowHeight: PrismTheme.dp(64)'),
    ('                            text: Translation.tr(change.modelData.label)', '''                            text: Translation.tr(change.modelData.label)
                            wrapMode: Text.Wrap
                            maximumLineCount: 3'''),
], port_import=False)
patch("prism/model/PrismModel.qml", [
    ('        const catalogue = Translation.translations', '        const catalogue = Translation.activeTranslations'),
    ('        const both = text => (Translation.tr(text) + " " + text).toLowerCase()', '        const both = text => root.searchText(Translation.tr(text) + " " + text)'),
    ('known: Array.from(row.keywords ?? []).join(" ").toLowerCase()', 'known: root.searchText(Array.from(row.keywords ?? []).join(" "))'),
    ('''    function wordsOf(query: string): var { return String(query ?? "").toLowerCase().trim().split(/\\s+/).filter(word => word.length > 0) }''',
     '''    function searchText(text: string): string { return text.normalize("NFD").replace(/[\\u0300-\\u036f]/g, "").toLowerCase() }
    function wordsOf(query: string): var { return root.searchText(query).trim().split(/\\s+/).filter(word => word.length > 0) }'''),
], port_import=False)
patch("prism/parts/PrismSidebar.qml", [
    ('''// The open page unfolds its groups under it, the sidebar's own table of contents: a long page is read a group at a
// time and a short one scrolls to the group, so nothing is ever looked for sideways (his 11-07).
''', ''),
    ('''    // The open page's groups ({ title, changed }) and the one on screen; a press asks the page for one.
    property var groups: []
    property string currentGroup: ""
    signal pickGroup(string title)
''', ''),
    ('    property Item pending: null\n', ''),
    ('''        const top = item.mapToItem(column, 0, 0).y''',
     '''        if (!item || !item.visible) return
        const top = item.mapToItem(column, 0, 0).y'''),
    ('Math.min(flick.contentHeight - flick.height, bottom + margin - flick.height)',
     'Math.max(0, Math.min(flick.contentHeight - flick.height, bottom + margin - flick.height))'),
    ("            onCommitted: text => PrismState.query = text\n", ""),
    ('''            onEdited: text => PrismState.query = text
''', '''            onEdited: text => PrismState.query = text
            Connections {
                target: PrismState
                function onQueryChanged() {
                    if (searchField.input.text !== PrismState.query) searchField.input.text = PrismState.query
                }
            }
'''),
    ('        reach: PrismTheme.dp(28)', '        reach: PrismTheme.dp(12)'),
], port_import=False)
sidebar = family / "prism/parts/PrismSidebar.qml"
sidebar_text = sidebar.read_text()
start = sidebar_text.index("    Timer {\n        id: revealLater")
end = sidebar_text.index("    // The lights, the name and the search", start)
sidebar_text = sidebar_text[:start] + sidebar_text[end:]
start = sidebar_text.index("            Repeater {\n                model: PrismModel.groups")
end = sidebar_text.index("            // Pinned rows:", start)
sidebar.write_text(sidebar_text[:start] + '''            Repeater {
                model: PrismModel.groups
                delegate: PrismCategory {
                    required property string modelData
                    category: modelData
                    width: column.width
                    onReveal: item => root.keepInSight(item)
                }
            }

''' + sidebar_text[end:])
patch("pieces/IrisPieces.qml", [
    ("    function floats(options: var, id: string): bool {", '''    function extraEnabled(id: string): bool {
        // For media the same existing switch owns both attached and floating presentations.
        if (id === "media") return root.independentMedia
        return root.listedOnIsland(id) || IrisFrame.extraOn(Config.options?.iris?.bubbles?.extras, id)
    }
    function extraPlace(id: string): string {
        return root.listedOnIsland(id) ? "island"
            : String(Config.options?.iris?.bubbles?.extras?.[id]?.place ?? root.defaultPlace)
    }
    function writeExtraPlacement(id: string, enabled: bool, place: var, updates: var): void {
        const path = root.configPath(id)
        const listed = Array.from(Config.options?.iris?.bar?.pieces ?? []).map(String)
        const onIsland = enabled && place === "island"
        updates[path + ".enable"] = enabled && (!onIsland || id === "media")
        if (place !== undefined) updates[path + ".place"] = place
        if (onIsland && !listed.includes(id))
            updates["iris.bar.pieces"] = listed.concat([id])
        else if (!onIsland && listed.includes(id))
            updates["iris.bar.pieces"] = listed.filter(entry => entry !== id)
        Config.setNestedValues(updates)
    }
    function floats(options: var, id: string): bool {'''),
], port_import=False)
patch("state/IrisState.qml", [
    ("    property var bubbleDrag: null", '''    property var bubbleDrag: null
    property string bubbleGripScreen: ""'''),
], port_import=False)
patch("components/IrisBubbleGrip.qml", [
    ("    property bool holdLifts: true", """    property bool captureChassis: false
    property bool canceledGrip: false
    property bool holdLifts: true"""),
    ("    onPressed: mouse => {", """    function releaseChassis(): void {
        if (root.captureChassis && IrisState.bubbleGripScreen === root.screenName)
            IrisState.bubbleGripScreen = ""
    }

    function cancelBubble(): void {
        hold.stop()
        root.lifted = false
        root.pending = false
        root.canceledGrip = true
        IrisState.bubbleDrag = null
        root.releaseChassis()
    }

    Component.onDestruction: {
        if (root.lifted) root.cancelBubble()
        else if (root.pressed) root.releaseChassis()
    }

    onPressed: mouse => {
        root.canceledGrip = false
        if (root.captureChassis) IrisState.bubbleGripScreen = root.screenName"""),
    ("        if (!root.pressed) return", """        if (!root.pressed || root.canceledGrip) return
        if (root.captureChassis && root.lifted && (mouse.buttons & Qt.RightButton)) {
            root.cancelBubble()
            return
        }"""),
    ("""    onReleased: {
        hold.stop()""", """    onReleased: mouse => {
        hold.stop()
        root.releaseChassis()
        if (root.canceledGrip) return
        if (root.captureChassis && root.lifted && (mouse.buttons & Qt.RightButton)) {
            root.cancelBubble()
            return
        }"""),
    ("""            root.pending = false
            root.publish(true)
        } else {""", """            root.pending = false
            root.lastScene = root.toScreen(mouse.x, mouse.y)
            root.publish(true)
        } else {"""),
    ("""    onCanceled: {
        hold.stop()
        if (root.sliding) {
            root.sliding = false
            root.slideEnded(true)
        }
        if (root.lifted) {
            root.lifted = false
            root.pending = false
            root.publish(true)
        }
    }""", """    onCanceled: {
        hold.stop()
        root.releaseChassis()
        if (root.sliding) {
            root.sliding = false
            root.slideEnded(true)
        }
        if (root.lifted) root.cancelBubble()
    }"""),
], port_import=False)
patch("stage/IrisStage.qml", [
    ("""            slot: bubble.owner
            kind: bubble.kind === "trayApp" ? "tray" : bubble.kind""",
     """            captureChassis: true
            slot: bubble.owner
            kind: bubble.kind === "trayApp" ? "tray" : bubble.kind"""),
    ('''        if (root.isExtra(slot)) {
            const kind = slot.slice(6)
            const onIsland = place.zone === "island"
            updates[path + ".enable"] = !onIsland
            // One piece, one place: the Island carries it in bar.pieces, or it floats as
            // an extra. Landing on the Island joins that list, leaving it drops out of it.
            const carried = Array.from(Config.options?.iris?.bar?.pieces ?? []).map(entry => String(entry))
            if (onIsland && !carried.includes(kind))
                updates["iris.bar.pieces"] = carried.concat([kind])
            else if (!onIsland && carried.includes(kind))
                updates["iris.bar.pieces"] = carried.filter(entry => entry !== kind)
        }
''', ""),
    ('''        Config.setNestedValues(updates)
    }

    Component.onCompleted: { root.land();''', '''        if (root.isExtra(slot)) IrisPieces.writeExtraPlacement(slot.slice(6), true, place.zone, updates)
        else Config.setNestedValues(updates)
    }

    Component.onCompleted: { root.land();'''),
], port_import=False)
patch("settings/IrisOptions.qml", [
    (r'''        if (/^iris\.bubbles\.extras\.\w+\.enable$/.test(String(spec.path ?? "")) && IrisPieces.listedOnIsland(String(spec.path).split(".")[3]))
            return false''',
     r'''        if (/^iris\.bubbles\.extras\.\w+\.(enable|place)$/.test(String(spec.path ?? ""))) {
            const [, , , id, field] = String(spec.path).split(".")
            return field === "enable" ? IrisPieces.extraEnabled(id) : IrisPieces.extraPlace(id)
        }'''),
    (r'''        else if (/^iris\.bubbles\.extras\.\w+\.(enable|place)$/.test(String(spec.path))) {
            const id = String(spec.path).split(".")[3]
            const updates = ({})
            updates[spec.path] = next
            const place = String(spec.path).endsWith(".place") ? String(next)
                : String(Config.options?.iris?.bubbles?.extras?.[id]?.place ?? IrisPieces.defaultPlace)
            const floating = (spec.path.endsWith(".enable") ? Boolean(next) : true) && place !== "island"
            const listed = Array.from(Config.options?.iris?.bar?.pieces ?? []).map(entry => String(entry))
            if (floating && listed.includes(id)) updates["iris.bar.pieces"] = listed.filter(entry => entry !== id)
            Config.setNestedValues(updates)
        }''',
     r'''        else if (/^iris\.bubbles\.extras\.\w+\.(enable|place)$/.test(String(spec.path))) {
            const [, , , id, field] = String(spec.path).split(".")
            IrisPieces.writeExtraPlacement(id, field === "enable" ? Boolean(next) : IrisPieces.extraEnabled(id),
                field === "place" ? String(next) : IrisPieces.extraPlace(id), {})
        }'''),
    ('''path: path + ".place", visibleWhen: path + ".enable", kind: "zone",
                fallback: IrisPieces.defaultPlace, choices: IrisPieces.zoneChoices(false), tune: !anime''',
     '''path: path + ".place", showIf: () => IrisPieces.extraEnabled(piece.id), kind: "zone",
                fallback: IrisPieces.defaultPlace, choices: IrisPieces.zoneChoices(true), tune: !anime'''),
    (', visibleWhen: "iris.appearance.settingsPanel=prism"', ''),
    ('return String(spec.zeroLabel)', 'return Translation.tr(String(spec.zeroLabel))'),
    ('group: "Orbit", label: "Light"', 'group: "Orbit", label: "Window switcher lighting"'),
    ('        // Percent sits on the figure', '''        if (spec.unit === " days") return Translation.tr(Number(value) === 1 ? "%1 day" : "%1 days").arg(value)
        // Percent sits on the figure'''),
], port_import=False)
patch("services/Translation.qml", [
    ("import qs.modules.common\n", "import qs.modules.common\nimport qs.ryokuPort\nimport Ryoku.Ui.Singletons as RyokuUi\n"),
    ('''        var configLang = Config.options?.language?.ui ?? "auto";

        if (configLang !== "auto")
            return configLang;

        return Qt.locale().name;''', '''        const configLang = RyokuUi.I18n.configLang.toLowerCase();
        return configLang === "auto" ? Qt.locale().name : RyokuUi.I18n.lang;'''),
    ("Qt.locale(root.languageCode)", "Qt.locale(IrisShellSettings.formatLocale || root.languageCode)"),
    ("            return key;\n        \n        // Normal cases", "            return RyokuUi.I18n.tr(key);\n        \n        // Normal cases"),
    ('''        if (!key || root?.activeTranslations?.hasOwnProperty(key)) return root.tr(key)
        const numbered = key.match(/^(.+ )(\\d+(?:%| px)?)$/)
        return numbered ? root.tr(numbered[1] + "%1").arg(numbered[2]) : key''', '''        const translated = root.tr(key)
        if (!key || translated !== key) return translated
        const numbered = key.match(/^(.+ )(\\d+(?:%| px)?)$/)
        return numbered ? root.tr(numbered[1] + "%1").arg(numbered[2]) : key'''),
], root=payload, port_import=False)
patch("services/DateTime.qml", [
    ("import qs.modules.common\n", "import qs.modules.common\nimport qs.ryokuPort\n"),
    ("    property var clock: SystemClock", "    readonly property string timeFormat: IrisShellSettings.clockFormat\n    property var clock: SystemClock"),
    ('Qt.locale().toString(clock.date, Config.options?.time.format ?? "hh:mm")', 'Translation.locale.toString(clock.date, root.timeFormat)'),
    ('const fmt = Config.options?.time?.format ?? "hh:mm";', 'const fmt = root.timeFormat;'),
    ('return Qt.locale().toString(clock.date, fmt);', 'return Translation.locale.toString(clock.date, fmt);'),
    ('return Qt.locale().toString(clock.date, ap >= 0', 'return Translation.locale.toString(clock.date, ap >= 0'),
], root=payload, port_import=False)
patch("services/WorldClock.qml", [
    ('Config.options?.time?.format ?? "HH:mm"', "DateTime.timeFormat"),
], root=payload, port_import=False)
for clock_view in (
    "bar/island/designs/forecast/Face.qml", "bar/island/designs/ledger/Desktop.qml",
    "bar/island/designs/tiles/Desktop.qml", "preview/scenes/LockScene.qml",
    "widgets/IrisClockFace.qml", "widgets/IrisFaceData.qml", "widgets/prism/PrismClock.qml",
):
    patch(clock_view, [('Config.options?.time?.format ?? "hh:mm"', "DateTime.timeFormat")], port_import=False)
patch("shell.qml", [
    ("ShellRoot {\n    id: root\n", "ShellRoot {\n    id: root\n\n    IrisShellIpc {}\n    IrisWriterIpc {}\n"),
], root=payload)
patch("plugin.json", [
    ('"name": "iRiS"', '"name": "Style-X"'),
    ('"faceLabel": "iRiS"', '"faceLabel": "Style-X"'),
    ('Switch to iRiS Panel Family', 'Switch to Style-X'),
    ('Use the minimal iRiS shell layout', 'Use the Style-X shell layout'),
], port_import=False)
for settings_window in ("settings/IrisSettingsWindow.qml", "prism/PrismFloating.qml"):
    patch(settings_window, [('title: \"iNiR Settings\"', 'title: Translation.tr("Style-X Settings")')], port_import=False)

patch("prism/parts/PrismHero.qml", [
    ('text: "IRIS.SETTINGS"', 'text: "Style-X"'),
    ('String(root.page?.pageId ?? "").toUpperCase(), "NO." + root.number', 'Translation.tr(root.page?.name ?? "").toUpperCase(), Translation.tr("No. %1").arg(root.number)'),
    ('''        Column {
            x: PrismTheme.dp(12)
            anchors.bottom: parent.bottom''', '''        Column {
            x: PrismTheme.dp(12)
            width: Math.max(0, serial.x - x - PrismTheme.dp(6))
            anchors.bottom: parent.bottom'''),
    ('''                    text: modelData
                    color: Qt.rgba''', '''                    text: modelData
                    width: parent.width
                    wrapMode: Text.Wrap
                    color: Qt.rgba'''),
    ('''        PrismText {
            anchors.right: parent.right
            anchors.rightMargin: PrismTheme.dp(10)
            anchors.bottom: parent.bottom''', '''        PrismText {
            id: serial
            anchors.right: parent.right
            anchors.rightMargin: PrismTheme.dp(10)
            anchors.bottom: parent.bottom'''),
    ('font.pixelSize: root.cardSide * 0.34', 'font.pixelSize: root.cardSide * 0.29'),
], port_import=False)
model = family / "prism/model/PrismModel.qml"
model.write_text(model.read_text().replace('"iNiR"', '"Code-Zero"'))
patch("settings/IrisAboutPage.qml", [
    ('readonly property string irisVersion: irisVersionFile.text().trim()',
     'readonly property string irisVersion: ' + json.dumps(json.loads((family / "plugin.json").read_text())["version"])),
    ('''    FileView {
        id: irisVersionFile
        path: Quickshell.shellPath("modules/iris/VERSION")
    }
''', ''),
    ('text: "iNiR"', 'text: "Code-Zero"'),
    ('root.version.length > 0 ? Translation.tr("Version %1").arg(root.version) : Translation.tr("A shell for Niri")',
     'Translation.tr("Powered by Style-X")'),
    ('{ label: "iRiS", value: root.irisVersion },', ''),
    ('''                { label: Translation.tr("Branch"), value: ShellUpdates.localCommit.length > 0 ? ShellUpdates.currentBranch : "", highlight: ShellUpdates.isNonMainBranch },
                { label: Translation.tr("Commit"), value: ShellUpdates.localCommit },
''', ""),
    ('Heading { text: Translation.tr("iNiR") }', 'Heading { text: Translation.tr("Code-Zero") }'),
    ('https://inir.space/docs/', 'https://github.com/raellv7a-pixel/Code-Zero/tree/code-zero/shell/docs'),
    ('https://github.com/snowarch/inir/issues', 'https://github.com/raellv7a-pixel/Code-Zero/issues'),
    ('value: "github.com/snowarch/inir"', 'value: "github.com/raellv7a-pixel/Code-Zero"'),
    ('Qt.openUrlExternally("https://github.com/snowarch/inir")', 'Qt.openUrlExternally("https://github.com/raellv7a-pixel/Code-Zero")'),
    ('        Heading {\n            visible: distroLinks.links.length > 0',
     '''        Heading { text: Translation.tr("Upstream credits") }
        IrisLinkCard {
            links: [
                { label: "Ryoku", icon: "code", action: () => Qt.openUrlExternally("https://github.com/Ryoku-dev/ryoku") },
                { label: "iNiR", icon: "code", action: () => Qt.openUrlExternally("https://github.com/snowarch/inir") },
                { label: "iRiS", icon: "code", action: () => Qt.openUrlExternally("https://github.com/snowarch/inir-hub") }
            ]
        }
        InfoCard {
            rows: [
                { label: Translation.tr("iNiR base"), value: root.version },
                { label: Translation.tr("iRiS base"), value: root.irisVersion }
            ]
        }

        Heading {
            visible: distroLinks.links.length > 0'''),
], port_import=False)

# Display strings in the staged family only. Keep lowercase IDs, import paths,
# service names, URLs and upstream update/community provenance intact.
qml_token = re.compile(r'//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\'')
old_style = re.compile(r"\biRiS\b")
def style_label(token):
    raw = token.group()
    return old_style.sub("Style-X", raw) if raw.startswith(("'", '"')) else raw

for view in sorted(family.rglob("*.qml")):
    if view.name == "IrisGate.qml":
        continue
    original = view.read_text()
    if view.name == "IrisAboutPage.qml":
        main, credits, upstream = original.partition('        Heading { text: Translation.tr("Upstream credits") }')
        renamed = qml_token.sub(style_label, main) + credits + upstream
    else:
        renamed = qml_token.sub(style_label, original)
    if renamed != original:
        view.write_text(renamed)

patch("lock/IrisLockStage.qml", [
    ('label: IrisLockOptions.labelOf(body.blockId)', 'label: Translation.tr(IrisLockOptions.labelOf(body.blockId))'),
    ('text: IrisLockOptions.labelOf(body.blockId)', 'text: Translation.tr(IrisLockOptions.labelOf(body.blockId))'),
], port_import=False)
patch("session/IrisSessionScreen.qml", [
    ('label: Translation.tr("Lock")', 'label: Translation.tr("Lock the session")'),
], port_import=False)
for date_view, date_formats in {
    "bar/island/designs/tiles/Desktop.qml": ("dddd, d MMMM",),
    "lock/IrisLockStage.qml": ("dddd, d MMMM",),
    "session/IrisSessionScreen.qml": ("dddd, d MMMM",),
    "sidebar/IrisSidebarSection.qml": ("dddd, d MMMM yyyy",),
}.items():
    patch(date_view, [
        (json.dumps(fmt), f"Translation.tr({json.dumps(fmt)})") for fmt in date_formats
    ], port_import=False)
patch("widgets/ClockGreeting.qml", [
    ('view.face.small ? "ddd d MMM" : "dddd d MMMM yyyy"',
     'Translation.tr(view.face.small ? "ddd d MMM" : "dddd d MMMM yyyy")'),
    ('view.face.small ? "ddd d MMM" : "dddd, d MMMM"',
     'Translation.tr(view.face.small ? "ddd d MMM" : "dddd, d MMMM")'),
], port_import=False)
patch("preview/scenes/LoginScene.qml", [
    ('Qt.locale().toString(login.now, "dddd, d MMMM")',
     'Translation.locale.toString(login.now, Translation.tr("dddd, d MMMM"))'),
    ('text: Translation.locale.toString(login.now, "dddd, d MMMM")',
     'text: Translation.locale.toString(login.now, Translation.tr("dddd, d MMMM"))'),
], port_import=False)
patch("edit/IrisPieceLibrary.qml", [
    ('Accessible.name: tile.modelData.label', 'Accessible.name: Translation.tr(tile.modelData.label)'),
], port_import=False)
patch("stage/IrisStage.qml", [
    ('return IrisPieces.labelOf(root.isExtra(slot) ? slot.slice(6) : slot)',
     'return Translation.tr(IrisPieces.labelOf(root.isExtra(slot) ? slot.slice(6) : slot))'),
], port_import=False)
patch("bar/island/designs/ledger/Desktop.qml", [
    ('label: "Up"', 'label: "Uptime"'),
], port_import=False)
patch("pieces/IrisPieces.qml", [
    ('''    function available(id: string): bool {
        if (id === "media" || id === "visualizer") return root.hasPlayer''',
     '''    readonly property bool independentMedia: Boolean(Config.options?.iris?.bubbles?.extras?.media?.enable) || root.listedOnIsland("media")
    function available(id: string): bool {
        if (id === "media") return root.independentMedia && root.hasPlayer
        if (id === "visualizer") return root.hasPlayer'''),
    ('        if (id === "updates") return Updates.available', '        if (id === "updates") return IrisCodeZeroUpdates.supported'),
    ('        if (id === "shellUpdate") return ShellUpdates.showUpdate || ShellUpdates.isUpdating',
     '        if (id === "shellUpdate") return false'),
])
patch("stage/IrisCardContent.qml", [
    ('label: Translation.tr("Swap")', 'label: Translation.tr("Swap memory")'),
    ('glyph: Updates.count > 0', 'glyph: IrisCodeZeroUpdates.available'),
    ('tint: Updates.count > 0', 'tint: IrisCodeZeroUpdates.available'),
    ('''detail: Updates.count > 0
                    ? Translation.tr("%1 packages waiting").arg(Updates.count)
                    : Translation.tr("Everything is up to date")''', 'detail: IrisCodeZeroUpdates.statusText'),
    ('onClicked: Updates.refresh()', 'onClicked: IrisCodeZeroUpdates.check()'),
    ('text: Updates.count', 'text: IrisCodeZeroUpdates.available ? "1" : "0"'),
    ('color: Updates.count > 0', 'color: IrisCodeZeroUpdates.available'),
    ('visible: Updates.count > 0', 'visible: IrisCodeZeroUpdates.available'),
    ('''text: Translation.tr("Update now")
                buttonRadius: root.plateRadius''', '''text: Translation.tr("View update")
                buttonRadius: root.plateRadius'''),
    ('PackageSearch.runConfiguredUpdate()', 'IrisCodeZeroUpdates.openSettings()'),
    ('            case "shellUpdate": return shellUpdateCard\n', ""),
])
card = family / "stage/IrisCardContent.qml"
card_text = card.read_text()
first = card_text.index("    Component {\n        id: shellUpdateCard\n")
last = card_text.index("    Component {\n        id: animeCard\n", first)
card.write_text(card_text[:first] + card_text[last:])
patch("services/Notepad.qml", [
    ('property var tabs: [{ title: "Note 1", text: "" }]', 'property var tabs: [{ title: Translation.tr("Note %1").arg(1), text: "" }]'),
    ('const name = title || `Note ${t.length + 1}`', 'const name = title || Translation.tr("Note %1").arg(t.length + 1)'),
    ('root.tabs = [{ title: "Note 1", text: content || "" }]', 'root.tabs = [{ title: Translation.tr("Note %1").arg(1), text: content || "" }]'),
    ('root.tabs = [{ title: "Note 1", text: "" }]', 'root.tabs = [{ title: Translation.tr("Note %1").arg(1), text: "" }]'),
], root=payload, port_import=False)

# The same Control Center can live in the Island or keep its independent
# presentation. Only its host decides how to open, scroll and dismiss it.
patch("bar/IrisIsland.qml", [
    ('''            else if (kind === "media" && root.hasMedia) list.push("media")
''', ""),
    ('''        if (kind === "media") return root.hasMedia''',
     '''        if (kind === "media") return false // Media is a destination, not an Overview widget.'''),
    ('''.concat(IrisPieces.carriedBy(Config.options?.iris?.bubbles, IrisStyle.structuralValue("bar.pieces", [])).filter(kind => kind !== "media"))''',
     '''.concat(IrisPieces.carriedBy(Config.options?.iris?.bubbles, IrisStyle.structuralValue("bar.pieces", [])))'''),
    ('''    ColorQuantizer {
        id: tintQuantizer
        source: root.hasMedia ? MediaArtwork.displaySource : ""
        depth: 2
        rescaleSize: 48
    }
    readonly property color artTint: IrisStyle.artTintOf(tintQuantizer.colors)''',
     '''    readonly property color artTint: IslandMediaState.artTint'''),
    ('''    readonly property bool artBehind: artBackdrop.active''',
     '''    readonly property bool artBehind: artBackdrop.active
    readonly property bool mediaPageAvailable: IslandMediaState.enabled || IrisPieces.independentMedia && root.hasMedia
        && (!root.opensCards || String(Config.options?.iris?.player?.bubbleOpens ?? "card") === "island")
    readonly property bool mediaAtRest: IslandMediaState.enabled && IslandMediaState.engaged && !root.compactSizeClass
        && root.mediaRoom >= (root.vertical ? mediaBadge.implicitHeight : mediaBadge.lead + mediaBadge.badgeWidth + mediaBadge.gap)
    readonly property real mediaRoom: Math.max(0, root.availableWidth - Math.max(root.compactFloor,
        Math.min(root.compactCeiling, root.compactContentWidth + Math.round(29 * root.d * root.breathing)))
        - root.barPieceReserve)
    readonly property real mediaSlot: mediaInset.value
    IrisSpring {
        id: mediaInset
        surface: "island"; intent: "move"; minimum: 0; epsilon: 0.5
        to: root.mediaAtRest ? Math.min(root.mediaRoom, mediaBadge.reserve) : 0
    }'''),
    ('''    readonly property bool heartShown: !root.zoned || root.compactMode !== "idle" || !barZones.hasTime
    readonly property real heartTarget: !root.heartShown ? 0
        : Math.max(root.compactFloor, Math.min(root.compactCeiling, root.compactContentWidth + Math.round(29 * root.d * root.breathing)))''',
     '''    readonly property bool heartShown: !root.zoned || root.compactMode !== "idle" || !barZones.hasTime || root.mediaSlot > 0.5
    readonly property real heartTarget: !root.heartShown ? 0
        : Math.min(root.availableWidth, Math.max(root.compactFloor, Math.min(root.compactCeiling,
            root.compactContentWidth + Math.round(29 * root.d * root.breathing))) + root.mediaSlot)'''),
    ('''            root.compactContentWidth + Math.round(29 * root.d * root.breathing)) + root.barPieceReserve))''',
     '''            root.compactContentWidth + Math.round(29 * root.d * root.breathing)) + root.barPieceReserve + root.mediaSlot))'''),
    ('''    readonly property Item restingCover: IrisStyle.cluster && leftSatellite.shown''',
     '''    readonly property Item restingCover: root.mediaAtRest && mediaBadge.coverReady ? mediaBadge.artworkItem : IrisStyle.cluster && leftSatellite.shown'''),
    ('''        running: root.playing && !root.ytMusic
        onTriggered: root.player?.positionChanged()''',
     '''        running: !IslandMediaState.enabled && IrisPieces.independentMedia && root.visualExpanded
            && root.effectivePage === "media" && root.playing && !root.ytMusic
        onTriggered: root.player?.positionChanged()'''),
    ('''                width: Math.max(0, compactRow.laidWidth - compactRow.leadMargin - 15 * root.d - root.barPieceReserve - 2 * compactRow.wing)''',
     '''                    + root.mediaSlot
                width: Math.max(0, compactRow.laidWidth - compactRow.leadMargin - 15 * root.d - root.barPieceReserve - 2 * compactRow.wing - root.mediaSlot)'''),
    ('''                readonly property real boxWidth: Math.max(0, designFace.laidWidth - root.barPieceReserve)''',
     '''                    + root.mediaSlot
                readonly property real boxWidth: Math.max(0, designFace.laidWidth - root.barPieceReserve - root.mediaSlot)'''),
    ('''            IslandCompactColumn {
                id: compactColumn''',
     '''            IslandMediaBadge {
                id: mediaBadge
                vertical: root.vertical
                presented: root.visible && root.mediaAtRest && !root.visualExpanded && root.heartShown
                    && root.heartUncovered > 0.1
                lyricRoom: Math.max(0, root.mediaRoom - lead - badgeWidth - 2 * gap)
                settled: !mediaInset.running && !heartSpring.running && !restWidthSpring.running && !chassisSpring.running
                coverHidden: coverFlight.hides(artworkItem)
                opacity: (presented ? 1 : 0) * root.heartUncovered
                visible: opacity > 0 && root.mediaSlot > 0.5
                z: 2
                width: root.vertical ? parent.width : root.mediaSlot
                height: root.vertical ? root.mediaSlot : root.compactHeight
                x: root.vertical ? 0 : (root.zoned ? barZones.heartAlong : Math.max(0, (parent.width - chassis.restW) / 2))
                    + (root.piecesAtStart ? root.barPieceReserve : 0)
                y: root.vertical ? (root.piecesAtStart ? root.barPieceReserve : 0)
                    : Math.round((parent.height - height) / 2) + designFace.swellShift
                onActivated: if (presented && !IrisState.edit) root.openPage("media", true, null)
                Behavior on opacity { NumberAnimation { duration: IrisStyle.duration(160); easing.type: IrisStyle.feedbackEasing } }
            }

            IslandCompactColumn {
                id: compactColumn'''),
    ('''                height: root.zoned ? Math.round(root.heartLength) : parent.height - root.barPieceReserve
                y: root.zoned ? Math.round(barZones.heartAlong) : root.piecesAtStart ? root.barPieceReserve : 0''',
     '''                height: Math.max(0, (root.zoned ? Math.round(root.heartLength) : parent.height - root.barPieceReserve) - root.mediaSlot)
                y: (root.zoned ? Math.round(barZones.heartAlong) : root.piecesAtStart ? root.barPieceReserve : 0) + root.mediaSlot'''),
    ('''                            readonly property string designUrl: IrisDesign.skin("islandMedia")
                            source: mediaLoader.designUrl
                            sourceComponent: mediaLoader.designUrl.length > 0 ? null : engineMediaPage
                            onLoaded: if (mediaLoader.designUrl.length > 0) item.island = root''',
     '''                            readonly property string designUrl: IslandMediaState.enabled ? "" : IrisDesign.skin("islandMedia")
                            source: mediaLoader.designUrl
                            sourceComponent: IslandMediaState.enabled ? mediaCenter : mediaLoader.designUrl.length > 0 ? null : engineMediaPage
                            onLoaded: if (mediaLoader.designUrl.length > 0) item.island = root
                            Component {
                                id: mediaCenter
                                MediaCenter {
                                    island: root
                                    pageActive: mediaPage.current && root.visualExpanded
                                    availableHeight: Math.max(0, (root.targetScreen?.height ?? 720)
                                        - IrisFrame.safeInset("top", root.targetScreen?.name ?? "")
                                        - IrisFrame.safeInset("bottom", root.targetScreen?.name ?? "") - 3 * root.padding - root.compactHeight)
                                    plateRadius: IrisStyle.concentric(chassis.openRadius, root.padding, IrisStyle.radiusRow)
                                }
                            }'''),
    ('''                implicitHeight: root.effectivePage === "controls" ? controlsPage.implicitHeight''',
     '''                implicitHeight: Math.max(root.destinations.length > 1 ? destinationRail.implicitHeight + 2 : 0,
                    root.effectivePage === "controls" ? controlsPage.implicitHeight'''),
    ('''                        : desktopPage.implicitHeight''', '''                        : desktopPage.implicitHeight)'''),
    ('''    // Where a tap on the Island goes: what it shows, who is using the mic or screen, else the desktop page.
    readonly property string tapPage: IrisStyle.cluster
        ? (root.islandActivity.length > 0 || root.privacyLive ? "activity" : "desktop") : root.pageFor(root.primary)''',
     '''    readonly property bool controlsAvailable: Config.options?.iris?.modules?.controlCenter ?? true
    readonly property string openingPage: root.controlsAvailable && root.options?.openingPage === "controls" ? "controls" : "desktop"
    readonly property string compactActivity: ["media", "record", "timer", "task", "mic", "camera"].includes(root.compactMode)
        ? root.compactMode : ""
    readonly property Item compactActivityMark: root.vertical ? compactColumn.activityMark
        : root.compactActivity === "media" ? wingCover
        : root.faceTakes ? null
        : ({ record: recordMark, timer: root.nothingLook ? timerDot : timerRing, task: taskMark,
            mic: micMark, camera: cameraMark })[root.compactActivity] ?? null
    readonly property Item compactPrivacyMark: root.vertical ? compactColumn.privacyMark
        : root.faceTakes ? null : ({ idle: idlePrivacy, clock: clockPrivacy, record: recordPrivacy,
            timer: timerPrivacy, task: taskPrivacy })[root.compactMode] ?? null
    function hitMark(mark: Item, x: real, y: real): bool {
        if (!mark?.visible || mark.width < 1 || mark.height < 1) return false
        const p = mark.mapFromItem(compactPress, x, y)
        const pad = 5 * root.d
        return p.x >= -pad && p.x < mark.width + pad && p.y >= -pad && p.y < mark.height + pad
    }'''),
    ('''        const requested = root.page.length > 0 ? root.page : root.pageFor(root.primary)
        if (requested === "media" && !root.hasMedia) return root.pageFor(root.primary)
        if (requested === "activity" && !root.hasSystemActivity) return root.pageFor(root.primary)''',
     '''        const requested = root.page || root.openingPage
        if (requested === "media" && !root.mediaPageAvailable || requested === "activity" && !root.hasSystemActivity
                || requested === "controls" && !root.controlsAvailable) return root.openingPage'''),
    ('''        const visible = root.navItems.filter(kind => root.navAvailable(kind))''',
     '''        const visible = root.navItems.filter(kind => !root.destinations.some(destination => destination.page === kind) && root.navAvailable(kind))'''),
    ('''        if (kind === "controls") return root.controlsInIsland ? "controls" : ""''',
     '''        if (kind === "controls") return root.controlsAvailable ? "controls" : ""'''),
    ('''    readonly property var pageCycle: root.navEntries.filter(entry => (entry.page ?? "").length > 0).map(entry => entry.page)''',
     '''    readonly property var destinations: [
        { page: "desktop", label: "Overview", glyph: "space_dashboard", widgets: true },
        { page: "controls", label: "Quick controls", glyph: "tune", enabled: root.controlsAvailable },
        { page: "media", label: "Media Center", glyph: "music_note", optional: true, enabled: IslandMediaState.enabled }
    ].filter(destination => destination.enabled !== false)
    readonly property int destinationIndex: Math.max(0, root.destinations.findIndex(destination => destination.page === root.effectivePage))
    readonly property bool widgetNavVisible: root.destinations[root.destinationIndex].widgets === true
    readonly property var pageCycle: {
        const ordered = root.navItems.map(kind => root.navAvailable(kind) ? root.navPageOf(kind) : "").filter(Boolean)
        return ordered.concat(root.destinations.map(destination => destination.page).filter(page => !ordered.includes(page)))
    }'''),
    ('''        if (kind === "controls") {
            if (!root.controlsInIsland) root.openControlCenterFrom(chassis)
            else if (root.focusedOutput) GlobalStates.controlPanelOpen = true
            return
        }
        if (page.length > 0) { root.page = page; root.pinned = true; return }''',
     '''        if (page.length > 0) { root.selectPage(page); return }'''),
    ('''        if (next === "controls" && root.focusedOutput) GlobalStates.controlPanelOpen = true
        else root.page = next
        root.pinned = true''', '''        root.selectPage(next)'''),
    ('''    function openPage(nextPage: string, pin: bool, origin): void {''',
     '''    function selectPage(nextPage: string): void {
        root.page = nextPage
        root.pinned = true
        root.syncControlToggle()
    }
    function syncControlToggle(): void {
        if (root.page === "controls" && root.controlsInIsland && root.focusedOutput && IrisState.morphOwner !== "stage")
            GlobalStates.controlPanelOpen = true
    }
    function openPage(nextPage: string, pin: bool, origin): void {'''),
    ('''        root.expanded = true
    }
    property real pageOriginX''',
     '''        root.expanded = true
        if (pin) root.syncControlToggle()
    }
    property real pageOriginX'''),
    ('''    readonly property bool controlsInIsland: !IrisDesign.has("controlCenter") && String(Config.options?.iris?.controlCenter?.opens ?? "island") === "island"''',
     '''    readonly property bool controlsInIsland: root.controlsAvailable && !IrisDesign.has("controlCenter")
        && String(Config.options?.iris?.controlCenter?.opens ?? "island") === "island"'''),
    ('''        if (root.controlsInIsland) {
            root.openPage("controls", true, part ?? null)
            if (root.focusedOutput) GlobalStates.controlPanelOpen = true
            return
        }''',
     '''        if (!root.controlsAvailable) return
        if (root.controlsInIsland) {
            root.openPage("controls", true, part ?? null)
            return
        }'''),
    ('''    readonly property string trailingKind: root.trailing === "notifications" && (Notifications.list?.length ?? 0) === 0 ? "none" : root.trailing''',
     '''    // Keep a dragged or explicitly placed bubble, including its saved coordinates.
    readonly property string trailingKind: root.trailing === "controls" && (!root.controlsAvailable
        || root.controlsInIsland && (Config.options?.iris?.bubbles?.right?.place ?? "island") === "island")
        || root.trailing === "notifications" && (Notifications.list?.length ?? 0) === 0 ? "none" : root.trailing'''),
    ('''        if (!root.expanded && root.page === "controls" && root.focusedOutput && IrisState.morphOwner !== "stage")''',
     '''        if (!root.expanded && root.page === "controls" && root.controlsInIsland && root.focusedOutput && IrisState.morphOwner !== "stage")'''),
    ('''            if (root.tapPage === "desktop") root.openPage("desktop", false, null)''',
     '''            // Keep the compact indicators clickable while an activity is live.
            if (root.compactActivity.length === 0 && !root.privacyLive) root.openPage(root.openingPage, false, null)'''),
    ('''    function activatePiece(kind: string, part): void {
        if (IrisPieces.act''',
     '''    function activatePiece(kind: string, part): void {
        if (kind === "controls" && root.controlsInIsland) { root.openControlCenterFrom(part); return }
        if (IrisPieces.act'''),
    ('''                PrivacyMarks { Layout.alignment: Qt.AlignVCenter; spelled: true }
            }

            CompactRow {
                id: recordRow''',
     '''                PrivacyMarks { id: idlePrivacy; Layout.alignment: Qt.AlignVCenter; spelled: true }
            }

            CompactRow {
                id: recordRow'''),
    ('''                RecordDot { Layout.alignment: Qt.AlignVCenter; color: root.nothingLook ? IrisStyle.signal : IrisStyle.danger }''',
     '''                RecordDot { id: recordMark; Layout.alignment: Qt.AlignVCenter; color: root.nothingLook ? IrisStyle.signal : IrisStyle.danger }'''),
    ('''                PrivacyMarks { Layout.alignment: Qt.AlignVCenter; spelled: false }
            }

            CompactRow {
                id: timerRow''',
     '''                PrivacyMarks { id: recordPrivacy; Layout.alignment: Qt.AlignVCenter; spelled: false }
            }

            CompactRow {
                id: timerRow'''),
    ('''                // Apple's timer: a ring that empties as the time runs, the pause bars inside it once paused.
                Item {
                    visible: !root.nothingLook''',
     '''                // Apple's timer: a ring that empties as the time runs, the pause bars inside it once paused.
                Item {
                    id: timerRing
                    visible: !root.nothingLook'''),
    ('''                Item {
                    visible: root.nothingLook
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: Math.round(16 * root.d)''',
     '''                Item {
                    id: timerDot
                    visible: root.nothingLook
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: Math.round(16 * root.d)'''),
    ('''                PrivacyMarks { Layout.alignment: Qt.AlignVCenter; spelled: false }
            }

            CompactRow {
                id: taskRow''',
     '''                PrivacyMarks { id: timerPrivacy; Layout.alignment: Qt.AlignVCenter; spelled: false }
            }

            CompactRow {
                id: taskRow'''),
    ('''                readonly property real progress: Number(root.task?.progress ?? -1)
                Glyph {''', '''                readonly property real progress: Number(root.task?.progress ?? -1)
                Glyph {
                    id: taskMark'''),
    ('''                PrivacyMarks { Layout.alignment: Qt.AlignVCenter; spelled: false }
            }

            // A call:''',
     '''                PrivacyMarks { id: taskPrivacy; Layout.alignment: Qt.AlignVCenter; spelled: false }
            }

            // A call:'''),
    ('''                mode: "mic"
                Glyph {''', '''                mode: "mic"
                Glyph {
                    id: micMark'''),
    ('''                mode: "camera"
                Rectangle {''', '''                mode: "camera"
                Rectangle {
                    id: cameraMark'''),
    ('''                PrivacyMarks { Layout.alignment: Qt.AlignVCenter; spelled: true }
''', '''                PrivacyMarks { id: clockPrivacy; Layout.alignment: Qt.AlignVCenter; spelled: true }
'''),
    ('''                pressAndHoldInterval: 380
                QtObject {
                    id: islandGrip''', '''                pressAndHoldInterval: 380
                Glyph {
                    id: designActivityMark
                    visible: compactPress.enabled && !root.expanded && !root.vertical && root.faceTakes
                        && root.compactActivity.length > 0 && !root.compactActivityMark
                    x: Math.round(7 * root.d)
                    anchors.verticalCenter: parent.verticalCenter
                    text: ({ mic: "mic", camera: "videocam", record: "fiber_manual_record", timer: root.timerGlyph,
                        task: String(root.task?.glyph ?? "bolt") })[root.compactActivity] ?? ""
                    iconSize: Math.round(12 * root.d)
                    color: IrisStyle.text
                }
                QtObject {
                    id: islandGrip'''),
    ('''                        root.openPage(root.tapPage, true, null)''',
     '''                        const privacy = root.privacyLive && root.hitMark(root.compactPrivacyMark, mouse.x, mouse.y)
                        if (mediaBadge.presented && root.hitMark(mediaBadge, mouse.x, mouse.y)) {
                            mediaBadge.activated()
                            return
                        }
                        const activity = root.compactActivity.length > 0
                            && root.hitMark(root.compactActivityMark ?? designActivityMark, mouse.x, mouse.y)
                        root.openPage(privacy ? "activity" : activity ? root.pageFor(root.compactActivity) : root.openingPage, true, null)'''),
    ('''    readonly property real expandedWidth: Math.min(root.expandedRoom, Math.max(root.pageBodyWidth, root.navWidth + 2 * root.padding))''',
     '''    readonly property real expandedWidth: Math.min(
        Math.max(0, root.expandedRoom - (root.destinations.length > 1 ? destinationRail.implicitWidth - destinationRail.overlap : 0)),
        Math.max(root.pageBodyWidth, root.widgetNavVisible ? root.navWidth + 2 * root.padding : 0))'''),
    ('''        compactColumn.y, compactColumn.height].join()''',
     '''        compactColumn.y, compactColumn.height, destinationRail.x, destinationRail.y,
        destinationRail.width, destinationRail.height, destinationRail.visible, destinationRail.shoulderReach].join()'''),
    ('''        if (!root.clearStrip && !root.pods) out.push({ x: spanX - (root.cornerSide === "left" ? pastSide : 0),
            y: root.menubar && root.bottomEdge ? body.y + body.height - strip : body.y,
            width: spanW + pastSide, height: strip,''',
     '''        const inlineReach = extension.anchoredShape ? 0 : destinationRail.shoulderReach
        if (!root.clearStrip && !root.pods) out.push({ x: spanX - (root.cornerSide === "left" ? pastSide : 0)
                - (destinationRail.mirrored ? inlineReach : 0),
            y: root.menubar && root.bottomEdge ? body.y + body.height - strip : body.y,
            width: spanW + pastSide + inlineReach, height: strip,'''),
    ('''            out.push({ x: page.x - (root.vertical && !root.rightEdge ? sink : 0), y: page.y - (!root.vertical && !root.bottomEdge ? sink : 0),
                width: extension.width + (root.vertical ? sink : 0), height: extension.height + (root.vertical ? 0 : sink),''',
     '''            // The horizontal rail shares the page's shoulder instead of fusing a second rounded body into it.
            const railReach = destinationRail.shoulderReach
            out.push({ x: page.x - (root.vertical && !root.rightEdge ? sink : 0) - (destinationRail.mirrored ? railReach : 0),
                y: page.y - (!root.vertical && !root.bottomEdge ? sink : 0),
                width: extension.width + (root.vertical ? sink : 0) + railReach, height: extension.height + (root.vertical ? 0 : sink),'''),
    ('''        if (badgePill.visible) {
            const at = badgePill.mapToItem''',
     '''        if (root.vertical && destinationRail.visible) {
            const at = destinationRail.mapToItem(root.QsWindow.window?.contentItem, 0, 0)
            out.push({ x: at.x, y: at.y, width: destinationRail.width, height: destinationRail.height,
                radius: destinationRail.width / 2, paints: true, id: "islandDestinations",
                fuse: Math.min(IrisStyle.fuseDeep, Math.round(25 * root.d)), joins: "islandPage" })
        }
        if (badgePill.visible) {
            const at = badgePill.mapToItem'''),
    ('''        || leftSatellite.hovered || rightSatellite.hovered || auxiliarySatellite.hovered''',
     '''        || destinationHover.hovered || leftSatellite.hovered || rightSatellite.hovered || auxiliarySatellite.hovered'''),
    ('''        readonly property real targetWidth: root.extensionRole === "page" ? root.expandedWidth
            : extension.carded ? root.noticeWidth : Math.round(320 * root.d)
        readonly property real targetHeight: root.extensionRole === "page"
            ? (details.item?.implicitHeight ?? 0) + root.padding * 2
            : extension.carded ? root.noticeHeight : root.compactHeight''',
     '''        readonly property real targetWidth: root.extensionRole === "page" ? extensionWidth.value
            : extension.carded ? root.noticeWidth : Math.round(320 * root.d)
        readonly property real targetHeight: root.extensionRole === "page" ? extensionHeight.value
            : extension.carded ? root.noticeHeight : root.compactHeight
        IrisSpring {
            id: extensionWidth
            surface: "island"; intent: "move"; epsilon: 0.25
            to: root.expandedWidth
            animate: extension.anchoredShape && extension.presentation > 0.01
        }
        IrisSpring {
            id: extensionHeight
            surface: "island"; intent: "move"; epsilon: 0.25
            to: chassis.openHeightLive
            animate: extension.anchoredShape && extension.presentation > 0.01
        }'''),
    ('''    ClippingRectangle {
        id: extension''',
     '''    readonly property Item destinationHitItem: destinationRail.visible && destinationRail.enabled ? destinationRail : null

    IslandDestinationRail {
        id: destinationRail
        z: 1
        destinations: root.destinations
        currentIndex: root.destinationIndex
        mirrored: root.rightEdge || root.cornerSide === "right"
        readonly property real projection: (width - overlap) * IrisStyle.ramp(details.presentation, 0.52, 0.43)
        readonly property real shoulderReach: visible && !root.vertical ? projection : 0
        width: implicitWidth
        height: implicitHeight
        x: mirrored ? extension.x - projection : extension.x + extension.width - width + projection
        // Measure the visible panel, not the clip's extra overlap into the frame.
        readonly property real pageBleed: extension.anchoredShape && !root.vertical ? root.grownInset : 0
        readonly property real panelTop: extension.anchoredShape
            ? extension.y + (root.bottomEdge ? 0 : pageBleed) : chassis.y + chassis.topInset
        readonly property real panelHeight: extension.anchoredShape || root.vertical
            ? extension.height - pageBleed : chassis.bodyHeight
        y: Math.round(panelTop + (panelHeight - height) / 2)
        opacity: IrisStyle.ramp(details.presentation, 0.68, 0.27)
        visible: destinations.length > 1 && details.active && root.extensionRole === "page" && opacity > 0
            && extension.height > height + 2 * inset && extension.width > width
        enabled: root.expanded && opacity > 0.85
        onActivated: page => root.selectPage(page)
        HoverHandler { id: destinationHover }
    }

    ClippingRectangle {
        id: extension'''),
    ('''                        Loader {
                            id: controlsLoader
                            // Built once at idle (or on first use) and kept: building it on every open was the
                            // Control Center's whole opening cost.
                            property bool kept: false
                            property Timer warm: Timer {
                                running: GlobalStates.deferredPanelsReady && root.focusedOutput && !controlsLoader.kept
                                interval: 4000
                                onTriggered: controlsLoader.kept = true
                            }
                            onLoaded: controlsLoader.kept = true
                            Layout.fillWidth: true
                            Layout.preferredHeight: item?.implicitHeight ?? 0
                            active: controlsPage.resident || controlsLoader.kept
                            asynchronous: !controlsPage.current
                            visible: active
                            sourceComponent: IrisQuickPanel { width: controlsLoader.width; targetScreen: root.targetScreen; bodyRadius: chassis.openRadius; bodyInset: root.padding }
                        }''',
     '''                        Flickable {
                            id: controlsScroll
                            Layout.fillWidth: true
                            // A short output still exposes the entire editor and its notifications.
                            readonly property string output: root.targetScreen?.name ?? ""
                            Layout.preferredHeight: Math.min(contentHeight, Math.max(0, (root.targetScreen?.height ?? 720)
                                - IrisFrame.safeInset("top", output) - IrisFrame.safeInset("bottom", output) - 2 * root.padding
                                - root.compactHeight))
                            contentHeight: controlsLoader.item?.implicitHeight ?? 0
                            boundsBehavior: Flickable.StopAtBounds
                            interactive: contentHeight > height + 1
                            clip: interactive
                            Loader {
                                id: controlsLoader
                                property bool kept: false
                                property Timer warm: Timer {
                                    running: root.controlsAvailable && GlobalStates.deferredPanelsReady
                                        && root.focusedOutput && !controlsLoader.kept
                                    interval: 4000
                                    onTriggered: controlsLoader.kept = true
                                }
                                onLoaded: controlsLoader.kept = true
                                width: controlsScroll.width
                                height: item?.implicitHeight ?? 0
                                active: root.controlsAvailable && (controlsPage.resident || controlsLoader.kept)
                                asynchronous: !controlsPage.current
                                sourceComponent: IrisQuickPanel {
                                    targetScreen: root.targetScreen
                                    bodyRadius: chassis.openRadius
                                    bodyInset: root.padding
                                    acceptsPickerRequests: controlsPage.current && root.expanded && root.focusedOutput
                                        && !(GlobalStates.controlPanelOpen && (!root.controlsInIsland || IrisState.morphOwner === "stage"))
                                    onDismiss: root.expanded = false
                                }
                            }
                        }'''),
    ('''                    active: root.navUrl.length > 0
                    visible: designNav.active''',
     '''                    active: root.navUrl.length > 0 && root.widgetNavVisible
                    visible: designNav.active'''),
    ('''                    visible: root.navUrl.length === 0''',
     '''                    visible: root.navUrl.length === 0 && root.widgetNavVisible'''),
], port_import=False)
patch("bar/IrisBar.qml", [
    ('''            const open = IrisState.bubbleCard?.kind === "media"
            if (action === "close"''', '''            const open = IrisState.bubbleCard?.kind === "media"
            if (!IrisPieces.independentMedia && action !== "close") return
            if (action === "close"'''),
    ('''            if (!IrisPieces.cardIds.includes(kind)) return "Unknown card"''',
     '''            if (!IrisPieces.cardIds.includes(kind) || kind === "media" && !IrisPieces.independentMedia) return "Unknown card"'''),
    ('''                    enabled: barWindow.expanded
                    onActivated: islandLoader.item.expanded = false''',
     '''                    enabled: barWindow.expanded && !(controlCentreLoader.item?.morphOpen ?? false)
                    onActivated: islandLoader.item.expanded = false'''),
    ('''if ([extensionInput, menuStartInput, menuEndInput].some(item => inside(item, mouse.x, mouse.y))) return''',
     '''if ([extensionInput, destinationInput, menuStartInput, menuEndInput].some(item => inside(item, mouse.x, mouse.y))) return'''),
    ('''                    Region { item: extensionInput }''',
     '''                    Region { item: extensionInput }
                    Region { item: destinationInput }'''),
    ('''                Item {
                    id: menuStartInput''',
     '''                Item {
                    id: destinationInput
                    readonly property Item rail: islandLoader.item?.destinationHitItem ?? null
                    x: islandLoader.x + (rail?.x ?? 0)
                    y: islandLoader.y + (rail?.y ?? 0)
                    width: rail?.width ?? 0
                    height: rail?.height ?? 0
                }
                Item {
                    id: menuStartInput'''),
], port_import=False)
patch("bar/island/IslandCompactColumn.qml", [
    ('''        timer: timerStack, task: taskStack, edit: editStack })[column.mode] ?? clockStack''',
     '''        timer: timerStack, task: taskStack, mic: privacyStack, camera: privacyStack, edit: editStack })[column.mode] ?? clockStack
    readonly property Item activityMark: ({ media: mediaMark, record: recordMark, timer: timerMark,
        task: taskMark, mic: privacyIcon, camera: privacyIcon })[column.mode] ?? null
    readonly property Item privacyMark: ({ idle: clockPrivacy, clock: clockPrivacy, record: recordPrivacy,
        timer: timerPrivacy, task: taskPrivacy })[column.mode] ?? null'''),
    ('''        PrivacyMarks { anchors.horizontalCenter: parent.horizontalCenter; spelled: false; quietToo: true }
    }

    Stack {
        id: mediaStack''', '''        PrivacyMarks { id: clockPrivacy; anchors.horizontalCenter: parent.horizontalCenter; spelled: false; quietToo: true }
    }

    Stack {
        id: mediaStack'''),
    ('''        IrisArtwork {
            anchors.horizontalCenter''', '''        IrisArtwork {
            id: mediaMark
            anchors.horizontalCenter'''),
    ('''        RecordDot { anchors.horizontalCenter''', '''        RecordDot { id: recordMark; anchors.horizontalCenter'''),
    ('''        PrivacyMarks { anchors.horizontalCenter: parent.horizontalCenter; spelled: false; quietToo: true }
    }

    Stack {
        id: timerStack''', '''        PrivacyMarks { id: recordPrivacy; anchors.horizontalCenter: parent.horizontalCenter; spelled: false; quietToo: true }
    }

    Stack {
        id: timerStack'''),
    ('''        modes: "timer"
        Glyph {''', '''        modes: "timer"
        Glyph {
            id: timerMark'''),
    ('''        PrivacyMarks { anchors.horizontalCenter: parent.horizontalCenter; spelled: false; quietToo: true }
    }

    Stack {
        id: taskStack''', '''        PrivacyMarks { id: timerPrivacy; anchors.horizontalCenter: parent.horizontalCenter; spelled: false; quietToo: true }
    }

    Stack {
        id: taskStack'''),
    ('''        modes: "task"
        Glyph {''', '''        modes: "task"
        Glyph {
            id: taskMark'''),
    ('''        PrivacyMarks { anchors.horizontalCenter: parent.horizontalCenter; spelled: false; quietToo: true }
    }

    Stack {
        id: editStack''', '''        PrivacyMarks { id: taskPrivacy; anchors.horizontalCenter: parent.horizontalCenter; spelled: false; quietToo: true }
    }

    Stack {
        id: privacyStack
        modes: "mic camera"
        Glyph {
            id: privacyIcon
            anchors.horizontalCenter: parent.horizontalCenter
            text: column.mode === "camera" ? "videocam" : "mic"
            iconSize: Math.round(17 * column.d)
            color: IrisStyle.identity.green
        }
        Figure {
            text: column.island.micElapsed
            visible: column.island.micLive
            color: IrisStyle.identity.green
        }
    }

    Stack {
        id: editStack'''),
], port_import=False)
patch("control/IrisQuickPanel.qml", [
    ('''    readonly property bool editing: IrisState.controlEdit''',
     '''    signal dismiss()
    property bool acceptsPickerRequests: true
    readonly property bool editing: IrisState.controlEdit'''),
    ('''                removeZone: library''',
     '''                removeZone: library
                acceptsPickerRequests: root.acceptsPickerRequests
                onDismiss: root.dismiss()'''),
    ('''visible: root.picker === "network" }''',
     '''visible: root.picker === "network"; onDismiss: root.dismiss() }'''),
    ('''                    onClicked: {
                        GlobalStates.controlPanelOpen = false
                        const p = settingsButton.mapToItem(null, 0, 0)''',
     '''                    onClicked: {
                        const p = settingsButton.mapToItem(null, 0, 0)'''),
    ('''                        IrisState.morphOwner = "control"
                        GlobalStates.openSettings()''',
     '''                        IrisState.morphOwner = "control"
                        root.dismiss()
                        GlobalStates.openSettings()'''),
    ('''                        GlobalStates.controlPanelOpen = false
                        Quickshell.execDetached''', '''                        root.dismiss()
                        Quickshell.execDetached'''),
    ('''onClicked: { GlobalStates.controlPanelOpen = false; GlobalStates.sessionOpen = true }''',
     '''onClicked: { root.dismiss(); GlobalStates.sessionOpen = true }'''),
], port_import=False)
patch("control/IrisControlCenter.qml", [
    ('''    Shortcut { sequence: "Escape"; onActivated: GlobalStates.controlPanelOpen = false }''',
     '''    Shortcut { sequence: "Escape"; enabled: root.morphOpen; onActivated: GlobalStates.controlPanelOpen = false }'''),
    ('''                sourceComponent: IrisQuickPanel { targetScreen: root.screenData; bodyRadius: root.baseRadius; bodyInset: root.contentPadding }''',
     '''                sourceComponent: IrisQuickPanel {
                    targetScreen: root.screenData
                    bodyRadius: root.baseRadius
                    bodyInset: root.contentPadding
                    acceptsPickerRequests: root.morphOpen
                    onDismiss: GlobalStates.controlPanelOpen = false
                }'''),
], port_import=False)
patch("control/IrisControlGrid.qml", [
    ('''    property string picker: ""
    function takePickerRequest(): void {
        const wanted''', '''    signal dismiss()
    property string picker: ""
    property bool acceptsPickerRequests: true
    onAcceptsPickerRequestsChanged: if (acceptsPickerRequests) takePickerRequest()
    function takePickerRequest(): void {
        if (!root.acceptsPickerRequests) return
        const wanted'''),
    ('''                RecorderStatus.toggle()
                if (!ctl.recording) GlobalStates.controlPanelOpen = false''',
     '''                if (!ctl.recording) root.dismiss()
                RecorderStatus.toggle()'''),
    ('''if (ctl.moduleId === "snip" || ctl.moduleId === "colorPicker") GlobalStates.controlPanelOpen = false''',
     '''if (ctl.moduleId === "snip" || ctl.moduleId === "colorPicker") root.dismiss()'''),
], port_import=False)
patch("components/IrisNetworkList.qml", [
    ('''    // Its rows' corner:''', '''    signal dismiss()
    // Its rows' corner:'''),
    ('''                    Network.openPublicWifiPortal()
                    GlobalStates.controlPanelOpen = false''',
     '''                    Network.openPublicWifiPortal()
                    root.dismiss()'''),
    ('''            AppLauncher.launchNetworkSettings(Network.ethernet)
            GlobalStates.controlPanelOpen = false''',
     '''            AppLauncher.launchNetworkSettings(Network.ethernet)
            root.dismiss()'''),
], port_import=False)
patch("stage/IrisCardContent.qml", [
    ('''            IrisNetworkList {''', '''            IrisNetworkList {
                onDismiss: GlobalStates.controlPanelOpen = false'''),
], port_import=False)
patch("stage/IrisStage.qml", [
    ('''    readonly property bool mediaKept: (Config.options?.iris?.player?.cardPinned ?? false)''',
     '''    readonly property bool independentMedia: IrisPieces.independentMedia
    onIndependentMediaChanged: {
        if (!root.independentMedia && IrisState.bubbleCard?.kind === "media") root.closeCard()
    }
    readonly property bool mediaKept: root.independentMedia && (Config.options?.iris?.player?.cardPinned ?? false)'''),
], port_import=False)
patch("services/MprisController.qml", [
    ('''\t\tconst trackLength = player.length ?? 0;''',
     '''\t\t// Without mpris:length Quickshell returns the playhead, not the duration.
\t\tconst trackLength = player.lengthSupported ? (player.length ?? 0) : 0;'''),
    ('''list.find(p => (p.dbusName ?? "").toLowerCase().includes(key) || (p.identity ?? "").toLowerCase().includes(key))''',
     '''list.find(p => (p?.dbusName ?? "").toLowerCase().includes(key) || (p?.identity ?? "").toLowerCase().includes(key))'''),
], root=payload, port_import=False)
patch("services/LyricsService.qml", [
    ('''    property var lyricsLines: []''', '''    property var lyricsLines: []
    readonly property bool matchesActiveTrack: root._publishedTrackKey !== "" && root._publishedTrackKey === root._snapshot().key
    property var _results: new Map()
    property string _runningCacheKey: ""
    function _remember(status: string, lines: var): void {
        const key = root._runningCacheKey;
        if (!key || (status !== "ok" && status !== "not_found")) return;
        if (root._results.size >= 24) root._results.delete(root._results.keys().next().value);
        root._results.set(key, { status, lines, until: Date.now() + (status === "ok" ? 3600000 : 300000) });
    }'''),
    ('''        const duration = MprisController.lengthOf(player);
        const key''', '''        const duration = MprisController.lengthOf(player);
        const url = String(player?.metadata?.["xesam:url"] ?? "");
        const localFile = url.toLowerCase().startsWith("file://") ? url : "";
        const key'''),
    ('''            player?.uniqueId ?? 0,
            title,''', '''            player?.uniqueId ?? 0,
            String(player?.metadata?.["mpris:trackid"] ?? ""),
            localFile,
            title,'''),
    ('''            album: album,
            duration: duration
        };''', '''            album: album,
            duration: duration,
            localFile: localFile,
            cacheKey: localFile ? "" : JSON.stringify([title, artist, album, Math.floor(duration)])
        };'''),
    ('''        if (!snapshot.title || !snapshot.artist) {''',
     '''        const cached = root._results.get(snapshot.cacheKey);
        if (cached && cached.until > Date.now()) {
            root._pendingRequest = null;
            if (lyricsProc.running) lyricsProc.running = false;
            if (cached.status === "ok") root._publishSuccess(requestId, cached.lines);
            else root._publishFailure(requestId, cached.status);
            return;
        }
        if (!snapshot.localFile && (!snapshot.title || !snapshot.artist)) {'''),
    ('''        if (!Network.online) {
            root._pendingRequest = null;
            root._latestTrackKey = "";
            root._publishFailure(requestId, "offline");
            return;
        }

''', ""),
    ('''    Connections {
        target: Network
        function onOnlineChanged() {
            if (Network.online && root.status === "offline") root.scheduleRefresh()
        }
    }

    onActiveChanged: root.scheduleRefresh()''', '''    function _retryUnavailable(): void {
        if (root.status === "offline" || root.status === "error") {
            root._latestTrackKey = "";
            root.scheduleRefresh();
        }
    }

    Connections {
        target: Network
        function onEffectiveConnectivityChanged() {
            if (root.active) root._retryUnavailable();
        }
    }

    onActiveChanged: {
        if (root.active && (root.status === "offline" || root.status === "error"))
            root._retryUnavailable();
        else
            root.scheduleRefresh();
    }'''),
    ('''            duration: snapshot.duration
        };''', '''            duration: snapshot.duration,
            localFile: snapshot.localFile,
            cacheKey: snapshot.cacheKey
        };'''),
    ('''        lyricsProc.command = [
            `${Directories.scriptsPath}/lib/accel-run`,
            "lyrics",''', '''        root._runningCacheKey = request.cacheKey;
        const accel = Quickshell.shellPath("ryokuPort/bin/inir-accel");
        const args = ['''),
    ('''        lyricsProc.running = true;
    }''', '''        lyricsProc.command = request.localFile
            ? ["/usr/bin/python3", `${Directories.scriptsPath}/lyrics/lyrics.py`, "--sidecar",
                request.localFile, accel, ...args]
            : [accel, "lyrics", ...args];
        lyricsProc.running = true;
    }'''),
    ('''                if (raw.length === 0)
                    return;''', '''                if (raw.length === 0) {
                    root._publishFailure(root._runningRequestId, "error");
                    return;
                }'''),
    ('''                        console.log("LyricsService: unparseable lyrics output:", raw.slice(0, 200));
                    return;''', '''                        console.log("LyricsService: unparseable lyrics output:", raw.slice(0, 200));
                    root._publishFailure(root._runningRequestId, "error");
                    return;'''),
    ('''                    root._publishFailure(requestId,
                        payload.status === "no_info" ? "no_info"
                            : payload.status === "error" ? "error" : "not_found");''',
     '''                    root._remember(payload.status, []);
                    const status = payload.status === "error" && Network.effectiveConnectivity === "none"
                        ? "offline" : payload.status;
                    root._publishFailure(requestId, ["no_info", "error", "offline"].includes(status) ? status : "not_found");'''),
    ('''                root._publishSuccess(requestId, lines);''',
     '''                root._remember("ok", lines);
                root._publishSuccess(requestId, lines);'''),
    ('''            root._runningTrackKey = "";
            Qt.callLater''', '''            root._runningTrackKey = "";
            root._runningCacheKey = "";
            Qt.callLater'''),
], root=payload, port_import=False)
patch("IrisConfigSchema.qml", [
    ('''    property JsonObject player: JsonObject {
        property bool roundCover: false''', '''    property JsonObject player: JsonObject {
        property bool islandCenter: true
        property bool islandMotion: true
        property bool islandColors: true
        property bool islandProgress: true
        property bool islandLyrics: false
        property bool roundCover: false'''),
    ('        property int pageWidth: 440\n',
     '        property string openingPage: "desktop"\n        property int pageWidth: 440\n'),
], port_import=False)
patch("settings/IrisOptions.qml", [
    ('''        { section: "bar", group: "Live activities", label: "Music", description: "The song takes the Island while it plays, or the bubble beside it.", path: "iris.bar.activities.media", kind: "switch", fallback: true, keywords: ["music", "song", "player", "media", "now playing", "música"] },
''', ""),
    (''',{label:"Music",value:"media",glyph:"music_note"}''', ""),
    (''', media: "Music" })[IrisStyle.islandActivityOrder''', ''' })[IrisStyle.islandActivityOrder'''),
    ('''        { section: "player", group: "Bubble", label: "Media bubble opens"''',
     '''        { section: "player", group: "Media Center", label: "Media Center in the Island", description: "Add the Media Center to the Island and open it from the compact playback indicator.", path: "iris.player.islandCenter", kind: "switch", fallback: true, keywords: ["music", "mídia", "ilha", "player"] },
        { section: "player", group: "Media Center", label: "Independent media bubble", description: "Keep the original media bubble available with or without the Island integration.", path: "iris.bubbles.extras.media.enable", kind: "switch", fallback: false },
        { section: "player", group: "Media Center", label: "Compact playback animation", description: "Animate the playback indicator while music is playing.", path: "iris.player.islandMotion", kind: "switch", fallback: true, visibleWhen: "iris.player.islandCenter" },
        { section: "player", group: "Media Center", label: "Album artwork colours", description: "Tint the compact media indicator from the cover art.", path: "iris.player.islandColors", kind: "switch", fallback: true, visibleWhen: "iris.player.islandCenter" },
        { section: "player", group: "Media Center", label: "Compact playback progress", description: "Draw a progress line when the player provides a position and duration.", path: "iris.player.islandProgress", kind: "switch", fallback: true, visibleWhen: "iris.player.islandCenter" },
        { section: "player", group: "Media Center", label: "Synced lyrics in the compact Island", description: "Make room for the current line when timed lyrics are available.", path: "iris.player.islandLyrics", kind: "switch", fallback: false, visibleWhen: "iris.player.islandCenter" },
        { section: "player", group: "Bubble", label: "Media bubble opens"'''),
    ('''        { target: "island", group: "Pages", label: "Page width"''',
     '''        { target: "island", group: "Pages", label: "Opening page", description: "Choose the page opened by clicking the Island. Activity indicators still open their own pages.", path: "iris.bar.openingPage", kind: "choice", fallback: "desktop", showIf: () => Config.options?.iris?.modules?.controlCenter ?? true, choices: [{label:"Overview",value:"desktop",glyph:"space_dashboard"},{label:"Quick controls",value:"controls",glyph:"tune"}] },
        { target: "island", group: "Pages", label: "Page width"'''),
    ('''What the open Island's navigation row offers, in the order you switch them on. Pages come first; scroll over the row, or swipe sideways anywhere on the open Island, to move between them.''',
     '''Arrange the widget row and the order of pages when scrolling or swiping. Use the side icons for Overview and Quick controls.'''),
    ('''The Island itself becomes the Control Center, or a panel hangs from it.''',
     '''Quick controls stay in the Island. Choose A panel to also use the independent controls bubble and open its own panel from shortcuts.'''),
], port_import=False)
patch("style/IrisStyle.qml", [
    ('''    readonly property var islandActivityKinds: ["record", "timer", "task", "camera", "call", "media"]''',
     '''    readonly property var islandActivityKinds: ["record", "timer", "task", "camera", "call"]'''),
], port_import=False)
notifications = Path(sys.argv[2]).parent / "notifications"
for overlay in ("service", "integration", "privacy"):
    runpy.run_path(str(notifications / (overlay + ".py")))["apply"](payload, patch)
runpy.run_path(str(notifications.parent / "app-menu.py"))["apply"](payload, patch)
for overlay in ("voice-bubble", "voice-island"):
    runpy.run_path(str(notifications.parent / (overlay + ".py")))["apply"](payload, patch)
runpy.run_path(str(notifications.parent / "polkit-island.py"))["apply"](payload, patch)

patch("session/IrisSessionScreen.qml", [
    ('            case "reboot": Session.reboot(); break',
     '''            case "reboot": Session.reboot(); break
            case "gaming": IrisGamingBoot.request(); break'''),
    ('''                    { id: "logout", icon: "logout", label: Translation.tr("Log Out"), confirm: true }
                ]''',
     '''                    { id: "logout", icon: "logout", label: Translation.tr("Log Out"), confirm: true }
                ].concat(IrisGamingBoot.available && !IrisGamingBoot.busy
                    ? [{ id: "gaming", icon: "sports_esports", label: Translation.tr("Restart in Gaming mode (EAC)"), confirm: true }]
                    : [])'''),
    ('''                    const action = stage.actions[index]
                    stage.focusIndex = index''',
     '''                    const action = stage.actions[index]
                    if (!action) return
                    stage.focusIndex = index'''),
    ('''                    stage.focusIndex = index
                    window.runAction(stage.actions[index].id)''',
     '''                    const action = stage.actions[index]
                    if (!action) return
                    stage.focusIndex = index
                    window.runAction(action.id)'''),
    ('''                        stage.trigger(stage.focusIndex)
                    } else {''',
     '''                        if (!event.isAutoRepeat) stage.trigger(stage.focusIndex)
                    } else {'''),
    ('''                                width: Math.round(76 * stage.d)
                                height: disc.height''',
     '''                                readonly property bool gaming: action.modelData.id === "gaming"
                                width: Math.round((action.gaming ? 116 : 76) * stage.d)
                                height: disc.height'''),
    ('''                                    width: parent.width
                                    height: width''',
     '''                                    width: Math.round(76 * stage.d)
                                    height: width'''),
    ('''                                    text: action.armed ? Translation.tr("Confirm") : action.modelData.label''',
     '''                                    width: action.gaming ? action.width : implicitWidth
                                    horizontalAlignment: Text.AlignHCenter
                                    wrapMode: action.gaming ? Text.WordWrap : Text.NoWrap
                                    text: action.armed ? Translation.tr("Confirm") : action.modelData.label'''),
    ('''                        text: stage.pendingAction
                            ? Translation.tr("Press %1 again to continue").arg(stage.pendingAction.label)
                            : Translation.tr("Up %1").arg(DateTime.uptime)''',
     '''                        Layout.maximumWidth: Math.max(1, stage.width - 32 * stage.d)
                        wrapMode: Text.WordWrap
                        horizontalAlignment: Text.AlignHCenter
                        text: stage.pending === "gaming"
                            ? Translation.tr("Confirm to boot into Gaming mode once. Your default boot will not change.")
                            : stage.pendingAction
                                ? Translation.tr("Press %1 again to continue").arg(stage.pendingAction.label)
                                : Translation.tr("Up %1").arg(DateTime.uptime)'''),
    ('''                Loader {
                    anchors.fill: parent
                    active: stage.scene.length > 0''',
     '''                IrisText {
                    z: 1
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 26 * stage.d
                    width: Math.max(1, Math.min(implicitWidth, stage.width - 32 * stage.d))
                    visible: IrisGamingBoot.kernel.length > 0
                    opacity: window.presentationShown ? 1 : 0
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                    color: IrisStyle.onSceneSecondary
                    font.pixelSize: IrisStyle.typeLabel
                    text: {
                        const kernel = Translation.tr("Kernel: %1").arg(IrisGamingBoot.kernel)
                        if (IrisGamingBoot.active)
                            return kernel + " · " + Translation.tr("Gaming mode (EAC) active")
                        if (IrisGamingBoot.availability === "ready")
                            return kernel + " · " + Translation.tr("Gaming mode (EAC) inactive")
                        if (IrisGamingBoot.availability === "unavailable")
                            return kernel + " · " + Translation.tr("Gaming mode (EAC) unavailable")
                        return kernel
                    }
                }

                Loader {
                    anchors.fill: parent
                    active: stage.scene.length > 0'''),
])

hotspot_toggle = Path("modules/common/models/quickToggles/HotspotToggle.qml")
hotspot_source = Path(sys.argv[2]).parents[1] / hotspot_toggle
(payload / hotspot_toggle).write_text(re.sub(r"(?m)^import inir(?=\.|\s)", "import qs", hotspot_source.read_text()))

# One lookup for both original and ported Style-X labels; the shared Ryoku
# catalog remains the fallback for strings common to other surfaces.
port_lookup = re.compile(r"\b(?:qsTr|(?:Ui|RyokuUi)\.I18n\.tr)\(")
for view in (payload / "ryokuPort").glob("Iris*.qml"):
    original = view.read_text()
    localized = port_lookup.sub("Translation.tr(", original)
    if original == localized:
        continue
    if "import qs.services\n" not in localized:
        localized = re.sub(r"(?m)^(import QtQuick[^\n]*\n)", r"\1import qs.services\n", localized, count=1)
    view.write_text(localized)

# Keep upstream translations untouched in the checkouts. The staged primary
# catalog takes precedence over both the upstream plugin and shared catalogs.
locale_dir = Path(sys.argv[2])
catalog = payload / "translations/pt_BR.json"
localized = json.loads(catalog.read_text())
for source in ("desktop", "options", "port", "shortcuts", "prism", "organization", "vitals", "recording", "quick-apps", "weather", "media", "notifications", "privacy", "window-privacy", "app-menu", "voice-bubble", "voice-island", "voxtype", "orbit", "gaming-boot"):
    localized.update(json.loads((locale_dir / (source + ".json")).read_text()))
catalog.write_text(json.dumps(localized, ensure_ascii=False, sort_keys=True, indent=2) + "\n")
PY

# The Dock/Surround join is painted by the existing field variants, not a second QML surface.
qsb_bin=$(command -v qsb6 || command -v qsb || printf '%s\n' /usr/lib/qt6/bin/qsb)
[[ -x "$qsb_bin" ]] || fail 'Qt 6 Shader Tools (qsb) are required to build the Style-X chassis'
field="$payload/$family_destination/field/IrisField"
for variant in Plain Glow Leak Streak; do
  defines=()
  [[ $variant == Plain ]] || defines=(-D "FIELD_${variant^^}")
  "$qsb_bin" --qt6 "${defines[@]}" -o "$field$variant.frag.qsb" "$field.frag"
done

# Normalize generated and source mtimes so identical checkouts give the same payload.
epoch=$(stat -c %Y -- "$base/VERSION")
find "$payload" -exec touch -h -d "@$epoch" -- {} +

# Stage beside the destination for a same-filesystem rename. A racing caller must not be overwritten.
mv -nT -- "$payload" "$target"
[[ ! -e "$payload" ]] || fail "destination already exists: $target"
printf '%s\n' "$target"
