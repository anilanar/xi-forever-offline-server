-----------------------------------
-- Squadmates V2: "Resting: fast" (Squadmates V2 design, section 3.3; step 5b)
--
-- A squad mate's body rests as a player does: it sits down with /heal (bots.cpp BotHeal), and the game's healing
-- effect gives it HP and MP every 10 seconds from the second tick on (scripts/effects/healing.lua, or the era's version
-- of it: this override runs after theirs, through super).
-- With the perk "fastRest" on, every tick gives it at least what a Classic squad mate gets (squad.lua, its rest tick):
-- 10% of its maximum HP and MP, never less than a player of its level gets, one more for every tick after the first,
-- and its food's and gear's HPHEAL / MPHEAL (Clear Mind for MP). And its first tick counts too, so it is healed after
-- 10 seconds instead of 20 (a squad mate is "a little quicker" than the game's 20). What the game already gave counts:
-- only the rest is added. Nothing is added while the game gives nothing (disease, plague, curse II) or when its rest
-- was stopped in that tick (an avatar out).
-- The perk is asked of xi.v2.member: never on for anyone who is not a squad mate's body.
-----------------------------------
require('modules/module_utils')
require('modules/custom/v2/member')
-----------------------------------
local m = Module:new('v2_rest')

xi = xi or {}
xi.v2 = xi.v2 or {}
xi.v2.rest = xi.v2.rest or {}
local REST = xi.v2.rest

REST.HP_PERCENT = 10 -- of its max HP per tick
REST.MP_PERCENT = 10 -- of its max MP per tick

local function mod(target, name)
    local ok, v = pcall(function()
        return target:getMod(xi.mod[name])
    end)
    return ok and type(v) == 'number' and math.max(v, 0) or 0
end

-- what one tick gives a squad mate that rests: tick 1 is the first tick sitting
REST.amounts = function(target, tick)
    local lvl = tonumber(target:getMainLvl()) or 1
    local grow = math.max(0, (tick or 1) - 1)
    local hp = math.max(10 + lvl, math.floor(target:getMaxHP() * REST.HP_PERCENT / 100)) + grow + mod(target, 'HPHEAL')
    local mp = math.max(12 + math.floor(lvl / 2), math.floor(target:getMaxMP() * REST.MP_PERCENT / 100)) +
        grow * (1 + mod(target, 'CLEAR_MIND')) + mod(target, 'MPHEAL')
    return hp, mp
end

-- the game gives nothing in these states, and so the perk does not either
local function healsAtAll(target)
    return not target:hasStatusEffect(xi.effect.DISEASE) and not target:hasStatusEffect(xi.effect.PLAGUE) and
        not target:hasStatusEffect(xi.effect.CURSE_II)
end

-- after the game's tick: what is missing up to a squad mate's amount. -> hp, mp added
REST.topUp = function(target, tick, hpBefore, mpBefore)
    if not target:hasStatusEffect(xi.effect.HEALING) or not healsAtAll(target) then
        return 0, 0
    end

    local hp, mp = REST.amounts(target, tick)
    local addHP = math.max(0, hp - math.max(0, target:getHP() - hpBefore))
    local addMP = math.max(0, mp - math.max(0, target:getMP() - mpBefore))
    if addHP > 0 and target:getHP() < target:getMaxHP() then
        target:addHPLeaveSleeping(addHP)
    else
        addHP = 0
    end

    if addMP > 0 and target:getMaxMP() > 0 and target:getMP() < target:getMaxMP() then
        target:addMP(addMP)
    else
        addMP = 0
    end

    return addHP, addMP
end

m:addOverride('xi.effects.healing.onEffectTick', function(target, effect)
    local member = xi.v2.member
    local fast = member and member.perk(target, 'fastRest') == true
    if not fast then
        return super(target, effect)
    end

    local hpBefore, mpBefore = target:getHP(), target:getMP()
    super(target, effect)
    REST.topUp(target, effect:getTickCount(), hpBefore, mpBefore)
end)

return m
