# Anil's custom changes (branch `anil-custom`)

This branch is upstream XI: Forever Offline server **v0.5.10** (commit `1abc643ea7`, the version the launcher installed; merged 2026-12-29)
plus the local changes made on Anil's PC on 2026-12-12. Server updates overwrite some of these files, so this branch
keeps them safe. `git diff 8fbef56 anil-custom` shows every change.

## v0.5.10 merge (2026-12-29): one conflict, two fixes of our own

Upstream v0.5.10 (`1abc643ea7`) merged, on top of v0.5.9 below, in the same pull request. The launcher installed it over the v0.5.9 files.

- Conflict in `bots_live_keep.lua`: upstream's new job line, and our gear rule for squad mates before it.
- `late/zz_caster_camp.lua`: `xi.bots.casterSpot` has a new last argument, the one a White Mage has to reach with its cures. Our file hands
  it on, takes only places from where the cures reach, and no longer brings a White Mage into the camp's circle to a place without.
- `late/zz_autoplay.lua`: a link that waits for the pulled monster is left alone also when a mate hits it already, as in `campTarget`.
  The new `pullCamp` there is for the camps of alliance plans; auto-play asks the real camp.
- `campTankTurn`, `CAMP_TANK`, `campTank`, `SQUAD_CAMPX.ready` and `campInfo` are unchanged.
- PR Checks (`.github/workflows/pr_checks.yml`) no longer start by themselves on this fork, only by hand: decision #596. Upstream's own
  files fail them. If a merge conflicts there, take upstream's version and put back `workflow_dispatch`.
- `modules/custom/data/optional_jobs/abilities.yaml`, `.../spells.yaml` and `modules/era/data/skills.yaml`: only the spacing changed, with
  `tools/yaml/format.py`, so that the Module data check passes. The data is the same. If a merge conflicts there, take upstream's side.

## Our world bot features removed (2026-12-29, coordinator issue 613)

Anil: "so we can remove our all world bot features." World bots are upstream's again. The sections about older merges below still
name the old files; they are in the git history before this change.

- Gone: `bots_ab`, `bots_camp_list*`, `bots_camps_data.json`, `bots_coach*`, `bots_hunt_anil`, `bots_hunt_config`, `bots_nm*`,
  `bots_pricing`, `bots_world_sets`, `late/zz_bots_ab.lua`, `late/zz_bots_coach.lua`, their generators and sources in `tools/`, the
  coach's lines in `.gitignore`, the hook in `squad_rulesets.lua`, and our edits in `bots.lua`, `bots_craft`, `bots_dialogue`,
  `bots_gear`, `bots_growth`, `bots_hunt*`, `bots_senses`, `bots_sleep` and `crowds_chat.lua`.
- Kept in the bots' files: one block in `bots_live_keep.lua` (`L.dress`), marked `(Anil, squad part`. It acts on squad mates: one
  whose owner dresses it is dressed by squad auto-equip only (Gimli: Republic Knuckles against Onion Knife).
- The Thief's swords below Lv30 are gone too: that rule reached world bots only, since every mate is dressed by its owner.
- `squad_rulesets_data.lua` is untouched. Its ten "Coach: ..." sets are still there; nothing makes new ones.

## v0.5.9 merge (2026-12-29): no conflicts, one fix of our own (`zz_autoplay.lua`)

Upstream v0.5.9 (`57ab0fd2c7`) merged. Both sides changed `bots.lua`, `bots_live_keep.lua`, `squad.lua`, `squad_rulesets.lua` and
`tools/ci/phoenix/README.md`, in different places. The launcher overwrote 18 files on the PC this time: the 17 of before and
`squad.lua`, which upstream changed and which holds the hooks for `squad_camp_ids.lua`.

- `campTarget` in `bots.lua` has three new rules, and `late/zz_autoplay.lua` has a copy of it, so it got them too:
  - a link that still runs after the puller waits up to 8 seconds for the pulled monster (`xi.bots.linkWaits`, which auto-play now asks,
    with the same clock as the mates);
  - the pulled monster goes before its links as soon as it is at the camp, also when its puller is not back yet;
  - the tank takes a monster that the party has claimed before one that nobody has.
  Without this Owl took the first link, and all mates follow Owl's target.
- `zz_caster_camp.lua`, `zz_provoke_wait.lua` and `zz_party_foes.lua` fit as they are: `casterTurn`, `casterSpot`, `CASTER`, `campTankTurn`,
  `CAMP_TANK`, `SQUAD_CAMPX.ready`, `campInfo`, `provoke.lua` and `player.lua` are unchanged. So are the two packets auto-play sends.
- `!squad camp want #id`: `campPick` now also counts links on the way home and measures them with their height. That holds for a monster
  named by its id as for one named by its name.
- Pullers go for a lost monster again (3 times at most), and wait 8 seconds at the camp for one that is slow to come.
- Healers wait for each other only when both cast on the same member; before, one healer's Silena held back another's Poisona.
- Rule Sets 15-19: `squad_rulesets_data.lua` is untouched, and the merged rule check finds no problem in any of the 29 sets.
- Upstream dropped the monster, NPC, instance, pet, blue magic and weather tables (`tools/migrations/092_drop_unused_tables.py`, run at the
  first server start). Nothing of ours read them.
- `addons/trackid/data` regenerated: no monster id moved. Misareaux Coast, Full Moon Fountain, Sacrificial Chamber, Gustav Tunnel and
  Nyzul Isle have a few new entries or levels. Odqan's two spots share one timer now and it comes only in fog: `tools/gen_nmdata.py`
  took such a spot for a lottery and did not know fog; both are fixed.
- Upstream deleted `sql/lsb_mascot.sql` and `sql/safe_outposts.sql`. The launcher leaves such files on the PC, and the auto-save would bring
  them back here, so they were moved to the backup folder.

## v0.5.8 merge (2026-12-26): one conflict (`bots_craft.lua`), one fix of our own (`zz_caster_camp.lua`)

Upstream v0.5.8 (`60122eb9f5`) merged; v0.5.7 (`769ab0ed`) is part of it and was never merged by itself. The launcher
overwrote the same 17 files on the PC as before; they were copied back from this branch (old PC copies in
`backups\server-update-v0.5.8`) and unslot was run again (Valkurm Dunes: 8 freed, 50 kept).

- Conflict in `bots_craft.lua`: upstream's new launcher page for the bots' auction house (`bots_economy.lua`,
  `main.BOT_AH_*`, `BOT_*_RATE`) met our crafting by profit and our supply and demand prices.
  - Buying craft materials (`buyMaterials`) stays ours: real listings first, then an NPC shop, nothing made up. So "buy only
    what is for sale" always holds there, and switching off "shop at the auction house" or changing what bots will pay
    does not touch it. Those settings do work for gear and for the bargains of a market visit.
  - How often bots visit and buy and how many listings they put up follow the launcher. Our "no caps" with the simulator off
    stays, except that a listing rate of 0 stops listings. The asking rate works with the simulator on; with it off our prices
    (`bots_pricing.lua`) decide. All settings at 1 (as on the PC): as before.
- `xi.bots.casterSpot` has a new last argument: a caster that stands at the right range but does not see the monster (a pillar)
  looks for a place that does. `late/zz_caster_camp.lua` did not hand it on; now it does, only takes places with a line of
  sight then, and never brings a caster in from outside the circle to a place without one (it walked to and fro).
- Our other wraps still fit: `campTarget` differs only in how it looks up a monster by its number (`xi.bots.mobByTargid`),
  `campTankTurn`, `CAMP_TANK`, `CASTER`, `SQUAD_CAMPX.ready` and `provoke.lua` are unchanged, and so are the two packets
  auto-play sends (`char_status.cpp`, `char_update.cpp`).
- New in upstream's squads: away from a camp, mates without a target take the monster most of the party fights, before the
  nearest. With alliance plans they also leave their monster for yours when you engage another one. At a squad camp the
  choice is as before, and so is auto-play's.
- A rule that names a weapon skill now finds it even when it is not on the preferred list.
- New monsters "WotG-era NMs in older areas" (`custom/data/wotg_nms`) are off unless the launcher's Rules > Expansions
  switch is on. Zone mob data did not change, so `addons/trackid/data` and `bots_nm_data.lua` were not regenerated.
- Rule Sets: `squad_rulesets.lua` did not change upstream and `squad_rulesets_data.lua` is untouched.

## v0.5.6 merge (2026-12-22): no conflicts, all of Anil's changes kept

Upstream v0.5.6 (`5f8c61e`) merged. Both sides changed only `bots.lua` and `squad_rulesets.lua`, in different places.
The launcher overwrote the same 17 files on the PC as in v0.5.5 (listed below); they were copied back from this branch
(old PC copies in `backups\server-update-v0.5.6`) and unslot was run again (Valkurm Dunes: 8 freed, 50 kept).

- Rule Sets 15-19 use only targets, conditions and actions that upstream still has; `squad_rulesets_data.lua` is untouched.
- Rest between fights (`bots.lua`): without a plan row, a mate now sits below 75 pct HP or MP, at camp or not (was HP 70,
  at camp HP 80, MP 75). `!squad idlerest <10-100>` sets another number. The camp's own cure request now goes only to a
  healer that has the MP the camp waits for; the cures in the Rule Sets are not affected.
- Attack orders skip a mate that is down or between two zones (this crashed the map server).
- Red Mage: upstream's Stock sets now skip Slow and Paralyze on immune monsters. Anil's own sets do not have that check:
  set 18 (Slow, Paralyze, Blind) and the world bots' RDM set in `bots_world_sets.lua` (Slow, Paralyze). Not changed.
- Upstream now does the same as `late/zz_pankration_week_fix.lua` (`pankration_special.lua` specialTick builds last
  week's ladder before closing it, since 2026-12-14). The file is harmless and can be deleted. No other Anil patch is
  covered by upstream in this version.
- Zone mob data did not change, so `addons/trackid/data` and `bots_nm_data.lua` were not regenerated.
- Known: `tests/test_squad_rulesets_cache.lua` fails on this branch because it falls back to the real
  `squad_rulesets_data.lua` (upstream ships none); without that file it passes. `tests/test_v2_boundaries.lua` still flags
  `bots_coach.lua`, and now also upstream's own `bots_tele.lua`.

## v0.5.5 merge (2026-12-21): no conflicts, all of Anil's changes kept

Upstream v0.5.4 (`9c0c385`) and v0.5.5 (`a00df4c`) merged. No file is changed by both sides, so every Anil file is
as it was. The launcher overwrote 17 of them on the PC (`.gitignore`, `bots.lua`, `bots_craft/dialogue/gear/growth/
live_keep/senses/sleep.lua`, `bots_hunt.lua` and its parts `camps/fight/parties/pull/think`, `crowds_chat.lua`,
`squad_rulesets.lua`); they were copied back from this branch (old PC copies in `backups\server-update-v0.5.5`).

- Squads V2 only: upstream retired Classic (Trust) squads and now creates a mate's V2 character and its ownership row
  together on the first call. Anil's mates already are V2 characters (16002000-16002004, rows in `squad_body`), so
  nothing changes for them; `squad_rulesets_data.lua` and the gambit sets are untouched.
  `settings/default/main.lua` now has `ENABLE_TRUST_CASTING = 0` (regular Trusts off); the PC's own
  `settings/main.lua` is launcher-written and still says 1.
- `addons/trackid/data` regenerated: mob IDs had moved in 9 zones with the v0.5.3 zone data (v0.5.5 changes no zone
  data). Copy the folder to `Ashita\addons\trackid\data` (done on the PC 2026-12-21). `bots_nm_data.lua` still
  matches the zone data (same NMs and IDs).
- Known: `tests/test_v2_boundaries.lua` flags `bots_coach.lua` for naming `xi.squad.lineTaken` (bot code should ask
  `xi.v2.party`). It did before this merge too; left as it is.

## v0.5.3 merge (2026-12-20): upstream's new bot hunting, Anil's extras on top

Upstream split `bots_hunt.lua` into seven parts (`bots_hunt_data/util/camps/fight/pull/think/parties.lua`) and added
its own era camp table (`bots_camps.lua`, `bots_camps_data.lua`, 262 camps), night-monster avoidance
(`bots_night_data.lua`, new format), walks around aggressive monsters, safer solo bots and party forming by the
highest member. Anil chose to run upstream's versions of these and keep only his extras:

- `bots_hunt_anil.lua` (new part, loaded last by `bots_hunt.lua`): live config (`H.applyTuning`), diagnosis (gambit
  trace, party death snapshot, solo death line), bind and run (`H.runTurn`, `H.bindDrag`, `H.strongDetour`), cave
  leave (`H.inCave`, `H.leaveCave`, `H.moveParty`), A/B experiments (`H.AB`) and NM camps (`H.NM`). The calls into it
  sit in the other parts, each marked `(Anil`.
- Dropped (upstream does it its own way now): party span 2 and the window/top-up rules, camp targets +1..+3 over the
  highest member (LEVEL_CAP / LEVEL_WINDOW), solo home fields and no-beastmen camps, BEAST_SPACE / NIGHT_SPACE camp
  spacing, the old night-spawn camp watch, the aggro watch, the add fix (H.partyAdd), the mage step-back, and the
  zone list edits (Pashhow, Ordelle's, King Ranperre's out of some bands). Their settings were removed from
  `bots_hunt_config.lua`. The old single-file version is in git history (`anil-custom` before this merge).
- Anil's camp list for chat was renamed so it no longer clashes with upstream's camp table: `bots_camp_list.lua`,
  `bots_camp_list_data.lua` / `.json`, `tools/gen_bots_camp_list.py`, `tools/bots_camp_list_source.json`
  (`bots.lua`, `crowds_chat.lua`, `bots_dialogue.lua` read it).
- `squad_rulesets.lua`: `R.stockSet(jobId, kind, module)` (upstream added `kind` for alliances); world bots still get
  `bots_world_sets.lua` outside alliances.

## What changed (before v0.5.3; see above for what was dropped)

Bots (`modules/custom/lua/`): upstream's, but for the block in `bots_live_keep.lua` named above.

Squad gambits
- `squad_rulesets_data.lua` (new here; ignored upstream, added with `git add -f`): Anil's Rule Sets 1-9
  (sets 5-9: Aragorn Tank, Gimli Off Tank, Gandalf Healer, Galadriel Debuff, Sauron Nuker; sets 10-14 for the Lv12
  party: Aragorn MNK Tank, Gimli THF Off Tank, Gandalf BLM Nuker, Galadriel WHM Main, Sauron WHM Backup).

Experience
- `modules/custom/late/zz_exp_2010_table.lua` (new): the 2010 exp table (from AirSkyBoat). Delete the file to undo.

Squad camp: pulls wait for Provoke (2026-12-23, coordinator issue 241)
- `late/zz_provoke_wait.lua` (new), `!provokewait on | off | 0-29`, off by default, kept per character (`PROVOKE_WAIT`,
  `PROVOKE_WAIT_SECS`): the puller holds the next pull, early ones too, until the tank's Provoke is ready or has so many
  seconds left (10). Wraps `SQUAD_CAMPX.ready` of `squad.lua` and overrides `provoke.onUseAbility` to count the seconds from the
  use. No tank with Provoke at the camp, or 45 seconds of waiting: pulls go on. Test: `tests/test_provoke_wait.lua`.

Squad camp: pull exact monsters by id (2026-12-27, coordinator issue 506)
- `lua/squad_camp_ids.lua` (new) and small hooks in upstream's `lua/squad.lua`, each marked `(Anil, #506`: the camp's pull list
  takes monster ids beside names. `!squad camp want #126` (the hex index, as `trackid` prints it), `0D3`, `0x126` or the full
  number `17187110`; several in one line, mixed with names. `want add ...` and `want remove ...` say what they do, and `want
  remove ids` takes every id off and leaves the names. One name alone still toggles; an id, and a line with several, only adds, so
  a list sent twice stays.
- Only that one monster is pulled; while everything on the list is down the puller waits at camp. A notorious monster is pulled only
  by its exact id. The level limit (25 over the camp's level), range, floors, the two minutes after a pull that was given up, links,
  pull priority and page bonus work for an id as for a name. An id of another area, or one that does not exist, is refused.
- `addons/trackid`: `/trackid pull <ids> | t | watch | off` sends these commands.
- The squad menu (`Ashita\addons\servermenu`, the launcher's, not in this repo) gets one lit button per id and "Add my target".
  The menu asks for them only when the server says `campids|1`, so an old menu and an old server both keep working.
- **A launcher update overwrites `squad.lua` and the menu. To put them back:**
  1. `squad.lua`: merge upstream into this branch as always (it is one of the files both sides change now) and copy the merged
     file to `server\modules\custom\lua\`, with the server off. `squad_camp_ids.lua` survives an update by itself.
  2. The menu, with the game closed: `py C:\XIForeverOffline\backups\servermenu-pull-by-id\patch_menu.py <file>` for both
     `addons-src\servermenu\servermenu.lua` and `Ashita\addons\servermenu\servermenu.lua` (the launcher copies the first over
     the second at every PLAY, so both are needed). It changes a file only when all its places are found, else it says which one is
     missing; `servermenu.patch` beside it shows the change.
  3. Until `squad.lua` is back, do not use `/trackid pull`: the released command takes `add` for a monster's name.
     `!squad camp want any` clears that.
- Tests: `tests/test_squad_camp_ids.lua`, `tests/test_trackid_pull.lua`, and `test_menu_pull_ids.lua` in the backup folder.

Squad Watch: what the party does and what is done to it (2026-12-29, coordinator issue 620)
- `late/zz_squad_actions.lua` (new): writes `log/moves_<name>.json` for the page's battle effects, status icons and puller. In it: the
  last 40 spells, weapon skills, abilities, monster moves and skillchains with whom they reached (message number and amount), the
  effects of you, the mates and the monsters on you, who of you rests, whom each monster attacks (coordinator
  issue 626), and whether the squad camp's puller is home, out or on the way back.
  At most once a second and only when something changed. Real players only, no bots.
- It puts listeners on the party members and the monsters they fight, and wraps `xi.player.onGameIn` and
  `xi.combat.skillchain.calculateSkillchainDamage`, whose damage it passes on as it is. Every part of it runs guarded: an error is one
  line a minute in the log. It reads the squad camp through `xi.squad.campInfo` and the local vars `SQUAD_ID` and `SQUAD_PULL_PHASE`:
  look at these after a server update. `beats` and `ms` in the file say what it has cost since the server started.
- Read by the Squad Watch page on this PC, which works without it too. Delete the file (and restart) to undo.
- Test: `tests/test_squad_actions.lua` (with `cost` behind the folder: how long a second of a big fight takes).

Squad Watch: every monster on the party (2026-12-27, coordinator issue 520)
- `late/zz_party_foes.lua` (new): while a monster fights you, a mate or a pet of yours, or one of you fights it, `log/foes_<name>.json`
  gets all of them once a second, with id, name, level, health and how many of you fight it. The released files name a monster only
  while you are engaged yourself. One empty report when the last one is gone, then no more writing. Real players only, no bots.
- It asks only the party members (their target and `getNotorietyList`), never the area. Wraps `xi.player.onGameIn` to listen to the
  character's ticks. `beats` and `ms` in the file say what it has cost since the server started.
- Read by the Squad Watch page on this PC, which works without it too. Delete the file (and restart) to undo.
- Test: `tests/test_party_foes.lua` (with `cost` behind the folder: how long one look takes).

Squad camp: casters (2026-12-23, coordinator issue 241)
- `late/zz_caster_camp.lua` (new) wraps `xi.bots.casterTurn` and `xi.bots.casterSpot` of `bots.lua` for squad mates that are
  characters (New), only while a squad camp is on. A caster with a monster on it walks to the camp spot (or to the tank within
  6 yalms of it) and brings the monster along; a cast under way and a cure on somebody under 40 percent go first. Of the
  places far enough from the monster it takes the one nearest to the camp spot, inside the engage distance when there is one.
  Test: `tests/test_caster_camp.lua`.

Auto-play (2026-12-22, coordinator issue 241)
- `modules/custom/late/zz_autoplay.lua` (new): `!autoplay on` lets the server play your own character at a camp by its
  gambits while you are logged in; `!autoplay off` or `!letgo` ends it, and `!autoplay toggle` does both,
  for one key (`/bind F10 /say !autoplay toggle`). It works for the characters in `ALLOWED` at the top of the file only (id 1, `Owl`, and the test character, id 2, `Xctltest`).
  Delete the file to undo; the ones below do nothing without it.
  It is meant for when nobody is at the PC: low health never ends it, it rests between fights (below 70 HP or, for jobs
  that live on MP, 40 MP of 100; at a squad camp as the mates do, `!squad camp rest`), and after a death it waits for a
  raise, which it never takes by itself, walks back to the camp, rests until it is no longer weak and goes on. The levels
  are at the top of the file. It ends on a change of area, when the game does not follow, after an error, and
  with `!letgo`. It has no time limit unless one is set (`!autoplay minutes 120`, from then on; `minutes off` takes it away).
  It never walks over a zone line, and keeps 1.5 yalms away from the area where the game changes the zone. When a
  monster goes to somebody past a zone line, it does not follow: it fights what is on this side or waits at the camp.
  What the party fights is its fight by the mates' rule (2026-12-23, `campTarget` in `bots.lua`, copied because it is
  local there; compare it after a server update, last done for v0.5.10): within the engage distance of the squad camp, and up to twice that far
  beside a member who is out there. It does not go home or sit down before that is over, and stands by when it cannot
  reach the monster. As the squad's Tank (Gambits, Party roles) it walks a monster that is on it to the camp spot, with the
  numbers of `xi.bots.CAMP_TANK` (`xi.bots.campTankTurn` does it for a bot). When it leaves one alone, the server log has one line with the reason (`[autoplay] ... goes home` or
  `leaves it`).
  With the monster on the tank there, it goes past it to its far side, once, so that it looks away from the mages (2026-12-29,
  coordinator issue 629; `turnAway`, numbers in `TURN`). `!autoplay turn off` ends that; the log has a line `turns ... away`.
  `!autoplay range` goes up to 80 yalms (it was 40; 2026-12-30, coordinator issue 665). The server puts a monster anywhere in its region
  each time it comes back (`CMobEntity::Spawn`), so with a small range there are fewer with every kill and Owl stood at the camp for
  minutes. After 15 seconds without a fight the server log now says how many monsters are in the range and why each is left alone
  (`[autoplay] ... had nothing to fight for`), and so does `!autoplay`; the chat says once when a wider range would help.
- `modules/custom/lua/autoplay_nav.lua` (new): a path finder that reads `navmeshes/*.nav`, a few steps per tick.
- `modules/custom/lua/autoplay_exits.lua` (new, 2026-12-23): where those areas are. The server only knows their middle, so
  `modules/custom/tools/gen_autoplay_exits.py` reads them from the game's own zone files. Run it again when a release
  changes the zone lines. Without this file auto-play works as before and may cross a zone line.
- `modules/custom/lua/autoplay_packets.lua` (new): the two messages (0x037, 0x00D) that tell the client "the server moves
  you". They are made by hand, so after a server update run `tests/test_autoplay_packets.lua`: it compares them with the
  layouts in `src/map/packets/char_status.cpp` and `char_update.cpp`.
- Tests: `tests/test_autoplay.lua`, `test_autoplay_nav.lua`, `test_autoplay_packets.lua` (LuaJIT, no server needed).

Ashita addons (`addons/`, not part of the server; copy each folder to `C:\XIForeverOffline\Ashita\addons\`)
- `trackid`: track mobs by id (`#NNN` = last 3 digits), and put them on the squad's pull list (`/trackid pull`).
  - `/trackid ui` (2026-12-27, coordinator issue 513): a window with the zone's NMs. One click watches an NM and its
    placeholders, one click takes exactly those off again.
  - Its list is `data/nms.lua`, made by `tools/gen_nmdata.py` from the live server folder and the World Monitor's `nm_data.json`:
    the server's own placeholder lists, not a guess by spawn point. Regenerate it after a server update, and after a change of
    the expansions or the NM rates in the launcher, and copy it to `Ashita\addons\trackid\data`:
    `py -P addons\trackid\tools\gen_nmdata.py C:\XIForeverOffline addons\trackid`
  - Test: `tests/test_trackid_window.lua`.
- `scplan`: skillchain planner (`tools/gen_scplan_data.py` regenerates its data).
- `usegear` (2026-12-30, coordinator issue 663): `/usegear <part of the name>` uses a worn piece of gear on yourself, also when
  it lies in a wardrobe (the client offers that only for the bag). `/usegear` lists the worn pieces that have a use. It sends the
  client's item-use packet (`src/map/packets/c2s/0x037_item_use.h`) with the wardrobe in it; the server checks the rest.
  - An addon, not a `!` command: no Lua function of the server uses a player's own worn gear (`useTempItem` is for temporary
    items, `BotUseItem` for bots), so a command would need a new server build.
  - 2026-12-30, issue 669: also a piece that is only carried. The server refuses a use of gear that is not worn
    (`ai/states/item_state.cpp`), so the addon puts it on (0x050), waits out the equip delay, uses it and puts the old gear back.
    `/usegear stop` ends it. What was worn is kept in `Ashita\config\addons\usegear\` until it is back.
  - `WHILE_WORN` in the addon: pieces whose effect ends when they come off (`onItemUnequip` in `scripts/items`). They stay on.
  - Test: `tests/test_usegear.lua`. It compares both packets with the server's structs and `WHILE_WORN` with the scripts, so run
    it after a server update.

Not included on purpose: launcher-written config files (`*_config.lua`, `kit_paths.lua`, `hardcore_*.lua`, ...),
`settings/*.lua`, logs, the database, bot state files (`bots_story.txt`, ...), and the World monitor add-on in
`custom/late/world_monitor` (the launcher installs it).

### Shared spawn slots undone (2026-12-13)

LandSandBoat added shared spawn slots in Jan 2026 (one of several mobs per spawn, e.g. Valkurm oasis crabs paired with
Thread Leeches). `modules/custom/tools/unslot.ps1` removes slots from `server/data/zones/<zone>/mobs.yaml` for the zones it
lists (Valkurm Dunes so far; `-All` for every zone), but only slots whose mobs are all non-aggressive (Anil: no extra
aggro mobs; in Valkurm that frees the 8 oasis-area Snipper / Thread Leech pairs). Slots with an aggressive mob
(goblin / ghoul, Snipper / Bogy, elementals) and lottery-NM slots (any member with a chance or cooldown) stay. Originals: `C:\XIForeverOffline\backups\unslot\<server commit>\`. The unslotted data files are not in this
branch, so the script has to run again after each launcher update.

Since 2026-12-31 it also treats the overlay files of the modules that `modules/init.txt` lists, with the same rules. A `slots:` list
there replaces the main one whole, so `modules/phoenix/data/zones/valkurm_dunes/mobs.yaml` had kept the 8 pairs in the game (Anil found
3 crabs in a camp of 5). Their originals are in the same backup folder, under `modules\...`. Tests: `modules/custom/tools/test_unslot.py`.

### No server build on GitHub for script-only changes (2026-12-22)

`.github/workflows/phoenix_checks.yml` has a new first job, `Changes`, and the three Build jobs wait for it. A pull request
that only changes `.lua` and `.md` files under `modules/custom/` or `addons/`, or this file, starts no Build or Test job;
`Module Lua` and `Module data` still run. Anything else, every manual run and any doubt builds and tests everything.
The rule is `tools/ci/phoenix/needs_build.py`, with its tests in `test_needs_build.py`. If an upstream merge conflicts in the
workflow, take upstream's version and put back the `Changes` job and the `needs` and `if` lines on the Build jobs.
GitHub no longer loads the scripts in a real server for such a change, so our own tests and a game run have to cover that.

## After an upstream server update

1. Update the server with the launcher as usual (it overwrites every Anil file that upstream also ships; two since 2026-12-29:
   `lua/squad.lua` and `lua/bots_live_keep.lua`).
2. Bring this branch up to date with upstream:
   ```
   git remote add upstream https://github.com/Hurami89/xi-forever-offline-server   # once
   git fetch upstream
   git checkout anil-custom
   git merge upstream/dev           # fix any conflicts in the files listed above
   git push
   ```
   Or on GitHub: open the fork, "Sync fork" updates `dev`; then open a pull request from `dev` into `anil-custom`.
3. Copy the files listed above from the branch back into `C:\XIForeverOffline\server\modules\custom\...`
   (the new files survive updates; the two modified ones need copying), then restart the server.
4. Undo the shared spawn slots again (the update overwrites `server\data\zones` and `server\modules`):
   `powershell -ExecutionPolicy Bypass -File C:\XIForeverOffline\server\modules\custom\tools\unslot.ps1`
   (or, without PowerShell, `python modules/custom/tools/unslot.py C:\XIForeverOffline`; same rules and backups)
   (the zones are listed in the script; Valkurm Dunes so far). Then restart the server.

## Saving later changes

Copy the changed files from `C:\XIForeverOffline\server\modules\custom\...` into the same paths here, commit and push
(or ask Claude to do it).
