-----------------------------------
-- FFXI Offline: bot players, step 4.4a - out in the field: fighting monsters for real exp. Used by bots.lua.
--
-- A bot that is not with you sometimes goes hunting (more often the lower its level):
--   alone (any level): monsters "easy prey" to "decent challenge" for its level, in its nation's starting areas,
--     then the next areas out (La Theine / Konschtat / Tahrongi, Valkurm, Jugner, Buburimu, Qufim ...).
--   in a bot party (level 10+): 3-6 bots of about the same level team up (a real party: one invites the others),
--     meet at a camp, the leader pulls, everyone attacks its target, the healer cures, they rest together.
--     From level 10 a bot that wants exp looks for a party, more often with its level (always from 25). It does not
--     wait for one: it hunts alone (or crafts, fishes ...) meanwhile and is invited when a party forms. Every party has
--     a tank, a healer and a damage dealer, and the fewest that set out grows with the level: 3, then 4 at 30, 5 at
--     35, 6 at 40 (one less after 15 minutes of looking; after 30 it stops looking until it next wants exp).
--     (2026-12-04) The best puller leads and pulls from range: a bow, crossbow or gun with its ammunition, a
--     boomerang, chakram or throwing items (bots_gear.lua buys them), a mage with a spell; the pull passes on when
--     the puller runs low.
--     (2026-12-04) A bot that falls in a party waits for a Raise when someone there knows one, else it goes to its
--     Home Point and runs back to the party. A fallen leader lends the lead to a stand-in and gets it back once it
--     is up again at camp. While someone is down, the party pulls on only with a healer and a tank standing.
--     (2026-12-04) A White Mage or Red Mage in the party raises a fallen member between fights (Raise from 25 / 35).
-- Real fights through the same packets a game client sends: real exp, level ups, real deaths (then Home Point).
-- They learn their job's spells as they level (as if they bought the scrolls) and use weapon skills at 100% TP.
-- Same rules as the field parties: never a monster within 40 yalms of you or Kurami (unless you stand at its
-- camp and watch), never a monster someone is fighting, never camps near you, never NMs.
-----------------------------------
local H = {}

local DATA_PATH = 'modules/custom/lua/crowds_data'

local PLAYER_SPACE  = 40    -- yalms: monsters this close to a real player are left alone ...
local WATCH_RANGE   = 30    -- ... unless that player stands this close to the bot (watching it)
local CAMP_SPACE    = 60    -- yalms: no camp this close to a real player
local CAMP_RADIUS   = 45    -- yalms: a bot hunts this far around its camp
local SCAN_EVERY    = 4     -- seconds between two looks for a monster
local HUNT_MINUTES  = { 30, 90 }
local REST_BELOW_HP = 55    -- %: rest after a fight below this
local REST_BELOW_MP = 40
local REST_UNTIL_HP = 95
local REST_UNTIL_MP = 90
local CURE_BELOW    = 50    -- %: a healer cures a party member (or itself) below this
local MELEE_STOP    = 1.5   -- yalms: a melee bot stops this far from the mob's centre
                            -- (2.5 left it outside real hit range on anything bigger
                            --  than a small mob, which showed up as missed swings)
local HOME_AFTER_DEATH = { 15, 40 } -- seconds dead before "return to Home Point"
local PULL_IN       = 12    -- yalms: a monster this close to the camp is "at camp" (the party takes it)
local SHOOT_RANGE   = 18    -- yalms: a ranged puller shoots from this far (closer than the game's limit, to be sure)
local SHOOT_TRIES   = 4     -- shots that do not land before it walks in and pulls by hand
local PULL_STALL    = 12    -- s: out to pull and no nearer for this long: no way there (2026-12-05)
local NO_WAY_MOVE   = 3     -- pulls in a row it could not get to: the party takes a camp elsewhere (2026-12-05)
local STUCK_PLACE   = 3     -- camps in a row it could not walk to: boxed in, put at a new camp (2026-12-05)
local PARTY_MIN_LVL = 10
local GR_AMMO_LOW   = 8     -- rounds: under this a puller hands the pull on (bots_gear.lua AMMO_LOW)
-- (2026-12-12, Anil: "limit parties to at most 2 level difference") was 3 around the first one picked, so a party
-- could span 6 levels; now the highest and lowest member of a bot party (no Level Sync) are at most this far apart
local PARTY_SPAN    = 2     -- levels: the most a bot party's (no Level Sync) members' levels may differ
local PARTY_CHECK   = 20    -- seconds between two "does anyone form a party?" checks
-- Level Sync (Phoenix rules: the levels in the party within 10 of each other, the target 10+, gear is not synced):
-- about this share of bot parties are formed that way, synced to their lowest member, as players did
local SYNC_AFTER    = 150   -- s of looking before a party uses Level Sync: after FILL_WAIT, when not even 3 within PARTY_SPAN came (2026-12-05: was a 30% draw)
local SYNC_SPAN     = 10
-- (2026-12-04) parties as in the era (2004-2007): past level 10 soloing grew slow, past 20 it was hardly worth it,
-- and from the 30s a full party was the way to level. A bot that wants exp looks for a party ("seeking"), this share of
-- the time from these levels; a Beastmaster (it soloed with its pets) much less. (2026-12-04: "I don't want them
-- to be idle for no reason") it never waits in town for one: it hunts alone or does its own things, and the party that
-- forms invites it from there, as players soloed with their seek flag up.
-- (2026-12-05: "keeping the encouraging parties of 6 most of the time after level 10 or 11": was 0.35 at 10-14, 0.65 at 15-19)
local PARTY_WANT    = { { 25, 1.0 }, { 20, 0.9 }, { 15, 0.85 }, { PARTY_MIN_LVL, 0.75 } }
local SOLO_JOBS     = { BST = 0.25 }
-- the fewest bots a party sets out with, by the first one's level (always a tank, a healer and a damage dealer)
-- (2026-12-05: "bots are encouraged to be a party of 6 members in priority, and only 5 and lower if no other bots
-- are available and that they don't wait forever") a party sets out with 6 when 6 of its level are free; after
-- FILL_WAIT of looking it starts with whoever is there (3 at least: a tank, a healer, a damage dealer), and takes in
-- free bots of its level between fights until it is 6 (H.tick, topUp)
local PARTY_FULL    = 6
local FILL_WAIT     = 2 * 60   -- seconds a bot seeks a party before a smaller one will do
local SEEK_GIVE_UP  = 30 * 60  -- ... after this it stops looking, until the next time it wants exp
-- (2026-12-04) a fallen bot in a party: how long it waits for a Raise when someone alive there can cast one, and
-- how long its run back from its Home Point to the party takes when nobody raised it (2026-12-04: 1-2 minutes at
-- first, but that kept the fallen standing in town, idle, far too long: half a minute to a minute now)
local RAISE_WAIT    = 180
local BACK_RUN      = { 30, 60 }
local RAISE_AGAIN   = 30     -- seconds before a healer tries again a Raise that was not taken
local TANK_JOBS     = { PLD = 1, NIN = 1, WAR = 2 } -- who tanks (lower first)
local HEAL_JOBS     = { WHM = 1, RDM = 2 }          -- who heals

-- where to hunt, by level and nation (0 San d'Oria, 1 Bastok, 2 Windurst)
local AREAS = {
    -- (2026-12-12, Anil: "for solo bots ... stick to city zones and around and kill lv1-3 mobs until lv10") the home
    -- fields up to 9 (was 7): their monsters (Lv1-8) are still easy prey there, 100-140 exp each; the second fields from 10
    { 1, 9,   { [0] = { 100, 101 }, [1] = { 106, 107 }, [2] = { 115, 116 } } },        -- Ronfaure, Gustaberg, Sarutabaruta
    { 10, 15, { [0] = { 102, 101 }, [1] = { 108, 107 }, [2] = { 117, 116 } } },        -- La Theine, Konschtat, Tahrongi
    { 13, 20, { [0] = { 103, 104 }, [1] = { 103, 108 }, [2] = { 103, 118 } } },        -- Valkurm, Jugner, Buburimu
    { 19, 28, { [0] = { 126, 104, 196 }, [1] = { 126, 173, 196 }, [2] = { 126, 118, 120 } } }, -- Qufim, Gusgen, Korroloka, Sauromugue
    { 27, 40, { [0] = { 197, 120, 200 }, [1] = { 197, 200, 173 }, [2] = { 197, 120, 200 } } }, -- Crawlers' Nest, Garlaige
    { 38, 55, { [0] = { 174, 151, 149 }, [1] = { 174, 213, 205 }, [2] = { 174, 151, 213 } } }, -- Kuftal, Oztroja, Onzozo
    { 50, 75, { [0] = { 153, 205, 195 }, [1] = { 153, 212, 205 }, [2] = { 153, 160, 128 } } }, -- Boyahda, Gustav, Den of Rancor
}
-- where bot parties go (any nation): the classic exp camps of the era, by the party's lowest member (its hunting level)
-- (2026-12-05: "level 10-20 is usually Valkurm dunes, and 20-28 is usually Qufim, and 28-37 Khazam zones in jungles,
-- and 37-42 garlaige citadel, and 42-50 crawler's nest") those stay the usual ones. (2026-12-05, later: "there are
-- other big zones with the same level monsters around ... 60% of the time Valkurm and 30% Buburimu, and 10% other areas
-- ... level 10-14 La Theine, Konschtat, Tahrongi for like 20% of the time ... 12-15 sometimes Maze of Shakhrami, 12-14
-- Meriphataud ... The goal is to make the world feel alive") so each band is a weighted draw: the classic camp most of
-- the time, the other camps of the era now and then. Camps after the HorizonXI EXP camp list (a 75-cap era server,
-- horizonffxi.wiki/EXP_Camps), each checked against data/zones/*/mobs.yaml for monsters of those levels.
-- { lowest level, highest level, zone id, weight }: every row whose levels hold the party's level takes part.
-- (2026-12-13, Anil: well known camps fed to the AI when bots form parties) the bands and weights now come from
-- bots_camps.lua (bots_camps_data.lua, generated from modules/custom/tools/bots_camps_source.json, which holds these rows):
-- what bots say about camps and where their parties go is one list. The table below is the fallback when it cannot be read.
local PARTY_AREAS = (function(fallback)
    local okC, camps = pcall(require, 'modules/custom/lua/bots_camps')
    local rows = okC and type(camps) == 'table' and camps.bands and camps.bands() or nil
    if type(rows) == 'table' and #rows > 0 then
        print(string.format('[bots] party zones: %d camp rows from bots_camps_data.lua', #rows))
        return rows
    end

    print('[bots] party zones: bots_camps_data.lua not read, using the built-in list')
    return fallback
end)({
    -- 10-14: Valkurm, Buburimu; the fields of the three nations; the first dungeons
    -- (2026-12-05: "Yes, lower Valkurm's share for level 10-12 parties": its roaming goblins Lv17-25 were the main
    -- killer of the Lv10-15 parties there) half the share at 12. (2026-12-05, 21:20: 64 bot deaths there for 86 kills, its
    -- hares and lizards Lv15-19: nothing a Lv10-11 party can pull, all that walks by kills it: Valkurm from Lv12)
    -- Valkurm from Lv12
    -- (2026-12-12) Valkurm and Buburimu from 13: their lowest monsters are Lv15 (1-3 over the highest member); Pashhow added
    { 13, 14, 103, 50 }, { 13, 14, 118, 25 }, -- Valkurm Dunes, Buburimu Peninsula (Pashhow 12-14 dropped 2026-12-12: Lv27 aggressive Malboros)
    { 10, 14, 102, 7 }, { 10, 14, 108, 7 }, { 10, 14, 117, 6 }, -- La Theine Plateau, Konschtat Highlands, Tahrongi Canyon
    { 12, 15, 198, 5 },                                    -- Maze of Shakhrami (Meriphataud 12-14 dropped 2026-12-12: Lv17-21 goblins)
    -- (2026-12-06, 16:05: Lv20 bats killed three bots of a Lv10 party in Ordelle's) Ordelle's from Lv12
    -- (2026-12-13, Anil: "drop ordelle's" after three wipes in one night by Lv17-20 goblins and bats) not for Lv12-14
    { 11, 14, 192, 3 },                                    -- Inner Horutoto Ruins
    -- 15-19: Valkurm, Buburimu; Jugner, Pashhow, Meriphataud and the rest
    { 15, 19, 103, 45 }, { 15, 19, 118, 25 },
    { 15, 19, 104, 6 }, { 15, 19, 119, 6 }, -- Jugner Forest, Meriphataud (Pashhow 15-19 dropped 2026-12-12: Lv27 aggressive Malboros)
    -- (2026-12-06, 16:05: a Lv15 party wiped twice by Korroloka's aggressive Lv24-25 jellies; its Lv20 worms link with
    -- Lv24 ones) Korroloka from Lv18
    { 18, 19, 173, 4 }, { 17, 19, 120, 3 }, { 16, 19, 110, 3 }, -- Korroloka Tunnel, Sauromugue Champaign, Rolanberry
    { 15, 19, 198, 3 }, { 15, 19, 191, 2 }, { 15, 19, 147, 2 }, { 15, 19, 151, 2 }, -- Shakhrami, Dangruf, Beadeaux, Oztroja
    { 15, 19, 192, 3 },                                    -- Inner Horutoto Ruins (Ordelle's dropped 2026-12-13: 16 of 31 party deaths)
    -- 20-27: Qufim
    { 24, 28, 126, 50 },                                   -- Qufim Island (2026-12-12: from 24, was 20 - its monsters are Lv26-29)
    { 20, 27, 119, 8 }, { 20, 27, 120, 8 }, { 20, 27, 110, 6 }, { 20, 27, 166, 6 }, -- Meriphataud, Sauromugue, Rolanberry, Ranguemont
    { 20, 27, 184, 5 }, { 20, 27, 173, 5 }, { 20, 27, 198, 5 }, { 20, 27, 193, 4 }, -- Lower Delkfutt's, Korroloka, Shakhrami, Ordelle's
    { 20, 27, 121, 4 }, { 20, 27, 149, 3 }, { 20, 26, 142, 3 },   -- Zi'Tah, Davoi, Yughott Grotto
    -- 28-36: the jungles of Kazham
    { 28, 36, 123, 25 }, { 29, 36, 124, 25 },              -- Yuhtunga Jungle, Yhoator Jungle
    { 29, 36, 176, 8 }, { 28, 36, 111, 5 }, { 28, 36, 151, 4 }, { 28, 36, 105, 4 }, -- Sea Serpent Grotto, Beaucedine, Oztroja, Batallia
    { 28, 36, 4, 5 }, { 28, 36, 24, 4 }, { 28, 36, 25, 3 }, { 28, 36, 7, 4 },       -- Bibiki Bay, Lufaise, Misareaux, Attohwa
    { 28, 36, 114, 5 }, { 28, 36, 120, 4 }, { 28, 36, 11, 3 },    -- Eastern Altepa, Sauromugue, Oldton Movalpolos
    -- 37-41: Garlaige Citadel
    { 37, 41, 200, 45 },
    { 37, 41, 197, 15 }, { 37, 41, 124, 10 }, { 37, 41, 176, 8 }, { 37, 41, 125, 8 }, -- Crawlers' Nest, Yhoator, SSG, W. Altepa
    { 37, 41, 121, 6 }, { 37, 41, 204, 4 }, { 37, 41, 25, 4 },    -- Zi'Tah, Fei'Yin, Misareaux
    -- 42-49: Crawlers' Nest
    { 42, 49, 197, 45 },
    { 45, 49, 208, 10 }, { 42, 49, 125, 6 }, { 42, 49, 212, 6 }, { 42, 49, 200, 5 }, -- Quicksand, W. Altepa, Gustav, Garlaige
    { 42, 49, 112, 5 }, { 42, 48, 111, 5 }, { 42, 49, 124, 5 }, { 42, 49, 169, 4 }, -- Xarcabard, Beaucedine, Yhoator, Toraimarai
    { 42, 49, 24, 4 }, { 42, 49, 25, 3 },                  -- Lufaise, Misareaux
    -- 50-59: Kuftal, Sea Serpent Grotto
    { 54, 59, 174, 20 }, { 50, 59, 176, 15 },
    { 50, 59, 200, 5 }, { 50, 59, 197, 6 }, { 50, 59, 169, 4 }, -- Garlaige, Crawlers', Toraimarai
    { 52, 59, 5, 4 }, { 54, 59, 153, 6 }, { 54, 59, 205, 6 }, { 56, 59, 113, 4 },   -- Uleguerand, Boyahda, Ifrit's, Teriggan
    { 54, 59, 122, 3 }, { 56, 59, 51, 3 }, { 55, 59, 79, 3 },     -- Ro'Maeve, Wajaom, Caedarva
    -- 60-67: Boyahda Tree, Ifrit's Cauldron, Aydeewa
    { 60, 67, 153, 20 }, { 60, 67, 205, 15 }, { 60, 67, 68, 15 },
    { 60, 67, 113, 8 }, { 60, 67, 174, 8 }, { 60, 67, 79, 6 }, { 60, 67, 5, 6 }, -- Teriggan, Kuftal, Caedarva, Uleguerand
    { 60, 67, 7, 5 }, { 60, 67, 51, 5 }, { 60, 67, 52, 5 }, { 60, 67, 128, 5 },    -- Attohwa, Wajaom, Bhaflau, Valley of Sorrows
    { 60, 67, 169, 4 }, { 60, 67, 12, 4 },                 -- Toraimarai, Newton Movalpolos
    -- 68-75: Valley of Sorrows, Uleguerand, Den of Rancor, the Aht Urhgan wilds
    { 68, 72, 128, 12 }, { 68, 75, 5, 10 }, { 68, 75, 160, 10 },
    { 68, 75, 61, 8 }, { 68, 75, 52, 8 }, { 68, 75, 68, 8 }, { 68, 75, 79, 8 }, { 68, 75, 153, 8 }, -- Zhayolm, Bhaflau, Aydeewa, Caedarva, Boyahda
    { 68, 75, 54, 6 }, { 68, 75, 51, 6 }, { 68, 75, 113, 6 }, { 68, 75, 213, 5 }, { 68, 75, 174, 5 }, -- Arrapago, Wajaom, Teriggan, Onzozo, Kuftal
    { 68, 75, 65, 5 }, { 68, 75, 62, 4 }, { 68, 75, 4, 4 }, { 68, 75, 7, 4 }, { 68, 75, 122, 4 }, { 68, 75, 12, 4 }, -- Mamook, Halvung, Bibiki, Attohwa, Ro'Maeve, Newton
    -- (2026-12-05: "Those are fun places too. I want the bots to use them but at their leveling range monsters
    -- there") the dungeons: at the levels of this server's own monsters there, now and then
    -- (2026-12-12) King Ranperre's Tomb dropped: undead and goblins at these levels (68 party deaths on 2026-12-12)
    { 24, 27, 123, 5 },   -- Yuhtunga Jungle (beside its 28-36 row)
    { 37, 51, 123, 4 },
    { 34, 36, 200, 5 },   -- Garlaige Citadel (beside its 37-59 rows)
    { 35, 67, 195, 4 },   -- The Eldieme Necropolis
    { 44, 67, 213, 4 },   -- Labyrinth of Onzozo (beside its 68-75 row)
    { 46, 68, 167, 4 },   -- Bostaunieux Oubliette
    { 39, 41, 212, 4 },   -- Gustav Tunnel (beside its 42-49 row)
    { 50, 52, 212, 4 }, { 59, 59, 212, 4 },
    { 62, 68, 212, 4 },
    { 70, 75, 212, 4 },
    { 60, 63, 200, 4 },
})
-- (2026-12-05: "If a zone becomes too full") a zone with parties camping in it already is drawn less: a main camp
-- (weight 25+) holds ZONE_FULL_BIG parties, any other ZONE_FULL_SMALL; full: left out while the band has room (see partyArea)
local ZONE_FULL_BIG, ZONE_FULL_SMALL = 10, 4

local HOME_NATION = { [230] = 0, [231] = 0, [232] = 0, [100] = 0, [101] = 0, [102] = 0, [234] = 1, [235] = 1, [236] = 1, [106] = 1, [107] = 1, [108] = 1,
                      [238] = 2, [239] = 2, [240] = 2, [241] = 2, [115] = 2, [116] = 2, [117] = 2 }

local JOB_NAMES = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP' }
local HEALERS = { WHM = true, RDM = true }
local NUKERS = { BLM = true, RDM = true }
-- the job's starting weapon (xi.player.charCreate gives it but does not equip it)
local START_WEAPON = { WAR = 'ONION_SWORD', WHM = 'ONION_ROD', BLM = 'ONION_STAFF', RDM = 'ONION_DAGGER', THF = 'ONION_KNIFE' }
-- weapon skill ids by weapon type: skill type 1-12 (hand-to-hand ... staff) use ids (type-1)*16 + 1..16
local function wsFitsWeapon(wsId, skillType)
    if not skillType or skillType < 1 or skillType > 12 then
        return false
    end

    local lo = (skillType - 1) * 16
    return wsId >= lo and wsId <= lo + 15
end

local NUKES = { 'thunder', 'blizzard', 'fire', 'aero', 'water', 'stone' }   -- best first
local CURES = { 'cure_iv', 'cure_iii', 'cure_ii', 'cure' }

-- (2026-12-05: "they know when to pull while looking at the monster if it will chain or aggro") what the bots
-- see of the monsters: links and aggro by the server's own rules (bots_senses.lua). Without it they hunt as before.
local sensesOk, senses = pcall(require, 'modules/custom/lua/bots_senses')
if not sensesOk or type(senses) ~= 'table' then
    print('[bots] bots_senses.lua could not be loaded (bots pull without looking for links): ' .. tostring(senses))
    senses = nil
end

-- (2026-12-05, stage 3) adds are put to sleep (bots_sleep.lua). Without it they are fought as before.
local sleepOk, sleeper = pcall(require, 'modules/custom/lua/bots_sleep')
if not sleepOk or type(sleeper) ~= 'table' then
    print('[bots] bots_sleep.lua could not be loaded (adds are not slept): ' .. tostring(sleeper))
    sleeper = nil
end

-- (2026-12-05, stage 4) skillchains, magic bursts, 2-hours (bots_chain.lua). Without it: weapon skills at 1000 TP.
local chainOk, chain = pcall(require, 'modules/custom/lua/bots_chain')
if not chainOk or type(chain) ~= 'table' then
    print('[bots] bots_chain.lua could not be loaded (no skillchains): ' .. tostring(chain))
    chain = nil
end

local PULL_LOOKS = 8       -- nearest candidates looked at for links / adds per scan (the rest wait for the next)
local RISKY_KEEP = 20        -- seconds a monster that would link or bring adds is passed over before a new look

local data
local state                  -- the brains' state table from bots.lua ([bot id] = st)
local mobCache = {}          -- [zone id] = { at = os.time(), list = mobs }
local claimed = {}           -- [mob id] = bot id that went for it (so two bots do not run at the same monster)
local nextPartyCheck = 0

local function rnd(a, b)
    return math.random(a, b)
end

local function now()
    return os.time()
end

-- (2026-12-05, 16:56-17:12: a bot sat down and stood up 49 times in 2 minutes, four others the same) a damage-over-time
-- effect (a monster's Poison, Dia, Bio ...) wakes a resting character at each tick, so a bot under one sat, was woken,
-- sat again every 3 s. As a player does, it does not sit while one is on it: it waits it out standing. (BotHeal is
-- wrapped once for every caller.)
-- (2026-12-05, 17:53: a bot still sat 9 times under poison: at server start this file loads before bots.cpp registers
-- BotHeal, so there was nothing to wrap; it is wrapped again from H.tick, once BotHeal is there)
local DOT_NAMES = { 'POISON', 'BIO', 'DIA', 'BURN', 'FROST', 'CHOKE', 'RASP', 'SHOCK', 'DROWN', 'HELIX' }
local function guardHeal()
    if type(BotHeal) ~= 'function' or rawget(_G, 'BotHealRaw') then
        return
    end

    BotHealRaw = BotHeal
    BotHeal = function(id, on, ...)
        if on and xi and xi.effect then
            local ok, dot = pcall(function()
                local p = GetPlayerByID(id)
                if not p then
                    return false
                end

                for _, n in ipairs(DOT_NAMES) do
                    if xi.effect[n] and p:hasStatusEffect(xi.effect[n]) then
                        return true
                    end
                end

                return false
            end)
            if ok and dot then
                return false
            end
        end

        return BotHealRaw(id, on, ...)
    end
end

guardHeal()

local function d2(a, b)
    return (a.x - b.x) ^ 2 + (a.z - b.z) ^ 2
end

local function pick(list)
    return list[rnd(1, #list)]
end

local function gameData()
    if data == nil then
        local ok, d = pcall(require, DATA_PATH)
        data = (ok and type(d) == 'table') and d or {}
        data.spells, data.ws = data.spells or {}, data.ws or {}
        -- (2026-12-04) Raise, which crowds_data.lua does not list: learnt like the other spells (prepare)
        data.spells.raise = data.spells.raise or { 12, { WHM = 25, RDM = 35 } }
        data.spells.raise_ii = data.spells.raise_ii or { 13, { WHM = 56 } }
        data.spells.raise_iii = data.spells.raise_iii or { 140, { WHM = 70 } }
        -- (2026-12-05, stage 3) the area sleeps, for adds (bots_sleep.lua; Sleep, Sleep II, Foe Lullaby are listed)
        data.spells.sleepga = data.spells.sleepga or { 273, { BLM = 31 } }
        data.spells.sleepga_ii = data.spells.sleepga_ii or { 274, { BLM = 56 } }
        data.spells.horde_lullaby = data.spells.horde_lullaby or { 376, { BRD = 25 } }
        -- (2026-12-05: "Also add that whitemage casts poisona if the bot is poisoned")
        data.spells.poisona = data.spells.poisona or { 14, { WHM = 6 } }
    end

    return data
end

-- (2026-12-05: "the bots wait for the server to be online for at least 5 minutes before starting the sequence of
-- getting into parties because when I start the servers, not enough bots are loaded in. In the meantime, they can check
-- the shops, craft, mining, logging, fishing") WARMUP s after the server came up (this file loaded; kept across a
-- reload of the file) no party forms or tops up, no bot looks for one or sets out to level (bots.lua); a player's
-- "!bots hunt" still works at once
local WARMUP = 300
BotsServerUp = rawget(_G, 'BotsServerUp') or os.time()
function H.warmingUp()
    return os.time() - BotsServerUp < WARMUP
end

function H.setup(brainState)
    state = brainState
end

-----------------------------------
-- (2026-12-03, DelicateCode) a market errand: a bag full in the middle of a hunt
-- Its hunt is not over: it goes to the auction house (bots_craft.lua sells until it has room again), then back to
-- the same camp, with the time it had left when it went (the timer waits for it).
-- (2026-12-05) only a bot hunting ALONE does this. A bot in a party stays with it, full bag or not (the others
-- would stand and wait): it sells once the party is over (bots_craft.lua C.choose: a full bag goes to market first).
-- Gathering and fishing stop on a full bag the same way (bots_craft.lua).
-- Once per hunt (no back and forth), only with something to sell, never in a fight or on a quest hunt.
-----------------------------------
local ERRAND_CHECK = 5 * 60 -- seconds between two looks at its bag while hunting (a full bag waits at most this long)
local craftMod          -- bots_craft.lua (the market)

function H.setCraft(c)
    craftMod = c
end

local function wantsErrand(bot, st, h, t)
    if h.errandDone or st.quest or not craftMod or not craftMod.start or not craftMod.hasSellables then
        return false
    end

    -- its bag is looked at once every ERRAND_CHECK (in between: only this time comparison); a look that falls in a fight
    -- waits for the end of that fight, not for the next ERRAND_CHECK
    if t < (h.bagCheckAt or 0) or h.phase == 'fight' or bot:isEngaged() then
        return false
    end

    h.bagCheckAt = t + ERRAND_CHECK
    if bot:getFreeSlotsCount() > 0 then
        return false
    end
    -- a real player in its party (a bot party that asked you along): it stays, full bag or not - nobody walks out on you
    for _, m in pairs(bot:getParty() or {}) do
        if m:getObjType() == xi.objType.PC and not BotIsBot(m:getID()) then
            return false
        end
    end

    local ok, has = pcall(craftMod.hasSellables, bot)
    return ok and has == true
end

-- forward: H.resume (below) is used here when no market can be reached
local function startErrand(bot, st, h, role, leaderId)
    local t = now()
    if h.target and claimed then
        claimed[h.target] = nil
    end

    h.target, h.attacking, h.phase, h.errandDone = nil, nil, 'find', true
    st.errand = { role = role, leaderId = leaderId, remaining = math.max(0, h.untilT - t), h = h }
    st.hunt = nil
    BotStop(bot:getID())
    BotHeal(bot:getID(), false)
    print(string.format('[bots] %s has a full bag: off to the auction house, then back to its hunt (%s, %d min left)', bot:getName(),
        role == 'solo' and 'alone' or 'its party', math.floor(st.errand.remaining / 60)))
    local ok, r = pcall(craftMod.start, bot, st, 'market')
    if ok and r == 'zoning' then
        return 'zoning'
    elseif ok and r then
        return nil
    end

    return H.resume(bot, st) -- (no auction house it can reach: straight back)
end

local function jobOf(bot)
    return JOB_NAMES[bot:getMainJob()] or 'WAR'
end

local function isBot(e)
    return e and BotIsBot(e:getID())
end

local function realPlayersIn(zone)
    local out = {}
    for _, p in ipairs(zone:getPlayers()) do
        if not isBot(p) then
            out[#out + 1] = p
        end
    end

    return out
end

local function mobsOf(zone)
    local zid = zone:getID()
    local c = mobCache[zid]
    if not c or now() - c.at >= 3 then
        c = { at = now(), list = zone:getMobs() }
        mobCache[zid] = c
    end

    return c.list
end

-- (2026-12-05, the 13:10 session: a dozen parties in Valkurm Dunes announced pull after pull for 15 minutes and never
-- touched a monster) in a zone where a real player is, the server walks bots by its strict rule (bots.cpp planPath): a
-- bot more than 0.75 yalm beside the walking map, or 1.5 above or below it, gets no way at all and waits for good; so
-- does a monster that far off it (one that flies). The camp was the spot 12-22 yalms from a monster, at the monster's
-- height, and the members came to its side (+1, +1), unchecked: on the dunes that is often off the ground.
-- groundPoint: the walking map's spot right there (nil: none near, or only another floor / a cave below).
local function groundPoint(zone, p)
    if not zone or not p then
        return nil
    end

    local ok, q = pcall(function()
        return zone:findClosestNavPoint({ x = p.x, y = p.y or 0, z = p.z })
    end)
    if not ok or type(q) ~= 'table' or type(q.x) ~= 'number' then
        return nil
    end

    if (q.x - p.x) ^ 2 + (q.z - p.z) ^ 2 > 8 * 8 or math.abs((q.y or 0) - (p.y or 0)) > 10 then
        return nil
    end

    return q
end

H.groundPoint = groundPoint

-- is the spot on the walking map as the strict rule wants it (a little inside its limits)? true when unknown
local function onWalkingMap(zone, p, up)
    local q = groundPoint(zone, p)
    if not q then
        return zone == nil or type(zone.findClosestNavPoint) ~= 'function' -- (no answer from the server: as before)
    end

    return (q.x - p.x) ^ 2 + (q.z - p.z) ^ 2 <= 0.6 * 0.6 and math.abs(q.y - (p.y or 0)) <= (up or 1.3)
end

H.onWalkingMap = onWalkingMap

-- a spot put on the ground (for a teleport): the walking map's spot there, else the spot itself
local function grounded(zone, p)
    local q = groundPoint(zone, p)
    return q and { x = q.x, y = q.y, z = q.z } or p
end

-- (2026-12-06, the 13:20 session: a real player in Valkurm Dunes, four members stood 45 s twice on a 21-yalm walk to their camp,
-- then were put there; a puller "came 0 nearer" twice) with a real player in the zone the strict walk (bots.cpp
-- planPath) also refuses a GOAL more than 0.75 yalm beside the walking map or 2.0 above / below it, and our goals (camp
-- slots, the points of a way around monsters, a spot beside a monster) were sent at whatever height they had. Every walk
-- of a hunting bot goes through here: in a zone with a real player, the goal is put on the walking map first (elsewhere
-- the server's own walk does that). Real players per zone are looked up once a second.
H.playerSeen = {}
function H.playerHere(zone)
    local zid = zone:getID()
    local c = H.playerSeen[zid]
    local t = now()
    if not c or c.at ~= t then
        c = { at = t, yes = #realPlayersIn(zone) > 0 }
        H.playerSeen[zid] = c
    end

    return c.yes
end

function H.moveTo(id, x, y, z)
    local bot = GetPlayerByID(id)
    local zone = bot and bot:getZone()
    if zone then
        local okP, here = pcall(H.playerHere, zone)
        if okP and here then
            local q = groundPoint(zone, { x = x, y = y, z = z })
            if q then
                x, y, z = q.x, q.y, q.z
            end
        end
    end

    return BotMoveTo(id, x, y, z)
end

-- (2026-12-06) a walk that has not come nearer for a few seconds, in a zone with a real player: the bot is put on the
-- walking map under it once (the strict walk refuses to start more than 0.75 yalm beside it), and its next turn sends
-- the walk again. True when it was moved.
function H.nudge(bot, why)
    local zone = bot:getZone()
    if not zone or not H.playerHere(zone) then
        return false
    end

    local p = bot:getPos()
    local q = groundPoint(zone, p)
    if not q or ((q.x - p.x) ^ 2 + (q.z - p.z) ^ 2 <= 0.1 * 0.1 and math.abs(q.y - p.y) <= 0.3) then
        return false
    end

    local ok = pcall(function()
        bot:setPos(q.x, q.y, q.z, p.rot or 0)
    end)
    if ok then
        print(string.format('[bots] %s stalls on its walk (%s): put on the walking map, on its way again', bot:getName(), why))
    end

    return ok
end

-- a hunting bot standing still just off the walking map (the walls guard, nav_guard.lua, lets 1.5 yalm beside it and
-- 2.5 above or below it pass; the strict walk does not) is put on the ground under it. One look per GROUND_EVERY s
-- while it stands still (a walking bot is on the map); nothing when the server cannot tell.
local GROUND_EVERY = 5
local function onGround(bot, h, t)
    if t < (h.groundAt or 0) or (BotIsMoving and BotIsMoving(bot:getID())) then
        return
    end

    h.groundAt = t + GROUND_EVERY
    local zone = bot:getZone()
    local p = bot:getPos()
    local q = groundPoint(zone, p)
    -- (2026-12-06, 16:05: 942 in 2 hours, a quarter of them 1.3-1.5 above or below, which the strict walk takes) 1.5
    if not q or ((q.x - p.x) ^ 2 + (q.z - p.z) ^ 2 <= 0.6 * 0.6 and math.abs(q.y - p.y) <= 1.5) then
        return
    end

    local ok = pcall(function()
        bot:setPos(q.x, q.y, q.z, p.rot or 0)
    end)
    if ok then
        h.grounded = (h.grounded or 0) + 1
        print(string.format('[bots] %s stood off the walking map (%.1f yalms beside it, %.1f above / below): put back on the ground',
            bot:getName(), math.sqrt((q.x - p.x) ^ 2 + (q.z - p.z) ^ 2), math.abs(q.y - p.y)))
    end
end

H.onGround = onGround

local function isEnemy(mob)
    local ok, a = pcall(function()
        return mob:getAllegiance()
    end)
    return ok and a == ((xi.allegiance and xi.allegiance.MOB) or 0)
end

-- a monster this bot (or its party) may take
local function freeMob(mob, bot, players, partyIds)
    if not isEnemy(mob) or not mob:isAlive() then
        return false
    end

    local ok, busy = pcall(function()
        -- (2026-11-26, Art-Machine) the monsters that grow into an NM when left alone (custom/late/grow_nms.lua) are
        -- left alone by bots: a fight begins the monster's count again, and Vilma never came
        return mob:isNM() or mob:isEngaged() or mob:getTarget() ~= nil or
            (xi.growNm ~= nil and xi.growNm.leave ~= nil and xi.growNm.leave[mob:getID()] == true)
    end)
    if not ok or busy then
        return false
    end

    local owner = claimed[mob:getID()]
    if owner and not (partyIds and partyIds[owner]) and owner ~= bot:getID() then
        local e = GetPlayerByID(owner)
        if e and e:isAlive() then
            return false
        end
    end

    local mp, bp = mob:getPos(), bot:getPos()
    for _, p in ipairs(players) do
        local pp = p:getPos()
        if d2(pp, mp) <= PLAYER_SPACE * PLAYER_SPACE and d2(pp, bp) > WATCH_RANGE * WATCH_RANGE then
            return false
        end
    end

    return true
end

-----------------------------------
-- spells, weapon, weapon skills
-----------------------------------
-- learns its job's spells up to its level (as if it bought the scrolls) and equips its weapon
local function prepare(bot)
    local job, lvl = jobOf(bot), bot:getMainLvl()
    -- (2026-12-04) out to fight: the fishing rod comes off, and a pulling job puts on its bow / throwing items
    -- (bought if it has none: bots_gear.lua)
    local okG, gearMod = pcall(require, 'modules/custom/lua/bots_gear')
    if okG and type(gearMod) == 'table' and gearMod.offRod then
        gearMod.offRod(bot)
        pcall(gearMod.pullKit, bot)
    end

    for _, s in pairs(gameData().spells) do
        local need = s[2] and s[2][job]
        -- (spells from scrolls on: 18+ only bought as scrolls, bots_party.lua)
        local scrolls = xi.bots and xi.bots.scrollsOn and xi.bots.scrollsOn(bot)
        if need and need <= lvl and (need < 18 or not scrolls) and not bot:hasSpell(s[1]) then
            pcall(function()
                bot:addSpell(s[1], { silentLog = true })
            end)
        end
    end

    local weapon = START_WEAPON[job]
    if weapon and xi.item and xi.item[weapon] and xi.slot and bot:getEquipID(xi.slot.MAIN) == 0 then
        pcall(function()
            bot:equipItem(xi.item[weapon])
        end)
    end
end

local function bestSpell(bot, names)
    local job, lvl = jobOf(bot), bot:getMainLvl()
    for _, name in ipairs(names) do
        local s = gameData().spells[name]
        if s and s[2][job] and s[2][job] <= lvl and bot:hasSpell(s[1]) then
            return s[1]
        end
    end

    return nil
end

-- the weapon skills it can use now with its weapon (ids, lowest level first)
local function weaponSkills(bot)
    local skillType = xi.slot and bot:getWeaponSkillType(xi.slot.MAIN) or nil
    if skillType == 0 then
        skillType = 1 -- no weapon: hand-to-hand
    end

    local out = {}
    for _, w in ipairs(gameData().ws[jobOf(bot)] or {}) do
        if w[1] <= bot:getMainLvl() and wsFitsWeapon(w[2], skillType) then
            out[#out + 1] = w[2]
        end
    end

    return out
end

local function weaponSkill(bot, h)
    if bot:getTP() < 1000 or now() < (h.wsWait or 0) then
        return nil
    end

    local list = weaponSkills(bot)
    return list[#list]
end

-----------------------------------
-- choosing where to hunt
-----------------------------------
local function nationOf(bot)
    local ok, n = pcall(function()
        return bot:getNation()
    end)
    return (ok and n) or HOME_NATION[bot:getZoneID()] or 0
end

-- monster levels a bot hunts: alone "easy prey" to "decent challenge"; a party of 3+ "even match" to "tough";
-- (2026-12-04) a party of 5-6 (a number: its size) from level 30 up to "very tough", the monsters full parties
-- chained in the era. (Below 30 too, at first: in one evening the level 10-14 parties of 5-6 in Valkurm Dunes met
-- monsters 5 levels up, and 133 bots fell 209 times in 35 minutes. Low parties stay at "tough".)
-- (2026-12-05: "I'm tired of seeing dead bots because they're 3 fighting a monster higher than what they can
-- take ... prioritize 6 members when going to level up on VT or INC monsters") how tough, by the party's size, as the
-- game's /check says it to its weakest member (EMobDifficulty: 3 decent challenge, 4 even match, 5 tough,
-- 6 very tough, 7 incredibly tough):
local CHECK_FLOOR   = 3 -- a party never hunts easier than "decent challenge" (little exp)
-- (2026-12-05, after the 13:10 session: level 10 parties of six went for Lv16-20 Snippers and were wiped by them
-- and the goblins around) "a group of 6 party members can tackle up to 5 or 6 levels over their lowest party members,
-- a group of 5, 4 or 5 levels over, a group of 4, 3-4 levels over", and "focusing on the lowest level monsters first".
-- So: never more than LEVEL_CAP levels over the weakest member, never easier than decent challenge (its /check), and
-- among those the lowest monsters first, then the nearest. (Was: very tough / incredibly tough first for six.)
-- (2026-12-12, Anil: "let's try fighting 1-3 levels above first and see if they keep dying") the day's log: 407 deaths in
-- bot parties, most to monsters 4-6 levels over the bot that fell (the cap was over the weakest member, and the server
-- pays exp against the highest). Now LEVEL_CAP is over the party's HIGHEST member, and the floor is LEVEL_CAP - 2:
-- 5 or 6 members +1..+3, 4 members 0..+2, 3 members -1..+1. Monsters that attack on their own (undead, beastmen at
-- their camps, bombs, ghosts, elementals, hounds) are not pulled at all.
local LEVEL_CAP = { [6] = 3, [5] = 3, [4] = 2, [3] = 1 }
local function levelRange(lvl, party)
    if party then
        local n = math.max(3, math.min(6, type(party) == 'number' and party or 3))
        return math.max(1, lvl - 3), lvl + PARTY_SPAN + LEVEL_CAP[n] -- (lvl: the weakest; the cap counts from the highest)
    end

    -- (2026-12-12, Anil: "let them kill easy preys (except at lv1-lv3)"; the log of that day: 12,141 deaths of bots
    -- hunting alone, most at levels 1-5 to a monster one level above them) never above its own level; from level 4
    -- only easy prey (the /check, in the hunt's monster scan: H.soloFits)
    -- (2026-12-12) up to 10 the easy prey reaches 6 levels down (a Lv9 gets 100 exp from a Lv3), so the look goes that far
    return math.max(1, lvl - (lvl <= 10 and 6 or 5)), lvl
end

-- (2026-12-12) a bot hunting alone: from SOLO_EASY_FROM on only monsters that /check as easy prey (or incredibly easy prey
-- that still gives exp); below that level anything up to its own level (there is next to no easy prey at levels 1-3)
-- (no new locals here: this file's main chunk is at LuaJIT's 200-local limit)
function H.soloFits(bot, mob)
    if bot:getMainLvl() < 10 and H.isBeast(mob) then
        return false -- (2026-12-12: a lone bot below Lv10 never takes on a beastman)
    end

    -- (2026-12-12, Anil: yes to "solo bots stop pulling aggressive mobs") a monster that attacks on its own is not taken
    -- (goblins, orcs, yagudo, quadav, crawlers ... were 4,500 of that morning's 12,141 solo deaths)
    if senses then
        local okI, i = pcall(senses.info, mob)
        if okI and i and i.aggressive then
            return false
        end
    end

    if bot:getMainLvl() < 4 then -- (SOLO_EASY_FROM)
        return true
    end

    local ok, c = pcall(function()
        return bot:checkDifficulty(mob)
    end)
    if not ok or type(c) ~= 'number' then
        return mob:getMainLvl() < bot:getMainLvl() -- (no /check: below its level)
    end

    return c >= 1 and c <= 2 -- incredibly easy prey, easy prey
end


H.levelRange = levelRange

-- how well a monster fits a party of `size` (`lvl`: its lowest member's level): nil too tough or too easy, else its
-- levels over the weakest member (lower first: the lowest monsters are taken first)
local function partyFit(probe, mob, size, lvl)
    local n = math.max(3, math.min(6, size))
    local okL, pl = pcall(function()
        return probe:getMainLvl()
    end)
    local low = (okL and type(pl) == 'number') and math.min(lvl, pl) or lvl
    -- (2026-12-12) the party's highest member (the server grades exp against it); a Level Sync party shows its synced levels
    local high = low
    pcall(function()
        for _, m in pairs(probe:getParty() or {}) do
            local ml = m:getMainLvl()
            if type(ml) == 'number' and ml > high and ml <= low + 10 then
                high = ml
            end
        end
    end)

    local d = mob:getMainLvl() - high
    if d > LEVEL_CAP[n] or d < LEVEL_CAP[n] - (LEVEL_CAP.window or 2) then
        return nil
    end

    -- (2026-12-12) only monsters that do not attack on their own
    if senses then
        local okI, i = pcall(senses.info, mob)
        if okI and i and i.aggressive then
            return nil
        end
    end

    return d
end

H.partyFit = partyFit

local function partiesIn(zoneId)
    local n = 0
    for _, st in pairs(state or {}) do
        local h = st.hunt
        if h and h.leaderOf and h.phase ~= 'member' and h.zone == zoneId then
            n = n + 1
        end
    end

    return n
end

-- the band's usual camp (its heaviest row): where a party goes when the drawn zone has no camp for it
local function mainArea(lvl)
    local best
    for _, a in ipairs(PARTY_AREAS) do
        if lvl >= a[1] and lvl <= a[2] and (not best or a[4] > best[4]) then
            best = a
        end
    end

    return best and best[3] or 103
end

H.mainArea = mainArea

-- a weighted draw among the rows for this level, each weight cut down by the parties already there
-- (2026-12-06: "if Valkurm had max parties ... they go to another zone in the list from their leveling range
-- zones") a full zone is left out while the band has one with room (all full: the least crowded ones, see below);
-- `skip`: zones already tried ([zone id] = true) - nil when every zone of the band was tried
local function partyArea(lvl, crowd, skip)
    crowd = crowd or partiesIn
    local rows, total = {}, 0
    local roomy = false
    for _, a in ipairs(PARTY_AREAS) do
        if lvl >= a[1] and lvl <= a[2] and not (skip and skip[a[3]]) then
            local full = a[4] >= 25 and ZONE_FULL_BIG or ZONE_FULL_SMALL
            local n = crowd(a[3])
            local w = n >= full and a[4] or a[4] * (1 - 0.5 * n / full)
            rows[#rows + 1] = { a[3], w, n, n >= full, n / full }
            roomy = roomy or n < full
        end
    end

    -- (2026-12-06, 16:05: every zone of the 10-14 band full, the draw kept its weights: Valkurm and Buburimu went to
    -- 15-16 parties each for 10, their camps emptied, about 50 camp moves in 10 minutes) every zone full: only the
    -- zones with the most room left (the fewest parties for what they hold) are drawn, by their weights
    local least
    if not roomy then
        for _, row in ipairs(rows) do
            least = math.min(least or row[5], row[5])
        end
    end

    for _, row in ipairs(rows) do
        if (roomy and row[4]) or (least and row[5] > least + 1e-9) then
            row[2] = 0
        end

        total = total + row[2]
    end

    if skip and #rows == 0 then
        return nil, 0
    end

    if total <= 0 then
        return 103, 0
    end

    local r = math.random() * total
    for _, row in ipairs(rows) do
        r = r - row[2]
        if r <= 0 and row[2] > 0 then
            return row[1], row[2] / total, row[3]
        end
    end

    local last = rows[#rows]
    return last[1], last[2] / total, last[3]
end

H.partyArea = partyArea

-- (2026-12-06) a zone and a camp for a party: the drawn zone; no camp there (none safe from strong roamers, no
-- monsters it would pull, no room): the next draw among the band's zones not tried yet; then its usual zone.
-- Returns zoneId, camp, chance, parties there (chance nil: its usual camp) - camp nil: nowhere
function H.partyCamp(huntLvl, size, probe, avoid)
    local tried = {}
    if avoid then
        tried[avoid] = true -- (2026-12-06: a party leaving a zone it could not pull in goes to another one)
    end

    for _ = 1, 12 do
        local zoneId, chance, there = partyArea(huntLvl, nil, tried)
        if not zoneId then
            break
        end

        tried[zoneId] = true
        local camp = H.findCamp(zoneId, huntLvl, size, probe)
        if camp then
            return zoneId, camp, chance, there
        end
    end

    local main = mainArea(huntLvl)
    if not tried[main] then
        local camp = H.findCamp(main, huntLvl, size, probe)
        if camp then
            return main, camp, nil, nil
        end
    end

    -- (2026-12-12) no camp out of sight of aggressive / night monsters anywhere in the band: the least bad spot, as before
    if not H.campLoose then
        H.campLoose = true
        local ok, zoneId, camp, chance, there = pcall(H.partyCamp, huntLvl, size, probe, avoid)
        H.campLoose = nil
        if ok and zoneId then
            print(string.format('[bots] a Lv%d party finds no camp clear of aggressive or night monsters: the least bad one', huntLvl))
            return zoneId, camp, chance, there
        end
    end

    return nil, nil
end

local function areaFor(lvl, nation)
    local options = {}
    for _, a in ipairs(AREAS) do
        if lvl >= a[1] and lvl <= a[2] then
            for _, z in ipairs(a[3][nation] or a[3][0]) do
                options[#options + 1] = z
            end
        end
    end

    if #options == 0 then
        options = AREAS[#AREAS][3][nation] or AREAS[#AREAS][3][0]
    end

    return pick(options)
end

-- a camp: next to a monster of the right level, far from real players, on walkable ground.
-- (2026-12-05) and out of reach of the aggressive monsters around (where they stand and where they spawn), as players
-- chose a camp: the spot with the fewest of them when none is clear. `probe`: the party's weakest member (or a level).
-- (2026-12-05: "Bots should also be dispersed around the map ... not camp near each others ... and also not camp
-- near the player party") a party camps PARTY_SPACE yalms or more from every other party's camp (their hunting
-- circles, CAMP_RADIUS each, do not overlap), a bot alone SOLO_SPACE from a party's camp; both stay CAMP_SPACE + 20
-- from you and your party. A party's camp goes by the lowest monsters it may hunt ("a level 10 party should be focusing
-- on the lowest level monsters in the map first"). No spot that far from everyone: the one farthest from the others.
local PARTY_SPACE = 80
local SOLO_SPACE  = 45

local function campsIn(zoneId)
    local out = {}
    for _, st in pairs(state or {}) do
        local h = st.hunt
        if h and h.leaderOf and h.phase ~= 'member' and h.zone == zoneId and h.camp then
            out[#out + 1] = h.camp
        end
    end

    return out
end

-- (2026-12-05, 14:34: a party of bots "all standing there doing nothing": its camp moved 8
-- times in 3 minutes, anywhere in the zone, a pull was tried 608 yalms from it) `near`: a spot ({x, y, z}): monsters
-- within NEAR_CAMP of it first (a camp a party can walk to); none there: anywhere, as before
local NEAR_CAMP = 120 -- (2026-12-05: was 200; a party walked across half of Valkurm to it)

local function findCamp(zoneId, lvl, partyLvl, probe, otherCamps, near)
    local zone = GetZone(zoneId)
    if not zone then
        return nil
    end

    local players = realPlayersIn(zone)
    local lo, hi = levelRange(lvl, partyLvl)
    local others = otherCamps or campsIn(zoneId)
    local space = partyLvl and PARTY_SPACE or SOLO_SPACE

    local candidates = {}
    for _, mob in ipairs(mobsOf(zone)) do
        local ml = mob:getMainLvl()
        if
            ml >= lo and ml <= hi and isEnemy(mob) and mob:isAlive() and not mob:isNM() and
            not (not partyLvl and lvl < 10 and H.isBeast(mob)) and -- (2026-12-12: no beastmen for solo bots below Lv10)
            not (xi.growNm ~= nil and xi.growNm.leave ~= nil and xi.growNm.leave[mob:getID()] == true) -- (see freeMob)
        then
            local mp = mob:getPos()
            local far = true
            for _, p in ipairs(players) do
                if d2(p:getPos(), mp) <= (CAMP_SPACE + 20) ^ 2 then
                    far = false
                    break
                end
            end

            if far then
                candidates[#candidates + 1] = mob
            end
        end
    end

    if near and #candidates > 0 then
        local close = {}
        for _, m in ipairs(candidates) do
            if d2(m:getPos(), near) <= NEAR_CAMP * NEAR_CAMP then
                close[#close + 1] = m
            end
        end

        if #close > 0 then
            candidates = close
        end
    end

    -- (2026-12-05, 17:06: a party in Tahrongi Canyon pulled nothing for 5 minutes: its camp was by the lowest
    -- monsters there, Lv9-11, easier than "decent challenge" to its Lv12, which it never pulls) a party camps only by
    -- monsters it would pull (partyFit by its weakest member)
    if partyLvl and type(probe) ~= 'number' and probe ~= nil and #candidates > 0 then
        local fit = {}
        for _, m in ipairs(candidates) do
            local okF, f = pcall(partyFit, probe, m, type(partyLvl) == 'number' and partyLvl or 3, lvl)
            if okF and f ~= nil then
                fit[#fit + 1] = m
            end
        end

        candidates = fit
    end

    -- a party: the lowest monsters first (those within 2 levels of the lowest there is, as long as some are free)
    -- (2026-12-05, 22:28: "why none of the parties [are] fighting Snipper and Beach Pugil and Damselfly?" - Valkurm's
    -- hares and lizards were always the lowest, so every camp was by them. "Yes, mix them in") 4 times in 10 the camp
    -- goes by tougher monsters the party can still take: a level drawn among those above the lowest group, +-1 around it
    if partyLvl and #candidates > 0 then
        local low = 999
        for _, m in ipairs(candidates) do
            low = math.min(low, m:getMainLvl())
        end

        local from, to = low, low + 2
        if math.random() < 0.4 then
            local higher = {}
            for _, m in ipairs(candidates) do
                if m:getMainLvl() > low + 2 then
                    higher[#higher + 1] = m:getMainLvl()
                end
            end

            if #higher > 0 then
                local at = higher[math.random(#higher)]
                from, to = at - 1, at + 1
            end
        end

        local lowest = {}
        for _, m in ipairs(candidates) do
            if m:getMainLvl() >= from and m:getMainLvl() <= to then
                lowest[#lowest + 1] = m
            end
        end

        candidates = lowest
    end

    -- how far a spot is from the nearest other camp (and real player): big is good
    local function room(camp)
        local near = math.huge
        for _, c in ipairs(others) do
            near = math.min(near, d2(c, camp))
        end

        for _, p in ipairs(players) do
            near = math.min(near, d2(p:getPos(), camp))
        end

        return math.sqrt(near)
    end

    local mobs = mobsOf(zone)
    -- (2026-12-06: "a bot shouldn't be near a camp with high level strong roaming monsters ... They could go
    -- somewhere else") the morning's log: 17 of 59 bots that fell were killed by three Lv34 monsters roaming through the
    -- camps of Lv16-21 parties (Korroloka, Beadeaux, Ordelles). An aggressive monster far above the weakest member (the
    -- camp watch's levels: 7 for six, 6 for five, else 5) where it stands or where it spawns keeps every camp 50 yalms
    -- beyond its notice range; no such spot here: no camp (the party tries another zone of its band)
    local strong = {}
    if senses then
        -- (2026-12-12) alone: aggressive monsters 2 levels over it already keep a camp away (was 5)
        local over = ({ [6] = 7, [5] = 6 })[type(partyLvl) == 'number' and partyLvl or 0] or (partyLvl and 5 or 2)
        for _, m in ipairs(mobs) do
            local okS, yes = pcall(function()
                return isEnemy(m) and m:isAlive() and m:getMainLvl() >= lvl + over and senses.aggroesOn(m, probe or lvl)
            end)
            if okS and yes then
                local r = senses.noticeRange(senses.info(m)) + 50
                local okP, sp = pcall(function()
                    return m:getSpawnPos()
                end)
                strong[#strong + 1] = { p = m:getPos(), sp = okP and type(sp) == 'table' and sp.x ~= nil and sp or nil, r2 = r * r }
            end
        end
    end

    -- (2026-12-12, Anil: "camp them at city zones where there are no beastmen") alone below Lv10: a camp keeps
    -- BEAST_SPACE yalms from every beastman (Yagudo, Goblin, Quadav, Orc ...) and from its spawn point, dead or alive.
    -- They were most of the solo deaths, even 1-3 levels below the bot. No such spot: the least bad one, as before.
    -- (2026-12-12, Anil: "gobs etc hitting parties, isn't that a problem of camp too?") a party: every aggressive
    -- monster 2+ levels over its weakest member (goblins, night undead ...), spawned or not (its spawn point counts, so
    -- a camp made by day is not in the middle of the undead at night), is kept BEAST_SPACE yalms off as well.
    local beasts = {}
    local soloBeasts = not partyLvl and lvl < 10
    -- (2026-12-13, Buburimu: Lv14-16 parties camped 12-17 yalms from Goblin spawns Lv17-20, Anil chose goblin-clear
    -- camps) "its weakest member" for real: lvl is the leader's level, so a Lv16 leader let Lv17 goblins sit by a Lv14
    -- member's camp. The probe is the party's weakest standing member.
    local weakLvl = lvl
    if partyLvl and type(probe) ~= 'number' and probe ~= nil then
        local okW, wl = pcall(function()
            return probe:getMainLvl()
        end)
        if okW and type(wl) == 'number' and wl < weakLvl then
            weakLvl = wl
        end
    end

    if soloBeasts or partyLvl then
        for _, m in ipairs(mobs) do
            local avoid = false
            if soloBeasts then
                avoid = H.isBeast(m)
            elseif senses then
                local okA, a = pcall(function()
                    return isEnemy(m) and not m:isNM() and m:getMainLvl() >= weakLvl + 2 and senses.info(m).aggressive == true
                end)
                avoid = okA and a == true
            end

            -- (2026-12-12, Anil: "for camps and night mobs, we need to somehow take night spawns into consideration") a
            -- party: an aggressive monster that comes out only at night or in the evening (Tahrongi's Ghosts ...) at the
            -- weakest member's level or over, kept NIGHT_SPACE yalms off its spawn point by day as well (a camp lasts)
            local r = nil
            if not avoid and partyLvl and senses and H.isNightSpawner(m) then
                local okN, n = pcall(function()
                    return isEnemy(m) and not m:isNM() and m:getMainLvl() >= weakLvl and senses.info(m).aggressive == true
                end)
                if okN and n == true then
                    avoid, r = true, H.NIGHT_SPACE or 60
                end
            end

            if avoid then
                local okP, sp = pcall(function()
                    return m:getSpawnPos()
                end)
                beasts[#beasts + 1] = { p = m:isAlive() and m:getPos() or nil, sp = okP and type(sp) == 'table' and sp.x ~= nil and sp or nil,
                    r2 = r and r * r or nil }
            end
        end
    end

    local function nearBeast(camp)
        local r2 = (H.BEAST_SPACE or 70) ^ 2
        for _, b in ipairs(beasts) do
            local br2 = b.r2 or r2
            if (b.p and d2(b.p, camp) <= br2) or (b.sp and d2(b.sp, camp) <= br2) then
                return true
            end
        end

        return false
    end

    local function nearStrong(camp)
        for _, s in ipairs(strong) do
            if d2(s.p, camp) <= s.r2 or (s.sp and d2(s.sp, camp) <= s.r2) then
                return true
            end
        end

        return false
    end

    local best, bestScore
    -- (2026-12-05: 24 tries, was 12 - with half the monsters by another party's camp, all 12 picks fell there about once
    -- in 4000 camp choices, and the party camped beside it; a spaced spot found returns at once, so this costs nothing then)
    for _ = 1, 24 do
        if #candidates == 0 then
            return nil
        end

        local mp = pick(candidates):getPos()
        for _ = 1, 6 do
            local a = math.random() * 2 * math.pi
            local r = 12 + math.random() * 10
            local camp = { x = mp.x + r * math.cos(a), y = mp.y, z = mp.z + r * math.sin(a) }
            if zone:isNavigablePoint(camp) and not nearStrong(camp) then
                camp = grounded(zone, camp) -- (2026-12-05: at the ground's own height, not the monster's)
                local gap = room(camp)
                local risk = senses and #senses.campRisk(camp, mobs, probe or lvl) or 0
                local beast = #beasts > 0 and nearBeast(camp)
                if risk == 0 and gap >= space and not beast then
                    return camp
                end

                -- (no beastmen first (alone below Lv10), spaced, then the fewest aggressive ones near, then the most room)
                local score = (beast and 2000 or 0) + (gap >= space and 0 or 1000) + risk * 100 - math.min(gap, space)
                if not best or score < bestScore then
                    best, bestScore = camp, score
                end
            end
        end
    end

    -- (2026-12-12) a party takes no camp in sight of those (beasts above): the next zone of its band instead
    -- (H.partyCamp); only when no zone has one does it take the least bad spot (H.campLoose)
    if partyLvl and best and bestScore >= 2000 and not H.campLoose then
        return nil
    end

    return best
end

H.findCamp = findCamp

-- goes out hunting now (alone); returns true when it is on its way (it zones)
function H.start(bot, st, minutes)
    -- (2026-12-14, Anil: bots camp NMs now and then, for a reason: gear or gil) bots_nm.lua decides; nil = a plain hunt
    if H.NM and not minutes then
        local okN, r = pcall(H.NM.tryStart, bot, st)
        if not okN then
            print('[bots] nm camp error: ' .. tostring(r))
        elseif r ~= nil then
            return r
        end
    end

    local lvl = bot:getMainLvl()
    local zoneId = areaFor(lvl, nationOf(bot))
    local extras = xi.bots and xi.bots.extras or nil
    -- (2026-11-21) an area it died in lately is passed over when its level has another one (bots_memory.lua)
    if extras and extras.chooseArea then
        local okArea, z = pcall(extras.chooseArea, bot, zoneId, function()
            return areaFor(lvl, nationOf(bot))
        end)
        if okArea and type(z) == 'number' then
            zoneId = z
        end
    end

    local camp = findCamp(zoneId, lvl)
    -- ... and not a camp next to where it died within the hour
    if camp and extras and extras.campOk then
        for _ = 1, 3 do
            local okCamp, fine = pcall(extras.campOk, bot, zoneId, camp)
            if not okCamp or fine ~= false then
                break
            end

            camp = findCamp(zoneId, lvl) or camp
        end
    end

    if not camp then
        return false
    end

    prepare(bot)
    BotHeal(bot:getID(), false)
    st.life = nil
    st.hunt = { zone = zoneId, camp = camp, phase = 'find', untilT = now() + (minutes or rnd(HUNT_MINUTES[1], HUNT_MINUTES[2])) * 60, scanAt = 0, lastHP = 0 }
    if bot:getZoneID() == zoneId then
        H.moveTo(bot:getID(), camp.x, camp.y, camp.z)
        return false
    end

    -- (2026-11-21) it runs to the town gate first and leaves from there (bots_gates.lua). The walk takes a
    -- while: if someone stands at that camp by then, it takes another one.
    if extras and extras.leave then
        local h = st.hunt
        local function go(b)
            local zone = GetZone(zoneId)
            for _, p in ipairs(zone and realPlayersIn(zone) or {}) do
                if d2(p:getPos(), h.camp) <= (CAMP_SPACE + 20) ^ 2 then
                    h.camp = findCamp(zoneId, lvl) or h.camp
                    break
                end
            end

            local g = grounded(GetZone(zoneId), h.camp)
            b:setPos(g.x, g.y, g.z, 0, zoneId)
        end

        local okLeave, walking = pcall(extras.leave, bot, st, zoneId, go)
        if okLeave and walking == true then
            return false -- (not zoning yet: bots.lua walks it to the gate, st.trip; st.hunt marks it as busy)
        end

        st.trip = nil -- (no gate walk: it leaves at once, as before)
    end

    local g = grounded(GetZone(zoneId), camp)
    bot:setPos(g.x, g.y, g.z, 0, zoneId)
    return true
end

-- how keen it is to go hunting (lower levels more: new characters want exp)
function H.wantsToHunt(bot)
    if H.warmingUp() then
        return false -- (the server just came up: town things first)
    end

    local lvl = bot:getMainLvl()
    local chance = lvl < 10 and 0.6 or (lvl < 30 and 0.45 or 0.3)
    return math.random() < chance
end

-- (2026-12-04) the bot wants exp: does it look for a party? true: it is seeking (H.tick invites it into a party
-- that forms). Either way it goes on with its day (bots.lua sends it hunting alone meanwhile): nobody waits in town.
-- After SEEK_GIVE_UP of looking it stops, until the next time it wants exp.
-- (2026-12-05: "If a bot goes to level, they have to have all of their gear equipped, especially a weapon ... If
-- they have no money, they start can craft or train on easy monsters for drops and sells the drops in auction house
-- until they acquire the gear they need") no weapon (a Monk has its fists): it buys one now if it has the gil; else it
-- does not look for a party, and goes on with its day (it hunts alone at its level, crafts, sells on the auction
-- house) until it buys one in town (bots_gear.lua check: a weapon first)
local function weaponOn(bot)
    local ok, yes = pcall(function()
        return bot:getMainJob() == 2 or bot:getEquipID(0) ~= 0
    end)
    return not ok or yes == true -- (cannot tell: as before)
end

local function armed(bot, st)
    local okG, gearMod = pcall(require, 'modules/custom/lua/bots_gear')
    local ok, has
    if okG and type(gearMod) == 'table' and gearMod.weaponFirst then
        ok, has = pcall(gearMod.weaponFirst, bot)
    else
        ok, has = true, weaponOn(bot) -- (no gear module: nothing to buy one with)
    end

    if ok and has == false then
        if not st.noWeaponSaid or now() - st.noWeaponSaid > 1800 then
            st.noWeaponSaid = now()
            local okN, name, gil = pcall(function()
                return bot:getName(), bot:getGil()
            end)
            if okN then
                print(string.format('[bots] %s has no weapon and not the gil for one: no party until it buys one (%d gil)', name, gil))
            end
        end

        return false
    end

    return true
end

H.armed = armed

function H.lookForParty(bot, st)
    local t = now()
    if H.warmingUp() then
        return false
    end
    if not st.seek and not armed(bot, st) then
        return false
    end
    if st.seek then
        if t - st.seek.since < SEEK_GIVE_UP then
            return true
        end

        st.seek = nil
        print(string.format('[bots] %s found no party in %d min: it stops looking for now', bot:getName(), math.floor(SEEK_GIVE_UP / 60)))
        return false
    end

    local lvl, want = bot:getMainLvl(), 0
    for _, w in ipairs(PARTY_WANT) do
        if lvl >= w[1] then
            want = w[2]
            break
        end
    end

    want = want * (SOLO_JOBS[jobOf(bot)] or 1)
    if want <= 0 or math.random() >= want then
        return false
    end

    st.seek = { since = t }
    print(string.format('[bots] %s (Lv%d %s) looks for a party', bot:getName(), lvl, jobOf(bot)))
    return true
end

-- the fewest bots a party of this level sets out with; waited: seconds its first one has been seeking
-- (2026-12-05: "parties level 10 and 11 can be 4 bots members, up to 6 if they want. There's no hard 6 members
-- for level 10 and 11") under Lv12 a party sets out with 4 at once (3 after FILL_WAIT), and wants 4 to 6 (partySize)
local function partyNeed(lvl, waited)
    if lvl < PARTY_MIN_LVL + 2 then
        return (waited or 0) >= FILL_WAIT and 3 or 4
    end

    return (waited or 0) >= FILL_WAIT and 3 or PARTY_FULL
end

-- the size a party wants to be: 6, or 4 to 6 under Lv12 (H.partyNeed)
function H.partySize(lvl)
    return lvl < PARTY_MIN_LVL + 2 and rnd(4, PARTY_FULL) or PARTY_FULL
end

H.partyNeed = partyNeed

function H.active(st)
    return st.hunt ~= nil
end

-- (2026-12-03) back from its market errand (bots.lua calls this once the market is done): back to its hunt
function H.resume(bot, st)
    local e = st.errand
    st.errand = nil
    if not e or bot:isDead() then
        return nil
    end

    local t = now()
    if e.role == 'solo' then
        if e.remaining < 60 then
            return nil -- (its time was up anyway: it stays in town)
        end

        local h = e.h
        h.untilT, h.phase, h.scanAt, h.lastHP, h.errandDone = t + e.remaining, 'find', t + 5, 0, true
        st.hunt = h
        print(string.format('[bots] %s goes back to its hunt (%d min left)', bot:getName(), math.floor(e.remaining / 60)))
        if bot:getZoneID() ~= h.zone then
            local g = grounded(GetZone(h.zone), h.camp)
            bot:setPos(g.x, g.y, g.z, 0, h.zone)
            return 'zoning'
        end

        H.moveTo(bot:getID(), h.camp.x, h.camp.y, h.camp.z)
        return nil
    end

    -- it was in a party: back only if that party still hunts, has room, and has time left
    local leader = GetPlayerByID(e.leaderId)
    local ls = state[e.leaderId]
    local lh = ls and ls.hunt or nil
    if not (leader and lh and lh.leaderOf and lh.untilT - t >= 60 and leader:getPartySize() < 6 and not leader:isDead()) then
        print(string.format('[bots] %s stays in town: its party has finished', bot:getName()))
        return nil
    end

    st.hunt = { zone = lh.zone, camp = lh.camp, phase = 'member', untilT = lh.untilT, errandDone = true, rejoin = e.leaderId, waitUntil = t + 90 }
    print(string.format('[bots] %s goes back to its party (%d min left on the party\'s timer)', bot:getName(), math.floor((lh.untilT - t) / 60)))
    if bot:getZoneID() ~= lh.zone then
        local g = grounded(GetZone(lh.zone), { x = lh.camp.x + 1, y = lh.camp.y, z = lh.camp.z + 1 })
        bot:setPos(g.x, g.y, g.z, 0, lh.zone)
        return 'zoning'
    end

    H.moveTo(bot:getID(), lh.camp.x + 1, lh.camp.y, lh.camp.z + 1)
    return nil
end

local function stopHunt(bot, st, goHome)
    local h = st.hunt
    st.hunt = nil
    if h and h.nm and H.NM then
        pcall(H.NM.ended, bot, h) -- (2026-12-14: an NM camp is over, bots_nm.lua)
    end
    if h and h.target then
        claimed[h.target] = nil
    end

    if bot:isEngaged() then
        BotAttackOff(bot:getID())
    end

    BotStop(bot:getID())
    if h and h.leaderOf then
        BotLeaveParty(bot:getID())
    end

    if goHome then
        return 'home'
    end
end

-----------------------------------
-- one second of hunting (alone or in a bot party)
-----------------------------------
local function partyBots(bot)
    local list = {}
    for _, m in pairs(bot:getParty() or {}) do
        if m:getObjType() == xi.objType.PC then
            list[#list + 1] = m
        end
    end

    return list
end

-- (2026-12-04) someone alive in this bot's party, in its area, who knows a Raise (Raise, Raise II, Raise III; the MP
-- comes back with a rest)
local RAISE_IDS = { 12, 13, 140 }
local function partyCanRaise(bot)
    for _, m in ipairs(partyBots(bot)) do
        if m:getID() ~= bot:getID() and m:isAlive() and m:getZoneID() == bot:getZoneID() then
            for _, sid in ipairs(RAISE_IDS) do
                if m:hasSpell(sid) then
                    return true
                end
            end
        end
    end

    return false
end
H.partyCanRaise = partyCanRaise

-- (2026-12-04) Raise: the best one it knows and has the MP for (nil: none)
local RAISES = { 'raise_iii', 'raise_ii', 'raise' }
local function raiseSpell(bot)
    for _, name in ipairs(RAISES) do
        local sid = bestSpell(bot, { name })
        local okC, cost = pcall(function()
            return GetSpell(sid):getMPCost()
        end)
        if sid and okC and cost and cost <= bot:getMP() then
            return sid
        end
    end

    return nil
end
H.raiseSpell = raiseSpell

-- (2026-12-04: "when the bot dies, and a whitemage is present, the whitemage will raise the bot") a healer with
-- nobody to cure raises a fallen party member in its area: it walks up to the body and casts. Between fights only
-- (healTurn runs when nothing is being fought), once every RAISE_AGAIN per member while the Raise is not taken.
-- (2026-12-05: "Only in their camp the whitemage will try to raise if they have it") the party's camp (its
-- leader's), and whether a spot is in it
local RAISE_CAMP = 25 -- yalms around the camp
local function partyCamp(bot, h)
    local lead = bot:getPartySize() > 1 and bot:getPartyLeader() or nil
    local lst = lead and state and state[lead:getID()]
    return (lst and lst.hunt and lst.hunt.camp) or (h and h.camp) or nil
end

local function inCamp(bot, h, p)
    local camp = partyCamp(bot, h)
    return camp == nil or d2(p, camp) <= RAISE_CAMP * RAISE_CAMP
end

-- (2026-12-05, 16:52: a party "stuck at that spot": a Giant Bat Lv21 (night) at the camp of a party whose
-- weakest is Lv10 killed its members 7 times in 7 minutes; each came back from its Home Point to the same camp and fell
-- again) deaths are counted per camp: DEATH_LOOP of them within DEATH_WINDOW s and the camp is given up for one at least
-- DEATH_AWAY yalms off (the members on their way back from their Home Point go to the new one)
local DEATH_LOOP, DEATH_WINDOW, DEATH_AWAY = 4, 300, 150
local campDeaths = {}
local function campKey(zoneId, camp)
    return camp and string.format('%d:%d:%d', zoneId, math.floor(camp.x + 0.5), math.floor(camp.z + 0.5)) or nil
end

local function deathAtCamp(bot, h, t)
    local key = campKey(bot:getZoneID(), partyCamp(bot, h))
    if key then
        campDeaths[key] = campDeaths[key] or {}
        table.insert(campDeaths[key], t)
    end
end

local function deathsAtCamp(zoneId, camp, t)
    local list, n = campDeaths[campKey(zoneId, camp) or ''] or {}, 0
    for _, at in ipairs(list) do
        if t - at <= DEATH_WINDOW then
            n = n + 1
        end
    end

    return n
end

local function raiseTurn(bot, h, sitting)
    local fallen
    for _, m in ipairs(partyBots(bot)) do
        if m:getID() ~= bot:getID() and m:isDead() and m:getZoneID() == bot:getZoneID()
                and now() >= ((h.raiseAt or {})[m:getID()] or 0) and inCamp(bot, h, m:getPos()) then
            local okR, offered = pcall(function() return m:hasRaiseTractorMenu() end)
            if not (okR and offered) then
                fallen = m
                break
            end
        end
    end

    local spell = fallen and raiseSpell(bot)
    if not spell then
        return false
    end

    local id = bot:getID()
    if d2(fallen:getPos(), bot:getPos()) > 15 * 15 then
        if sitting then
            BotHeal(id, false)
        end

        if not BotIsMoving(id) then
            local fp = fallen:getPos()
            H.moveTo(id, fp.x, fp.y, fp.z)
        end

        return true
    end

    if sitting then
        BotHeal(id, false)
        h.healBusy = now() + 2
        return true
    end

    if BotIsMoving(id) then
        BotStop(id)
    end

    h.raiseAt = h.raiseAt or {}
    h.raiseAt[fallen:getID()] = now() + RAISE_AGAIN
    BotCast(id, spell, fallen)
    h.castWait = now() + 6
    h.healBusy = now() + 2
    h.castSent = true
    print(string.format('[bots] %s raises %s', bot:getName(), fallen:getName()))
    return true
end
H.raiseTurn = raiseTurn

-- (2026-12-05: "Also add that whitemage casts poisona if the bot is poisoned") nobody to cure: a poisoned member
-- in reach gets Poisona (a poisoned bot cannot rest: each tick wakes it)
local function poisonaTurn(bot, h, sitting)
    if not (xi.effect and xi.effect.POISON) then
        return false
    end

    local spell = bestSpell(bot, { 'poisona' })
    local okC, cost = pcall(function()
        return GetSpell(spell):getMPCost()
    end)
    if not spell or not okC or not cost or cost > bot:getMP() then
        return false
    end

    for _, m in ipairs(partyBots(bot)) do
        if m:isAlive() and m:getZoneID() == bot:getZoneID() and d2(m:getPos(), bot:getPos()) <= 20 * 20 and
            m:hasStatusEffect(xi.effect.POISON) then
            if sitting then
                BotHeal(bot:getID(), false) -- (up first: cast on the next turn)
                h.healBusy = now() + 2
                return true
            end

            BotCast(bot:getID(), spell, m)
            h.castWait = now() + 4
            h.healBusy = now() + 2
            h.castSent = true
            print(string.format('[bots] %s casts Poisona on %s', bot:getName(), m:getName()))
            return true
        end
    end

    return false
end

H.poisonaTurn = poisonaTurn

local function healTurn(bot, h)
    -- a bot that is casting (or has just started a cure) is busy: returning false here let the rest step sit it down,
    -- which interrupted the cure, so a hurt healer stood up, cast, sat, cast... forever (wildthing, 2026-11-16)
    local casting = xi.bots.isCasting and xi.bots.isCasting(bot)
    if casting then
        h.castSeen = true
    end

    if now() < (h.healBusy or 0) or casting then
        return true
    end

    -- (2026-11-23, K-Andy, Hasuko: a world party's healer in West Sarutabaruta stood up, sat down, stood up... forever)
    -- a cure that never started (refused: still sitting when it was sent, out of sight...) used to be tried again
    -- every 4 seconds, with the rest step sitting the bot down in between. Two in a row that never showed up as a
    -- cast: no cures for 30 seconds, so the party rests and the bot gets its MP and footing back.
    if h.castSent and not h.castSeen then
        h.castMissed = (h.castMissed or 0) + 1
        if h.castMissed >= 2 then
            h.castMissed = 0
            h.castWait = now() + 30
        end
    elseif h.castSent then
        h.castMissed = 0
    end
    h.castSent, h.castSeen = nil, nil

    local job = jobOf(bot)
    if not HEALERS[job] or now() < (h.castWait or 0) then
        return false
    end

    -- sitting (the party rests): only a real emergency gets it up; resting brings the rest back
    local sitting = bot:getAnimation() == 33
    -- (unified gambits) a bot the gambit engine runs cures and casts -na through its rules (also between fights, "Also
    -- out of combat"): here it only raises a fallen member at the camp, the party's job
    if bot:getGambitsEnabled() then
        return raiseTurn(bot, h, sitting)
    end

    local worst, worstHP = nil, sitting and 30 or CURE_BELOW
    for _, m in ipairs(partyBots(bot)) do
        if m:isAlive() and m:getZoneID() == bot:getZoneID() and m:getHPP() < worstHP and d2(m:getPos(), bot:getPos()) <= 20 * 20 then
            worst, worstHP = m, m:getHPP()
        end
    end

    if not worst then
        -- (nobody to cure: a poisoned member? a fallen member to raise?)
        return poisonaTurn(bot, h, sitting) or raiseTurn(bot, h, sitting)
    end

    -- the best cure it has the MP for: with too little MP for its best one it stood up, the cast was refused, it sat
    -- down, stood up again ... (the party "resting and standing, up and down" in the Dunes, 2026-11-17)
    local spell
    for _, name in ipairs(CURES) do
        local id = bestSpell(bot, { name })
        local okC, cost = pcall(function()
            return GetSpell(id):getMPCost()
        end)
        if id and okC and cost and cost <= bot:getMP() then
            spell = id
            break
        end
    end

    if spell then
        if sitting then
            -- stand up now and cast on the next turn: a spell sent in the same moment as standing up was refused, as
            -- the bot was still resting when it arrived
            BotHeal(bot:getID(), false)
            h.healBusy = now() + 2
            return true
        end

        BotCast(bot:getID(), spell, worst)
        h.castWait = now() + 4
        h.healBusy = now() + 2   -- until the cast shows up as the bot's current action
        h.castSent = true
        return true
    end

    return false
end

-- pets of the pet jobs (bots_pets.lua)
local okPets, pets = pcall(require, 'modules/custom/lua/bots_pets')
if not okPets or type(pets) ~= 'table' then
    print('[bots] pets are off: bots_pets.lua could not be loaded: ' .. tostring(pets))
    pets = nil
end

local partyPlay -- bots_party.lua (the squad mates' job profiles), when a bot hunts in a party

function H.setParty(p)
    partyPlay = p
end

local BACK_LINE = 14 -- yalms: where a mage that does not melee stands in a party (inside casting range)

-----------------------------------
-- (2026-12-05, stage 4) teamwork: skillchains, magic bursts, 2-hours (bots_chain.lua)
-----------------------------------
-- the party's shared hunt state (its leader's), or its own when alone
local function partyHunt(bot, h)
    if bot:getPartySize() <= 1 then
        return h
    end

    local lead = bot:getPartyLeader()
    local lst = lead and state and state[lead:getID()]
    return (lst and lst.hunt) or h
end

local function staysBack(m)
    if not partyPlay or not partyPlay.stayBack then
        return false
    end

    local ok, back = pcall(partyPlay.stayBack, m)
    return ok and back == true
end

-- the weapon skill to use now (nil: none, or it holds its TP for a skillchain)
local function teamWeaponSkill(bot, h, target)
    local t = now()
    if bot:getTP() < 1000 or t < (h.wsWait or 0) then
        return nil
    end

    local list = weaponSkills(bot)
    local fallback = list[#list]
    if not fallback or not chain then
        return fallback
    end

    local lh = partyHunt(bot, h)
    local partners, any = {}, false
    for _, m in ipairs(partyBots(bot)) do
        if m:getID() ~= bot:getID() and state[m:getID()] and m:isAlive() and m:getZoneID() == bot:getZoneID() and not staysBack(m) then
            local mws = chain.wsOptions(weaponSkills(m))
            if #mws > 0 then
                any = true
                if m:getTP() >= 1000 then
                    partners[#partners + 1] = { bot = m, ws = mws }
                end
            end
        end
    end

    local ok, ws, how, formed = pcall(chain.decide, bot, target, h, lh, chain.wsOptions(list), fallback, partners, any, lh.bad == true, t)
    if not ok then
        print('[bots] skillchain choice failed: ' .. tostring(ws))
        return fallback
    end

    if ws then
        chain.used(bot, lh, t)
        if how == 'close' then
            print(string.format('[bots] %s closes a skillchain on %s: %s', bot:getName(), target:getName(), chain.name(formed)))
        end
    end

    return ws
end

-- a Black Mage / Red Mage: the nuke of a skillchain's element right after it forms
local function burstTurn(bot, h, target)
    if not chain or not NUKERS[jobOf(bot)] or bot:getMPP() < 10 or (xi.bots.isCasting and xi.bots.isCasting(bot)) then
        return false
    end

    local elements, key = chain.burst(target, h)
    if not elements then
        return false
    end

    h.mbKey = key
    local spell = bestSpell(bot, chain.nukesFor(elements))
    if not spell then
        return false
    end

    BotCast(bot:getID(), spell, target)
    h.castWait = now() + rnd(4, 8)
    print(string.format('[bots] %s magic bursts on %s (%s)', bot:getName(), target:getName(), table.concat(elements, '/')))
    return true
end

-- the party's tank: a Paladin or Ninja first, then a Warrior (TANK_JOBS), the highest level of them; nil: none here
local function partyTank(bot)
    local best, rank, lvl
    for _, m in ipairs(partyBots(bot)) do
        local r = TANK_JOBS[jobOf(m)]
        if r and m:isAlive() and m:getZoneID() == bot:getZoneID() and
            (not best or r < rank or (r == rank and m:getMainLvl() > lvl)) then
            best, rank, lvl = m, r, m:getMainLvl()
        end
    end

    return best
end

local walkSafe -- (forward: defined with the pull walks below)

-- the camp given up after DEATH_LOOP deaths (party: nil = one of its members fell: count it)
local function deathLoopTurn(bot, h, party, t)
    if party == nil then
        deathAtCamp(bot, h, t)
        return false
    end

    -- (2026-12-05) a camp where the party keeps falling (DEATH_LOOP deaths in DEATH_WINDOW s): one well away from it
    if h.phase ~= 'fight' and #party > 1 and h.camp and bot:getZoneID() == h.zone and deathsAtCamp(h.zone, h.camp, t) >= DEATH_LOOP then
        local old, n = h.camp, deathsAtCamp(h.zone, h.camp, t)
        local probe = senses and senses.probe(party)
        local lvl = math.min(bot:getMainLvl(), h.huntLvl or 99)
        local camp
        for _ = 1, 8 do
            local c = findCamp(h.zone, lvl, #party >= 3 and #party, probe)
            if c and d2(c, old) >= DEATH_AWAY * DEATH_AWAY then
                camp = c
                break
            end
        end

        campDeaths[campKey(h.zone, old)] = nil
        if camp then
            print(string.format("[bots] %s's party lost %d members at its camp in %d minutes: a camp elsewhere", bot:getName(), n,
                math.floor(DEATH_WINDOW / 60)))
            h.camp, h.phase, h.safeWalk, h.safeWalkAt, h.campMovedAt = camp, 'find', nil, 0, t
            BotHeal(bot:getID(), false)
            walkSafe(bot, h, camp)
            return true
        end
    end

    return false
end

-- the camp watch: true when the camp moved (it walks there now)
local DANGER_EVERY = 4    -- seconds between two looks
-- levels over the party's weakest member: far too strong, by party size (solo / 2 members: 5).
-- (2026-12-05, 20:36: a party of 6 stepped away from a Goblin Bounty Hunter Lv17, its weakest Lv12, and pulled a
-- Lv18 one 6 s later: a party of 6 pulls up to 6 over (LEVEL_CAP); far too strong is one more than it would pull)
local DANGER_LEVELS = { [6] = 7, [5] = 6, [4] = 5, [3] = 5 }
local DANGER_MARGIN = 12  -- yalms beyond the monster's notice range: it is coming close
-- (2026-12-05, a party: 8 moves in 3 minutes, never at a camp) after a move the camp stays CAMP_MOVE_WAIT s, and
-- it is watched only once the party is there (a camp it is walking to is not one it is in danger at)
local CAMP_MOVE_WAIT = 90

-- (2026-12-05: "when you saw a high level monster, you tried to stay away from it in your camp or you moved
-- camp just a bit so you wouldn't aggro the monster") the first answer to a monster far too strong roaming close is a
-- step aside: a spot STEP_DIST yalms from the camp, away from it (straight away, else a little to either side), on
-- the walking map, that the camp can walk to, where that monster and any other far too strong one would not notice
-- the party. Nil when there is none: then a camp elsewhere (findCamp), as before.
-- (no new main-chunk locals here: that chunk is at Lua's 200-local limit, so it lives in H)
H.STEP_WAIT = 20 -- seconds after a step before the camp is watched again (a whole move: CAMP_MOVE_WAIT)
function H.stepAside(bot, h, threat, probe, plvl, over)
    local STEP_DIST = { 15, 20, 25, 30 }
    local STEP_TURN = { 0, 35, -35, 70, -70 } -- degrees off "straight away"
    local zone = bot:getZone()
    local camp, tp = h.camp, threat:getPos()
    local dx, dz = camp.x - tp.x, camp.z - tp.z
    local len = math.sqrt(dx * dx + dz * dz)
    if len < 0.5 then
        dx, dz, len = 1, 0, 1
    end

    local base = math.atan2(dz / len, dx / len)
    -- (2026-12-05, the performance check: with no quiet spot, 20 spots x every monster of the zone took 7 ms) only the
    -- monsters that could notice a spot: within the farthest step (30) + a wide notice range (30) + DANGER_MARGIN
    local mobs = {}
    local reach = 30 + 30 + DANGER_MARGIN
    for _, m in ipairs(mobsOf(zone)) do
        if d2(m:getPos(), camp) <= reach * reach then
            mobs[#mobs + 1] = m
        end
    end

    local now = d2(camp, tp)
    for _, dist in ipairs(STEP_DIST) do
        for _, turn in ipairs(STEP_TURN) do
            local a = base + math.rad(turn)
            local q = groundPoint(zone, { x = camp.x + math.cos(a) * dist, y = camp.y, z = camp.z + math.sin(a) * dist })
            if q and d2(q, tp) > now + 100 then
                local okW, near = pcall(senses.watchers, q, mobs, probe, nil, DANGER_MARGIN)
                local quiet = okW
                for _, m in ipairs(okW and near or {}) do
                    if m:getMainLvl() >= plvl + (over or 5) then
                        quiet = false
                        break
                    end
                end

                if quiet then
                    local okR, reach = pcall(function()
                        return zone:canReach(camp, q)
                    end)
                    if not okR or reach ~= false then
                        return { x = q.x, y = q.y, z = q.z }, dist
                    end
                end
            end
        end
    end

    return nil
end

local function campDanger(bot, h, party, t)
    if not senses or not h.camp or bot:getZoneID() ~= h.zone or t < (h.dangerAt or 0) or t < (h.campMovedAt or 0) + CAMP_MOVE_WAIT then
        return false
    end

    if d2(bot:getPos(), h.camp) > 20 * 20 then
        return false
    end

    h.dangerAt = t + DANGER_EVERY
    local probe = senses.probe(party) or bot
    local plvl = probe:getMainLvl()
    local zone = bot:getZone()
    local ok, near = pcall(senses.watchers, h.camp, mobsOf(zone), probe, nil, DANGER_MARGIN)
    if not ok then
        return false
    end

    local threat
    for _, m in ipairs(near or {}) do
        if m:getMainLvl() >= plvl + (DANGER_LEVELS[#party] or 5) and (not threat or m:getMainLvl() > threat:getMainLvl()) then
            threat = m
        end
    end

    -- (2026-12-12, night spawns) a party: a monster out only at night, at its weakest member's level or over, coming
    -- within notice of the camp is a threat too (Tahrongi 20:57: a Lv11-13 party wiped by a Lv15 Ghost)
    local over = DANGER_LEVELS[#party] or 5
    if not threat and #party > 1 then
        for _, m in ipairs(near or {}) do
            if m:getMainLvl() >= plvl and H.isNightSpawner(m) and not m:isEngaged() and
                (not threat or m:getMainLvl() > threat:getMainLvl()) then
                threat = m
            end
        end

        if threat then
            over = math.max(0, threat:getMainLvl() - plvl)
        end
    end

    if not threat then
        return false
    end

    local step, dist = H.stepAside(bot, h, threat, probe, plvl, over)
    if step then
        print(string.format("[bots] %s%s steps its camp %d yalms away from %s Lv%d (the party's weakest is Lv%d)", bot:getName(),
            #party > 1 and "'s party" or '', dist, threat:getName(), threat:getMainLvl(), plvl))
        h.camp, h.phase, h.safeWalk, h.safeWalkAt = step, 'find', nil, 0
        h.campMovedAt, h.directTo = t - CAMP_MOVE_WAIT + H.STEP_WAIT, step
        BotHeal(bot:getID(), false)
        H.moveTo(bot:getID(), step.x, step.y, step.z)
        return true
    end

    if H.leaveCave(bot, state[bot:getID()], h, party, string.format('steps away from %s Lv%d', threat:getName(), threat:getMainLvl())) then
        return true
    end

    local lvl = math.min(bot:getMainLvl(), h.huntLvl or 99)
    local camp = findCamp(bot:getZoneID(), lvl, #party >= 3 and #party or nil, probe, nil, bot:getPos())
    if not camp or d2(camp, threat:getPos()) <= d2(h.camp, threat:getPos()) then
        return false -- (nowhere better: it stays, and fights what comes)
    end

    print(string.format("[bots] %s%s moves camp: %s Lv%d roams too close (the party's weakest is Lv%d)", bot:getName(),
        #party > 1 and "'s party" or '', threat:getName(), threat:getMainLvl(), plvl))
    h.camp, h.phase, h.safeWalk, h.safeWalkAt, h.campMovedAt = camp, 'find', nil, 0, t
    BotHeal(bot:getID(), false)
    walkSafe(bot, h, camp)
    return true
end

-- (2026-12-05: "a monster 5+ levels over its weakest member roaming near its camp AND that the monster is an aggro
-- monster or can chain with the current fighting monster, it steps aside first") in a fight, a far too strong monster
-- of the fought one's link group roaming within its link range: the party steps its camp away from it (H.stepAside),
-- and the member the monster is on walks it there (dragTo), out of that one's link range. Twice a fight at most.
function H.chainWatch(bot, h, party, target, t)
    if not senses or not target or t < (h.chainAt or 0) then
        return false
    end

    h.chainAt = t + DANGER_EVERY
    h.chainDrags = h.chainDrags or {}
    local tid = target:getID()
    if (h.chainDrags[tid] or 0) >= 2 then
        return false
    end

    local probe = senses.probe(party) or bot
    local plvl = probe:getMainLvl()
    local mobs = mobsOf(bot:getZone())
    local function strong(list)
        local best
        for _, m in ipairs(list or {}) do
            if m:getMainLvl() >= plvl + (DANGER_LEVELS[#party] or 5) and (not best or m:getMainLvl() > best:getMainLvl()) then
                best = m
            end
        end
        return best
    end

    local ok, near = pcall(senses.linkers, target, mobs, target:getPos())
    local threat = ok and strong(near)
    if not threat then
        return false
    end

    local okH, holder = pcall(function() return target:getTarget() end)
    local hs = okH and holder and state and state[holder:getID()] and state[holder:getID()].hunt
    if not hs then
        return false
    end

    local step = h.camp and H.stepAside(bot, h, threat, probe, plvl, DANGER_LEVELS[#party] or 5)
    local okS, still = pcall(senses.linkers, target, mobs, step or h.camp)
    if not step or not okS or strong(still) then
        return false -- (nowhere out of its reach close by: the fight goes on where it is)
    end

    h.chainDrags[tid] = (h.chainDrags[tid] or 0) + 1
    h.camp = step
    hs.dragTo, hs.dragUntil = step, t + 25
    print(string.format("[bots] %s%s drags %s away from %s Lv%d (it would link; the party's weakest is Lv%d)", bot:getName(),
        #party > 1 and "'s party" or '', target:getName(), threat:getName(), threat:getMainLvl(), plvl))
    return true
end

-- (2026-12-05, 20:37: a bot "still alone doing nothing standing at the same spot") a member far from its party
-- (back from its Home Point while the party moved camp twice; it only followed the leader 4 yalms, and rested
-- wherever it stood whenever the leader rested): it walks to the leader's camp. No nearer by 5 yalms in CATCH_STUCK
-- seconds (no way on the walking map): it is put at the camp, as a boxed-in party is.
function H.memberCatchUp(bot, h, leader, lh, t)
    local CATCH_FAR, CATCH_STUCK = 20, 45 -- (in here: the main chunk is at Lua's 200-local limit)
    local camp = lh and lh.camp
    if not camp or leader:getZoneID() ~= bot:getZoneID() then
        return false
    end

    local id, p = bot:getID(), bot:getPos()
    if d2(p, camp) <= CATCH_FAR * CATCH_FAR or d2(p, leader:getPos()) <= CATCH_FAR * CATCH_FAR then
        h.catchFrom, h.catchBest = nil, nil
        return false
    end

    local d = math.sqrt(d2(p, camp))
    if not h.catchFrom or d < h.catchBest - 5 then
        h.catchFrom, h.catchBest, h.catchNudged = t, d, nil
    elseif not h.catchNudged and t - h.catchFrom >= 8 then
        h.catchNudged = true -- (2026-12-06: once, before it is put at the camp after CATCH_STUCK s)
        H.nudge(bot, 'to its camp')
    end

    local a = (id % 8) * math.pi / 4
    local slot = { x = camp.x + 2.5 * math.cos(a), y = camp.y, z = camp.z + 2.5 * math.sin(a) }
    if t - h.catchFrom >= CATCH_STUCK then
        h.catchFrom, h.catchBest = nil, nil
        print(string.format("[bots] %s cannot get to its party's camp (%d yalms off): it is put back with it", bot:getName(), d))
        local g = grounded(bot:getZone(), slot)
        if xi.navguard then xi.navguard.setPos(bot, g.x, g.y, g.z, 0, bot:getZoneID(), camp) else bot:setPos(g.x, g.y, g.z, 0, bot:getZoneID()) end
        return true
    end

    if not h.catchSaid then
        h.catchSaid = true
        print(string.format("[bots] %s walks to its party's camp (%d yalms off)", bot:getName(), d))
    end

    BotHeal(id, false)
    walkSafe(bot, h, slot)
    return true
end

-- (2026-12-05) a job ability for a tense moment (bots_chain.lua tactic), once a second in a fight
-- (2026-12-05: "Does the bot tank always provoke when possible as soon as the ability is available?" - 16:56-17:12:
-- no: 16 s from "Provoke ready, a monster on someone else" to Provoke at the median, 44 s at 1 in 10, many never. The
-- tank only looked at its own monster (an add chewing on the healer was not its business), and Provoke kept its own
-- 30 s count from each try, also a pull's Provoke or one out of range that the server refused) the tank asks the server
-- whether Provoke is back (recast id 5), and Provokes its own monster when it is on someone else, else any monster on
-- another member within its reach (16 yalms), the one on a healer first; one asleep is left asleep
local PROVOKE_ID, PROVOKE_RECAST_ID, PROVOKE_REACH = 35, 5, 15.5
local function provokeTurn(bot, h, target, lh, t)
    local ok, ready = pcall(function()
        local war = (bot:getMainJob() == 1 and bot:getMainLvl() >= 5) or (bot:getSubJob() == 1 and (bot:getSubLvl() or 0) >= 5)
        return war and not bot:hasRecast(xi.recast.ABILITY, PROVOKE_RECAST_ID)
    end)
    if not ok or not ready then
        return false
    end

    local id, members = bot:getID(), {}
    for _, m in ipairs(partyBots(bot)) do
        members[m:getID()] = m
    end

    local function onOther(mob)
        local okT, tg = pcall(function()
            return mob:getTarget()
        end)
        return okT and tg ~= nil and tg:getID() ~= id and members[tg:getID()] ~= nil and tg or nil
    end

    local pick, pickScore
    local function consider(mob)
        local victim = mob and mob:isAlive() and onOther(mob)
        if not victim or d2(mob:getPos(), bot:getPos()) > PROVOKE_REACH * PROVOKE_REACH then
            return
        end

        if sleeper and lh and target and mob:getID() ~= target:getID() and sleeper.held(lh, mob, t) then
            return -- (asleep, or being put to sleep: left alone)
        end

        local score = (HEALERS[jobOf(victim)] and 0 or 10) + (target and mob:getID() == target:getID() and 0 or 1)
        if not pick or score < pickScore then
            pick, pickScore = mob, score
        end
    end

    consider(target)
    for _, mob in ipairs(mobsOf(bot:getZone())) do
        if isEnemy(mob) and (not target or mob:getID() ~= target:getID()) then
            consider(mob)
        end
    end

    if not pick then
        return false
    end

    BotAbility(id, PROVOKE_ID, pick)
    local victim = onOther(pick)
    print(string.format('[bots] %s uses Provoke on %s: it was on %s', bot:getName(), pick:getName(), victim and victim:getName() or 'another member'))
    return true
end

H.provokeTurn = function(...) return provokeTurn(...) end

local function tacticTurn(bot, h, target)
    if not chain or not chain.tactic or not BotAbility then
        return false
    end

    local t = now()
    if t < (h.tacticLook or 0) then
        return false
    end

    h.tacticLook = t + 1
    local lh = partyHunt(bot, h)
    local low = 0
    for _, m in ipairs(partyBots(bot)) do
        if m:isAlive() and m:getZoneID() == bot:getZoneID() and m:getHPP() < 35 then
            low = low + 1
        end
    end

    local tank = bot:getPartySize() > 1 and partyTank(bot) or nil
    local isTank = tank ~= nil and tank:getID() == bot:getID()
    local onOther = false
    if isTank and target then
        local ok, tg = pcall(function()
            return target:getTarget()
        end)
        onOther = ok and tg ~= nil and tg:getID() ~= bot:getID() and tg:getObjType() == xi.objType.PC
    end

    if isTank and provokeTurn(bot, h, target, lh, t) then
        return true
    end

    -- (Provoke is provokeTurn's now: the tactic table does the rest)
    local ok, id, name = pcall(chain.tactic, bot, h, { low = low, isTank = isTank, onOther = false, bad = lh.bad == true }, t)
    if not ok or not id then
        return false
    end

    -- Divine Seal / Defender / Sentinel / Convert / Elemental Seal on itself; Provoke on the monster
    BotAbility(bot:getID(), id, id == 35 and target or bot)
    print(string.format('[bots] %s uses %s%s', bot:getName(), name, id == 35 and (' on ' .. target:getName() .. ': it was on another member') or ''))
    return true
end

-- its 2-hour, when the fight goes badly
local function twoHourTurn(bot, h)
    if not chain or not BotAbility then
        return false
    end

    local lh = partyHunt(bot, h)
    if lh.bad ~= true then
        return false -- (the usual case: nothing to count)
    end

    local low = 0
    for _, m in ipairs(partyBots(bot)) do
        if m:isAlive() and m:getZoneID() == bot:getZoneID() and m:getHPP() < 40 then
            low = low + 1
        end
    end

    local t = now()
    local ok, ability = pcall(chain.twoHour, bot, h, lh.bad == true, low, t)
    if not ok or not ability then
        return false
    end

    chain.twoHourUsed(h, t)
    BotAbility(bot:getID(), ability, bot)
    print(string.format('[bots] %s uses its 2-hour: the fight goes badly', bot:getName()))
    return true
end

-- (2026-12-05: a party died to a Hill Lizard in Valkurm: "The lizard started attacking the white mage. The
-- white mage keeps moving more and more ... the party follows the lizard, and now 4 lizards and 2 sand bats are killing
-- them all") a mage at the back followed the monster at BACK_LINE: with a real player in the zone the server holds such a
-- follower exactly that far from the monster (bots.cpp reserveCombatPosition), so a monster that turned on it pushed it
-- back and back, through the other monsters, and the melee ran after. Now, as players did and as the bots in your party
-- and the squad mates do (bots.lua casterTurn): a monster on it, or within its casting reach: it stands where it is and
-- casts; farther: it walks in once, to BACK_LINE on its own line, and stops.
local CAST_REACH = 19 -- yalms: a little inside the game's 20.4 for spells
local LEASH      = 25 -- yalms from the camp a member follows a monster that is on someone else

local function backLineTurn(bot, h, target)
    local id = bot:getID()
    local onMe = false
    pcall(function()
        local t = target:getTarget()
        onMe = t ~= nil and t:getID() == id
    end)
    if not onMe and type(BotFoesOn) == 'function' then
        local ok, n = pcall(BotFoesOn, id)
        onMe = ok and type(n) == 'number' and n > 0
    end

    local d = math.sqrt(d2(target:getPos(), bot:getPos()))
    -- (2026-12-13, Anil: "bots, unlike squad mages, don't stay away from the mob in a camp") the monster brought to
    -- camp stands where the mage waited: not on the mage, and much closer than the back line, it steps back out to
    -- the back line on its own line, as a squad mate takes its spacing row. Not while it casts, and at most every 4 s.
    if not onMe and d < BACK_LINE - 5 and not BotIsMoving(id) and now() >= (h.backStepAt or 0) and
        not (xi.bots.isCasting and xi.bots.isCasting(bot))
    then
        h.backStepAt = now() + 4
        local tp, bp = target:getPos(), bot:getPos()
        local dx, dz = bp.x - tp.x, bp.z - tp.z
        if d < 0.5 then
            local a = math.random() * 2 * math.pi
            dx, dz, d = math.cos(a), math.sin(a), 1
        end

        local k = BACK_LINE / d
        if H.moveTo(id, tp.x + dx * k, bp.y, tp.z + dz * k) then
            h.walkIn = nil
            return
        end
    end

    if onMe or d <= CAST_REACH then
        if BotIsMoving(id) and (onMe or ((not h.walkIn or d <= BACK_LINE + 1) and now() >= (h.backStepAt or 0) - 1)) then
            BotStop(id) -- (also ends a follow of the monster left from before; a step back out runs its course)
        end

        if not BotIsMoving(id) then
            h.walkIn = nil
        end

        return
    end

    if not BotIsMoving(id) then
        local tp, bp = target:getPos(), bot:getPos()
        local k = BACK_LINE / math.max(d, 0.1)
        h.walkIn = H.moveTo(id, tp.x + (bp.x - tp.x) * k, tp.y, tp.z + (bp.z - tp.z) * k) or nil
        if not h.walkIn then
            BotFollow(id, target, BACK_LINE) -- (no way along its own line: as before)
        end
    end
end

H.backLineTurn = function(...) return backLineTurn(...) end

local function fightTurn(bot, h, target)
    local id = bot:getID()
    -- (2026-12-05) H.chainWatch: the monster is on it, a linking one close: it walks it to the new spot first
    if h.dragTo then
        local okT, onMe = pcall(function()
            local tg = target:getTarget()
            return tg ~= nil and tg:getID() == id
        end)
        if now() > (h.dragUntil or 0) or not (okT and onMe) or d2(bot:getPos(), h.dragTo) <= 2 * 2 then
            h.dragTo, h.dragSent = nil, nil
        else
            if h.dragSent ~= h.dragTo or not BotIsMoving(id) then
                h.dragSent = h.dragTo
                H.moveTo(id, h.dragTo.x, h.dragTo.y, h.dragTo.z)
            end

            return
        end
    end

    local inParty = bot:getPartySize() > 1
    -- in a party a WHM / BLM / BRD / SMN stays back and casts, as it does in your party (it used to run into melee)
    local back = inParty and partyPlay and partyPlay.stayBack(bot) or false
    if back then
        -- (2026-12-12, add fix part 2) a back-line mage engages too, from where it stands, as it does in your party
        -- (bots.lua): the gambit engine runs a bot's fight rules, its cures included, only while it is engaged. Death
        -- snapshots showed every WHM / RDM / BLM of bot parties "idle" at full MP while the tank died.
        if bot:getGambitsEnabled() and not (xi.bots.isCasting and xi.bots.isCasting(bot)) and
            (h.attacking ~= target:getID() or (not bot:isEngaged() and now() >= (h.attackAt or 0))) then
            h.attackAt = now() + 3
            h.attacking = BotAttack(id, target) and target:getID() or nil
        end

        backLineTurn(bot, h, target)
    else
        -- the attack is sent again (every 3 s) until the server really has the bot engaged: a refused packet
        -- (it was resting, stunned, asleep ...) used to leave it next to the monster doing nothing for the whole fight
        if not (xi.bots.isCasting and xi.bots.isCasting(bot)) and (h.attacking ~= target:getID() or (not bot:isEngaged() and now() >= (h.attackAt or 0))) then
            h.attackAt = now() + 3
            BotHeal(id, false)
            h.attacking = BotAttack(id, target) and target:getID() or nil
        end

        -- (2026-12-05: "when the tank loses enmity and while waiting for provoke to recharge, other members don't
        -- move at all and stay within their camp") a monster LEASH yalms or more from the camp, on someone else: the
        -- member holds the camp instead of running after it (no chase through the other monsters). On it: it fights.
        local leashed = false
        if inParty and h.camp and not h.pullPhase and d2(target:getPos(), h.camp) > LEASH * LEASH then
            local okT, onMe = pcall(function()
                local t = target:getTarget()
                return t ~= nil and t:getID() == id
            end)
            leashed = not (okT and onMe)
        end

        if leashed then
            if BotIsMoving(id) then
                BotStop(id)
            end
        elseif not (xi.bots.thiefTurn and xi.bots.thiefTurn(bot, target)) then
            BotFollow(id, target, MELEE_STOP)
        end
    end

    -- the server only lets a character swing at, weapon skill or cast on something it faces
    if not BotIsMoving(id) then
        pcall(function()
            bot:lookAt(target:getPos())
        end)
    end

    -- a pet job: its pet is out and goes for the same monster (wyvern, jug pet, avatar + Blood Pact, automaton)
    if pets then
        pcall(pets.fight, bot, h, target)
    end

    -- (2026-12-05, stage 4) a skillchain just formed: a mage bursts it; the fight goes badly: its 2-hour; a tense
    -- moment: Divine Seal, Provoke by the tank, Defender, Sentinel, Convert, Elemental Seal
    -- (unified gambits) a bot the gambit engine runs bursts through its rules ("Magic burst"): only the party's tactics
    -- (2-hours, Provoke by the tank, Defender, Sentinel ...) stay here, as abilities a recast keeps from doubling
    local engineOn = bot:getGambitsEnabled()
    if
        (not engineOn and burstTurn(bot, h, target)) or twoHourTurn(bot, h) or tacticTurn(bot, h, target)
    then
        return
    end

    -- its job abilities and spells, from the same job profiles the squad mates use. (This used to run only in a
    -- party: a bot hunting alone never used Berserk, Boost, Provoke, its buffs ... at all.)
    -- (unified gambits) a bot hunting alone runs the gambit engine too, as its own leader (P.ENGINE_SOLO = false: the
    -- old Lua job profile, as before)
    local soloLeader = (partyPlay and partyPlay.ENGINE_SOLO ~= false) and bot or nil
    if
        partyPlay and partyPlay.act(bot, h, inParty and bot:getPartyLeader() or soloLeader, target)
    then
        return
    end

    if healTurn(bot, h) then
        return
    end

    -- (2026-12-05, stage 4) with a party: open or close a skillchain, or hold its TP for one
    local ws = (not back) and teamWeaponSkill(bot, h, target) or nil
    if ws then
        BotWeaponSkill(id, ws, target)
        h.wsWait = now() + 5
        return
    end

    -- a mage nukes now and then (not every chance: MP for cures and the next fight)
    if NUKERS[jobOf(bot)] and now() >= (h.castWait or 0) and bot:getMPP() >= 45 and math.random() < 0.35 then
        local spell = bestSpell(bot, NUKES)
        if spell then
            BotCast(id, spell, target)
            h.castWait = now() + rnd(8, 14)
        end
    end
end

-- a monster attacking this bot (it has to fight back, even when resting)
local function attacker(bot, zone)
    for _, mob in ipairs(mobsOf(zone)) do
        local ok, t = pcall(function()
            return mob:isEngaged() and mob:getTarget()
        end)
        if ok and t and t:getID() == bot:getID() and mob:isAlive() then
            return mob
        end
    end

    return nil
end

-- (2026-12-05: "a goblin aggroed them and they still went to pull a bat") the party's fight: a monster on any
-- member of the party (or a member's pet), not only on this bot. The leader looks once every THREAT_EVERY seconds (or at
-- once when it is hurt) and keeps the answer in its hunt state, where the members read it: one look per party, not one
-- per bot. SquadPartyFoes (squad.cpp, the squad camp's own rule) does it in one call; without it, one pass over the
-- area's monsters (cached for 3 s by mobsOf). Returns the monster, nearest to `anchor` first, or nil.
local THREAT_EVERY = 2
-- (2026-12-05: "while they walk towards their camp place, if they pull even one aggro monster, they will try to fight
-- it if it's in their level range, maybe max 6-7 levels higher, and if the monster is too high, they keep walking
-- towards the camp, sacrificing one member that will have to come back") on its way to its camp (the leader 20+ yalms
-- from it), a monster more than TRAVEL_FIGHT levels over the weakest member is not the party's fight: the member it is on
-- fights it alone, the others walk on. (On the leader: the party fights, it follows its leader.)
local TRAVEL_FIGHT = 6
local function passBy(leader, lh, mob)
    if not lh or not lh.camp or not mob or lh.phase == 'fight' or d2(leader:getPos(), lh.camp) <= 20 * 20 then
        return false
    end

    local ok, onLeader = pcall(function()
        local t = mob:getTarget()
        return t ~= nil and t:getID() == leader:getID()
    end)
    if ok and onLeader then
        return false
    end

    local weakest = senses and senses.probe(partyBots(leader)) or leader
    return mob:getMainLvl() > weakest:getMainLvl() + TRAVEL_FIGHT
end

H.passBy = passBy
local function partyThreat(bot, h, t, anchor)
    local THREAT_REACH = 50 -- yalms around the camp: as far as a puller goes out (CAMP_RADIUS) and a bit (in here: the
                            -- main chunk is at Lua's 200-local limit)
    if t < (h.threatAt or 0) then
        local m = h.threatId and GetMobByID(h.threatId) or nil
        return (m and m:isAlive()) and m or nil
    end

    h.threatAt, h.threatId = t + THREAT_EVERY, nil
    local a = anchor or bot:getPos()
    local mob
    local f = rawget(_G, 'SquadPartyFoes')
    if type(f) == 'function' then
        local ok, n, _, targ = pcall(f, bot, a.x, a.y or 0, a.z, THREAT_REACH)
        if ok and type(n) == 'number' and n > 0 and type(targ) == 'number' and targ > 0 then
            mob = GetMobByID(0x1000000 + bot:getZoneID() * 4096 + targ)
        end
    else
        local ids = {}
        for _, m in pairs(bot:getParty() or {}) do
            ids[m:getID()] = true
        end

        local bestD
        for _, m in ipairs(mobsOf(bot:getZone())) do
            local ok, tg = pcall(function()
                return m:isEngaged() and m:getTarget()
            end)
            if ok and tg and ids[tg:getID()] and m:isAlive() and isEnemy(m) then
                local d = d2(m:getPos(), a)
                if d <= THREAT_REACH * THREAT_REACH and (not bestD or d < bestD) then
                    mob, bestD = m, d
                end
            end
        end
    end

    if mob and mob:isAlive() then
        h.threatId = mob:getID()
        return mob
    end

    return nil
end

-- a monster on this bot itself. BotFoesOn (bots.cpp) counts them cheaply; the pass over the area's monsters that finds
-- which one only runs when there is one. (A party member used to make that pass every second, fight or no fight.)
local function foeOn(bot, zone)
    if type(BotFoesOn) == 'function' then
        local ok, n = pcall(BotFoesOn, bot:getID())
        if ok and n == 0 then
            return nil
        end
    end

    return attacker(bot, zone)
end

-- MP counts for resting only when the main or support job casts (and with some MP to speak of). A Monk/Thief with
-- 2 MP from its Bastokan Knuckles stood at 1 of 2, which resting never refills for those jobs: its party waited for
-- 90% and sat for good.
function H.usesMP(m)
    -- WHM, BLM, RDM, PLD, DRK, SMN, BLU, SCH
    local casters = { [3] = true, [4] = true, [5] = true, [7] = true, [8] = true, [15] = true, [16] = true, [20] = true }
    local ok, yes = pcall(function()
        local main = casters[m:getMainJob()]
        local sub  = casters[m:getSubJob()] and (m:getSubLvl() or 0) > 0

        return m:getMaxMP() >= 10 and (main or sub) and true or false
    end)

    return ok and yes
end

local REST_MAX = 5 * 60 -- seconds: a party rest never lasts longer (a member that cannot get there does not hold it)

local function needsRest(bot, list)
    for _, m in ipairs(list) do
        if
            m:getHPP() < REST_BELOW_HP or
            (H.usesMP(m) and m:getMPP() < REST_BELOW_MP)
        then
            return true
        end
    end

    return false
end

local function rested(list)
    for _, m in ipairs(list) do
        if
            m:getHPP() < REST_UNTIL_HP or
            (H.usesMP(m) and m:getMPP() < REST_UNTIL_MP)
        then
            return false
        end
    end

    return true
end

-- (2026-12-04) a mage with nothing to shoot pulls with a spell from range, as players did (Dia, Stone, Banish)
local PULL_SPELLS = { 'dia', 'stone', 'banish' }

local function pullSpell(bot)
    if bot:getMP() < 10 then
        return nil
    end

    return bestSpell(bot, PULL_SPELLS)
end

H.pullSpell = pullSpell

-- (2026-12-05, stage 2) a Warrior, or a tank with Warrior as its support job, with nothing to shoot pulls with
-- Provoke (no MP, a 30 s recast), as players did
local PROVOKE_RANGE  = 15
local PROVOKE_RECAST = 30
local JOB_WAR, PROVOKE_LVL = 1, 5

local function canProvoke(bot, h)
    if not BotAbility or (h and now() < (h.provokeAt or 0)) then
        return false
    end

    local ok, yes = pcall(function()
        return (bot:getMainJob() == JOB_WAR and bot:getMainLvl() >= PROVOKE_LVL) or
            (bot:getSubJob() == JOB_WAR and (bot:getSubLvl() or 0) >= PROVOKE_LVL)
    end)
    return ok and yes == true
end

H.canProvoke = canProvoke

-- (2026-12-04) who pulls for a bot party: a ranged weapon it can shoot (a bow or a gun with ammunition, a throwing
-- weapon) first, then the jobs players pulled with, mages last. Lower is better.
local SKILL_ARCHERY, SKILL_MARKSMANSHIP, SKILL_THROWING = 25, 26, 27
local PULL_JOB = { THF = 1, RNG = 1, NIN = 1, WAR = 2, PLD = 2, COR = 2, DRK = 3, SAM = 3, MNK = 3, DRG = 3, BST = 3, BLU = 4, PUP = 4,
                   RDM = 5, BRD = 5, SMN = 6, BLM = 6, WHM = 7 }

local function canShoot(bot)
    if not BotShoot or not xi.slot or xi.slot.RANGED == nil or xi.slot.AMMO == nil then
        return false
    end

    local ok, yes = pcall(function()
        local ranged, ammo = bot:getEquipID(xi.slot.RANGED), bot:getEquipID(xi.slot.AMMO)
        if ranged ~= 0 then
            local skill = bot:getWeaponSkillType(xi.slot.RANGED)
            if skill == SKILL_ARCHERY or skill == SKILL_MARKSMANSHIP then
                return ammo ~= 0 -- (a bow or a gun shoots only with arrows / bullets on)
            end

            return skill == SKILL_THROWING
        end

        return ammo ~= 0 and bot:getWeaponSkillType(xi.slot.AMMO) == SKILL_THROWING -- (shuriken, pebbles ...)
    end)
    return ok and yes == true
end

H.canShoot = canShoot

local function pullScore(bot)
    local s = PULL_JOB[jobOf(bot)] or 5
    if canShoot(bot) then
        return s - 10
    end

    return s - ((pullSpell(bot) or canProvoke(bot)) and 4 or 0)
end

-- the best puller of a party being formed (the first one picked when it is a tie: nothing changes then)
local function bestPuller(first, others)
    local best, bestScore = first, pullScore(first)
    for _, m in ipairs(others) do
        local s = pullScore(m)
        if s < bestScore then
            best, bestScore = m, s
        end
    end

    return best
end

H.bestPuller = bestPuller

-----------------------------------
-- (2026-12-04) the pull passes on, as in a player party. Between two fights the leader looks at who pulls best now
-- and hands the party lead (camp, timer, level) to that member; it stays on as a member:
--   * it has nothing left to pull with at range (out of arrows, no MP for its spell): to the best one that can, and
--     when nobody can shoot any more, to a mage that pulls with a spell
--   * it pulls with a spell and a member can shoot: to that member
--   * its rounds run low (under AMMO_LOW): to a member with more
--   * two or more with a boomerang or a chakram (no rounds to run out): they take turns, every few pulls
-- Never in a Level Sync party (the sync is its leader's own) and never with a real player in the party.
-----------------------------------
local PASS_CHECK = 20       -- seconds between two looks
local TURN_PULLS = { 3, 6 } -- pulls before a boomerang thrower lets the next one pull
local gearModule

local function rounds(bot)
    if not canShoot(bot) then
        return 0
    end

    if gearModule == nil then
        local ok, g = pcall(require, 'modules/custom/lua/bots_gear')
        gearModule = (ok and type(g) == 'table' and g.pullRounds) and g or false
    end

    if not gearModule then
        return math.huge -- (no gear module: anything it can shoot with counts as enough)
    end

    local ok, n = pcall(gearModule.pullRounds, bot)
    return (ok and n) or 0
end

H.rounds = rounds

local function handOff(bot, st, h, heir, why)
    local id, t = bot:getID(), now()
    local hst = state[heir:getID()]
    if not hst or not BotMakeLeader or not BotMakeLeader(id, heir:getName()) then
        return false
    end

    local nl = bot:getPartyLeader()
    if not nl or nl:getID() ~= heir:getID() then
        return false
    end

    if h.target then
        claimed[h.target] = nil
    end

    hst.hunt = { zone = h.zone, camp = h.camp, phase = 'find', untilT = h.untilT, scanAt = t + 5, lastHP = 0, leaderOf = true,
                 huntLvl = h.huntLvl, size = h.size, passAt = t + PASS_CHECK * 3, turnPulls = rnd(TURN_PULLS[1], TURN_PULLS[2]),
                 errandDone = hst.hunt and hst.hunt.errandDone or nil,
                 -- (a lent lead stays lent when it passes on: the fallen leader still gets it back)
                 tempFor = h.tempFor ~= heir:getID() and h.tempFor or nil,
                 nm = h.nm } -- (2026-12-14: an NM camp goes with the lead, bots_nm.lua)
    if h.nm and H.NM then
        pcall(H.NM.handOff, h.nm, heir:getID())
    end
    st.hunt = { zone = h.zone, camp = h.camp, phase = 'find', untilT = h.untilT, errandDone = h.errandDone }
    print(string.format('[bots] %s hands the pull to %s (%s)', bot:getName(), heir:getName(), why))
    return true
end

-- between two fights: true when it handed the lead on (it is a member from now on)
local function maybePass(bot, st, h, party, t)
    if #party < 2 or h.sync or bot:isEngaged() or t < (h.passAt or 0) then
        return false
    end

    h.passAt = t + PASS_CHECK
    for _, m in pairs(bot:getParty() or {}) do
        if m:getObjType() == xi.objType.PC and not BotIsBot(m:getID()) then
            return false
        end
    end

    local mine = rounds(bot)
    local mySpell = pullSpell(bot) ~= nil
    local shooters, spellers = {}, {}
    for _, m in ipairs(party) do
        if m:getID() ~= bot:getID() and state[m:getID()] and m:isAlive() and m:getZoneID() == bot:getZoneID() then
            local r = rounds(m)
            if r > 0 then
                shooters[#shooters + 1] = { m = m, r = r }
            elseif pullSpell(m) then
                spellers[#spellers + 1] = m
            end
        end
    end

    table.sort(shooters, function(a, b)
        if a.r ~= b.r then
            return a.r > b.r
        end

        return pullScore(a.m) < pullScore(b.m)
    end)

    local best = shooters[1]
    if mine == 0 and not mySpell then
        if best then
            return handOff(bot, st, h, best.m, 'nothing left to pull with')
        elseif spellers[1] then
            return handOff(bot, st, h, spellers[1], 'nobody can shoot any more: a spell pull')
        end
    elseif mine == 0 and best and best.r >= GR_AMMO_LOW then
        return handOff(bot, st, h, best.m, 'it can shoot')
    elseif mine > 0 and mine < GR_AMMO_LOW and best and best.r > mine then
        return handOff(bot, st, h, best.m, string.format('low on ammunition: %d left', mine))
    elseif mine == math.huge and (h.pulls or 0) >= (h.turnPulls or TURN_PULLS[2]) then
        local turn = {}
        for _, s in ipairs(shooters) do
            if s.r == math.huge then
                turn[#turn + 1] = s.m
            end
        end

        if #turn > 0 then
            return handOff(bot, st, h, pick(turn), 'taking turns')
        end

        h.pulls = 0
    end

    return false
end

H.maybePass = maybePass

-- a ranged pull: walks up to SHOOT_RANGE, then shoots (or Provokes, or casts its pull spell) until the monster comes.
-- Returns false when it gives up (nothing lands: no line of sight, out of ammo or MP ...) and pulls by hand instead.
local function rangedPullTurn(bot, h, target, t)
    local id = bot:getID()
    local shoot = canShoot(bot)
    local provoke = not shoot and canProvoke(bot, h)
    local range = (provoke and PROVOKE_RANGE) or SHOOT_RANGE
    if d2(target:getPos(), bot:getPos()) > range * range then
        if not BotIsMoving(id) then
            BotFollow(id, target, range - 3)
        end

        return true
    end

    if t < (h.shotAt or 0) then
        return true
    end

    local spell = not shoot and not provoke and pullSpell(bot) or nil
    if (h.shots or 0) >= SHOOT_TRIES or not (shoot or provoke or spell) then
        h.pullRanged = nil
        return false
    end

    BotStop(id)
    h.shots, h.shotAt = (h.shots or 0) + 1, t + (spell and 6 or 4)
    if spell then
        BotCast(id, spell, target)
    elseif provoke then
        h.provokeAt = t + PROVOKE_RECAST
        BotAbility(id, (xi.jobAbility and xi.jobAbility.PROVOKE) or 35, target)
    else
        BotShoot(id, target)
    end

    return true
end

-- (2026-12-05, stage 2) walks the next point of a way around aggressive monsters (bots_senses.lua route): true while
-- there is a point left to walk to. A point it cannot reach (it stops short, again and again) is left out.
local ROUTE_REACHED = 3
local ROUTE_TRIES   = 6

local function walkRoute(bot, list)
    if not list then
        return false
    end

    local id = bot:getID()
    while list[1] and d2(bot:getPos(), list[1]) <= ROUTE_REACHED * ROUTE_REACHED do
        table.remove(list, 1)
        list.tries = 0
    end

    local p = list[1]
    if not p then
        return false
    end

    if not BotIsMoving(id) then
        list.tries = (list.tries or 0) + 1
        if list.tries > ROUTE_TRIES then
            table.remove(list, 1)
            list.tries = 0
            return walkRoute(bot, list)
        end

        H.moveTo(id, p.x, p.y, p.z)
    end

    return true
end

-- (2026-12-05, after the first evening with the combat log: 17 of 51 bots that fell were attacked while walking or
-- resting, mostly by goblins 5+ levels up) a walk to its camp goes around the aggressive monsters too, as the pulls
-- do. The way is planned once (again after WALK_REPLAN s, monsters roam); no way around: straight, as before.
local WALK_REPLAN = 10

walkSafe = function(bot, h, dest)
    local id = bot:getID()
    -- (2026-12-05, 17:09: a party "running around trying to find a camp": the way around the aggressive
    -- monsters was planned again every WALK_REPLAN s, each time another way through Valkurm's roaming goblins, so it
    -- zigzagged and never got nearer) one plan per destination, walked to its end, then straight on; a camp the
    -- server's path finder already said it can walk to (h.directTo) is walked to on that way, no detours
    if h.directTo and d2(h.directTo, dest) < 1 then
        if not BotIsMoving(id) then
            H.moveTo(id, dest.x, dest.y, dest.z)
        end

        return
    end

    local w = h.safeWalk
    if w and d2(w.dest, dest) < 1 then
        if not walkRoute(bot, w.route) and not BotIsMoving(id) then
            H.moveTo(id, dest.x, dest.y, dest.z) -- (the way around walked, or given up: straight on)
        end

        return
    end

    if senses and now() >= (h.safeWalkAt or 0) then
        h.safeWalkAt = now() + WALK_REPLAN
        local zone = bot:getZone()
        local ok, way = pcall(senses.route, bot:getPos(), dest, zone and mobsOf(zone) or {}, bot, nil, function(p)
            local okN, yes = pcall(function()
                return zone:isNavigablePoint(p)
            end)
            return okN and yes == true
        end)
        if ok and way and #way > 1 then
            local route = {}
            for k = 1, #way - 1 do
                route[k] = way[k]
            end

            h.safeWalk = { dest = { x = dest.x, y = dest.y, z = dest.z }, route = route }
            if walkRoute(bot, route) then
                return
            end
        end
    end

    h.safeWalk = nil
    if not BotIsMoving(id) then
        H.moveTo(id, dest.x, dest.y, dest.z)
    end
end

-----------------------------------
-- (2026-12-05, stage 3) the monsters on the party (one pass over the area's monsters, cached 3 s), and the adds
-----------------------------------
local function foesOnParty(bot, party)
    local ids, out = {}, {}
    for _, m in ipairs(party) do
        ids[m:getID()] = true
    end

    for _, m in ipairs(mobsOf(bot:getZone())) do
        local ok, tg = pcall(function()
            return m:isAlive() and m:isEngaged() and m:getTarget()
        end)
        if ok and tg and ids[tg:getID()] and isEnemy(m) then
            out[#out + 1] = m
        end
    end

    return out
end

-- once a second in a fight: an add on the party is put to sleep while the party fights `target`
local function sleepTurn(bot, h, party, target, t)
    if (not sleeper and not chain) or t < (h.sleepAt or 0) then
        return
    end

    h.sleepAt = t + 1
    local foes = foesOnParty(bot, party)
    -- (2026-12-05, stage 4) does the fight go badly? (the members read it: weapon skills at once, 2-hours)
    if chain then
        local here, held = {}, 0
        for _, m in ipairs(party) do
            if m:getZoneID() == bot:getZoneID() then
                here[#here + 1] = m
            end
        end

        for _, m in ipairs(foes) do
            if m:getID() ~= target:getID() and sleeper and sleeper.held(h, m, t) then
                held = held + 1
            end
        end

        local ok, bad = pcall(chain.badFight, here, foes, held, target, #party)
        local was = h.bad
        h.bad = ok and bad == true or nil
        if h.bad and not was then
            print(string.format('[bots] %s%s: the fight goes badly (weapon skills at once, 2-hours)', bot:getName(), #party > 1 and '\'s party' or ''))
        end
    end

    if not sleeper or (#foes < 2 and not h.cc) then
        return
    end

    -- (2026-12-14) no Bind here: a strong add bound mid-fight broke free and killed its binder (A/B 'bindrun', A 13.7
    -- vs B 9.6 deaths per 100 pulls). Bind is cast only right before the party runs (H.runTurn).
    local ok, err = pcall(sleeper.turn, h, party, foes, target, t, function(line)
        print('[bots] ' .. line)
    end)
    if not ok then
        print('[bots] sleeping adds failed: ' .. tostring(err))
    end
end

-- a monster the party leaves alone for now: asleep (or being slept) while the party's target lives
local function heldAdd(lh, mob, t)
    if not sleeper or not lh or not mob or lh.target == mob:getID() then
        return false
    end

    -- (2026-12-13) the party binds it to run from it (H.runTurn): nobody hits it, a hit breaks the Bind
    if lh.runFrom == mob:getID() and t < (lh.runUntil or 0) then
        return true
    end

    local main = lh.target and GetMobByID(lh.target)
    return main ~= nil and main:isAlive() and sleeper.held(lh, mob, t)
end

H.heldAdd = heldAdd

-----------------------------------
-- (2026-12-04) a bot falls in a party
-----------------------------------
-- who leads while the leader is down: the best puller standing (bots-smart-pullranged), else anyone but a healer
local function standIn(list)
    if H.bestPuller then
        return H.bestPuller(list[1], list)
    end

    for _, m in ipairs(list) do
        if not HEALERS[jobOf(m)] then
            return m
        end
    end

    return list[1]
end

-- a member is down or away (on its run back from its Home Point): the party pulls on only while those standing here
-- still have a puller (the leader itself), a healer and a tank - each one the party set out with. Else it holds the
-- camp (it rests, and fights what comes at it) until the missing ones are back.
local function canCarryOn(bot, party)
    local had, have, short = {}, {}, false
    for _, m in ipairs(party) do
        local j = jobOf(m)
        local role = TANK_JOBS[j] and 'tank' or (HEAL_JOBS[j] and 'healer') or nil
        local ms = state[m:getID()]
        local here = m:isAlive() and m:getZoneID() == bot:getZoneID() and not (ms and ms.hunt and ms.hunt.backAt)
        if role then
            had[role] = true
            have[role] = have[role] or here
        end

        short = short or not here
    end

    return not short or ((not had.tank or have.tank) and (not had.healer or have.healer))
end
H.canCarryOn = canCarryOn

-- returns 'zoning' when the bot changes area, 'home' when it stopped hunting and should go home
-- (2026-12-06: "a safeguard for 'a way does NOT exist' ... if it happens x amount of time, choose any camping
-- spot, or change zone completely") NO_WAY_MOVE pulls in a row it could not get to (Ordelles Caves: monsters on another
-- level of the cave, a few yalms away). Each time, one step further: 1) a new camp near where it stands, 2) a camp
-- anywhere in the zone, 3) another zone of its band (a bot alone ends this hunt). A pull that lands starts it over.
-- Returns 'zoning' when the party left the zone, else nil.
function H.noWayEscape(bot, st, h)
    local party = partyBots(bot)
    local lvl = math.min(bot:getMainLvl(), h.huntLvl or 99)
    local probe = senses and senses.probe(party)
    local who = bot:getName() .. (#party > 1 and "'s party" or '')
    h.noWayMoves = (h.noWayMoves or 0) + 1
    local camp
    -- (2026-12-13) a party in a cave does not walk camp to camp through it (H.leaveCave): another zone at once
    local cave = #party > 1 and H.inCave(bot)
    if h.noWayMoves == 1 and not cave then
        camp = findCamp(bot:getZoneID(), lvl, #party >= 3 and #party, probe, nil, bot:getPos())
    elseif h.noWayMoves == 2 and not cave then
        camp = findCamp(bot:getZoneID(), lvl, #party >= 3 and #party, probe)
    end

    if camp then
        h.camp = camp
        print(string.format('[bots] %s: %d pulls in a row it could not get to: a new camp%s', who, NO_WAY_MOVE,
            h.noWayMoves == 2 and ' elsewhere in the zone' or ''))
        return nil
    end

    if #party <= 1 then
        print(string.format('[bots] %s: pulls it could not get to, camp after camp: it ends this hunt', who))
        stopHunt(bot, st, true)
        return nil
    end

    local zoneId, newCamp = H.partyCamp(lvl, #party, probe, bot:getZoneID())
    if not zoneId then
        -- (no other zone of its band has a camp for it: a camp anywhere here, and the count starts over)
        camp = findCamp(bot:getZoneID(), lvl, #party >= 3 and #party, probe)
        if camp then
            h.camp = camp
        end

        h.noWayMoves = 0
        print(string.format('[bots] %s: pulls it could not get to, camp after camp, and no other zone for it: a camp elsewhere in the zone', who))
        return nil
    end

    H.moveParty(bot, h, party, zoneId, newCamp, string.format('%s: pulls it could not get to, camp after camp', who))
    return 'zoning'
end

-- a party leader takes its party to a camp in another zone: it is put there (as a party leaving by Warp / Retrace /
-- a Home Point would, no walk to the zone line), its members follow it into the zone
function H.moveParty(bot, h, party, zoneId, newCamp, why)
    local okZ, zName = pcall(function()
        return GetZone(zoneId):getName()
    end)
    print(string.format('[bots] %s: it leaves for %s', why, okZ and zName or ('zone ' .. zoneId)))
    h.zone, h.camp, h.noWayMoves, h.skip, h.risky, h.riskyWhy = zoneId, newCamp, 0, {}, nil, nil
    h.target, h.phase, h.detour, h.dodgeWalk, h.safeWalk = nil, 'find', nil, nil, nil
    for _, m in ipairs(party) do
        local mst = m:getID() ~= bot:getID() and state[m:getID()]
        if mst and mst.hunt then
            mst.hunt.zone, mst.hunt.camp = zoneId, newCamp -- (the members follow their leader into the zone)
        end
    end

    BotStop(bot:getID())
    local g = grounded(GetZone(zoneId), newCamp)
    bot:setPos(g.x, g.y, g.z, 0, zoneId)
end

-- (2026-12-13, the two Maze of Shakhrami wipes: each began with "a camp elsewhere in the zone", the party walking
-- through the tunnels to it, jumped by a goblin and then a Lv24 Ghoul from its spawn beside the tunnel; Anil: "walking
-- from camp to camp is a problem in most dungeons", "even then, they would have to run to zone, that's dangerous too")
-- a cave, a dungeon (the zone's type)
H.CAVE_WALK = 60 -- yalms: a new camp further than this in a cave, the party leaves for another zone instead

function H.inCave(bot)
    local ok, cave = pcall(function()
        local dungeon = xi.zoneType and xi.zoneType.DUNGEON
        return dungeon ~= nil and bit.band(bot:getZone():getTypeMask(), dungeon) ~= 0
    end)
    return ok and cave == true
end

-- a party in a cave that would walk to a camp far off in it goes to a camp in another zone of its band instead, put
-- there at once (H.moveParty). True when it left; false (not a cave, alone, no other zone): the camp in the zone, as before.
function H.leaveCave(bot, st, h, party, why)
    if #party <= 1 or not H.inCave(bot) then
        return false
    end

    local lvl = math.min(bot:getMainLvl(), h.huntLvl or 99)
    local zoneId, newCamp = H.partyCamp(lvl, #party, senses and senses.probe(party), bot:getZoneID())
    if not zoneId then
        return false
    end

    if h.target then
        claimed[h.target] = nil
    end

    H.moveParty(bot, h, party, zoneId, newCamp, string.format("%s's party %s, in a cave: no walk through it to a camp far off", bot:getName(), why))
    return true
end

function H.think(bot, st)
    local h = st.hunt
    local id = bot:getID()
    local t = now()
    pcall(H.traceMark, bot, h)
    pcall(H.soloNote, bot, h, t)
    if not bot:isDead() and bot:getZoneID() == h.zone then
        onGround(bot, h, t) -- (2026-12-05: the strict walk gives a bot off the ground no way at all)
    end

    if bot:isDead() then
        if not h.deadAt and bot:getPartySize() <= 1 then
            pcall(H.soloDeath, bot, h, t)
        end

        if not h.deadAt and bot:getPartySize() > 1 then
            pcall(H.deathSnapshot, bot)
            deathLoopTurn(bot, h, nil, t) -- (2026-12-05: counted, a camp where the party keeps falling is given up)
        end

        h.deadAt = h.deadAt or t
        if h.target then
            claimed[h.target] = nil
            h.target = nil
        end

        local others = {}
        for _, m in ipairs(partyBots(bot)) do
            if m:getID() ~= id and m:isAlive() and state[m:getID()] and state[m:getID()].hunt then
                others[#others + 1] = m
            end
        end

        -- (2026-12-04: "if leader dies, another bot takes the lead temporary and the leader comes back") a fallen
        -- leader hands the lead (camp, timer) to the best puller still standing; it gets it back once it is up again at
        -- camp. (The party used to stand at its body, then follow it to its Home Point.) Not in a Level Sync party:
        -- the sync is its leader's own, so the party holds the camp until it is back.
        if h.leaderOf and not h.sync and #others > 0 then
            local here = {}
            for _, m in ipairs(others) do
                if m:getZoneID() == bot:getZoneID() then
                    here[#here + 1] = m
                end
            end

            local heir = #here > 0 and standIn(here) or nil
            local deadAt = h.deadAt
            if heir and handOff(bot, st, h, heir, 'it fell: the lead is theirs until it is back') then
                -- (a stand-in leader that falls in turn: the lead stays owed to the first one)
                state[heir:getID()].hunt.tempFor = state[heir:getID()].hunt.tempFor or id
                st.hunt.deadAt = deadAt
                h = st.hunt
            end
        end

        -- (2026-12-04) a Raise offered: taken after a short pause, as a player does
        local okR, offered = pcall(function() return bot:hasRaiseTractorMenu() end)
        if okR and offered and BotAcceptRaise then
            h.raiseSeen = h.raiseSeen or (t + rnd(3, 8))
            if t >= h.raiseSeen then
                h.raiseSeen = nil
                if BotAcceptRaise(id) then
                    h.deadAt, h.deadWait = nil, nil
                    print(string.format('[bots] %s is raised', bot:getName()))
                end
            end

            return
        end

        h.raiseSeen = nil

        -- it waits for a Raise when someone in the party can cast one; else (or after RAISE_WAIT) to its Home Point
        -- (2026-12-05) fallen away from the camp (on the way to it): nobody comes to raise it there
        h.deadWait = h.deadWait or ((#others > 0 and partyCanRaise(bot) and inCamp(bot, h, bot:getPos())) and RAISE_WAIT or rnd(HOME_AFTER_DEATH[1], HOME_AFTER_DEATH[2]))
        if t - h.deadAt >= h.deadWait then
            h.deadAt, h.deadWait = nil, nil
            if #others > 0 and bot:getPartySize() > 1 then
                -- the party still hunts: it runs back to it from its Home Point (bots.lua keeps its hunt)
                h.backAt = t + rnd(BACK_RUN[1], BACK_RUN[2])
                print(string.format('[bots] %s goes to its Home Point and runs back to its party', bot:getName()))
            else
                st.hunt = nil
            end

            BotHomepoint(id)
            return 'zoning'
        end

        return
    end

    -- (2026-12-04) back from its Home Point: the run to its party's camp (it comes back as a member)
    if h.backAt then
        if t < h.backAt then
            return
        end

        h.backAt = nil
        local lead = bot:getPartyLeader()
        local lh = lead and lead:getID() ~= id and state[lead:getID()] and state[lead:getID()].hunt or nil
        local zoneId, camp = (lh and lh.zone) or h.zone, (lh and lh.camp) or h.camp
        if bot:getPartySize() <= 1 or not camp or t >= (h.untilT or 0) then
            st.hunt = nil -- (its party has finished meanwhile: it stays in town)
            if bot:getPartySize() > 1 then
                BotLeaveParty(id)
            end

            return
        end

        print(string.format('[bots] %s is back with its party', bot:getName()))
        if bot:getZoneID() ~= zoneId then
            local g = grounded(GetZone(zoneId), { x = camp.x + 1, y = camp.y, z = camp.z + 1 }) -- (2026-12-05: on the ground, as the strict walk wants it)
            if xi.navguard then xi.navguard.setPos(bot, g.x, g.y, g.z, 0, zoneId, camp) else bot:setPos(g.x, g.y, g.z, 0, zoneId) end
            return 'zoning'
        end

        H.moveTo(id, camp.x + 1, camp.y, camp.z + 1)
        return
    end

    local zone = bot:getZone()
    if not zone then
        return
    end

    -- in a bot party, not the leader: go where the leader is, help it
    local leader = bot:getPartyLeader()
    if leader and leader:getID() ~= id and isBot(leader) then
        -- (2026-12-04: "if a leader dies, they won't follow them forever") the leader is down, or on its run back
        -- from its Home Point: the party does not follow it. It holds the camp, fights what comes at it, raises the
        -- fallen and rests, until the leader is back (or the party's time is up).
        local lst = state[leader:getID()]
        local lhunt = lst and lst.hunt or nil
        -- (2026-12-13) away from the party's camp it watches for aggressive monsters around itself (H.aggroWatch)
        if lhunt and select(2, pcall(H.aggroWatch, bot, h, {}, t, lhunt)) == true then
            return
        end

        if leader:isDead() or (lhunt and lhunt.backAt) then
            h.awaySince = nil
            if t >= (h.untilT or 0) then
                BotLeaveParty(id)
                return stopHunt(bot, st, true)
            end

            -- (2026-12-05) a monster on itself, else one on anyone in the party (with its leader down, nobody looks for
            -- the party: each member does, once every THREAT_EVERY seconds)
            local campZone0, camp0 = (lhunt and lhunt.zone) or h.zone, (lhunt and lhunt.camp) or h.camp
            local mob = foeOn(bot, zone) or partyThreat(bot, h, t,
                (bot:getZoneID() == campZone0 and camp0 and d2(bot:getPos(), camp0) <= 30 * 30) and camp0 or nil)
            if mob and mob:isAlive() then
                BotHeal(id, false)
                fightTurn(bot, h, mob)
                return
            end

            h.attacking = nil
            if healTurn(bot, h) then
                return
            end

            local campZone, camp = (lhunt and lhunt.zone) or h.zone, (lhunt and lhunt.camp) or h.camp
            if camp and bot:getZoneID() == campZone and d2(bot:getPos(), camp) > 6 * 6 then
                BotHeal(id, false)
                local a = (id % 8) * math.pi / 4
                walkSafe(bot, h, { x = camp.x + 2.5 * math.cos(a), y = camp.y, z = camp.z + 2.5 * math.sin(a) })
            elseif not BotIsMoving(id) then
                BotHeal(id, true)
            end

            return
        end

        if leader:getZoneID() ~= bot:getZoneID() then
            h.awaySince = h.awaySince or t
            if t - h.awaySince >= 5 then
                h.awaySince = nil
                local lp = leader:getPos()
                local g = grounded(leader:getZone(), { x = lp.x + 1, y = lp.y, z = lp.z + 1 }) -- (2026-12-05: on the ground)
                if xi.navguard then xi.navguard.setPos(bot, g.x, g.y, g.z, 0, leader:getZoneID(), lp) else bot:setPos(g.x, g.y, g.z, 0, leader:getZoneID()) end
                return 'zoning'
            end

            return
        end

        h.awaySince = nil
        -- what it fights: a monster on itself first, else the leader's, else (2026-12-05) one the leader saw on the
        -- party (its partyThreat look: the members read it, they do not look themselves)
        local mob = foeOn(bot, zone)
        local lh = state[leader:getID()] and state[leader:getID()].hunt or nil
        -- (2026-12-05, stage 3) an add asleep (or being slept) on itself: left alone, the party's target first
        if mob and heldAdd(lh, mob, t) then
            mob = nil
        end

        local partyFoe = not mob and lh and lh.threatId and GetMobByID(lh.threatId) or nil
        if partyFoe and (not partyFoe:isAlive() or passBy(leader, lh, partyFoe)) then
            partyFoe = nil -- (2026-12-05: too strong on the way to camp: the party walks on)
        end

        -- (2026-12-12, add fix) a monster on another member that the party should take now (H.partyAdd): with no leader
        -- target, while the leader is out pulling, or when it hits a mage / healer. Mages engage it, so their rules (cures) run.
        local add = not mob and lh and H.partyAdd(bot, leader, lh, t) or nil
        local target = mob or add or (leader:isEngaged() and leader:getTarget()) or partyFoe or nil
        local camp = (lh and lh.camp) or h.camp
        if target and target:isAlive() then
            BotHeal(id, false)
            -- the leader is out pulling: the party holds the camp (each at its own place around it) and takes the
            -- monster when it is brought in. (Everyone used to run out with the leader and fight wherever it was.)
            if not mob and lh and lh.pullPhase and camp and d2(target:getPos(), camp) > PULL_IN * PULL_IN then
                h.attacking = nil
                local a = (id % 8) * math.pi / 4
                local px, pz = camp.x + 2.5 * math.cos(a), camp.z + 2.5 * math.sin(a)
                if d2(bot:getPos(), { x = px, z = pz }) > 2 * 2 and not BotIsMoving(id) then
                    H.moveTo(id, px, camp.y, pz)
                end

                return
            end

            h.camp = camp -- (2026-12-05: the leader's camp of now, for the leash; it was the one at joining)
            fightTurn(bot, h, target)
            return
        end

        h.attacking = nil
        if healTurn(bot, h) then
            return
        end

        -- (2026-12-05) no market trip from a party: a full bag stays with the party until its time is up (the
        -- auction house comes first back in town, bots_craft.lua C.choose)

        if H.memberCatchUp(bot, h, leader, lh, t) then
            return
        end

        h.catchSaid = nil
        -- resting when the leader rests
        if leader:getAnimation() == 33 then
            if pets then
                pcall(pets.rest, bot, h)
            end

            BotHeal(id, true)
        else
            BotHeal(id, false)
            BotFollow(id, leader, 4)
        end

        return
    end

    -- asked to join a bot party: wait (where it is: in town, or out where it hunted alone) for the invite, a minute at most
    if h.phase == 'member' then
        h.waitUntil = h.waitUntil or (t + 60)
        -- (2026-12-03) back from its market errand: its leader invites it again once it is in the party's area
        if h.rejoin and not h.invited and bot:getZoneID() == h.zone then
            local leader = GetPlayerByID(h.rejoin)
            if leader and leader:getZoneID() == h.zone then
                h.invited = true
                BotInvite(h.rejoin, bot)
            end
        end

        if t >= h.waitUntil then
            st.hunt = nil
        end

        return
    end

    -- alone, or leading a bot party
    local party = partyBots(bot)

    -- a new party leader at its camp: now it invites the others
    if h.invite and bot:getZoneID() == h.zone then
        for _, mid in ipairs(h.invite) do
            local m = GetPlayerByID(mid)
            if m and m:getPartySize() <= 1 then
                BotInvite(id, m)
            end
        end

        h.invite = nil
        h.scanAt = t + 25
        BotChat(id, 0, pick(h.syncTo and { 'sync party forming for exp, come along', 'lets go exp, ill sync us', 'inviting for xp, level sync' }
                                      or { 'party forming for exp, come along', 'lets go exp', 'inviting for xp' }))
        if h.syncTo then
            h.syncAt = t + 15
        end
    end

    -- Level Sync on its lowest member, once that member is here (tried again until it holds, a few minutes at most)
    if h.syncTo and t >= (h.syncAt or 0) and BotLevelSync then
        local target = GetPlayerByID(h.syncTo)
        local holds = BotSyncTarget and target and BotSyncTarget(id) == target:getName()
        if holds or not target or (h.syncTries or 0) >= 3 then -- (the server refused it 3 times: they hunt without it)
            h.syncTo, h.syncTries = nil, nil
        elseif target:getZoneID() == bot:getZoneID() and not bot:isEngaged() then
            h.syncTries = (h.syncTries or 0) + 1
            h.syncAt = t + 20
            if BotLevelSync(id, target:getName()) then
                print(string.format('[bots] %s puts Level Sync on %s (level %d)', bot:getName(), target:getName(), target:getMainLvl()))
            end
        else
            h.syncAt = t + 10
        end
    end
    local partyIds = {}
    for _, m in ipairs(party) do
        partyIds[m:getID()] = true
    end

    -- time is up: back to town (the party breaks up)
    if t >= h.untilT and not bot:isEngaged() then
        for _, m in ipairs(party) do
            if m:getID() ~= id and state[m:getID()] then
                state[m:getID()].hunt = nil
                state[m:getID()].goHome = true
                BotLeaveParty(m:getID())
            end
        end

        return stopHunt(bot, st, true)
    end

    -- (2026-12-03) its bag is full, no fight going on: a market errand, then back to its camp. Alone only (2026-12-05,
    -- a party does not stand and wait for it; a party bot sells once the party is over)
    if #party <= 1 and wantsErrand(bot, st, h, t) then
        return startErrand(bot, st, h, 'solo')
    end

    -- someone in the party is attacked: the party fights it first, before any rest or new pull (2026-12-05: it used to
    -- notice only a monster on the leader itself, and pulled the next one while a goblin chewed on its healer)
    local hp = bot:getHPP()
    -- (2026-12-05, 16:46: a party "aggro'd a Goblin Tinkerer ... now all bots are just standing there":
    -- stuck 187 yalms from its camp, it looked for monsters on the party within THREAT_REACH of the camp, so a goblin
    -- hitting the leader was nobody's fight; the party rested, the leader sat, stood to defend itself, sat ... each
    -- second) away from its camp, the party looks around itself
    local campHere = bot:getZoneID() == h.zone and h.camp and d2(bot:getPos(), h.camp) <= 30 * 30 and h.camp or nil
    -- (2026-12-13, "bind and run") its target down, a strong add still on the party: bound first, then the party runs
    if h.phase ~= 'fight' and #party > 1 and select(2, pcall(H.runTurn, bot, st, h, party, t)) == true then
        if bot:getZoneID() ~= h.zone then
            return 'zoning'
        end

        return
    end

    if h.phase ~= 'fight' and (hp < (h.lastHP or 100) or t >= (h.threatAt or 0)) then
        if hp < (h.lastHP or 100) then
            h.threatAt = 0 -- (hurt: look now)
        end

        local mob = partyThreat(bot, h, t, campHere)
        if mob and #party > 1 and passBy(bot, h, mob) then
            h.passed = h.passed or {}
            if not h.passed[mob:getID()] then
                h.passed[mob:getID()] = true
                print(string.format("[bots] %s's party walks on to its camp: %s Lv%d is too strong to stop for", bot:getName(),
                    mob:getName(), mob:getMainLvl()))
            end

            mob = nil
        end

        if mob and h.target ~= mob:getID() then
            if h.target then
                claimed[h.target] = nil
            end

            h.target, h.phase = mob:getID(), 'fight'
            h.fightAt, h.pullPhase, h.pullRanged, h.shots, h.shotAt = t, nil, nil, nil, nil
            h.route, h.routeBack = nil, nil
            claimed[h.target] = id
            BotHeal(id, false)
            if #party > 1 then
                print(string.format('[bots] %s\'s party is attacked by %s: it fights it before anything else', bot:getName(), mob:getName()))
            end
        end
    end

    h.lastHP = hp
    -- (2026-12-13) the aggro watch: an aggressive monster coming its way, it steps away first (H.aggroWatch)
    if select(2, pcall(H.aggroWatch, bot, h, party, t)) == true then
        return
    end

    -- (2026-12-05, the evening's log: 50 of 72 bots that fell were caught outside their own fight, most by goblins 10+
    -- levels up roaming through a level 10-14 camp; one Goblin Leecher Lv25 killed a whole party of six) between two
    -- fights the camp is watched: an aggressive monster far too strong for the party coming close, the camp moves away
    -- before it gets there (not a run from a fight: the party is not fighting it)
    if deathLoopTurn(bot, h, party, t) then
        return
    end

    if h.phase ~= 'fight' and campDanger(bot, h, party, t) then
        if bot:getZoneID() ~= h.zone then
            return 'zoning' -- (2026-12-13, H.leaveCave: the party left the cave for another zone)
        end

        return
    end

    if h.phase == 'fight' then
        local target = h.target and GetMobByID(h.target)
        if target and target:isAlive() then
            h.fightAt = h.fightAt or t
            sleepTurn(bot, h, party, target, t) -- (2026-12-05, stage 3: an add is put to sleep)
            pcall(H.bindDrag, bot, h, party, target, t) -- (2026-12-13: and the fight walks away from a bound one)
            local untouched = target:getHPP() >= 100 and target:getTarget() == nil
            -- (2026-12-05, the 13:10 session: 12 parties sent their puller out 10 to 19 times each and never touched a
            -- monster, 40 s a try) out to pull and no nearer after PULL_STALL s, not in range yet: no way there
            local stalled, dNow = false, nil
            if untouched and h.pullPhase == 'out' then
                dNow = math.sqrt(d2(target:getPos(), bot:getPos()))
                local reach = (h.pullRanged and SHOOT_RANGE or MELEE_STOP) + 3
                if dNow <= reach or not h.pullBest or dNow < h.pullBest - 2 then
                    h.pullBest, h.pullBestAt, h.pullNudged = math.min(dNow, h.pullBest or dNow), t, nil
                elseif not h.pullNudged and t - (h.pullBestAt or t) >= 5 then
                    h.pullNudged = true -- (2026-12-06: once, before the give-up at PULL_STALL)
                    H.nudge(bot, 'its pull')
                elseif t - (h.pullBestAt or t) >= PULL_STALL then
                    stalled = true
                end
            end

            -- 40 s and it has not even been touched: no way to it (a ledge, a wall, water). Another one.
            if untouched and (stalled or t - h.fightAt >= 40) then
                -- (2026-12-05) why, for the log: how far it got, and what the server says about the ground on each end
                if h.pullPhase == 'out' then
                    local zone = bot:getZone()
                    local okR, reach = pcall(function()
                        return zone:canReach(bot:getPos(), target:getPos())
                    end)
                    print(string.format('[bots] %s gives up its pull of %s after %d s: %.0f yalms away (it came %.0f nearer), %s, the monster %s, a way %s',
                        bot:getName(), target:getName(), t - h.fightAt, dNow or 0, math.max(0, (h.pullFrom or dNow or 0) - (dNow or 0)),
                        onWalkingMap(zone, bot:getPos()) and 'it stands on the ground' or 'it stands OFF the ground',
                        onWalkingMap(zone, target:getPos(), 2.0) and 'on the ground' or 'OFF the ground (it flies?)',
                        okR and (reach and 'exists' or 'does NOT exist') or 'unknown'))
                    h.noWay = (h.noWay or 0) + 1
                end

                h.pullBest, h.pullBestAt = nil, nil
                h.skip = h.skip or {}
                h.skip[h.target] = t + 600
                claimed[h.target] = nil
                if bot:isEngaged() then
                    BotAttackOff(id)
                end

                BotStop(id)
                h.target, h.attacking, h.fightAt, h.pullPhase, h.pullRanged = nil, nil, nil, nil, nil
                h.phase = 'find'
                -- (2026-12-05) NO_WAY_MOVE pulls in a row it could not get to: this camp is cut off, a camp elsewhere
                -- (2026-12-06: and then further, H.noWayEscape)
                if (h.noWay or 0) >= NO_WAY_MOVE then
                    h.noWay = 0
                    return H.noWayEscape(bot, st, h)
                end

                return
            end

            -- (2026-12-05) out to pull, and something attacks the party meanwhile: the pull is called off, that one first
            if h.pullPhase == 'out' and untouched then
                local foe = partyThreat(bot, h, t, h.camp)
                if foe and foe:getID() ~= h.target then
                    claimed[h.target] = nil
                    BotStop(id)
                    print(string.format('[bots] %s calls off its pull: %s is on the party', bot:getName(), foe:getName()))
                    h.target, target = foe:getID(), foe
                    claimed[h.target] = id
                    h.fightAt, h.pullPhase, h.pullRanged, h.shots, h.shotAt = t, nil, nil, nil, nil
                    untouched = false
                elseif #party > 1 and not canCarryOn(bot, party) then
                    -- (its healer or tank fell while it was on its way: it has not touched the monster yet, so no pull)
                    claimed[h.target] = nil
                    BotStop(id)
                    print(string.format('[bots] %s calls off its pull: its healer or tank is down', bot:getName()))
                    h.target, h.attacking, h.fightAt, h.pullPhase, h.pullRanged, h.shots, h.shotAt = nil, nil, nil, nil, nil, nil, nil
                    h.phase = 'find'
                    return
                end
            end

            -- (2026-12-05, stage 2) out to the monster around the aggressive ones on the way, until it is in pull range
            if h.pullPhase ~= 'back' and untouched and h.route then
                local reach = h.pullRanged and SHOOT_RANGE or 0
                if reach > 0 and d2(target:getPos(), bot:getPos()) <= reach * reach then
                    h.route = nil
                elseif walkRoute(bot, h.route) then
                    return
                else
                    h.route = nil
                end
            end

            -- (2026-12-04) a puller with a ranged weapon shoots it from a distance instead of walking up to it
            if h.pullPhase == 'out' and untouched and h.pullRanged and rangedPullTurn(bot, h, target, t) then
                return
            end

            -- a party leader pulls: out to the monster, and once it is on someone it runs back so the fight is at camp
            if h.pullPhase == 'out' and not untouched then
                h.noWay, h.pullBest, h.pullBestAt, h.stuckTries, h.noWayMoves = 0, nil, nil, nil, nil -- (it got there: a pull landed)
                if d2(target:getPos(), h.camp) > PULL_IN * PULL_IN then
                    h.pullPhase, h.pullUntil = 'back', t + 25 + 6 * #(h.routeBack or {})
                else
                    h.pullPhase = nil
                end
            end

            if h.pullPhase == 'back' then
                if d2(bot:getPos(), h.camp) <= 4 * 4 or t >= (h.pullUntil or 0) or bot:getHPP() < 45 then
                    h.pullPhase, h.routeBack = nil, nil
                elseif h.routeBack and walkRoute(bot, h.routeBack) then
                    return -- (back the way it came, around the aggressive ones)
                else
                    h.routeBack = nil
                    if not BotIsMoving(id) then
                        H.moveTo(id, h.camp.x, h.camp.y, h.camp.z)
                    end

                    return
                end
            end

            H.chainWatch(bot, h, party, target, t)
            fightTurn(bot, h, target)
            return
        end

        claimed[h.target or 0] = nil
        h.target, h.attacking = nil, nil
        h.fightAt, h.pullPhase, h.pullRanged = nil, nil, nil
        h.threatAt = 0 -- (a link or an add still on the party: the next turn takes it, before resting)
        h.bad, h.holdSince = nil, nil -- (stage 4: the next fight is looked at afresh)
        h.phase, h.restSince = needsRest(bot, party) and 'rest' or 'find', nil
        if h.phase == 'rest' then
            BotStop(id)
        end

        return
    end

    if healTurn(bot, h) then
        return
    end

    if h.phase == 'rest' then
        h.restSince = h.restSince or t
        local long = t - h.restSince >= 300 -- (REST_MAX: as a number here, this turn is at LuaJIT's 60-upvalue limit)
        if long and not rested(party) then
            print(string.format("[bots] %s's party has rested 5 minutes: it goes on", bot:getName()))
        end

        if long or rested(party) then
            BotHeal(id, false)
            h.phase, h.restSince = 'find', nil
        else
            if pets then
                pcall(pets.rest, bot, h) -- (a Summoner lets its avatar go: it costs MP)
            end

            BotHeal(id, true)
        end

        return
    end

    -- find: a monster near the camp (a party leader waits until everyone is there)
    if needsRest(bot, party) then
        h.phase, h.restSince = 'rest', nil
        return
    end

    -- (2026-12-04) the lead was only lent while its leader was down: it goes back once that one is up again,
    -- here at camp and not too hurt (between two fights)
    if h.tempFor then
        local back = GetPlayerByID(h.tempFor)
        local bs = back and state[h.tempFor]
        local bl = back and back:getPartyLeader()
        if not (back and bs and bs.hunt and bl and bl:getID() == id) then
            h.tempFor = nil -- (it left the party, or the party is no longer the same)
        elseif back:isAlive() and not bs.hunt.backAt and back:getZoneID() == bot:getZoneID()
                and d2(back:getPos(), h.camp) <= 15 * 15 and back:getHPP() >= 50 then
            local keep = h.pulls
            if handOff(bot, st, h, back, 'it is back: the lead goes back to it') then
                state[back:getID()].hunt.pulls = keep
                return
            end

            h.tempFor = nil
        end
    end

    -- (2026-12-04) someone is down: no new pull without a healer and a tank standing (it holds the camp)
    if #party > 1 and not canCarryOn(bot, party) then
        if not h.holding then
            h.holding = true
            print(string.format('[bots] %s\'s party holds its camp: its healer or tank is down', bot:getName()))
        end

        if d2(bot:getPos(), h.camp) > 3 * 3 then
            BotHeal(id, false)
            walkSafe(bot, h, h.camp)
        elseif not BotIsMoving(id) then
            BotHeal(id, true)
        end

        return
    end

    h.holding = nil
    if #party > 1 then
        local missing = false
        for _, m in ipairs(party) do
            if m:getZoneID() ~= bot:getZoneID() or d2(m:getPos(), bot:getPos()) > 15 * 15 then
                missing = true
            end
        end

        -- (a member that never arrives - dead, stuck, gone home - held the whole party up for good: 90 s at most)
        h.waitSince = missing and (h.waitSince or t) or nil
        if missing and t - h.waitSince < 90 then
            if d2(bot:getPos(), h.camp) > 3 * 3 then
                walkSafe(bot, h, h.camp)
            end

            return
        end
    end

    -- (2026-12-05, a party: a pull 608 yalms off, from a camp it had not reached) a party leader pulls from its camp:
    -- away from it, it walks there first
    if #party > 1 and d2(bot:getPos(), h.camp) > 15 * 15 then
        -- (no nearer for 30 s: no way there; a camp near where it stands)
        local dc = math.sqrt(d2(bot:getPos(), h.camp))
        if not h.toCampBest or dc < h.toCampBest - 2 then
            h.toCampBest, h.toCampAt = dc, t
        elseif t - (h.toCampAt or t) >= 40 then
            -- (2026-12-05, 16:40, a party: three camps "nearby" in a row and it never moved: with a real player in
            -- the zone the server walks bots without the one-way drops of the walking map, so a hollow of the dunes it
            -- got into (pulled, chased) can have no way out at all) a camp the server's own path finder walks it to (a
            -- BotMoveTo that plans a way: it is on its way at once); none after STUCK_PLACE tries: it is boxed in, and
            -- the party is put at a new camp as when it formed (better than standing there for good)
            h.toCampBest, h.toCampAt = nil, nil
            h.stuckTries = (h.stuckTries or 0) + 1
            local lvl = math.min(bot:getMainLvl(), h.huntLvl or 99)
            local probe = senses and senses.probe(party)
            local walkable
            for _ = 1, 6 do
                local camp = findCamp(bot:getZoneID(), lvl, #party >= 3 and #party, probe, nil, bot:getPos())
                if camp and H.moveTo(bot:getID(), camp.x, camp.y, camp.z) then
                    walkable = camp
                    break
                end
            end

            if walkable and h.stuckTries < STUCK_PLACE then
                print(string.format("[bots] %s's party cannot get to its camp (%.0f yalms off): a camp it can walk to", bot:getName(), dc))
                h.camp, h.safeWalk, h.safeWalkAt, h.directTo = walkable, nil, t + 10, walkable
                return
            end

            -- (2026-12-05, on a screenshot of a party in a gully of east Valkurm: "This is a good camp but
            -- they're just not doing anything ... The first group should have start pulling and fight") no camp it can
            -- walk to: where it stands is its camp, and it pulls from there (the "no way" pulls still move it on)
            if h.stuckTries < STUCK_PLACE then
                local here = grounded(bot:getZone(), bot:getPos())
                print(string.format("[bots] %s's party cannot get to its camp (%.0f yalms off): it camps where it stands", bot:getName(), dc))
                h.camp, h.safeWalk, h.safeWalkAt = { x = here.x, y = here.y, z = here.z }, nil, 0
                BotStop(bot:getID())
                return
            end

            local camp = walkable or findCamp(bot:getZoneID(), lvl, #party >= 3 and #party, probe, nil, bot:getPos()) or h.camp
            camp = grounded(bot:getZone(), camp)
            print(string.format("[bots] %s's party is boxed in (no way out on the walking map, %d tries): it is put at a new camp",
                bot:getName(), h.stuckTries))
            h.camp, h.safeWalk, h.safeWalkAt, h.stuckTries = camp, nil, 0, nil
            for k, m in ipairs(party) do
                if m:isAlive() and m:getZoneID() == bot:getZoneID() then
                    local a = k * math.pi / 3
                    local g = grounded(bot:getZone(), { x = camp.x + 2 * math.cos(a), y = camp.y, z = camp.z + 2 * math.sin(a) })
                    BotStop(m:getID())
                    pcall(function()
                        m:setPos(g.x, g.y, g.z, 0)
                    end)
                end
            end

            return
        end

        walkSafe(bot, h, h.camp)
        return
    end

    h.toCampBest, h.toCampAt = nil, nil

    -- (2026-12-04) between two fights: someone else pulls better now (out of ammunition, taking turns ...)
    if maybePass(bot, st, h, party, t) then
        return
    end

    if t < (h.scanAt or 0) then
        return
    end

    h.scanAt = t + SCAN_EVERY
    local lvl = math.min(bot:getMainLvl(), h.huntLvl or 99) -- (a sync party hunts at its lowest member's level)
    -- (2026-12-05) a party takes the monsters its size can handle (partyFit: levels over its weakest member, /check by
    -- it): the lowest first, then the nearest
    local sizeProbe = #party >= 3 and senses and senses.probe(party) or (#party >= 3 and bot) or nil
    if sizeProbe then
        lvl = math.min(lvl, sizeProbe:getMainLvl())
    end

    local lo, hi = levelRange(lvl, #party >= 3 and #party)

    local players = realPlayersIn(zone)
    local mobs = mobsOf(zone)
    local free = {}
    -- (2026-12-06: "fix camp hopping") a party that found nothing for 3 looks in a row looks 15 yalms farther
    -- out before it thinks of a new camp
    local reach = CAMP_RADIUS + (((h.empty or 0) >= 3 and #party > 1) and 15 or 0)
    for _, mob in ipairs(mobs) do
        local ml = mob:getMainLvl()
        if ml >= lo and ml <= hi then
            local mp = mob:getPos()
            local dc = d2(mp, h.camp)
            if dc <= reach * reach and not (h.skip and (h.skip[mob:getID()] or 0) > t) and freeMob(mob, bot, players, partyIds) then
                local fit = 0
                if sizeProbe then
                    fit = partyFit(sizeProbe, mob, #party, lvl)
                elseif #party <= 1 and not H.soloFits(bot, mob) then
                    fit = nil
                end

                if fit then
                    free[#free + 1] = { mob = mob, d = d2(mp, bot:getPos()), fit = fit }
                end
            end
        end
    end

    table.sort(free, function(a, b)
        if a.fit ~= b.fit then
            return a.fit < b.fit
        end

        return a.d < b.d
    end)

    -- (2026-12-14) an NM camp (bots_nm.lua): its NM first, then the placeholders around its spawn; false = goal reached
    if h.nm and H.NM then
        free = H.NM.candidates(bot, h, t, mobs, players, partyIds)
        if not free then
            return stopHunt(bot, st, true)
        end
    end

    -- (2026-12-05) the nearest monster that comes alone: none that would link on the way (its kin around it), none
    -- whose pull walks the puller past an aggressive monster that would add. A risky one is passed over for a while.
    -- (2026-12-05, stage 2) one with an aggressive monster near the straight way is still fine when there is a way
    -- around it: the puller walks that way out and back (h.route, h.routeBack)
    local best, bestWay
    local probe = senses and senses.probe(party)
    local nav = function(p)
        local ok, yes = pcall(function()
            return zone:isNavigablePoint(p)
        end)
        return ok and yes == true
    end
    for k, c in ipairs(free) do
        if not senses then
            best = c.mob
            break
        end

        if k > PULL_LOOKS then
            break
        end

        local from = (#party >= 2) and h.camp or bot:getPos()
        -- (2026-12-05) with a real player in the zone the server walks bots by its strict rule: a monster off the
        -- walking map (one that flies) or with no way to it on the map is never reached. Passed over for a while.
        -- (2026-12-05, 17:59, a bot in the Valkurm tunnel: every bat there "no way to it", a new camp every 24 s, no
        -- fight at all: a monster that flies is fought from the ground beside it - the server walks a bot to a spot on
        -- the ground there, not to the monster - so the way is checked to the ground under it, and a flier is fine)
        local cut = false
        if #players > 0 then
            local under = groundPoint(zone, c.mob:getPos())
            local okR, reach = pcall(function()
                return zone:canReach(bot:getPos(), under or c.mob:getPos())
            end)
            cut = (okR and reach == false)
        end

        local links, adds, way = {}, {}, nil
        if cut then
            links = { c.mob } -- (counted as risky below: skipped for RISKY_KEEP s)
        else
            links, adds, way = senses.pullRisk(c.mob, mobs, from, probe, nav)
        end

        -- (2026-12-13) a way around an aggressive monster far over the weakest member: that pull is passed over too
        if #links == 0 and #adds == 0 and way and #way > 1 and probe and H.bindRunOn(bot) then
            adds = H.strongDetour(c.mob, mobs, from, probe)
        end

        if (#links == 0 and #adds == 0) or c.nm then -- (2026-12-14: a camped NM is fought anyway)
            best, bestWay = c.mob, way
            break
        end

        h.skip = h.skip or {}
        h.skip[c.mob:getID()] = t + RISKY_KEEP
        h.risky = (h.risky or 0) + 1
        if h.riskyOf ~= h.camp then
            h.riskyOf, h.riskySince = h.camp, t -- (the first risky pull seen at this camp)
        end
        -- (2026-12-05) why, for the log: the monster, and the first one that would link or add
        h.riskyWhy = h.riskyWhy or {}
        if #h.riskyWhy < 3 then
            local other = links[1] or adds[1]
            h.riskyWhy[#h.riskyWhy + 1] = cut and string.format('%s Lv%d: no way to it', c.mob:getName(), c.mob:getMainLvl()) or
                string.format('%s Lv%d: %s%s', c.mob:getName(), c.mob:getMainLvl(),
                #links > 0 and (#links .. ' link') or (#adds .. ' add'),
                other and (' (' .. other:getName() .. ' Lv' .. other:getMainLvl() .. ')') or '')
        end
    end

    if best then
        h.risky, h.riskyWhy, h.emptyMoves, h.riskyOf, h.riskySince = nil, nil, nil, nil, nil
        -- (2026-12-06, the morning's log: 183 new camps in 39 min, one pull per camp, most deaths on the walks between
        -- them) the empty looks count in a row: they used to add up over the whole camp, so 6 looks between fights
        -- moved it right after a kill. The camp remembers its last pull: the monsters killed here come back
        h.empty, h.waitSaid = 0, nil
        h.campPullAt, h.campOf = t, h.camp
        -- (2026-12-05) one line per pull, for the combat log: what, how tough to the weakest member, the party's size
        if #party >= 2 then
            local okC, c = pcall(function()
                return (sizeProbe or bot):checkDifficulty(best)
            end)
            local CHECK = { [0] = 'too weak', 'incredibly easy prey', 'easy prey', 'decent challenge', 'even match', 'tough', 'very tough', 'incredibly tough' }
            print(string.format('[bots] %s pulls %s Lv%d (%s, party of %d%s%s)', bot:getName(), best:getName(), best:getMainLvl(),
                okC and CHECK[c] or '?', #party, bestWay and #bestWay > 1 and ', around an aggressive one' or '', H.abTag(bot)))
        end
        -- the detours of its way (not the monster's own spot, the way's last point): out in order, back the other way
        h.route, h.routeBack = nil, nil
        if bestWay and #bestWay > 1 then
            h.route, h.routeBack = {}, {}
            for k = 1, #bestWay - 1 do
                h.route[#h.route + 1] = bestWay[k]
                table.insert(h.routeBack, 1, bestWay[k])
            end
        end

        h.target, h.phase = best:getID(), 'fight'
        h.fightAt = t
        h.pullBest, h.pullBestAt = nil, nil
        h.pullFrom = math.sqrt(d2(best:getPos(), bot:getPos()))
        h.pullPhase = (#party >= 2) and 'out' or nil
        h.pulls = (h.pulls or 0) + (h.pullPhase and 1 or 0)
        h.pullRanged = (h.pullPhase and (canShoot(bot) or canProvoke(bot, h) or pullSpell(bot) ~= nil)) or nil
        h.shots, h.shotAt = nil, nil
        claimed[h.target] = id
        if not h.pullPhase then
            h.routeBack = nil -- (alone: it fights where the monster is, after walking around what is on the way)
        end

        if h.pullRanged or h.route then
            return -- (the next turn walks it into range and shoots, or out along its way)
        end

        fightTurn(bot, h, best)
        return
    end

    -- nothing here: a new camp sometimes, or walk back to the camp
    -- (2026-12-14) an NM camp waits at its spot for the placeholders and the NM (bots_nm.lua), it never moves on
    if h.nm then
        if d2(bot:getPos(), h.camp) > 10 * 10 then
            walkSafe(bot, h, h.camp)
        end

        return
    end

    h.empty = (h.empty or 0) + 1
    -- (2026-12-06) a party that pulled here in the last 4 minutes waits for its monsters to come back (they respawn
    -- where they were) instead of walking off through other monsters to a camp it knows nothing about. Not when every
    -- monster here would link or bring adds: that camp is no good.
    local waits = #party > 1 and (h.risky or 0) == 0 and h.campOf == h.camp and t - (h.campPullAt or -1e9) < 240
    -- (2026-12-06: "a lot of monsters in this game chains and links. That is normal stuff") monsters that would
    -- link or bring adds right now roam: a party watches its camp up to 2 minutes for one to come clear (each is looked
    -- at again after RISKY_KEEP s) before it gives the camp up
    local watches = #party > 1 and (h.risky or 0) > 0 and h.riskyOf == h.camp and t - (h.riskySince or t) < 120
    if h.empty >= 6 and (waits or watches) then
        h.empty = 3 -- (keeps looking at the wider reach)
        if not h.waitSaid then
            h.waitSaid = true
            if waits then
                print(string.format("[bots] %s's party waits at its camp for the monsters to come back (last pull %d s ago)",
                    bot:getName(), t - h.campPullAt))
            else
                print(string.format("[bots] %s's party waits at its camp for a monster to come clear of its kin (%d would link or bring adds now)",
                    bot:getName(), h.risky))
            end
        end
    elseif h.empty >= 6 then
        h.empty, h.waitSaid = 0, nil
        local wasRisky = (h.risky or 0) > 0
        -- (2026-12-05) monsters here, but every one would link or bring adds: a camp elsewhere
        if wasRisky then
            print(string.format('[bots] %s: %d pulls here would have linked, brought adds or had no way: a new camp (%s)', bot:getName(), h.risky,
                table.concat(h.riskyWhy or {}, '; ')))
            h.riskyWhy = nil
            h.risky = nil
        end

        local camp = findCamp(bot:getZoneID(), lvl, #party >= 3 and #party, probe, nil, bot:getPos())
        -- (2026-12-05, 18:00: two bots, each hunting alone, "standing in tunnel without doing anything":
        -- a new camp nearby every 24 s, the same corner, the same monsters that link) 3 camps in a row whose monsters
        -- would all link or bring adds: a party takes a camp anywhere in the zone; a bot alone ends this hunt (its next one may be elsewhere)
        -- (only camps with monsters it would not take: one simply empty - all killed, waiting for them to come back - is not)
        h.emptyMoves = wasRisky and (h.emptyMoves or 0) + 1 or 0
        if h.emptyMoves >= 3 then
            h.emptyMoves = 0
            if #party <= 1 then
                print(string.format('[bots] %s finds nothing it can fight around here: it ends this hunt', bot:getName()))
                return stopHunt(bot, st, true)
            end

            if H.leaveCave(bot, st, h, party, 'finds nothing to fight around here') then
                return 'zoning'
            end

            camp = findCamp(bot:getZoneID(), lvl, #party >= 3 and #party, probe) or camp
            print(string.format("[bots] %s's party finds nothing to fight around here: a camp elsewhere in the zone", bot:getName()))
            wasRisky = true -- (said: no second line below)
        end

        -- (2026-12-13, Ordelles 02:02 wipe: "finds nothing to pull here: a new camp" 150 yalms off through the tunnels, a
        -- Lv20 Goblin Tinkerer on the way) a party in a cave takes no new camp far off in it either: another zone instead
        if camp and #party > 1 and d2(bot:getPos(), camp) > H.CAVE_WALK * H.CAVE_WALK and
            H.leaveCave(bot, st, h, party, string.format('finds nothing to pull here, the next camp %d yalms off', math.floor(math.sqrt(d2(bot:getPos(), camp)))))
        then
            return 'zoning'
        end

        if camp then
            if #party > 1 and not wasRisky then
                print(string.format("[bots] %s's party finds nothing to pull here: a new camp", bot:getName())) -- (2026-12-05: it moved silently)
            end

            h.camp = camp
        end
    end

    if d2(bot:getPos(), h.camp) > 10 * 10 then
        walkSafe(bot, h, h.camp)
    end
end

-----------------------------------
-- bot parties (level 10+), formed once in a while from bots that are free (xi.bots.onTick)
-----------------------------------
local function freeForParty(id)
    local bot = GetPlayerByID(id)
    if not bot or not bot:isAlive() or bot:getMainLvl() < PARTY_MIN_LVL or bot:getPartySize() > 1 then
        return nil
    end

    -- only a bot with nothing else going on. (Any bot not fighting at that very second used to count as free:
    -- a party being formed, its leader, a bot at the auction house or on a quest was picked again by the next
    -- party 20 seconds later, so the same bots were pulled from party to party and from job to job.)
    local st = state[id]
    if not st or st.quest or st.bf or st.errand or bot:isEngaged() then
        return nil
    end

    -- (2026-12-05) never without a weapon (a Monk has its fists)
    if not weaponOn(bot) then
        return nil
    end

    -- (2026-12-04) a bot seeking a party hunts alone or does its own things meanwhile (it does not wait in town):
    -- a party may take it from its solo hunt or its craft, gathering or fishing, between two fights
    local busy = st.hunt or st.task
    if busy and not (st.seek and (not st.hunt or (not st.hunt.leaderOf and st.hunt.phase ~= 'member'))
                     and (not st.task or (craftMod and craftMod.drop))) then
        return nil
    end

    return bot
end

-- (2026-12-04) a seeking bot picked for a party: its solo hunt or its task ends here
local function freeUp(bot, st)
    if st.hunt then
        if st.hunt.target then
            claimed[st.hunt.target] = nil
        end

        st.hunt, st.trip = nil, nil
        BotStop(bot:getID())
    end

    if st.task and craftMod and craftMod.drop then
        pcall(craftMod.drop, bot, st)
    end
end
H.freeUp = freeUp

-- (2026-12-04) the members for a party around its first bot: a tank, a healer and a damage dealer at least (the
-- first bot fills its own role), then anyone up to target. pool: the others in its level window, best first.
-- Returns the members (without the first bot), or nil when a role cannot be filled or fewer than need would go.
local function roleOf(b)
    local j = jobOf(b)
    return TANK_JOBS[j] and 'tank' or (HEAL_JOBS[j] and 'healer' or 'damage')
end

local function chooseMembers(first, pool, need, target)
    local members, used = {}, { [first:getID()] = true }
    local function bestFor(role)
        local found, rank
        for _, b in ipairs(pool) do
            if not used[b:getID()] then
                local j = jobOf(b)
                local r = (role == 'tank' and TANK_JOBS[j]) or (role == 'healer' and HEAL_JOBS[j]) or (role == 'damage' and roleOf(b) == 'damage' and 1)
                if r and (not rank or r < rank) then
                    found, rank = b, r
                end
            end
        end

        if not found and role == 'damage' then
            -- (no pure damage job around: a second Warrior, Ninja or Red Mage deals the damage)
            for _, b in ipairs(pool) do
                if not used[b:getID()] then
                    return b
                end
            end
        end

        return found
    end

    local mine = roleOf(first)
    for _, role in ipairs({ 'tank', 'healer', 'damage' }) do
        if role ~= mine then
            local b = bestFor(role)
            if not b then
                return nil
            end

            members[#members + 1], used[b:getID()] = b, true
        end
    end

    -- (2026-12-05, the evening's parties: three White Mages, four Thieves) the other places: different jobs first (two
    -- of a job at most, two healers at most), then anyone, so a party is not three of the same
    local jobs, healers = {}, 0
    local function count(b)
        local j = jobOf(b)
        jobs[j] = (jobs[j] or 0) + 1
        if HEAL_JOBS[j] then
            healers = healers + 1
        end
    end

    count(first)
    for _, b in ipairs(members) do
        count(b)
    end

    for pass = 1, 2 do
        for _, b in ipairs(pool) do
            if #members + 1 >= target then
                break
            end

            local j = jobOf(b)
            local fits = pass == 2 or ((jobs[j] or 0) < 2 and not (HEAL_JOBS[j] and healers >= 2))
            if fits and not used[b:getID()] then
                members[#members + 1], used[b:getID()] = b, true
                count(b)
            end
        end
    end

    return #members + 1 >= need and members or nil
end

H.chooseMembers = chooseMembers

local formParty

-- (2026-12-05: parties of 6 first) a bot party that set out with fewer than six takes in free bots of its level
-- as they come (bots seeking a party first), until it is six. Not a party with a real player in it, not one that is
-- about to go home. Returns the free bots left.
local TOP_UP_LEFT = 10 * 60 -- seconds of hunting it must have left

local function realPlayerIn(party)
    for _, m in ipairs(party) do
        if not BotIsBot(m:getID()) then
            return true
        end
    end

    return false
end

local function topUp(free, t)
    local taken = {}
    for id, st in pairs(state) do
        local lh = st.hunt
        local leader = lh and lh.leaderOf and lh.phase ~= 'member' and GetPlayerByID(id) or nil
        if leader and leader:isAlive() and (lh.untilT or 0) - t >= TOP_UP_LEFT then
            local party = partyBots(leader)
            local size = #party + #(lh.invite or {})
            local full = lh.size or PARTY_FULL
            if size < full and not realPlayerIn(party) then
                local base = lh.huntLvl or leader:getMainLvl()
                local lo, hi = base - PARTY_SPAN, base + PARTY_SPAN
                -- (2026-12-12) the newcomer keeps the whole party within PARTY_SPAN levels: lowest and highest member
                local pLo, pHi
                if not lh.sync then
                    for _, m in ipairs(party) do
                        local ml = m:getMainLvl()
                        pLo, pHi = math.min(pLo or ml, ml), math.max(pHi or ml, ml)
                    end

                    if pLo then
                        lo, hi = math.max(lo, pHi - PARTY_SPAN), math.min(hi, pLo + PARTY_SPAN)
                    end
                end
                if lh.sync then
                    lo, hi = base, base + SYNC_SPAN -- (a sync party: anyone from its synced level up)
                end

                -- seekers first, the longest waiting first
                local pool = {}
                for _, b in ipairs(free) do
                    local bl = b:getMainLvl()
                    if not taken[b:getID()] and bl >= lo and bl <= hi then
                        pool[#pool + 1] = b
                    end
                end

                table.sort(pool, function(x, y)
                    local sx, sy = state[x:getID()].seek, state[y:getID()].seek
                    if (sx ~= nil) ~= (sy ~= nil) then
                        return sx ~= nil
                    end

                    return (sx and sx.since or 0) < (sy and sy.since or 0)
                end)

                local names = {}
                for _, b in ipairs(pool) do
                    if size >= full then
                        break
                    end

                    local bl = b:getMainLvl()
                    local fits = lh.sync or not pLo or (math.max(pHi, bl) - math.min(pLo, bl) <= PARTY_SPAN)
                    if fits then
                    if pLo then
                        pLo, pHi = math.min(pLo, bl), math.max(pHi, bl)
                    end

                    local mst = state[b:getID()]
                    freeUp(b, mst)
                    prepare(b)
                    BotHeal(b:getID(), false)
                    mst.life, mst.seek = nil, nil
                    mst.hunt = { zone = lh.zone, camp = lh.camp, phase = 'member', untilT = lh.untilT }
                    lh.invite = lh.invite or {}
                    lh.invite[#lh.invite + 1] = b:getID()
                    taken[b:getID()] = true
                    size = size + 1
                    names[#names + 1] = jobOf(b) .. b:getMainLvl() .. ' ' .. b:getName()
                    end
                end

                if #names > 0 then
                    print(string.format("[bots] %s's party takes in %s (now %d)", leader:getName(), table.concat(names, ', '), size))
                end
            end
        end
    end

    local left = {}
    for _, b in ipairs(free) do
        if not taken[b:getID()] then
            left[#left + 1] = b
        end
    end

    return left
end

H.topUp = topUp

function H.tick(onlineIds)
    pcall(H.applyTuning)
    if H.NM then
        pcall(H.NM.tick) -- (2026-12-14: NM camps, a summary line every 30 min)
    end
    if H.AB then
        pcall(H.AB.tick, onlineIds) -- (2026-12-14: A/B experiment bot time, 5-minute line)
    end
    guardHeal()
    local t = now()
    if t < nextPartyCheck or H.warmingUp() then
        return
    end

    nextPartyCheck = t + PARTY_CHECK
    local free, seekers = {}, {}
    for _, id in ipairs(onlineIds) do
        local bot = freeForParty(id)
        if bot then
            free[#free + 1] = bot
            if state[id].seek then
                seekers[#seekers + 1] = bot
            end
        end
    end

    -- (2026-12-05) the parties that are not full take in free bots first: six in one party before a new party of three
    free = topUp(free, t)
    if #free < 3 then
        return
    end

    seekers = {}
    for _, bot in ipairs(free) do
        if state[bot:getID()].seek then
            seekers[#seekers + 1] = bot -- (the ones taken in are no longer seeking)
        end
    end

    -- (2026-12-04) the bots seeking a party go first, the longest waiting first (a few tries: the first one may
    -- have no healer around). With nobody seeking, a party still forms now and then around anyone free, as before.
    if #seekers == 0 then
        if math.random() > 0.5 then
            return
        end

        seekers = { pick(free) }
    else
        table.sort(seekers, function(x, y)
            return state[x:getID()].seek.since < state[y:getID()].seek.since
        end)
    end

    for i = 1, math.min(#seekers, 3) do
        if formParty(seekers[i], free, t) then
            return
        end
    end
end

formParty = function(leader, free, t)
    local lvl = leader:getMainLvl()
    local lst0 = state[leader:getID()]
    local waited = lst0.seek and (t - lst0.seek.since) or 0

    -- most parties: about the same level (within PARTY_SPAN, so they all fight the same monsters).
    -- (2026-12-05: "Level sync should be the lowest priority because when they form a party, they should always be
    -- plus or minus 3 levels differences anyway, so levelsync is last resort if they can't find a bot to level with
    -- them") Level Sync used to be a draw (30% of parties); now only when the leader has looked for SYNC_AFTER s and the
    -- bots within PARTY_SPAN are not enough: anyone in a window of 10 levels (all 10+), synced to the lowest
    local lsOf = leader:getCharVar('[Bot]LS')
    local function poolIn(lo, hi)
        -- the others in that window: bots seeking a party first (longest waiting), linkshell mates next (an exp shell
        -- parties together), then anyone free
        local pool, score = {}, {}
        for _, b in ipairs(free) do
            local bl = b:getMainLvl()
            if b:getID() ~= leader:getID() and bl >= lo and bl <= hi then
                local bs = state[b:getID()]
                pool[#pool + 1] = b
                score[b:getID()] = { (bs.seek and 1 or 0) * 2 + ((lsOf > 0 and b:getCharVar('[Bot]LS') == lsOf) and 1 or 0), bs.seek and bs.seek.since or t }
            end
        end

        table.sort(pool, function(x, y)
            local a, b = score[x:getID()], score[y:getID()]
            if a[1] ~= b[1] then
                return a[1] > b[1]
            end

            if a[2] ~= b[2] then
                return a[2] < b[2]
            end

            return x:getID() < y:getID()
        end)
        return pool
    end

    -- how many: six whenever six are free; fewer (3 at least) only after FILL_WAIT of looking
    local need = partyNeed(lvl, waited)
    local target = H.partySize(lvl)
    local sync = false
    -- (2026-12-12) a window of PARTY_SPAN levels that holds the leader: centred on it first, then lower, then higher
    local members
    local half = math.floor(PARTY_SPAN / 2)
    for off = 0, PARTY_SPAN do
        local lo = lvl - half + ((off == 0) and 0 or ((off % 2 == 1) and -math.ceil(off / 2) or math.ceil(off / 2)))
        if lo <= lvl and lo + PARTY_SPAN >= lvl then
            members = chooseMembers(leader, poolIn(lo, lo + PARTY_SPAN), need, target)
            if members then
                break
            end
        end
    end
    if not members and BotLevelSync ~= nil and lvl >= PARTY_MIN_LVL and waited >= SYNC_AFTER then
        -- (no party at all within PARTY_SPAN: a smaller one there still takes in more between fights, topUp)
        local lo = math.max(PARTY_MIN_LVL, lvl - rnd(0, SYNC_SPAN))
        members = chooseMembers(leader, poolIn(lo, lo + SYNC_SPAN), need, target)
        sync = members ~= nil
    end

    if not members then
        return false
    end

    -- the level they hunt at: always the lowest member's (it used to be the leader's without Level Sync, so a member
    -- 3 levels under the leader met monsters up to 7 levels above it)
    local lowest = leader
    for _, m in ipairs(members) do
        if m:getMainLvl() < lowest:getMainLvl() then
            lowest = m
        end
    end

    if sync and lowest:getMainLvl() == lvl then
        local spread = false
        for _, m in ipairs(members) do
            spread = spread or m:getMainLvl() ~= lvl
        end
        sync = spread -- (all the same level after all: no need for it)
    end

    local huntLvl = lowest:getMainLvl()
    local zoneId, camp, chance, there = H.partyCamp(huntLvl, #members + 1, lowest)

    if not camp then
        return false
    end

    local okZ, zName = pcall(function()
        return GetZone(zoneId):getName()
    end)
    print(string.format('[bots] a Lv%d party heads for %s%s', huntLvl, okZ and zName or ('zone ' .. zoneId),
        chance and string.format(' (a %d in 100 draw, %d parties there)', math.floor(chance * 100 + 0.5), there or 0) or ' (its usual camp)'))
    -- (2026-12-05: no percent sign in a printed line: the server's log reads the line as a printf format, and "22% draw" was
    -- a placeholder with no value, so the line was dropped with "Encountered logging exception")

    -- (2026-12-04) the party leader pulls, so the one best at pulling leads: a ranged weapon first, then the
    -- jobs players pulled with. (A random member used to lead, and a White Mage ran in with its rod.)
    -- (2026-12-05) each member's weapons for its role: the tank (the party's best tank job, the higher level first,
    -- as partyTank picks it) a one-handed weapon and a shield, the others their best; a weapon it can wear at the synced
    -- level bought into its bag for a Level Sync party (bots_gear.lua forRole)
    local tankOf, tankRank, tankLvl
    for _, m in ipairs({ leader, unpack(members) }) do
        local r = TANK_JOBS[jobOf(m)]
        if r and (not tankOf or r < tankRank or (r == tankRank and m:getMainLvl() > tankLvl)) then
            tankOf, tankRank, tankLvl = m, r, m:getMainLvl()
        end
    end

    local okG, gearMod = pcall(require, 'modules/custom/lua/bots_gear')
    for _, m in ipairs({ leader, unpack(members) }) do
        if okG and type(gearMod) == 'table' and gearMod.forRole then
            pcall(gearMod.forRole, m, m == tankOf and 'tank' or 'damage', sync and huntLvl or nil)
        end
    end

    prepare(leader) -- (its spells, and its pull gear on: who pulls depends on it)
    for _, m in ipairs(members) do
        prepare(m)
    end

    local puller = bestPuller(leader, members)
    if puller ~= leader then
        for i, m in ipairs(members) do
            if m == puller then
                members[i] = leader
                break
            end
        end

        leader = puller
    end

    local lst = state[leader:getID()]
    freeUp(leader, lst)
    for _, m in ipairs(members) do
        freeUp(m, state[m:getID()])
    end

    prepare(leader)
    BotHeal(leader:getID(), false)
    lst.life = nil
    lst.hunt = { zone = zoneId, camp = camp, phase = 'find', untilT = t + rnd(45, 120) * 60, scanAt = t + 30, leaderOf = true, invite = {},
                 syncTo = sync and lowest:getID() or nil, sync = sync or nil, huntLvl = huntLvl,
                 size = target < PARTY_FULL and target or nil } -- (2026-12-05: under Lv12 it may want fewer than 6)
    for _, m in ipairs(members) do
        prepare(m)
        BotHeal(m:getID(), false)
        local mst = state[m:getID()]
        mst.life = nil
        mst.hunt = { zone = zoneId, camp = camp, phase = 'member', untilT = lst.hunt.untilT }
        lst.hunt.invite[#lst.hunt.invite + 1] = m:getID()
    end

    -- (they found their party: nobody of them is seeking any more)
    lst.seek = nil
    lst0.seek = nil
    for _, m in ipairs(members) do
        state[m:getID()].seek = nil
    end

    local roles = { jobOf(leader) .. leader:getMainLvl() }
    for _, b in ipairs(members) do
        roles[#roles + 1] = jobOf(b) .. b:getMainLvl()
    end

    print(string.format('[bots] party of %d forms (Lv%d, at least %d%s): %s', #members + 1, huntLvl, need,
        #members + 1 < target and ', not full: it takes in more as they come' or '', table.concat(roles, ' ')))
    if leader:getZoneID() ~= zoneId then
        local g = grounded(GetZone(zoneId), camp)
        leader:setPos(g.x, g.y, g.z, 0, zoneId)
    end

    return true
end

-----------------------------------
-- (2026-12-05) a mission with a boss fight in it (bots_quests.lua: its script has a battlefield) is not done
-- alone: the bot asks lonely bots for help. Lonely = nothing going on: no hunt, not looking for an exp party, no craft,
-- gathering, fishing, quest, battlefield or market trip; alive, armed, in no party; from MISSION_HELP_UNDER levels
-- under it up (the high levels who help a friend out). A tank, a healer and a damage dealer at least, up to 6. The
-- mission bot leads (when the party's time is up its quest goes on: back to its questgiver, bots.lua Q.afterHunt);
-- the helpers get no mission credit, as in the era. Returns 'zoning' / true when the party set out, false when not
-- enough help is around.
-----------------------------------
local MISSION_HELP_UNDER = 3

local function lonely(id)
    local b = GetPlayerByID(id)
    local st = state[id]
    if not b or not st or not b:isAlive() or b:getPartySize() > 1 or b:isEngaged() then
        return nil
    end

    if st.hunt or st.task or st.quest or st.bf or st.errand or st.trip or st.seek or not weaponOn(b) then
        return nil
    end

    return b
end

function H.missionParty(leader, minutes, what, zoneIn, campIn)
    if H.warmingUp() then
        return false
    end

    local t, id, lvl = now(), leader:getID(), leader:getMainLvl()
    local pool = {}
    for bid in pairs(state) do
        if bid ~= id then
            local b = lonely(bid)
            if b and b:getMainLvl() >= lvl - MISSION_HELP_UNDER then
                pool[#pool + 1] = b
            end
        end
    end

    -- the nearest to its level first
    table.sort(pool, function(x, y)
        local dx, dy = math.abs(x:getMainLvl() - lvl), math.abs(y:getMainLvl() - lvl)
        if dx ~= dy then
            return dx < dy
        end

        return x:getID() < y:getID()
    end)

    local members = chooseMembers(leader, pool, 3, PARTY_FULL)
    if not members then
        return false
    end

    local huntLvl = lvl
    for _, m in ipairs(members) do
        huntLvl = math.min(huntLvl, m:getMainLvl())
    end

    local zoneId, camp = zoneIn, campIn -- (2026-12-14: an NM camp, bots_nm.lua)
    if not camp then
        zoneId, camp = H.partyCamp(huntLvl, #members + 1, leader)
    end

    if not camp then
        return false
    end

    local tankOf, tankRank
    for _, m in ipairs({ leader, unpack(members) }) do
        local r = TANK_JOBS[jobOf(m)]
        if r and (not tankOf or r < tankRank) then
            tankOf, tankRank = m, r
        end
    end

    local okG, gearMod = pcall(require, 'modules/custom/lua/bots_gear')
    local lst = state[id]
    local roles = { jobOf(leader) .. lvl }
    for _, m in ipairs({ leader, unpack(members) }) do
        if okG and type(gearMod) == 'table' and gearMod.forRole then
            pcall(gearMod.forRole, m, m == tankOf and 'tank' or 'damage', nil)
        end

        prepare(m)
        BotHeal(m:getID(), false)
    end

    lst.life = nil
    lst.hunt = { zone = zoneId, camp = camp, phase = 'find', untilT = t + minutes * 60, scanAt = t + 30, leaderOf = true, invite = {},
                 huntLvl = huntLvl, mission = true }
    for _, m in ipairs(members) do
        local mst = state[m:getID()]
        freeUp(m, mst)
        mst.life, mst.seek = nil, nil
        mst.hunt = { zone = zoneId, camp = camp, phase = 'member', untilT = lst.hunt.untilT }
        lst.hunt.invite[#lst.hunt.invite + 1] = m:getID()
        roles[#roles + 1] = jobOf(m) .. m:getMainLvl()
    end

    print(string.format('[bots] %s gets help for %s: a party of %d (%d min): %s', leader:getName(), what or 'its mission',
        #members + 1, minutes, table.concat(roles, ' ')))
    if leader:getZoneID() ~= zoneId then
        local g = grounded(GetZone(zoneId), camp)
        leader:setPos(g.x, g.y, g.z, 0, zoneId)
        return 'zoning'
    end

    H.moveTo(id, camp.x, camp.y, camp.z)
    return true
end

-- a party member that joined later is lower than the synced level: the leader syncs to it instead (bots_invite.lua)
function H.resync(leader, member)
    local st = state[leader:getID()]
    if st and st.hunt and st.hunt.sync then
        st.hunt.syncTo, st.hunt.syncAt, st.hunt.syncTries = member:getID(), now() + 5, 0
    end
end

-- attacked while doing something else (gathering): fight back; returns true while fighting
function H.defend(bot, st)
    local zone = bot:getZone()
    if not zone then
        return false
    end

    st.defend = st.defend or {}
    local h = st.defend
    local target = h.target and GetMobByID(h.target) or nil
    if not (target and target:isAlive()) then
        h.target, h.attacking = nil, nil
        local mob = attacker(bot, zone)
        if not mob then
            st.defend = nil
            return false
        end

        h.target = mob:getID()
        target = mob
        BotHeal(bot:getID(), false)
    end

    fightTurn(bot, h, target)
    return true
end

-- a weapon skill at 100% TP that fits its weapon (for a bot in your party)
-- one fighting turn against a target (attack, follow, cures, weapon skill, nukes): bots_bcnm.lua uses it inside battlefields
function H.fight(bot, h, target)
    fightTurn(bot, h, target)
end

function H.weaponSkillTurn(bot, st, target)
    st.ws = st.ws or {}
    local ws = weaponSkill(bot, st.ws)
    if ws then
        BotWeaponSkill(bot:getID(), ws, target)
        st.ws.wsWait = now() + 5
        return true
    end

    return false
end

-- for !bots: how many are out hunting
function H.count()
    local n = 0
    for _, st in pairs(state or {}) do
        if st.hunt then
            n = n + 1
        end
    end

    return n
end

-- (2026-12-12, live tuning) bots_hunt_config.lua is read again every 10 s (H.tick), so its values apply without a restart.
-- A value missing or out of range there keeps the built-in one above. No file-level locals here: the main chunk is at
-- LuaJIT's 200-local limit.
function H.applyTuning(force)
    local t = os.time()
    if not force and t < (H.tuneAt or 0) then
        return
    end

    H.tuneAt = t + 10
    H.tuneDefaults = H.tuneDefaults or { LEVEL_CAP = LEVEL_CAP, PARTY_SPAN = PARTY_SPAN, REST_BELOW_HP = REST_BELOW_HP,
        REST_BELOW_MP = REST_BELOW_MP, REST_UNTIL_HP = REST_UNTIL_HP, REST_UNTIL_MP = REST_UNTIL_MP }
    local d = H.tuneDefaults
    local path = 'modules/custom/lua/bots_hunt_config'
    package.loaded[path] = nil
    local ok, c = pcall(require, path)
    package.loaded[path] = nil
    if not ok or type(c) ~= 'table' then
        local why = tostring(ok and 'it does not return a table' or c)
        if H.tuneErr ~= why then
            print('[bots] hunt tuning: bots_hunt_config.lua not used (built-in values): ' .. why)
            H.tuneErr = why
        end

        c = {}
    else
        H.tuneErr = nil
    end

    local function num(v, lo, hi, def)
        v = tonumber(v)
        if v ~= nil and v >= lo and v <= hi then
            return math.floor(v)
        end

        return def
    end

    local cap = { window = num(c.LEVEL_WINDOW, 0, 10, 2) }
    for n, v in pairs(d.LEVEL_CAP) do
        cap[n] = num(type(c.LEVEL_CAP) == 'table' and c.LEVEL_CAP[n] or nil, -5, 10, v)
    end

    LEVEL_CAP = cap
    PARTY_SPAN = num(c.PARTY_SPAN, 0, 10, d.PARTY_SPAN)
    REST_BELOW_HP = num(c.REST_BELOW_HP, 0, 100, d.REST_BELOW_HP)
    REST_BELOW_MP = num(c.REST_BELOW_MP, 0, 100, d.REST_BELOW_MP)
    REST_UNTIL_HP = num(c.REST_UNTIL_HP, 0, 100, d.REST_UNTIL_HP)
    REST_UNTIL_MP = num(c.REST_UNTIL_MP, 0, 100, d.REST_UNTIL_MP)
    H.traceLevel = num(c.TRACE_PARTY_ACTIONS, 0, 2, 0)
    H.BEAST_SPACE = num(c.BEAST_SPACE, 20, 150, 70)
    H.NIGHT_SPACE = num(c.NIGHT_SPACE, 20, 150, 60)
    H.AGGRO_WATCH = c.AGGRO_WATCH ~= false
    if H.AB then
        pcall(H.AB.configure, c) -- (2026-12-14: EXPERIMENT and the A/B switches)
    end
    if H.NM then
        pcall(H.NM.configure, c) -- (2026-12-14: NM camps, NM_* settings)
    end
    -- (no percent sign: the map server's log formatter throws on it, as the other bot lines show with "pct")
    local sig = string.format('targets +%d/+%d/+%d/+%d over the highest member (parties of 6/5/4/3), window %d, level spread %d, rest below %d pct HP / %d pct MP until %d pct / %d pct',
        cap[6] or 0, cap[5] or 0, cap[4] or 0, cap[3] or 0, cap.window, PARTY_SPAN, REST_BELOW_HP, REST_BELOW_MP, REST_UNTIL_HP, REST_UNTIL_MP)
    if sig ~= H.tuneSig then
        print('[bots] hunt tuning: ' .. sig)
        H.tuneSig = sig
    end
end

-- (2026-12-12, diagnosis) TRACE_PARTY_ACTIONS in bots_hunt_config.lua: 1 = the gambit engine logs every action a bot of a
-- bot party starts ("[gambit] Name ma 1 -> Target ok"; ma 1 Cure, 2 Cure II), 2 = also what it turned down and why. Solo
-- bots are left out (too many lines). 0 switches it off again (also for the bots that had it).
function H.traceMark(bot, h)
    local want = 0
    if (H.traceLevel or 0) > 0 and bot:getPartySize() > 1 then
        want = H.traceLevel
    end

    if bot:getLocalVar('GAMBIT_TRACE') ~= want then
        bot:setLocalVar('GAMBIT_TRACE', want)
    end
end

-- (2026-12-12, diagnosis) when a bot of a bot party falls: where every party member was and what it was doing, one line
function H.deathSnapshot(bot)
    local parts = {}
    for _, m in ipairs(partyBots(bot)) do
        if m:getID() ~= bot:getID() then
            local ok, text = pcall(function()
                local what = m:isDead() and 'dead' or (m:hasStatusEffect(xi.effect.HEALING) and 'resting' or (m:isEngaged() and 'fighting' or 'idle'))
                local d = m:getZoneID() == bot:getZoneID() and math.floor(m:checkDistance(bot)) or -1
                return string.format('%s %s%d hp %d mp %d dist %d %s', m:getName(), jobOf(m),
                    m:getMainLvl(), m:getHPP(), m:getMPP(), d, what)
            end)
            parts[#parts + 1] = ok and text or '?'
        end
    end

    -- (2026-12-12, Anil chose "log camp spots first" after the Shakhrami wipe) where the party's camp is, how far the
    -- fallen bot was from it, and every monster on the party: how far it stands from the camp and its spawn point does
    local where = 'camp ?'
    local okW, w = pcall(function()
        local lead = bot:getPartyLeader()
        local ls = lead and state[lead:getID()]
        local camp = ls and ls.hunt and ls.hunt.camp
        if not camp then
            return 'camp ?'
        end

        local foes, seen = {}, {}
        for _, m in ipairs(partyBots(bot)) do
            local mob = m:isAlive() and m:getTarget() or nil
            if mob and not seen[mob:getID()] and mob:getZoneID() == bot:getZoneID() then
                seen[mob:getID()] = true
                local sp = mob:getSpawnPos()
                local spd = (type(sp) == 'table' and sp.x) and math.floor(math.sqrt(d2(sp, camp))) or -1
                foes[#foes + 1] = string.format('%s Lv%d at %d from camp (spawn %d) on %s', mob:getName(), mob:getMainLvl(),
                    math.floor(math.sqrt(d2(mob:getPos(), camp))), spd, m:getName())
            end
        end

        return string.format('camp %d,%d,%d (it fell %d from it) foes: %s', math.floor(camp.x), math.floor(camp.y or 0), math.floor(camp.z),
            math.floor(math.sqrt(d2(bot:getPos(), camp))), #foes > 0 and table.concat(foes, '; ') or 'none')
    end)
    if okW and w then
        where = w
    end

    local g = H.abTag(bot) -- (2026-12-14, A/B: ', group A')
    print(string.format('[bots] party at the death of %s: %s || %s%s', bot:getName(), table.concat(parts, ' | '), where,
        g ~= '' and (' || ' .. g:sub(3)) or ''))
end

-- (2026-12-12, solo diagnosis) what a bot hunting alone was doing, noted each think while it is alive: its own target
-- (when it took it: its HP/MP then, the /check, aggressive or not) and its last HP and state. H.soloDeath prints it.
function H.soloNote(bot, h, t)
    if bot:isDead() or bot:getPartySize() > 1 then
        return
    end

    local tid = h.target
    if tid and tid ~= h.snT then
        local mob = GetMobByID(tid)
        h.snT, h.snAt, h.snHp, h.snMp, h.snName, h.snCon, h.snAggro = tid, t, bot:getHPP(), bot:getMPP(), '?', -1, false
        if mob then
            h.snName = string.format('%s Lv%d', mob:getName(), mob:getMainLvl())
            local okC, c = pcall(function()
                return bot:checkDifficulty(mob)
            end)
            h.snCon = (okC and type(c) == 'number') and c or -1
            if senses then
                local okI, i = pcall(senses.info, mob)
                h.snAggro = okI and i and i.aggressive and true or false
            end
        end
    elseif not tid then
        h.snT = nil
    end

    h.snLastHp, h.snLastMp = bot:getHPP(), bot:getMPP()
    h.snState = bot:hasStatusEffect(xi.effect.HEALING) and 'resting' or (bot:isEngaged() and 'fighting' or 'idle')
    h.snPhase = tostring(h.phase)
end

function H.soloDeath(bot, h, t)
    local foes = {}
    for _, m in ipairs(foesOnParty(bot, { bot })) do
        foes[#foes + 1] = string.format('%s Lv%d hp %d', m:getName(), m:getMainLvl(), m:getHPP())
    end

    local own = 'none'
    if h.snT then
        local mob = GetMobByID(h.snT)
        own = string.format('%s (con %d%s, mob hp %d, taken %d s ago at hp %d mp %d)', h.snName or '?', h.snCon or -1,
            h.snAggro and ', aggressive' or '', mob and mob:getHPP() or -1, t - (h.snAt or t), h.snHp or -1, h.snMp or -1)
    end

    local okW, weap = pcall(function()
        return string.format('%d/%d', bot:getEquipID(xi.slot.MAIN) or 0, bot:getEquipID(xi.slot.RANGED) or 0)
    end)
    print(string.format('[bots] solo death of %s %s%d: own target %s | before: hp %d mp %d %s phase %s | on it: %s | main/ranged %s',
        bot:getName(), jobOf(bot), bot:getMainLvl(), own, h.snLastHp or -1, h.snLastMp or -1, h.snState or '?',
        h.snPhase or '?', #foes > 0 and table.concat(foes, ', ') or 'none', okW and weap or '?'))
    h.snT = nil
end

-- (2026-12-12, add fix) the monster on the party (not the leader's own target) its members should take now, or nil.
-- Looked up once per party every 2 s (kept on the leader's hunt state), within 30 yalms of the asking member. Taken when
-- the leader fights nothing, is out pulling, or the monster is on a mage or healer (they used to stand idle beside a
-- dying tank: the gambit engine runs a bot's fight rules, cures included, only while it is engaged).
function H.partyAdd(bot, leader, lh, t)
    if t >= (lh.addAt or 0) then
        lh.addAt, lh.addId, lh.addUrgent = t + 2, nil, false
        local ok, lt = pcall(function()
            return leader:isEngaged() and leader:getTarget() or nil
        end)
        lt = ok and lt or nil
        local best, bestUrgent = nil, false
        for _, m in ipairs(foesOnParty(leader, partyBots(leader))) do
            if (not lt or m:getID() ~= lt:getID()) and not H.heldAdd(lh, m, t) then
                local okT, tg = pcall(function()
                    return m:getTarget()
                end)
                local job = okT and tg and jobOf(tg) or ''
                local urgent = job == 'WHM' or job == 'RDM' or job == 'BLM' or job == 'SMN' or job == 'BRD'
                if not best or (urgent and not bestUrgent) then
                    best, bestUrgent = m, urgent
                end
            end
        end

        if best then
            lh.addId, lh.addUrgent = best:getID(), bestUrgent
            lh.threatAt = 0 -- (the leader looks for the party now too)
        end
    end

    local m = lh.addId and GetMobByID(lh.addId) or nil
    if not m or not m:isAlive() or m:getZoneID() ~= bot:getZoneID() or m:checkDistance(bot) > 30 then
        return nil
    end

    local leaderFree = not leader:isEngaged() or lh.pullPhase
    if leaderFree or lh.addUrgent then
        return m
    end

    return nil
end

-- (2026-12-12) a monster that spawns only at night or in the evening (bots_night_data.lua, generated from the zone data)
function H.isNightSpawner(mob)
    if H.nightData == nil then
        local ok, d = pcall(require, 'modules/custom/lua/bots_night_data')
        H.nightData = (ok and type(d) == 'table') and d or {}
        if not ok then
            print('[bots] bots_night_data.lua could not be loaded: camps do not look at night spawns')
        end
    end

    return H.nightData[mob:getID()] == true
end

-- (2026-12-12) a beastman (Yagudo, Goblin, Quadav, Orc, ...): the Beastmen ecosystem
function H.isBeast(mob)
    local ok, yes = pcall(function()
        return xi.ecosystem ~= nil and xi.ecosystem.BEASTMEN ~= nil and mob:getEcosystem() == xi.ecosystem.BEASTMEN
    end)
    return ok and yes == true
end

-- (2026-12-13, Anil: "fix the root cause of the problem: avoiding aggro, instead of avoiding places with aggro mobs.
-- e.g. bots should actively watch for approaching aggro mobs, consider if they are aggro by sight or by sound or by
-- scent and accordingly try to move away, while not running into other aggros"; "real players do avoid aggro during
-- mid-fight too"; "maybe leader can do it and it would set the camp somewhere else and move itself, others would
-- follow") the aggro watch. Each second a bot hunting alone looks at the aggressive monsters around it, and a party's
-- leader at those around its camp, as the server's aggro check sees them (bots_senses S.reachOn: sight only in front
-- of the monster, sound all around, low HP from 20 yalms; a sitting player is noticed even when "too weak"). One that
-- walks its way (its last steps carried WATCH_AHEAD s on) into range of it, or that it is already at the edge of:
--  * between two fights (resting too) the camp moves to a quiet spot 15-30 yalms off, away from that monster and out
--    of every other's range; the bot (the leader: the party follows its camp) walks there, and rests there if it must
--  * in a fight the camp moves the same way and the one the fought monster is on walks it there (dragTo, as
--    H.chainWatch does), twice a fight at most; not when that monster is nearly dead (30 pct HP or less): finished first
--  * away from its camp, or out pulling, every bot (members too) watches around itself and walks a detour around
--    such a monster (H.travelLook)
-- No quiet spot: it stays. bots_hunt_config.lua AGGRO_WATCH = false switches it off (live).
H.WATCH_LOOK = 45  -- yalms around the bot (the camp) that are looked at
H.WATCH_AHEAD = 4  -- seconds a monster's walk is carried on

-- the zone's aggressive monsters that roam free (on nobody), with where they will be in WATCH_AHEAD s; one pass per
-- zone and second for all its bots (positions are copied once: a bot's look is plain arithmetic)
function H.watchList(zone, t)
    H.watchCache = H.watchCache or {}
    -- (2026-12-13, the first run: 0.9 ms a look) a monster that never aggroes is known as such for good
    -- (one id lookup), and the list is made every 2 s
    H.watchQuiet = H.watchQuiet or {}
    local quiet = H.watchQuiet
    local zid = zone:getID()
    local c = H.watchCache[zid]
    if c and t - c.at < 2 then
        return c.list
    end

    local c0 = os.clock()
    local prev = c and c.pos or {}
    local list, pos = {}, {}
    for _, m in ipairs(mobsOf(zone)) do
        local ok, e = pcall(function()
            local mid = m:getID()
            if quiet[mid] then
                return nil
            end

            local i = senses.info(m)
            if i and (not i.aggressive or i.noAggro) then
                quiet[mid] = true
                return nil
            end

            if not i or not m:isAlive() or m:getTarget() ~= nil or m:isEngaged() or not isEnemy(m) then
                return nil
            end

            local p = m:getPos()
            return { m = m, id = mid, x = p.x, y = p.y, z = p.z }
        end)
        if ok and e then
            local last = prev[e.id]
            local dt = last and (t - last.at) or 0
            if dt > 0 and dt <= 3 then
                e.ax, e.az = e.x + (e.x - last.x) / dt * H.WATCH_AHEAD, e.z + (e.z - last.z) / dt * H.WATCH_AHEAD
            else
                e.ax, e.az = e.x, e.z
            end

            pos[e.id] = (last and dt == 0) and last or { x = e.x, z = e.z, at = t }
            list[#list + 1] = e
        end
    end

    H.watchCache[zid] = { at = t, list = list, pos = pos }
    if H.watchStats then
        H.watchStats.lists = (H.watchStats.lists or 0) + (os.clock() - c0)
    end

    return list
end

-- a quiet spot 15-30 yalms from `center`, away from `threat` (straight away, else turned up to 110 degrees), on the
-- walking map, that can be walked to, where no aggressive monster would notice the bot (`strict`: none at all, even
-- one that checks "too weak": the bot will sit there)
function H.dodgeSpot(bot, center, threat, probe, strict, t, linkTarget, linkMobs)
    local zone = bot:getZone()
    local tp = threat:getPos()
    local dx, dz = center.x - tp.x, center.z - tp.z
    local len = math.sqrt(dx * dx + dz * dz)
    if len < 0.5 then
        dx, dz, len = 1, 0, 1
    end

    local base = math.atan2(dz / len, dx / len)
    local near = {}
    for _, e in ipairs(H.watchList(zone, t)) do
        if d2(e, center) <= 75 * 75 then
            near[#near + 1] = e.m
        end
    end

    local here = d2(center, tp)
    for _, dist in ipairs({ 15, 20, 25, 30 }) do
        -- (walking a pull around kin standing toward camp: sideways first, not back where it came from)
        for _, turn in ipairs(linkTarget and { 110, -110, 70, -70, 35, -35, 0 } or { 0, 35, -35, 70, -70, 110, -110 }) do
            local a = base + math.rad(turn)
            local q = groundPoint(zone, { x = center.x + math.cos(a) * dist, y = center.y, z = center.z + math.sin(a) * dist })
            if q and d2(q, tp) > here + 100 then
                local okW, w = pcall(senses.watchers, q, near, (not strict) and probe or nil, nil, 5)
                -- (a pull walked around kin: no kin of the pulled monster would link there either)
                if okW and #w == 0 and linkTarget then
                    local okL, ls = pcall(senses.linkers, linkTarget, linkMobs, q)
                    okW = okL and #ls == 0
                end

                if okW and #w == 0 then
                    local okR, reach = pcall(function()
                        return zone:canReach(center, q)
                    end)
                    if not okR or reach ~= false then
                        return { x = q.x, y = q.y, z = q.z }, dist
                    end
                end
            end
        end
    end

    return nil
end

-- the aggressive monster that would notice `bot` around `center` soonest (in range now, or where it walks in
-- WATCH_AHEAD s), `spread` yalms of room; skipId: the monster it fights or pulls. Nil when none.
function H.watchThreat(bot, center, probe, resting, spread, skipId, t)
    local best, bestGap, how, bestNow
    for _, e in ipairs(H.watchList(bot:getZone(), t)) do
        local dNow2 = d2(e, center)
        if dNow2 <= H.WATCH_LOOK * H.WATCH_LOOK and e.id ~= skipId then
            local dNow = math.sqrt(dNow2)
            local dAhead = math.sqrt((e.ax - center.x) ^ 2 + (e.az - center.z) ^ 2)
            local dMin = math.min(dNow, dAhead)
            -- (the server calls below only for one that could be in range at all: its widest notice, or low HP's 20)
            if dMin - math.max(senses.noticeRange(senses.info(e.m)), 20) - spread <= 0 then
                local okA, aggro = pcall(senses.aggroesOn, e.m, probe)
                local okR, r, kind = false, 0, nil
                if okA and (aggro or resting) then
                    okR, r, kind = pcall(senses.reachOn, e.m, bot)
                end

                local gap = okR and r and r > 0 and dMin - r - spread or nil
                if gap and gap <= 0 and (not best or gap < bestGap) then
                    best, bestGap, how, bestNow = e.m, gap, kind, dNow
                end
            end
        end
    end

    return best, how, bestNow
end

-- (2026-12-13, Anil: "each individual bot should run it while they are on the way/outside the camp, including when a
-- puller is pulling") away from its camp (on its way there, back from a Home Point, a member catching up) or out
-- pulling and bringing the monster back, a bot watches around itself: an aggressive monster about to notice it (not
-- the one it pulls), it walks a detour to a quiet spot 15-30 yalms aside, away from that one, then goes on (its walk
-- planned anew from there). Not while it fights where it stands (the camp watch drags those fights).
function H.travelLook(bot, h, t, w)
    if (bot:isEngaged() and not h.pullPhase) or t < (h.detourAt or 0) then
        return false
    end

    local me = bot:getPos()
    -- (2026-12-13, Anil: bot pullers should avoid "potential links on the way too") bringing its monster back: a kin of
    -- it that would link (bots_senses S.linkers: its link group, each one's link radius) where the fight goes next (here,
    -- 6 and 12 yalms on toward camp): the monster is walked around it first, to a spot no kin and no aggressive monster
    -- covers. Only the monsters within 60 yalms are looked at.
    local target = h.pullPhase == 'back' and h.camp and h.target and GetMobByID(h.target) or nil
    if target and target:isAlive() then
        local near = {}
        for _, m in ipairs(mobsOf(bot:getZone())) do
            local okP, p = pcall(function()
                return m:getPos()
            end)
            if okP and p and d2(p, me) <= 60 * 60 then
                near[#near + 1] = m
            end
        end

        local dx, dz = h.camp.x - me.x, h.camp.z - me.z
        local len = math.max(0.1, math.sqrt(dx * dx + dz * dz))
        local kin = nil
        for _, ahead in ipairs({ 0, 6, 12 }) do
            local k = math.min(ahead, len)
            local okL, ls = pcall(senses.linkers, target, near, { x = me.x + dx / len * k, y = me.y, z = me.z + dz / len * k })
            if okL and ls and ls[1] then
                kin = ls[1]
                break
            end
        end

        if kin then
            local step, dist = H.dodgeSpot(bot, me, kin, bot, false, t, target, near)
            if step then
                step.untilT = t + 12
                h.detour, h.detourSent, h.detourAt = step, step, t + 14
                w.linkDetours = (w.linkDetours or 0) + 1
                print(string.format('[bots] %s walks %s %d yalms aside: %s Lv%d would link (%d yalms off)', bot:getName(),
                    target:getName(), dist, kin:getName(), kin:getMainLvl(), math.floor(math.sqrt(d2(kin:getPos(), me)))))
                H.moveTo(bot:getID(), step.x, step.y, step.z)
                return true
            end
        end
    end

    local best, how, bestNow = H.watchThreat(bot, me, bot, false, 4, h.pullPhase and h.target or nil, t)
    if not best then
        return false
    end

    local step, dist = H.dodgeSpot(bot, me, best, bot, false, t)
    if not step then
        return false
    end

    step.untilT = t + 12
    h.detour, h.detourSent, h.detourAt = step, step, t + 20 -- (one detour, then on its way at least 8 s)
    w.detours = (w.detours or 0) + 1
    print(string.format('[bots] %s walks %d yalms aside%s: %s Lv%d comes its way (%s, %d yalms off)', bot:getName(), dist,
        h.pullPhase and ' on its pull' or ' on its way', best:getName(), best:getMainLvl(), how or '?', math.floor(bestNow)))
    H.moveTo(bot:getID(), step.x, step.y, step.z)
    return true
end

-- true when it took the turn (a walk away between two fights)
function H.aggroWatch(bot, h, party, t, memberOf)
    local id = bot:getID()
    -- on a detour around a monster (H.travelLook): there first, then on its way again (its walk planned anew)
    if h.detour then
        if t < h.detour.untilT and d2(bot:getPos(), h.detour) > 3 * 3 then
            if h.detourSent ~= h.detour or not BotIsMoving(id) then
                h.detourSent = h.detour
                H.moveTo(id, h.detour.x, h.detour.y, h.detour.z)
            end

            return true
        end

        h.detour, h.detourSent, h.safeWalk, h.safeWalkAt = nil, nil, nil, 0
    end

    -- on its way to the spot it stepped to: nothing else (no sitting down halfway), until it is there
    if h.dodgeWalk then
        if h.phase ~= 'fight' and t < (h.dodgeAt or 0) and d2(bot:getPos(), h.camp) > 3 * 3 then
            if not BotIsMoving(id) then
                H.moveTo(id, h.camp.x, h.camp.y, h.camp.z)
            end

            return true
        end

        h.dodgeWalk = nil
    end

    local camp, zoneId = h.camp, h.zone
    if memberOf then
        camp, zoneId = memberOf.camp, memberOf.zone
    end

    if not senses or H.AGGRO_WATCH == false or (H.AB and not H.AB.on('AGGRO_WATCH', bot)) or not camp or bot:getZoneID() ~= zoneId or t < (h.watchAt or 0) then
        return false
    end

    h.watchAt = t + 1
    -- what it costs, in the log every 5 minutes (os.clock: the server's CPU time)
    local w = H.watchStats or { since = t, looks = 0, steps = 0, drags = 0, cpu = 0 }
    H.watchStats = w
    if t - w.since >= 300 then
        print(string.format('[bots] aggro watch: %d looks, %d steps away, %d fights dragged, %d detours on the way, %d pulls walked around kin in %d s, %.0f ms spent (%.0f ms of it on monster lists)',
            w.looks, w.steps, w.drags, w.detours or 0, w.linkDetours or 0, t - w.since, w.cpu * 1000, (w.lists or 0) * 1000))
        w.since, w.looks, w.steps, w.drags, w.detours, w.linkDetours, w.cpu, w.lists = t, 0, 0, 0, 0, 0, 0, 0
    end

    local c0 = os.clock()
    local ok, took = false, false
    if memberOf then
        -- a member: at its party's camp the leader watches for it; away from it (on its way there, back from a Home
        -- Point, catching up) it watches around itself
        if not bot:isEngaged() and d2(bot:getPos(), camp) > 25 * 25 then
            ok, took = pcall(H.travelLook, bot, h, t, w)
        end
    else
        ok, took = pcall(H.aggroLook, bot, h, party, t, w)
    end

    w.looks, w.cpu = w.looks + 1, w.cpu + (os.clock() - c0)
    return ok and took == true
end

function H.aggroLook(bot, h, party, t, w)
    local id = bot:getID()
    -- out to pull or bringing it back: it watches around itself on the way (H.travelLook)
    if h.pullPhase then
        return H.travelLook(bot, h, t, w)
    end

    -- (just stepped: it gets there first)
    if t < (h.dodgeAt or 0) then
        return false
    end

    local solo = #party <= 1
    local me = bot:getPos()
    local target = h.phase == 'fight' and h.target and GetMobByID(h.target) or nil
    if target and not target:isAlive() then
        return false
    end

    -- alone: where it stands, in a fight or within 25 yalms of its camp; a party: its camp, once the leader is there.
    -- Farther from its camp (on its way there): it watches around itself (H.travelLook)
    if (not solo or not target) and d2(me, h.camp) > 25 * 25 then
        return H.travelLook(bot, h, t, w)
    end

    local center = solo and me or h.camp
    local resting = h.phase == 'rest'
    local probe = solo and bot or (senses.probe(party) or bot)
    local spread = solo and 4 or 8 -- (yalms: a bot is no point, a party stands around its camp)
    local best, how, bestNow = H.watchThreat(bot, center, probe, resting, spread, target and target:getID(), t)

    if not best then
        return false
    end

    local who = solo and bot:getName() or string.format("%s's party", bot:getName())
    if target then
        local okH, holder = pcall(function()
            return target:getTarget()
        end)
        local hs = okH and holder and state and state[holder:getID()] and state[holder:getID()].hunt
        h.dodgeDrags = h.dodgeDrags or {}
        if not hs or target:getHPP() <= 30 or (h.dodgeDrags[h.target] or 0) >= 2 then
            return false
        end

        local step, dist = H.dodgeSpot(bot, center, best, probe, false, t)
        if not step then
            return false
        end

        h.dodgeDrags[h.target] = (h.dodgeDrags[h.target] or 0) + 1
        w.drags = w.drags + 1
        h.camp, h.dodgeAt = step, t + 8
        hs.dragTo, hs.dragUntil = step, t + 20
        print(string.format('[bots] %s drags its fight with %s %d yalms away: %s Lv%d comes its way (%s, %d yalms off)', who,
            target:getName(), dist, best:getName(), best:getMainLvl(), how or '?', math.floor(bestNow)))
        return false -- (the fight goes on: fightTurn walks it there)
    end

    local step, dist = H.dodgeSpot(bot, center, best, probe, resting or solo, t)
    if not step then
        return false
    end

    print(string.format('[bots] %s steps %d yalms away%s: %s Lv%d comes its way (%s, %d yalms off)', who, dist,
        resting and ' from its rest' or '', best:getName(), best:getMainLvl(), how or '?', math.floor(bestNow)))
    h.camp, h.phase, h.safeWalk, h.safeWalkAt, h.directTo = step, 'find', nil, 0, step
    h.campMovedAt, h.dodgeAt, h.dodgeWalk = t - CAMP_MOVE_WAIT + H.STEP_WAIT, t + 15, true
    w.steps = w.steps + 1
    BotHeal(id, false)
    H.moveTo(id, step.x, step.y, step.z)
    return true
end

-----------------------------------
-- (2026-12-13, Anil: "perhaps a problem is, when those parties get aggro, they don't fight back against adds?") The 122
-- party deaths of 12:55-15:26 said they do fight back: a member stood fighting beside 99 of the fallen. But 99 fell to
-- adds 3-8 levels over the party's weakest member (Valkurm and Buburimu goblins), and in 70 the nearest healer had
-- under 15 pct MP. No sleep yet at Lv13-15 (Sleep: BLM 20, RDM 25), but Bind (BLM 7, RDM 11). Anil chose "bind and run":
--  * an add STRONG_ADD levels or more over the weakest member is bound when no sleep is at hand (bots_sleep.lua) and
--    left alone while the party fights its target;
--  * bound and close to the fight: the party walks its fight away from it (H.bindDrag), out of its reach;
--  * the target down and a strong add still on the party: fought, as before, while a healer has MP and it is under
--    RUN_OVER levels over the weakest; else the party binds it and runs while it is held (H.runTurn): off to a camp in
--    another zone of its band, put there at once as on a cave leave (on foot a party never gets away: a monster on
--    someone runs at 2.5 times its speed, map.MOB_RUN_SPEED_MULTIPLIER). Not held within BIND_WAIT s: fought.
-- Pulls around an aggressive monster STRONG_ADD levels over the weakest are passed over (H.strongDetour).
-----------------------------------
H.STRONG_ADD = 3  -- levels over the weakest member
H.RUN_OVER   = 5  -- levels over the weakest: a bound add this strong is never fought, the party runs
H.DRY_MP     = 30 -- pct MP: no healer standing above this, a strong add is not fought
H.BIND_CLEAR = 12 -- yalms: a bound add this close to the party's target, the fight walks away from it
H.BIND_WAIT  = 6  -- seconds the party waits for its Bind before it runs without it

-- (2026-12-14, A/B experiments: bots_ab.lua) groups A/B by party leader; bots_hunt_config.lua BIND_RUN = 'A' turns
-- bind and run on for group A only (true/false: all). No new file-level local: the main chunk is at the 200-local limit.
H.AB = (function()
    local okAB, AB = pcall(require, 'modules/custom/lua/bots_ab')
    if okAB and type(AB) == 'table' then
        return AB
    end

    print('[bots] experiments off: ' .. tostring(AB))
    return nil
end)()

-- is bind and run on for this bot's party (BIND_RUN switch, by its group)
function H.bindRunOn(bot)
    return not H.AB or H.AB.on('BIND_RUN', bot)
end

-- ', group A' or '' for a log line
function H.abTag(bot)
    if not H.AB then
        return ''
    end

    local ok, tag = pcall(H.AB.tag, bot)
    return ok and tag or ''
end

-- the level of the party's weakest standing member, and the best MP (pct) among its healers standing here (nil: none)
function H.partyShape(bot, party)
    local probe = senses and senses.probe(party) or bot
    local mp
    for _, m in ipairs(party) do
        local ok, v = pcall(function()
            return m:isAlive() and m:getZoneID() == bot:getZoneID() and HEALERS[jobOf(m)] and m:getMPP() or nil
        end)
        if ok and type(v) == 'number' and (not mp or v > mp) then
            mp = v
        end
    end

    return probe:getMainLvl(), mp
end

-- the aggressive monsters STRONG_ADD levels or more over the weakest member by the straight way from `from` to the
-- target (the ones a detour went around): a pull with any of them is passed over
function H.strongDetour(target, mobs, from, probe)
    local out = {}
    local ok, _, adds = pcall(senses.pullRisk, target, mobs, from, probe, nil)
    for _, m in ipairs(ok and adds or {}) do
        if m:getMainLvl() >= probe:getMainLvl() + H.STRONG_ADD then
            out[#out + 1] = m
        end
    end

    return out
end

-- in a fight: a strong add bound close to the party's target, the camp steps away from it and the one the target is
-- on walks it there (as H.chainWatch does). Twice a fight at most.
function H.bindDrag(bot, h, party, target, t)
    if not sleeper or not senses or not h.cc or #party < 2 or not h.camp or t < (h.bindDragAt or 0) or not H.bindRunOn(bot) then
        return false
    end

    h.bindDragAt = t + 2
    local tid = target:getID()
    h.bindDrags = h.bindDrags or {}
    if (h.bindDrags[tid] or 0) >= 2 then
        return false
    end

    local probe = senses.probe(party) or bot
    local plvl = probe:getMainLvl()
    local tp = target:getPos()
    for addId, c in pairs(h.cc) do
        local add = c.kind == 'bind' and addId ~= tid and GetMobByID(addId) or nil
        if
            add and add:isAlive() and add:getMainLvl() >= plvl + H.STRONG_ADD and sleeper.held(h, add, t) and
            d2(add:getPos(), tp) <= H.BIND_CLEAR * H.BIND_CLEAR
        then
            local step = H.stepAside(bot, h, add, probe, plvl, H.STRONG_ADD)
            if not step then
                return false
            end

            h.bindDrags[tid] = (h.bindDrags[tid] or 0) + 1
            h.camp = step
            local okH, holder = pcall(function()
                return target:getTarget()
            end)
            local hs = okH and holder and state and state[holder:getID()] and state[holder:getID()].hunt
            if hs then
                hs.dragTo, hs.dragUntil = step, t + 20
            end

            print(string.format("[bots] %s's party walks its fight with %s away from %s Lv%d (bound; its weakest is Lv%d)",
                bot:getName(), target:getName(), add:getName(), add:getMainLvl(), plvl))
            return true
        end
    end

    return false
end

-- out of a fight (its target down): a strong add on the party that it cannot carry (no healer with MP, or RUN_OVER
-- over the weakest) is bound, and once it is held the party runs. True when the turn is taken (binding or gone).
function H.runTurn(bot, st, h, party, t)
    if not sleeper or t < (h.runAt or 0) then
        return false
    end

    if not H.bindRunOn(bot) then
        h.runFrom, h.runUntil = nil, nil -- (2026-12-14: switched off for its group)
        return false
    end

    -- (2026-12-14, Thorulag in Buburimu) only the party's own leader runs: a second bot holding a stale lead ran on its
    -- own to another camp and died walking back to the others
    local lead = bot:getPartyLeader()
    if not lead or lead:getID() ~= bot:getID() then
        return false
    end

    h.runAt = t + 1
    local plvl, mp = H.partyShape(bot, party)
    local strong
    for _, m in ipairs(foesOnParty(bot, party)) do
        if m:getMainLvl() >= plvl + H.STRONG_ADD and (not strong or m:getMainLvl() > strong:getMainLvl()) then
            strong = m
        end
    end

    if not strong then
        h.runFrom, h.runUntil = nil, nil
        return false
    end

    local dry = mp == nil or mp < H.DRY_MP
    if not dry and strong:getMainLvl() < plvl + H.RUN_OVER then
        return false -- (a healer with MP, and not far too strong: the party fights it, as before)
    end

    -- a new one to run from: H.BIND_WAIT s for a Bind (nobody hits it meanwhile: heldAdd). Nobody can bind it, or the
    -- Bind does not land in time: the party runs all the same (the move is instant, a Bind only buys the cast time)
    if h.runFrom ~= strong:getID() then
        h.runFrom, h.runUntil = strong:getID(), t + H.BIND_WAIT
    end

    local held = sleeper.sleepLeft(strong) > 0
    if not held and t < h.runUntil then
        local trying = sleeper.hold(h, party, strong, t, function(line)
            print('[bots] ' .. line)
        end, function()
            return true
        end)
        if trying then
            return true
        end
    end

    local lvl = math.min(bot:getMainLvl(), h.huntLvl or 99)
    local zoneId, newCamp = H.partyCamp(lvl, #party, senses and senses.probe(party), bot:getZoneID())
    if not zoneId then
        return false
    end

    if h.target then
        claimed[h.target] = nil
    end

    for _, m in ipairs(party) do
        if m:isEngaged() then
            BotAttackOff(m:getID())
        end
    end

    local why = string.format("%s's party runs from %s Lv%d (%s; its weakest is Lv%d, healer MP %s)", bot:getName(),
        strong:getName(), strong:getMainLvl(), held and 'held' or 'not bound', plvl, mp and tostring(mp) or 'none')
    h.runFrom, h.runUntil = nil, nil
    H.moveParty(bot, h, party, zoneId, newCamp, why)
    -- the living members go with it, beside the new camp (left behind, each walked back alone)
    for i, m in ipairs(party) do
        if m:getID() ~= bot:getID() and not m:isDead() then
            BotStop(m:getID())
            local g = grounded(GetZone(zoneId), { x = newCamp.x + i, y = newCamp.y, z = newCamp.z + 1 })
            m:setPos(g.x, g.y, g.z, 0, zoneId)
        end
    end
    if needsRest(bot, party) then
        h.phase, h.restSince = 'rest', nil -- (it ran with its healer dry: a rest first at the new camp)
    end

    return true
end

-- (2026-12-14, Anil: "make bots camp nms ... there should be a purpose behind it") goal-driven NM camps, bots_nm.lua.
-- What it needs from here goes on H (no new file-level local: the main chunk is at LuaJIT's 200-local limit).
H.freeMob, H.claimed, H.grounded, H.prepare = freeMob, claimed, grounded, prepare
H.stateOf = function(id)
    return state and state[id]
end
H.NM = (function()
    local okN, N = pcall(require, 'modules/custom/lua/bots_nm')
    if okN and type(N) == 'table' and N.setup then
        N.setup(H)
        return N
    end

    print('[bots] nm camps off: ' .. tostring(N))
    return nil
end)()

pcall(H.applyTuning, true)

return H
