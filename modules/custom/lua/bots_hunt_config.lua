-- Bot party and rest tuning for bots_hunt.lua, read again every 10 seconds while the server runs: save this file and the
-- new values apply within about 10 s, no restart. The map server log shows "[bots] hunt tuning: ..." when they change.
-- A value that is missing or out of range uses the built-in default (the numbers below are those defaults).
return {
    -- how many levels ABOVE the party's highest member a bot party picks its targets, by party size
    LEVEL_CAP = { [6] = 2, [5] = 2, [4] = 2, [3] = 1 },
    -- how far below that cap it still takes a target (cap 3, window 2: monsters +1 to +3)
    LEVEL_WINDOW = 2,
    -- the most a bot party's members' levels may differ (new parties and members joining)
    PARTY_SPAN = 2,
    -- a party rests after a fight when someone is below these (HP %, MP % for MP users) ...
    REST_BELOW_HP = 55,
    REST_BELOW_MP = 40,
    -- ... until everyone is back to these
    REST_UNTIL_HP = 95,
    REST_UNTIL_MP = 90,
    -- diagnosis: 1 = log every action the gambits of bot-party bots start ("[gambit] ..." lines), 2 = also what they
    -- turned down and why, 0 = off. Needs the 2026-12-12 15:20 bots_hunt.lua (a restart); ignored before that.
    TRACE_PARTY_ACTIONS = 1,
    -- yalms a camp keeps from beastmen (solo bots below Lv10) and from aggressive monsters 2+ levels over a party's
    -- weakest member, measured from where they stand and from their spawn points. A bot hunts up to 45 yalms around its
    -- camp and a monster sees about 15 yalms, so 60+ keeps the hunting area itself out of sight. Bigger = safer, fewer spots.
    BEAST_SPACE = 120,
    -- yalms a party camp keeps from the spawn points of aggressive monsters that come out only at night or in the
    -- evening (Ghosts, Skeletons, bats ...) at its weakest member's level or over. Needs the 2026-12-12 21:30
    -- bots_hunt.lua (a restart).
    NIGHT_SPACE = 60,
    -- the aggro watch (2026-12-13): a bot hunting alone, and a party's leader for its camp, steps away from an
    -- aggressive monster coming its way (sight in front of it, sound all around, low HP), and drags its fight away from
    -- one. false = off. Needs the 2026-12-13 bots_hunt.lua (a restart); ignored before that.
    AGGRO_WATCH = true,
    -- A/B experiments (2026-12-14): bot parties are split into group A and group B by their leader, and a switch below
    -- can be on for one group only, so both run side by side and the report compares them. EXPERIMENT names the
    -- experiment (a new name deals new groups; '' = no experiment). A switch takes true (on for all), false (off for
    -- all), 'A' or 'B' (on for that group only). Switches: BIND_RUN and AGGRO_WATCH (above). Needs the 2026-12-14
    -- bots_hunt.lua (a restart); ignored before that.
    EXPERIMENT = 'bindrun',
    -- bind and run (2026-12-13): strong adds are bound, the fight walks away from a bound one, the party runs when its
    -- healer is dry, and pulls next to strong aggressive monsters are passed over. 'A' = group A has it, group B doesn't.
    BIND_RUN = 'A',
    -- NM camps (2026-12-14, bots_nm.lua): now and then a bot that sets out to hunt camps a lottery NM instead, for a drop
    -- that upgrades its own gear or sells well, when that beats plain hunting. Needs the 2026-12-14 bots_hunt.lua (a
    -- restart); ignored before that. NM_CAMP: true = on, false = off, 'A' / 'B' = that experiment group only.
    NM_CAMP = true,
    -- share of hunts a bot first looks for an NM worth camping (0 = never, 1 = every hunt)
    NM_CHANCE = 0.12,
    -- a bot camps an NM alone when it is this many levels over the NM's highest level ...
    NM_SOLO_OVER = 5,
    -- ... else with help (lonely bots around its level, as for a mission boss) when the NM is at most this many levels over it
    NM_PARTY_OVER = 1,
    -- how long a camp lasts, minutes (from, to); a gear camp also ends once the bot has the piece
    NM_MINUTES = { 30, 90 },
    -- worth of plain hunting to a bot, gil an hour per level: a camp must beat it
    NM_HUNT_GIL = 100,
    -- worth of a real gear upgrade to a bot, gil per level of the piece
    NM_GEAR_WORTH = 3000,
    -- the most NM camps at once (all bots); yalms around the NM's spawn where its placeholders are taken
    NM_MAX_CAMPS = 40,
    NM_REACH = 60,
}
