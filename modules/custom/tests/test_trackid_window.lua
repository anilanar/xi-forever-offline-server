-- The NM window of trackid (addons/trackid/trackid.lua and data/nms.lua, Anil, coordinator issue 513). The real addon runs with a
-- stand-in Ashita and a stand-in ImGui that notes what is drawn and presses buttons. Nothing is written.
--   luajit test_trackid_window.lua <server>/modules/custom/lua          (the addon is taken from <server>/addons/trackid)
local LUA = assert(arg[1], 'usage: test_trackid_window.lua <lua folder>')
local ADDON = LUA .. '/../../../addons/trackid'
local passed, failed = 0, 0
local realPrint = print
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function has(t, n) return tostring(t):find(n, 1, true) ~= nil end

local tmeta = { __index = { append = function(t, v) t[#t + 1] = v end } }
function T(t) return setmetatable(t, tmeta) end
function string.fmt(s, ...) return string.format(s, ...) end
function string.append(a, b) return a .. b end
function string.args(s) local t = {} for w in s:gmatch('%S+') do t[#t + 1] = w end return t end
function string.any(s, ...) for _, v in ipairs({ ... }) do if s == v then return true end end return false end

local W = { clock = 100, zone = 100, handlers = {}, saves = 0, scans = 0 }
print = function() end
addon = { path = ADDON:gsub('/', package.config:sub(1, 1)) }
ashita = { time = { get_tick64 = function() return W.clock * 1000 end }, misc = { play_sound = function() end },
           events = { register = function(name, _, fn) W.handlers[name] = fn end } }
local party = { GetMemberZone = function() return W.zone end, GetMemberIsActive = function() return 1 end, GetMemberServerId = function() return 1 end }
AshitaCore = {
    GetMemoryManager = function() return { GetParty = function() return party end, GetEntity = function() return { GetName = function() end } end } end,
    GetResourceManager = function() return { GetString = function(_, _, id) return 'Zone ' .. id end } end,
    GetPacketManager = function() return { AddOutgoingPacket = function(_, id) if id == 0xF4 then W.scans = W.scans + 1 end end } end,
    GetChatManager = function() return { QueueCommand = function() end } end,
}
local same = function(s) return s end
package.loaded['common'] = true
package.loaded['chat'] = { header = same, message = same, success = same, warning = same, error = same, color1 = function(_, s) return s end }
package.loaded['settings'] = { load = function(d) W.settings = d; return d end, register = function() end, save = function() W.saves = W.saves + 1 end }

-- ImGui: what stands in the windows of one frame. W.press is the button to press; W.open unfolds the header; W.close shuts the window.
local G = { depth = {} }
local function push(what) G.depth[what] = (G.depth[what] or 0) + 1 end
local function pop(what, n) G.depth[what] = (G.depth[what] or 0) - (n or 1); check(G.depth[what] >= 0, what .. ' closed once too often') end
local function formatted(s) check(not has(s, '%'), 'a percent sign reaches a text that is read as a format: ' .. tostring(s)) end
local function button(label)
    check(not G.buttons[label], 'a button of its own: ' .. label)
    G.buttons[label] = true
    G.lines[#G.lines + 1] = '[' .. label:gsub('##.*', '') .. ']'
    G.last = label
    if W.press == label then W.press = nil return true end
    return false
end
local imgui = {
    SetNextWindowBgAlpha = same, SetNextWindowSize = same, Separator = same, SameLine = same, GetFontSize = function() return 13 end,
    Begin = function(title, open) push('window') G.title = title; G.titles[#G.titles + 1] = title
        if W.close and has(title, 'trackid_nms') then open[1] = false; W.close = nil end return true end,
    End = function() pop('window') end,
    BeginGroup = function() push('group') end, EndGroup = function() pop('group') end,
    PushTextWrapPos = function() push('wrap') end, PopTextWrapPos = function() pop('wrap') end,
    PushStyleColor = function(_, c) assert(type(c) == 'table') push('color') end, PopStyleColor = function(n) pop('color', n) end,
    BeginTooltip = function() push('tip') end, EndTooltip = function() pop('tip') end,
    IsItemHovered = function() return true end,
    Button = button,
    CollapsingHeader = function(label) G.header = label return W.open end,
    TextUnformatted = function(s) assert(type(s) == 'string') if (G.depth.tip or 0) > 0 then G.tips[#G.tips + 1] = s else G.lines[#G.lines + 1] = s end end,
    Text = function(s) formatted(s) end, TextDisabled = function(s) formatted(s) G.overlay[#G.overlay + 1] = s end,
    TextColored = function(_, s) formatted(s) G.overlay[#G.overlay + 1] = s end,
}
package.loaded['imgui'] = imgui
ImGuiWindowFlags_AlwaysAutoResize, ImGuiWindowFlags_NoFocusOnAppearing, ImGuiWindowFlags_NoNav = 1, 2, 4
ImGuiCond_FirstUseEver, ImGuiCol_Text, ImGuiCol_Button = 4, 0, 21
assert(loadfile(ADDON .. '/trackid.lua'))()

local function frame()
    W.clock = W.clock + 0.1
    G.title, G.titles, G.header, G.lines, G.tips, G.overlay, G.buttons = nil, {}, nil, {}, {}, {}, {}
    W.handlers.d3d_present()
    for what, n in pairs(G.depth) do check(n == 0, what .. ' is closed again') end
    return table.concat(G.lines, '\n')
end
local function press(label) W.press = label; frame(); check(W.press == nil, 'the button is there: ' .. label); return frame() end
local function cmd(line) local e = { command = line } W.handlers.command(e) check(e.blocked == true, line .. ' is taken') end
local function watched(zone)
    local t = {}
    for _, w in ipairs(W.settings.watch) do if w.zone == zone then t[#t + 1] = ('%03X'):format(w.index) end end
    return table.concat(t, ' ')
end

-- Opening and closing
frame()
check(#G.titles == 0, 'closed at first')
cmd('/trackid ui')
local out = frame()
check(G.title == 'NMs of Zone 100###trackid_nms' and W.settings.window == true and W.saves == 1, 'open, and remembered: ' .. tostring(G.title))
cmd('/tid ui')
frame()
check(#G.titles == 0 and W.settings.window == false, '/tid ui closes it')
cmd('/tid ui'); W.close = true; frame(); frame()
check(#G.titles == 0 and W.settings.window == false, 'so does its own X')
cmd('/trackid ui')

-- West Ronfaure: Jaggedy-Eared Jack (127) comes from one Forest Hare (126)
out = frame()
check(has(out, "[Watch]\nJaggedy-Eared Jack  Lv.9-10  #111 (127)\nPlaceholder: Forest Hare #110 (126)"), 'the row of Jack: ' .. out)
check(not has(out, 'watched'), 'nothing is watched yet')
check(has(G.tips[1], 'Forest Hare #110 (126)') and has(G.tips[1], 'for each placeholder killed'), 'its tooltip: ' .. G.tips[1])
check(has(G.header, 'events: 1###') and not has(out, 'Dvogzog'), 'the mission NM is folded away: ' .. tostring(G.header))
W.open = true
check(has(frame(), 'Marauder Dvogzog  Lv.67') and has(frame(), 'Only during the mission Prestige of the Papsque.'), 'and there when unfolded')
W.open = false

-- One click on, one click off
W.settings.watch:append(T{ zone = 100, index = 0x050, label = 'by hand' })
W.settings.watch:append(T{ zone = 103, index = 0x126, label = 'another zone' })
W.saves = 0
out = press('Watch##tid_a1')
check(watched(100) == '050 127 126', 'the NM and its placeholder are added, the NM first: ' .. watched(100))
check(W.saves == 1, 'saved once')
check(has(out, '[Remove]\nJaggedy-Eared Jack  Lv.9-10  #111 (127)  - watched'), 'the row says so: ' .. out)
check(has(table.concat(G.overlay, '\n'), 'Forest Hare PH (126)'), 'the overlay names the placeholder: ' .. table.concat(G.overlay, '|'))
local scans = W.scans
W.clock = W.clock + 2; frame()
check(W.scans > scans, 'a scan follows')
W.handlers.packet_in({ id = 0x0A, data = '', size = 0 })
press('Remove##tid_a1')
check(watched(100) == '050' and watched(103) == '126', 'exactly those are taken off: ' .. watched(100) .. ' / ' .. watched(103))

-- Partly watched: by hand before, with his own label
W.settings.watch:append(T{ zone = 100, index = 0x126, label = 'my hare' })
out = frame()
check(has(out, '[Add rest]\n[Remove]\nJaggedy-Eared Jack  Lv.9-10  #111 (127)  - 1 of 2 watched'), 'one of two: ' .. out)
press('Add rest##tid_a1')
check(watched(100) == '050 126 127' and W.settings.watch[3].label == 'my hare', 'the rest is added, his label stays: ' .. watched(100))
press('Remove##tid_a1')
W.settings.watch:append(T{ zone = 100, index = 0x127, label = '' })
press('Remove##tid_r1')
check(watched(100) == '050', 'one click also removes a part: ' .. watched(100))

-- The next zone, without a command
W.zone = 116
out = frame()
check(G.title == 'NMs of Zone 116###trackid_nms' and has(out, 'Spiny Spipi') and not has(out, 'Jaggedy'), 'it follows to the next zone: ' .. out)
check(select(2, out:gsub('Sharp%-Eared Ropipi', '')) == 2 and has(out, '(089)') and has(out, '(09C)'), 'two places of one name are two rows')
W.zone = 104
out = frame()
check(has(out, 'Come back by themselves') and has(out, 'Comes back') and has(out, 'Traded for or called'), 'timed and called ones are listed, with how they come')
W.zone = 9999
check(has(frame(), 'No NMs are known in this zone.'), 'a zone without any')
W.zone = 0
frame()
check(#G.titles == 0, 'nothing while no zone is known')
W.zone = 100
W.settings.watch_enabled = false
check(has(frame(), 'The watch scan is off.'), 'it says when the scan is off')
press('Turn on##tid_scan')
check(W.settings.watch_enabled == true, 'and one click turns it on')

-- The data, every zone: what the window draws, and what a click does
W.settings.watch = T{}
W.open = true
local all = dofile(ADDON .. '/data/nms.lua')
local zones, rows, phs = 0, 0, 0
for zone, list in pairs(all) do
    zones = zones + 1
    W.zone = zone
    frame()
    local mobs = assert(loadfile(('%s/data/z%d.lua'):format(ADDON, zone)))().mobs
    for i, r in ipairs(list) do
        rows = rows + 1
        local where = ('%s in zone %d'):format(r[1], zone)
        local seen, ok = {}, #r[5] > 0 and #r[6] % 2 == 0 and r[4] >= 1 and r[4] <= 4 and #r[7] > 0 and (r[4] == 1) == (#r[6] > 0)
        for _, idx in ipairs(r[5]) do ok = ok and idx >= 1 and idx <= 0xFFF and not seen[idx]; seen[idx] = true end
        for k = 1, #r[6], 2 do
            phs = phs + 1
            ok = ok and mobs[r[6][k]] ~= nil and not seen[r[6][k]] and not has(r[6][k + 1], '%')
            seen[r[6][k]] = true
        end
        check(ok and not has(r[1], '%'), 'a sound row: ' .. where)
        if r[4] == 1 then
            press('Watch##tid_a' .. i)
            local n = 0
            for _ in pairs(seen) do n = n + 1 end
            check(#W.settings.watch == n, 'all of them are added: ' .. where)
            press('Remove##tid_a' .. i)
            check(#W.settings.watch == 0, 'and gone again: ' .. where)
        end
    end
end
check(zones > 150 and rows > 2000 and phs > 400, ('the data is there: %d zones, %d rows, %d placeholders'):format(zones, rows, phs))

print = realPrint
io.write(string.format('\ntest_trackid_window: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
