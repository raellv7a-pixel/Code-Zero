"""Root-owned updater receipts and content-addressed, signed package backups."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import tempfile


SCOPED = frozenset({"local", "development"})
DB_FILES = ("desc", "files", "mtree", "install")


def canonical(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()


def digest(value):
    return hashlib.sha256(canonical(value)).hexdigest()


def read_json(path, default=None):
    try:
        return json.loads(path.read_bytes())
    except FileNotFoundError:
        return default


def sync_dir(path):
    fd = os.open(path, os.O_DIRECTORY | os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def durable_write(path, data, mode=0o644):
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".write-")
    try:
        with os.fdopen(fd, "wb") as stream:
            os.fchmod(stream.fileno(), mode)
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(tmp, path)
        sync_dir(path.parent)
    finally:
        Path(tmp).unlink(missing_ok=True)


def sync_file(path):
    with path.open("rb") as stream:
        os.fsync(stream.fileno())


def system_dir(path):
    # Validate from the root down before creating or opening a writable path.
    for directory in (*reversed(path.parents), path):
        try:
            st = directory.lstat()
        except FileNotFoundError:
            directory.mkdir(mode=0o755)
            sync_dir(directory.parent)
            st = directory.lstat()
        if (not stat.S_ISDIR(st.st_mode) or st.st_uid != 0 or
                st.st_mode & 0o022 and (directory == path or not st.st_mode & stat.S_ISVTX)):
            raise ValueError(f"O diretório do atualizador não está sob controle exclusivo do sistema: {directory}.")


def private_dir(path):
    try:
        path.mkdir(mode=0o700)
    except FileExistsError:
        st = path.lstat()
        if not stat.S_ISDIR(st.st_mode) or st.st_uid != 0 or st.st_mode & 0o077:
            raise ValueError(f"Diretório privado de atualização inseguro: {path}.") from None
    else:
        sync_dir(path.parent)
    return path


def signature(path):
    return path.with_name(path.name + ".sig")


def copy_bounded(source, destination, limit):
    fd = os.open(source, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as src:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or not 0 < st.st_size <= limit:
            raise ValueError(f"Arquivo de pacote ou assinatura inválido: {source.name}.")
        with destination.open("xb") as dst:
            left = limit
            while left and (data := src.read(min(left, 1024 * 1024))):
                dst.write(data)
                left -= len(data)
            if src.read(1):
                raise ValueError(f"Arquivo de pacote ou assinatura grande demais: {source.name}.")


def package_snapshot(db, name, version):
    if version is None:
        return None
    package = db / "local" / f"{name}-{version}"
    desc = (package / "desc").read_bytes()
    checksums = [hashlib.sha256(desc).hexdigest()]
    for name in DB_FILES[1:]:
        try:
            with (package / name).open("rb") as stream:
                checksums.append(hashlib.file_digest(stream, "sha256").hexdigest())
        except FileNotFoundError:
            checksums.append("-")
    metadata = {key: values.splitlines() for field in desc.decode().split("\n\n")
                if field and (parts := field.lstrip("\n").split("\n", 1)) and len(parts) == 2
                for key, values in [parts]}
    return {"version": version, "identity": ":".join(checksums), "mtree": checksums[2],
            "script": checksums[3], "reason": metadata.get("%REASON%", ["0"])[0], "metadata": metadata}


def matches_snapshot(receipt, snapshot, *, exact=True):
    if receipt is None or snapshot is None:
        return receipt is None and snapshot is None
    return receipt["ref"]["asset"]["version"] == snapshot["version"] and (
        receipt["identity"] == snapshot["identity"] if exact else
        receipt["ref"]["mtree"] != "-" and receipt["ref"]["mtree"] == snapshot["mtree"] and
        receipt["ref"]["script"] == snapshot["script"])


def receipt(ref, snapshot):
    return {"ref": ref, "identity": snapshot["identity"], "reason": snapshot["reason"]}


class History:
    def __init__(self, root):
        self.root = root

    def read(self):
        return read_json(self.root / "history.json", {"latest": None, "installed": {}})

    def write(self, state):
        durable_write(self.root / "history.json", canonical(state))

    def manifest(self, manifest_digest):
        return self.root / "manifests" / f"{manifest_digest}.asc"

    def retain_manifest(self, manifest_digest, signed):
        private_dir(self.root / "manifests")
        durable_write(self.manifest(manifest_digest), signed.read_bytes(), 0o600)

    def object_path(self, ref):
        asset = ref["asset"]
        return self.root / "objects" / digest([asset["sha256"], ref["mode"], ref["fingerprint"]]) / asset["name"]

    def retain(self, ref, archive):
        root = private_dir(self.root / "objects")
        target = self.object_path(ref)
        if target.exists():
            return target
        with tempfile.TemporaryDirectory(dir=root, prefix=".store-") as stage:
            temp = Path(stage) / target.parent.name
            temp.mkdir(mode=0o700)
            package = temp / target.name
            for src, dst in ((archive, package), (signature(archive), signature(package))):
                shutil.copyfile(src, dst)
                sync_file(dst)
            sync_dir(temp)
            os.replace(temp, target.parent)
            sync_dir(root)
        return target

    def stage(self, ref, cache):
        source = self.object_path(ref)
        archive = cache / source.name
        shutil.copyfile(source, archive)
        shutil.copyfile(signature(source), signature(archive))
        sync_file(archive)
        sync_file(signature(archive))
        return archive


def operations(before, desired, snapshots):
    rows = []
    for name in sorted(desired):
        target = desired[name]
        old = snapshots[name]["version"] if snapshots[name] is not None else ""
        if not target and not old:
            continue
        source = target or before[name]
        asset = source["ref"]["asset"]
        rows.append({"id": name, "name": name, "action": ("update" if old else "install") if target else "remove",
                     "from": old, "to": asset["version"] if target else "", "required": True, "selected": True,
                     "description": asset["description"]})
    return rows


def checkpoint(label, before, after):
    record = {"label": label, "before": before, "after": after}
    return {**record, "digest": digest(record)}
