#!/usr/bin/env bash
set -euo pipefail
umask 077

readonly repo=raellv7a-pixel/Code-Zero
readonly remote="https://github.com/$repo.git"
readonly branch=refs/heads/code-zero/shell
readonly package=ryoku-style-x-pilot
readonly fingerprint=E8837C21F19B66BCBE2101CB4953581BDC44A140

usage() {
  cat <<'EOF'
Usage: publish-style-x.sh [--publish [--reuse DIR]] COMMIT NOTES_FILE

Build and sign the native pilot and any packages pinned for the selected release.
Without --publish this only produces local artifacts. Use --publish --reuse
with the printed artifact directory to publish or retry without rebuilding.

RYOKU_STYLE_X_INIR       local iNiR checkout (default: ../iNiR beside Code-Zero)
RYOKU_STYLE_X_INIR_HUB   local Hub checkout (default: local/inir-hub in Code-Zero)
SRCDEST                 optional persistent makepkg download cache (default: temporary,
                        seeded from available pinned files in local/style-x-inputs)
CODE_ZERO_RELEASE_GNUPGHOME         default: ~/.local/share/code-zero/release-gnupg
EOF
}

die() { printf '%s: %s\n' "${0##*/}" "$*" >&2; exit 1; }
log() { printf '%s: %s\n' "${0##*/}" "$*" >&2; }

publish=false
reuse=
while (( $# )); do
  case $1 in
    --publish) publish=true; shift ;;
    --reuse)
      (( $# >= 2 )) && [[ -n $2 ]] || die '--reuse requires an artifact directory'
      reuse=$2; shift 2 ;;
    --help|-h) usage; exit 0 ;;
    --) shift; break ;;
    -*) die "unknown option: $1" ;;
    *) break ;;
  esac
done
(( $# == 2 )) || { usage >&2; exit 2; }
[[ -z $reuse || $publish == true ]] || die '--reuse requires --publish'
[[ $EUID -ne 0 ]] || die 'run as the release maintainer, not root'
notes_file=$2
[[ -f $notes_file ]] || die "not a notes file: $notes_file"

unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
export GIT_NO_REPLACE_OBJECTS=1 GIT_NO_LAZY_FETCH=1 LC_ALL=C
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
revision=$(git -C "$root" rev-parse --verify --end-of-options "$1^{commit}") || die "not a local commit: $1"
[[ $revision =~ ^[0-9a-f]{40}$ ]] || die 'expected a full GitHub SHA-1 revision'

scratch=$(mktemp -d -- /tmp/code-zero-style-x.XXXXXXXX)
worktree=$scratch/worktree
cleanup() {
  if [[ -e $worktree/.git ]] && ! git -C "$root" worktree remove --force -- "$worktree"; then
    log "could not detach temporary worktree; retained $scratch for cleanup"
    return
  fi
  rm -rf -- "$scratch"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

checkout_revision() (
  [[ -e $worktree/.git ]] && return 0
  # The outer scratch directory is private. Git's file modes must be suitable for a system package.
  umask 022
  git -C "$root" -c core.autocrlf=false -c core.symlinks=true -c core.sparseCheckout=false \
    worktree add --detach -- "$worktree" "$revision" || die 'could not check out the selected revision'
)

python3 - "$notes_file" "$scratch/notes" <<'PY' || die 'invalid release notes'
from pathlib import Path
import sys

try:
    with Path(sys.argv[1]).open('rb') as source:
        raw = source.read(24001)  # Even all-CRLF text cannot use more than twice the LF limit.
    text = raw.decode('utf-8').replace('\r\n', '\n')
    data = text.encode('utf-8')
    if not text.strip() or len(data) > 12000:
        raise ValueError('notes must contain text and use at most 12000 UTF-8 bytes')
    if any((ord(ch) < 32 and ch not in '\n\t') or 127 <= ord(ch) < 160 for ch in text):
        raise ValueError('notes must be plain text with LF or CRLF line endings')
    Path(sys.argv[2]).write_bytes(data)
except (OSError, ValueError) as error:
    sys.exit(str(error))
PY

mkdir -- "$scratch/verify"
verify_gpg=(gpg --no-options --homedir "$scratch/verify" --batch --no-tty)
git -C "$root" show "$revision:release/repo/style-x-pilot/release-key.asc" > "$scratch/release-key.asc" ||
  die 'selected commit does not contain the pilot public release key'
"${verify_gpg[@]}" --import "$scratch/release-key.asc" || die 'could not import the committed public release key'
key_ids=$("${verify_gpg[@]}" --with-colons --list-keys) || die 'could not inspect the committed public release key'
awk -F: -v key="$fingerprint" '
    $1 == "pub" { pubs++; primary = 1 }
    $1 == "fpr" && primary { if ($10 == key) pinned = 1; primary = 0 }
    END { exit (pubs != 1 || !pinned) }
' <<< "$key_ids" || die "committed public key must contain only $fingerprint"

shopt -s nullglob
mkdir -- "$scratch/assets"
if [[ -n $reuse ]]; then
  reuse=$(realpath -e -- "$reuse") || die 'artifact directory does not exist'
  old_packages=("$reuse/$package-"*.pkg.tar.zst)
  (( ${#old_packages[@]} == 1 )) || die "expected one $package package in $reuse"
  for asset in "${old_packages[0]}" "${old_packages[0]}.sig" "$reuse/code-zero.asc" \
    "$reuse"/{ryoku-shell,ryoku-rashin,ryotunes,ryoku-hub,ryoku-desktop-hyprland}-*.pkg.tar.zst \
    "$reuse"/{ryoku-shell,ryoku-rashin,ryotunes,ryoku-hub,ryoku-desktop-hyprland}-*.pkg.tar.zst.sig; do
    [[ -f $asset ]] || die "missing artifact: $asset"
    cp -- "$asset" "$scratch/assets/"
  done
else
  keyhome=${CODE_ZERO_RELEASE_GNUPGHOME:-"$HOME/.local/share/code-zero/release-gnupg"}
  [[ -d $keyhome ]] || die "missing dedicated signing home: $keyhome"
  gpg_sign=(gpg --no-options --homedir "$keyhome" --batch --no-tty --pinentry-mode ask
            --local-user "$fingerprint" --digest-algo SHA256)
  arch=$(uname -m)
  [[ $arch == x86_64 || $arch == aarch64 ]] || die "unsupported build architecture: $arch"
  inir=$(realpath -e -- "${RYOKU_STYLE_X_INIR:-$root/../iNiR}") || die 'set RYOKU_STYLE_X_INIR to the local pinned iNiR checkout'
  hub=$(realpath -e -- "${RYOKU_STYLE_X_INIR_HUB:-$root/local/inir-hub}") || die 'set RYOKU_STYLE_X_INIR_HUB to the local pinned Hub checkout'
  srcdest=${SRCDEST:-$scratch/downloads}
  mkdir -p -- "$srcdest"
  srcdest=$(realpath -e -- "$srcdest")

  log "building $revision for $arch"
  checkout_revision
  if [[ -z ${SRCDEST:-} ]]; then
    # Seed only files pinned by this revision; makepkg downloads any missing sources.
    while read -r platform hash filename _; do
      [[ $platform == any || $platform == "$arch" ]] || continue
      [[ $filename =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && $hash =~ ^[0-9a-f]{64}$ ]] ||
        die 'invalid Style-X source pin'
      input=$root/local/style-x-inputs/$filename
      if [[ -f $input ]] && printf '%s  %s\n' "$hash" "$input" | sha256sum --check --status; then
        cp -- "$input" "$srcdest/"
      fi
    done < "$worktree/release/repo/style-x-inputs.tsv"
  fi
  mkdir -- "$scratch/build"
  (
    umask 022
    cd -- "$worktree/release/repo/style-x-pilot" || exit 1
    export RYOKU_STYLE_X_INIR="$inir" RYOKU_STYLE_X_INIR_HUB="$hub" SRCDEST="$srcdest"
    export BUILDDIR="$scratch/build" PKGDEST="$scratch/assets" LOGDEST="$scratch" SRCPKGDEST="$scratch"
    makepkg --nosign --nodeps
  ) || die 'makepkg did not build the pilot from the selected revision'
fi

packages=("$scratch/assets/$package-"*.pkg.tar.zst)
(( ${#packages[@]} == 1 )) || die "expected exactly one .pkg.tar.zst for $package"
pkg=${packages[0]}
name=${pkg##*/}
[[ $name =~ ^ryoku-style-x-pilot-([0-9]+(\.[0-9]+)+-[0-9]+)-(x86_64|aarch64)\.pkg\.tar\.zst$ ]] || die "unexpected package filename: $name"
version=${BASH_REMATCH[1]}
package_arch=${BASH_REMATCH[3]}
[[ -n $reuse || $arch == "$package_arch" ]] || die 'package architecture does not match the build host'
tag=style-x-$version
bsdtar -xOf "$pkg" .PKGINFO > "$scratch/pkginfo" || die 'cannot extract .PKGINFO from the package'
awk -F ' = ' -v name="$package" -v version="$version" -v arch="$package_arch" '
    $1 == "pkgname" { names++; if ($2 != name) bad = 1 }
    $1 == "pkgver"  { versions++; if ($2 != version) bad = 1 }
    $1 == "arch"    { arches++; if ($2 != arch) bad = 1 }
    END { exit (bad || names != 1 || versions != 1 || arches != 1) }
' "$scratch/pkginfo" || die 'package metadata does not match the release filename'

# Additional packages are pinned in the selected commit. Keep desktop
# components separate in the manifest so pre-Quick Apps helpers can bootstrap.
app_plan=$(git -C "$root" show "$revision:release/repo/style-x-pilot/$version.apps.tsv" 2>/dev/null || true)
app_assets=()
app_packages='{}'
component_packages='{}'
while read -r app app_version extra; do
  [[ -n $app ]] || continue
  group=app_packages
  case $app in
    ryoku-rashin) recipe=release/packages/ryoku-rashin ;;
    ryotunes) recipe=release/repo/style-x-music ;;
    ryoku-hub|ryoku-desktop-hyprland) recipe=release/packages/$app; group=component_packages ;;
    *) die "unsupported Style-X app: $app" ;;
  esac
  [[ $package_arch == x86_64 && -z $extra && $app_version =~ ^1:([0-9]+(\.[0-9]+)+(\.[A-Za-z0-9]+)*)-[0-9]+$ ]] ||
    die "invalid version or architecture for $app"
  app_pkgver=${BASH_REMATCH[1]}
  jq -e --arg app "$app" 'has($app) | not' <<< "${!group}" >/dev/null || die "duplicate package: $app"
  app_name=$app-${app_version#*:}-$package_arch.pkg.tar.zst
  app_pkg=$scratch/assets/$app_name
  if [[ -z $reuse ]]; then
    (
      umask 022
      cd -- "$worktree/$recipe" || exit 1
      export RYOKU_PKGVER="$app_pkgver" BUILDDIR="$scratch/build" PKGDEST="$scratch/assets" SRCDEST="$srcdest"
      for source in "$root/local/ryotunes-1.2.7-1-x86_64.pkg.tar.zst" "$root/local/ryotunes-1.2.7.tar.gz"; do
        if [[ $app == ryotunes && -f $source && ! -e "$srcdest/${source##*/}" ]]; then cp -- "$source" "$srcdest/"; fi
      done
      makepkg --nosign --nodeps
    ) || die "makepkg did not build $app from the selected revision"
    mv -- "$scratch/assets/$app-$app_version-$package_arch.pkg.tar.zst" "$app_pkg" ||
      die "could not normalize $app archive name"
  fi
  bsdtar -xOf "$app_pkg" .PKGINFO > "$scratch/app-pkginfo" || die "cannot extract $app .PKGINFO"
  awk -F ' = ' -v name="$app" -v version="$app_version" -v arch="$package_arch" '
    $1 == "pkgname" { names++; if ($2 != name) bad = 1 }
    $1 == "pkgver"  { versions++; if ($2 != version) bad = 1 }
    $1 == "arch"    { arches++; if ($2 != arch) bad = 1 }
    END { exit (bad || names != 1 || versions != 1 || arches != 1) }
  ' "$scratch/app-pkginfo" || die "$app package metadata does not match the release"
  app_hash=$(sha256sum < "$app_pkg")
  printf -v "$group" '%s' "$(jq -c --arg app "$app" --arg name "$app_name" --arg version "$app_version" \
    --arg sha256 "${app_hash%% *}" --argjson size "$(stat -c '%s' -- "$app_pkg")" \
    '. + {($app):{$name,$version,$sha256,$size}}' <<< "${!group}")"
  app_assets+=("$app_pkg" "$app_pkg.sig")
done <<< "$app_plan"

shell_min=$(awk -F ' = ' '$1 == "depend" && sub(/^ryoku-shell>=/, "", $2) { print $2 }' "$scratch/pkginfo")
shell_assets=()
companion=null
shell_pkgs=("$scratch/assets"/ryoku-shell-*.pkg.tar.zst)
if [[ -n $shell_min && -z $app_plan ]]; then
  [[ $package_arch == x86_64 && $shell_min =~ ^1:([A-Za-z0-9.]+)-([0-9]+)$ ]] ||
    die 'invalid ryoku-shell companion version or architecture'
  shell_pkgver=${BASH_REMATCH[1]}
  shell_pkgrel=${BASH_REMATCH[2]}
  shell_name=ryoku-shell-$shell_pkgver-$shell_pkgrel-$package_arch.pkg.tar.zst
  shell_pkg=$scratch/assets/$shell_name
  if [[ -z $reuse ]]; then
    (
      umask 022
      cd -- "$worktree/release/packages/ryoku-shell" || exit 1
      export RYOKU_PKGVER="$shell_pkgver" BUILDDIR="$scratch/build" PKGDEST="$scratch/assets"
      makepkg --nosign
    ) || die 'makepkg did not build the ryoku-shell companion from the selected revision'
    # makepkg includes the epoch in the filename. Keep the epoch in .PKGINFO
    # but omit the colon in the GitHub asset name.
    mv -- "$scratch/assets/ryoku-shell-$shell_min-$package_arch.pkg.tar.zst" "$shell_pkg" ||
      die 'could not normalize the companion archive name'
    shell_pkgs=("$scratch/assets"/ryoku-shell-*.pkg.tar.zst)
  fi
  (( ${#shell_pkgs[@]} == 1 )) && [[ ${shell_pkgs[0]} == "$shell_pkg" ]] ||
    die "expected exactly one companion package: $shell_name"
  bsdtar -xOf "$shell_pkg" .PKGINFO > "$scratch/shell-pkginfo" || die 'cannot extract companion .PKGINFO'
  awk -F ' = ' -v version="$shell_min" -v arch="$package_arch" '
    $1 == "pkgname" { names++; if ($2 != "ryoku-shell") bad = 1 }
    $1 == "pkgver" { versions++; if ($2 != version) bad = 1 }
    $1 == "arch" { arches++; if ($2 != arch) bad = 1 }
    $1 == "provides" && $2 == "ryoku-shell-recording-profile=1" { profile++ }
    END { exit (bad || names != 1 || versions != 1 || arches != 1 || profile != 1) }
  ' "$scratch/shell-pkginfo" || die 'companion metadata does not satisfy the pilot'
  shell_hash=$(sha256sum < "$shell_pkg")
  companion=$(jq -cn --arg name "$shell_name" --arg sha256 "${shell_hash%% *}" --arg version "$shell_min" \
    --argjson size "$(stat -c '%s' -- "$shell_pkg")" '{$name, $sha256, $version, $size}')
  shell_assets=("$shell_pkg" "$shell_pkg.sig")
elif (( ${#shell_pkgs[@]} )); then
  die 'unexpected ryoku-shell companion'
fi

pkg_hash=$(sha256sum < "$pkg")
pkg_size=$(stat -c '%s' -- "$pkg")
jq -cnS --arg package "$package" --arg version "$version" --arg tag "$tag" \
  --arg revision "$revision" --rawfile notes "$scratch/notes" --arg arch "$package_arch" \
  --arg name "$name" --arg sha256 "${pkg_hash%% *}" --argjson size "$pkg_size" \
  --argjson companion "$companion" --argjson apps "$app_packages" --argjson components "$component_packages" \
  '{schema:1, $package, $version, $tag, $revision, $notes, assets:{($arch):{$name, $sha256, $size}}}
    | if $companion == null then . else . + {companion:{($arch):$companion}} end
    | if $apps == {} then . else . + {apps:{($arch):$apps}} end
    | if $components == {} then . else . + {components:{($arch):$components}} end' \
  > "$scratch/manifest.json"
manifest=$scratch/assets/code-zero.asc
if [[ -z $reuse ]]; then
  "${gpg_sign[@]}" --output "$pkg.sig" --detach-sign "$pkg" || die 'could not sign package'
  if (( ${#shell_assets[@]} )); then
    "${gpg_sign[@]}" --output "$shell_pkg.sig" --detach-sign "$shell_pkg" || die 'could not sign companion'
  fi
  for ((i=0; i<${#app_assets[@]}; i+=2)); do
    "${gpg_sign[@]}" --output "${app_assets[i+1]}" --detach-sign "${app_assets[i]}" || die 'could not sign app'
  done
  "${gpg_sign[@]}" --output "$manifest" --clearsign "$scratch/manifest.json" || die 'could not sign manifest'
fi

verify_signature() {
  local label=$1 status
  shift
  status=$("${verify_gpg[@]}" --status-fd 1 "$@") || die "invalid $label signature"
  awk -v key="$fingerprint" '
    $1 == "[GNUPG:]" && $2 == "VALIDSIG" { count++; if ($3 == key || $NF == key) pinned = 1 }
    $1 == "[GNUPG:]" && $2 ~ /^(BADSIG|ERRSIG|EXPSIG|EXPKEYSIG|REVKEYSIG|KEYREVOKED|KEYEXPIRED|SIGEXPIRED)$/ { bad = 1 }
    END { exit (bad || count != 1 || !pinned) }
  ' <<< "$status" || die "$label was not signed by $fingerprint"
}
verify_signature package --verify "$pkg.sig" "$pkg"
if (( ${#shell_assets[@]} )); then
  verify_signature companion --verify "$shell_pkg.sig" "$shell_pkg"
fi
for ((i=0; i<${#app_assets[@]}; i+=2)); do
  verify_signature app --verify "${app_assets[i+1]}" "${app_assets[i]}"
done
IFS= read -r manifest_header < "$manifest" &&
  [[ $manifest_header == '-----BEGIN PGP SIGNED MESSAGE-----' ]] &&
  [[ $(tail -n 1 -- "$manifest") == '-----END PGP SIGNATURE-----' ]] ||
  die 'code-zero.asc is not a clear-signed message'
verify_signature manifest --output "$scratch/manifest.verified" --decrypt "$manifest"
cmp -s -- "$scratch/manifest.json" "$scratch/manifest.verified" || die 'signed manifest does not match the selected commit, notes and package'
assets=("$manifest" "$pkg" "$pkg.sig" "${shell_assets[@]}" "${app_assets[@]}")
asset_names=("${assets[@]##*/}")
if [[ -z $reuse ]]; then
  out=${XDG_STATE_HOME:-$HOME/.local/state}/code-zero/style-x-releases
  mkdir -p -- "$out"
  out=$(realpath -e -- "$out")
  reuse=$(mktemp -d -- "$out/$tag.XXXXXXXX")
  cp -- "${assets[@]}" "$reuse/"
fi
printf 'Tag: %s\nRevision: %s\nArtifacts: %s\n' "$tag" "$revision" "$reuse"
if [[ $publish == false ]]; then
  printf 'Status: signed locally; not published\n'
  exit 0
fi

export GH_PROMPT_DISABLED=1 GIT_TERMINAL_PROMPT=0
host_repo=github.com/$repo
release_fields=databaseId,tagName,targetCommitish,isDraft,isPrerelease,body,url
release_view() { gh release view "$tag" --repo "$host_repo" --json "$release_fields"; }

assert_tag_target() {
  local ref="refs/tags/$tag" refs target
  refs=$(git ls-remote --tags -- "$remote" "$ref" "$ref^{}") || die 'cannot read the remote tag'
  if [[ -z $refs ]]; then
    [[ ${1:-} != required ]] || die "published release is missing its Git tag: $tag"
    return
  fi
  target=$(awk -v ref="$ref" '$2 == ref { direct=$1 } $2 == ref "^{}" { peeled=$1 } END { print (peeled ? peeled : direct) }' <<< "$refs")
  [[ $target == "$revision" ]] || die "remote tag $tag already points to $target, not $revision"
}

push_revision() {
  log "pushing $revision to $branch"
  checkout_revision
  git -C "$worktree" -c credential.helper= -c 'credential.https://github.com.helper=!gh auth git-credential' \
    push --no-follow-tags --no-signed --recurse-submodules=no "$remote" "$revision:$branch" ||
    die "non-force push to $branch failed; signed artifacts are unchanged"
}

validate_release() {
  jq -e --arg tag "$tag" --arg revision "$revision" --rawfile notes "$scratch/notes" '
      def trim: gsub("^\\s+|\\s+$"; "");
      .tagName == $tag and .targetCommitish == $revision and .isPrerelease == false and
      ((.body // "" | trim) == ($notes | trim)) and (.isDraft | type == "boolean") and
      (.databaseId | type == "number")
  ' <<< "$release" >/dev/null || die 'existing release does not match this tag, commit and notes; nothing will be overwritten'
  release_id=$(jq -r '.databaseId' <<< "$release")
}

inspect_assets() {
  local remote_assets asset filename row expected digest id
  missing=()
  remote_assets=$(gh api --hostname github.com --paginate --slurp "repos/$repo/releases/$release_id/assets?per_page=100" | jq -ce 'add') ||
    die 'could not read release assets; retry with --reuse'
  jq -e --args 'all(.[]; .name as $name | $ARGS.positional | index($name) != null)' -- "${asset_names[@]}" \
    <<< "$remote_assets" >/dev/null || die 'release contains unexpected assets; nothing will be overwritten'
  for asset in "${assets[@]}"; do
    filename=${asset##*/}
    row=$(jq -ce --arg name "$filename" 'map(select(.name == $name))' <<< "$remote_assets")
    if [[ $row == '[]' ]]; then
      missing+=("$asset")
      continue
    fi
    expected=$(stat -c '%s' -- "$asset")
    jq -e --argjson size "$expected" 'length == 1 and .[0].state == "uploaded" and .[0].size == $size' \
      <<< "$row" >/dev/null || die "remote asset $filename is incomplete or differs; inspect the draft manually"
    digest=$(jq -r '.[0].digest // empty' <<< "$row")
    if [[ -n $digest ]]; then
      expected=$(sha256sum < "$asset")
      [[ $digest == "sha256:${expected%% *}" ]] || die "remote asset $filename differs; nothing will be overwritten"
      continue
    fi
    id=$(jq -er '.[0].id | numbers' <<< "$row")
    gh api --hostname github.com -H 'Accept: application/octet-stream' "repos/$repo/releases/assets/$id" > "$scratch/downloaded" ||
      die "could not verify remote asset $filename; retry with --reuse"
    cmp -s -- "$asset" "$scratch/downloaded" || die "remote asset $filename differs; nothing will be overwritten"
  done
}

assert_tag_target
if ! release=$(release_view 2> "$scratch/release-error"); then
  error=$(< "$scratch/release-error")
  [[ $error == 'release not found' ]] || die "could not look up $tag: $error"
  release=
fi
pushed=false
if [[ -z $release ]]; then
  push_revision
  gh release create "$tag" --repo "$host_repo" --target "$revision" --title "Style-X $version" \
    --notes-file "$scratch/notes" --draft --latest=false >/dev/null || die 'could not create release draft; retry with --reuse'
  release=$(release_view) || die 'could not read the release draft; retry with --reuse'
  pushed=true
fi
validate_release
inspect_assets
if [[ $(jq -r '.isDraft' <<< "$release") == false ]]; then
  (( ${#missing[@]} == 0 )) || die 'published release is missing assets; it will not be modified'
  assert_tag_target required
  printf 'Status: already published\nURL: %s\n' "$(jq -r '.url' <<< "$release")"
  exit 0
fi
[[ $pushed == true ]] || push_revision
if (( ${#missing[@]} )); then
  gh release upload "$tag" --repo "$host_repo" "${missing[@]}" || die 'asset upload failed; draft retained, retry with --reuse'
  inspect_assets
fi
(( ${#missing[@]} == 0 )) || die 'draft is missing assets; retry with --reuse'
assert_tag_target
if latest=$(gh release view --repo "$host_repo" --json tagName --jq .tagName 2> "$scratch/latest-error"); then
  if [[ $latest =~ ^style-x-([0-9]+(\.[0-9]+)+-[0-9]+)$ ]]; then
    (( $(vercmp "$version" "${BASH_REMATCH[1]}") > 0 )) ||
      die "$tag is not newer than the current release $latest"
  fi
else
  latest_error=$(< "$scratch/latest-error")
  [[ $latest_error == 'release not found' ]] || die "could not read the latest release: $latest_error"
fi
published=$(gh api --hostname github.com --method PATCH "repos/$repo/releases/$release_id" \
  -F draft=false -f make_latest=true) || die 'could not publish draft; retry with --reuse'
jq -e --arg tag "$tag" '.draft == false and .tag_name == $tag' <<< "$published" >/dev/null || die 'GitHub did not confirm publication'
assert_tag_target required
printf 'Status: published\nURL: %s\n' "$(jq -r '.html_url' <<< "$published")"
