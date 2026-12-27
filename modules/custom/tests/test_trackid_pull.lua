-- /trackid pull (addons/trackid/trackid.lua, Anil, coordinator issue 506). The real addon runs with a stand-in Ashita; what it sends
-- is then read by the server's own squad_camp_ids.lua. Nothing is written.
--   luajit test_trackid_pull.lua <server>/modules/custom/lua          (the addon is taken from <server>/addons/trackid)
local LUA = assert(arg[1], 'usage: test_trackid_pull.lua <lua folder>')
local ADDON = LUA .. '/../../../addons/trackid'
local I = dofile(LUA .. '/squad_camp_ids.lua')
local passed, failed = 0, 0
local realPrint = print
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function has(t, n) return tostring(t):find(n, 1, true) ~= nil end

-- Ashita's table and string helpers, as far as trackid uses them
local tmeta = { __index = { append = function(t, v) t[#t + 1] = v end } }
function T(t) return setmetatable(t, tmeta) end
function string.fmt(s, ...) return string.format(s, ...) end
function string.append(a, b) return a .. b end
function string.args(s) local t = {} for w in s:gmatch('%S+') do t[#t + 1] = w end return t end
function string.any(s, ...) for _, v in ipairs({ ... }) do if s == v then return true end end return false end

local W = { clock = 100, zone = 100, target = 0, loaded = {}, sent = {}, out = {}, handlers = {}, watch = {} }
print = function(s) W.out[#W.out + 1] = tostring(s) end
addon = { path = ADDON:gsub('/', package.config:sub(1, 1)) }
ashita = { time = { get_tick64 = function() return W.clock * 1000 end }, misc = { play_sound = function() end },
           events = { register = function(name, _, fn) W.handlers[name] = fn end } }
local party = { GetMemberZone = function() return W.zone end, GetMemberIsActive = function() return 1 end, GetMemberServerId = function() return 1 end }
local target = { GetTargetIndex = function() return W.target end, GetIsSubTargetActive = function() return 0 end }
local entity = { GetName = function(_, i) return W.loaded[i] end, GetServerId = function(_, i) return W.loaded[i] and 0x01000000 + W.zone * 4096 + i or 0 end }
AshitaCore = {
    GetMemoryManager = function() return { GetParty = function() return party end, GetTarget = function() return target end, GetEntity = function() return entity end } end,
    GetResourceManager = function() return { GetString = function(_, _, id) return 'Zone ' .. id end } end,
    GetPacketManager = function() return { AddOutgoingPacket = function() end } end,
    GetChatManager = function() return { QueueCommand = function(_, mode, line) W.sent[#W.sent + 1] = { line = line, at = W.clock, mode = mode } end } end,
}
local same = function(s) return s end
package.loaded['common'] = true
package.loaded['chat'] = { header = same, message = same, success = same, warning = same, error = same, color1 = function(_, s) return s end }
package.loaded['imgui'] = setmetatable({}, { __index = function() return function() end end })
package.loaded['settings'] = { load = function(d) W.settings = d; return d end, register = function() end, save = function() end }
ImGuiWindowFlags_AlwaysAutoResize, ImGuiWindowFlags_NoFocusOnAppearing, ImGuiWindowFlags_NoNav = 1, 2, 4
rawset(_G, 'T', T)
assert(loadfile(ADDON .. '/trackid.lua'))()

local function cmd(line, wait)
    W.sent, W.out = {}, {}
    local e = { command = line }
    W.handlers.command(e)
    check(e.blocked == true, line .. ' is taken by the addon')
    for _ = 1, wait or 40 do W.clock = W.clock + 0.5; W.handlers.d3d_present() end
    W.clock = W.clock + 10
    return table.concat(W.out, '\n')
end
local function line(i) return W.sent[i] and W.sent[i].line or 'nothing' end

-- West Ronfaure (100): 126 is a Forest Hare in the zone's data
local out = cmd('/trackid pull 126')
check(#W.sent == 1 and line(1) == '/say !squad camp want add #126' and W.sent[1].mode == 1, 'a hex id: ' .. line(1))
check(has(out, 'Forest Hare (126)'), 'and it says which one: ' .. out)
cmd('/tid pull 126,0d3 17187111')
check(line(1) == '/say !squad camp want add #126,#0D3,#127', 'several, with commas and spaces, a full id too: ' .. line(1))
cmd('/trackid pull 126,126')
check(line(1) == '/say !squad camp want add #126', 'the same one twice: once')
out = cmd('/trackid pull 17199251')
check(#W.sent == 0 and has(out, 'not a mob of this zone'), 'a full id of another zone: ' .. out)
out = cmd('/trackid pull 126,hare')
check(#W.sent == 0 and has(out, 'Not a valid ID: hare'), 'one bad word: nothing is sent: ' .. out)
out = cmd('/trackid pull')
check(#W.sent == 0 and has(out, 'Usage: /trackid pull'), 'nothing named: ' .. out)

-- the number the game shows: 17187110 shows as 110
W.target = 0x126
cmd('/trackid pull #110')
check(line(1) == '/say !squad camp want add #126', '#110 with the hare as target is 126: ' .. line(1))
W.target = 0
out = cmd('/trackid pull #110')
check((#W.sent == 0 and has(out, 'fits') and has(out, '(126)')) or line(1) == '/say !squad camp want add #126', '#110 without a target never guesses: ' .. out)

out = cmd('/trackid pull t')
check(#W.sent == 0 and has(out, 'You have no target'), 'no target: ' .. out)
W.target = 0x127
cmd('/trackid pull t')
check(line(1) == '/say !squad camp want add #127', 'the target: ' .. line(1))

out = cmd('/trackid pull watch')
check(#W.sent == 0 and has(out, 'You watch nothing'), 'an empty watch list: ' .. out)
for i = 1, 20 do W.settings.watch:append({ zone = 100, index = 0x100 + i, label = 'Hare' }) end
W.settings.watch:append({ zone = 103, index = 0x050, label = 'elsewhere' })
out = cmd('/trackid pull watch')
check(#W.sent == 2 and W.sent[2].at - W.sent[1].at >= 2.5, '20 watched: two lines, not too close together: ' .. #W.sent)
local got = {}
for _, s in ipairs(W.sent) do
    check(#s.line <= 120, 'a chat line fits: ' .. #s.line)
    for id in s.line:match('^/say !squad camp want add (.*)$'):gmatch('[^,]+') do got[#got + 1] = I.parse(id, 100) end
end
check(#got == 20 and got[1] == 0x101 and got[20] == 0x114, 'the server reads all 20, and none of the other zone')
check(has(out, 'and 12 more'), 'the chat names some of them: ' .. out)

cmd('/trackid pull watch', 1)
W.sent = {}
W.handlers.packet_in({ id = 0x000A, data = '', size = 0 })
for _ = 1, 20 do W.clock = W.clock + 0.5; W.handlers.d3d_present() end
check(#W.sent == 0, 'a zone change drops what was still to be sent')

cmd('/trackid pull off')
check(#W.sent == 1 and line(1) == '/say !squad camp want remove ids', 'off: ' .. line(1))
out = cmd('/trackid help')
check(has(out, 'pull off') and has(out, 'pull <ids>'), 'help names it')
cmd('/trackid 126')
check(#W.sent == 0, 'plain tracking sends no squad command')

print = realPrint
io.write(string.format('\ntest_trackid_pull: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
