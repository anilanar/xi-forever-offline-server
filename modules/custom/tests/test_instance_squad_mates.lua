-- Stand-in test for modules/custom/late/instance_squad_mates.lua (2026-12-15).
-- Run from the server folder:  luajit modules/custom/tests/test_instance_squad_mates.lua
local pass, fail = 0, 0
local function check(name, ok)
    if ok then
        pass = pass + 1
    else
        fail = fail + 1
        print('FAILED: ' .. name)
    end
end

-- the module loader, as modules/module_utils.lua does it
local captured
package.loaded['modules/module_utils'] = true
Module = { new = function(_, name)
    return { addOverride = function(_, target, fn) captured = { target = target, fn = fn } end }
end }

-- three characters: Hero (a player with Assault orders), Mate (Hero's squad mate body), Stray (a mate whose owner left)
local chars = {}
local function char(id, zone, orders)
    local c = { id = id, zone = zone, orders = orders }
    function c:getID() return self.id end
    function c:getZoneID() return self.zone end
    chars[id] = c
    return c
end
local hero  = char(1, 50, true)
local mate  = char(2, 50, false)
local stray = char(3, 50, false)
local other = char(4, 51, true) -- stray's owner, in another zone
GetPlayerByID = function(id) return chars[id] end
xi = { v2 = { member = { heldBy = function(e)
    local id = e:getID()
    return (id == 2 and 1) or (id == 3 and 4) or nil
end } } }

local rules = {
    entryRequirements = function(p) return p.orders == true end,
    registryRequirements = function(p) return p.orders == true end,
    onInstanceCreated = 'kept',
}
-- (2026-12-27) the game asks by zone and instance name now; both must reach the original
local calls = 0
GetCachedInstanceScript = function(zoneId, name)
    calls = calls + 1
    return zoneId == 50 and name == 'lebros_supplies' and rules or nil
end

dofile(arg and arg[1] or 'modules/custom/late/instance_squad_mates.lua')
check('override target', captured and captured.target == 'GetCachedInstanceScript')

-- applyOverride: the override sees `super`
local old = GetCachedInstanceScript
setfenv(captured.fn, setmetatable({ super = old }, { __index = _G }))
GetCachedInstanceScript = captured.fn

local r = GetCachedInstanceScript(50, 'lebros_supplies')
check('player with orders passes', r.entryRequirements(hero) == true)
check('mate passes for its owner here', r.entryRequirements(mate) == true)
check('mate whose owner is elsewhere does not', r.entryRequirements(stray) == false)
other.zone = 50
check('... and passes once the owner is here', r.entryRequirements(stray) == true)
other.orders = false
check('... but not when the owner does not qualify', r.entryRequirements(stray) == false)
check('other fields read through', r.onInstanceCreated == 'kept' and r.registryRequirements == rules.registryRequirements)
check('same wrapped table each time', GetCachedInstanceScript(50, 'lebros_supplies') == r)
check('missing script stays nil', GetCachedInstanceScript(50, 'no_such_instance') == nil)
check('the zone is passed on too', GetCachedInstanceScript(51, 'lebros_supplies') == nil)
hero.orders = false
check('owner without orders: mate refused', r.entryRequirements(mate) == false)
rules.entryRequirements = function() error('boom') end
check('an error in the rules is a no', r.entryRequirements(hero) == false)

print(string.format('instance_squad_mates: %d passed, %d failed', pass, fail))
os.exit(fail == 0 and 0 or 1)
