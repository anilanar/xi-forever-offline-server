#!/usr/bin/env python3
# Builds modules/custom/lua/bots_nm_data.lua: the lottery NMs of the field (bots_nm.lua camps them).
# Source: data/zones/<zone>/mobs.yaml "slots:" blocks where a member has a chance (the NM) and the
# other members have none (its placeholders), plus templates (level, behaviors, drops) and regions.yaml.
# Written for Anil 2026-12-14. Run again after a launcher server update:
#   python3 gen_bots_nm_data.py <server dir> > <server dir>/modules/custom/lua/bots_nm_data.lua
import os
import sys

import yaml

SERVER = sys.argv[1] if len(sys.argv) > 1 else '.'
ZONES = os.path.join(SERVER, 'data', 'zones')
# per 1000, as lua_loot.cpp
RATE = {'always': 1000, 'very_common': 240, 'common': 150, 'uncommon': 100, 'rare': 50,
        'very_rare': 10, 'super_rare': 5, 'ultra_rare': 1}
SKIP_PREFIX = ('abyssea_', 'dynamis_', 'walk_of_echoes', 'escha_', 'reisenjima', 'temenos', 'apollyon',
               'nyzul', 'ru_aun', 'everbloom', 'riverne', 'sealions_den', 'boneyard_gully', 'bearclaw',
               'balgas_dais', 'horlais_peak', 'waughroon_shrine', 'ghelsba_outpost', 'chamber_of_oracles',
               'throne_room', 'qubia_arena', 'spire_of', 'monarch_linn', 'mine_shaft', 'hall_of_the_gods_')


class Loader(yaml.SafeLoader):
    pass


def rate_of(c):
    if isinstance(c, (int, float)):
        return int(c)
    return RATE.get(str(c), 0)


def centroid(poly):
    n = len(poly)
    return [sum(p[0] for p in poly) / n, sum(p[1] for p in poly) / n, sum(p[2] for p in poly) / n]


def drops_of(tpl):
    out = []
    loot = (tpl or {}).get('loot') or {}
    for d in loot.get('drops') or []:
        r = rate_of(d.get('chance'))
        if r <= 0:
            continue
        if d.get('item'):
            out.append((d['item'], r))
        elif isinstance(d.get('one_of'), list):
            k = len(d['one_of'])
            for it in d['one_of']:
                out.append((it, max(1, r // k)))
        elif isinstance(d.get('one_of'), dict):
            tot = sum(v for v in d['one_of'].values()) or 1
            for it, w in d['one_of'].items():
                out.append((it, max(1, r * w // tot)))
    return out


def items():
    # name -> (id, ex): from sql/item_basic.sql (xi.item does not name every item)
    out = {}
    f = os.path.join(SERVER, 'sql', 'item_basic.sql')
    if not os.path.exists(f):
        return out
    import re
    with open(f, encoding='utf-8', errors='replace') as fh:
        for line in fh:
            if not line.startswith('INSERT INTO `item_basic`'):
                continue
            m = re.match(r"INSERT INTO `item_basic` VALUES \((\d+),\d+,'([^']*)'", line)
            if not m:
                continue
            ex = ('@FLAG_EX' in line) or ('@FLAG_NOAUCTION' in line)
            out.setdefault(m.group(2), (int(m.group(1)), ex))
    return out


def main():
    rows = []
    ITEMS = items()
    for zone in sorted(os.listdir(ZONES)):
        # (the _s zones are Wings of the Goddess past areas: ENABLE_WOTG is off on Anil's server)
        if zone.startswith(SKIP_PREFIX) or zone.endswith('_s'):
            continue
        f = os.path.join(ZONES, zone, 'mobs.yaml')
        if not os.path.exists(f):
            continue
        with open(f, encoding='utf-8') as fh:
            text = fh.read()
        if '\nslots:' not in text or 'chance:' not in text.split('\nslots:')[-1]:
            continue
        doc = yaml.load(text, Loader=Loader) or {}
        tpls = doc.get('templates') or {}
        spawns = doc.get('spawns') or {}
        regions = {}
        rf = os.path.join(ZONES, zone, 'regions.yaml')
        if os.path.exists(rf):
            with open(rf, encoding='utf-8') as fh:
                regions = (yaml.load(fh, Loader=Loader) or {}).get('regions') or {}

        def pos_of(sid):
            s = spawns.get(sid) or {}
            if s.get('region') and regions.get(s['region'], {}).get('poly'):
                return centroid(regions[s['region']]['poly'])
            at = s.get('at')
            if at and not (at[0] == 1 and at[1] == 1 and at[2] == 1):
                return at[:3]
            return None

        def tpl_of(sid):
            s = spawns.get(sid) or {}
            return s.get('template'), tpls.get(s.get('template')) or {}

        def behav(sid, key):
            s = spawns.get(sid) or {}
            name, t = tpl_of(sid)
            b = dict(((t.get('attributes') or {}).get('behaviors') or {}))
            b.update(s.get('behaviors') or {})
            return bool(b.get(key))

        def respawn(sid):
            s = spawns.get(sid) or {}
            name, t = tpl_of(sid)
            r = ((s.get('spawn') or {}).get('respawn') or ((t.get('attributes') or {}).get('spawn') or {}).get('respawn'))
            return int(r) if r else None

        byNm = {}
        for slot in doc.get('slots') or []:
            members = slot.get('members') or {}
            nms = [(sid, m) for sid, m in members.items() if isinstance(m, dict) and m.get('chance')]
            phs = [sid for sid, m in members.items() if not (isinstance(m, dict) and m.get('chance'))]
            if not nms or not phs:
                continue
            for sid, m in nms:
                name, t = tpl_of(sid)
                if not name:
                    continue
                e = byNm.setdefault(name, {'nms': [], 'slots': [], 'lv': [999, 0], 'tpl': t, 'sid': sid})
                e['nms'].append(sid)
                lv = (spawns.get(sid) or {}).get('level') or [0, 0]
                e['lv'][0] = min(e['lv'][0], lv[0])
                e['lv'][1] = max(e['lv'][1], lv[-1])
            name = tpl_of(nms[0][0])[0]
            if not name:
                continue
            ph = phs[0]
            phlv = (spawns.get(ph) or {}).get('level') or [0, 0]
            p = pos_of(ph) or pos_of(nms[0][0])
            byNm[name]['slots'].append({
                'ph': phs, 'nm': [s for s, _ in nms], 'chance': int(nms[0][1].get('chance')),
                'cooldown': int(nms[0][1].get('cooldown') or 0), 'respawn': respawn(ph) or 330,
                'phlv': phlv[-1], 'pos': p,
            })

        for name, e in byNm.items():
            if not e['slots'] or e['lv'][1] <= 0:
                continue
            drops = drops_of(e['tpl'])
            rows.append((zone, name, e, drops, behav(e['sid'], 'aggressive'), behav(e['sid'], 'links'),
                         behav(e['sid'], 'true_detection')))

    w = sys.stdout.write
    w('-- generated by gen_bots_nm_data.py (backups\\bots\\nm) from data/zones/*/mobs.yaml: lottery NMs and their\n')
    w('-- placeholders. Do not edit by hand: run the script again after a server update.\n')
    w('-- { zone folder, NM name, lvMin, lvMax, aggressive, links, true sight, drops { item, per 1000, item id, 1 = Ex/no auction },\n')
    w('--   slots { { ph ids, nm ids, chance (percent), cooldown s, ph respawn s, ph level, x, y, z } } }\n')
    w('return {\n')
    for zone, name, e, drops, aggro, links, ts in rows:
        ds = ', '.join("{ '%s', %d, %d, %d }" % (i, r, ITEMS.get(i, (0, False))[0], 1 if ITEMS.get(i, (0, False))[1] else 0)
                       for i, r in drops)
        sl = []
        for s in e['slots']:
            p = s['pos'] or [0, 0, 0]
            sl.append('{ { %s }, { %s }, %d, %d, %d, %d, %.1f, %.1f, %.1f }' % (
                ', '.join(str(x) for x in s['ph']), ', '.join(str(x) for x in s['nm']), s['chance'], s['cooldown'],
                s['respawn'], s['phlv'], p[0], p[1], p[2]))
        w("    { '%s', '%s', %d, %d, %s, %s, %s, { %s },\n        { %s } },\n" % (
            zone, name, e['lv'][0], e['lv'][1], str(aggro).lower(), str(links).lower(), str(ts).lower(), ds,
            ',\n          '.join(sl)))
    w('}\n')
    sys.stderr.write('%d lottery NMs\n' % len(rows))


main()
