-----------------------------------
-- (2026-12-15, Discord Syfin "Inventory Full", Jaymz "auto gear rusty bolt") a New mate's issued gear lives in its Mog
-- Wardrobes, so its inventory stays free (squad_recruit_kit.lua K.outfit, K.toWardrobe, K.tidyIssued); the bots' own ammunition
-- restock keeps off a mate whose outfit names its ammunition (bots_live_fixes.lua L.kitAmmo); a sell trip that sold nothing
-- says why (bots_craft.lua C.unsoldReason, bots_live_jobtalk.lua unsoldKey). Runs the real kit and bots_live_fixes.lua;
-- the two sell pieces are cut out of their files. Stand-ins only: no map server, no database.
--   luajit test_squad_kit_wardrobes.lua <server root>
-----------------------------------
local ROOT = assert(arg and arg[1], 'usage: test_squad_kit_wardrobes.lua <server root>')
package.path = ROOT .. '/?.lua;' .. package.path

local passed, failed = 0, 0
local function check(cond, label)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        print(string.format('FAIL: %s', label))
    end
end

local clock = 100000
os.time = function() return clock end

local CROSSBOW, BOLT, ACID, SWORD, HAT, BODYP, JUNK = 17217, 17336, 18148, 16535, 12448, 12576, 880
local INV, W1, W2 = 0, 8, 10

xi = {
    itemState = { EQUIPPED = 5 }, job = { WAR = 1, RNG = 11, NIN = 13, COR = 17 }, settings = { main = {} },
    msg = { channel = { SYSTEM_3 = 6 } }, objType = { PC = 1, MOB = 2 }, slot = { RANGED = 2, AMMO = 3 },
    inv = { INVENTORY = INV, MOG_SAFE = 1, MOG_CASE = 7, WARDROBE = W1, WARDROBE_2 = W2 },
    item = {}, bots = {},
}
GetReadOnlyItem = function(id)
    return {
        getName = function() return 'item_' .. id end,
        getFlag = function() return 0 end,
        getSkillType = function() return (id == BOLT or id == ACID) and 26 or 0 end,
    }
end
Module = { new = function() return {} end }
package.preload['modules/module_utils'] = function() return true end
package.preload['modules/custom/lua/squad_bags'] = function() return { worldOn = function() return false end } end
package.preload['modules/custom/v2/member'] = function() return true end
package.preload['modules/custom/lua/squad_food'] = function() return { enabled = false } end
package.preload['modules/custom/lua/bots_ammo'] = function()
    return { ranged = { [CROSSBOW] = { 26, 0 } }, ammo = { [BOLT] = { 26, 0, 1 }, [ACID] = { 26, 0, 1 } } }
end
package.preload['modules/custom/lua/bots_npc_prices'] = function() return { [BOLT] = 5 } end
local L = { FEATURES = {}, mode = function() return 'on' end, log = function() end, extend = function() end, SUPPLY_DEFAULT = 'free' }
package.preload['modules/custom/lua/bots_live'] = function() return L end
for _, name in ipairs({ 'bots_inventory', 'bots_craft', 'bots_gear', 'bots_party', 'bots_bcnm' }) do
    package.preload['modules/custom/lua/' .. name] = function() return {} end
end

-- ---------------------------------------------------------------- a character with bags: slots in containers
local chars = {}
local function character(id, name, sizes)
    local c = { vars = {}, locals = {}, worn = {}, size = sizes, bags = {}, said = {} }
    for k in pairs(sizes) do c.bags[k] = {} end
    chars[id] = c
    function c:getID() return id end
    function c:getName() return name end
    function c:getMainJob() return 11 end
    function c:getMainLvl() return 75 end
    function c:getSubJob() return 0 end
    function c:getCharVar(k) return self.vars[k] or 0 end
    function c:setCharVar(k, v) self.vars[k] = (v ~= 0) and v or nil end
    function c:getLocalVar(k) return self.locals[k] or 0 end
    function c:setLocalVar(k, v) self.locals[k] = v end
    function c:getCharVarsWithPrefix(prefix)
        local out = {}
        for k, v in pairs(self.vars) do
            if k:sub(1, #prefix) == prefix then out[k] = v end
        end
        return out
    end
    function c:isEngaged() return false end
    function c:used(loc)
        local n = 0
        for _ in pairs(self.bags[loc] or {}) do n = n + 1 end
        return n
    end
    function c:getFreeSlotsCount(loc) loc = loc or INV; return (self.size[loc] or 0) - self:used(loc) end
    function c:put(loc, item, qty)
        for s = 1, self.size[loc] or 0 do
            if self.bags[loc][s] == nil then
                self.bags[loc][s] = { id = item, qty = qty or 1 }
                return s
            end
        end
    end
    function c:addItem(item, n) return self:put(INV, item, n) ~= nil end
    function c:wornAt(loc, s)
        for _, w in pairs(self.worn) do
            if w.c == loc and w.s == s then return true end
        end
        return false
    end
    function c:getItemCount(item)
        local n = 0
        for _, bag in pairs(self.bags) do
            for _, r in pairs(bag) do if r.id == item then n = n + r.qty end end
        end
        return n
    end
    function c:countIn(loc, item)
        local n = 0
        for _, r in pairs(self.bags[loc] or {}) do if r.id == item then n = n + r.qty end end
        return n
    end
    function c:delItem(item, n, loc)
        for l, bag in pairs(self.bags) do
            if loc == nil or l == loc then
                for s, r in pairs(bag) do
                    if r.id == item and r.qty >= n then
                        r.qty = r.qty - n
                        if r.qty == 0 then
                            bag[s] = nil
                            for slot, w in pairs(self.worn) do
                                if w.c == l and w.s == s then self.worn[slot] = nil end
                            end
                        end
                        return true
                    end
                end
            end
        end
        return false
    end
    local function handle(self, loc, s, r)
        return {
            getID = function() return r.id end, getQuantity = function() return r.qty end,
            getLocationID = function() return loc end, getSlotID = function() return s end,
            state = function() return self:wornAt(loc, s) and xi.itemState.EQUIPPED or 0 end,
        }
    end
    function c:findItems(item)
        local out = {}
        for _, loc in ipairs({ INV, W1, W2 }) do
            for s = 1, self.size[loc] or 0 do
                local r = self.bags[loc][s]
                if r and r.id == item then out[#out + 1] = handle(self, loc, s, r) end
            end
        end
        return out
    end
    function c:getItems(loc)
        local out = {}
        for s = 1, self.size[loc] or 0 do
            local r = self.bags[loc] and self.bags[loc][s]
            if r then out[#out + 1] = handle(self, loc, s, r) end
        end
        return out
    end
    function c:getEquipID(slot) return self.worn[slot] and self.worn[slot].id or 0 end
    function c:equipItem(item, loc, slot)
        for s = 1, self.size[loc] or 0 do
            local r = self.bags[loc][s]
            if r and r.id == item and not self:wornAt(loc, s) then
                self.worn[slot] = { id = item, c = loc, s = s }
                return
            end
        end
    end
    function c:unequipItem(slot) self.worn[slot] = nil end
    function c:canEquipItem() return true end
    function c:printToPlayer(t) self.said[#self.said + 1] = t end
    return c
end

local moves = 0
local function moveItem(charId, from, slot, to, qty)
    local c = chars[charId]
    local r = c and c.bags[from] and c.bags[from][slot]
    if not r or c:wornAt(from, slot) or c:getFreeSlotsCount(to) < 1 or qty ~= r.qty then
        return false, 'refused'
    end
    c.bags[from][slot] = nil
    c:put(to, r.id, r.qty)
    moves = moves + 1
    return true, ''
end

xi.v2 = { member = { perk = function() return true end, control = function() return 'owner' end } }
assert(loadfile(ROOT .. '/modules/custom/lua/bots_live_fixes.lua'))()
assert(loadfile(ROOT .. '/modules/custom/lua/squad_recruit_kit.lua'))()
local K = xi.recruits.kit
xi.recruits.tell = function() end

local OUTFIT = { [0] = SWORD, [2] = CROSSBOW, [3] = BOLT, [4] = HAT, [5] = BODYP }
local mate = { id = 7, mjob = 11, mlvl = 75, equip = { [11] = OUTFIT } }

-- ---------------------------------------------------------------- 1. issued gear goes into a wardrobe
print('== 1. issued pieces end in a wardrobe, the ammunition in the inventory')
BotMoveItem = moveItem
local body = character(21000001, 'Zell', { [INV] = 30, [W1] = 80, [W2] = 80 })
local changed, missing = K.outfit(body, mate, true, nil, OUTFIT)
check(changed and missing == 0, 'issued, nothing missing')
check(body:countIn(W1, SWORD) == 1 and body:countIn(W1, HAT) == 1 and body:countIn(W1, BODYP) == 1 and body:countIn(W1, CROSSBOW) == 1,
    'the four pieces sit in Mog Wardrobe 1')
check(body:countIn(INV, BOLT) == 99 and body:used(INV) == 1, 'only the stack of bolts in its inventory')
check(body:getEquipID(0) == SWORD and body:getEquipID(4) == HAT and body:getEquipID(2) == CROSSBOW and body:getEquipID(3) == BOLT,
    'all worn (from the wardrobe)')
check(body.worn[0].c == W1, 'the sword is worn from the wardrobe')
check(body:getCharVar('[RG]' .. SWORD) == 1 and body:getCharVar('[RN]' .. SWORD) == 1, 'marked as issued, once')
check(body:getLocalVar('SQUAD_AMMO_KIT') == 0, 'K.outfit alone sets no ammunition mark (K.dress does)')

print('== 1b. one free place in a full inventory is enough now')
local full = character(21000002, 'Ana', { [INV] = 30, [W1] = 80, [W2] = 80 })
for i = 1, 29 do full:put(INV, JUNK + i, 1) end
local outfit2 = { [0] = SWORD, [4] = HAT, [5] = BODYP }
changed, missing = K.outfit(full, mate, true, nil, outfit2)
check(missing == 0 and full:countIn(W1, SWORD) == 1 and full:countIn(W1, HAT) == 1 and full:countIn(W1, BODYP) == 1, 'three pieces through one free place')
check(full:getFreeSlotsCount() == 1, 'the free place is still free')
check(full:getEquipID(5) == BODYP, 'and worn')

print('== 1c. the first wardrobe full: the next one')
local w1full = character(21000003, 'Bo', { [INV] = 30, [W1] = 1, [W2] = 80 })
w1full:put(W1, JUNK, 1)
K.outfit(w1full, mate, true, nil, { [4] = HAT })
check(w1full:countIn(W2, HAT) == 1, 'in Mog Wardrobe 2')

-- ---------------------------------------------------------------- 2. the clean-up pass
print('== 2. what was issued into the inventory before goes to a wardrobe')
local old = character(21000004, 'Cy', { [INV] = 30, [W1] = 80, [W2] = 80 })
old:put(INV, HAT, 1)
old:setCharVar('[RG]' .. HAT, 1)
old:setCharVar('[RN]' .. HAT, 1)
old:put(INV, BODYP, 1)
old:setCharVar('[RG]' .. BODYP, 3) -- (its own starting piece the outfit uses)
old:put(INV, SWORD, 1)
old:setCharVar('[RG]' .. SWORD, 1)
old:setCharVar('[RN]' .. SWORD, 1)
old:equipItem(SWORD, INV, 0) -- (worn from the inventory: stays)
old:put(INV, BOLT, 60)
old:setCharVar('[RG]' .. BOLT, 2)
old:put(INV, JUNK, 1)
local before = moves
K.outfit(old, mate, false, nil, { [0] = SWORD, [3] = BOLT, [4] = HAT, [5] = BODYP })
check(old:countIn(W1, HAT) == 1 and old:countIn(INV, HAT) == 0, 'the issued hat moved')
check(old:countIn(W1, BODYP) == 1 and old:getCharVar('[RG]' .. BODYP) == 3, 'its own body piece moved, still its own (3)')
check(old:countIn(INV, SWORD) == 1 and old:getEquipID(0) == SWORD, 'the worn sword stays where it is')
check(old:countIn(INV, BOLT) == 60 and old:countIn(INV, JUNK) == 1, 'ammunition and its own things stay in the inventory')
check(moves - before == 2, 'two moves')
check(old:getEquipID(4) == HAT and old:getEquipID(5) == BODYP, 'and put on from the wardrobe')

-- ---------------------------------------------------------------- BotMoveItem missing: as before
print('== no BotMoveItem: the inventory, as before')
BotMoveItem = nil
local plain = character(21000005, 'Di', { [INV] = 30, [W1] = 80, [W2] = 80 })
changed, missing = K.outfit(plain, mate, true, nil, outfit2)
check(missing == 0 and plain:countIn(INV, SWORD) == 1 and plain:countIn(INV, HAT) == 1 and plain:used(W1) == 0, 'all in the inventory')
local tight = character(21000006, 'Ed', { [INV] = 30, [W1] = 80, [W2] = 80 })
for i = 1, 29 do tight:put(INV, JUNK + i, 1) end
changed, missing = K.outfit(tight, mate, true, nil, outfit2)
check(missing == 2, string.format('one free place: two pieces missing, as before (got %s)', tostring(missing)))
check(K.tidyIssued(tight) == 0, 'no clean-up without it')
BotMoveItem = function() return false, 'zoning' end
local refused = character(21000007, 'Fa', { [INV] = 30, [W1] = 80, [W2] = 80 })
changed, missing = K.outfit(refused, mate, true, nil, outfit2)
check(missing == 0 and refused:countIn(INV, SWORD) == 1 and refused:used(W1) == 0, 'a refused move: it stays in the inventory')
BotMoveItem = moveItem

-- ---------------------------------------------------------------- 3. the bots' ammunition restock
print('== 3. no Rusty Bolts over the outfit\'s Acid Bolts')
local owner = character(4, 'Jaymz', { [INV] = 30 })
local thf = character(21000010, 'Gin', { [INV] = 30, [W1] = 80, [W2] = 80 })
local free = character(21000011, 'Stray', { [INV] = 30, [W1] = 80, [W2] = 80 })
for _, b in ipairs({ thf, free }) do
    b:put(INV, CROSSBOW, 1)
    b:equipItem(CROSSBOW, INV, 2)
    function b:getPartyLeader() return owner end
end
GetPlayerByID = function(id) return chars[id] end
BotIsBot = function(id) return id >= 21000000 end
BotList = function() return { [thf:getID()] = { online = true }, [free:getID()] = { online = true } } end
thf:put(INV, ACID, 99)
thf:setLocalVar('SQUAD_AMMO_KIT', ACID)
check(L.kitAmmo(thf) == ACID and L.kitAmmo(free) == 0, 'the mark: the mate\'s outfit ammunition; none on a free bot')
L.fieldTopUp()
check(thf:countIn(INV, BOLT) == 0, 'the mate gets no bolts of the bots\' own')
check(thf:getEquipID(3) == ACID, 'its empty slot gets its outfit\'s Acid Bolts')
check(free:countIn(INV, BOLT) > 0 and free:getEquipID(3) == BOLT, 'a free bot still gets its bolts, worn')
check(L.supplyNeed(thf, 'ammo') == nil, 'no ammunition need is asked for (supplies)')
thf:setLocalVar('SQUAD_AMMO_KIT', 0)
thf:unequipItem(3)
thf:delItem(ACID, 99, INV)
clock = clock + 100
L.fieldTopUp()
check(thf:countIn(INV, BOLT) > 0, 'a mate whose outfit names no ammunition: restocked as before')

-- ---------------------------------------------------------------- 5. why a sell trip sold nothing
print('== 5. the line when nothing sold')
local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local s = f:read('*a')
    f:close()
    return s
end

local craftSrc = readAll(ROOT .. '/modules/custom/lua/bots_craft.lua')
local a = craftSrc:find('function C.unsoldReason(bot)', 1, true)
local b = a and craftSrc:find('\nend\n', a, true)
check(a and b, 'C.unsoldReason found')
local plan, room = { {}, {}, {} }, 0
local env = setmetatable({
    C = {}, BotAucCount = function() return 6 end,
    sellPlan = function() return plan[1], plan[2], false, {}, plan[3] end,
    wanted = function() return {} end, craftOfBot = function() return 1 end,
    listRoom = function() return room end,
}, { __index = _G })
local chunk = assert((loadstring or load)(craftSrc:sub(a, b + 4), '=unsoldReason'))
setfenv(chunk, env)
chunk()
local reason = env.C.unsoldReason
check(reason({}) == 'kept', 'nothing it may sell: kept')
plan = { { { id = 1 } }, {}, {} }
check(reason({}) == 'listings', 'worth a listing and no listing left: listings')
room = 2
check(reason({}) == nil, 'listings left: no special reason')
plan = { {}, { { id = 2 } }, {} }
check(reason({}) == nil, 'something for a shop: no special reason')

local talk = readAll(ROOT .. '/modules/custom/lua/bots_live_jobtalk.lua')
check(talk:find('sellkept  = {', 1, true) and talk:find('sellnone  = {', 1, true), 'the two new lines are there')
local _, uses = talk:gsub('or unsoldKey%(bot%)', '')
check(uses == 2, 'both sell answers use it')
local c1 = talk:find('local function unsoldKey(bot)', 1, true)
local c2 = c1 and talk:find('\nend\n', c1, true)
local keyOf = assert((loadstring or load)(talk:sub(c1, c2 + 4) .. 'return unsoldKey', '=unsoldKey'))()
local why
package.loaded['modules/custom/lua/bots_craft'] = { unsoldReason = function() return why end }
why = 'kept'
check(keyOf({}) == 'sellkept', 'kept: "all I carry is my own gear"')
why = 'listings'
check(keyOf({}) == 'sellbackn', 'listings: the old line')
why = nil
check(keyOf({}) == 'sellnone', 'else: no word about listings')
package.loaded['modules/custom/lua/bots_craft'] = {}
check(keyOf({}) == 'sellbackn', 'an older bots_craft.lua: as before')

-- ---------------------------------------------------------------- 4. a drop it won while your bag was full
-- (2026-12-15, the owner: mate inventory) watchLoot / giveWon are replaced by the kit's bag keeping (K.bagKeep), which hands
-- over every item that is not the kit's: test_squad_mate_bag.lua
print('== 4. a drop it won while your bag was full comes to you later (K.bagKeep)')
local recSrc = readAll(ROOT .. '/modules/custom/lua/squad_recruits.lua'):gsub('\r\n', '\n')
check(not recSrc:find('local function watchLoot', 1, true) and recSrc:find('R.bagKeep(bot, owner, e, r)', 1, true) ~= nil,
    'the hand-back is the kit\'s bag keeping now')
check(type(K.bagKeep) == 'function', 'K.bagKeep is there')
print(string.format('%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
