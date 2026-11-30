#!/bin/bash
# Produce an auditable first-use/TTY recovery toolset. This never writes system paths.
set -euo pipefail
umask 022
if (( $# != 2 )) || [[ $1 == --help ]]; then
    echo 'Uso: stage-style-x-offline-tools.sh SHA DIRETÓRIO_NOVO'
    echo 'Confira o SHA antes de instalar a ferramenta de recuperação como administrador.'
    [[ ${1:-} == --help ]]; exit
fi
(( EUID != 0 )) || { echo 'Execute a preparação como usuário, não como root.' >&2; exit 1; }
export GIT_NO_REPLACE_OBJECTS=1 GIT_NO_LAZY_FETCH=1 GIT_ATTR_NOSYSTEM=1
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
revision=$(git -C "$root" rev-parse --verify --end-of-options "$1^{commit}")
out=$(realpath -m -- "$2")
source=release/repo/style-x-pilot
names=(code-zero-update code_zero_platform.py offline_update.py update_history.py user_config.py)
staging=$(mktemp -d -- "$(dirname -- "$out")/.code-zero-tools.XXXXXXXX")
trap 'rm -rf -- "$staging"' EXIT
for file in "${names[@]}" alpm-transaction.c; do
    git -C "$root" show "$revision:$source/$file" > "$staging/$file"
done
read -ra alpm <<< "$(pkg-config --cflags --libs libalpm)"
cc -std=c11 -O2 -Wall -Wextra -Werror "$staging/alpm-transaction.c" -o "$staging/alpm-transaction" "${alpm[@]}"
rm -- "$staging/alpm-transaction.c"
chmod 755 "$staging" "$staging/code-zero-update" "$staging/alpm-transaction"
printf '%s\n' "$revision" > "$staging/REVISION"
(cd "$staging"; sha256sum "${names[@]}" alpm-transaction REVISION > SHA256SUMS)
mv -T --no-clobber -- "$staging" "$out"
[[ ! -e $staging ]] || { echo "O diretório de saída já existe: $out" >&2; exit 1; }
printf '%s\n' "$out"
