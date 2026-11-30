"""Bounded offline transport. Only the public updater reads the official channel."""
import contextlib
import json
import os
from pathlib import Path
import pwd
import re
import shutil
import stat
import struct
import subprocess
import tempfile
import zipfile

import code_zero_platform as platform

KEYS = Path("/etc/code-zero/update-keys")
MODES = ("local", "development")
MANIFEST = "manifest.asc"
MAX_ENTRIES = 257
MAX_BUNDLE = 1024 ** 3
END = struct.Struct("<4s4H2LH")
FINGERPRINT = re.compile(r"(?:[0-9A-F]{40}|[0-9A-F]{64})\Z")


def eligible(name):
    return platform.NAME.fullmatch(name) and (name in {
        platform.PILOT, platform.SHELL, "ryoku-desktop", "ryoku-desktop-hyprland",
    } or name.startswith("code-zero-app-"))


def ring(mode):
    platform.require(mode in MODES, "Canal de assinatura local inválido.")
    return KEYS / (mode + ".gpg")


def trusted(mode):
    keyring = ring(mode)
    try:
        info = keyring.lstat()
        return stat.S_ISREG(info.st_mode) and info.st_uid == 0 and not info.st_mode & 0o022
    except FileNotFoundError:
        return False


def verify(legacy, directory, signature, *, package=None, output=None, mode):
    if mode == "official":
        legacy.verify(directory, signature, output=output, package=package)
        return legacy.SIGNER
    platform.require(trusted(mode), f"Não há chave confiável cadastrada para {mode}.")
    command = ["/usr/bin/gpgv", "--homedir", str(directory), "--keyring", str(ring(mode)), "--status-fd", "1"]
    if output is not None:
        command += ["--output", str(output)]
    command.append(str(signature))
    if package is not None:
        command.append(str(package))
    records = [line.split() for line in legacy.run(*command).decode().splitlines() if line.startswith("[GNUPG:] ")]
    valid = [row[-1] for row in records if len(row) == 12 and row[1] == "VALIDSIG"]
    bad = {"BADSIG", "ERRSIG", "EXPKEYSIG", "EXPSIG", "REVKEYSIG", "KEYEXPIRED", "SIGEXPIRED"}
    platform.require(len(valid) == 1 and FINGERPRINT.fullmatch(valid[0]) and valid[0] != legacy.SIGNER
                     and not any(row[1] in bad for row in records), "Assinatura de pacote local inválida.")
    other = next(channel for channel in MODES if channel != mode)
    if trusted(other):
        platform.require(valid[0] not in key_fingerprints(ring(other), directory),
                         "A mesma chave não pode assinar pacotes locais e builds de desenvolvimento.")
    return valid[0]


def key_fingerprints(path, directory):
    result = subprocess.run(["/usr/bin/gpg", "--no-options", "--homedir", str(directory), "--batch",
                             "--with-colons", "--show-keys", str(path)], stdin=subprocess.DEVNULL,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=10)
    platform.require(not result.returncode, f"Chave pública inválida: {path}.")
    return primary_fingerprints(result.stdout, "pub")


def primary_fingerprints(colons, kind):
    keys = set()
    primary = False
    for line in colons.splitlines():
        row = line.split(":")
        if row[0] in ("sub", "ssb", "pub", "sec"):
            primary = row[0] == kind
        if primary and row[0] == "fpr":
            primary = False
            if FINGERPRINT.fullmatch(row[9]):
                keys.add(row[9])
    return keys


@contextlib.contextmanager
def visible_file(path):
    """Open user-selected media with the caller's filesystem privileges, not root's."""
    path = Path(path)
    platform.require(path.is_absolute(), "Selecione um caminho absoluto para o pacote.")
    caller = int(os.environ.get("PKEXEC_UID", "0")) if os.geteuid() == 0 else 0
    if caller:
        account = pwd.getpwuid(caller)
        groups, gid = os.getgroups(), os.getegid()
        os.setgroups(os.getgrouplist(account.pw_name, account.pw_gid))
        try:
            os.setegid(account.pw_gid)
            os.seteuid(caller)
            try:
                fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
            finally:
                os.seteuid(0)
        finally:
            os.setegid(gid)
            os.setgroups(groups)
    else:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as source:
        info = os.fstat(source.fileno())
        platform.require(stat.S_ISREG(info.st_mode) and END.size < info.st_size <= MAX_BUNDLE,
                         "O pacote deve ser um arquivo regular de até 1 GiB.")
        yield source, info.st_size


def validate_layout(source, size):
    source.seek(-END.size, os.SEEK_END)
    magic, disk, cd_disk, count, total, length, offset, comment = END.unpack(source.read(END.size))
    platform.require(magic == b"PK\x05\x06" and disk == cd_disk == comment == 0 and count == total
                     and 0 < total <= MAX_ENTRIES and 0 < length <= 128 * 1024
                     and offset + length + END.size == size,
                     "Contêiner de atualização inválido.")
    return total


def read_metadata(legacy, path):
    data = json.loads(path.read_bytes(), object_pairs_hook=platform.unique_object)
    if type(data) is dict and data.get("schema") == 2:
        return platform.validate(legacy, data)
    platform.require(platform.fields(data, {"schema", "mode", "arch", "revision", "notes", "packages"})
                     and type(data["schema"]) is int and data["schema"] == 1 and data["mode"] in MODES
                     and isinstance(data["arch"], str) and data["arch"] in legacy.ARCHES
                     and (data["revision"] == "" or legacy.matches(legacy.REVISION, data["revision"]))
                     and (data["mode"] != "development" or data["revision"])
                     and platform.plain(data["notes"], 12000), "Manifesto de atualização local inválido.")
    entries = data["packages"]
    platform.require(isinstance(entries, list) and 1 <= len(entries) <= 128, "Lista de pacotes inválida.")
    names = set()
    for asset in entries:
        platform.require(platform.fields(asset, {"package", "name", "version", "sha256", "size", "description", "role", "mode"}),
                         "Entrada de pacote local inválida.")
        name, version, filename = asset["package"], asset["version"], asset["name"]
        platform.require(isinstance(name, str) and eligible(name) and name not in names
                         and isinstance(version, str) and platform.PKG_VERSION.fullmatch(version)
                         and isinstance(filename, str)
                         and filename in {f"{name}-{version.split(':')[-1]}-{arch}.pkg.tar.zst" for arch in (data["arch"], "any")}
                         and legacy.matches(legacy.DIGEST, asset["sha256"]) and type(asset["size"]) is int
                         and 0 < asset["size"] <= legacy.MAX_PACKAGE and platform.plain(asset["description"], 2048)
                         and asset["role"] == "owned" and asset["mode"] == "required", "Pacote fora do escopo local ou inválido.")
        names.add(name)
    return data


def signature_of(path):
    return path.with_name(path.name + ".sig")


class Bundle:
    def __init__(self, legacy, directory, archive, infos, signed, metadata, mode, fingerprint):
        self.legacy = legacy
        self.directory = directory
        self.archive = archive
        self.infos = infos
        self.signed = signed
        self.mode = mode
        self.fingerprint = fingerprint
        self.digest = legacy.sha256(signed)
        self.build = self.digest[:12]
        self.notes = metadata["notes"]
        self.release = metadata if mode == "official" else None
        self.arch = os.uname().machine if self.release else metadata["arch"]
        self.revision = metadata["revision"]
        records = metadata["plans"].get(self.arch, {}).get("packages", []) if self.release else metadata["packages"]
        self.entries = {asset["package"]: asset for asset in records}

    def stage(self, asset, dest_dir):
        platform.require(self.entries.get(asset["package"]) == asset, "Pacote não pertence ao manifesto selecionado.")
        path = dest_dir / asset["name"]
        sig = signature_of(path)
        extract(self.archive, self.infos[path.name], path)
        extract(self.archive, self.infos[sig.name], sig)
        platform.require(self.legacy.sha256(path) == asset["sha256"], f"{path.name}: conteúdo diferente do manifesto.")
        fingerprint = verify(self.legacy, self.directory, sig, package=path, mode=self.mode)
        platform.require(fingerprint == self.fingerprint, f"{path.name}: o assinante diverge do manifesto.")
        return path


def extract(archive, info, dest):
    with archive.open(info) as source, dest.open("xb") as file:
        shutil.copyfileobj(source, file, 256 * 1024)
    platform.require(dest.stat().st_size == info.file_size, "Arquivo incompleto no contêiner de atualização.")


@contextlib.contextmanager
def open_bundle(legacy, directory, path):
    with visible_file(path) as (source, size):
        count = validate_layout(source, size)
        with zipfile.ZipFile(source) as archive:
            infos = {}
            rows = archive.infolist()
            platform.require(len(rows) == count, "Índice de pacote de atualização inválido.")
            for info in rows:
                name = info.filename
                platform.require(not info.is_dir() and name == info.orig_filename and name not in infos
                                 and info.compress_type == zipfile.ZIP_STORED and info.flag_bits & ~0x800 == 0
                                 and info.file_size == info.compress_size and not info.extra
                                 and re.fullmatch(r"[a-zA-Z0-9_.+-]{1,180}", name), "Entrada de contêiner inválida.")
                infos[name] = info
            header = infos.get(MANIFEST)
            platform.require(header and 0 < header.file_size <= legacy.MAX_MANIFEST, "Manifesto ausente ou muito grande.")
            signed = directory / MANIFEST
            extract(archive, header, signed)
            # The accepted trust domain is determined by successful verification, not a filename or an unsigned flag.
            for mode in ("official", *MODES):
                body = directory / "offline-manifest.json"
                try:
                    fingerprint = verify(legacy, directory, signed, output=body, mode=mode)
                except (legacy.UpdateError, ValueError):
                    body.unlink(missing_ok=True)
                    continue
                metadata = read_metadata(legacy, body)
                platform.require((metadata.get("mode", "official") == mode), "O manifesto não pertence ao canal da chave.")
                break
            else:
                raise ValueError("Contêiner não assinado por uma chave confiável deste sistema.")
            expected = {MANIFEST}
            records = (entry for plan in metadata["plans"].values() for entry in plan["packages"]) if mode == "official" else metadata["packages"]
            for asset in records:
                name, size = asset["name"], asset["size"]
                info, sig = infos.get(name), infos.get(name + ".sig")
                platform.require(info and info.file_size == size and sig and 0 < sig.file_size <= legacy.MAX_SIGNATURE,
                                 f"{name}: arquivo ou assinatura ausente ou de tamanho incorreto.")
                expected.update((name, name + ".sig"))
            platform.require(infos.keys() == expected, "O contêiner contém arquivos fora do manifesto.")
            yield Bundle(legacy, directory, archive, infos, signed, metadata, mode, fingerprint)


def package_info(path):
    with subprocess.Popen(["/usr/bin/bsdtar", "-xOf", str(path), ".PKGINFO"], stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE) as proc:
        blob = proc.stdout.read(65537)
        if len(blob) > 65536:
            proc.kill()
        status = proc.wait()
    platform.require(not status and 0 < len(blob) <= 65536, f"{path.name}: não foi possível ler .PKGINFO.")
    rows = {}
    for line in blob.decode().splitlines():
        key, glue, value = line.partition(" = ")
        if glue and key in {"pkgname", "pkgver", "arch", "pkgdesc"}:
            platform.require(key not in rows, f"{path.name}: .PKGINFO duplicado.")
            rows[key] = value
    platform.require({"pkgname", "pkgver", "arch"} <= rows.keys(), f"{path.name}: identidade incompleta.")
    return rows


def archive_bundle(output, files):
    output = Path(output)
    platform.require(output.is_absolute() and output.suffix == ".czupdate", "Escolha um caminho absoluto .czupdate.")
    platform.require(sum(path.stat().st_size for _, path in files) + MAX_ENTRIES * 512 <= MAX_BUNDLE,
                     "O lote excede o limite de 1 GiB.")
    with tempfile.NamedTemporaryFile(dir=output.parent, prefix=".czupdate-") as temp:
        with zipfile.ZipFile(temp, "w", allowZip64=False) as archive:
            for name, path in files:
                archive.write(path, name)
        temp.flush()
        os.link(temp.name, output)
    return str(output)


def make_local(legacy, directory, output, notes, archives, *, mode="local", key="", revision=""):
    gpg = ["/usr/bin/gpg", "--no-options", "--batch", "--no-tty"]
    secrets = subprocess.run(gpg + ["--with-colons", "--list-secret-keys"], check=True, capture_output=True,
                             text=True, timeout=10, stdin=subprocess.DEVNULL)
    available = primary_fingerprints(secrets.stdout, "sec") - {legacy.SIGNER}
    if key:
        choices = available & {key.upper()}
    else:
        platform.require(trusted(mode), f"Cadastre uma chave pública de {mode} ou identifique a chave com --key.")
        choices = available & key_fingerprints(ring(mode), directory)
    platform.require(len(choices) == 1, "Escolha uma chave privada de assinatura cadastrada para este canal.")
    fingerprint = choices.pop()
    packages = []
    files = []
    total = 0
    platform.require(1 <= len(archives) <= 128, "Selecione entre 1 e 128 pacotes do projeto.")
    for index, operand in enumerate(archives):
        path = Path(operand)
        with visible_file(path) as (source, size):
            platform.require(size <= legacy.MAX_PACKAGE, f"{path.name}: o pacote excede o limite de tamanho.")
            total += size
            platform.require(total <= MAX_BUNDLE, "O lote excede o limite de 1 GiB.")
            # Copy once before hashing and signing, so a moving source cannot be exported as a different artifact.
            target_dir = directory / str(index)
            target_dir.mkdir()
            archive = target_dir / path.name
            with archive.open("xb") as target:
                shutil.copyfileobj(source, target, 256 * 1024)
        info = package_info(archive)
        name, version, arch = info["pkgname"], info["pkgver"], info["arch"]
        platform.require(arch in ("any", os.uname().machine), f"{path.name}: arquitetura incompatível com a criação do lote.")
        packages.append({"package": name, "name": path.name, "version": version,
                         "sha256": legacy.sha256(archive), "size": size, "role": "owned", "mode": "required",
                         "description": info.get("pkgdesc") or name})
        files.extend(((path.name, archive), (path.name + ".sig", signature_of(archive))))
    body = directory / "manifest.json"
    body.write_bytes(platform.canonical({"schema": 1, "mode": mode, "arch": os.uname().machine,
                                         "notes": notes, "revision": revision, "packages": packages}) + b"\n")
    read_metadata(legacy, body)
    signed = directory / MANIFEST
    signer = gpg + ["--local-user", fingerprint, "--digest-algo", "SHA256"]
    for option, source, dest in [("--clearsign", body, signed), *[("--detach-sign", path, signature_of(path)) for _, path in files[::2]]]:
        result = subprocess.run(signer + ["--output", str(dest), option, str(source)], stdin=subprocess.DEVNULL,
                                capture_output=True, timeout=240)
        platform.require(not result.returncode, result.stderr.decode(errors="replace").strip() or "Não foi possível assinar o pacote.")
    return {"path": archive_bundle(output, [(MANIFEST, signed), *files]), "mode": mode}


def export_official(legacy, directory, source, output):
    source = Path(source)
    platform.require(source.is_absolute(), "Escolha o diretório absoluto da release assinada.")
    signed = directory / MANIFEST
    shutil.copyfile(source / "code-zero.asc", signed)
    platform.require(0 < signed.stat().st_size <= legacy.MAX_MANIFEST, "Manifesto oficial inválido.")
    body = directory / "official.json"
    verify(legacy, directory, signed, output=body, mode="official")
    release = read_metadata(legacy, body)
    platform.require(release.get("schema") == 2, "A exportação exige uma release de plataforma v2.")
    files = {MANIFEST: signed}
    for entries in release["plans"].values():
        for asset in entries["packages"]:
            name = asset["name"]
            package = source / name
            sig = signature_of(package)
            platform.require(package.stat().st_size == asset["size"] and 0 < sig.stat().st_size <= legacy.MAX_SIGNATURE
                             and legacy.sha256(package) == asset["sha256"], f"{name}: divergência no lote oficial.")
            legacy.verify(directory, sig, package=package)
            files.update({name: package, sig.name: sig})
    return {"path": archive_bundle(output, list(files.items())), "mode": "official"}
