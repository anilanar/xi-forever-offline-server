-- (Squadmates V2, 2026-12-11) who is whose in the database: squad_recruits.lua's state goes to the table squad_body
-- (squad_body.cpp) instead of squad_recruits_state.lua. The real squad_recruits.lua is loaded with stand-ins for the
-- map server: GetSquadBodies / SaveSquadBodies keep the rows in memory, as the table would.
--   luajit test_squad_body.lua <server root>
local SERVER = assert(arg[1], 'usage: test_squad_body.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local tmp = os.getenv('TEMP') or os.getenv('TMP') or '.'
local STATE = tmp .. '/test_squad_body_state.lua'
local function wipe()
    for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.imported', STATE .. '.bak.imported', STATE .. '.tmp' }) do
        os.remove(p)
    end
end

local function exists(p)
    local f = io.open(p, 'r')
    if f then f:close() return true end
    return false
end

local logs = {}
print = function(s) logs[#logs + 1] = tostring(s) end

-- the map server, as far as these tests need it
local serverVars, table_, readFails, saveFails, saves = {}, {}, false, false, 0
function GetServerVariable(k) return serverVars[k] or 0 end
function SetServerVariable(k, v) serverVars[k] = v end
local function engineOn()
    SquadBodyEngine = function() return 1 end
    GetSquadBodies = function()
        if readFails then return nil end
        local out = {}
        for id, row in pairs(table_) do
            local copy = {}
            for k, v in pairs(row) do copy[k] = v end
            out[id] = copy
        end
        return out
    end
    SaveSquadBodies = function(rows)
        if saveFails then return false end
        saves = saves + 1
        table_ = {}
        for id, row in pairs(rows) do
            local copy = {}
            for k, v in pairs(row) do
                assert(type(v) ~= 'table', 'a row field is a table: ' .. k)
                copy[k] = v
            end
            table_[id] = copy
        end
        return true
    end
end

local function engineOff()
    SquadBodyEngine, GetSquadBodies, SaveSquadBodies = nil, nil, nil
end

package.preload['modules/module_utils'] = function()
    Module = { new = function(_, name) return setmetatable({ name = name }, { __index = function() return function() end end }) end }
    return true
end

xi = { recruits = { STATE_PATH = STATE } }
dofile(SERVER .. '/modules/custom/lua/squad_recruits.lua')
local R = xi.recruits
check(type(R.loadState) == 'function' and type(R.saveState) == 'function', 'the module gives its load and save for tests')

local FILE = [[
-- The recruits of this world: which bot player belongs to which character (squad_recruits.lua writes this file).
return {
    [16000005] = { owner = 21, at = 1765400000, out = 1, name = 'Ayame', mj = 3, ml = 30, sj = 5, sl = 15, ws = '2,17', mate = 7, built = 1, off = 0, snap = '3:30:120;5:15:0', g = 0, seen = 0, lk = 515, on = 'Wildthing', mn = 'Ayame', strip = 0, bag = 1, give = 0, gto = 0 },
    [16000009] = { owner = 21, at = 1765400100, out = 0, name = 'Kupipi', mj = 1, ml = 12, sj = 0, sl = 0, ws = '', mate = 0, built = 0, off = 0, snap = '', g = 0, seen = 0, lk = 0, on = '', mn = '', strip = 0, bag = 0, give = 0, gto = 0 },
}
]]
local function writeFile(text)
    local f = assert(io.open(STATE, 'w'))
    f:write(text)
    f:close()
end

-- 1. an older map server: the file, as before
wipe(); engineOff(); R.forgetState()
writeFile(FILE)
local st = R.loadState()
check(st[16000005] and st[16000005].owner == 21 and st[16000005].ws[2] == 17, 'without the engine the file is read as before')
st[16000009].out = 1
check(R.saveState() == true, 'without the engine the file is written as before')
check(exists(STATE) and not exists(STATE .. '.imported'), 'without the engine the file stays where it is')

-- 2. the engine and an empty table: the file is read once into the table and renamed
wipe(); engineOn(); table_, serverVars, saves = {}, {}, 0; R.forgetState()
writeFile(FILE)
st = R.loadState()
check(st[16000005] and st[16000005].mate == 7 and st[16000005].snap == '3:30:120;5:15:0', 'the import: the file\'s entries are the state')
check(table_[16000005] and table_[16000005].owner == 21 and table_[16000005].ws == '2,17' and table_[16000009], 'the import: the table holds every entry, weapon skills as text')
check(not exists(STATE) and exists(STATE .. '.imported'), 'the import: the file is renamed *.imported')
check(serverVars[R.IMPORTED_VAR] == 1, 'the import: the server variable is set')

-- 3. read back from the table: every field as it was
R.forgetState()
st = R.loadState()
local e = st[16000005]
check(e and e.owner == 21 and e.at == 1765400000 and e.out == 1 and e.name == 'Ayame' and e.mj == 3 and e.ml == 30 and e.sj == 5 and
    e.sl == 15 and e.mate == 7 and e.built == 1 and e.off == 0 and e.lk == 515 and e.on == 'Wildthing' and e.mn == 'Ayame' and
    e.bag == 1, 'read from the table: the fields are the file\'s')
check(type(e.ws) == 'table' and #e.ws == 2 and e.ws[1] == 2 and e.ws[2] == 17, 'read from the table: weapon skills are a list again')
check(type(st[16000009].ws) == 'table' and #st[16000009].ws == 0, 'read from the table: no weapon skills is an empty list')

-- 4. a change is saved to the table
st[16000009].owner = 0
check(R.saveState() == true and table_[16000009].owner == 0, 'a change goes to the table')

-- 5. not imported twice: an empty table with the variable set does not read a file that is there again
table_ = {}; R.forgetState()
writeFile(FILE)
st = R.loadState()
check(next(st) == nil, 'imported once: a file that is there again is not read into an empty table')
check(exists(STATE), 'imported once: that file is left alone')

-- 6. the table cannot be read: nothing is freed and nothing is written over it
wipe(); table_ = { [16000005] = { owner = 21, ws = '', name = 'Ayame' } }; readFails = true; R.forgetState()
local savesBefore = saves
st = R.loadState()
check(next(st) == nil, 'a failed read gives an empty answer this time')
check(R.saveState() == false and saves == savesBefore, 'after a failed read nothing is saved over the table')
readFails = false
st = R.loadState()
check(st[16000005] and st[16000005].owner == 21, 'the next read, once the table answers, has the recruit')

-- 7. the import cannot be written: the file stays and the next save finishes it
wipe(); table_, serverVars = {}, {}; saveFails = true; R.forgetState()
writeFile(FILE)
st = R.loadState()
check(st[16000005] and exists(STATE) and serverVars[R.IMPORTED_VAR] == nil, 'a failed import keeps the file and the state')
saveFails = false
check(R.saveState() == true and table_[16000005] and not exists(STATE) and serverVars[R.IMPORTED_VAR] == 1, 'the next save finishes the import')

-- 8. a fresh world: an empty table and no file
wipe(); table_, serverVars = {}, {}; R.forgetState()
st = R.loadState()
check(next(st) == nil and serverVars[R.IMPORTED_VAR] == 1, 'a fresh world: nothing to import, and it is not looked for again')

wipe()
io.write(string.format('test_squad_body: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
