# Python port of unslot.ps1 (same rules, same backup folder), for machines without PowerShell.
#   python unslot.py <kit dir> [--all]
# See unslot.ps1 for what it does and why. The zone list there and here must match.
import os
import re
import shutil
import sys
from collections import Counter

ZONES = ['valkurm_dunes']

kit = sys.argv[1]
do_all = '--all' in sys.argv[2:]
server = os.path.join(kit, 'server')
zone_dir = os.path.join(server, 'data', 'zones')
with open(os.path.join(server, 'VERSION.txt'), encoding='utf-8') as f:
    version = re.search(r'(?mi)^commit\s+(\w{10})', f.read()).group(1)
backup = os.path.join(kit, 'backups', 'unslot', version)
targets = sorted(os.listdir(zone_dir)) if do_all else ZONES



def data_modules():
    """The data folders modules/init.txt loads, in its order (getDataModulePaths in src/map/data/yaml/merge.cpp)."""
    init = os.path.join(server, 'modules', 'init.txt')
    if not os.path.isfile(init):
        return []
    found = []
    with open(init, encoding='utf-8') as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith('#'):
                continue
            parts = [p for p in re.split(r'[\\/]', line) if p]
            if 'data' not in parts:
                parts = [parts[0], 'data']
            if parts not in found:
                found.append(parts)
    return found


def read_lines(path, orig):
    with open(orig if os.path.isfile(orig) else path, encoding='utf-8', newline='') as f:
        text = f.read()
    return text, re.split(r'\r?\n', text)


modules = data_modules()
for zone in targets:
    # the main file, then the overlays: (label, file, kept original)
    files = [(zone, os.path.join(zone_dir, zone, 'mobs.yaml'), os.path.join(backup, zone, 'mobs.yaml'))]
    if not os.path.isfile(files[0][1]):
        print('%s : no mobs.yaml' % zone)
        continue
    for parts in modules:
        rel = os.path.join('modules', *parts, 'zones', zone, 'mobs.yaml')
        if os.path.isfile(os.path.join(server, rel)):
            files.append(('%s, overlay %s' % (zone, '/'.join(parts)), os.path.join(server, rel), os.path.join(backup, rel)))
    sources = [read_lines(path, orig) for _, path, orig in files]

    # which mobs are aggressive, over all files: a later file's template wins, "aggressive: true" in any of them counts
    aggro_template, template, aggro_id = set(), {}, set()
    for _, lines in sources:
        section, name = '', None
        for l in lines:
            m = re.match(r'^(\w+):', l)
            if m:
                section, name = m.group(1).lower(), None
                continue
            m = re.match(r'^  ([A-Za-z0-9_\-]+):\s*(#.*)?$', l)
            if m:
                name = m.group(1).lower()
                continue
            if not name:
                continue
            if section == 'templates' and re.match(r'^\s+aggressive:\s*true', l, re.I):
                aggro_template.add(name)
            if section == 'spawns':
                m = re.match(r'^\s+template:\s*(\S+)', l, re.I)
                if m:
                    template[name] = m.group(1)
                if re.match(r'^\s+aggressive:\s*true', l, re.I):
                    aggro_id.add(name)

    def is_aggro(i):
        if i in aggro_id:
            return True
        t = template.get(i)
        return (not t) or t.lower() in aggro_template

    for n, ((label, path, orig), (text, lines)) in enumerate(zip(files, sources)):
        if 'slots:' not in lines:
            if n == 0:
                print('%s : no slots' % label)
            continue
        nl = '\r\n' if '\r\n' in text else '\n'
        start = lines.index('slots:')
        end = len(lines)
        for i in range(start + 1, len(lines)):
            if re.match(r'^\S', lines[i]):
                end = i
                break

        blocks, cur = [], None
        for i in range(start + 1, end):
            if re.match(r'^\s*- members:', lines[i], re.I):
                if cur:
                    blocks.append(cur)
                cur = [lines[i]]
            elif cur is not None:
                cur.append(lines[i])
        if cur:
            blocks.append(cur)

        keep, removed_names = [], []
        for b in blocks:
            bt = '\n'.join(b)
            ids = re.findall(r'(?m)^\s+(\d+):', bt)
            lottery = re.search(r'(?i)\b(chance|cooldown)\s*:', bt)
            aggro = any(is_aggro(i) for i in ids)
            if lottery or aggro or not ids:
                keep.append(b)
            else:
                removed_names.append('/'.join(template.get(i, '') for i in ids))
        removed = len(blocks) - len(keep)

        if not os.path.isfile(orig):
            os.makedirs(os.path.dirname(orig), exist_ok=True)
            shutil.copyfile(path, orig)

        out = lines[:start]
        if keep:
            out.append('slots:')
            for b in keep:
                out.extend(b)
        elif n > 0:
            out.append('slots: []')  # without the key the main file's list would load
        out.extend(lines[end:])
        while out and out[-1] == '':
            out.pop()
        if text.endswith('\n'):
            out.append('')
        with open(path, 'w', encoding='utf-8', newline='') as f:
            f.write(nl.join(out))
        summary = ', '.join('%dx %s' % (c, name) for name, c in Counter(removed_names).items())
        print('%s : freed %d shared spawns (%s), kept %d (aggressive or lottery)' % (label, removed, summary, len(keep)))
