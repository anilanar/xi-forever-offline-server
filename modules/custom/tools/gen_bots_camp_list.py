"""Writes modules/custom/lua/bots_camp_list_data.lua (and bots_camp_list_data.json for the chat helpers): the exp camps of
this world, for bots_hunt.lua (which zones a bot party goes to at each level), bots_camp_list.lua (what bots say about
camps in shouts, linkshell lines and AI chat) and bots_chat_ai.py.

Source: modules/custom/tools/bots_camp_list_source.json, written by hand:
    zones  {zone id: {name, short (what players typed), where (the usual spot, optional), risk (optional)}}
    bands  [[lowest level, highest level, zone id, weight], ...] - the same rows bots_hunt.lua's PARTY_AREAS held:
           every row whose levels hold a party's level takes part in its weighted draw
    avoid  [{zone, name, below, why}] - zones no party should camp in below that level (the AI is told so)
plus the server's own monsters: data/zones/<zone>/mobs.yaml, then modules/phoenix/data/zones/<zone>/mobs.yaml (a
template there replaces the core one of the same name). For each band: the prey a party of those levels fights
(levels lowest-3 .. highest+4, normal spawns, not notorious), and the aggressive monsters 3+ levels over the band
that roam there (and night spawns), as risks.
    python modules/custom/tools/gen_bots_camp_list.py        (any folder; plain Python 3, no packages)
"""
import json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
CUSTOM = os.path.normpath(os.path.join(HERE, '..'))
ROOT = sys.argv[1] if len(sys.argv) > 1 else os.path.normpath(os.path.join(CUSTOM, '..', '..'))  # optional: the server folder
CORE = os.path.join(ROOT, 'data', 'zones')
PHX = os.path.join(ROOT, 'modules', 'phoenix', 'data', 'zones')
ENUM = os.path.join(ROOT, 'scripts', 'enum', 'zone.codegen.lua')
SOURCE = os.path.join(HERE, 'bots_camp_list_source.json')
OUT_LUA = os.path.join(CUSTOM, 'lua', 'bots_camp_list_data.lua')
OUT_JSON = os.path.join(CUSTOM, 'lua', 'bots_camp_list_data.json')

PREY_BELOW, PREY_ABOVE = 3, 4   # a party's targets: weakest-3 .. highest+span+cap (bots_hunt.lua levelRange)
THREAT_OVER = 3                 # an aggressive monster this many levels over the band's top is a risk
SKIP_TYPES = {'notorious', 'event', 'fished', 'scripted', 'battlefield'}

TOP = re.compile(r'^([A-Za-z_]+):')
TEMPLATE = re.compile(r'^  (\S[^:]*):\s*$')
TYPE = re.compile(r'^\s+type:\s*\[([^\]]*)\]')
DISPLAY = re.compile(r'^\s+display_name:\s*(\S+)')
AGGRO = re.compile(r'^\s+aggressive:\s*true')
SPAWN = re.compile(r'^  (\d+):\s*$')
USES = re.compile(r'^    template:\s*(\S+)')
SCRIPT = re.compile(r'^    script:\s*(\S+)')
LEVEL = re.compile(r'^    level:\s*\[?\s*(\d+)\s*(?:,\s*(\d+))?')


def read(path):
    """({template: {types, aggressive, display}}, {mob id: {template, script, lo, hi}})"""
    temps, spawns, section, cur, sid = {}, {}, None, None, None
    with open(path, encoding='utf-8') as f:
        for line in f:
            m = TOP.match(line)
            if m:
                section, cur, sid = m.group(1), None, None
                continue
            if section == 'templates':
                m = TEMPLATE.match(line)
                if m:
                    cur = m.group(1)
                    temps[cur] = {'types': set(), 'aggressive': False, 'display': None}
                    continue
                if not cur:
                    continue
                m = TYPE.match(line)
                if m:
                    temps[cur]['types'] |= {k.strip() for k in m.group(1).split(',') if k.strip()}
                    continue
                m = DISPLAY.match(line)
                if m:
                    temps[cur]['display'] = m.group(1)
                    continue
                if AGGRO.match(line):
                    temps[cur]['aggressive'] = True
            elif section == 'spawns':
                m = SPAWN.match(line)
                if m:
                    sid = int(m.group(1))
                    spawns[sid] = {}
                    continue
                if sid is None:
                    continue
                m = USES.match(line)
                if m:
                    spawns[sid]['template'] = m.group(1)
                    continue
                m = SCRIPT.match(line)
                if m:
                    spawns[sid]['script'] = m.group(1)
                    continue
                m = LEVEL.match(line)
                if m:
                    lo = int(m.group(1))
                    spawns[sid]['lo'], spawns[sid]['hi'] = lo, int(m.group(2) or lo)
    return temps, spawns


def zone_mobs(folder):
    """[(name, lo, hi, aggressive, night)] for the normal spawns of a zone"""
    temps, spawns = read(os.path.join(CORE, folder, 'mobs.yaml'))
    phx = os.path.join(PHX, folder, 'mobs.yaml')
    if os.path.exists(phx):
        t2, s2 = read(phx)
        temps.update(t2)
        spawns.update(s2)
    out = []
    for s in spawns.values():
        t = temps.get(s.get('template'))
        if not t or 'lo' not in s or t['types'] & SKIP_TYPES:
            continue
        name = (t['display'] or s.get('script') or s['template']).replace('_', ' ')
        night = bool(t['types'] & {'at_night', 'at_evening'})
        out.append((name, s['lo'], s['hi'], t['aggressive'], night))
    return out


def summarize(mobs, lo, hi):
    """[(name, lo, hi, count)] merged by name, the most common first"""
    by = {}
    for name, a, b, aggr, night in mobs:
        if b < lo or a > hi:
            continue
        e = by.setdefault(name, [a, b, 0])
        e[0], e[1], e[2] = min(e[0], a), max(e[1], b), e[2] + 1
    return sorted(((n, e[0], e[1], e[2]) for n, e in by.items()), key=lambda x: -x[3])


def lv(a, b):
    return 'Lv%d' % a if a == b else 'Lv%d-%d' % (a, b)


def band_info(mobs, lo, hi):
    prey = summarize([m for m in mobs if not m[3]], lo - PREY_BELOW, hi + PREY_ABOVE)
    if not prey:  # only aggressive ones at these levels: those are the prey then
        prey = summarize(mobs, lo - PREY_BELOW, hi + PREY_ABOVE)
    over = summarize([m for m in mobs if m[3] and not m[4]], hi + THREAT_OVER, 999)
    night = summarize([m for m in mobs if m[3] and m[4]], hi + 1, 999)
    risks = ['%s %s' % (n, lv(a, b)) for n, a, b, c in over[:2]]
    risks += ['%s %s at night' % (n, lv(a, b)) for n, a, b, c in night[:1]]
    return ', '.join('%s %s' % (n, lv(a, b)) for n, a, b, c in prey[:4]), ', '.join(risks), len(prey)


def lua_str(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"').replace('%', ' pct') + '"'


def main():
    src = json.load(open(SOURCE, encoding='utf-8'))
    enum = open(ENUM, encoding='utf-8').read()
    folders = {int(v): k.lower() for k, v in re.findall(r'^\s*([A-Z0-9_]+)\s*=\s*(\d+),', enum, re.M)}
    zones = {int(k): v for k, v in src['zones'].items()}
    cache, camps, warn = {}, [], []
    for lo, hi, zid, weight in src['bands']:
        z = zones.get(zid, {})
        folder = folders.get(zid)
        if folder not in cache:
            cache[folder] = zone_mobs(folder) if folder and os.path.exists(os.path.join(CORE, folder, 'mobs.yaml')) else []
        prey, auto_risk, n = band_info(cache[folder], lo, hi)
        if n == 0:
            warn.append('no prey for Lv%d-%d in %s' % (lo, hi, z.get('name', zid)))
        risk = '; '.join(r for r in (z.get('risk'), ('aggressive: ' + auto_risk) if auto_risk else '') if r)
        camps.append({'zone': zid, 'name': z.get('name') or folder or str(zid), 'short': z.get('short') or z.get('name') or str(zid),
                      'lo': lo, 'hi': hi, 'weight': weight, 'where': z.get('where', ''), 'prey': prey, 'risk': risk})

    out = ['-- GENERATED by modules/custom/tools/gen_bots_camp_list.py from tools/bots_camp_list_source.json and data/zones/*/mobs.yaml.',
           '-- Do not edit: change the source and run the generator. Read by bots_camp_list.lua (bots_hunt.lua: party zones at restart;',
           '-- chat, shouts: re-read every minute).',
           'return {', '    camps = {']
    for c in camps:
        out.append('        { zone = %d, lo = %d, hi = %d, weight = %d, name = %s, short = %s, where = %s, prey = %s, risk = %s },' % (
            c['zone'], c['lo'], c['hi'], c['weight'], lua_str(c['name']), lua_str(c['short']), lua_str(c['where']),
            lua_str(c['prey']), lua_str(c['risk'])))
    out.append('    },')
    out.append('    avoid = {')
    for a in src.get('avoid', []):
        out.append('        { zone = %d, below = %d, name = %s, why = %s },' % (a['zone'], a['below'], lua_str(a['name']), lua_str(a['why'])))
    out += ['    },', '}']
    with open(OUT_LUA, 'w', encoding='utf-8', newline='\n') as f:
        f.write('\n'.join(out) + '\n')
    with open(OUT_JSON, 'w', encoding='utf-8', newline='\n') as f:
        json.dump({'camps': camps, 'avoid': src.get('avoid', [])}, f, indent=1)
    print('%d camp rows -> %s' % (len(camps), OUT_LUA))
    for w in warn:
        print('  warning: ' + w)


if __name__ == '__main__':
    main()
