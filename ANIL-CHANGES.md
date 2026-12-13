# Anil's custom changes (branch `anil-custom`)

This branch is upstream XI: Forever Offline server **v0.4.20** (commit `8fbef56`, the version the launcher installed)
plus the local changes made on Anil's PC on 2026-12-12. Server updates overwrite some of these files, so this branch
keeps them safe. `git diff 8fbef56 anil-custom` shows every change.

## What changed

Bots (`modules/custom/lua/`)
- `bots_hunt.lua`: party span 2 levels; camp targets +1..+3 vs the highest member, scaled by party size; solo rules
  (home fields, no beastmen camps for low levels); starter zones up to Lv9; Pashhow Marshlands out of the Lv12-19
  party zone lists (roaming Malboros); night-spawn awareness (camps avoid night/evening spawners, camp watch steps
  away); diagnosis logging of solo deaths (with main/ranged weapon) and of party deaths (camp spot, foes and
  their distance from the camp and spawn point). Aggro watch (2026-12-13): solo bots and party leaders
  step away from aggressive monsters coming their way (sight cone, sound, low HP; resting counts too-weak ones) and
  drag a fight away from one; away from camp or out pulling every bot (party members too) walks a detour around
  one, and a puller bringing its monster back walks it around kin that would link (real link rules);
  `AGGRO_WATCH` in the config switches it off.
  A party in a cave (dungeon zone) never walks through it to a far camp: when it would, it is put at a camp in
  another zone of its band at once, as with Warp (2026-12-13, Maze of Shakhrami wipes).
- `bots_growth.lua`: offline catch-up gives experience at the measured online pace (levels per hour per 5-level
  band, counted from online bots, kept in server vars `[BotsPace]T<band>` / `U<band>`), x the growth pace; the old
  per-personality numbers until a band has 20 bot-hours.
- `bots_senses.lua`: `S.reachOn` (how far a monster notices a player right now, and by what). Reads the live config below every 10 s.
- `bots_hunt_config.lua` (new): live tuning knobs (e.g. `BEAST_SPACE = 120`, `NIGHT_SPACE = 60`), re-read every 10 s.
- `bots_night_data.lua` (new, generated): mob ids that spawn only at night/evening, per zone. Regenerate with
  `python modules/custom/tools/gen_bots_night_data.py` after the zone data changes.
- `bots_craft.lua`: HELM gathering level gates per zone (bots only gather where they out-level the aggressive mobs).
- `bots_gear.lua`, `bots_live_keep.lua`: a Thief below Lv30 buys and wears one-handed swords (Xiphos, Sapara,
  Scimitar, Tuck, Gladius) instead of only daggers; from Lv30 daggers again (Viper Bite at 100 skill ~Lv33).
- `bots_world_sets.lua` (new): gambit Rule Sets for world-bot WHM / RDM / WAR.

Squad gambits
- `squad_rulesets.lua`: hook that loads `bots_world_sets.lua` for world bots.
- `squad_rulesets_data.lua` (new here; ignored upstream, added with `git add -f`): Anil's Rule Sets 1-9
  (sets 5-9: Aragorn Tank, Gimli Off Tank, Gandalf Healer, Galadriel Debuff, Sauron Nuker).

Experience
- `modules/custom/late/zz_exp_2010_table.lua` (new): the 2010 exp table (from AirSkyBoat). Delete the file to undo.

Ashita addons (`addons/`, not part of the server; copy each folder to `C:\XIForeverOffline\Ashita\addons\`)
- `trackid`: track mobs by id (`#NNN` = last 3 digits).
- `scplan`: skillchain planner (`tools/gen_scplan_data.py` regenerates its data).

Not included on purpose: launcher-written config files (`*_config.lua`, `kit_paths.lua`, `hardcore_*.lua`, ...),
`settings/*.lua`, logs, the database, bot state files (`bots_story.txt`, ...), and the World monitor add-on in
`custom/late/world_monitor` (the launcher installs it).

## After an upstream server update

1. Update the server with the launcher as usual (it overwrites `bots_hunt.lua`, `bots_craft.lua`, `squad_rulesets.lua`).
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
   (the new files survive updates; the three modified ones need copying), then restart the server.

## Saving later changes

Copy the changed files from `C:\XIForeverOffline\server\modules\custom\...` into the same paths here, commit and push
(or ask Claude to do it).
