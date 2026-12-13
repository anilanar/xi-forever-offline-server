-- (Squadmates V2 step 4) the twin tests' prelude (design 4.5.2): run before a bot behaviour test by test_v2_twins.lua,
--   luajit -e "V2_TWIN='bot'|'mate'; V2_TWIN_ROOT='<root>'; dofile('<this file>')" <test> <its arguments>
-- It loads the real modules/custom/v2/member.lua with EVERY PERK OFF, and in 'mate' every bot in the test is a squad
-- mate's body: it has a card (whose id is its character id, so every setting the test made for it is its card's),
-- an owner, and its owner decides its gear and where it is (the control list, design 3.2). In 'bot' every bot is an
-- invited bot. Nothing else is changed: the test itself is the same file in both runs.
local MODE = rawget(_G, 'V2_TWIN') or 'bot'
local ROOT = rawget(_G, 'V2_TWIN_ROOT') or '.'

-- how often the test's code asked xi.v2.member, written as the last line (TWIN: ...) so that the runner can tell a test
-- that never reaches the member questions from one that does
local asked = { loaded = 0, cardOf = 0, heldBy = 0, settingsId = 0, control = 0, perk = 0 }
local realExit = os.exit
local reported = false
local function report()
    if reported then
        return
    end

    reported = true
    io.write(string.format('TWIN: mode=%s loaded=%d cardOf=%d heldBy=%d settingsId=%d control=%d perk=%d\n', MODE, asked.loaded,
        asked.cardOf, asked.heldBy, asked.settingsId, asked.control, asked.perk))
end

-- a test that ends without os.exit: told when the interpreter closes (LuaJIT newproxy, Lua 5.4 a table's __gc)
if type(newproxy) == 'function' then
    TWIN_SENTINEL = newproxy(true)
    getmetatable(TWIN_SENTINEL).__gc = function() report(); io.stdout:flush() end
else
    TWIN_SENTINEL = setmetatable({}, { __gc = function() report(); io.stdout:flush() end })
end

os.exit = function(...)
    report()
    io.stdout:flush()
    return realExit(...)
end

local function counted(M, name)
    local f = M[name]
    M[name] = function(...)
        asked[name] = asked[name] + 1
        return f(...)
    end
end

package.preload['modules/custom/v2/member'] = function()
    xi = xi or {}
    local M = assert(loadfile(ROOT .. '/modules/custom/v2/member.lua'))()
    asked.loaded = asked.loaded + 1
    -- 'off' every perk off (allOff), 'on' the world's default preset, 'normal' the world on the preset "Normal rules"
    local perks = rawget(_G, 'V2_TWIN_PERKS') or 'off'
    M.allOff = (perks == 'off')
    if perks == 'normal' and M.CONFIG_PATH then
        package.preload[M.CONFIG_PATH] = function() return { preset = 'normal' } end
        M.reload()
    end
    if MODE == 'mate' then
        local function idOf(entity)
            if type(entity) == 'number' then
                return entity
            end

            local ok, id = pcall(function() return entity:getID() end)
            return ok and tonumber(id) or nil
        end

        local function isBody(id)
            return id ~= nil and type(BotIsBot) == 'function' and BotIsBot(id) == true
        end

        local settingsId = M.settingsId
        M.OWNER = 1
        M.cardOf = function(entity)
            local id = idOf(entity)
            if isBody(id) then
                return id, M.OWNER
            end

            return nil
        end

        M.heldBy = function(entity)
            return isBody(idOf(entity)) and M.OWNER or nil
        end

        M.settingsId = function(entity, leader)
            local id = idOf(entity)
            if isBody(id) then
                return id
            end

            return settingsId(entity, leader)
        end
    end

    for name in pairs(asked) do
        if name ~= 'loaded' then
            counted(M, name)
        end
    end

    return M
end
