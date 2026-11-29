"""Signed Code-Zero platform release and exact-plan transaction (schema 2)."""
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

import user_config

PREFIX = "code-zero-"
STATE = Path("/var/lib/code-zero/update-v2")
PACMAN_ROOT = Path("/")
PACMAN_DB = Path("/var/lib/pacman")
PACMAN_GPG = Path("/etc/pacman.d/gnupg")
PACMAN_LOG = Path("/var/log/pacman.log")
PACMAN_HOOKS = Path("/etc/pacman.d/hooks")
NATIVE = Path("/usr/lib/code-zero/alpm-transaction")
NAME = re.compile(r"[a-z0-9][a-z0-9+_.-]{0,79}\Z")
PKG_VERSION = re.compile(r"(?:[1-9][0-9]*:)?[A-Za-z0-9][A-Za-z0-9.+_]*-[0-9]+(?:\.[0-9]+)?\Z")
PROTECTED = frozenset({"hyprland", "pacman", "glibc", "filesystem", "base", "bash", "python", "systemd",
                       "archlinux-keyring", "cachyos-keyring", "ryoku-keyring", "code-zero-keyring"})
PILOT = "ryoku-style-x-pilot"
SHELL = "ryoku-shell"
MODES = frozenset({"required", "optional", "if-installed"})


def canonical(obj):
    return json.dumps(obj, ensure_ascii=False, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()


def digest(obj):
    return hashlib.sha256(canonical(obj)).hexdigest()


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
    path = STATE / "journal.json"
    return json.loads(path.read_bytes()) if path.is_file() else None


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
    recovery = outstanding and outstanding["phase"] in ("transaction", "interrupted")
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
    pending = bool(config_error) or any(row["state"] not in {"applied", "kept", "acknowledged"} for row in config["rows"])
    if recovery:
        add = outstanding["add"]
    state = "recovery" if recovery else "unsupported" if not plan else "available" if rows else "current"
    return {"schema": 2, "state": state, "installed": installed.get(PILOT, "não instalado"),
            "version": release["version"], "notes": release["notes"], "tag": release["tag"], "digest": manifest,
            "operations": rows, "planDigest": exact, "shellDaemonPending": SHELL in add,
            "pilotPending": PILOT in add, "apps": [], "components": [], "configuration": config["rows"],
            "configDigest": config["digest"], "configurationPending": pending,
            "configurationAvailable": bool(rules) and not (recovery or config_error or required_packages),
            "configurationError": config_error,
            "recovery": ("Uma transação anterior pode estar incompleta. Recupere o lote assinado já verificado."
                         if recovery else "")}


def discover(legacy, directory, tag=None, manifest=None):
    accepted = signed_record(legacy, directory, STATE / "accepted.asc")
    previous = journal()
    if previous and previous["phase"] in ("transaction", "interrupted"):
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


def durable_write(path, data, mode=0o644):
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".write-")
    try:
        with os.fdopen(fd, "wb") as file:
            os.fchmod(file.fileno(), mode)
            file.write(data)
            file.flush()
            os.fsync(file.fileno())
        os.replace(tmp, path)
        sync_dir(path.parent)
    finally:
        Path(tmp).unlink(missing_ok=True)


def sync_dir(path):
    fd = os.open(path, os.O_DIRECTORY | os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


@contextlib.contextmanager
def exclusive():
    STATE.mkdir(parents=True, exist_ok=True, mode=0o755)
    with (STATE / "transaction.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise ValueError("Já existe uma instalação Code-Zero em andamento.") from exc
        yield


def verify_archive(legacy, directory, package, asset):
    require(package.stat().st_size == asset["size"] and legacy.sha256(package) == asset["sha256"],
            f"{asset['package']}: o arquivo diverge do manifesto assinado.")
    legacy.verify(directory, package.with_name(package.name + ".sig"), package=package)


def native(legacy, add, remove, cache, *, recovering=False):
    command = [str(NATIVE), str(PACMAN_ROOT), str(PACMAN_DB), str(PACMAN_GPG), str(PACMAN_LOG),
               str(PACMAN_HOOKS), os.uname().machine]
    installed = read_versions(legacy) if recovering else {}
    for name, record in add.items():
        asset = record["asset"]
        old = record["from"]
        if recovering:
            actual = installed.get(name, "-")
            require(actual in {old, asset["version"]}, f"{name}: a versão local diverge do registro de recuperação.")
            old = actual
        command += ["--add", str(cache / asset["name"]), old, name, asset["version"]]
    for name, version in remove.items():
        if recovering and name not in installed:
            continue
        command += ["--remove", name, version]
    if len(command) == 7:
        return 0
    with subprocess.Popen(command, env=legacy.INSTALL_ENV, stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE, text=True, start_new_session=True) as process:
        for line in process.stdout:
            if line.strip() == "transaction":
                emit("transaction")
        return process.wait()


def finish_transaction(legacy, record, cache, *, recovering=False):
    path = STATE / "journal.json"
    add, remove = record["add"], record["remove"]
    record["phase"] = "transaction"
    durable_write(path, canonical(record))
    emit("prepare")
    try:
        status = native(legacy, add, remove, cache, recovering=recovering)
        if status == 1 and not recovering:
            record["phase"] = "rejected"
            raise ValueError("O Pacman rejeitou o plano antes de aplicar mudanças. Consulte os detalhes.")
        if status:
            raise ValueError("O Pacman não concluiu a transação. Use Recuperar após verificar o banco e o log do Pacman.")
        installed = read_versions(legacy)
        require(all(installed.get(name) == row["asset"]["version"] for name, row in add.items())
                and not (remove.keys() & installed.keys()), "O banco do Pacman não confirmou o resultado esperado.")
        durable_write(STATE / "accepted.asc", (STATE / "staged.asc").read_bytes())
        record["phase"] = "done"
    finally:
        if record["phase"] == "transaction":
            record["phase"] = "interrupted"
        durable_write(path, canonical(record))
    emit("done")


def install(legacy, directory, tag, manifest, exact, optional):
    with exclusive():
        previous = journal()
        require(not previous or previous["phase"] not in ("transaction", "interrupted"), "Recupere a transação anterior primeiro.")
        found = discover(legacy, directory, tag, manifest)
        require(found is not None, "O canal Code-Zero ainda não tem uma release pública.")
        signed, release = found
        _, rows, add, remove, expected, _ = expected_plan(legacy, release, signed, optional)
        require(expected == exact, "O plano de instalação mudou; consulte novamente.")
        require(not any(row["selected"] and row["action"] == "blocked" for row in rows), "O plano contém uma substituição incompatível.")
        require(add or remove, "Não há operações de pacote selecionadas.")
        cache = STATE / "archives"
        if cache.exists():
            shutil.rmtree(cache)
        cache.mkdir(mode=0o700)
        for index, record in enumerate(add.values(), 1):
            asset = record["asset"]
            path = cache / asset["name"]
            base = f"{legacy.ORIGIN}/download/{tag}"
            emit("download", package=asset["package"], completed=index - 1, total=len(add))
            legacy.fetch(f"{base}/{path.name}", path, asset["size"])
            legacy.fetch(f"{base}/{path.name}.sig", path.with_name(path.name + ".sig"), legacy.MAX_SIGNATURE)
            verify_archive(legacy, directory, path, asset)
            for artifact in (path, path.with_name(path.name + ".sig")):
                with artifact.open("rb") as file:
                    os.fsync(file.fileno())
            emit("verified", package=asset["package"], completed=index, total=len(add))
        sync_dir(cache)
        durable_write(STATE / "staged.asc", signed.read_bytes())
        finish_transaction(legacy, {"tag": tag, "digest": manifest, "optional": optional, "add": add, "remove": remove}, cache)
        shutil.rmtree(cache)


def recover(legacy, directory):
    with exclusive():
        record = journal()
        require(record and record["phase"] in ("transaction", "interrupted"), "Não há transação interrompida para recuperar.")
        signed = STATE / "staged.asc"
        release = signed_record(legacy, directory, signed)
        require(release and release["tag"] == record["tag"] and legacy.sha256(signed) == record["digest"],
                "O manifesto registrado para recuperação não confere.")
        plan = release["plans"][os.uname().machine]
        assets = {entry["package"]: entry for entry in plan["packages"]}
        cache = STATE / "archives"
        for name, row in record["add"].items():
            asset = row["asset"]
            require(assets.get(name) == asset, "O registro de recuperação diverge do manifesto assinado.")
            verify_archive(legacy, directory, cache / asset["name"], asset)
        finish_transaction(legacy, record, cache, recovering=True)
        shutil.rmtree(cache)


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
