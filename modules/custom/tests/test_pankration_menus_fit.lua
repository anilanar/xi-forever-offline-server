-- (2026-12-18, Hexblood's ticket kupo-105) Every !pitshop menu fits the one chat packet it travels in (150 bytes: the
-- title and every choice, each in quotes), and every chat line fits too. Before: the experience rings menu was 213
-- bytes (the Champion's Ring read "+", the Pankrator's Ring and Back were missing), each ring's question was 154 to
-- 159 (its answers were cut, the rings could not be bought), and the skill rings' first page was over with two owned.
-- Stand-ins for the module system and the game; nothing is written.
--   python <kit>/dev/coop-tests/run_lua.py test_pankration_menus_fit.lua <server root>
local SERVER = assert(arg[1], 'usage: test_pankration_menus_fit.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local COLOSSEUM = 71
xi = {
    item = { MANDRAGORA_BELT = 15299, GOBLIN_BELT = 15929, WORM_BELT = 15298, KUPO_SHIELD = 16185 },
    zone = { THE_COLOSSEUM = COLOSSEUM },
    msg = { channel = { SYSTEM_3 = 29 }, basic = { ITEM_UNABLE_TO_USE_2 = 92 } },
    effect = { DEDICATION = 249 },
    slot = { RING1 = 13, RING2 = 14 },
    module = {},
    itemUtils = { addItemExpEffect = function() end },
}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name) return { name = name, addOverride = function() end } end
    xi.module.registerCommand = function() end
    return true
end
npcUtil = { giveItem = function(player, itemId) table.insert(player.items, { id = itemId, charges = 1 }); return true end }

for _, file in ipairs({ 'data', 'exp_rings', 'rings', 'shop', 'zandjarl' }) do
    dofile(SERVER .. '/modules/pankration/lua/pankration_' .. file .. '.lua')
end

local P = xi.pankration
local zandjarl = {}
local zone = { queryEntitiesByName = function(_, name) return name == 'Zandjarl' and { zandjarl } or {} end }

local function newPlayer(wins, jettons, owned)
    local p = { lines = {}, items = {}, vars = { [P.vars.WINS] = wins }, jettons = jettons, menus = 0 }
    for _, id in ipairs(owned or {}) do table.insert(p.items, { id = id, charges = 1 }) end
    p.printToPlayer = function(self, text) table.insert(self.lines, text) end
    p.getZoneID = function() return COLOSSEUM end
    p.getZone = function() return zone end
    p.checkDistance = function() return 2 end
    p.getCurrency = function(self) return self.jettons end
    p.delCurrency = function(self, _, n) self.jettons = self.jettons - n end
    p.findItem = function(self, id) for _, i in ipairs(self.items) do if i.id == id then return { getCurrentCharges = function() return i.charges end } end end end
    p.hasItem = function(self, id) return self:findItem(id) ~= nil end
    p.delItem = function() return true end
    p.getEquipID = function() return 0 end
    p.getCharVar = function(self, k) return self.vars[k] or 0 end
    p.setCharVar = function(self, k, v) self.vars[k] = v end
    p.hasStatusEffect = function() return false end
    p.timer = function(self, _, fn) fn(self) end
    p.customMenu = function(self, menu) self.menu = menu; self.menus = self.menus + 1 end
    return p
end

-- what the client is sent: "title""choice""choice"...
local function wire(menu)
    local out = '"' .. menu.title .. '"'
    for _, option in ipairs(menu.options) do out = out .. '"' .. option[1] .. '"' end
    return out
end

-- every menu reachable from !pitshop without buying anything: each one is looked at once
local function walk(p, label)
    local seen, labels, worst = {}, {}, 0
    local function visit(depth)
        local menu = p.menu
        if not menu then return end
        local sent = wire(menu)
        worst = math.max(worst, #sent)
        check(#sent <= 150, label .. ': ' .. #sent .. ' bytes: ' .. sent)
        check(#sent == P.menuBytes(menu), 'menuBytes counts what is sent')
        if seen[sent] or depth > 12 then return end
        seen[sent] = true
        for _, option in ipairs(menu.options) do
            labels[option[1]] = true
            if option[1] ~= 'Buy it' and option[1] ~= 'Recharge it' then
                p.menu = nil
                option[2](p)
                visit(depth + 1)
                p.menu = menu
            end
        end
    end
    P.shopMenu(p)
    visit(0)
    for _, line in ipairs(p.lines) do check(#line <= 150, label .. ': a chat line of ' .. #line .. ' bytes: ' .. line) end
    return labels, worst
end

local rings, skill = P.expRings, P.skillRings
local everyRing = {}
for _, r in ipairs(rings) do everyRing[#everyRing + 1] = r.itemId end
local everySkill = {}
for _, r in ipairs(skill) do everySkill[#everySkill + 1] = r.itemId end

-- ---- a new trainer ----
local labels = walk(newPlayer(0, 0), 'new trainer')
for _, r in ipairs(rings) do
    check(labels[string.format('%s: +%d%%, %d jettons', r.name, r.power, r.price)], 'new trainer: ' .. r.name .. ' is listed whole')
end
check(labels['Back'] and labels['More'] and labels['No'] and labels['Never mind'], 'new trainer: Back, More, No and Never mind are all there')
check(labels['Mandragora Belt: 500 jettons'] and labels['Kupo Shield: 100000 jettons'], 'the prizes are still listed')

-- ---- 30 wins, very rich, owning what makes the lines longest ----
for _, case in ipairs({
    { '30 wins, two exp rings', 30, 123456789, { rings[1].itemId, rings[3].itemId } },
    { '30 wins, every skill ring', 99, 999999999, everySkill },
    { '30 wins, two skill rings', 30, 5, { skill[1].itemId, skill[2].itemId } },
    { 'every ring there is', 500, 2147483647, (function() local all = {} for _, id in ipairs(everyRing) do all[#all + 1] = id end for _, id in ipairs(everySkill) do all[#all + 1] = id end return all end)() },
}) do
    local found = walk(newPlayer(case[2], case[3], case[4]), case[1])
    local n = 0
    for _, r in ipairs(skill) do if found[r.name] or found[r.name .. ' (you have it)'] then n = n + 1 end end
    check(n == #skill, case[1] .. ': all ' .. #skill .. ' skill rings can be reached: ' .. n)
    n = 0
    for _, r in ipairs(rings) do
        if found[string.format('%s: +%d%%, %d jettons', r.name, r.power, r.price)] or found[r.name .. ' (you have it)'] then n = n + 1 end
    end
    check(n == #rings, case[1] .. ': all four experience rings can be reached: ' .. n)
end

-- ---- buying an experience ring works through the menus ----
local p = newPlayer(0, 5000)
P.shopMenu(p)
local function pick(prefix)
    for _, option in ipairs(p.menu.options) do
        if option[1]:sub(1, #prefix) == prefix then p.menu = nil; option[2](p); return true end
    end
    error('no choice ' .. prefix .. ' in ' .. wire(p.menu))
end
pick('Experience rings'); pick('More'); pick('Champion')
check(p.menu.title == 'Buy the Champion\'s Ring for 3000 jettons?' and p.menu.options[1][1] == 'Buy it' and p.menu.options[2][1] == 'No', 'the question and both answers')
check(p.lines[#p.lines]:find('+75% experience for up to 180 min', 1, true) ~= nil, 'what the ring does is in the chat log')
pick('Buy it')
check(p:hasItem(rings[3].itemId) and p.jettons == 2000, 'the Champion\'s Ring is bought through the menus')

-- ---- fitMenu by itself ----
local function menuOf(title, names)
    local options = {}
    for i, name in ipairs(names) do options[i] = { name, function(q) q.picked = name end } end
    return { title = title, options = options, onStart = 'kept' }
end
local q = newPlayer(0, 0)
local small = menuOf('Short', { 'One', 'Two', 'Back' })
check(P.fitMenu(q, small) == small, 'a menu that fits is sent as it is')

local long = menuOf('Pick one of these', { string.rep('a', 40), string.rep('b', 40), string.rep('c', 40), string.rep('d', 40), 'Back' })
local first = P.fitMenu(q, long)
check(first ~= long and #long.options == 5, 'the menu handed in is not changed')
check(first.onStart == 'kept' and first.title == 'Pick one of these', 'its other fields and its title are kept')
check(#wire(first) <= 150 and first.options[#first.options][1] == 'More' and #first.options == 3, 'first page: two choices and More: ' .. wire(first))
first.options[1][2](q)
check(q.picked == string.rep('a', 40), 'a choice still does what it did')
first.options[#first.options][2](q)
check(q.menu and #wire(q.menu) <= 150 and q.menu.options[1][1] == string.rep('c', 40) and q.menu.options[#q.menu.options][1] == 'Back', 'More shows the rest, the way out last: ' .. wire(q.menu))
check(#q.lines == 0, 'nothing is said in the chat log when the title fits')

-- a long question with short answers: said in full in the chat log, shortened in the menu, both answers there
local question = menuOf('Buy the thing that ' .. string.rep('does a great deal ', 9) .. 'for 100 jettons?', { 'Buy it', 'No' })
q = newPlayer(0, 0)
local asked = P.fitMenu(q, question)
check(#wire(asked) <= 150 and #asked.options == 2 and asked.options[1][1] == 'Buy it' and asked.options[2][1] == 'No', 'a long question keeps both answers: ' .. wire(asked))
check(asked.title:sub(-3) == '...' and table.concat(q.lines, ' ') == question.title, 'the whole question is in the chat log, in lines')
for _, line in ipairs(q.lines) do check(#line <= 150, 'each of those lines fits') end

-- a title and choices that are all too long
local hard = menuOf(string.rep('T', 140), { string.rep('x', 100), string.rep('y', 100), 'Back' })
q = newPlayer(0, 0)
local page = P.fitMenu(q, hard)
check(#wire(page) <= 150 and page.options[1][1] == string.rep('x', 100) and page.options[2][1] == 'More', 'the worst case still fits: ' .. #wire(page))
page.options[2][2](q)
check(#wire(q.menu) <= 150 and q.menu.options[1][1] == string.rep('y', 100), 'and its second page')
q.menu.options[#q.menu.options][2](q)
check(q.menu.options[#q.menu.options][1] == 'Back' or q.menu.options[1][1] == 'Back', 'the way out is reached')
check(#q.lines == 1, 'the long title is said once, not on every page: ' .. #q.lines)

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
