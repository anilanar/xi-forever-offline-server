-- Which monsters are on your party (late/zz_party_foes.lua), with stand-ins for the characters and the files.
--   luajit test_party_foes.lua <server root> [cost]       (cost: also how long one look takes, with real files in log/ of the folder it runs in)
local ROOT = assert(arg[1], 'usage: test_party_foes.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local clock, printed, written, override = 1000, {}, {}, nil
local realOpen, realPrint = io.open, print
package.preload['modules/module_utils'] = function() return true end
GetSystemTime = function() return clock end
BotIsBot      = function(id) return id >= 16000000 and id < 16002000 end
super         = function() return 'as released' end
print         = function(text) printed[#printed + 1] = text end
Module        = { new = function() return { addOverride = function(_, name, f) assert(name == 'xi.player.onGameIn'); override = f end } end }
io.open       = function(path, mode)
    assert(mode == 'w', 'it only writes')
    return { write = function(_, text) written[#written + 1] = { path = path, text = text } end, close = function() end }
end
dofile(ROOT .. '/modules/custom/late/zz_party_foes.lua')

local E = {}
E.__index = function(_, key) return E[key] or error('not in the stand-in: ' .. tostring(key)) end
function E:getID() return self.id end
function E:getName() return self.name end
function E:isMob() return self.kind == 'mob' end
function E:isAlive() return self.hp > 0 end
function E:isEngaged() return rawget(self, 'target') ~= nil end
function E:getTarget() return rawget(self, 'target') end
function E:getZoneID() return self.zone end
function E:getAllegiance() return self.side end
function E:getMainLvl() return self.lvl end
function E:getHPP() return self.hp end
function E:getPet() return rawget(self, 'pet') end
function E:getNotorietyList() return self.hate end
function E:getPartyWithTrusts() return self.party end
function E:addListener(event, name, f) assert(event == 'TICK' and name == 'PARTY_FOES'); rawset(self, 'tick', f) end

local function who(id, name) return setmetatable({ id = id, name = name, kind = 'pc', side = 1, zone = 145, hp = 100, lvl = 33, hate = {} }, E) end
local function monster(id, name, hp, on)
    local mob = setmetatable({ id = id, name = name, kind = 'mob', side = 0, zone = 145, hp = hp, lvl = 15, target = on }, E)
    if on then table.insert(on.hate, mob) end
    return mob
end

local owl, gimli, gandalf
local function party()
    owl, gimli, gandalf = who(1, 'Owl'), who(16002001, 'Gimli'), who(16002002, 'Gandalf')
    rawset(owl, 'party', { owl, gimli, gandalf })
    assert(override(owl, false, true) == 'as released')
end
-- a second later, with the ticks of the character in it. Gives what was written
local function second()
    clock, written = clock + 1, {}
    for _ = 1, 3 do owl.tick(owl) end
    return #written
end
local function names()
    local list = {}
    for id, by, you in (written[1] and written[1].text or ''):gmatch('"id":(%d+).-"by":(%d+),"you":(%d+)') do
        list[#list + 1] = id .. ':' .. by .. ':' .. you
    end
    return table.concat(list, ' ')
end

-----------------------------------
party()
check(second() == 0 and second() == 0, 'nothing on the party: no file')

local mendicant = monster(501, 'Yagudo_Mendicant', 62, gimli)
rawset(gimli, 'target', mendicant)
rawset(gandalf, 'target', mendicant)
check(second() == 1, 'you stand by and the mates fight: one report in a second')
check(written[1].path == 'log/foes_Owl.json', 'the file carries your name')
check(written[1].text:match('^{"time":1003,"zone":145,"foes":%[{"id":501,"name":"Yagudo_Mendicant","lvl":15,"hpp":62,"by":2,"you":0}%],"beats":3,"ms":%d+}\n$'), 'the report: ' .. written[1].text)

local piper  = monster(400, 'Yagudo_Piper', 100, gandalf)
local priest = monster(300, 'Yagudo_Priest', 100)
table.insert(owl.hate, piper)
rawset(owl, 'target', priest)
second()
check(names() == '501:2:0 300:1:1 400:0:0', 'an add, on two of you, once; and the one that you go for, which hates nobody yet: ' .. names())

rawset(owl, 'target', nil)
rawset(piper, 'target', nil)
second()
check(names() == '501:2:0', 'one that walks home is gone: ' .. names())

local wyvern, bat = who(9000, 'Wyvern'), nil
bat = monster(600, 'Bat', 40, wyvern)
rawset(gandalf, 'pet', wyvern)
second()
check(names() == '501:2:0 600:0:0', 'one that is on a pet: ' .. names())
rawset(gandalf, 'pet', nil)

rawset(gimli, 'target', gandalf)
rawset(gandalf, 'target', nil)
second()
check(names() == '501:0:0', 'a mate that is somebody\'s target is no monster: ' .. names())

rawset(gimli, 'zone', 100)
check(second() == 1 and written[1].text:find('"foes":[]', 1, true), 'the last one is out of here: one empty report')
check(second() == 0, 'and then nothing')
rawset(gimli, 'zone', 145)

second()
rawset(mendicant, 'hp', 0)
check(second() == 1 and written[1].text:find('"foes":[]', 1, true), 'a dead one is not reported')

rawset(mendicant, 'hp', 5)
second()
party()
check(second() == 1 and written[1].text:find('"foes":[]', 1, true), 'another area: the old report is taken back')

for i = 1, 40 do monster(700 + i, 'Bee"\\', 100, owl) end
second()
check(select(2, written[1].text:gsub('"name":"Bee"', '')) == 24 and #written[1].text < 4096, 'many: a report that stays small, and names cannot break it')

local bot = who(16000005, 'Kikiri')
override(bot, false, true)
check(rawget(bot, 'tick') == nil, 'the bots of the world report nothing')

owl.getNotorietyList = nil
rawset(owl, 'hate', nil)
second()
second()
check(#printed == 1 and not printed[1]:find('%%'), 'something is wrong: one line in the log, and no more within a minute')

io.open, print = realOpen, realPrint
if arg[2] == 'cost' then
    for _, many in ipairs({ 0, 1, 6, 24 }) do
        party()
        for i = 1, 3 do rawset(owl.party, 3 + i, who(16002002 + i, 'Mate')) end
        for i = 1, many do
            local mob = monster(800 + i, 'Yagudo_Mendicant', 50, owl.party[i % 6 + 1])
            for _, member in ipairs(owl.party) do if member ~= rawget(mob, 'target') then table.insert(member.hate, mob) end end
        end
        local looks, began = many == 0 and 100000 or 2000, os.clock()
        for _ = 1, looks do clock = clock + 1; owl.tick(owl) end
        io.write(string.format('%d monsters: %.4f ms for one look\n', many, (os.clock() - began) * 1000 / looks))
    end
end

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
