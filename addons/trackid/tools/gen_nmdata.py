"""Builds the list of notorious monsters for trackid's window from an XI Forever server.

Usage: python -P gen_nmdata.py <game folder> <trackid addon folder>

<game folder> holds `server` and `world-monitor`. Writes <addon>/data/nms.lua. Reads:
- server/data/zones/*/mobs.yaml with the enabled modules over it: who shares a spot (the placeholders), with what chance
- world-monitor/world_monitor/nm_data.json: who is notorious, and the placeholders and timers that only a script knows
- server/settings/main.lua: the rates, and which content is switched off (its monsters are left out)
Run it again after a server update, and after a change of the expansions or of the NM rates in the launcher.
"""
import json
import math
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # -P leaves this folder out
from gen_mobdata import build_zone, lua_str, zone_files  # noqa: E402

HOUR = 3600
# Placeholders that are picked by a script of the zone, which nm_data.json does not know: NM -> (script name, name in the game, how many from the first)
# Grand_Palace_of_HuXzoi/IDs.lua, JAILER_OF_TEMPERANCE_PH
BY_HAND = {"Jailer of Temperance": ("Eozdei_Still", "Eo'zdei", 5, "One of these five, picked anew every 15 minutes, brings it when killed.")}


def settings(*texts):
    out = {}
    for text in texts:
        for name, value in re.findall(r"^\s*([A-Z][A-Z0-9_]*)\s*=\s*(-?[\d.]+)", text, re.M):
            out.setdefault(name, float(value))
    return out


def shown(name):
    """A name as the game shows it: the files have no apostrophe in Quadav names, and a word more for some."""
    name = re.sub(r"_(noroam|past|DoR)$", "", str(name)).replace("_", " ")
    return re.sub(r"^([A-Z][a-z])([A-Z][a-z]+) ", r"\1'\2 ", name)


def respawn_of(template):
    """The wait in seconds, wherever the template has it."""
    for key, value in template.items():
        if key == "respawn" and isinstance(value, (int, float)):
            return value
        found = respawn_of(value) if isinstance(value, dict) else 0
        if found:
            return found
    return 0


def num(x):
    return "%g" % (math.floor(x * 10 + 0.5) / 10)


def span(lo, hi):
    if hi >= 48 * HOUR and lo % (24 * HOUR) == 0:
        unit, word = 24 * HOUR, "days"
    elif hi >= 2 * HOUR:
        unit, word = HOUR, "hours"
    elif hi >= 120:
        unit, word = 60, "minutes"
    else:
        unit, word = 1, "seconds"
    a, b = num(lo / unit), num(hi / unit)
    if a == b:
        return "%s %s" % (a, word[:-1] if a == "1" else word)
    return "%s to %s %s" % (a, b, word)


def join(names, last="and"):
    names = list(names)
    return names[0] if len(names) == 1 else "%s %s %s" % (", ".join(names[:-1]), last, names[-1]) if names else ""


def uniq(items):
    return list(dict.fromkeys(items))


def item(name):
    return name.replace("_", " ")


def items(names, last):
    return join([("%d %s" % (names.count(n), item(n))) if names.count(n) > 1 else item(n) for n in uniq(names)], last)


def words(nm, time, rate):
    """How it comes, for one that has no placeholder and no timer."""
    kind = nm["kind"]
    if nm.get("how"):
        first = re.split(r"(?<=\.)\s+(?=[A-Z])", nm["how"])[0]
        return re.sub(r"\{wait:(\d+)-(\d+)\}", lambda m: span(int(m[1]) * rate, int(m[2]) * rate), first)
    if kind in ("king", "forcepop"):
        pop = (time.get("pops") or [None])[0]
        if not pop:
            return "Comes only when called, by an item or a ???."
        npc = pop.get("npc") or ""
        place = "its ???" if re.match(r"qm|\?\?\?", npc, re.I) else npc.replace("_", " ").strip()
        if pop.get("items"):
            return "Trade %s to %s." % (items(pop["items"], "or" if kind == "king" else "and"), place)
        kis = " with the key item " + join(item(k.lower()) for k in pop["kis"]) if pop.get("kis") else ""
        return "Examine %s%s." % (place, kis)
    if kind == "quest":
        quests = uniq("%s %s" % (t, title) if title else t for t, title in time.get("quests") or [])
        return ("Only during the %s." % join(quests, "or")).replace("?.", "?") if quests else "Only during a quest or mission."
    if kind == "linked":
        return "Called by %s." % join((n.replace("_", " ") for n in time["by"]), "or") if time.get("by") else "Called by a script of this area."
    if kind == "system":
        return "Only as: %s." % time.get("system")
    if kind in ("timed", "condition"):
        return ""
    return {
        "voidwalker": "Found only with an abyssite (Voidwalker).",
        "battlefield": "Only inside a battlefield.",
        "instance": "Only during the event of this area.",
        "lottery": "Has placeholders, but the server's lists do not name them.",
    }.get(kind, "Comes only by a script.")


# The parts of the window: 1 has placeholders, 2 comes back by itself, 3 is traded for or called, 4 everything else
GROUP = {"timed": 2, "condition": 2, "lottery": 1, "forcepop": 3, "king": 3, "linked": 3}


def zone_nms(zone_id, files, listed, rates, script):
    templates, spawns, slots = build_zone(files)
    mobs, by_script = {}, {}
    for mob_id, s in sorted(spawns.items()):
        name = s.get("template")
        if name is None:
            continue
        t = templates.get(name, {})
        mobs[mob_id] = {
            "name": shown(t.get("display_name") or s.get("script") or name),
            "level": s.get("level") or [0],
            "respawn": respawn_of(t),
            "nm": "notorious" in (t.get("type") or []),
            "fog": "fog" in (((t.get("attributes") or {}).get("spawn") or {}).get("type") or []),
        }
        by_script.setdefault(str(s.get("script") or name), []).append(mob_id)
    spot = {}
    for slot in slots:
        members = {int(i): (m or {}) for i, m in ((slot or {}).get("members") or {}).items()}
        for i in members:
            spot[i] = members

    rate = rates.get("NM_TIMED_RESPAWN", 1)
    rate = rate if rate > 0 else 1
    more, less = rates.get("NM_LOTTERY_CHANCE", 1), rates.get("NM_LOTTERY_COOLDOWN", 1)

    def chance(percent):
        return 100 if more < 0 else min(100, max(1, percent * more))

    def wait(seconds):
        return seconds if less < 0 else seconds * less

    def closed(tag):
        return bool(tag) and rates.get("RESTRICT_CONTENT") and rates.get("ENABLE_" + tag.upper()) == 0

    def timed(seconds):
        return seconds if rate == 1 else max(60, seconds * rate)

    def rolls(percent, seconds):
        return "%s%% for each placeholder killed%s." % (num(percent), ", from %s after its last death" % span(seconds, seconds) if seconds > 0 else "")

    out = []

    def add(mob_id, nm):
        time, kind = nm.get("time") or {}, nm["kind"]
        name = mobs[mob_id]["name"] if mob_id in mobs else shown(nm["name"])
        if name == "null":  # no name of its own in the files
            name = shown(nm["name"])
        level = nm.get("lvl") or [0]
        one = {"ids": [mob_id], "name": name, "lo": int(level[0]), "hi": int(level[-1]), "ph": [], "group": GROUP.get(kind, 4), "spot": None}
        members, how, timer = spot.get(mob_id) or {}, [], None
        if len(members) > 1:
            one["spot"] = min(members)
        # Spots of one monster alone, with no chance named, hold no placeholder: it comes back by its own timer, at one of them.
        if len(members) > 1 and any(m.get("chance") or i in mobs and mobs[i]["name"] != name for i, m in members.items()):
            own = members[mob_id].get("chance") or 0
            one["ph"] = [i for i, m in members.items() if i != mob_id and not m.get("chance")]
            if own:
                how.append(rolls(math.floor(chance(own)), wait(members[mob_id].get("cooldown") or 0)))
            elif one["ph"]:
                how.append("One of those on this spot, at random after each kill.")
            else:
                timer = [mobs[mob_id]["respawn"]] * 2
        elif time.get("calls"):
            call, era = time["calls"][0], nm.get("era") or {}
            old = era["cooldown"] if era.get("cooldown") and closed(era.get("pre")) else None
            one["ph"] = [int(i) for i in nm.get("ph_ids") or []]
            how.append(rolls(math.ceil(chance(call["chance"][0]) * 10) / 10, old if old is not None else wait(call["cooldown"][0])))
        elif nm["name"] in BY_HAND:
            called, name_, count, text = BY_HAND[nm["name"]]
            one["ph"] = by_script[called][:count]
            for i in one["ph"]:
                mobs[i]["name"] = name_
            how.append(text)
        elif kind in ("timed", "condition"):
            era, data = nm.get("era") or {}, time.get("data") or 0
            if era.get("timer") and closed(era.get("pre")):
                timer = era["timer"]
            elif isinstance(time.get("timer"), list):
                timer = time["timer"]
            elif data > 1:
                timer = [data, data]
            timer = timer and [timed(t) for t in timer]
        text = words(nm, time, rate)
        if timer:
            how.append("Comes back %s after its death." % span(timer[0], timer[-1]))
        if text and not one["ph"]:
            how.append(text)
        if nm.get("hours"):
            how.append("Only from %d:00 to %d:00, game time." % tuple(nm["hours"]))
        if "in its weather" in (nm.get("cond") or []):
            how.append("Only in its weather.")
        if mob_id in mobs and mobs[mob_id]["fog"]:
            how.append("Only in fog.")
        one["how"] = " ".join(how) or "Not known how it comes."
        if one["ph"]:
            one["group"] = 1
        elif one["group"] == 1:
            one["group"] = 4
        # Two of one name on one spot are one line, since either can come. So are those of one name that come in the same words
        # and have neither a placeholder nor a timer: the guards of an event, for example.
        for other in out:
            if other["name"] == name and (one["spot"] and other["spot"] == one["spot"]
                                          or not one["ph"] and not other["ph"] and one["group"] > 2 and other["group"] > 2 and other["how"] == one["how"]):
                other["ids"].append(mob_id)
                other["ph"] = [i for i in other["ph"] if i != mob_id]
                if one["lo"]:
                    other["lo"] = min(other["lo"] or one["lo"], one["lo"])
                    other["hi"] = max(other["hi"], one["hi"])
                return
        out.append(one)

    seen = set()
    for nm in listed:
        for mob_id in nm["ids"]:
            seen.add(mob_id)
            if not closed(nm.get("content")) and nm["kind"] != "unused":
                add(mob_id, nm)
    # The server also counts those that stay away for an hour or more, whether or not they are marked notorious.
    for mob_id, mob in mobs.items():
        if mob_id in seen or mob["nm"] or mob["respawn"] < HOUR:
            continue
        own = script(mob["name"])
        m = re.search(r"setRespawnTime\((?:math\.random(?:Int)?\()?(\d+)(?:,\s*(\d+)\))?\)", own)
        time = {"timer": [int(m[1]), int(m[2] or m[1])]} if m else {} if "setRespawnTime" in own else {"data": mob["respawn"]}
        add(mob_id, {"name": mob["name"], "lvl": mob["level"], "kind": "timed", "time": time})
    for one in out:
        for i in one["ids"] + one["ph"]:
            if (i - 0x01000000) >> 12 != zone_id:
                raise SystemExit("%s: %d is not a monster of zone %d" % (one["name"], i, zone_id))
        one["ph"] = [(i, mobs[i]["name"]) for i in sorted(one["ph"])]
        one["ids"].sort()
    out.sort(key=lambda o: (o["group"], o["lo"], o["hi"], o["name"], o["ids"][0]))
    return out


def text_of(path):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except FileNotFoundError:
        return ""


def main():
    game, addon = sys.argv[1], sys.argv[2]
    server = os.path.join(game, "server")
    with open(os.path.join(game, "world-monitor", "world_monitor", "nm_data.json"), encoding="utf-8") as f:
        nms = json.load(f)["nms"]
    main_lua = text_of(os.path.join(server, "settings", "main.lua"))
    if not main_lua:
        raise SystemExit("no server/settings/main.lua: which content is on is not known")
    rates = settings(main_lua, text_of(os.path.join(server, "settings", "default", "main.lua")))
    listed = {}
    for nm in nms:
        listed.setdefault(nm["zone"], []).append(nm)
    scripts = os.path.join(server, "scripts", "zones")
    folders = {re.sub(r"[^a-z0-9]+", "_", d.lower().replace("'", "")).strip("_"): d for d in os.listdir(scripts)}
    zones, rows = 0, 0
    with open(os.path.join(addon, "data", "nms.lua"), "w", encoding="utf-8", newline="\n") as f:
        f.write("-- The notorious monsters by zone id, generated by tools/gen_nmdata.py.\n"
                "-- { name, min level, max level, group, { its indexes }, { placeholder index, name, ... }, how it comes }\n"
                "-- group: 1 has placeholders, 2 comes back by itself, 3 is traded for or called, 4 everything else\nreturn {\n")
        for zone_dir, files in sorted(zone_files(server).items()):
            ids = [int(i) for i in build_ids(files[0])]
            if not ids:
                continue
            zone_id = (ids[0] - 0x01000000) >> 12
            own = os.path.join(scripts, folders.get(zone_dir, zone_dir), "mobs")
            out = zone_nms(zone_id, files, listed.get(zone_id, []), rates, lambda name: text_of(os.path.join(own, name.replace(" ", "_") + ".lua")))
            if not out:
                continue
            f.write("  [%d] = { -- %s\n" % (zone_id, zone_dir))
            for o in out:
                ph = ", ".join("%d, %s" % (i & 0xFFF, lua_str(n)) for i, n in o["ph"])
                f.write("    { %s, %d, %d, %d, { %s }, {%s}, %s },\n" % (
                    lua_str(o["name"]), o["lo"], o["hi"], o["group"], ", ".join(str(i & 0xFFF) for i in o["ids"]), " %s " % ph if ph else "", lua_str(o["how"])))
            f.write("  },\n")
            zones, rows = zones + 1, rows + len(out)
        f.write("}\n")
    print("zones:", zones, "lines:", rows)


def build_ids(path):
    return re.findall(r"^  (\d{8}):", text_of(path).partition("\nspawns:")[2], re.M)[:1]


if __name__ == "__main__":
    main()
