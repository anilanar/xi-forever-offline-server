-- Stand-in test for modules/custom/lua/new_year_world.lua (phase 5: talk, squad mates, bots, the package)
-- (run from a scratch copy of the server dir: luajit test_new_year_world.lua <server dir>)
local server = arg[1] or '.'
package.path = server .. '/?.lua;' .. package.path
local checks, failed = 0, 0
local function ok(cond, what)
    checks = checks + 1
    if not cond then
        failed = failed + 1
        print('FAIL: ' .. what)
    end
end

local rolls = {}
math.random = function(a, b)
    local r = table.remove(rolls, 1)
    if a == nil then return r or 0.99 end
    if r ~= nil then return math.max(a, math.min(b or a, r)) end
    return a
end
local clock = 100000
os.time = function(t) if t then return 0 end return clock end

xi = {
    msg = { channel = { SYSTEM_3 = 29, PARTY = 4 } },
    module = {},
    server = { onTimeServerTick = function() end },
    player = { onGameIn = function() end },
}
local listeners = {}
xi.newYear = {
    state = { active = true },
    animal = function() return { name = 'Sheep', key = 'sheep', family = { 'Fortune Ram' } } end,
    eventYear = function() return 2027 end,
    onChange = function(fn) table.insert(listeners, fn) end,
    creatures = { state = { shown = { [100] = 'sheep' } } },
}
local vday = 500
function VanadielUniqueDay() return vday end

local overrides = {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name) return { name = name, addOverride = function(self, t, fn) overrides[t] = fn end } end
    return true
end
package.preload['modules/custom/lua/kit_paths'] = function() return { kit = '/tmp/ny_world_kit/' } end
os.execute('rm -rf /tmp/ny_world_kit && mkdir -p /tmp/ny_world_kit/squad-chat')
local function call(target, ...)
    local fn = overrides[target]
    setfenv(fn, setmetatable({ super = function() end }, { __index = _G }))
    return fn(...)
end

local m = dofile(server .. '/modules/custom/lua/new_year_world.lua')
local N = xi.newYear
local W = N.world
ok(m and m.name == 'new_year_world', 'the module loads')
W.NOW_FILE = '/tmp/ny_world_kit/festival_now.txt'

-- town talk
rolls = { 0.1, 1 }
local line = N.chatLine(231)
ok(line and line:find('Year of the Sheep', 1, true), 'a town crowd line about the New Year, with the year\'s animal')
rolls = { 0.9 }
ok(N.chatLine(231) == nil, 'three in four are ordinary lines')
rolls = { 0.1 }
ok(N.chatLine(100) == nil, 'not in the fields')
rolls = { 0.1, 1 }
ok(N.chatLine(245) ~= nil, 'Jeuno too')
rolls = { 0.1, 1 }
local a, b = N.chatPair(234)
ok(a == 'Happy New Year!' and b:find('Sheep', 1, true), 'a pair of lines')

-- crowds_chat asks the New Year too
local cc = io.open(server .. '/modules/custom/lua/crowds_chat.lua'):read('*a')
local s1 = cc:find('local function festivals()', 1, true)
local s2 = cc:find('local function festivalPair', 1, true)
local s3 = s2 and cc:find('\nend', s2, true)
ok(s1 and s2 and s3, 'crowds_chat.lua has the festival hooks')
local chunk = cc:sub(s1, s3 + 4) .. '\nreturn festivalLine, festivalPair\n'
local fLine, fPair = loadstring(chunk)()
local doll = xi.dollFestival
xi.dollFestival = nil
rolls = { 0.1, 1 }
ok(type(fLine(231)) == 'string' and fLine ~= nil, 'crowds_chat asks the New Year (no Doll Festival loaded)')
xi.dollFestival = { chatLine = function() return nil end, chatPair = function() return nil end }
rolls = { 0.1, 1 }
local fa, fb = fPair(231)
ok(fa == 'Happy New Year!' and fb ~= nil, 'and after the Doll Festival has nothing to say')
xi.dollFestival = doll

-- festival_now.txt
listeners[1](true)
local text = io.open(W.NOW_FILE):read('*a')
ok(text:find('Year of the Sheep', 1, true) and text:find('Fortune Ram', 1, true), 'the chat AIs are told it is the New Year')
listeners[1](false)
ok(io.open(W.NOW_FILE):read('*a') == '', 'off: cleared')
local f = io.open(W.NOW_FILE, 'w'); f:write('The Doll Festival is on.\n'); f:close()
listeners[1](false)
ok(io.open(W.NOW_FILE):read('*a') == 'The Doll Festival is on.\n', 'another festival\'s line is left alone')

-- players
local function newPlayer(zone, id)
    local p = { id = id or 1, zone = zone, vars = {}, said = {}, timers = {}, party = nil, name = 'Hurami' }
    function p:getID() return self.id end
    function p:getName() return self.name end
    function p:getZoneID() return self.zone end
    function p:getCharVar(k) return self.vars[k] or 0 end
    function p:setCharVar(k, v) self.vars[k] = v end
    function p:printToPlayer(text, ch, who) table.insert(self.said, { text = text, ch = ch, who = who }) end
    function p:getPartyWithTrusts() return self.party or { self } end
    function p:timer(ms, fn) table.insert(self.timers, fn) end
    function p:getLocalVar(k) return self.lv and self.lv[k] or 0 end
    function p:getPacketName() return self.pname end
    return p
end
local function mate(id, name)
    local e = newPlayer(100, id)
    e.lv = { SQUAD_ID = 1 }
    e.pname = name
    return e
end

-- squad mates notice (written line when squad chat is off)
local p = newPlayer(100)
p.vars.SQUAD_CHAT_OFF = 1
ok(W.mateNotice(p) == false, 'no squad mates: nothing')
p.party = { p, mate(2, 'Rayne') }
rolls = { 1, 1 }
ok(W.mateNotice(p) == true, 'a squad mate notices the New Year')
local last = p.said[#p.said]
ok(last.who == 'Rayne' and last.ch == 4 and last.text:find('Hurami', 1, true), 'in party chat, by name')
ok(W.mateNotice(p) == false, 'once a Vana\'diel day')
vday = vday + 1
p.zone = 101
ok(W.mateNotice(p) == false, 'not in a field without the family')
p.zone = 231
ok(W.mateNotice(p) == true, 'in a town, the next day')

-- with squad chat on: the AI gets the moment, the written line waits
local q = newPlayer(100)
q.party = { q, mate(3, 'Selh') }
vday = vday + 1
ok(W.mateNotice(q) == true and #q.timers == 1, 'squad chat on: the AI is asked, a fallback waits')
local inTxt = io.open('/tmp/ny_world_kit/squad-chat/in.txt'):read('*a')
ok(inTxt:find('LOVEEV\tSelh\tIt is the New Year', 1, true) ~= nil, 'the moment goes to the squad chat AI')
q.timers[1](q)
ok(#q.said == 1, 'no AI answer: the written line')

-- bots
local botSaid = {}
function BotChat(id, kind, text) table.insert(botSaid, { id = id, kind = kind, text = text }) end
function BotIsBot(id) return id >= 1000 end
local zonePlayers = { [100] = { newPlayer(100, 1001), newPlayer(100, 1) }, [231] = { newPlayer(231, 1002) } }
function GetZone(id) return { getPlayers = function() return zonePlayers[id] or {} end } end
rolls = { 0.01, 1, 0.01, 1 }
local n = W.botTick(clock)
ok(n == 2, 'bot players in the family\'s field and in town say something')
local kinds = {}
for _, s in ipairs(botSaid) do kinds[s.id] = s.text; ok(s.kind == 0, 'they /say it') end
ok(kinds[1001] and kinds[1002] and not kinds[1], 'only bots')
ok(W.botTick(clock + 10) == 0, 'not again until the next round')

-- the package
local sent = {}
function SendItemToDeliveryBox(name, id, qty, from) table.insert(sent, { name, id, qty, from }); return 0 end
local r = newPlayer(231)
ok(W.deliver(r) == true and #sent == 3, 'the New Year\'s Day package: Popstars, Brilliant Snow and a Galette')
ok(sent[1][4] == 'M.H.M.U.' and sent[1][2] == 4215 and sent[1][3] == 3, 'from the Mog House Management Union')
ok(r.vars['[NewYear]Box'] == 2027, 'once a New Year')
ok(W.deliver(r) == false and #sent == 3, 'not twice')
N.LATER = false
local r2 = newPlayer(231, 7)
sent = {}
W.deliver(r2)
ok(#sent == 2, 'era only: no Galette')
N.LATER = nil
local bot = newPlayer(231, 1005)
sent = {}
ok(W.deliver(bot) == false and #sent == 0, 'bot players get none')

-- login: the package, then the mate notice a moment later; zoning: no package
local s = newPlayer(231, 8)
sent = {}
call('xi.player.onGameIn', s, false, false)
ok(#sent == 3 and #s.timers == 1, 'logging in: the package, and a squad mate may speak')
sent = {}
local z = newPlayer(231, 10)
call('xi.player.onGameIn', z, false, true)
ok(#sent == 0, 'zoning: no package')

-- off: nothing
N.state.active = false
rolls = { 0.1 }
ok(N.chatLine(231) == nil, 'off: no town talk')
local t = newPlayer(231, 9)
ok(W.deliver(t) == false, 'off: no package')
clock = clock + 1000
ok(W.botTick(clock) == 0, 'off: bots quiet')

print(string.format('%d checks, %d failed', checks, failed))
os.exit(failed == 0 and 0 or 1)
