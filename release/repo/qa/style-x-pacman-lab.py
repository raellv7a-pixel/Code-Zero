#!/usr/bin/env python3
"""Replay signed Code-Zero releases against an isolated, real Arch Pacman database."""
import argparse
import importlib.machinery
import importlib.util
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
from urllib.parse import urlsplit

ROOT = Path("/target")
PACMAN = (
    "/usr/bin/pacman", "--root", str(ROOT), "--dbpath", str(ROOT / "var/lib/pacman"),
    "--gpgdir", str(ROOT / "etc/pacman.d/gnupg"), "--logfile", str(ROOT / "var/log/pacman.log"),
    "--hookdir", str(ROOT / "etc/pacman.d/hooks"),
    "--cachedir", str(ROOT / "var/cache/pacman/pkg"),
)
CONFIG = "[options]\nArchitecture = auto\nSigLevel = Required\nLocalFileSigLevel = Required\n"
KEYS = ROOT / "etc/pacman.d/gnupg"
TEST_CERTIFICATE = Path("/assets/qa-key.asc")
TEST_KEYRING = Path("/assets/qa-key.gpg")


def command(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def pacman(*args):
    if "--config" not in args:
        args = ("--config", "/tmp/pacman.conf", *args)
    return (*PACMAN, *args)


def trust_certificate(key):
    KEYS.mkdir(mode=0o700, parents=True, exist_ok=True)
    gpg = ("/usr/bin/gpg", "--no-autostart", "--homedir", str(KEYS), "--batch")
    output = command(*gpg, "--with-colons", "--import-options", "show-only", "--import", key,
                     capture_output=True, text=True).stdout
    fingerprint = next(line.split(":")[9] for line in output.splitlines() if line.startswith("fpr:"))
    command(*gpg, "--import", key)
    command(*gpg, "--import-ownertrust", input=f"{fingerprint}:6:\n", text=True)
    return fingerprint


def replay(argv, *, graphical=False):
    # The only seams are transport, paths and the disposable signing key
    # (when selected). The executable logic, verification and ALPM are real.
    helper = str(ROOT / "usr/bin/code-zero-update")
    loader = importlib.machinery.SourceFileLoader("style_x_update", helper)
    update = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
    loader.exec_module(update)
    original_run = update.run
    update.KEYRING = str(ROOT / "usr/share/code-zero/release.gpg")
    if TEST_KEYRING.is_file():
        update.KEYRING = str(TEST_KEYRING)
        update.SIGNER = (ROOT / "lab-test-fingerprint").read_text().strip()
    def run(*args):
        if args[0] == PACMAN[0]:
            # The graphical export only needs the read-only local package DB.
            # Do not require or expose the guest's private Pacman keyring.
            if graphical:
                args = ("/usr/bin/pacman", "--config", "/dev/null", "--root", str(ROOT),
                        "--dbpath", str(ROOT / "var/lib/pacman"), *args[1:])
            else:
                args = pacman(*args[1:])
        return original_run(*args)

    update.run = run
    if hasattr(update, "platform"):
        # Same native transaction helper and signed update parser as installed.
        # Only the Lab can redirect its filesystem roots and signing key.
        platform, _ = update.platform()
        platform.STATE = ROOT / "var/lib/code-zero/update-v2"
        platform.PACMAN_ROOT = ROOT
        platform.PACMAN_DB = ROOT / "var/lib/pacman"
        platform.PACMAN_GPG = KEYS
        platform.PACMAN_LOG = ROOT / "var/log/pacman.log"
        platform.PACMAN_HOOKS = ROOT / "etc/pacman.d/hooks"
        platform.NATIVE = ROOT / "usr/lib/code-zero/alpm-transaction"
        library = ROOT / "usr/lib/code-zero"
        if (library / "offline_update.py").is_file():
            sys.path.insert(0, str(library))
            try:
                offline = importlib.import_module("offline_update")
            finally:
                sys.path.pop(0)
            offline.KEYS = ROOT / "etc/code-zero/update-keys"

    def fetch(url, dest, limit):
        endpoint, _, query = url.partition("?")
        parts = urlsplit(endpoint).path.split("/")
        if endpoint == getattr(update, "RELEASES_API", None):
            prefix = f"per_page={update.RELEASES_PER_PAGE}&page="
            page = query.removeprefix(prefix)
            if not query.startswith(prefix) or page not in {str(n) for n in range(1, update.MAX_RELEASE_PAGES + 1)}:
                raise update.UpdateError(f"unexpected release-list query: {url}")
            path = Path(f"/assets/releases-{page}.json")
        elif parts[-3] == "latest" and parts[-2] == "download":
            path = Path("/assets/latest") / parts[-1]
        elif parts[-3] == "download":
            path = Path("/assets") / parts[-2] / parts[-1]
        else:
            raise update.UpdateError(f"unexpected release URL: {url}")
        if not path.is_file():
            raise update.UpdateError(f"fixture download unavailable: {url}")
        if path.stat().st_size > limit:
            raise update.UpdateError(f"fixture download exceeds limit: {url}")
        shutil.copyfile(path, dest)

    update.fetch = fetch
    try:
        if argv[0] in {"local-pack", "local-export-official"}:
            from unittest.mock import patch

            if argv[0] == "local-pack":
                signing_home = Path("/tmp/lab-signing")
                signing_home.mkdir(mode=0o700)
                os.environ["GNUPGHOME"] = str(signing_home)
                command("/usr/bin/gpg", "--no-options", "--batch", "--import", ROOT / "lab-signing-key")
            # Namespace UID 0 owns the mounted fixture. Authoring is a user-side
            # command; simulate that gate only here, never in trust or install actions.
            with patch.object(update.os, "geteuid", return_value=65534):
                update.main(argv)
        else:
            update.main(argv)
    except (update.UpdateError, OSError, ValueError, subprocess.TimeoutExpired) as error:
        sys.exit(f"Code-Zero: {error}")


def inside(action, args):
    if os.geteuid() != 0 or not ROOT.is_mount() or not (ROOT / "lab-release-key.asc").is_file():
        sys.exit("not an isolated root namespace")
    Path("/tmp/pacman.conf").write_text(CONFIG)
    if action == "trust":
        trust_certificate(ROOT / "lab-release-key.asc")
    elif action == "trust-test-key":
        if not TEST_KEYRING.is_file():
            sys.exit("missing offline QA keyring")
        (ROOT / "lab-test-fingerprint").write_text(trust_certificate(TEST_CERTIFICATE) + "\n")
    elif action == "pacman":
        status = subprocess.run(pacman(*args)).returncode
        return status
    else:
        replay([action, *args])
    return 0


def main():
    if len(sys.argv) > 2 and sys.argv[1] == "_graphical":
        args = sys.argv[2:]
        if (os.geteuid() == 0 or os.environ.get("XDG_RUNTIME_DIR") != "/run/p"
                or not ROOT.is_mount() or not Path("/assets").is_mount()
                or args[0] not in {"check", "plan", "config"}):
            sys.exit("offline graphical Lab permits only unprivileged update review and personal configuration")
        return replay(args, graphical=True)
    if len(sys.argv) > 2 and sys.argv[1] == "_namespace":
        return inside(sys.argv[2], sys.argv[3:])
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path, help="new disposable directory under checkout/local")
    parser.add_argument("assets", type=Path, help="offline release tree: latest, tagged bundles and releases-N.json")
    parser.add_argument("action", choices=("init", "trust-test-key", "pacman", "check", "plan", "install", "recover",
                                           "local-pack", "local-plan", "local-install", "local-status", "local-seed",
                                           "local-export-official", "rollback"))
    parser.add_argument("arguments", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    root, assets = args.root.resolve(), args.assets.resolve(strict=True)
    local = (Path(__file__).resolve().parents[3] / "local").resolve(strict=True)
    if root == local or not root.is_relative_to(local):
        parser.error("root must be strictly below checkout/local")
    action = args.action
    if action == "init":
        if len(args.arguments) != 1:
            parser.error("init expects the release certificate path")
        root.mkdir(mode=0o700)
        shutil.copyfile(args.arguments[0], root / "lab-release-key.asc")
        # Copy only dependency metadata; no host files, logs, keys or hooks
        # are mutable in this fixture. Pacman lays down the actual old pair.
        shutil.copytree("/var/lib/pacman/local", root / "var/lib/pacman/local")
        (root / "var/log").mkdir(parents=True)
        (root / "etc/pacman.d/hooks").mkdir(parents=True)
        (root / "var/cache/pacman/pkg").mkdir(parents=True)
        action = "trust"
        args.arguments.clear()
    info = root.stat()
    if (info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o700
            or not (root / "lab-release-key.asc").is_file()):
        parser.error("not a private Pacman fixture")
    bindings = ["--bind", root, str(ROOT), "--ro-bind", assets, "/assets",
                "--ro-bind", Path(__file__).resolve(), "/lab.py"]
    # Namespace-local only: ALPM must be allowed to chroot into /target and
    # apply its own network sandbox to scriptlets inside the networkless Lab.
    privileges = ["--cap-add", "CAP_SYS_ADMIN", "--cap-add", "CAP_SYS_CHROOT"] if action in {
        "pacman", "install", "recover", "local-install", "rollback",
    } else []
    return subprocess.run([
        "bwrap", "--unshare-user", "--uid", "0", "--gid", "0", "--disable-userns",
        "--unshare-net", "--unshare-pid", "--unshare-ipc", "--unshare-uts", "--die-with-parent",
        *privileges,
        "--new-session", "--clearenv", "--ro-bind", "/usr", "/usr", "--ro-bind", "/etc", "/etc",
        "--symlink", "usr/lib", "/lib", "--symlink", "usr/lib", "/lib64", "--symlink", "usr/bin", "/bin",
        "--dev", "/dev", "--proc", "/proc", "--tmpfs", "/tmp", "--tmpfs", "/run", "--dir", "/var/tmp",
        *bindings, "--setenv", "PATH", "/usr/bin", "--setenv", "HOME", "/tmp", "--setenv", "LANG", "C.UTF-8",
        "--", "/usr/bin/python3", "-B", "/lab.py", "_namespace", action, *args.arguments,
    ]).returncode


if __name__ == "__main__":
    sys.exit(main())
