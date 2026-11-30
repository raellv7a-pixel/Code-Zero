"""Signed Code-Zero platform release and exact-plan transaction (schema 2)."""
import base64
import contextlib
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

import offline_update
import update_history as history
import user_config
from update_history import canonical, digest, durable_write, signature, sync_dir, sync_file

PREFIX = "code-zero-"
STATE = Path("/var/lib/code-zero/update-v2")
PACMAN_ROOT = Path("/")
PACMAN_DB = Path("/var/lib/pacman")
PACMAN_GPG = Path("/etc/pacman.d/gnupg")
PACMAN_LOG = Path("/var/log/pacman.log")
PACMAN_HOOKS = Path("/etc/pacman.d/hooks")
NATIVE = Path(__file__).resolve().with_name("alpm-transaction")
if not NATIVE.is_file():
    NATIVE = Path("/usr/lib/code-zero/alpm-transaction")
NAME = re.compile(r"[a-z0-9][a-z0-9+_.-]{0,79}\Z")
PKG_VERSION = re.compile(r"(?:[1-9][0-9]*:)?[A-Za-z0-9][A-Za-z0-9.+_]*-[0-9]+(?:\.[0-9]+)?\Z")
PROTECTED = frozenset({"hyprland", "pacman", "glibc", "filesystem", "base", "bash", "python", "systemd",
                       "archlinux-keyring", "cachyos-keyring", "ryoku-keyring", "code-zero-keyring"})
PILOT = "ryoku-style-x-pilot"
SHELL = "ryoku-shell"
MODES = frozenset({"required", "optional", "if-installed"})


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"Chave duplicada no manifesto: {key}.")
        result[key] = value
    return result


def owned(name):
    return NAME.fullmatch(name) and (name.startswith(("code-zero-", "ryoku-"))
                                     or name in {"ryoku", "ryogami", "ryotunes", "ryomanager", "ryovm"})


def plain(value, limit):
    return (isinstance(value, str) and 0 < len(value.encode()) <= limit and value.strip()
            and not any((ord(c) < 32 and c not in "\n\t") or 127 <= ord(c) < 160 for c in value))


def require(condition, message):
    if not condition:
        raise ValueError(message)


def fields(record, required, optional=()):
    return isinstance(record, dict) and required <= record.keys() <= required | set(optional)


def validate(legacy, release):
    require(fields(release, {"schema", "tag", "version", "revision", "notes", "plans"})
            and type(release["schema"]) is int and release["schema"] == 2,
            "Formato de release Code-Zero inválido.")
    version = release["version"]
    require(legacy.matches(legacy.VERSION, version) and release["tag"] == PREFIX + version
            and legacy.matches(legacy.REVISION, release["revision"]) and plain(release["notes"], 12000),
            "Identidade ou notas da release Code-Zero inválidas.")
    plans = release["plans"]
    require(isinstance(plans, dict) and plans and plans.keys() <= legacy.ARCHES, "Arquiteturas inválidas.")
    for arch, plan in plans.items():
        require(fields(plan, {"packages", "remove", "configuration"}), "Plano de release inválido.")
        packages, remove = plan["packages"], plan["remove"]
        require(isinstance(packages, list) and isinstance(remove, list) and len(packages) + len(remove) <= 128,
                "Plano de pacotes inválido.")
        names = set()
        retired = set()
        for entry in packages:
            require(fields(entry, {"package", "name", "version", "size", "sha256", "role", "mode", "description"},
                           {"replaces"}), "Entrada de pacote inválida.")
            name, ver, mode, role = (entry[k] for k in ("package", "version", "mode", "role"))
            require(isinstance(name, str) and NAME.fullmatch(name) and name not in names | PROTECTED
                    and isinstance(ver, str) and PKG_VERSION.fullmatch(ver)
                    and isinstance(mode, str) and mode in MODES and role in ("owned", "dependency")
                    and plain(entry["description"], 2048),
                    "Nome, versão ou escopo de pacote inválido.")
            require((role == "owned" and owned(name)) or (role == "dependency" and not owned(name) and mode != "if-installed"),
                    f"{name}: pacote fora do seu escopo autorizado.")
            file = entry["name"]
            expected = f"{name}-{ver.split(':')[-1]}-"
            require(file in (expected + arch + ".pkg.tar.zst", expected + "any.pkg.tar.zst")
                    and legacy.matches(legacy.DIGEST, entry["sha256"]) and type(entry["size"]) is int
                    and 0 < entry["size"] <= legacy.MAX_PACKAGE, f"{name}: artefato inválido.")
            names.add(name)
            replacements = entry.get("replaces", [])
            require(isinstance(replacements, list) and (not replacements or role == "owned"),
                    f"{name}: substituições não autorizadas.")
            for replacement in replacements:
                retire(replacement, retired)
        for entry in remove:
            require(fields(entry, {"package", "mode", "description"}) and entry["mode"] in ("required", "optional")
                    and plain(entry["description"], 2048), "Remoção inválida.")
            retire(entry["package"], retired)
        require(not names & retired, "O plano instala e retira o mesmo pacote.")
        user_config.validate(plan["configuration"])
    return release


def retire(name, retired):
    require(isinstance(name, str) and owned(name) and name not in retired | PROTECTED | {PILOT, SHELL, "ryoku", "ryoku-desktop"},
            "O plano tenta remover um pacote protegido, externo ou já selecionado.")
    retired.add(name)


def make_plan(legacy, release, arch, installed, optional):
    plan = release["plans"].get(arch)
    if plan is None:
        require(not optional, "A release não oferece pacotes para esta arquitetura.")
        return [], {}, {}
    options = {entry["package"] for entry in plan["packages"] + plan["remove"] if entry["mode"] == "optional"}
    require(len(set(optional)) == len(optional) and set(optional) <= options, "Opções fora da release ou duplicadas.")
    rows, add, remove = [], {}, {}
    for entry in plan["packages"]:
        name, version, mode = (entry[k] for k in ("package", "version", "mode"))
        old = installed.get(name)
        if not old and mode == "if-installed":
            continue
        selected = mode != "optional" or name in optional
        replaces = [pkg for pkg in entry.get("replaces", []) if pkg in installed]
        if old and entry["role"] == "dependency":
            # Never upgrade a distribution-owned dependency via this channel.
            # ALPM will either use the installed version or reject the transaction.
            continue
        order = legacy.version_cmp(version, old) if old else 1
        # An ordinary optional package is already satisfied by a newer local version.
        if not replaces and (order == 0 or (order < 0 and mode == "optional")):
            continue
        action = "blocked" if order < 0 else "replace" if replaces else "update" if old else "install"
        rows.append({"id": name, "name": name, "action": action, "from": old or "", "to": version,
                     "required": mode != "optional", "selected": selected,
                     "description": entry["description"], "replaces": replaces})
        if selected and action != "blocked":
            # Reinstall a same-version replacement rather than retiring its
            # predecessor without checking the replacement under the ALPM lock.
            add[name] = {"asset": entry, "from": old or "-"}
            for pkg in replaces:
                remove[pkg] = installed[pkg]
    for entry in plan["remove"]:
        name = entry["package"]
        if name not in installed:
            continue
        required = entry["mode"] == "required"
        selected = required or name in optional
        rows.append({"id": name, "name": name, "action": "remove", "from": installed[name], "to": "",
                     "required": required, "selected": selected, "description": entry["description"]})
        if selected:
            remove[name] = installed[name]
    return rows, add, remove


def read_versions(legacy):
    return dict(line.split(maxsplit=1) for line in legacy.run("/usr/bin/pacman", "-Q").decode().splitlines())


def signed_record(legacy, directory, path):
    if not path.is_file():
        return None
    with tempfile.TemporaryDirectory(dir=directory) as work:
        copy = Path(work) / "code-zero-cached.asc"
        shutil.copyfile(path, copy)
        return legacy.read_release(Path(work), copy)


def journal():
    return history.read_json(STATE / "journal.json")


def pending(record):
    return record and record["phase"] in ("transaction", "interrupted")


def pending_private():
    record = journal()
    return bool(pending(record) and record.get("mode", "official") != "official")


def recovery_description(legacy):
    record = journal()
    affected = set(record["add"]) | set(record["remove"])
    installed = read_versions(legacy).get(PILOT, "")
    return {"schema": 2, "state": "recovery", "installed": installed, "version": installed,
            "notes": "", "tag": "", "digest": record["digest"], "operations": [], "planDigest": "",
            "shellDaemonPending": SHELL in affected, "pilotPending": PILOT in affected, "apps": [],
            "components": [], "configuration": [], "configDigest": "", "configurationPending": False,
            "configurationAvailable": False, "configurationError": "",
            "recovery": "Uma transação anterior pode estar incompleta. Recupere o lote assinado já verificado."}


def expected_plan(legacy, release, signed, optional):
    manifest_digest = legacy.sha256(signed)
    installed = read_versions(legacy)
    arch = os.uname().machine
    rows, add, remove = make_plan(legacy, release, arch, installed, optional)
    exact = digest({"manifest": manifest_digest, "arch": arch, "rows": rows, "add": add, "remove": remove})
    return manifest_digest, rows, add, remove, exact, installed


def describe(legacy, release, signed, optional):
    manifest, rows, add, remove, exact, installed = expected_plan(legacy, release, signed, optional)
    outstanding = journal()
    recovery = pending(outstanding)
    plan = release["plans"].get(os.uname().machine)
    rules = plan["configuration"] if plan else []
    required_packages = any(row["required"] for row in rows)
    config = {"rows": [], "digest": ""}
    config_error = ""
    if rules and not recovery:
        try:
            config = user_config.preview(rules)
        except ValueError as error:
            # A broken personal store must not hide the signed package plan.
            config_error = str(error)
    if required_packages:
        for rule, row in zip(rules, config["rows"]):
            if rule["kind"] == "materialize" and row["state"] == "applied":
                row.update(state="waiting", detail="")
    config_pending = bool(config_error) or any(row["state"] not in {"applied", "kept", "acknowledged"} for row in config["rows"])
    if recovery:
        add = outstanding["add"]
    state = "recovery" if recovery else "unsupported" if not plan else "available" if rows else "current"
    return {"schema": 2, "state": state, "installed": installed.get(PILOT, "não instalado"),
            "version": release["version"], "notes": release["notes"], "tag": release["tag"], "digest": manifest,
            "operations": rows, "planDigest": exact, "shellDaemonPending": SHELL in add,
            "pilotPending": PILOT in add, "apps": [], "components": [], "configuration": config["rows"],
            "configDigest": config["digest"], "configurationPending": config_pending,
            "configurationAvailable": bool(rules) and not (recovery or config_error or required_packages),
            "configurationError": config_error,
            "recovery": ("Uma transação anterior pode estar incompleta. Recupere o lote assinado já verificado."
                         if recovery else "")}


def discover(legacy, directory, tag=None, manifest=None):
    accepted = signed_record(legacy, directory, STATE / "accepted.asc")
    previous = journal()
    if pending(previous):
        if previous.get("mode", "official") != "official":
            return (STATE / "accepted.asc", accepted) if accepted else None
        signed = STATE / "staged.asc"
        release = signed_record(legacy, directory, signed)
        require(release is not None, "A transação interrompida perdeu o manifesto local.")
        return signed, release
    releases = legacy.live_releases(directory, PREFIX)
    if not releases and not accepted:
        return None
    head = legacy.live_candidate(releases, accepted["version"] if accepted else "0.0-0", PREFIX)
    require(tag is None or tag == head, "O topo do canal mudou; consulte novamente.")
    signed, release = legacy.read_live_release(directory, head, releases[head])
    require(release["schema"] == 2 and (manifest is None or legacy.sha256(signed) == manifest),
            "A release mudou após a consulta. Verifique novamente.")
    if accepted and accepted["tag"] == head:
        require(legacy.sha256(STATE / "accepted.asc") == legacy.sha256(signed), "O manifesto de uma release aceita mudou.")
    return signed, release


def emit(stage, **values):
    try:
        print(json.dumps({"stage": stage, **values}), flush=True)
    except BrokenPipeError:
        # Closing Prism must not interrupt an authorized package transaction.
        out = os.open(os.devnull, os.O_WRONLY)
        try:
            os.dup2(out, 1)
        finally:
            os.close(out)


@contextlib.contextmanager
def exclusive():
    require(os.geteuid() == 0, "A instalação exige autorização do sistema (pkexec).")
    history.system_dir(STATE)
    with (STATE / "transaction.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise ValueError("Já existe uma instalação Code-Zero em andamento.") from exc
        yield lock.fileno()


def snapshots(installed, names):
    return {name: history.package_snapshot(PACMAN_DB, name, installed.get(name)) for name in names}


def verify_checksum(legacy, package, asset):
    require(package.stat().st_size == asset["size"] and legacy.sha256(package) == asset["sha256"],
            f"{asset['package']}: o arquivo diverge do manifesto assinado.")


def verify_archive(legacy, directory, package, asset):
    verify_checksum(legacy, package, asset)
    legacy.verify(directory, signature(package), package=package)


def native_command():
    return [str(NATIVE), str(PACMAN_ROOT), str(PACMAN_DB), str(PACMAN_GPG), str(PACMAN_LOG),
            str(PACMAN_HOOKS), os.uname().machine]


def native_check(legacy, archive, asset):
    legacy.run(*native_command(), "--check-archive", str(archive), asset["sha256"], asset["package"], asset["version"])


def tar_member(legacy, package, member, *, optional=False):
    try:
        return legacy.run("/usr/bin/bsdtar", "-xqOf", str(package), member)
    except legacy.UpdateError:
        if optional:
            return None
        raise


def member_digest(legacy, package, member):
    data = tar_member(legacy, package, member, optional=True)
    return hashlib.sha256(data).hexdigest() if data is not None else "-"


def archive_ref(legacy, package, asset, mode, fingerprint="", build=""):
    mtree = member_digest(legacy, package, ".MTREE")
    require(mtree != "-", f"{asset['package']}: o pacote não contém um inventário para a reversão exata.")
    return {"asset": asset, "mode": mode, "fingerprint": fingerprint, "build": build,
            "mtree": mtree, "script": member_digest(legacy, package, ".INSTALL")}


def matches_archive(legacy, package, ref, snapshot):
    if snapshot["mtree"] == "-" or ref["mtree"] != snapshot["mtree"] or ref["script"] != snapshot["script"]:
        return False
    pkginfo = {}
    for line in tar_member(legacy, package, ".PKGINFO").decode().splitlines():
        if " = " in line and not line.startswith("#"):
            key, value = line.split(" = ", 1)
            if value:
                pkginfo.setdefault(key, []).append(value)
    for desc, key in (("NAME", "pkgname"), ("VERSION", "pkgver"), ("BASE", "pkgbase"), ("ARCH", "arch"),
                      ("BUILDDATE", "builddate"), ("PACKAGER", "packager"), ("DESC", "pkgdesc"), ("URL", "url"),
                      ("DEPENDS", "depend"), ("OPTDEPENDS", "optdepend"), ("PROVIDES", "provides"),
                      ("CONFLICTS", "conflict"), ("REPLACES", "replaces"), ("GROUPS", "group"), ("LICENSE", "license")):
        if snapshot["metadata"].get(f"%{desc}%", []) != pkginfo.get(key, []):
            return False
    return True


def verify_ref(legacy, directory, package, ref, *, baseline=False):
    asset = ref["asset"]
    if ref["mode"] in history.SCOPED:
        verify_checksum(legacy, package, asset)
        fingerprint = offline_update.verify(legacy, directory, signature(package), package=package, mode=ref["mode"])
        require(fingerprint == ref["fingerprint"], "A chave do arquivo não confere com o registro da instalação.")
    elif ref["mode"] == "official":
        verify_archive(legacy, directory, package, asset)
    else:
        verify_checksum(legacy, package, asset)
    if baseline and ref["mode"] not in history.SCOPED:
        native_check(legacy, package, asset)


def official_fetch(legacy, directory, cache, tag, asset):
    path = cache / asset["name"]
    base = f"{legacy.ORIGIN}/download/{tag}/{path.name}"
    legacy.fetch(base, path, asset["size"])
    legacy.fetch(base + ".sig", signature(path), legacy.MAX_SIGNATURE)
    verify_archive(legacy, directory, path, asset)
    return path


def cache_signatures(legacy, source, work, name, version):
    detached = signature(source)
    output = signature(work / source.name)
    if detached.is_file():
        try:
            history.copy_bounded(detached, output, legacy.MAX_SIGNATURE)
        except (OSError, ValueError):
            output.unlink(missing_ok=True)
        else:
            yield
            output.unlink()
    # Sync database signatures are only hints; native ALPM independently
    # validates the detached signature against the archive and Pacman trust.
    member = f"{name}-{version}/desc"
    for db in (PACMAN_DB / "sync").glob("*.db"):
        data = tar_member(legacy, db, member, optional=True)
        if not data:
            continue
        _, found, body = data.partition(b"\n%PGPSIG%\n")
        if found:
            encoded = body.split(b"\n", 1)[0]
            try:
                raw = base64.b64decode(encoded, validate=True) if len(encoded) <= 2 * legacy.MAX_SIGNATURE else b""
            except ValueError:
                continue
            if 0 < len(raw) <= legacy.MAX_SIGNATURE:
                output.write_bytes(raw)
                yield
                output.unlink()


def cached_baseline(legacy, work, name, snapshot):
    cache = PACMAN_ROOT / "var/cache/pacman/pkg"
    version = snapshot["version"]
    arch = snapshot["metadata"].get("%ARCH%", [""])[0]
    stem = f"{name}-{version.split(':')[-1]}-{arch}.pkg.tar"
    for extension in (".zst", ".xz", ".gz", ".bz2", ""):
        source = cache / (stem + extension)
        if not source.is_file():
            continue
        package = work / source.name
        try:
            history.copy_bounded(source, package, legacy.MAX_PACKAGE)
        except (OSError, ValueError):
            continue
        asset = {"package": name, "name": package.name, "version": version, "size": package.stat().st_size,
                 "sha256": legacy.sha256(package), "role": "owned" if owned(name) else "dependency",
                 "mode": "required", "description": name}
        for _ in cache_signatures(legacy, source, work, name, version):
            try:
                native_check(legacy, package, asset)
            except legacy.UpdateError:
                continue
            try:
                ref = archive_ref(legacy, package, asset, "native")
            except ValueError:
                break
            if matches_archive(legacy, package, ref, snapshot):
                # The verified signature remains until the staged copy is retained.
                return package, ref
            break
    return None


def backup(legacy, directory, store, prior, live, *, official=False):
    result = {}
    accepted = None
    for name, snapshot in live.items():
        if snapshot is None:
            result[name] = None
            continue
        known = prior.get(name)
        with tempfile.TemporaryDirectory(dir=STATE, prefix=".backup-") as staging:
            work = Path(staging)
            if known and (history.matches_snapshot(known, snapshot) or history.matches_snapshot(known, snapshot, exact=False)):
                ref = known["ref"]
                package = store.stage(ref, work)
                verify_ref(legacy, directory, package, ref, baseline=True)
                require(history.matches_snapshot(known, snapshot) or matches_archive(legacy, package, ref, snapshot),
                        f"{name}: o pacote armazenado não corresponde à instalação atual.")
            else:
                found = cached_baseline(legacy, work, name, snapshot)
                if found:
                    package, ref = found
                else:
                    if official and accepted is None:
                        accepted = signed_record(legacy, directory, STATE / "accepted.asc") or {}
                    plan = (accepted or {}).get("plans", {}).get(os.uname().machine, {})
                    asset = next((asset for asset in plan.get("packages", [])
                                  if asset["package"] == name and asset["version"] == snapshot["version"]), None)
                    require(asset is not None,
                            f"{name}: falta o pacote original exato e assinado para reversão. "
                            "Disponibilize o pacote no cache do Pacman ou importe a base oficial assinada.")
                    package = official_fetch(legacy, directory, work, accepted["tag"], asset)
                    native_check(legacy, package, asset)
                    ref = archive_ref(legacy, package, asset, "official", legacy.SIGNER, accepted["tag"])
                    require(matches_archive(legacy, package, ref, snapshot),
                            f"{name}: o pacote da base aceita não corresponde à instalação atual.")
                store.retain(ref, package)
            result[name] = history.receipt(ref, snapshot)
    return result


def archive_cache(record, *, fresh=False):
    cache = STATE / ("rollback-archives" if record["mode"] == "rollback" else "archives")
    if fresh and cache.exists():
        shutil.rmtree(cache)
    return history.private_dir(cache)


def native(legacy, record, cache, live, lock_fd):
    command = native_command()
    for name, row in record["add"].items():
        asset = row["asset"]
        current = live.get(name)
        scoped = row.get("ref", {}).get("mode") in history.SCOPED
        command += ["--verified-add" if scoped else "--add", str(cache / asset["name"])]
        if scoped:
            command.append(asset["sha256"])
        expected = current["version"] if current else "-" if name in live else row["from"]
        command += [expected, name, asset["version"]]
        if name in live:
            command += ["--guard", current["identity"] if current else "-"]
        if "reason" in row:
            command += ["--reason", row["reason"]]
    for name, version in record["remove"].items():
        current = live.get(name)
        if name in live and current is None:
            command += ["--expect-absent", name]
            continue
        command += ["--remove", name, version]
        if current:
            command += ["--guard", current["identity"]]
    if len(command) == 7:
        return 0
    env = {**legacy.INSTALL_ENV, "CODE_ZERO_UPDATE_LOCK_FD": str(lock_fd)}
    with subprocess.Popen(command, env=env, stdin=subprocess.DEVNULL, pass_fds=(lock_fd,),
                          stdout=subprocess.PIPE, text=True, start_new_session=True) as process:
        for line in process.stdout:
            if line.strip() == "transaction":
                emit("transaction")
        return process.wait()


def check_official_high_water(legacy, directory, record):
    accepted_path = STATE / "accepted.asc"
    accepted = signed_record(legacy, directory, accepted_path)
    if accepted:
        order = legacy.version_cmp(record["tag"].removeprefix(PREFIX), accepted["version"])
        require(order >= 0 and (order != 0 or legacy.sha256(accepted_path) == record["digest"]),
                "A recuperação não pode baixar ou alterar a versão já aceita do canal oficial.")


def publish_history(store, record, live):
    state = store.read()
    after = {}
    for name, ref in record["targets"].items():
        after[name] = history.receipt(ref, live[name]) if ref else None
        if ref:
            state["installed"][name] = after[name]
        else:
            state["installed"].pop(name, None)
    if record["mode"] == "rollback":
        previous = record["keepLatest"]
        if previous:
            restored = {name: after[name] if name in after and row and after[name]
                        and row["ref"] == after[name]["ref"] else row for name, row in previous["after"].items()}
            previous = history.checkpoint(previous["label"], previous["before"], restored)
        state["latest"] = previous
    else:
        state["latest"] = history.checkpoint(record["label"], record["before"], after)
    store.write(state)


def finish_transaction(legacy, record, cache, signed, live, lock_fd, *, recovering=False, rejected_record=None):
    path = STATE / "journal.json"
    add, remove = record["add"], record["remove"]
    record["phase"] = "transaction"
    durable_write(path, canonical(record))
    emit("prepare")
    try:
        status = native(legacy, record, cache, live, lock_fd)
        if status == 1 and not recovering:
            record["phase"] = "rejected"
            raise ValueError("O Pacman rejeitou o plano antes de aplicar mudanças. Consulte os detalhes.")
        if status:
            raise ValueError("O Pacman não concluiu a transação. Use Recuperar após verificar o banco e o log do Pacman.")
        installed = read_versions(legacy)
        require(all(installed.get(name) == row["asset"]["version"] for name, row in add.items())
                and not (remove.keys() & installed.keys()), "O banco do Pacman não confirmou o resultado esperado.")
        if "targets" in record:
            result = snapshots(installed, record["targets"])
            require(all((result[name] is None) if not ref else
                        (result[name] is not None and result[name]["version"] == ref["asset"]["version"]
                         and result[name]["mtree"] == ref["mtree"] and result[name]["script"] == ref["script"])
                        for name, ref in record["targets"].items()),
                    "A identidade final dos pacotes não corresponde ao conteúdo verificado.")
            publish_history(history.History(STATE), record, result)
        if record.get("mode", "official") == "official":
            durable_write(STATE / "accepted.asc", signed.read_bytes())
        record["phase"] = "done"
    finally:
        if record["phase"] == "transaction":
            record["phase"] = "interrupted"
        durable_write(path, canonical(rejected_record if rejected_record and record["phase"] == "rejected" else record))
    touched = set(add) | set(remove)
    emit("done", pilotPending=PILOT in touched, shellDaemonPending=SHELL in touched)


def start_transaction(legacy, directory, record, cache, signed, live, lock_fd):
    store = history.History(STATE)
    state = store.read()
    record["before"] = backup(legacy, directory, store, state["installed"], live, official=record["mode"] == "official")
    record["previousLatest"] = state["latest"]
    record["targets"] = {name: None for name in record["remove"]}
    for row in record["add"].values():
        ref = row["ref"]
        package = cache / row["asset"]["name"]
        sync_file(package)
        sync_file(signature(package))
        store.retain(ref, package)
        record["targets"][row["asset"]["package"]] = ref
    sync_dir(cache)
    if record["mode"] == "official":
        durable_write(STATE / "staged.asc", signed.read_bytes())
    else:
        store.retain_manifest(record["digest"], signed)
    finish_transaction(legacy, record, cache, signed, live, lock_fd)
    shutil.rmtree(cache)


def install(legacy, directory, tag, manifest, exact, optional):
    with exclusive() as lock_fd:
        require(not pending(journal()), "Recupere a transação anterior primeiro.")
        found = discover(legacy, directory, tag, manifest)
        require(found is not None, "O canal Code-Zero ainda não tem uma release pública.")
        signed, release = found
        _, rows, add, remove, expected, installed = expected_plan(legacy, release, signed, optional)
        require(expected == exact, "O plano de instalação mudou; consulte novamente.")
        require(not any(row["selected"] and row["action"] == "blocked" for row in rows), "O plano contém uma substituição incompatível.")
        require(add or remove, "Não há operações de pacote selecionadas.")
        record = {"mode": "official", "label": tag, "tag": tag, "digest": manifest,
                  "optional": optional, "add": add, "remove": remove}
        live = snapshots(installed, add.keys() | remove.keys())
        cache = archive_cache(record, fresh=True)
        for index, row in enumerate(add.values(), 1):
            asset = row["asset"]
            emit("download", package=asset["package"], completed=index - 1, total=len(add))
            path = official_fetch(legacy, directory, cache, tag, asset)
            row["ref"] = archive_ref(legacy, path, asset, "official", legacy.SIGNER, tag)
            emit("verified", package=asset["package"], completed=index, total=len(add))
        start_transaction(legacy, directory, record, cache, signed, live, lock_fd)


def local_details(legacy, bundle):
    arch = os.uname().machine
    installed = read_versions(legacy)
    live = snapshots(installed, bundle.entries.keys())
    rows, add = [], {}
    for name, asset in sorted(bundle.entries.items()):
        version = installed.get(name)
        detail = asset["description"]
        if bundle.arch != arch:
            problem = f"Arquitetura incompatível: {bundle.arch}; o sistema usa {arch}."
        elif not version:
            problem = "O pacote precisa estar instalado."
        elif version != asset["version"]:
            problem = "O conteúdo local precisa manter exatamente a versão instalada."
        else:
            problem = ""
        rows.append({"id": name, "name": name, "action": "blocked" if problem else "update", "from": version or "",
                     "to": asset["version"], "required": True, "selected": True,
                     "description": f"{detail} {problem}" if problem else detail})
        if not problem:
            add[name] = {"asset": asset, "from": version}
    exact = digest({"media": bundle.digest, "arch": arch, "rows": rows,
                    "installed": {name: value["identity"] if value else "-" for name, value in live.items()}})
    plan = {"mode": bundle.mode, "build": bundle.build, "fingerprint": bundle.fingerprint, "digest": bundle.digest,
            "planDigest": exact, "arch": bundle.arch, "notes": bundle.notes,
            "compatible": bool(rows) and len(add) == len(rows) and not pending(journal()), "operations": rows,
            "shellDaemonPending": SHELL in add, "pilotPending": PILOT in add}
    return plan, add, live


def local_plan(legacy, directory, bundle):
    return local_details(legacy, bundle)[0]


def local_install(legacy, directory, bundle, digest, exact):
    with exclusive() as lock_fd:
        require(not pending(journal()), "Recupere a transação anterior primeiro.")
        plan, add, live = local_details(legacy, bundle)
        require(bundle.mode in history.SCOPED and plan["compatible"], "O pacote local contém operações incompatíveis.")
        require(plan["digest"] == digest and plan["planDigest"] == exact, "O plano local mudou; consulte novamente.")
        channel = "Desenvolvimento" if bundle.mode == "development" else "Local"
        record = {"mode": bundle.mode, "label": f"{channel} · {bundle.build}", "fingerprint": bundle.fingerprint,
                  "digest": digest, "add": add, "remove": {}}
        cache = archive_cache(record, fresh=True)
        for index, row in enumerate(add.values(), 1):
            asset = row["asset"]
            bundle.stage(asset, cache)
            row["ref"] = archive_ref(legacy, cache / asset["name"], asset, bundle.mode, bundle.fingerprint, bundle.build)
            emit("verified", package=asset["package"], completed=index, total=len(add))
        start_transaction(legacy, directory, record, cache, bundle.signed, live, lock_fd)


def target_receipts(record):
    return {name: {"ref": ref} if ref else None for name, ref in record["targets"].items()}


def matches_partial(live, before, after):
    if live is None:
        # The ALPM database entry can be absent between removal and installation.
        return True
    return any(prior and prior["ref"]["asset"]["version"] == live["version"]
               and (prior.get("identity") == live["identity"] or (
                   prior["ref"]["mtree"] == live["mtree"] and prior["ref"]["script"] == live["script"]))
               for prior in (before, after))


def rollback_plan(record, state, installed):
    if pending(record):
        if "before" not in record or record["mode"] == "rollback":
            return None, {}
        before, after = record["before"], target_receipts(record)
        live = snapshots(installed, before)
        if not all(matches_partial(live[name], before[name], after[name]) for name in before):
            return None, live
        point = history.checkpoint(f"Desfazer transação interrompida · {record['label']}", before, after)
        point["digest"] = digest([point["digest"], {name: row["identity"] if row else "-" for name, row in live.items()}])
    else:
        point = state["latest"]
        if not point:
            return None, {}
        live = snapshots(installed, point["before"])
        if not all(history.matches_snapshot(point["after"][name], live[name]) for name in live):
            return None, live
    return point, live


def local_status(legacy):
    record = journal()
    state = history.History(STATE).read()
    installed = read_versions(legacy)
    point, live = rollback_plan(record, state, installed)
    private = {name: row for name, row in state["installed"].items() if row["ref"]["mode"] in history.SCOPED}
    local = [{"package": name, "mode": ref["mode"], "build": ref["build"]}
             for name, row in sorted(private.items()) for ref in (row["ref"],)
             if history.matches_snapshot(row, history.package_snapshot(PACMAN_DB, name, installed.get(name)))]
    rollback = {"digest": point["digest"], "label": point["label"],
                "operations": history.operations(point["after"], point["before"], live)} if point else None
    return {"supported": True, "recovery": bool(pending(record)), "rollback": rollback, "installedLocal": local}


def rollback(legacy, directory, digest):
    with exclusive() as lock_fd:
        previous = journal()
        store = history.History(STATE)
        point, live = rollback_plan(previous, store.read(), read_versions(legacy))
        require(point and point["digest"] == digest, "O ponto de reversão mudou ou não corresponde aos pacotes instalados.")
        record = {"mode": "rollback", "digest": digest, "label": point["label"], "add": {}, "remove": {},
                  "before": point["after"], "targets": {}, "keepLatest": previous["previousLatest"] if pending(previous) else None}
        cache = archive_cache(record, fresh=True)
        for name, target in point["before"].items():
            current = live[name]
            record["targets"][name] = target["ref"] if target else None
            if not target:
                record["remove"][name] = current["version"] if current else "-"
                continue
            ref = target["ref"]
            package = store.stage(ref, cache)
            verify_ref(legacy, directory, package, ref)
            record["add"][name] = {"asset": ref["asset"], "ref": ref,
                                   "from": current["version"] if current else "-", "reason": target["reason"]}
        sync_dir(cache)
        # If preparation fails, the prior interrupted update must remain recoverable.
        finish_transaction(legacy, record, cache, None, live, lock_fd,
                           rejected_record=previous if pending(previous) else None)
        shutil.rmtree(cache)
        previous_cache = STATE / "archives"
        if previous_cache.exists():
            shutil.rmtree(previous_cache)


def seed(legacy, directory, bundle):
    with exclusive():
        require(not pending(journal()), "Recupere a transação anterior primeiro.")
        require(bundle.mode == "official" and bundle.arch == os.uname().machine, "A base exige uma mídia oficial compatível.")
        store = history.History(STATE)
        state = store.read()
        installed = read_versions(legacy)
        seeded = False
        with tempfile.TemporaryDirectory(dir=STATE, prefix=".seed-") as stage:
            work = Path(stage)
            for name, asset in bundle.entries.items():
                if installed.get(name) != asset["version"]:
                    continue
                snapshot = history.package_snapshot(PACMAN_DB, name, installed[name])
                bundle.stage(asset, work)
                package = work / asset["name"]
                ref = archive_ref(legacy, package, asset, "official", bundle.fingerprint, bundle.build)
                if matches_archive(legacy, package, ref, snapshot):
                    native_check(legacy, package, asset)
                    store.retain(ref, package)
                    state["installed"][name] = history.receipt(ref, snapshot)
                    seeded = True
        require(seeded, "Nenhum pacote da base corresponde à instalação atual.")
        store.retain_manifest(bundle.digest, bundle.signed)
        store.write(state)
        emit("done")


def recover(legacy, directory):
    with exclusive() as lock_fd:
        record = journal()
        require(pending(record), "Não há transação interrompida para recuperar.")
        mode = record.get("mode", "official")
        cache = archive_cache({"mode": mode})
        store = history.History(STATE)
        signed = None
        if mode == "official":
            signed = STATE / "staged.asc"
            release = signed_record(legacy, directory, signed)
            require(release and release["tag"] == record["tag"] and legacy.sha256(signed) == record["digest"],
                    "O manifesto registrado para recuperação não confere.")
            check_official_high_water(legacy, directory, record)
            assets = {entry["package"]: entry for entry in release["plans"][os.uname().machine]["packages"]}
            for name, row in record["add"].items():
                asset = row["asset"]
                require(assets.get(name) == asset, "O registro de recuperação diverge do manifesto assinado.")
                verify_archive(legacy, directory, cache / asset["name"], asset)
        else:
            if mode in history.SCOPED:
                signed = store.manifest(record["digest"])
                require(legacy.sha256(signed) == record["digest"] and
                        offline_update.verify(legacy, directory, signed, mode=mode) == record["fingerprint"],
                        "O manifesto registrado para recuperação não confere.")
            for row in record["add"].values():
                verify_ref(legacy, directory, cache / row["asset"]["name"], row["ref"])
        installed = read_versions(legacy)
        live = snapshots(installed, record["targets"].keys() if "targets" in record else record["add"].keys() | record["remove"].keys())
        if "targets" in record:
            target = target_receipts(record)
            for name, snapshot in live.items():
                require(matches_partial(snapshot, record["before"][name], target[name]),
                        f"{name}: a identidade local diverge do registro de recuperação.")
        else:
            for name, row in record["add"].items():
                actual = installed.get(name, "-")
                require(actual in {row["from"], row["asset"]["version"]},
                        f"{name}: a versão local diverge do registro de recuperação.")
        finish_transaction(legacy, record, cache, signed, live, lock_fd, recovering=True)
        shutil.rmtree(cache)
        if mode == "rollback" and (STATE / "archives").exists():
            shutil.rmtree(STATE / "archives")


def configure(legacy, directory, tag, manifest, config_digest, selections):
    require(os.geteuid() != 0, "As configurações pessoais devem ser aplicadas sem privilégios.")
    accepted = STATE / "accepted.asc"
    if accepted.is_file() and legacy.sha256(accepted) == manifest:
        found = (accepted, signed_record(legacy, directory, accepted))
    else:
        found = discover(legacy, directory, tag=tag, manifest=manifest)
    require(found is not None, "Release de configuração indisponível.")
    signed, release = found
    description = describe(legacy, release, signed, [])
    require(description["tag"] == tag and description["digest"] == manifest, "A release de configuração mudou.")
    require(not description["configurationError"], description["configurationError"])
    require(description["configurationAvailable"], "Instale os pacotes obrigatórios da release antes de aplicar as configurações.")
    choices = dict(item.split("=", 1) for item in selections)
    require(len(choices) == len(selections), "Escolha duplicada para a mesma configuração.")
    rules = release["plans"][os.uname().machine]["configuration"]
    print(json.dumps(user_config.apply(rules, config_digest, choices), ensure_ascii=False))
