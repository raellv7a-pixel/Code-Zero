"""Pure fixtures: no root, NetworkManager, UFW or live firewall access."""

import importlib.machinery
import importlib.util
from ipaddress import IPv4Interface
from pathlib import Path
import sys
import unittest
from unittest.mock import Mock, patch


loader = importlib.machinery.SourceFileLoader('iris_hotspot_firewall', str(Path(__file__).with_name('iris-hotspot-firewall')))
spec = importlib.util.spec_from_loader(loader.name, loader)
firewall = importlib.util.module_from_spec(spec)
sys.modules[loader.name] = firewall
loader.exec_module(firewall)

UUID = '12345678-1234-1234-1234-123456789abc'
POLICIES = {'INPUT': 'DROP', 'FORWARD': 'DROP', 'OUTPUT': 'ACCEPT'}
STATUS = 'Status: active\nDefault: deny (incoming), allow (outgoing), deny (routed)'


def string(data):
    return {'type': 's', 'data': data}


def profile():
    return {
        'connection': {'id': string('RyokuHotspot'), 'uuid': string(UUID), 'type': string('802-11-wireless')},
        '802-11-wireless': {'mode': string('ap')},
        'ipv4': {'method': string('shared')},
        'user': {'data': {'type': 'a{ss}', 'data': {'example.setting': 'preserved', 'ryoku.hotspot.owner': '1'}}},
    }


def default_rules():
    rules = []
    for direction in ('input', 'output', 'forward'):
        stages = ['before-logging', 'before', 'after', 'after-logging', 'reject']
        if direction != 'forward':
            stages.append('track')
        rules.extend((direction.upper(), '-j', f'ufw-{stage}-{direction}') for stage in stages)
    for direction in ('input', 'forward'):
        chain = 'ufw-before-' + direction
        rules.append((chain, '-m', 'conntrack', '--ctstate', 'RELATED,ESTABLISHED', '-j', 'ACCEPT'))
        if direction == 'input':
            rules.append((chain, '-j', 'ufw-not-local'))
        rules.append((chain, '-j', 'ufw-user-' + direction))
    rules.extend(('ufw-not-local', '-m', 'addrtype', '--dst-type', kind, '-j', 'RETURN')
                 for kind in ('LOCAL', 'MULTICAST', 'BROADCAST'))
    rules.extend([('ufw-not-local', '-m', 'limit', '--limit', '3/min', '-j', 'ufw-logging-deny'),
                  ('ufw-not-local', '-j', 'DROP'),
                  ('ufw-after-input', '-p', 'udp', '-m', 'udp', '--dport', '67', '-j', 'ufw-skip-to-policy-input'),
                  ('ufw-skip-to-policy-input', '-j', 'DROP')])
    return rules



def native_nat():
    def match(field, op):
        return {'match': {'op': op, 'left': {'payload': {'protocol': 'ip', 'field': field}},
                          'right': {'prefix': {'addr': '10.42.0.0', 'len': 24}}}}
    shared = {'family': 'ip', 'table': 'nm-shared-wlan0'}
    hooks = [{'chain': {'family': 'ip', 'table': 'filter', 'type': 'filter', 'prio': 0,
                        'name': name.upper(), 'hook': name}} for name in ('input', 'output', 'forward')]
    return [*hooks, {'chain': dict(shared, name='nat_postrouting', hook='postrouting', type='nat', prio=100, policy='accept')},
            {'rule': dict(shared, chain='nat_postrouting', expr=[match('saddr', '=='), match('daddr', '!='), {'masquerade': None}])}]


class DetectionTests(unittest.TestCase):
    def test_only_applied_canonical_owned_profile(self):
        config = profile()
        selected = Mock(return_value=config)
        self.assertEqual(firewall.hotspot_device(UUID + ':wlan0', lambda _: 'RyokuHotspot', selected), 'wlan0')
        selected.assert_called_once_with('wlan0')
        config['ipv4']['method'] = string('auto')
        with self.assertRaises(firewall.Unsupported):
            firewall.hotspot_device(UUID + ':wlan0', lambda _: 'RyokuHotspot', selected)
        selected.reset_mock()
        with self.assertRaises(firewall.Unsupported):
            firewall.hotspot_device(UUID + ':wlan0', lambda _: 'Hotspot', selected)
        selected.assert_not_called()

    def test_only_default_policy_routing(self):
        rules = [{'priority': priority, 'src': 'all', 'table': table}
                 for priority, table in ((0, 'local'), (32766, 'main'), (32767, 'default'))]
        self.assertTrue(firewall.conventional_routes(rules))
        rules.insert(1, {'priority': 100, 'src': 'all', 'table': '100', 'fwmark': 1})
        self.assertFalse(firewall.conventional_routes(rules))

    @patch.object(firewall, 'run', return_value=STATUS)
    def test_custom_deny_is_not_bypassed(self, _run):
        fixture = default_rules()
        firewall.verify_ufw(POLICIES, fixture)
        for chain in ('ufw-user-forward', 'ufw-after-forward', 'ufw-after-logging-input'):
            with self.subTest(chain=chain), self.assertRaises(firewall.Unsupported):
                firewall.verify_ufw(POLICIES, fixture + [(chain, '-j', 'DROP')])

    def test_native_nat_must_match_without_competing_hooks(self):
        scope = firewall.Scope('wlan0', 'enp4s0', IPv4Interface('10.42.0.1/24'))
        nat = native_nat()
        firewall.verify_nft(nat, scope)
        with self.assertRaises(firewall.Unsupported):
            firewall.verify_nft(nat, firewall.Scope('wlan0', 'enp4s0', IPv4Interface('10.43.0.1/24')))
        with self.assertRaises(firewall.Unsupported):
            firewall.verify_nft(nat + [{'chain': {'family': 'inet', 'table': 'custom', 'name': 'input', 'hook': 'input'}}], scope)


class OwnershipTests(unittest.TestCase):
    def setUp(self):
        self.scope = firewall.Scope('wlan0', 'enp4s0', IPv4Interface('10.42.0.1/24'))
        self.rules = list(self.scope.rules())

    def test_only_exact_owned_rules_removed(self):
        untagged = self.rules[-1][:-6] + self.rules[-1][-2:]
        tagged = firewall.owned_rules([untagged, *self.rules])
        self.assertEqual(tagged, self.rules)
        batch = firewall.transaction('-D', tagged)
        self.assertEqual(batch.count('\n-D '), 6)
        self.assertNotIn('MASQUERADE', batch)
        self.assertIn('-s 10.42.0.0/24 -i wlan0 -o enp4s0', batch)
        for invalid in (self.rules[-1][:-1] + ('DROP',), self.rules[-1] + ('-m', 'random')):
            with self.subTest(invalid=invalid), self.assertRaises(firewall.Unsupported):
                firewall.owned_rules([invalid])
        with self.assertRaises(firewall.Unsupported):
            firewall.owned_rules([self.rules[0], self.rules[0]])

    def test_scope_rejects_wildcard_and_nonprivate_network(self):
        for device, address in (('wlan+', '10.42.0.1/24'), ('wlan0', '203.0.113.1/24')):
            with self.subTest(device=device, address=address), self.assertRaises(firewall.Unsupported):
                firewall.Scope(device, 'enp4s0', IPv4Interface(address))

    def test_diagnosis_apply_reapply_and_revert(self):
        fixture = default_rules()

        def fake_run(tool, *_args, data=None):
            if tool == 'ufw':
                return STATUS
            self.assertEqual(tool, 'iptables-restore')
            lines = data.splitlines()
            self.assertEqual((lines[0], lines[-1]), ('*filter', 'COMMIT'))
            for line in lines[1:-1]:
                verb, *rulespec = line.split()
                if verb == '-A':
                    fixture.append(tuple(rulespec))
                else:
                    self.assertEqual(verb, '-D')
                    fixture.remove(tuple(rulespec))

        with (patch.object(firewall.Path, 'read_text', return_value='ID=cachyos\n'),
              patch.object(firewall, 'filter_snapshot', side_effect=lambda: (POLICIES, fixture.copy())),
              patch.object(firewall, 'discover', return_value=self.scope),
              patch.object(firewall, 'json_run', return_value={'nftables': native_nat()}),
              patch.object(firewall, 'run', side_effect=fake_run)):
            self.assertEqual(firewall.operate('diagnose')[0], 'ready')
            self.assertEqual(fixture, default_rules())
            with patch.object(firewall, 'run', side_effect=lambda tool, *_args, **_kw: STATUS if tool == 'ufw' else ''):
                self.assertIn('could not be confirmed', firewall.operate('apply')[1])
            self.assertEqual(firewall.operate('apply')[0], 'applied')
            self.assertEqual(firewall.operate('apply')[0], 'applied')
            self.assertEqual(fixture, default_rules() + self.rules)
            self.assertEqual(firewall.operate('revert')[0], 'reverted')
            self.assertEqual(firewall.operate('revert')[0], 'reverted')
            self.assertEqual(fixture, default_rules())


if __name__ == '__main__':
    unittest.main()
