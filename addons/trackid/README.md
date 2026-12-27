# trackid: Wide Scan tracking by mob ID (Ashita v4)

## Install
1. Copy the whole `trackid` folder (trackid.lua and the sounds folder) into Ashita's `addons` folder,
   so you end up with `<Ashita>\addons\trackid\trackid.lua`. The launcher's Ashita folder is the
   `ashita_dir` it was set up with (for example `C:\Ashita-v4beta-main`).
2. In game type `/addon load trackid`. To load it every time, switch it on in the launcher under
   Options > Addons.

## Use
The mob must be spawned and inside Wide Scan range. XI Forever gives every job Wide Scan (150 yalms; RNG and BST
get more from level 20).

- `/trackid 0D3` tracks Stray Mary (hex ID). `/trackid #251` uses the number the game shows for a
  mob, which is the last digits of its full ID (17199251). The full ID `17219795` and a decimal index
  `dec147` work too. A plain short number like 211 is read as hex. `/tid` is a short alias.
- `/trackid t` tracks your current target. `/trackid id` shows your target's ID, so you can save it
  for the watch list.
- `/trackid search leaping` lists the IDs of every mob in your zone whose name contains "leaping",
  with levels, and for NMs the placeholders they pop from. If nothing in your zone matches, it says
  which zones have it. `/trackid watch add Leaping Lizzy` watches every spawn point of that mob.
- `/trackid ui` opens and closes a window with the notorious monsters of the zone you are in; it follows you to the next zone.
  `Watch` puts an NM and all its placeholders on the watch list, `Remove` on the same row takes exactly those off again; what
  you added yourself under other IDs stays. `Add rest` shows when only some of them are watched. Watched rows are gold. Each
  ID is there twice: `#110` is the number the game shows, `(126)` the hex index of the other commands. Point at a row for how
  the NM comes. NMs without a placeholder are listed too, with how they come; those of quests, battlefields and events are
  folded away at the end.
- `/trackid stop` stops tracking.
- `/trackid watch add 0D3,15D Stray Mary` watches both spawn points in the zone you are in. Every
  5 seconds the addon runs a hidden Wide Scan; when a watched mob appears it plays a chime, prints a
  line with level, distance and direction, and starts tracking it (turn that off with
  `/trackid autotrack off`).
- `/trackid pull 0D3,15D` puts exact mobs of this zone on your squad camp's pull list, so your puller goes only for them (and
  for names you picked in the Squads menu). `/trackid pull t` takes your target, `/trackid pull watch` everything you watch in
  this zone, and `/trackid pull off` takes every ID off again, also ones added elsewhere; the names stay. Set a camp first
  (`!squad camp`). An NM is pulled only this way, by its exact ID. Here `#251` (the number the game shows) must fit one mob
  only, or your target. In the squad's own command `!squad camp want #126` the `#` means the hex ID, as trackid prints it.
- `/trackid scan` lists the mobs Wide Scan sees, nearest first, with their IDs. If `/trackid <id>`
  fails, the addon runs this check itself and tells you whether the mob is out of range or not spawned.
- `/trackid debug` prints the Wide Scan packets, for bug reports.
- `/trackid watch list`, `watch remove <ids>`, `watch clear`, `watch on|off`, `watch interval <sec>`,
  `sound on|off`, `overlay on|off`, `help`.

Examples: Konschtat Highlands Mad Sheep placeholders 0CF,158 and Stray Mary 0D3,15D.
Valkurm Dunes Ghouls 022,023,037.

The watch list is saved per character and per zone, so IDs from one zone never fire in another.

The name data in `data\` comes from the server's mob lists (v0.4.28). After a server update that
moves mob IDs, rebuild it with `python tools\gen_mobdata.py <server folder> <this folder>`.
The window's list, `data\nms.lua`, comes from the server's own placeholder lists and the World Monitor's `nm_data.json`. It
leaves out content that is switched off, and its chances and waits have the server's NM rates in them. Rebuild it after a server
update, and after changing the expansions or the NM rates in the launcher:
`python -P tools\gen_nmdata.py C:\XIForeverOffline <this folder>` (needs PyYAML).
