-- luajit modules/custom/tests/test_casket_take_all.lua   (from the server folder)
-- (2026-12-23) Take all on treasure caskets, and the potion 1 casket in 10 holds. Runs casket_tweaks.lua and
-- late/casket_take_all.lua on stand-ins.
local pass, fail = 0, 0
local function check(ok, what) if ok then pass = pass + 1 else fail = fail + 1 print('FAIL: ' .. what) end end

local roll = 0.5
local gameOpened = 0
local chain = {}
Module = { new = function() return { addOverride = function(_, path, fn)
    local before = chain[path] or function() gameOpened = gameOpened + 1 end
    setfenv(fn, setmetatable({ super = before }, { __index = _G }))
    chain[path] = fn
end } end }
package.loaded['modules/module_utils'] = true
package.loaded['scripts/globals/caskets'] = true
package.loaded['modules/custom/lua/casket_loot_custom'] = { cosmetics = {}, blue = {}, brown = {} }
set = function(t) local r = {} for _, v in pairs(t) do r[v] = true end return r end
local item = setmetatable({ POTION = 4112, HI_POTION = 4116, X_POTION = 4120, HANDFUL_OF_STONE_ARROWHEADS = 900 },
    { __index = function(_, k) return k end })
xi = { item = item, inv = { TEMP_ITEMS = 3 }, status = { DISAPPEAR = 2 }, objType = { PC = 1 },
    animationString = { STATUS_DISAPPEAR = 'kesu' }, settings = { main = {} }, msg = { channel = { SYSTEM_3 = 29 } },
    caskets = { prepareTemporaryDrops = function(npc)
        if npc.vars['[caskets]LOOT_TYPE'] == 1 and npc:getLocalVar('[caskets]ITEMS_SET') == 0 then
            npc.vars['[caskets]TEMP1'], npc.vars['[caskets]TEMP2'], npc.vars['[caskets]ITEMS_SET'] = 5001, 5002, 1
        end
    end } }
utils = { randomEntry = function(t) return t[1] end }
math.randomFloat = function() return roll end
math.randomInt = function(a) return a end
zones = { [172] = { text = { PLAYER_OBTAINS_TEMP_ITEM = 1, PLAYER_OBTAINS_ITEM = 2, ITEM_CANNOT_BE_OBTAINED = 3, ALREADY_POSSESS_TEMP = 4 } } }
npcUtil = { giveItem = function(p, id) return p:addItem(id, 1) end }
dofile('modules/custom/lua/casket_tweaks.lua')
dofile('modules/custom/late/casket_take_all.lua')
local touch = function(p, n) return chain['xi.caskets.onTrigger'](p, n) end

local function chest(vars)
    local n = { vars = { ['[caskets]SPAWNSTATUS'] = 1, ['[caskets]PARTYID'] = 1, ['[caskets]SPAWNTIME'] = 50 }, gone = false }
    for k, v in pairs(vars) do n.vars['[caskets]' .. k] = v end
    n.getID = function() return 77 end
    n.getLocalVar = function(_, k) return n.vars[k] or 0 end
    n.setLocalVar = function(_, k, v) n.vars[k] = v end
    n.entityAnimationPacket = function() n.gone = true end
    n.timer = function() end
    for _, f in ipairs({ 'setAnimationSub', 'setUntargetable', 'clearTimerQueue' }) do n[f] = function() end end
    GetNPCByID = function() return n end
    return n
end

local function person(free)
    local p = { bag = {}, temps = {}, pool = {}, gil = 0, free = free or 10, far = 2, said = {} }
    p.getLeaderID = function() return 1 end
    p.getZoneID = function() return 172 end
    p.getAlliance = function() return { p } end
    p.messageName = function() end
    p.messageSpecial = function(_, m) p.said[#p.said + 1] = m end
    p.printToPlayer = function() end
    p.checkDistance = function() return p.far end
    p.getFreeSlotsCount = function() return p.free end
    p.addItem = function(_, id, n) if p.free == 0 then return false end p.free = p.free - 1 p.bag[id] = n return true end
    p.addTempItem = function(_, id) p.temps[id] = true return true end
    p.hasItem = function(_, id) return p.temps[id] == true end
    p.addTreasure = function(_, id) p.pool[#p.pool + 1] = id end
    p.addGil = function(_, n) p.gil = p.gil + n end
    p.timer = function(_, _, fn) fn(p) end
    p.customMenu = function(_, m) p.menu = m end
    return p
end

-- temporary items
local p, n = person(), chest({ LOOT_TYPE = 1, GIL = 300 })
touch(p, n)
check(p.menu and p.menu.title == 'Treasure casket: 2 items' and gameOpened == 0, 'the menu comes first')
check(n.vars['[caskets]SPAWNSTATUS'] == 1 and p.gil == 0, 'closing the menu leaves the casket shut and unpaid')
p.menu.options[1][2](p)
check(p.temps[5001] and p.temps[5002] and n.gone and p.gil == 300, 'take all: both items, the gil, and the casket goes')

-- one already held stays
p, n = person(), chest({ LOOT_TYPE = 1, GIL = 300 }); p.temps[5001] = true
touch(p, n); p.menu.options[1][2](p)
check(p.temps[5002] and not n.gone and n.vars['[caskets]TEMP1'] == 5001 and n.vars['[caskets]TEMP2'] == 0, 'a temporary item you hold stays inside')
touch(p, n); p.menu.options[1][2](p)
check(p.gil == 300, 'the gil is paid once')

-- real items, bulk ones by the 33, a potion on top
p, n = person(), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 900, ITEM3 = 700, GIL = 100, POTION = 4116 })
touch(p, n); p.menu.options[1][2](p)
check(p.bag[900] == 33 and p.bag[700] == 1 and p.bag[4116] == 1 and n.gone, 'items by their amounts, and the potion')

-- a full bag
p, n = person(1), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 700, ITEM2 = 701, POTION = 4112 })
touch(p, n); p.menu.options[1][2](p)
check(p.bag[700] == 1 and n.vars['[caskets]ITEM2'] == 701 and not n.gone and p.said[1] == 3, 'what does not fit stays inside')
check(p.pool[1] == 4112, 'the potion goes to the treasure pool then')

-- choose, and the refusals
p, n = person(), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 700 })
touch(p, n); p.menu.options[2][2](p)
check(gameOpened == 1 and p.bag[700] == nil, "Choose opens the game's own window")
p, n = person(), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 700 })
touch(p, n); n.vars['[caskets]SPAWNTIME'] = 99; p.menu.options[1][2](p)
check(p.bag[700] == nil, 'a new casket in its place is not emptied by the old menu')
p, n = person(), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 700 })
touch(p, n); p.far = 30; p.menu.options[1][2](p)
check(p.bag[700] == nil, 'not from across the area')
p, n = person(), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 700, LOCKED = 1 }); touch(p, n)
check(p.menu == nil, 'a locked casket keeps its lock')
p, n = person(), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 700, PARTYID = 9 }); touch(p, n)
check(p.menu == nil, "another party's casket")

-- the potion's odds and size
roll = 0.099
check(xi.caskets.rollPotion(10) == 4112 and xi.caskets.rollPotion(25) == 4112, 'low: Potion')
check(xi.caskets.rollPotion(26) == 4116 and xi.caskets.rollPotion(50) == 4116, 'middle: Hi-Potion')
check(xi.caskets.rollPotion(75) == 4120 and xi.caskets.rollPotion(120) == 4120, 'high: X-Potion')
roll = 0.10
check(xi.caskets.rollPotion(75) == 0, '9 in 10: none')

print(string.format('%d passed, %d failed', pass, fail))
os.exit(fail == 0 and 0 or 1)
