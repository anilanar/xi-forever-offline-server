-- (2026-12-16) With the launcher's Squadmates at 0 (each character's own choice) or 1 (Classic) the world behaves exactly as
-- v0.4.29: no bot player gives its name away, and enlisting says what v0.4.29 said. v0.4.29's squad_recruits.lua (read
-- from git) and this one run the same scenes beside each other: what the player is told, which characters are made, which
-- bots are renamed.
--   luajit test_squad_recruits_giveway_release.lua <server root>
local SERVER = assert(arg[1], 'usage: test_squad_recruits_giveway_release.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

print = function() end
local tmp = os.getenv('TEMP') or os.getenv('TMP') or '.'
local pipe = assert(io.popen(string.format('git -C "%s" show v0.4.29:modules/custom/lua/squad_recruits.lua', SERVER)))
local release = pipe:read('*a')
pipe:close()
check(#release > 1000, 'v0.4.29\'s squad_recruits.lua read from git')
local RELEASE_FILE = tmp .. '/test_giveway_release_v0429.lua'
local f = assert(io.open(RELEASE_FILE, 'wb')); f:write(release); f:close()

-- one scene: a world bot "Ayame" holds the name of the player's squad mate Ayame; the player enlists it
local function scene(file, setting, how)
    local state = string.format('%s/test_giveway_release_%s_%s.lua', tmp, tostring(setting), how)
    for _, p in ipairs({ state, state .. '.bak', state .. '.tmp' }) do os.remove(p) end
    local bots, made, renamed = { [16000001] = { name = 'Ayame' } }, {}, {}
    BotIsBot = function(id) return id >= 16000000 end
    BotList = function()
        local out = {}
        for id, b in pairs(bots) do out[id] = { name = b.name, online = false } end
        return out
    end
    BotRename = function(id, name) renamed[#renamed + 1] = name; bots[id].name = name; return true, 'renamed' end
    BotNameTaken = function(name)
        for _, b in pairs(bots) do if string.lower(b.name) == string.lower(name) then return true end end
        return false
    end
    BotCreate = function(name)
        for _, b in pairs(bots) do if string.lower(b.name) == string.lower(name) then return 0, 'that name is taken' end end
        made[#made + 1] = name
        bots[16000100 + #made] = { name = name }
        return 16000100 + #made, ''
    end
    BotJoinParty, BotLogin, BotLogout = function() return true end, function() return true end, function() end
    local vars = {}
    GetCharVar = function(id, k) return (vars[id] or {})[k] or 0 end
    SetCharVar = function(id, k, v) vars[id] = vars[id] or {}; vars[id][k] = v end
    local sv = {}
    GetServerVariable = function(k) return sv[k] or 0 end
    SetServerVariable = function(k, v) sv[k] = v end
    GetSquad = function(charid)
        if charid ~= 22 then return {} end
        return { { id = 1, slot = 1, name = 'Ayame', race = 2, face = 1, mjob = 3, sjob = 0, nation = 0, jobs = {} } }
    end
    SetSquadJob = function() end
    package.loaded['modules/custom/lua/bots_friends'] = { isFriendBot = function() return false end, friendsOf = function() return {} end, botsOf = function() return {} end }
    package.preload['modules/module_utils'] = function()
        Module = { new = function(_, name) return setmetatable({ name = name }, { __index = function() return function() end end }) end }
        return true
    end
    package.loaded['modules/module_utils'] = nil
    xi = { recruits = { STATE_PATH = state, RENAMES_PATH = state .. '.renames' }, squad = { MAX_SLOTS = 18 }, settings = { main = { SQUAD_BODIES = setting } } }
    dofile(file)
    local R = xi.recruits
    local pv, told = { SQUAD_BODYMODE = how == 'new' and 2 or nil }, {}
    local player = {
        getID = function() return 22 end, getName = function() return 'Player' end,
        getGMLevel = function() return how == 'gm' and 5 or 0 end,
        getCharVar = function(_, k) return pv[k] or 0 end, setCharVar = function(_, k, v) pv[k] = v end,
        printToPlayer = function(_, text) told[#told + 1] = text end,
        getPartyWithTrusts = function() return {} end, isInMogHouse = function() return false end,
        getPos = function() return { x = 0, y = 0, z = 0, rot = 0 } end, getZoneID = function() return 100 end,
    }
    R.command(player, 'enlist', '1')
    for _, p in ipairs({ state, state .. '.bak', state .. '.tmp', state .. '.renames' }) do os.remove(p) end
    return table.concat(told, '\n'), table.concat(made, ','), table.concat(renamed, ',')
end

local MINE = SERVER .. '/modules/custom/lua/squad_recruits.lua'
for _, case in ipairs({ { 0, 'new', 'SQUAD_BODIES 0, the character chose New' }, { 1, 'gm', 'SQUAD_BODIES 1, !recruit enlist by a GM' },
    { nil, 'new', 'no setting at all, the character chose New' } }) do
    local relTold, relMade, relRenamed = scene(RELEASE_FILE, case[1], case[2])
    local myTold, myMade, myRenamed = scene(MINE, case[1], case[2])
    check(relTold == myTold, string.format('%s: told the same as v0.4.29\n  v0.4.29: %s\n  now:     %s', case[3], relTold, myTold))
    check(relMade == myMade and myMade == 'Ayamea', string.format('%s: the same character made (%s / %s)', case[3], relMade, myMade))
    check(relRenamed == '' and myRenamed == '', string.format('%s: no bot renamed (%s)', case[3], myRenamed))
end

-- and with New set in the launcher, the bot gives way (the change this is about)
local _, made, renamed = scene(MINE, 2, 'new')
check(made == 'Ayame' and renamed == 'Ayamea', 'SQUAD_BODIES 2: the squad mate is Ayame, the bot Ayamea: ' .. made .. ' / ' .. renamed)

os.remove(RELEASE_FILE)
io.write(string.format('test_squad_recruits_giveway_release: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
