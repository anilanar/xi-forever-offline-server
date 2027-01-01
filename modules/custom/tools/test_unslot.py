"""Tests for unslot.py and unslot.ps1: this checkout's Valkurm Dunes files and made-up ones, in a temp folder.

  python modules/custom/tools/test_unslot.py        (needs pyyaml; the .ps1 half needs Windows PowerShell or pwsh)
"""

import os
import shutil
import subprocess
import sys
import tempfile
import unittest

import yaml

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '..', '..', '..'))
CORE = 'data/zones/valkurm_dunes/mobs.yaml'
PHOENIX = 'modules/phoenix/data/zones/valkurm_dunes/mobs.yaml'
ERA = 'modules/era/data/zones/valkurm_dunes/mobs.yaml'
BACKUP = 'backups/unslot/0123456789/'
PAIRS = {(17199000 + crab, 17199000 + leech) for crab, leech in (
    (281, 286), (282, 287), (283, 288), (313, 317), (314, 318), (399, 404), (400, 405), (401, 406))}

SMALL_CORE = """templates:

  Crab:
    id: 1
  Leech:
    id: 2
  Ghoul:
    id: 3
    attributes:
      behaviors:
        aggressive: true

spawns:
  101:
    template: Crab
  102:
    template: Leech
  103:
    template: Crab
  104:
    template: Ghoul

slots:
  - members:
      101: {} # Crab
      102: {} # Leech
  - members:
      103: {} # Crab
      104: {} # Ghoul
"""
PASSIVE = 'slots:\n  - members:\n      101: {} # Crab\n      102: {} # Leech\n'


def merge(base, patch):
    """RFC 7396, as mergeYaml in src/map/data/yaml/merge.cpp: maps merge by key, everything else is replaced whole."""
    if not isinstance(patch, dict):
        return patch
    out = dict(base) if isinstance(base, dict) else {}
    for key, value in patch.items():
        if value is None:
            out.pop(key, None)
        else:
            out[key] = merge(out.get(key), value)
    return out


def ids(slots):
    return [tuple(slot['members']) for slot in slots or []]


class Rules:
    """The cases, run once for each of the two scripts."""

    def setUp(self):
        self.kit = tempfile.mkdtemp(prefix='unslot-test-')
        self.addCleanup(shutil.rmtree, self.kit)
        self.write('VERSION.txt', 'XI: Forever Offline server v0\ncommit 0123456789abcdef\n')

    def path(self, name):
        return os.path.join(self.kit, 'server', name)

    def write(self, name, text):
        os.makedirs(os.path.dirname(self.path(name)), exist_ok=True)
        with open(self.path(name), 'w', encoding='utf-8', newline='') as f:
            f.write(text)

    def read(self, name):
        with open(self.path(name), encoding='utf-8', newline='') as f:
            return f.read()

    def small(self, init, **overlays):
        self.write(CORE, SMALL_CORE)
        self.write('modules/init.txt', init)
        for name, text in overlays.items():
            self.write({'phoenix': PHOENIX, 'era': ERA}[name], text)

    def loaded(self, *overlays):
        data = yaml.safe_load(self.read(CORE))
        for name in overlays:
            data = merge(data, yaml.safe_load(self.read(name)))
        return data

    def test_valkurm_dunes(self):
        for name in (CORE, PHOENIX, 'modules/init.txt'):
            os.makedirs(os.path.dirname(self.path(name)), exist_ok=True)
            shutil.copyfile(os.path.join(ROOT, name), self.path(name))
        original = self.read(PHOENIX)
        before = self.loaded(PHOENIX)
        self.assertLessEqual(PAIRS, set(ids(before['slots'])))

        self.run_tool()

        after = self.loaded(PHOENIX)
        # exactly the 8 pairs go: every other slot stays in its order, with its chance and cooldown
        self.assertEqual([s for s in before['slots'] if tuple(s['members']) not in PAIRS], after['slots'])
        self.assertIn({'members': {17199434: {}, 17199438: {'chance': 15, 'cooldown': 3600}}}, after['slots'])
        self.assertIn({'members': {17199562: {}, 17199564: {'chance': 15, 'cooldown': 3600}}}, after['slots'])
        self.assertEqual(before['templates'], after['templates'])
        self.assertFalse(PAIRS & set(ids(self.loaded()['slots'])))
        # the overlay's own text around the list (comments, drops) is untouched, and its original is kept
        for part in (0, 1):
            cut = ('slots:', 'templates:')[part]
            self.assertEqual(original.split(cut)[part], self.read(PHOENIX).split(cut)[part])
        self.assertEqual(original, self.read('../' + BACKUP + PHOENIX))

        # a second run changes nothing
        once = self.read(CORE), self.read(PHOENIX)
        self.run_tool()
        self.assertEqual(once, (self.read(CORE), self.read(PHOENIX)))
        self.assertEqual(original, self.read('../' + BACKUP + PHOENIX))

    def test_an_emptied_overlay_list_stays_a_list(self):
        # without the key the main file's list would come back
        self.small('phoenix/data\n', phoenix=PASSIVE)
        self.run_tool()
        self.assertEqual([], self.loaded(PHOENIX)['slots'])

    def test_only_listed_modules(self):
        self.small('# phoenix/data\nera/lua/x.lua # any line of a module loads its data folder\n', phoenix=PASSIVE, era=PASSIVE)
        self.run_tool()
        self.assertEqual(PASSIVE, self.read(PHOENIX))
        self.assertEqual([], yaml.safe_load(self.read(ERA))['slots'])

    def test_an_overlay_can_make_a_mob_aggressive(self):
        spawns = '\nspawns:\n  102: # this one\n    attributes:\n      behaviors:\n        aggressive: true\n'
        self.small('phoenix/data\nera/data\n', phoenix=PASSIVE, era=spawns.lstrip())
        self.run_tool()
        self.assertEqual([(101, 102)], ids(self.loaded(PHOENIX, ERA)['slots']))

    def test_overlay_of_a_zone_without_slots(self):
        self.small('phoenix/data\n', phoenix=PASSIVE)
        self.write(CORE, SMALL_CORE.split('slots:')[0])
        self.run_tool()
        self.assertEqual([], self.loaded(PHOENIX)['slots'])

    def test_no_module_list(self):
        self.write(CORE, SMALL_CORE)
        self.run_tool()
        self.assertEqual([(103, 104)], ids(self.loaded()['slots']))


class Python(Rules, unittest.TestCase):
    def run_tool(self):
        subprocess.run([sys.executable, os.path.join(HERE, 'unslot.py'), self.kit], check=True, capture_output=True)


class PowerShell(Rules, unittest.TestCase):
    def run_tool(self):
        script = os.path.join(HERE, 'unslot.ps1')
        shell = shutil.which('powershell') or shutil.which('pwsh')
        if not shell:
            self.skipTest('no PowerShell here')
        with open(script, encoding='utf-8') as f:
            # a script that does not know -Kit would work on the real server folder
            self.assertIn('[string]$Kit', f.read())
        subprocess.run([shell, '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script, '-Kit', self.kit],
                       check=True, capture_output=True)


if __name__ == '__main__':
    unittest.main()
