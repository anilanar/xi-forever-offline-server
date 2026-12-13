-----------------------------------
-- Bot coach role recipes (written for Anil, 2026-12-13, coach v2). The coach no longer writes rules from scratch: it gives
-- each bot of your party a ROLE (main tank, off tank, healer, backup healer, nuker, debuffer, melee, ranged) and tunes a
-- few numbers of that role (cure thresholds, MP floors, weapon skill TP). This file turns role + job + numbers into the
-- Rule Set, from Anil's hand-tuned squad sets (5 Aragorn Tank, 6 Gimli Off Tank, 7 Gandalf Healer, 8 Galadriel Debuff,
-- 9 Sauron Nuker), and checks the result: every healer cures the whole party (not only the tank), only tanks provoke,
-- Cure II only at low HP, no weapon skills on a White Mage.
-- After the role's own rules come the job's Stock rules that the role does not replace (Haste, Refresh, -na spells,
-- the job's abilities), so a role works for any job that can do it.
-- No globals; bots_coach.lua requires it. Never put a percent sign in a print here.
-----------------------------------
local K = {}

K.ROLES = { 'MAIN_TANK', 'OFF_TANK', 'HEALER', 'BACKUP_HEALER', 'NUKER', 'DEBUFFER', 'MELEE', 'RANGED' }

K.ROLE_TEXT =
{
    MAIN_TANK     = 'holds hate on the monster the party fights: Provoke (WAR main or sub), Flash (PLD), Utsusemi (NIN)',
    OFF_TANK      = 'fights as melee, takes adds off the party and provokes the monster off mages, healers and anyone low',
    HEALER        = 'the main healer: cures the tank early and anyone who drops, Cure II only when someone is low',
    BACKUP_HEALER = 'second healer: cures anyone (the off tank too) a bit later than the main healer, keeps MP for that, then debuffs',
    NUKER         = 'magic damage: bursts skillchains, nukes only once the tank holds the monster, watches MP',
    DEBUFFER      = 'enfeebles the monster (Dia, Slow, Paralyze, Blind, Silence), bursts, emergency Cure II if it has it',
    MELEE         = 'damage dealer: weapon skills and skillchains, its job abilities, no Provoke',
    RANGED        = 'ranged damage dealer (RNG, COR): ranged attacks, weapon skills, no Provoke',
}

-- the party role (the SQUAD_PROLE_<id> value the Gambits targets read, squad_jobs.lua J.ROLE / J.MULTI_BASE): 1 tank,
-- 2 melee, 3 mage, 4 ranged, 16 + mask for several (4 mage + 16 healer = 36)
K.PARTY_ROLE =
{
    MAIN_TANK = 1, OFF_TANK = 2, HEALER = 36, BACKUP_HEALER = 36, NUKER = 3, DEBUFFER = 3, MELEE = 2, RANGED = 4,
}

-- the numbers Claude may tune per role: { key, default, low, high, what }. "0 = off" where low is 0.
K.PARAMS =
{
    MAIN_TANK =
    {
        { 'DEFEND_AT', 75, 0, 95, 'Defender (WAR) / Sentinel (PLD) when its own HP pct is below this; 0 = never' },
        { 'SELF_CURE_AT', 50, 0, 90, 'cures itself (PLD, or a /WHM /RDM sub) below this HP pct; 0 = never' },
        { 'WS_TP', 1500, 1000, 3000, 'weapon skill at this TP when no skillchain can be closed' },
    },
    OFF_TANK =
    {
        { 'ADDS', 1, 0, 1, '1 = provokes adds off the party' },
        { 'GUARD_MAGES', 1, 0, 1, '1 = provokes the monster off mages and healers' },
        { 'RESCUE_AT', 50, 0, 90, 'provokes the monster off any non-tank below this HP pct; 0 = never' },
        { 'WS_TP', 1000, 1000, 3000, 'weapon skill at this TP when no skillchain can be closed' },
        { 'BERSERK', 1, 0, 1, '1 = Berserk, but only while it does not hold hate' },
    },
    HEALER =
    {
        { 'TANK_CURE_AT', 85, 40, 95, 'Cure on the member the monster attacks below this HP pct' },
        { 'CURE_AT', 75, 40, 95, 'Cure on anyone below this HP pct' },
        { 'CURE2_AT', 35, 0, 50, 'Cure II on anyone below this HP pct; 0 = never' },
        { 'TANK_CURE2_AT', 0, 0, 50, 'Cure II on the member the monster attacks below this (a lone healer); 0 = never' },
        { 'CURAGA_AT', 50, 0, 80, 'Curaga when 3 or more are below this HP pct; 0 = never' },
        { 'SEAL_AT', 25, 0, 50, 'Divine Seal (WHM) when someone is below this HP pct; 0 = never' },
        { 'TOPUP_AT', 0, 0, 95, 'between fights, Cure anyone below this HP pct; 0 = never' },
        { 'TOPUP_MP', 50, 0, 100, '... only while its own MP pct is at least this' },
        { 'REGEN_MP', 50, 0, 101, 'Regen on the tank while its MP pct is at least this; 101 = never' },
        { 'BUFFS', 1, 0, 1, '1 = Protect / Shell on the party between fights' },
    },
    BACKUP_HEALER =
    {
        { 'CURE2_AT', 30, 0, 50, 'Cure II on anyone below this HP pct (ignores the MP floor); 0 = never' },
        { 'TANK_CURE_AT', 65, 0, 90, 'Cure on the member the monster attacks below this HP pct; 0 = never' },
        { 'CURE_AT', 60, 40, 90, 'Cure on anyone below this HP pct (covers the off tank and mages)' },
        { 'MP_FLOOR', 10, 0, 50, 'the cures above wait while its MP pct is below this' },
        { 'LATE_CURE_AT', 70, 0, 90, 'after its debuffs, Cure anyone below this HP pct while MP pct is 25 or more; 0 = never' },
        { 'TOPUP_AT', 0, 0, 95, 'between fights, Cure anyone below this HP pct; 0 = never' },
        { 'TOPUP_MP', 50, 0, 100, '... only while its own MP pct is at least this' },
        { 'DEBUFF_MP', 30, 0, 101, 'debuffs (Silence, Slow, Paralyze, Dia, Blind) while its MP pct is at least this; 101 = never' },
        { 'MB_MP', 50, 0, 101, 'magic burst while its MP pct is at least this; 101 = never' },
        { 'BUFFS', 1, 0, 1, '1 = Protect / Shell on the party between fights' },
    },
    NUKER =
    {
        { 'NUKE_MP', 40, 0, 101, 'nukes while its MP pct is at least this; 101 = never (bursts only)' },
        { 'NUKE_HPP', 85, 10, 100, 'nukes only once the monster is below this HP pct (the tank builds hate first)' },
        { 'MB_MP', 15, 0, 101, 'magic burst while its MP pct is at least this; 101 = never' },
        { 'SEAL_MP', 30, 0, 101, 'Elemental Seal on a burst while its MP pct is at least this; 101 = never' },
        { 'DOT', 1, 0, 1, '1 = Poison on the monster the tank holds (when it has it)' },
        { 'CURE2_AT', 0, 0, 50, 'emergency Cure II on anyone below this HP pct (a job with Cure II); 0 = never' },
    },
    DEBUFFER =
    {
        { 'DEBUFF_MP', 30, 0, 100, 'debuffs while its MP pct is at least this' },
        { 'SILENCE', 1, 0, 1, '1 = Silence on a monster that casts' },
        { 'MB_MP', 50, 0, 101, 'magic burst while its MP pct is at least this; 101 = never' },
        { 'CURE2_AT', 30, 0, 50, 'emergency Cure II on anyone below this HP pct (a job with Cure II); 0 = never' },
        { 'SLEEP_ADDS', 0, 0, 1, '1 = sleeps adds (only when nobody off-tanks them)' },
    },
    MELEE =
    {
        { 'WS_TP', 1500, 1000, 3000, 'weapon skill at this TP when no skillchain can be closed' },
        { 'HATE_SAFE', 1, 0, 1, '1 = Berserk and the like only while it does not hold hate' },
    },
    RANGED =
    {
        { 'WS_TP', 1000, 1000, 3000, 'weapon skill at this TP when no skillchain can be closed' },
    },
}

-- which jobs a role fits: main job, or (where a sub job is enough) the sub job
local MELEE_JOBS = { WAR = true, MNK = true, THF = true, PLD = true, DRK = true, BST = true, SAM = true, NIN = true, DRG = true,
                     BLU = true, PUP = true, BRD = true, RNG = true, COR = true, RDM = true }
local FITS =
{
    MAIN_TANK     = { main = { WAR = true, PLD = true, NIN = true }, meleeWithSub = { WAR = true, NIN = true } },
    OFF_TANK      = { main = { WAR = true, PLD = true, NIN = true }, meleeWithSub = { WAR = true } },
    HEALER        = { main = { WHM = true, RDM = true }, sub = { WHM = true } },
    BACKUP_HEALER = { main = { WHM = true, RDM = true, PLD = true }, sub = { WHM = true, RDM = true } },
    NUKER         = { main = { BLM = true, RDM = true }, sub = { BLM = true } },
    DEBUFFER      = { main = { RDM = true, WHM = true, BLM = true } },
    MELEE         = { main = MELEE_JOBS },
    RANGED        = { main = { RNG = true, COR = true } },
}

-- does the role fit this job (names like 'WAR'; sub may be '' or nil)?
function K.fits(role, job, sub)
    local f = FITS[role]
    if f == nil then
        return false
    end

    if f.main[job] then
        return true
    end

    if f.sub and sub and f.sub[sub] then
        return true
    end

    return f.meleeWithSub ~= nil and MELEE_JOBS[job] == true and sub ~= nil and f.meleeWithSub[sub] == true
end

-- the roles that fit a job, in K.ROLES order
function K.rolesFor(job, sub)
    local out = {}
    for _, role in ipairs(K.ROLES) do
        if K.fits(role, job, sub) then
            out[#out + 1] = role
        end
    end

    return out
end

-- the role a bot gets when nothing better is known (the coach starts here before Claude answers)
function K.defaultRole(job, sub)
    local byJob = { WHM = 'HEALER', RDM = 'BACKUP_HEALER', BLM = 'NUKER', PLD = 'MAIN_TANK', NIN = 'MAIN_TANK', RNG = 'RANGED',
                    COR = 'RANGED' }
    return byJob[job] or 'MELEE'
end

-- the numbers of a role: defaults, overridden by given (clamped, whole numbers). Returns params, notes about clamping.
function K.params(role, given)
    local out, notes = {}, {}
    for _, p in ipairs(K.PARAMS[role] or {}) do
        local key, default, low, high = p[1], p[2], p[3], p[4]
        local v = given and tonumber(given[key])
        if v == nil then
            v = default
        else
            v = math.floor(v + 0.5)
            if v < low or v > high then
                notes[#notes + 1] = string.format('%s %d is outside %d-%d', key, v, low, high)
                v = math.max(low, math.min(high, v))
            end
        end

        out[key] = v
    end

    return out, notes
end

-- ---------------------------------------------------------------- the role blocks (from Anil's sets 5-9)
-- A rule may carry jobs = { 'PLD', ... }: it is kept only when the bot's main or sub job is one of them (the field is
-- removed before the rule is used).
local function wsBlock(p)
    return {
        { target = 'SELF', conds = { { 'TP_GTE', 1000 }, { 'SC_AVAILABLE', of = 'ENEMY' } }, action = { 'ws', 'BEST' } },
        { target = 'SELF', conds = { { 'TP_GTE', 1000 }, { 'NOT_SC_AVAILABLE', of = 'ENEMY' }, { 'SC_PARTNER_READY' } }, action = { 'ws', 'BEST' } },
        { target = 'SELF', cond = { 'TP_GTE', p.WS_TP }, action = { 'ws', 'BEST' } },
    }
end

local BLOCKS = {}

BLOCKS.MAIN_TANK = function(p)
    local out = {
        { target = 'TARGET', cond = { 'NOT_HAS_TOP_ENMITY' }, action = { 'ja', 'PROVOKE' }, wake = true },
        { target = 'TARGET', cond = { 'NOT_HAS_TOP_ENMITY' }, action = { 'spell', 'FLASH' }, wake = true, jobs = { 'PLD' } },
        { target = 'SELF', cond = { 'NOT_STATUS', 'COPY_IMAGE' }, action = { 'family', 'UTSUSEMI' }, wake = true, jobs = { 'NIN' } },
    }
    if p.DEFEND_AT > 0 then
        out[#out + 1] = { target = 'SELF', cond = { 'HPP_LT', p.DEFEND_AT }, cond2 = { 'NOT_STATUS', 'DEFENDER' }, action = { 'ja', 'DEFENDER' }, jobs = { 'WAR' } }
        out[#out + 1] = { target = 'SELF', cond = { 'HPP_LT', p.DEFEND_AT }, cond2 = { 'NOT_STATUS', 'SENTINEL' }, action = { 'ja', 'SENTINEL' }, jobs = { 'PLD' } }
    end

    if p.SELF_CURE_AT > 0 then
        out[#out + 1] = { target = 'SELF', cond = { 'HPP_LT', p.SELF_CURE_AT }, action = { 'family', 'CURE' }, wake = true, jobs = { 'PLD', 'WHM', 'RDM' } }
    end

    for _, r in ipairs(wsBlock(p)) do
        out[#out + 1] = r
    end

    return out
end

BLOCKS.OFF_TANK = function(p)
    local out = {}
    if p.ADDS == 1 then
        out[#out + 1] = { target = 'ENEMY_ADD', cond = { 'ENEMY_COUNT', { cmp = 'AT_LEAST', count = 2 } }, action = { 'ja', 'PROVOKE' }, wake = true }
        out[#out + 1] = { target = 'ENEMY_ADD', cond = { 'ENEMY_COUNT', { cmp = 'AT_LEAST', count = 2 } }, action = { 'spell', 'FLASH' }, wake = true, jobs = { 'PLD' } }
    end

    if p.GUARD_MAGES == 1 then
        out[#out + 1] = { target = 'TARGET', conds = { { 'NOT_HAS_TOP_ENMITY' }, { 'IN_ROLE_MAGE', of = 'ENEMY_TARGET' }, { 'IN_ROLE_HEALER', of = 'ENEMY_TARGET', orPrev = true } },
                          action = { 'ja', 'PROVOKE' }, wake = true }
    end

    if p.RESCUE_AT > 0 then
        out[#out + 1] = { target = 'TARGET', conds = { { 'NOT_HAS_TOP_ENMITY' }, { 'NOT_IN_ROLE_TANK', of = 'ENEMY_TARGET' }, { 'HPP_LT', p.RESCUE_AT, of = 'ENEMY_TARGET' } },
                          action = { 'ja', 'PROVOKE' }, wake = true }
    end

    out[#out + 1] = { target = 'SELF', cond = { 'NOT_STATUS', 'COPY_IMAGE' }, action = { 'family', 'UTSUSEMI' }, jobs = { 'NIN' } }
    for _, r in ipairs(wsBlock(p)) do
        out[#out + 1] = r
    end

    if p.BERSERK == 1 then
        out[#out + 1] = { target = 'SELF', cond = { 'NOT_STATUS', 'BERSERK' }, cond2 = { 'NOT_HAS_TOP_ENMITY' }, action = { 'ja', 'BERSERK' } }
    end

    return out
end

BLOCKS.HEALER = function(p)
    local out = {}
    if p.SEAL_AT > 0 then
        out[#out + 1] = { target = 'SELF', cond = { 'PARTY_COUNT', { cmp = 'AT_LEAST', count = 1, hp_below = p.SEAL_AT } }, action = { 'ja', 'DIVINE_SEAL' }, wake = true }
    end

    if p.CURE2_AT > 0 then
        out[#out + 1] = { target = 'PARTY_LOWEST_HPP', cond = { 'HPP_LT', p.CURE2_AT }, action = { 'spell', 'CURE_II' }, wake = true }
    end

    if p.TANK_CURE2_AT > 0 then
        out[#out + 1] = { target = 'TOP_ENMITY', cond = { 'HPP_LT', p.TANK_CURE2_AT }, action = { 'spell', 'CURE_II' }, wake = true }
    end

    if p.CURAGA_AT > 0 then
        out[#out + 1] = { target = 'PARTY_LOWEST_HPP', cond = { 'HPP_LT', p.CURAGA_AT }, cond2 = { 'PARTY_COUNT', { cmp = 'AT_LEAST', count = 3, hp_below = p.CURAGA_AT } },
                          action = { 'spell', 'CURAGA' }, wake = true }
    end

    out[#out + 1] = { target = 'PARTY', conds = { { 'STATUS', 'SLEEP_I' }, { 'STATUS', 'SLEEP_II', orPrev = true }, { 'STATUS', 'LULLABY', orPrev = true } },
                      action = { 'spell', 'CURE' }, wake = true }
    out[#out + 1] = { target = 'TOP_ENMITY', cond = { 'HPP_LT', p.TANK_CURE_AT }, action = { 'spell', 'CURE' }, wake = true }
    out[#out + 1] = { target = 'PARTY_LOWEST_HPP', cond = { 'HPP_LT', p.CURE_AT }, action = { 'spell', 'CURE' }, wake = true }
    if p.TOPUP_AT > 0 then
        out[#out + 1] = { target = 'PARTY_LOWEST_HPP', conds = { { 'HPP_LT', p.TOPUP_AT }, { 'OUT_OF_COMBAT' }, { 'MPP_GTE', p.TOPUP_MP, of = 'SELF' } },
                          action = { 'spell', 'CURE' }, wake = true }
    end

    for _, na in ipairs({ { 'PARALYSIS', 'PARALYNA' }, { 'SILENCE', 'SILENA' }, { 'POISON', 'POISONA' }, { 'BLINDNESS', 'BLINDNA' } }) do
        out[#out + 1] = { target = 'PARTY', cond = { 'STATUS', na[1] }, action = { 'spell', na[2] }, wake = true, ooc = true, jobs = { 'WHM' } }
    end

    if p.REGEN_MP <= 100 then
        out[#out + 1] = { target = 'TOP_ENMITY', conds = { { 'NOT_STATUS', 'REGEN' }, { 'HPP_LT', 90 }, { 'MPP_GTE', p.REGEN_MP, of = 'SELF' } },
                          action = { 'spell', 'REGEN' }, jobs = { 'WHM' } }
    end

    if p.BUFFS == 1 then
        out[#out + 1] = { target = 'PARTY', cond = { 'NOT_STATUS', 'PROTECT' }, cond2 = { 'OUT_OF_COMBAT' }, action = { 'family', 'PROTECTRA' }, wake = true, early = true, jobs = { 'WHM' } }
        out[#out + 1] = { target = 'PARTY', cond = { 'NOT_STATUS', 'SHELL' }, cond2 = { 'OUT_OF_COMBAT' }, action = { 'family', 'SHELLRA' }, wake = true, early = true, jobs = { 'WHM' } }
        out[#out + 1] = { target = 'PARTY', cond = { 'NOT_STATUS', 'PROTECT' }, cond2 = { 'OUT_OF_COMBAT' }, action = { 'family', 'PROTECT' }, early = true, jobs = { 'RDM' } }
        out[#out + 1] = { target = 'PARTY', cond = { 'NOT_STATUS', 'SHELL' }, cond2 = { 'OUT_OF_COMBAT' }, action = { 'family', 'SHELL' }, early = true, jobs = { 'RDM' } }
    end

    return out
end

local function debuffs(p, mp, silence)
    local out = {}
    if silence then
        out[#out + 1] = { target = 'TARGET', conds = { { 'CASTING_MA' }, { 'NOT_STATUS', 'SILENCE' }, { 'MPP_GTE', mp, of = 'SELF' } }, action = { 'spell', 'SILENCE' } }
    end

    for _, d in ipairs({ { 'SLOW', 'SLOW', 40 }, { 'PARALYSIS', 'PARALYZE', 40 }, { 'DIA', 'DIA', 30 }, { 'BLINDNESS', 'BLIND', 50 } }) do
        out[#out + 1] = { target = 'TARGET', conds = { { 'NOT_STATUS', d[1] }, { 'HPP_GTE', d[3] }, { 'MPP_GTE', mp, of = 'SELF' } },
                          action = { 'family', d[2] }, retry = 60 }
    end

    return out
end

BLOCKS.BACKUP_HEALER = function(p)
    local out = {}
    local function floor(c)
        if p.MP_FLOOR > 0 then
            return { c, { 'MPP_GTE', p.MP_FLOOR, of = 'SELF' } }
        end

        return { c }
    end

    if p.CURE2_AT > 0 then
        out[#out + 1] = { target = 'PARTY_LOWEST_HPP', cond = { 'HPP_LT', p.CURE2_AT }, action = { 'spell', 'CURE_II' }, wake = true }
    end

    if p.TANK_CURE_AT > 0 then
        out[#out + 1] = { target = 'TOP_ENMITY', conds = floor({ 'HPP_LT', p.TANK_CURE_AT }), action = { 'spell', 'CURE' }, wake = true }
    end

    out[#out + 1] = { target = 'PARTY_LOWEST_HPP', conds = floor({ 'HPP_LT', p.CURE_AT }), action = { 'spell', 'CURE' }, wake = true }
    if p.TOPUP_AT > 0 then
        out[#out + 1] = { target = 'PARTY_LOWEST_HPP', conds = { { 'HPP_LT', p.TOPUP_AT }, { 'OUT_OF_COMBAT' }, { 'MPP_GTE', p.TOPUP_MP, of = 'SELF' } },
                          action = { 'spell', 'CURE' }, wake = true }
    end

    if p.MB_MP <= 100 then
        out[#out + 1] = { target = 'TARGET', conds = { { 'MB_AVAILABLE' }, { 'MPP_GTE', p.MB_MP, of = 'SELF' } }, action = { 'burstcap', 5 } }
    end

    if p.DEBUFF_MP <= 100 then
        for _, r in ipairs(debuffs(p, p.DEBUFF_MP, true)) do
            out[#out + 1] = r
        end
    end

    if p.LATE_CURE_AT > 0 then
        out[#out + 1] = { target = 'PARTY_LOWEST_HPP', conds = { { 'HPP_LT', p.LATE_CURE_AT }, { 'MPP_GTE', 25, of = 'SELF' } }, action = { 'spell', 'CURE' } }
    end

    if p.BUFFS == 1 then
        out[#out + 1] = { target = 'PARTY', cond = { 'NOT_STATUS', 'PROTECT' }, cond2 = { 'OUT_OF_COMBAT' }, action = { 'family', 'PROTECT' }, early = true, jobs = { 'RDM', 'PLD' } }
        out[#out + 1] = { target = 'PARTY', cond = { 'NOT_STATUS', 'SHELL' }, cond2 = { 'OUT_OF_COMBAT' }, action = { 'family', 'SHELL' }, early = true, jobs = { 'RDM' } }
        out[#out + 1] = { target = 'PARTY', cond = { 'NOT_STATUS', 'PROTECT' }, cond2 = { 'OUT_OF_COMBAT' }, action = { 'family', 'PROTECTRA' }, early = true, jobs = { 'WHM' } }
        out[#out + 1] = { target = 'PARTY', cond = { 'NOT_STATUS', 'SHELL' }, cond2 = { 'OUT_OF_COMBAT' }, action = { 'family', 'SHELLRA' }, early = true, jobs = { 'WHM' } }
    end

    return out
end

BLOCKS.NUKER = function(p)
    local out = {}
    if p.CURE2_AT > 0 then
        out[#out + 1] = { target = 'PARTY_LOWEST_HPP', cond = { 'HPP_LT', p.CURE2_AT }, action = { 'spell', 'CURE_II' }, wake = true }
    end

    if p.SEAL_MP <= 100 and p.MB_MP <= 100 then
        out[#out + 1] = { target = 'SELF', conds = { { 'MB_AVAILABLE', of = 'ENEMY' }, { 'MPP_GTE', p.SEAL_MP } }, action = { 'ja', 'ELEMENTAL_SEAL' } }
    end

    if p.MB_MP <= 100 then
        out[#out + 1] = { target = 'TARGET', conds = { { 'MB_AVAILABLE' }, { 'MPP_GTE', p.MB_MP, of = 'SELF' } }, action = { 'burst' } }
    end

    if p.DOT == 1 then
        out[#out + 1] = { target = 'TARGET', conds = { { 'IN_ROLE_TANK', of = 'ENEMY_TARGET' }, { 'NOT_STATUS', 'POISON' }, { 'HPP_GTE', 50 }, { 'MPP_GTE', 50, of = 'SELF' } },
                          action = { 'spell', 'POISON' }, retry = 60, jobs = { 'BLM' } }
    end

    if p.NUKE_MP <= 100 then
        out[#out + 1] = { target = 'TARGET', conds = { { 'IN_ROLE_TANK', of = 'ENEMY_TARGET' }, { 'NOT_SC_AVAILABLE' }, { 'HPP_LT', p.NUKE_HPP }, { 'MPP_GTE', p.NUKE_MP, of = 'SELF' } },
                          action = { 'nuke' }, retry = 10 }
    end

    return out
end

BLOCKS.DEBUFFER = function(p)
    local out = {}
    if p.CURE2_AT > 0 then
        out[#out + 1] = { target = 'PARTY_LOWEST_HPP', cond = { 'HPP_LT', p.CURE2_AT }, action = { 'spell', 'CURE_II' }, wake = true }
    end

    if p.MB_MP <= 100 then
        out[#out + 1] = { target = 'TARGET', conds = { { 'MB_AVAILABLE' }, { 'MPP_GTE', p.MB_MP, of = 'SELF' } }, action = { 'burstcap', 5 } }
    end

    if p.SLEEP_ADDS == 1 then
        out[#out + 1] = { target = 'ENEMY_ADD', conds = { { 'NOT_STATUS', 'SLEEP_I' }, { 'NOT_IMMUNE_TO', { immunity = 'SLEEP' }, of = 'ENEMY' }, { 'MPP_GTE', 15, of = 'SELF' } },
                          action = { 'family', 'SLEEP' }, retry = 20 }
    end

    for _, r in ipairs(debuffs(p, p.DEBUFF_MP, p.SILENCE == 1)) do
        out[#out + 1] = r
    end

    return out
end

BLOCKS.MELEE = function(p)
    return wsBlock(p)
end

BLOCKS.RANGED = function(p)
    local out = wsBlock(p)
    out[#out + 1] = { target = 'TARGET', cond = { 'ALWAYS' }, action = { 'ranged' } }
    return out
end

-- ---------------------------------------------------------------- what of the job's Stock rules the role keeps
local CURE_SPELLS = { CURE = true, CURE_II = true, CURE_III = true, CURE_IV = true, CURE_V = true, CURAGA = true, CURAGA_II = true,
                      CURAGA_III = true }
local HATE_JA = { BERSERK = true, AGGRESSOR = true, WARCRY = true }

local function actionKey(r)
    local a = type(r.action) == 'table' and r.action or {}
    return string.format('%s/%s', tostring(a[1]), tostring(a[2]))
end

-- is this rule a cure (any cure spell, the Cure family, curefit)?
function K.isCure(r)
    local a = type(r.action) == 'table' and r.action or {}
    return (a[1] == 'spell' and CURE_SPELLS[a[2]] == true) or (a[1] == 'family' and (a[2] == 'CURE' or a[2] == 'CURAGA'))
        or a[1] == 'curefit'
end

local HEALS = { HEALER = true, BACKUP_HEALER = true }
local OWN_WS = { MAIN_TANK = true, OFF_TANK = true, MELEE = true, RANGED = true }
local OWN_MAGIC = { HEALER = true, BACKUP_HEALER = true, NUKER = true, DEBUFFER = true }

local function keepStock(role, job, r, have)
    local a = type(r.action) == 'table' and r.action or {}
    if have[actionKey(r)] then
        return false
    end

    if a[1] == 'ja' and a[2] == 'PROVOKE' then
        return false
    end

    if a[1] == 'ws' and (OWN_WS[role] or job == 'WHM') then
        return false
    end

    if HEALS[role] and K.isCure(r) then
        return false
    end

    if OWN_MAGIC[role] and (a[1] == 'nuke' or a[1] == 'burst' or a[1] == 'burstcap' or (a[1] == 'ja' and a[2] == 'ELEMENTAL_SEAL')) then
        return false
    end

    if role == 'MAIN_TANK' and a[1] == 'ja' and (a[2] == 'BERSERK' or a[2] == 'AGGRESSOR') then
        return false
    end

    return true
end

-- a Stock rule that raises hate gets "while it does not hold hate" (off tank, melee that keeps hate safe)
local function hateSafe(r)
    local a = r.action
    if not (a[1] == 'ja' and HATE_JA[a[2]]) then
        return r
    end

    if r.conds then
        if #r.conds < 4 then
            r.conds[#r.conds + 1] = { 'NOT_HAS_TOP_ENMITY' }
        end
    elseif r.cond2 == nil then
        r.cond2 = { 'NOT_HAS_TOP_ENMITY' }
    elseif r.cond then
        r.conds, r.cond, r.cond2 = { r.cond, r.cond2, { 'NOT_HAS_TOP_ENMITY' } }, nil, nil
    end

    return r
end

local function copy(v)
    if type(v) ~= 'table' then
        return v
    end

    local out = {}
    for k, x in pairs(v) do
        out[k] = copy(x)
    end

    return out
end

-- The rules of a role for a bot: role block (filtered to its jobs) + the Stock rules it keeps. R = squad_rulesets.lua,
-- m = { job = id, level, subJob = id, subLevel }. Returns rules (ids k1.., usable at its level), dropped count.
function K.build(R, role, m, params)
    local job, sub = R.jobName(m.job), (m.subJob or 0) ~= 0 and R.jobName(m.subJob) or ''
    local p = K.params(role, params)
    local rules, have = {}, {}
    for _, r in ipairs(BLOCKS[role](p)) do
        local keep = r.jobs == nil
        for _, j in ipairs(r.jobs or {}) do
            keep = keep or j == job or j == sub
        end

        r.jobs = nil
        if keep then
            rules[#rules + 1] = r
            have[actionKey(r)] = true
        end
    end

    local stock = R.stockSet(m.job)
    for _, r in ipairs(stock and stock.rules or {}) do
        if r.on ~= false and keepStock(role, job, r, have) then
            local mine = copy(r)
            if (role == 'OFF_TANK' and p.BERSERK == 1) or (role == 'MELEE' and p.HATE_SAFE == 1) then
                mine = hateSafe(mine)
            elseif role == 'OFF_TANK' and mine.action[1] == 'ja' and mine.action[2] == 'BERSERK' then
                mine = nil
            end

            if mine then
                rules[#rules + 1] = mine
            end
        end
    end

    for _, r in ipairs(rules) do
        r.on = true
    end

    local usable, dropped = R.usableRules({ rules = rules }, m)
    for i, r in ipairs(usable) do
        r.id = string.format('k%d', i)
    end

    return usable, #dropped
end

-- ---------------------------------------------------------------- checks
local function condsOf(r)
    if r.conds then
        return r.conds
    end

    return { r.cond, r.cond2 }
end

local function hpBelow(r)
    for _, c in pairs(condsOf(r)) do
        if type(c) == 'table' and c[1] == 'HPP_LT' and c.of == nil then
            return tonumber(c[2])
        end
    end
end

-- what is wrong with a bot's finished rules for its role (house rules). Empty = fine.
function K.ruleProblems(role, job, rules)
    local out = {}
    local coversAll, holdsHate = false, false
    for _, r in ipairs(rules) do
        local a = type(r.action) == 'table' and r.action or {}
        if a[1] == 'ja' and a[2] == 'PROVOKE' then
            holdsHate = true
            if role ~= 'MAIN_TANK' and role ~= 'OFF_TANK' then
                out[#out + 1] = string.format('rule %s: only a tank provokes (this bot is %s)', tostring(r.id), role)
            end
        end

        if (a[1] == 'spell' and a[2] == 'FLASH') or (a[1] == 'family' and a[2] == 'UTSUSEMI') then
            holdsHate = true
        end

        if a[1] == 'ws' and job == 'WHM' then
            out[#out + 1] = string.format('rule %s: a White Mage uses no weapon skills', tostring(r.id))
        end

        if K.isCure(r) and r.target ~= 'SELF' then
            if r.target == 'PARTY' or r.target == 'PARTY_LOWEST_HPP' then
                coversAll = true
            end

            local below = hpBelow(r)
            if a[1] == 'spell' and a[2] ~= 'CURE' and CURE_SPELLS[a[2]] and not string.find(a[2], 'CURAGA') and (below == nil or below > 50) then
                out[#out + 1] = string.format('rule %s: %s only below 50 HP pct or lower (Cure II pulls hate)', tostring(r.id), a[2])
            end
        end
    end

    if HEALS[role] and not coversAll then
        out[#out + 1] = 'a healer must cure everyone (target PARTY or PARTY_LOWEST_HPP), not only the tank'
    end

    if role == 'MAIN_TANK' and not holdsHate then
        out[#out + 1] = string.format('%s cannot hold hate at this level (no Provoke, Flash or Utsusemi): not a main tank', job)
    end

    return out
end

-- what is wrong with the roles of a whole party: list of { name, job, sub, role, bot = true|false }. Empty = fine.
function K.partyProblems(list)
    local out = {}
    local tanks, healers, backups, whmElsewhere = {}, 0, {}, {}
    local offTanks = {}
    for _, b in ipairs(list) do
        if b.role == 'MAIN_TANK' then
            tanks[#tanks + 1] = b.name
        elseif b.role == 'OFF_TANK' then
            offTanks[#offTanks + 1] = b.name
        elseif b.role == 'HEALER' then
            healers = healers + 1
        elseif b.role == 'BACKUP_HEALER' then
            backups[#backups + 1] = b.name
        end

        if b.bot and b.job == 'WHM' and not HEALS[b.role] then
            whmElsewhere[#whmElsewhere + 1] = b.name
        end

        if b.bot and b.role and not K.fits(b.role, b.job, b.sub) then
            out[#out + 1] = string.format('%s (%s) cannot be %s', b.name, b.job, b.role)
        end
    end

    if #tanks > 1 then
        out[#out + 1] = string.format('only one MAIN_TANK (now %s); make the other OFF_TANK or MELEE', table.concat(tanks, ', '))
    end

    if #offTanks > 0 and #tanks == 0 then
        out[#out + 1] = string.format('%s is OFF_TANK but nobody is MAIN_TANK', offTanks[1])
    end

    for _, name in ipairs(whmElsewhere) do
        out[#out + 1] = string.format('%s is a White Mage: HEALER or BACKUP_HEALER', name)
    end

    if #backups > 0 and healers == 0 then
        out[#out + 1] = string.format('%s is BACKUP_HEALER but nobody is HEALER (a lone healer is the HEALER)', backups[1])
    end

    return out
end

return K
