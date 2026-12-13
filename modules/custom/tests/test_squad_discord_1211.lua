-- Discord reports 2026-12-11
--   T1 (Truth, Jaymz, blitz: "Gambit import: Rule 11: id r6 used twice") a shared code carries ids like "r6"; after a rule
--      is added above such a row, its old id clashed with the new row's own number and the save was refused. On a save
--      every "r<number>" id becomes the rule's row number (gambits_squad.lua G.renumberIds in G.assemble).
--   T2 (blitz: "Preferred WS List - Lost on Dismiss/Call") the preferred list was put on inside the call, before the call
--      built the weapon skills again; it is now put on after SpawnSquadMate (squad.lua).
--   luajit test_squad_discord_1211.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_discord_1211.lua <server folder>')
local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function readAll(path)
    local f = io.open(path, 'rb')
    if f == nil then return nil end
    local s = f:read('*a')
    f:close()
    return s
end

xi = { msg = { channel = { SYSTEM_3 = 1 } } }
local G = dofile(string.format('%s/modules/custom/lua/gambits_squad.lua', SERVER))

local function ids(rules)
    local out = {}
    for i, r in ipairs(rules) do out[i] = tostring(r.id) end
    return table.concat(out, ' ')
end

local function unique(rules)
    local seen = {}
    for _, r in ipairs(rules) do
        if seen[r.id] then return false end
        seen[r.id] = true
    end
    return true
end

-- ---------------------------------------------------------------- T1
-- an imported MNK set: every rule carries its id from the code; a new rule (no id) is added as row 3
local rows = {}
for i = 1, 9 do rows[#rows + 1] = string.format('1,SELF,HPP_LT,%d,,,j,CHAKRA,,,r%d', 10 + i, i) end
table.insert(rows, 3, '1,PARTY,HPP_LT,50,,,f,CURE,')
local function save(list)
    local text = string.format('5,-,MNK,%d,MNK_WAR_EXP', #list) .. ';' .. table.concat(list, ';')
    return G.assemble({ text }, 1, false)
end

-- before the fix this is exactly the refused save: row 3 is "r3" by number and row 4 still says "r3"
local raw = {}
for i, item in ipairs(rows) do raw[i] = assert(G.decodeRule(item, i)) end
check(raw[3].id == 'r3' and raw[4].id == 'r3', 'the reported case: without renumbering rows 3 and 4 share the id r3')

local edit, code, why = save(rows)
check(edit ~= nil, 'the save is assembled (' .. tostring(code) .. ' ' .. tostring(why) .. ')')
if edit then
    check(#edit.rules == 10 and unique(edit.rules), 'no id is used twice: ' .. ids(edit.rules))
    check(ids(edit.rules) == 'r1 r2 r3 r4 r5 r6 r7 r8 r9 r10', 'every position id is its row number again')
    check(edit.rules[4].cond[2] == 13 and edit.rules[3].action[2] == 'CURE', 'the rules themselves are unchanged and in order')
end

-- added at the end (Jaymz: "rule 10: id r10"): an imported row 2 still says r10
local rows2 = { '1,SELF,HPP_LT,50,,,j,CHAKRA,,,r1', '1,SELF,ALWAYS,,,,j,DODGE,,,r10', '1,SELF,ALWAYS,,,,j,FOCUS,' }
local e2 = save(rows2)
check(e2 ~= nil and ids(e2.rules) == 'r1 r2 r3', 'an old number anywhere in the set is renumbered: ' .. (e2 and ids(e2.rules) or '?'))

-- other ids are kept as they are (the Bard tiers' own ids)
local rows3 = { '0,TANK,STATUS,PAEON.6,NOT_STATUS,MINUET.4,s,VALOR_MINUET_IV,30,50,minuet-4', '1,SELF,ALWAYS,,,,j,DODGE,,,r7', '1,SELF,ALWAYS,,,,j,FOCUS,' }
local e3 = save(rows3)
check(e3 ~= nil and ids(e3.rules) == 'minuet-4 r2 r3', 'a custom id is kept, a number id renumbered: ' .. (e3 and ids(e3.rules) or '?'))
check(G.renumberIds({ { id = 'r1' }, { id = 'r2' } }) == 0, 'ids already in place: nothing changes')
check(G.renumberIds({ { id = 'r2' }, { id = 'r1' } }) == 2, 'two swapped ids: both renumbered')
check(G.renumberIds({ { id = 'rx' }, { id = 'R2' }, {} }) == 0, '"rx", "R2" and a rule without an id are left alone')

-- what goes back to the editor: a renumbered rule is sent without an id (it is its position)
if edit then
    check(G.encodeRule(edit.rules[4], 4) == '1,SELF,HPP_LT,13,,,j,CHAKRA,', 'the saved rule goes back to the editor without an id')
end

-- ---------------------------------------------------------------- T2 (source)
local sq = readAll(SERVER .. '/modules/custom/lua/squad.lua') or ''
local spawnAt = sq:find('local trust = SpawnSquadMate(player,', 1, true)
local applyAt = sq:find("local used, listed = pref.apply(player, trust, mate.id, trust:getMainJob())", 1, true)
check(spawnAt ~= nil and applyAt ~= nil and applyAt > spawnAt, 'the preferred list goes on after SpawnSquadMate returns')
check(sq:find("if trust:getLocalVar('SQUAD_WSP_PENDING') == 1 then", 1, true) ~= nil
    and sq:find("trust:setLocalVar('SQUAD_WSP_PENDING', 0)", 1, true) ~= nil, 'only when the spawn marked it, and the mark is cleared')
check(sq:find("mob:setLocalVar('SQUAD_WSP_PENDING', 1)", 1, true) ~= nil, 'the spawn (rules put in) marks it')
check(sq:find('pref.apply(prefOwner, mob', 1, true) == nil, 'nothing puts the list on inside the call any more')
local cpp = readAll(SERVER .. '/modules/custom/cpp/squad.cpp') or ''
local spawnTrust = cpp:find('trustutils::SpawnTrust(PChar', 1, true)
local rebuild = cpp:find('limitWeaponSkills(PTrust, static_cast<uint16>(std::clamp(spec.get_or("ws", 0), 0, 0xFFFF)));', 1, true)
check(spawnTrust ~= nil and rebuild ~= nil and rebuild > spawnTrust, 'why: squad.cpp builds the weapon skills again after the spawn (onMobSpawn)')

print(string.format('test_squad_discord_1211: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
