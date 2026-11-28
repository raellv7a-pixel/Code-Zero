#!/usr/bin/env bash
# Real PolicyKit and systemd acceptance on a disposable Arch desktop guest.
set -euo pipefail

marker='Code Zero Style-X Auth QA'
media=/run/style-x-auth-qa
unit=ryoku-shell.service
helper=/usr/bin/code-zero-update
policy=/usr/share/polkit-1/actions/org.codezero.stylex.update.policy
action=org.codezero.stylex.update

fail() { printf '%s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
Host (as an ordinary user; all four archives need adjacent .sig files):
  bash style-x-auth-vm.sh launch DESKTOP.qcow2 OVMF_VARS.fd QA_PUBLIC.asc \
      OLD_PILOT.pkg.tar.zst OLD_SHELL.pkg.tar.zst NEW_PILOT.pkg.tar.zst NEW_SHELL.pkg.tar.zst

Use a bootable Arch/Code-Zero desktop image with the fixture dependencies already
installed and known guest administrator credentials. Use a disposable signer and
its public certificate; no production signing key, host service or network is
used. The base image and firmware variables are not modified.

In the guest, as root:
  mkdir -p /run/style-x-auth-qa
  mount -o ro,nodev,nosuid,noexec /dev/disk/by-label/CZAUTH /run/style-x-auth-qa
  bash /run/style-x-auth-qa/run.sh baseline

Log out/in inside the guest if it already had a different shell daemon running
when you installed the baseline. Leave the guest session running for the upgrade.

In a terminal launched by the guest compositor, as DESKTOP_USER (not sudo):
  bash /run/style-x-auth-qa/run.sh snapshot

In the guest, as root:
  bash /run/style-x-auth-qa/run.sh upgrade
  bash /run/style-x-auth-qa/run.sh deny DESKTOP_USER

Back in the same guest desktop terminal, as DESKTOP_USER:
  bash /run/style-x-auth-qa/run.sh authorize cancel  # dismiss the PolicyKit dialog
  bash /run/style-x-auth-qa/run.sh authorize allow   # authenticate as a guest admin
  bash /run/style-x-auth-qa/run.sh restart

Expected: inactive authorization denied (127), dismissal distinguished (126),
authenticated helper runs and reaches the offline manifest fetch, and the exact
nonblocking systemd restart replaces the old daemon with the new package binary
without restarting the compositor. Shut down the guest to discard its overlay.
EOF
}

launch() (
    (( $# == 7 )) || { usage >&2; exit 2; }
    (( EUID != 0 )) || fail 'Launch QEMU as an ordinary user.'
    local disk vars public tmp fw archive name
    disk=$(realpath -e -- "$1")
    vars=$(realpath -e -- "$2")
    public=$(realpath -e -- "$3")
    fw=/usr/share/edk2/x64/OVMF_CODE.4m.fd
    [[ -r /dev/kvm && -w /dev/kvm && -r $fw && -r $disk && -r $vars && -r $public ]] ||
        fail 'KVM, OVMF firmware, disk, variables or public certificate unavailable.'
    shift 3
    tmp=$(mktemp -d /tmp/style-x-auth-vm.XXXXXXXX)
    trap 'rm -rf -- "$tmp"' EXIT
    qemu-img create -q -f qcow2 -F qcow2 -b "$disk" "$tmp/guest.qcow2"
    cp -- "$vars" "$tmp/vars.fd"
    # FAT media allows exact input files without exposing a host directory to the VM.
    local size=33554432
    for archive in "$@"; do
        size=$((size + $(stat -Lc %s -- "$archive") + $(stat -Lc %s -- "$archive.sig")))
    done
    truncate -s "$size" "$tmp/media.img"
    mkfs.fat -n CZAUTH "$tmp/media.img" >/dev/null
    mcopy -i "$tmp/media.img" -- "${BASH_SOURCE[0]}" ::/run.sh
    mcopy -i "$tmp/media.img" -- "$public" ::/qa.asc
    for name in old-pilot old-shell new-pilot new-shell; do
        archive=$1
        shift
        mcopy -i "$tmp/media.img" -- "$archive" "::/$name.pkg.tar.zst"
        mcopy -i "$tmp/media.img" -- "$archive.sig" "::/$name.pkg.tar.zst.sig"
    done
    qemu-system-x86_64 -machine q35,accel=kvm -cpu host -smp 4 -m 6144 \
        -nodefaults -nic none -monitor none -smbios "type=1,product=$marker" \
        -drive "if=pflash,format=raw,readonly=on,file=$fw" \
        -drive "if=pflash,format=raw,file=$tmp/vars.fd" \
        -drive "if=none,id=guest,format=qcow2,file=$tmp/guest.qcow2" \
        -device virtio-blk-pci,drive=guest,bootindex=1 \
        -drive "if=none,id=fixtures,format=raw,readonly=on,file=$tmp/media.img" \
        -device virtio-blk-pci,drive=fixtures -device virtio-vga \
        -device qemu-xhci -device usb-kbd -device usb-tablet -display gtk \
        -serial "file:$tmp/serial.log" || { tail -30 "$tmp/serial.log" >&2; exit 1; }
)

require_guest() {
    [[ $(< /sys/class/dmi/id/product_name) == "$marker" &&
       $(findmnt -no LABEL --mountpoint "$media") == CZAUTH ]] ||
        fail 'This command must run inside the harness VM with its fixture disk mounted.'
    for device in /sys/class/net/*; do
        [[ ${device##*/} == lo ]] || fail 'The authorization VM must have no NIC.'
    done
}

install_fixtures() (
    (( EUID == 0 )) || fail 'Install the fixtures as guest root.'
    local phase=$1 tmp key pilot shell
    pilot=$media/$phase-pilot.pkg.tar.zst
    shell=$media/$phase-shell.pkg.tar.zst
    [[ $(pacman -Qp -- "$pilot") == 'ryoku-style-x-pilot '* &&
       $(pacman -Qp -- "$shell") == 'ryoku-shell '* ]] || fail 'Unexpected package names.'
    tmp=$(mktemp -d /run/style-x-auth-keys.XXXXXXXX)
    trap 'rm -rf -- "$tmp"' EXIT
    chmod 755 "$tmp"
    mkdir -m 700 "$tmp/gnupg"
    key=$(gpg --batch --no-options --homedir "$tmp/gnupg" --with-colons --show-keys "$media/qa.asc" |
        awk -F: '$1 == "pub" { primary = 1 } $1 == "fpr" && primary { print $10; primary = 0 }')
    [[ $key =~ ^[0-9A-F]{40}$ ]] || fail 'Expected one QA public certificate.'
    pacman-key --gpgdir "$tmp/gnupg" --init
    pacman-key --gpgdir "$tmp/gnupg" --add "$media/qa.asc"
    pacman-key --gpgdir "$tmp/gnupg" --lsign-key "$key"
    printf '[options]\nArchitecture = auto\nSigLevel = Required\nLocalFileSigLevel = Required\nGPGDir = %s/gnupg\n' \
        "$tmp" > "$tmp/pacman.conf"
    pacman --config "$tmp/pacman.conf" -U --noconfirm -- "$pilot" "$shell"
    [[ $(pacman -Q ryoku-style-x-pilot ryoku-shell) == "$(pacman -Qp -- "$pilot" "$shell")" ]] ||
        fail 'The guest database did not record the exact fixtures.'
    [[ $(pacman -Qqo -- "$helper") == ryoku-style-x-pilot &&
       $(pacman -Qqo -- "$policy") == ryoku-style-x-pilot ]] || fail 'Wrong helper or policy owner.'
)

check_policy() {
    local info
    info=$(LC_ALL=C pkaction --action-id "$action" --verbose)
    grep -Eq 'implicit any:[[:space:]]+no$' <<< "$info" &&
        grep -Eq 'implicit inactive:[[:space:]]+no$' <<< "$info" &&
        grep -Eq 'implicit active:[[:space:]]+auth_admin$' <<< "$info" &&
        grep -Fq "org.freedesktop.policykit.exec.path -> $helper" <<< "$info" ||
        fail "Unexpected installed PolicyKit action: $info"
}

probe_args() {
    local package version
    read -r package version < <(pacman -Qp -- "$media/new-pilot.pkg.tar.zst")
    [[ $package == ryoku-style-x-pilot && $version =~ ^[0-9.]+-[0-9]+$ ]] || fail 'Invalid pilot fixture.'
    probe=("$helper" install "style-x-$version" "$(printf '%064d' 0)")
}

deny() {
    (( EUID == 0 && $# == 1 )) || fail 'Run deny DESKTOP_USER as guest root.'
    (( $(id -u "$1") > 0 )) || fail 'Deny probe needs an unprivileged guest user.'
    local status=0
    local -a probe
    check_policy
    probe_args
    systemd-run --quiet --wait --pipe --uid="$1" \
        /usr/bin/pkexec --disable-internal-agent "${probe[@]}" || status=$?
    (( status == 127 )) || fail "Expected inactive authorization denial (127); got $status."
    printf 'PASS: inactive guest subject denied (127)\n'
}

authorize() {
    (( EUID != 0 && $# == 1 )) || fail 'Run authorize cancel|allow as a guest desktop user.'
    local output status=0
    local -a probe
    check_policy
    probe_args
    case $1 in
        cancel)
            /usr/bin/pkexec "${probe[@]}" || status=$?
            (( status == 126 )) || fail "Expected dismissal (126); got $status."
            printf 'PASS: guest administrator authorization dismissed (126)\n'
            ;;
        allow)
            output=$("${probe[@]}" 2>&1) || status=$?
            [[ $status == 1 && $output == *'exige autorização do sistema (pkexec)'* ]] ||
                fail "Unprivileged helper did not reject direct install: $output"
            status=0
            output=$(/usr/bin/pkexec "${probe[@]}" 2>&1) || status=$?
            [[ $status == 1 && $output == *'Não foi possível baixar o manifesto ('* ]] ||
                fail "Authorized helper did not reach the offline manifest fetch (status $status): $output"
            printf 'PASS: authorization reached the packaged helper (offline failure; no install)\n'
            ;;
        *) fail 'Expected authorize cancel|allow.' ;;
    esac
}

compositor_pid() {
    hyprctl -j instances | jq -er --arg instance "${HYPRLAND_INSTANCE_SIGNATURE:?Not a guest Hyprland terminal}" \
        '.[] | select(.instance == $instance) | .pid | select(. > 0)'
}

service_state() {
    local fragment
    fragment=$(systemctl --user show "$unit" --property=FragmentPath --value)
    [[ $fragment == /usr/lib/systemd/user/ryoku-shell.service &&
       $(pacman -Qqo -- "$fragment" /usr/bin/ryoku-shell) == $'ryoku-shell\nryoku-shell' &&
       -z $(systemctl --user show "$unit" --property=DropInPaths --value) ]] ||
        fail 'Expected the unmodified package-owned user unit and daemon.'
    systemctl --user is-active --quiet "$unit" || return 1
    pid=$(systemctl --user show "$unit" --property=MainPID --value)
    invocation=$(systemctl --user show "$unit" --property=InvocationID --value)
    [[ $pid =~ ^[1-9][0-9]*$ && $invocation =~ ^[0-9a-f]{32}$ ]] || return 1
    digest=$(sha256sum -- "/proc/$pid/exe") || return 1
    digest=${digest%% *}
}

restart_probe() {
    (( EUID != 0 )) || fail 'Use the guest graphical user, not root.'
    local state=${XDG_RUNTIME_DIR:?Guest user manager required}/style-x-auth-state
    local pid invocation digest expected old_expected compositor deadline packages
    local -a before
    compositor=$(compositor_pid)
    case $1 in
        snapshot)
            service_state || fail 'The baseline user service is not running.'
            expected=$(sha256sum -- /usr/bin/ryoku-shell)
            packages=$(pacman -Qp -- "$media/old-pilot.pkg.tar.zst" "$media/old-shell.pkg.tar.zst")
            [[ $digest == "${expected%% *}" && $(pacman -Q ryoku-style-x-pilot ryoku-shell) == "$packages" ]] ||
                fail 'Start the old fixture daemon in the guest session before taking the baseline.'
            (umask 077; printf '%s\n' "$pid" "$invocation" "$digest" "$compositor" > "$state")
            printf 'Baseline PID=%s InvocationID=%s SHA256=%s compositor=%s\n' "$pid" "$invocation" "$digest" "$compositor"
            ;;
        restart)
            [[ -r $state ]] || fail 'Take a baseline snapshot first.'
            mapfile -t before < "$state"
            (( ${#before[@]} == 4 )) || fail 'Invalid baseline snapshot.'
            expected=$(sha256sum -- /usr/bin/ryoku-shell)
            expected=${expected%% *}
            old_expected=${before[2]}
            packages=$(pacman -Qp -- "$media/new-pilot.pkg.tar.zst" "$media/new-shell.pkg.tar.zst")
            [[ $expected != "$old_expected" && $(pacman -Q ryoku-style-x-pilot ryoku-shell) == "$packages" ]] ||
                fail 'Install the new fixture pair with a changed supervisor binary before restarting.'
            service_state || fail 'The baseline invocation disappeared after package installation.'
            [[ $pid == "${before[0]}" && $invocation == "${before[1]}" && $digest == "$old_expected" &&
                $compositor == "${before[3]}" ]] || fail 'Upgrade already changed the daemon or compositor.'
            # The argv emitted by IrisCodeZeroUpdates.qml for a replaced daemon.
            systemctl --user --no-block restart ryoku-shell.service
            deadline=$((SECONDS + 12))
            while (( SECONDS < deadline )); do
                if service_state && [[ $pid != "${before[0]}" && $invocation != "${before[1]}" &&
                        $digest == "$expected" ]] && timeout 1 ryoku-shell bar runtime >/dev/null 2>&1; then
                    [[ $(compositor_pid) == "$compositor" ]] || fail 'The compositor was restarted.'
                    printf 'PASS: new PID=%s InvocationID=%s SHA256=%s same-compositor=%s\n' \
                        "$pid" "$invocation" "$digest" "$compositor"
                    return
                fi
                sleep .1
            done
            systemctl --user status "$unit" --no-pager >&2 || :
            fail 'The new package daemon did not become ready after restart.'
            ;;
    esac
}

command=${1:-help}
if (( $# )); then shift; fi
case $command in
    launch) launch "$@" ;;
    help|-h|--help) usage ;;
    baseline) require_guest; install_fixtures old ;;
    deny) require_guest; deny "$@" ;;
    authorize) require_guest; authorize "$@" ;;
    snapshot|restart) require_guest; restart_probe "$command" ;;
    upgrade) require_guest; install_fixtures new ;;
    *) usage >&2; exit 2 ;;
esac
