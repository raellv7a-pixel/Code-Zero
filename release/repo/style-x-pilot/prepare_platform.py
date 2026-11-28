#!/usr/bin/env python3
"""Prepare the manifest from a committed release plan and exact Pacman archives."""
import hashlib
import importlib.machinery
import importlib.util
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys

import code_zero_platform as platform


def load_helper():
    loader = importlib.machinery.SourceFileLoader("code_zero_legacy", str(Path(__file__).with_name("code-zero-update")))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    helper = importlib.util.module_from_spec(spec)
    loader.exec_module(helper)
    return helper


def command(argv, **kwargs):
    return subprocess.run(argv, check=True, text=True, **kwargs)


def identity(archive):
    text = command(["bsdtar", "-xOf", str(archive), ".PKGINFO"], capture_output=True).stdout
    return tuple(next(line.split(" = ", 1)[1] for line in text.splitlines() if line.startswith(field + " = "))
                 for field in ("pkgname", "pkgver", "arch"))


def main(args):
    revision, version, plan, notes, arch, worktree, staged, downloads, binaries, reused, carry, carry_manifest = args
    worktree, staged, downloads = map(Path, (worktree, staged, downloads))
    helper = load_helper()
    source = json.loads(Path(plan).read_bytes(), object_pairs_hook=platform.unique_object)
    platform.require(platform.fields(source, {"packages", "remove", "configuration"}), "invalid build plan")
    carried = {}
    if carry:
        prior = platform.validate(helper, json.loads(Path(carry_manifest).read_bytes(),
                                                   object_pairs_hook=platform.unique_object))
        platform.require(helper.version_cmp(version, prior["version"]) > 0, "carry bundle must be older")
        carried = {entry["name"]: entry for entry in prior["plans"].get(arch, {}).get("packages", [])
                   if entry["role"] == "owned"}
    entries = []
    for entry in source["packages"]:
        platform.require(platform.fields(entry, {"package", "version", "arch", "role", "mode", "description"},
                                         {"replaces", "recipe"}), "invalid build plan entry")
        name, ver, target = (entry[k] for k in ("package", "version", "arch"))
        platform.require(platform.NAME.fullmatch(name) and platform.PKG_VERSION.fullmatch(ver) and target in (arch, "any"),
                         "invalid archive identity")
        base = f"{name}-{ver.split(':')[-1]}-{target}.pkg.tar.zst"
        archive = staged / base
        carried_entry = None
        if reused:
            for suffix in ("", ".sig"):
                shutil.copy2(Path(reused) / (base + suffix), staged / (base + suffix))
        elif entry["role"] == "dependency":
            platform.require("recipe" not in entry and binaries, "provide signed distro dependency archives with --inputs")
            original = Path(binaries) / base
            command(["pacman-key", "--verify", str(original) + ".sig", str(original)], stdout=sys.stderr)
            shutil.copy2(original, archive)
        elif "recipe" not in entry:
            carried_entry = carried.get(base)
            platform.require(carried_entry is not None and carried_entry["version"] == ver,
                             f"{base}: no matching package in the prior signed bundle")
            for suffix in ("", ".sig"):
                shutil.copy2(Path(carry) / (base + suffix), staged / (base + suffix))
        else:
            recipe = entry.get("recipe", "")
            platform.require(re.fullmatch(r"release/(?:packages|repo)/[a-z0-9-]+", recipe), "invalid package recipe")
            path = (worktree / recipe).resolve(strict=True)
            platform.require(path.is_relative_to(worktree) and (path / "PKGBUILD").is_file(), "recipe is outside the approved checkout")
            target_build = staged.parent / "build" / name
            target_build.mkdir(parents=True, exist_ok=True)
            env = {"RYOKU_PKGVER": ver.split(":")[-1].rsplit("-", 1)[0], "BUILDDIR": str(target_build),
                   "PKGDEST": str(target_build), "SRCDEST": str(downloads), "RYOKU_STYLE_X_BRIDGE": "0"}
            command(["env", *(f"{key}={value}" for key, value in env.items()), "makepkg", "--nosign", "--nodeps"],
                    cwd=path, stdout=sys.stderr)
            compiled = target_build / f"{name}-{ver}-{target}.pkg.tar.zst"
            compiled.rename(archive)
        platform.require(identity(archive) == (name, ver, target), f"{base}: internal identity mismatch")
        with archive.open("rb") as file:
            sha = hashlib.file_digest(file, "sha256").hexdigest()
        if carried_entry is not None:
            platform.require(sha == carried_entry["sha256"] and archive.stat().st_size == carried_entry["size"],
                             f"{base}: differs from the prior signed bundle")
        signed = {k: v for k, v in entry.items() if k not in {"recipe", "arch"}}
        entries.append(signed | {"name": base, "size": archive.stat().st_size, "sha256": sha})
    manifest = {"schema": 2, "tag": platform.PREFIX + version, "version": version, "revision": revision,
                "notes": Path(notes).read_text(), "plans": {arch: source | {"packages": entries}}}
    platform.validate(helper, manifest)
    sys.stdout.buffer.write(platform.canonical(manifest) + b"\n")


if __name__ == "__main__":
    try:
        # stdout is reserved for the canonical manifest, not makepkg output.
        main(sys.argv[1:])
    except (OSError, ValueError, TypeError, KeyError, StopIteration, subprocess.CalledProcessError) as error:
        sys.exit(f"Could not prepare platform release: {error}")
