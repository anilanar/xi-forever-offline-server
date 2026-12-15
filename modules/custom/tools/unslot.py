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
zone_dir = os.path.join(kit, 'server', 'data', 'zones')
with open(os.path.join(kit, 'server', 'VERSION.txt'), encoding='utf-8') as f:
    version = re.search(r'(?mi)^commit\s+(\w{10})', f.read()).group(1)
backup = os.path.join(kit, 'backups', 'unslot', version)
targets = sorted(os.listdir(zone_dir)) if do_all else ZONES

for zone in targets:
    path = os.path.join(zone_dir, zone, 'mobs.yaml')
    if not os.path.isfile(path):
        print('%s : no mobs.yaml' % zone)
        continue
    zb = os.path.join(backup, zone)
    orig = os.path.join(zb, 'mobs.yaml')
    src = orig if os.path.isfile(orig) else path
    with open(src, encoding='utf-8', newline='') as f:
        text = f.read()
    nl = '\r\n' if '\r\n' in text else '\n'
    lines = re.split(r'\r?\n', text)

    if 'slots:' not in lines:
        print('%s : no slots' % zone)
        continue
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

    aggro_template, template, aggro_id = set(), {}, set()
    section, name = '', None
    for l in lines[:start]:
        m = re.match(r'^(\w+):', l)
        if m:
            section, name = m.group(1).lower(), None
            continue
        m = re.match(r'^  ([A-Za-z0-9_\-]+):\s*$', l)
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
        os.makedirs(zb, exist_ok=True)
        shutil.copyfile(path, orig)

    out = lines[:start]
    if keep:
        out.append('slots:')
        for b in keep:
            out.extend(b)
    out.extend(lines[end:])
    while out and out[-1] == '':
        out.pop()
    if text.endswith('\n'):
        out.append('')
    with open(path, 'w', encoding='utf-8', newline='') as f:
        f.write(nl.join(out))
    summary = ', '.join('%dx %s' % (c, n) for n, c in Counter(removed_names).items())
    print('%s : freed %d shared spawns (%s), kept %d (aggressive or lottery)' % (zone, removed, summary, len(keep)))
