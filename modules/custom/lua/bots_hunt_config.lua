-- Live switches for bots_hunt.lua (Anil's part, bots_hunt_anil.lua), read again every 10 seconds while the server runs: save this file and the
-- new values apply within about 10 s, no restart. The map server log shows "[bots] hunt tuning: ..." when they change.
-- A value that is missing or out of range uses the built-in default.
-- (2026-12-20, server v0.5.3: upstream's own camp and party rules replaced LEVEL_CAP, LEVEL_WINDOW, PARTY_SPAN, REST_*,
-- BEAST_SPACE, NIGHT_SPACE and AGGRO_WATCH, so those settings were taken out; they would do nothing now.)
return {
    -- diagnosis: 1 = log every action the gambits of bot-party bots start ("[gambit] ..." lines), 2 = also what they
    -- turned down and why, 0 = off.
    TRACE_PARTY_ACTIONS = 1,
    -- A/B experiments (2026-12-14): bot parties are split into group A and group B by their leader, and a switch below
    -- can be on for one group only, so both run side by side and the report compares them. EXPERIMENT names the
    -- experiment (a new name deals new groups; '' = no experiment). A switch takes true (on for all), false (off for
    -- all), 'A' or 'B' (on for that group only). Switches: BIND_RUN and NM_CAMP. Needs the 2026-12-14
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
