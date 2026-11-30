#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Run only through the named Style-X Lab; no real games or prefixes are touched."""
import argparse
import json
import os
from pathlib import Path
import socket
import struct
import subprocess
import time
import zlib

RUNTIME = Path('/run/p')
APP = Path('/checkout/ryoku/apps/xgames')
BIN = Path('/preview/xgamesd')
FIXTURE = Path('/preview/xgames-fixtures')
SHOTS = Path('/preview/xgames-capturas')
THEME = RUNTIME / 'code-zero-style-x-theme.json'
OUT = 'WAYLAND-1'


def guard():
    assert Path.home() == Path('/home/preview') and os.environ.get('XDG_RUNTIME_DIR') == str(RUNTIME)
    assert os.environ.get('WAYLAND_DISPLAY') == 'style-x-display'
    assert any(row['name'] == OUT for row in json.loads(command('hyprctl', '-j', 'monitors')))


def command(*args, timeout=8, **kwargs):
    return subprocess.run(args, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                          check=True, timeout=timeout, **kwargs).stdout.strip()


def until(check, label, timeout=8):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            result = check()
            if result:
                return result
        except (OSError, subprocess.CalledProcessError, json.JSONDecodeError):
            pass
        time.sleep(.06)
    raise AssertionError(label)


def rpc(method, **params):
    with socket.socket(socket.AF_UNIX) as stream:
        stream.settimeout(8)
        stream.connect(str(RUNTIME / 'xgames/service.sock'))
        request = {'jsonrpc': '2.0', 'id': 1, 'method': method, 'params': params}
        stream.sendall((json.dumps(request, ensure_ascii=False) + '\n').encode())
        for line in stream.makefile('rb'):
            event = json.loads(line)
            if event.get('id') == 1:
                if 'error' in event:
                    raise AssertionError(f'{method}: {event["error"]}')
                return event['result']
        raise AssertionError('Socket closed before responding')


def qml(*args):
    return command('qs', '-p', str(APP / 'qml'), 'ipc', 'call', 'xgames', *map(str, args))


def iris(root, *args):
    return command('qs', '-p', root, 'ipc', 'call', 'iris', *args)


def current():
    return json.loads(qml('current'))


def capture(name):
    SHOTS.mkdir(exist_ok=True)
    with (SHOTS / (name + '.png')).open('wb') as file:
        subprocess.run(['grim', '-o', OUT, '-'], stdout=file, check=True, timeout=6)


def png(path, width, height, paint):
    """Local original art (no network, licensed game art or optional Pillow)."""
    def chunk(kind, data):
        entry = kind + data
        return struct.pack('!I', len(data)) + entry + struct.pack('!I', zlib.crc32(entry))
    scan = bytearray()
    for row in range(height):
        scan.append(0)
        for col in range(width):
            scan.extend(paint(col / width, row / height))
    header = struct.pack('!2I5B', width, height, 8, 2, 0, 0, 0)
    path.write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header) + chunk(b'IDAT', zlib.compress(scan)) + chunk(b'IEND', b''))


def fixture():
    FIXTURE.mkdir(exist_ok=True)
    game = FIXTURE / 'Jogo de verificação – título local'
    game.write_text('#!/bin/sh\nprintf "argv=%s\\nworkdir=%s\\nmarker=%s\\n" "$1" "$PWD" "$XGAMES_FIXTURE"\nsleep 2\n', encoding='utf-8')
    game.chmod(0o700)
    for name in ('pre', 'post'):
        path = FIXTURE / name
        path.write_text(f'#!/bin/sh\nprintf "{name}-hook\\n"\n', encoding='utf-8')
        path.chmod(0o700)
    db = rpc('library.list')
    if db:
        existing = next((g for g in db if g['executable'] == str(game)), None)
        if existing:
            return existing['id']
        raise AssertionError('Use a fresh X Games Lab for fixtures')
    keys = [(66, 88, 119), (89, 111, 90), (117, 71, 85), (83, 74, 115), (117, 98, 68), (70, 95, 116)]
    ids = []
    for i, label in enumerate(('Travessia Polar', 'Estação Boreal', 'Pomar do Vento', 'Arquipélago', 'Linha de Cobre', 'Horizonte de Chuva')):
        palette = keys[i]
        def mountains(x, y):
            edge = .53 + .19 * abs((x * 3.5) % 2 - 1)
            light = 1.5 if y < edge else .75 if y < .82 else .53
            if (x - .67) ** 2 + (y - .28) ** 2 < .007:
                light = 2.1
            return tuple(min(255, int(v * light + (1 - y) * 22)) for v in palette)
        cover = FIXTURE / f'capa-{i}.png'
        png(cover, 216, 324, mountains)
        # Each entry uses an actual selected executable; titles are marked as fixtures.
        executable = game if not i else FIXTURE / f'native-{i}'
        if i:
            executable.write_bytes(game.read_bytes())
            executable.chmod(0o700)
        data = {'name': f'{label} [Lab]', 'method': 'native', 'platform': 'linux', 'executable': str(executable),
                'workdir': str(FIXTURE), 'cover': str(cover), 'args': ['nome com espaço e acento é'],
                'env': {'XGAMES_FIXTURE': 'fixture-ok'},
                'preScript': str(FIXTURE / 'pre'), 'postScript': str(FIXTURE / 'post')}
        if not i:
            banner = FIXTURE / 'arte-panoramica.png'
            png(banner, 660, 280, mountains)
            data['banner'] = str(banner)
        saved = rpc('game.save', game=data)
        ids.append(saved['id'])
        if i % 2 == 0:
            rpc('game.favorite', id=saved['id'], favorite=True)
    collection = rpc('collections.save', name='Jogos de verificação do Lab')
    for game_id in ids[:3]:
        rpc('collections.membership', id=collection['id'], gameId=game_id, member=True)
    return ids[0]


def exercise():
    game_id = fixture()
    launched = rpc('game.launch', id=game_id)
    assert launched['state'] in ('starting', 'running'), launched
    session = lambda: next((s for s in rpc('sessions.list') if s['gameId'] == game_id), None)
    until(lambda: session() and session()['state'] == 'running', 'Native game was not observed')
    until(lambda: session() and session()['state'] == 'stopped', 'Native game did not complete')
    last = rpc('game.logs', id=game_id)[0]
    text = last['text']
    assert 0 <= text.index('pre-hook') < text.index('fixture-ok') < text.index('post-hook'), text
    assert 'nome com espaço e acento é' in text and f'workdir={FIXTURE}' in text, text
    assert last['elapsedSeconds'] > 0, last
    assert any(g['id'] == game_id and g['favorite'] and g['lastPlayed'] for g in rpc('library.list'))
    assert any(game_id in group['gameIds'] for group in rpc('collections.list'))
    print(f'PASS: native session, hooks, argv, env, CWD, records, favorites and collections (game {game_id}).', flush=True)


def visuals(shell_root, all_themes):
    state = until(lambda: current() if current().get('ready') else None, 'Application did not connect')
    assert state['theme'], state
    game_id = fixture()
    for route, label in [('overview', 'visao-geral'), ('library', 'biblioteca-grade'), ('settings', 'configuracoes'),
                         ('runners', 'runners'), ('prefixes', 'prefixos')]:
        qml('open', route)
        until(lambda: current()['route'] == route, route)
        time.sleep(.30)
        capture(label)
    rpc('settings.patch', settings={'view': 'list'})
    qml('open', 'library')
    time.sleep(.40)
    capture('biblioteca-lista')
    rpc('settings.patch', settings={'view': 'grid'})
    qml('game', game_id)
    until(lambda: current()['game'] == game_id, 'Did not open game')
    time.sleep(.30)
    capture('jogo')
    if all_themes:
        def observed():
            snapshot = json.loads(THEME.read_text())
            stage = current()
            return snapshot and stage['theme'] and stage['paper'].lower() == snapshot['roles']['surface'].lower() and stage['scheme'] == snapshot['appearance']['scheme']
        entries = [line.split('\t', 1)[0] for line in iris(shell_root, 'theme', 'list').splitlines() if '\t' in line]
        assert entries, 'Style X theme list was empty'
        print(f'{len(entries)} themes available: {", ".join(entries)}', flush=True)
        for theme in entries:
            iris(shell_root, 'theme', 'apply:' + theme)
            time.sleep(.24)
            until(observed, 'Snapshot not applied: ' + theme)
            assert current()['game'] == game_id, 'Theme change lost the selected game'
            assert current()['contrast'] >= 4.5, f'Primary-action contrast failed: {theme}'
            capture('tema-' + theme)
            print(f'PASS theme token and selection: {theme}', flush=True)
        iris(shell_root, 'theme', 'apply:iris')
        for look in ('apple', 'nothing', 'synth', 'gel', 'prism'):
            iris(shell_root, 'set', 'iris.appearance.look', look)
            for scheme in ('light', 'ink', 'dark'):
                iris(shell_root, 'set', 'iris.appearance.scheme', scheme)
                until(lambda: observed() and current()['look'] == look and current()['scheme'] == scheme,
                      f'Snapshot not applied: {look}/{scheme}')
                assert current()['game'] == game_id
                assert current()['contrast'] >= 4.5, f'Primary-action contrast failed: {look}/{scheme}'
                if scheme == 'light':
                    capture('claro-' + look)
                print(f'PASS Look/scheme: {look}/{scheme}', flush=True)
        iris(shell_root, 'set', 'iris.appearance.motion', 'false')
        until(lambda: current()['reduced'], 'Motion preference did not reach X Games')
        iris(shell_root, 'set', 'iris.appearance.motion', 'true')
        iris(shell_root, 'theme', 'apply:iris')
    def window_command(action, args=''):
        window = next(w for w in json.loads(command('hyprctl', '-j', 'clients')) if w['class'] == 'dev.codezero.XGames')
        selector = '"address:' + window['address'] + '"'
        verb = 'focus' if action == 'focus' else 'window.' + action
        assert command('hyprctl', 'dispatch', f'hl.dsp.{verb}({{window = {selector}{args}}})') == 'ok'
    window_command('focus')
    command('wtype', '-M', 'ctrl', '-k', 'e', '-m', 'ctrl')
    until(lambda: current()['draft'], 'Keyboard could not open game settings')
    iris(shell_root, 'set', 'iris.appearance.scheme', 'light')
    until(lambda: current()['scheme'] == 'light' and current()['draft'], 'Theme change lost the game editor')
    capture('edicao-em-tema-claro')
    command('wtype', '-k', 'Escape')
    until(lambda: not current()['draft'], 'Escape did not close the editor')
    iris(shell_root, 'theme', 'apply:iris')
    window_command('float', ', action = \"toggle\"')
    try:
        window_command('resize', ', x = 680, y = 530, exact = true')
        until(lambda: current()['width'] <= 700 and current()['compact'], 'Small window did not use the compact rail')
        qml('open', 'library')
        capture('biblioteca-compacta')
    finally:
        window_command('float', ', action = \"toggle\"')
    print('PASS: keyboard, editor during live theme change, and 680×530 compact window', flush=True)
    print(f'Captures: {SHOTS}', flush=True)


def materials(shell_root):
    """Exercise the live publisher on the nested output without rewriting its snapshot."""
    until(lambda: current().get('ready'), 'Application did not connect')
    game_id = fixture()
    qml('game', game_id)

    def observed(glass, preset=None):
        snapshot = json.loads(THEME.read_text())
        material = snapshot.get('material', {})
        app = current()
        return material.get('glass') is glass and app['glass'] is glass and app['game'] == game_id \
            and (preset is None or snapshot['appearance']['preset'] == app['preset'] == preset) \
            and app['edge'] == material.get('edge') and app['tint'] == material.get('tint') and app['blur'] == material.get('blur')

    try:
        for theme, preset in (('liquid-glass', 'round'), ('frost', 'soft')):
            iris(shell_root, 'theme', 'apply:' + theme)
            until(lambda: observed(True, preset) and current()['artBlur'], 'Glass did not reach the visible banner: ' + theme)
            capture('material-' + theme)
            print('PASS snapshot and visible local blur:', theme, flush=True)
        iris(shell_root, 'set', 'iris.appearance.glass.mode', 'off')
        until(lambda: observed(False) and not current()['artBlur'], 'Turning glass off did not disable local blur')
        capture('material-solido')
        iris(shell_root, 'set', 'iris.appearance.motion', 'false')
        until(lambda: current()['reduced'], 'Motion preference did not reach X Games')
        qml('open', 'library')
        stage = current()
        assert stage['route'] == 'library' and not stage['animating'] and stage['lift'] == 0 and not stage['artBlur'], stage
        print('PASS glass toggled off live; reduced-motion navigation settled immediately', flush=True)
    finally:
        iris(shell_root, 'theme', 'apply:iris')


def lifecycle():
    session_path = RUNTIME / 'xgames/service.sock'
    with socket.socket(socket.AF_UNIX) as stream:
        assert stream.connect_ex(str(session_path)) != 0, 'Close the existing X Games Lab service and window first'
    env = dict(os.environ, XGAMES_ROOT=str(APP), XGAMES_BACKEND=str(BIN))
    service = subprocess.Popen([str(BIN), 'serve'])
    gui = None
    try:
        until(lambda: rpc('app.info').get('protocol') == 1, 'Service did not bind its private socket')
        gui = subprocess.Popen([str(APP / 'xgames')], env=env)
        until(lambda: current().get('ready'), 'GUI did not connect')
        fixture()
        exe = FIXTURE / 'long-lived-native'
        exe.write_text('#!/bin/sh\nexec sleep 18\n')
        exe.chmod(0o700)
        name = 'Sessão independente [Lab]'
        prior = next((g for g in rpc('library.list') if g['name'] == name), None)
        config = dict(name=name, executable=str(exe), method='native', platform='linux')
        if prior:
            config['id'] = prior['id']
        game_id = rpc('game.save', game=config)['id']
        rpc('game.launch', id=game_id)
        active = lambda: next((s for s in rpc('sessions.list') if s['gameId'] == game_id and s['state'] == 'running'), None)
        before = until(active, 'No observed session before closing')
        clients = lambda: [w for w in json.loads(command('hyprctl', '-j', 'clients')) if w['class'] == 'dev.codezero.XGames']
        window = until(clients, 'No X Games toplevel')[0]
        address = window['address']
        command('hyprctl', 'dispatch', f'hl.dsp.window.close({{ window = "address:{address}" }})')
        assert gui.wait(timeout=4) == 0, 'GUI did not close normally'
        assert active()['startedAt'] == before['startedAt'], 'Closing the GUI interrupted the game'
        command('ryoku-shell', 'reload', timeout=9)
        assert active()['startedAt'] == before['startedAt'], 'Reloading the Shell interrupted the game'
        gui = subprocess.Popen([str(APP / 'xgames')], env=env)
        until(lambda: current().get('ready'), 'New GUI did not recover the connection')
        assert active()['startedAt'] == before['startedAt'], 'Reopening replaced the session'
        assert rpc('game.stop', id=game_id)['state'] in ('stopping', 'stopped')
        until(lambda: any(s['gameId'] == game_id and s['state'] == 'stopped' for s in rpc('sessions.list')),
              'Session was not stopped by the owner')
        print('PASS: same session survived closing the window, reloading Style X and reopening.', flush=True)
    finally:
        if gui is not None and gui.poll() is None:
            gui.terminate()
            gui.wait(timeout=4)
        if service.poll() is None:
            service.terminate()
            service.wait(timeout=4)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=('service', 'fixture', 'exercise', 'visuals', 'themes', 'materials', 'lifecycle'))
    parser.add_argument('--shell-root', default='/preview/upstream')
    args = parser.parse_args()
    guard()
    if args.mode == 'service':
        # Keep a distinct Lab exec namespace alive across closure of the GUI.
        os.execv(str(BIN), [str(BIN), 'serve'])
    elif args.mode == 'fixture':
        print(fixture())
    elif args.mode == 'exercise':
        exercise()
    elif args.mode == 'lifecycle':
        lifecycle()
    elif args.mode == 'materials':
        materials(args.shell_root)
    else:
        visuals(args.shell_root, args.mode == 'themes')


if __name__ == '__main__':
    main()
