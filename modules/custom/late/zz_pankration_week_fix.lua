-----------------------------------
-- Pankration special ladder week fix (2026-12-14, for Anil).
-- Upstream bug in modules/pankration/lua/pankration_special.lua: specialTick closes last week's special ladder
-- before it has built xi.pankration.specialLadder. After a restart that lands in a new week, the ladder is still nil,
-- so closeSpecialWeek -> ladderRanks -> ladderDef(SPECIAL).ranks errors (pankration_ladder.lua:297). The error
-- comes before the week variable is saved, so it repeats every tick and the special ladder never starts.
-- Fix: if the ladder is not built yet, build last week's definition first so it can be closed.
-- Safe to delete once upstream fixes it.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('zz_pankration_week_fix')

m:addOverride('xi.pankration.closeSpecialWeek', function()
    if not xi.pankration.specialLadder and xi.pankration.buildSpecial then
        local stored = GetServerVariable('[PitSpecial]Week') or 0
        local oldWeek = math.max(stored - 1, 0)
        local ok, ladder = pcall(xi.pankration.buildSpecial, oldWeek)
        if ok and ladder then
            xi.pankration.specialLadder = ladder
        else
            print('[Pankration] week fix: could not build last week ladder: ' .. tostring(ladder))
        end
    end

    return super()
end)

return m
