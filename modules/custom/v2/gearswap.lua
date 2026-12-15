-----------------------------------
-- Gear swaps for squads, stage 3 (2026-12-14): what a squad mate's body wears right now.
--
-- Three layers; the one on top counts, and a slot a layer does not name shows the layer under it:
--   3. the rule's set     the gear set named on the rule whose action runs now (a Cure, a weapon skill ...)
--   2. the mode's set     the gear set its Rule Set names for Fighting, Idle or Resting
--   1. its outfit         what the Gear view's Equipment shows (squad_recruit_kit.lua K.wearing)
-- The sets are the player's named ones for the body's main job (modules/custom/lua/squad_gearsets.lua).
--
-- Who does what:
--   * squad_recruit_kit.lua stays the one that dresses the body out of a fight and hands out the pieces: it asks
--     S.layer for the outfit with the mode's set laid over it, and S.setsFor for the sets whose pieces the body must
--     carry. While a rule's set is on it leaves the body alone (S.acting).
--   * the gambit engine says which rule runs: each rule that names a set gets a number (S.rule -> SetGambitGearSet);
--     right before a body's spell, ability, ranged attack or weapon skill the map server calls S.before with that
--     number, and S.after at once when the action was refused (gambit_char_controller.cpp).
--   * S.tick (every think of a bot) takes a rule's set off once the action is over. It does not wait for a signal
--     that may never come (an interrupted cast): it asks the map server whether the body is still in an action
--     (SquadActionBusy). It also puts the mode's set on when the mode changes: a fight begins or ends, it sits down.
--
-- Rules of the swap itself:
--   * Main, Sub and the ranged slot go first, in that order (a two-handed Main takes the Sub off, as the game does).
--   * A weapon skill's set never changes a weapon: the TP would be gone before the weapon skill starts.
--   * "Lock weapons" on a mate (SQUAD_GSLOCK_<card id> = 1): no set ever changes its Main, Sub or ranged slot.
--   * A piece it cannot wear now (job, level) or does not carry is left out: that slot shows the layer under it. A
--     piece it does not carry at all is named to its player once per stay.
--   * Never ammunition (a set cannot hold it), never the player's own character, never an invited bot, never a Classic
--     mate: only a squad mate's body.
--
-- On a map server without SetGambitGearSet (an older xi_map) no rule gets a number and S.before is never called: the
-- mode's sets still work, a rule's set does nothing.
-----------------------------------
require('modules/custom/v2/member')

xi = xi or {}
xi.v2 = xi.v2 or {}
xi.v2.gearswap = xi.v2.gearswap or {}
local S = xi.v2.gearswap

S.ORDER = { 0, 1, 2, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 }
S.WEAPON = { [0] = true, [1] = true, [2] = true }
S.HOLD_SECONDS = 45   -- a rule's set comes off after this at the latest, whatever the map server says
S.SETTLE_SECONDS = 1  -- an action is not looked at before this (it has only just been asked for)
S.LOCK_VAR = 'SQUAD_GSLOCK_'
S.MODES = { 'fight', 'idle', 'rest' }

local st = {}   -- [bot id] = { job, names, index, modes, act, mode, held }
local told = {} -- [bot id .. ':' .. item id] = true

local function sets()
    local ok, G = pcall(require, 'modules/custom/lua/squad_gearsets')
    return (ok and type(G) == 'table') and G or nil
end

local function state(bot)
    local id, job = bot:getID(), bot:getMainJob()
    local s = st[id]
    if s == nil or s.job ~= job then
        s = { job = job, names = {}, index = {}, modes = {}, held = {} }
        st[id] = s
    end

    return s
end

-- a squad mate's body: its owner (online), its card id; nil for anyone else
local function card(bot)
    if type(BotIsBot) ~= 'function' or not BotIsBot(bot:getID()) then
        return nil
    end

    local mateId, ownerId = xi.v2.member.cardOf(bot)
    if not mateId or not ownerId or type(GetPlayerByID) ~= 'function' then
        return nil
    end

    local owner = GetPlayerByID(ownerId)
    if owner == nil then
        return nil
    end

    return owner, mateId, ownerId
end

local function mateRow(ownerId, mateId)
    local R = rawget(xi, 'recruits')
    if type(R) ~= 'table' or type(R.mateRow) ~= 'function' then
        return nil
    end

    local ok, mate = pcall(R.mateRow, ownerId, mateId)
    return (ok and type(mate) == 'table') and mate or nil
end

local function key(name)
    return string.lower(tostring(name or ''))
end

-- squad.lua builds a character's rules through a stand-in table (gambits_member.lua M.proxy: it has `tuning`), not the
-- character itself: the character behind it, which is what the map server's functions take
local function real(bot)
    if type(bot) == 'table' and rawget(bot, 'tuning') ~= nil and type(GetPlayerByID) == 'function' then
        local ok, id = pcall(bot.getID, bot)
        return (ok and type(id) == 'number' and id ~= 0) and GetPlayerByID(id) or nil
    end

    return bot
end

-----------------------------------
-- what the rules say
-----------------------------------

-- squad.lua applyRules: this rule of the body names a gear set. Its number goes to the engine with the rule.
function S.rule(bot, gambitId, name)
    bot = real(bot)
    if bot == nil or type(name) ~= 'string' or name == '' or gambitId == nil or gambitId == '' or card(bot) == nil then
        return false
    end

    local set = rawget(_G, 'SetGambitGearSet')
    if type(set) ~= 'function' then
        return false
    end

    local s = state(bot)
    local n = s.index[key(name)]
    if n == nil then
        n = #s.names + 1
        s.names[n], s.index[key(name)] = name, n
    end

    local ok, done = pcall(set, bot, gambitId, n)
    return ok and done == true
end

-- squad.lua, when the body's rules are put in: the Rule Set's sets for Fighting, Idle and Resting ({ fight, idle, rest }
-- by name), nil when it has none (a Stock set). The rules' own names are forgotten: S.rule gives them again.
function S.rules(bot, gear)
    bot = real(bot)
    if bot == nil or card(bot) == nil then
        return
    end

    local s = state(bot)
    s.names, s.index, s.modes = {}, {}, {}
    for _, mode in ipairs(S.MODES) do
        local name = type(gear) == 'table' and gear[mode] or nil
        if type(name) == 'string' and name ~= '' then
            s.modes[mode] = name
        end
    end

    s.mode = nil -- (looked at again at its next think)
end

-- (2026-12-15, the owner: "I never see it change to the Vermillion Cloak") a change made while the mate is out reaches it
-- at its next think, not at its next call: the Gambits editor saves a Rule Set's Fighting / Idle / Resting sets at once
-- (gambits_squad.lua gmodeset), and the Gear sets tab saves, renames and deletes sets (squad_gearset_ui.lua).
--   gear:  the Rule Set's new sets by mode (nil: the modes are left as they are, only looked at again)
--   runs:  function(mateId, jobId) -> true when that body runs the Rule Set that changed (nil: every body of the owner)
--   names: { old = , new = } a set of that job was renamed
-- -> the number of bodies told
function S.changed(owner, gear, runs, names)
    local told = 0
    if owner == nil or type(GetPlayerByID) ~= 'function' then
        return told
    end

    for id, s in pairs(st) do
        local bot = GetPlayerByID(id)
        local o, mateId
        if bot ~= nil then
            o, mateId = card(bot)
        end

        if o ~= nil and o:getID() == owner:getID() and s.job == bot:getMainJob() then
            local mine = true
            if runs ~= nil then
                local ok, yes = pcall(runs, mateId, s.job)
                mine = ok and yes == true
            end

            if mine then
                if type(gear) == 'table' then
                    s.modes = {}
                    for _, mode in ipairs(S.MODES) do
                        local name = gear[mode]
                        if type(name) == 'string' and name ~= '' then
                            s.modes[mode] = name
                        end
                    end
                end

                if type(names) == 'table' and names.old and names.new then
                    for _, mode in ipairs(S.MODES) do
                        if s.modes[mode] and key(s.modes[mode]) == key(names.old) then
                            s.modes[mode] = names.new
                        end
                    end

                    local n = s.index[key(names.old)]
                    if n ~= nil then
                        s.names[n], s.index[key(names.old)], s.index[key(names.new)] = names.new, nil, n
                    end
                end

                s.fresh = true
                told = told + 1
            end
        end
    end

    return told
end

-- the names of every set its rules and modes use (the kit hands their pieces out): { modes = { name ... }, rules = { name ... } }
function S.setsFor(bot)
    local s = st[bot:getID()]
    local out = { modes = {}, rules = {} }
    if s == nil or s.job ~= bot:getMainJob() then
        return out
    end

    local seen = {}
    for _, mode in ipairs(S.MODES) do
        local name = s.modes[mode]
        if name and not seen[key(name)] then
            seen[key(name)] = true
            out.modes[#out.modes + 1] = name
        end
    end

    for _, name in ipairs(s.names) do
        out.rules[#out.rules + 1] = name
    end

    if s.extra ~= nil then -- (a set tried on from the Gear sets tab)
        out.rules[#out.rules + 1] = s.extra
    end

    return out
end

-----------------------------------
-- the layers
-----------------------------------

-- its mode now: 'rest', 'fight' or 'idle'. A mate that stands back while its party fights is fighting too.
function S.modeOf(bot)
    local okH, resting = pcall(function()
        return bot:hasStatusEffect(xi.effect.HEALING)
    end)
    if okH and resting then
        return 'rest'
    end

    local okE, engaged = pcall(bot.isEngaged, bot)
    if okE and engaged then
        return 'fight'
    end

    local okP, party = pcall(bot.getParty, bot)
    for _, member in pairs((okP and type(party) == 'table') and party or {}) do
        local okM, fights = pcall(member.isEngaged, member)
        if okM and fights then
            return 'fight'
        end
    end

    return 'idle'
end

-- the pieces of one named set that count for this body now: { [slot] = item id }. noWeapons: Main, Sub and the
-- ranged slot are left out (a weapon skill's set; a mate with Lock weapons)
local function piecesOf(owner, job, name, noWeapons)
    local G = sets()
    local set = (G and name) and G.find(owner, job, name) or nil
    local out = {}
    for slot, id in pairs(set and set.items or {}) do
        if not (noWeapons and S.WEAPON[slot]) then
            out[slot] = id
        end
    end

    return out
end

local function locked(owner, mateId)
    return owner:getCharVar(S.LOCK_VAR .. mateId) == 1
end

local function itemInfo(id)
    local get = rawget(_G, 'GetSquadItemInfo')
    if type(get) ~= 'function' or id == nil then
        return nil
    end

    local ok, info = pcall(get, id)
    return (ok and type(info) == 'table' and info.valid) and info or nil
end

local function covers(info, slot)
    local takes = info and tonumber(info.rslot) or 0
    return math.floor(takes / 2 ^ slot) % 2 == 1
end

-- A layer's pieces laid over what is under them, by the game's own rules for an outfit (2026-12-15, the owner: a
-- Vermillion Cloak in a set over an outfit with a hat). Without this the two layers contradict each other: the kit puts
-- the hat on, the game takes the cloak off for it, the kit puts the cloak on, the game takes the hat off ... at every look.
--   * a piece that takes other slots away (a cloak the head) empties those slots of the layer under it;
--   * a piece that goes into a slot another piece under it covers takes that covering piece away;
--   * a Main that does not go with the Sub under it (a two-handed staff over a shield) empties the Sub, and a Sub that
--     does not go with the Main under it is left out.
-- A set whose own pieces contradict each other is not made: the Gear sets tab resolves that when it is saved.
local function overlay(out, pieces)
    if next(pieces) == nil then
        return out
    end

    local sub = rawget(_G, 'squadSubConflict')
    if pieces[1] ~= nil and pieces[0] == nil and out[0] ~= nil and type(sub) == 'function' then
        local ok, why = pcall(sub, itemInfo(out[0]), itemInfo(pieces[1]), nil)
        if ok and why then
            local kept = {}
            for slot, id in pairs(pieces) do
                if slot ~= 1 then
                    kept[slot] = id
                end
            end

            pieces = kept
        end
    end

    for slot, id in pairs(pieces) do
        local info = itemInfo(id)
        for under, underId in pairs(out) do
            if under ~= slot and pieces[under] == nil then
                if covers(info, under) or covers(itemInfo(underId), slot) then
                    out[under] = nil
                end
            end
        end
    end

    if pieces[0] ~= nil and pieces[1] == nil and out[1] ~= nil and type(sub) == 'function' then
        local ok, why = pcall(sub, itemInfo(pieces[0]), itemInfo(out[1]), nil)
        if ok and why then
            out[1] = nil
        end
    end

    for slot, id in pairs(pieces) do
        out[slot] = id
    end

    return out
end
S.overlay = overlay

-- the outfit with the body's mode set laid over it (squad_recruit_kit.lua K.dress asks; also S.put). want: layer 1.
function S.layer(bot, owner, mateId, want)
    local out = {}
    for slot, id in pairs(want or {}) do
        out[slot] = id
    end

    local s = st[bot:getID()]
    if s == nil or s.job ~= bot:getMainJob() or owner == nil then
        return out
    end

    s.mode = s.mode or S.modeOf(bot)
    local lock = locked(owner, mateId)
    return overlay(out, piecesOf(owner, s.job, s.modes[s.mode], lock))
end

-- ... and with the set of the rule that runs now on top
local function withRule(bot, owner, mateId, layered)
    local s = st[bot:getID()]
    if s == nil or s.act == nil then
        return layered
    end

    local noWeapons = s.act.kind == 'ws' or locked(owner, mateId)
    return overlay(layered, piecesOf(owner, s.job, s.act.name, noWeapons))
end

-----------------------------------
-- putting it on
-----------------------------------

-- the container of a copy it carries that is not worn, or nil
local function carried(bot, itemId)
    local ok, items = pcall(bot.findItems, bot, itemId)
    for _, it in ipairs((ok and type(items) == 'table') and items or {}) do
        local okL, loc, worn = pcall(function()
            return it:getLocationID(), it:state()
        end)

        if okL and worn ~= (xi.itemState and xi.itemState.EQUIPPED) then
            return loc
        end
    end

    return nil
end

local function itemName(itemId)
    local ok, name = pcall(function()
        return GetReadOnlyItem(itemId):getName()
    end)

    return (ok and name) and string.gsub(tostring(name), '_', ' ') or tostring(itemId)
end

local function missing(bot, owner, itemId)
    local k = bot:getID() .. ':' .. itemId
    if told[k] or (tonumber(bot:getItemCount(itemId)) or 0) > 0 then
        return
    end

    told[k] = true
    pcall(owner.printToPlayer, owner, string.format('%s does not carry %s of a gear set: that slot keeps what it wears.', bot:getName(), itemName(itemId)),
        xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3 or 0)
end

-- The body is dressed in base (its outfit) with the sets laid over it. base: layer 1 { [slot] = id }; target: all
-- layers. A slot only a set fills is remembered (held), so it is emptied again when no layer wants it. -> pieces changed
function S.put(bot, owner, base, target)
    local s = state(bot)
    local changed = 0
    -- Main and Sub are a pair. A set's Main that takes the Sub off as it goes on (a two-handed staff beside the outfit's
    -- shield: the game takes the shield off) keeps the Sub slot empty for as long as that Main is wanted: the shield of
    -- the layer under it is not put back beside it. It comes back with the Main it belongs to.
    if s.pair ~= nil and target[0] ~= s.pair.main then
        s.pair = nil
    end

    for _, slot in ipairs(S.ORDER) do
        local want, now = target[slot], bot:getEquipID(slot)
        if slot == 1 and s.pair ~= nil and want == s.pair.sub then
            want = nil
        end

        if slot == 0 and want ~= nil and want ~= now then
            local subWas = bot:getEquipID(1)
            local okE, may = pcall(bot.canEquipItem, bot, want, true)
            local loc = (okE and may) and carried(bot, want) or nil
            if loc ~= nil then
                pcall(bot.equipItem, bot, want, loc, slot)
            elseif okE and may then
                missing(bot, owner, want)
            end

            if bot:getEquipID(0) == want then
                changed = changed + 1
                s.held[0] = base[0] == nil and want or nil
                if subWas ~= 0 and bot:getEquipID(1) == 0 and target[1] == subWas then
                    s.pair = { main = want, sub = subWas }
                end
            elseif base[0] ~= nil and base[0] ~= bot:getEquipID(0) and want ~= base[0] then
                local back = carried(bot, base[0])
                if back ~= nil then
                    pcall(bot.equipItem, bot, base[0], back, 0)
                end
            end
        elseif want ~= nil and want ~= now then
            local okE, may = pcall(bot.canEquipItem, bot, want, true)
            local loc = (okE and may) and carried(bot, want) or nil
            if loc ~= nil then
                pcall(bot.equipItem, bot, want, loc, slot)
            elseif okE and may then
                missing(bot, owner, want)
            end

            if bot:getEquipID(slot) == want then
                changed = changed + 1
                s.held[slot] = base[slot] == nil and want or nil
            elseif base[slot] ~= nil and base[slot] ~= bot:getEquipID(slot) and want ~= base[slot] then
                -- (the set's piece did not go on: the outfit's own piece belongs there)
                local back = carried(bot, base[slot])
                if back ~= nil then
                    pcall(bot.equipItem, bot, base[slot], back, slot)
                end
            end
        elseif want == nil and base[slot] ~= nil and now == base[slot] then
            -- the outfit's own piece is not wanted while a set's piece takes its slot away (a cloak the hat, a two-handed
            -- Main the shield: overlay above). The game takes it off by itself as the other piece goes on; said here too
            pcall(bot.unequipItem, bot, slot)
            if bot:getEquipID(slot) == 0 then
                changed = changed + 1
            end
        elseif want == nil and s.held[slot] ~= nil then
            -- no layer wants this slot any more, and what is there was a set's piece: off
            if now == s.held[slot] then
                pcall(bot.unequipItem, bot, slot)
                changed = changed + 1
            end

            s.held[slot] = nil
        end
    end

    return changed
end

-- every layer worked out and put on. -> pieces changed; nil when this is not a squad mate's body (or it is away)
function S.apply(bot)
    local owner, mateId, ownerId = card(bot)
    if owner == nil then
        return nil
    end

    local mate = mateRow(ownerId, mateId)
    local kit = rawget(xi, 'recruits') and xi.recruits.kit or nil
    if mate == nil or type(kit) ~= 'table' or type(kit.wearing) ~= 'function' then
        return nil
    end

    local base = kit.wearing(bot, mate, owner)
    local target = withRule(bot, owner, mateId, S.layer(bot, owner, mateId, base))
    return S.put(bot, owner, base, target)
end

-----------------------------------
-- the engine's calls and the think
-----------------------------------

-- gambit_char_controller.cpp, right before a body's action. kind: 'ma' spell, 'ja' ability, 'ra' ranged attack,
-- 'ws' weapon skill; n: the number S.rule gave the set of the rule that runs
function S.before(bot, kind, _, n)
    local s = st[bot:getID()]
    local name = s and s.job == bot:getMainJob() and s.names[tonumber(n) or 0] or nil
    if name == nil then
        return false
    end

    s.act = { name = name, kind = kind, at = os.time() }
    S.apply(bot)
    return true
end

-- the action is over or was refused: the mode's set and the outfit again. true when a rule's set was on
function S.after(bot)
    local s = st[bot:getID()]
    if s == nil or s.act == nil then
        return false
    end

    s.act = nil
    s.mode = S.modeOf(bot) -- (the fight may have ended while it cast: Idle then, not Fighting)
    S.apply(bot)
    return true
end

-- "Try on" (the Squads menu's Gear sets tab): the body wears this set for some seconds, out of a fight. -> true | false, why
function S.try(bot, name, seconds)
    if card(bot) == nil then
        return false, 'only a squad mate that is out as a character can try a set on'
    end

    local okE, engaged = pcall(bot.isEngaged, bot)
    if okE and engaged then
        return false, 'it is in a fight'
    end

    local s = state(bot)
    if s.act ~= nil then
        return false, 'it is in the middle of an action'
    end

    -- its pieces are handed out first (S.setsFor names the set from now on), then it goes on
    s.extra = name
    local kit = rawget(xi, 'recruits') and xi.recruits.kit or nil
    if type(kit) == 'table' and type(kit.now) == 'function' then
        pcall(kit.now, bot)
    end

    s.act = { name = name, kind = 'try', at = os.time(), till = os.time() + (tonumber(seconds) or 10) }
    S.apply(bot)
    return true
end

-- true while a rule's set is on (the kit leaves the body alone)
function S.acting(bot)
    local s = st[bot:getID()]
    return s ~= nil and s.act ~= nil
end

local function busy(bot)
    local f = rawget(_G, 'SquadActionBusy')
    if type(f) ~= 'function' then
        return nil
    end

    local ok, yes = pcall(f, bot)
    if not ok then
        return nil
    end

    return yes == true
end

-- every think of a bot (bots.lua, through modules/custom/v2/wsset.lua WS.tick)
function S.tick(bot)
    local s = st[bot:getID()]
    if s == nil or s.job ~= bot:getMainJob() then
        return
    end

    if s.act ~= nil and s.act.kind == 'try' then
        -- (Try on: for its seconds, or until a fight begins)
        local okE, engaged = pcall(bot.isEngaged, bot)
        if os.time() >= s.act.till or (okE and engaged) then
            S.after(bot)
        end

        return
    end

    if s.act ~= nil then
        local age = os.time() - s.act.at
        local stillBusy = busy(bot)
        -- (a map server that cannot say: after HOLD_SECONDS only)
        if age >= S.HOLD_SECONDS or (stillBusy == false and age >= S.SETTLE_SECONDS) then
            S.after(bot)
        end

        return
    end

    if s.fresh then
        -- its sets changed while it is out (S.changed): the kit hands out the pieces it now needs and dresses it, then
        -- every layer is put on. In a fight the kit waits, and so does this.
        local kit = rawget(xi, 'recruits') and xi.recruits.kit or nil
        local okN, done = true, true
        if type(kit) == 'table' and type(kit.now) == 'function' then
            okN, done = pcall(kit.now, bot)
        end

        if not okN or done ~= false then
            s.fresh = nil
            s.mode = S.modeOf(bot)
            S.apply(bot)
        end

        return
    end

    if next(s.modes) == nil and next(s.held) == nil then
        return
    end

    local mode = S.modeOf(bot)
    if mode ~= s.mode then
        s.mode = mode
        S.apply(bot)
    end
end

-- a new stay: nothing is remembered of the one before
function S.forget(botId)
    st[botId] = nil
    for k in pairs(told) do
        if string.match(k, '^(%d+):') == tostring(botId) then
            told[k] = nil
        end
    end
end

return S
