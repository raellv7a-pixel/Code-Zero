#!/bin/bash
# Build once from a reviewed commit; take the same .czupdate to the Lab and target.
set -euo pipefail
umask 022

usage() {
    echo 'Uso: build-style-x-development.sh SHA BASELINE.json SAÍDA.czupdate NOTAS [PACOTE...]'
    echo 'BASELINE.json é o plano da instalação alvo, por exemplo release/repo/platform/1.0.9-5.json.'
    echo 'Padrão: ryoku-style-x-pilot e ryoku-shell. RYOKU_STYLE_X_INIR, RYOKU_STYLE_X_INIR_HUB e SRCDEST usam apenas caches locais.'
    echo 'Para instalar o mesmo arquivo depois da homologação: code-zero-update local-plan ARQUIVO; pkexec /usr/bin/code-zero-update local-install ARQUIVO SHA256 PLANO.'
}

[[ ${1:-} != --help ]] || { usage; exit 0; }
(( $# >= 4 )) || { usage >&2; exit 2; }
(( EUID != 0 )) || { echo 'Execute a compilação como usuário, não como root.' >&2; exit 2; }
export GIT_NO_REPLACE_OBJECTS=1 GIT_NO_LAZY_FETCH=1 GOPROXY=off GOSUMDB=off
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
revision=$(git -C "$root" rev-parse --verify --end-of-options "$1^{commit}")
baseline=$(realpath -e -- "$2")
output=$(realpath -m -- "$3")
notes=$4
shift 4
if (( $# == 0 )); then set -- ryoku-shell ryoku-style-x-pilot; fi
[[ ! -e $output ]] || { echo "Inexistência exigida: $output" >&2; exit 1; }
export RYOKU_STYLE_X_INIR=$(realpath -e -- "${RYOKU_STYLE_X_INIR:-$root/../iNiR}")
export RYOKU_STYLE_X_INIR_HUB=$(realpath -e -- "${RYOKU_STYLE_X_INIR_HUB:-$root/local/inir-hub}")
export SRCDEST=$(realpath -e -- "${SRCDEST:-$root/local/style-x-inputs}")
export RYOKU_STYLE_X_BRIDGE=0
arch=$(uname -m)
scratch=$(mktemp -d /tmp/code-zero-dev.XXXXXXXX)
checkout=$scratch/revision
cleanup() {
    if [[ -e $checkout/.git ]]; then git -C "$root" worktree remove --force -- "$checkout"; fi
    rm -rf -- "$scratch"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Makepkg sees the same recipes as official distribution, with no version edits.
git -C "$root" -c core.autocrlf=false -c core.symlinks=true worktree add --detach -- "$checkout" "$revision"
mkdir -- "$scratch/packages" "$scratch/build"
export PKGDEST=$scratch/packages BUILDDIR=$scratch/build
packages=()
for package in "$@"; do
    case "$package" in
        ryoku-style-x-pilot)
            recipe=release/repo/style-x-pilot
            while read -r platform digest name _; do
                [[ $platform == any || $platform == "$arch" ]] || continue
                (cd -- "$SRCDEST" && printf '%s  %s\n' "$digest" "$name" | sha256sum --check --status) || {
                    printf 'Fonte local ausente ou incorreta: %s/%s\n' "$SRCDEST" "$name" >&2; exit 1;
                }
            done < "$checkout/release/repo/style-x-inputs.tsv"
            ;;
        ryoku-shell|ryoku-desktop|ryoku-desktop-hyprland) recipe=release/packages/$package ;;
        *) printf 'Receita de desenvolvimento não reconhecida: %s\n' "$package" >&2; exit 2 ;;
    esac
    version=$(jq -er --arg name "$package" --arg arch "$arch" \
        '[.packages[] | select(.package == $name and (.arch == $arch or .arch == "any"))] | select(length == 1) | .[0].version' "$baseline")
    stem=${version#*:}
    export RYOKU_PKGVER=${stem%-*}
    # Fakeroot emulates package ownership; real chown is invalid in the user namespace.
    FAKEROOTDONTTRYCHOWN=1 bwrap --unshare-net --bind / / --dev-bind /dev /dev --proc /proc --die-with-parent \
        --chdir "$checkout/$recipe" makepkg --holdver --nosign --nodeps >&2
    from="$scratch/packages/$package-$version-$arch.pkg.tar.zst"
    to="$scratch/packages/$package-$stem-$arch.pkg.tar.zst"
    [[ $from == "$to" ]] || mv -- "$from" "$to"
    [[ -f $to ]] || { printf 'A receita de %s não corresponde à versão instalada %s.\n' "$package" "$version" >&2; exit 1; }
    packages+=("$to")
done
helper=$checkout/release/repo/style-x-pilot/code-zero-update
signer=()
if [[ -n ${CODE_ZERO_DEVELOPMENT_KEY:-} ]]; then signer=(--key "$CODE_ZERO_DEVELOPMENT_KEY"); fi
exec_args=(local-pack --development --revision "$revision" "${signer[@]}" -- "$output" "$notes" "${packages[@]}")
"$helper" "${exec_args[@]}"
