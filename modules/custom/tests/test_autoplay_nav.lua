-- The path finder of auto-play (autoplay_nav.lua) on small drawn maps, and on the real ones when a folder is given:
--   luajit test_autoplay_nav.lua <server root> [<folder with the .nav files>]
-- No server, no database. It writes one map file to the temp folder and removes it.
local root = arg and arg[1] or '.'
local real = arg and arg[2]
local passed, failed = 0, 0
local function check(ok, label)
    if ok then passed = passed + 1 else failed = failed + 1; print('FAIL: ' .. label) end
end

local Nav  = dofile(root .. '/modules/custom/lua/autoplay_nav.lua')
local F    = dofile(root .. '/modules/custom/tests/autoplay_map_fixture.lua')
local file = os.tmpname()

local function open(rows, opts)
    F.write(file, rows, opts)
    local map = assert(Nav.open(file))
    while not map:index(3) do end
    return map
end

local function find(map, from, to, most)
    local search = map:search(from, to, most)
    local calls = 0
    while not search:step(5) do calls = calls + 1 end
    return search, calls
end

local function far(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end

-- walks a way in steps, as the driver does. Returns the yalms walked, or nil when it got stuck, and the nearest it came to `keep`
local function walk(map, from, path, size, keep)
    local at, long, near = from, 0, math.huge
    for _, point in ipairs(path) do
        local tries = 0
        while far(at, point) > 0.1 do
            local to, on = map:step(at, point, size)
            tries = tries + 1
            if not on or tries > 500 then return nil end
            long, at = long + far(at, to), to
            if keep then near = math.min(near, far(at, keep)) end
        end
    end
    return long, near
end

-----------------------------------
-- open ground
-----------------------------------
do
    local map = open({ '........', '........', '........', '........', '........' })
    local a, b = F.at(1, 1), F.at(8, 5)
    check(map:clear(a, b), 'open ground is clear in a straight line, over the border of two tiles')
    local s = find(map, a, b)
    check(s.path and not s.partial and s.long < far(a, b) * 1.01, 'a way over open ground is straight')
    check(far(s.path[#s.path], b) < 0.01, 'the way ends at the goal')
    map:close()
end

-----------------------------------
-- a wall in between, over the border of two tiles
-----------------------------------
do
    local map = open({
        '........',
        '...##...',
        '...##...',
        '...##...',
        '...##...',
        '........' })
    local a, b = F.at(2, 4), F.at(7, 4)
    check(not map:clear(a, b), 'a wall stops the straight line')
    local s, calls = find(map, a, b)
    check(s.path and not s.partial, 'there is a way around it')
    check(calls > 1, 'the search works in several calls')
    local long, near = walk(map, a, s.path, 1.8, { x = 24, z = -40 })
    check(long and long < 62, 'the way can be walked in steps, and is the short one: ' .. tostring(long))
    check(near and near > 1, 'it keeps away from the corner of the wall: ' .. tostring(near))
    local at, on = F.at(3, 3, 3), true
    for _ = 1, 20 do
        if on then at, on = map:step(at, F.at(6, 3), 1.8) end
    end
    check(not on and at.x < 26, 'steps do not go through a wall')
    map:close()
end

-----------------------------------
-- as far as one gets
-----------------------------------
do
    local map = open({ '...#....', '...#....' })
    local at  = map:along({ x = 22, y = 0, z = -8 }, { x = 62, y = 0, z = -8 }, 10)
    check(math.abs(at.x - 24) < 0.01 and math.abs(at.z + 8) < 0.01, 'up to the wall, not to the ground behind it: ' .. at.x)
    at = map:along({ x = 4, y = 0, z = -8 }, { x = 22, y = 0, z = -8 }, 10)
    check(math.abs(at.x - 14) < 0.01, 'at most so many yalms: ' .. at.x)
    at = map:along({ x = 4, y = 0, z = -8 }, { x = 6, y = 0, z = -8 }, 10)
    check(math.abs(at.x - 6) < 0.01, 'and no further than asked: ' .. at.x)
    at = map:along({ x = 28, y = 0, z = -8 }, { x = 40, y = 0, z = -8 }, 10)
    check(at.x == 28, 'from no ground: nowhere')
    map:keepOut({ { 'zt00', 14, 0, -8, 0, 2, 6, 16 } })
    at = map:along({ x = 10, y = 0, z = -8 }, { x = 20, y = 0, z = -8 }, 10)
    check(at.x == 10, 'not through a zone line')
    map:close()
end

-----------------------------------
-- no way, switched off ground, no ground
-----------------------------------
do
    local map = open({ '...x....', '...x....', '...x....' })
    local s = find(map, F.at(1, 1), F.at(8, 2))
    check(s.partial and s.path, 'ground that is switched off is no way: the way ends short of the goal')
    check(s.path[#s.path].x <= 24.1, 'and does not enter it')
    check(not find(map, F.at(1, 1), { x = 300, y = 0, z = -300 }).path, 'no ground at the goal: no way')
    check(find(map, F.at(1, 1), { x = 300, y = 0, z = -300 }).why == 'no ground at the goal', 'and it says so')
    check(not map:clear(F.at(1, 1), F.at(8, 2)), 'nor a straight line')
    check(map:ground({ x = 300, y = 0, z = -300 }) == nil, 'no ground outside the map')
    map:close()
end

-----------------------------------
-- a gap narrower than the room it likes to keep is still used
-----------------------------------
do
    local map = open({ '...#....', '........', '...#....' })
    local s = find(map, F.at(1, 1), F.at(8, 3))
    check(s.path and not s.partial and walk(map, F.at(1, 1), s.path, 1.8), 'through a gap')
    map:close()
end

-----------------------------------
-- height, a limit, a longer dead end
-----------------------------------
do
    local map = open({ '........', '........' }, { height = function(col) return col * 0.5 end })
    local ground = map:ground({ x = 20, y = -1, z = -8 })
    check(ground and math.abs(ground.y + 1.25) < 0.01, 'the height of a slope (up is below zero in the game)')
    local to = map:step({ x = 20, y = -1.25, z = -8 }, { x = 60, y = -3.75, z = -8 }, 2)
    check(math.abs(to.x - 22) < 0.01 and math.abs(to.y + 1.375) < 0.01, 'a step follows the slope')
    map:close()

    map = open({
        '......#.',
        '.####.#.',
        '....#.#.',
        '###.#.#.',
        '....#.#.',
        '.####.#.',
        '......#.',
        '......#.',
        '........' })
    local s = find(map, F.at(4, 3), F.at(8, 1))
    check(s.path and not s.partial and walk(map, F.at(4, 3), s.path, 1.8), 'out of a dead end')
    local short = find(map, F.at(4, 3), F.at(8, 1), 60)
    check(short.partial, 'a way longer than the limit is not taken')
    map:close()
end

-----------------------------------
-- areas that must not be entered: { name, x, y, z, turn, size x, size y, size z }
-----------------------------------
-- how near a way comes to such an area (below 0: into it)
local function nearest(box, from, path)
    local best = math.huge
    for _, to in ipairs(path) do
        for i = 0, 200 do
            local dx, dz = from.x + (to.x - from.x) * i / 200 - box[2], from.z + (to.z - from.z) * i / 200 - box[4]
            local u, v   = dx * math.cos(box[5]) - dz * math.sin(box[5]), dx * math.sin(box[5]) + dz * math.cos(box[5])
            best = math.min(best, math.max(math.abs(u) - box[6] / 2, math.abs(v) - box[8] / 2))
        end
        from = to
    end
    return best
end

do
    local map  = open({ '..........', '..........', '..........', '..........', '..........' })
    local a, b = F.at(2, 2), F.at(9, 2)
    check(map:clear(a, b) and not map:barred(a, b), 'without areas nothing is barred')
    for turn = 0, 3 do -- a thin wall across the lower rows, given in four ways
        local box = turn % 2 == 0 and { 'a', 40, 0, -10, turn * math.pi / 2, 2, 6, 24 } or { 'a', 40, 0, -10, turn * math.pi / 2, 24, 6, 2 }
        map:keepOut({ box })
        check(math.abs((map:barred(a, b) or 0) * 56 + 12 - 37.5) < 0.01 and not map:clear(a, b), 'the line ends 1.5 yalms before the area')
        local s = find(map, a, b)
        check(s.path and not s.partial and not s.barred and nearest(box, a, s.path) > 1.49, 'a way around it: ' .. nearest(box, a, s.path or {}))
        check(walk(map, a, s.path, 1), 'that can be walked')
    end

    -- turned by an eighth: from upper left to lower right on the map, x and z growing against each other
    local box = { 'a', 40, 0, -20, math.pi / 4, 2, 6, 30 }
    map:keepOut({ box })
    check(map:barred({ x = 30, y = 0, z = -20 }, { x = 50, y = 0, z = -20 }) and map:barred({ x = 40, y = 0, z = -10 }, { x = 40, y = 0, z = -30 }), 'a turned area bars')
    check(map:barred({ x = 47, y = 0, z = -7 }, { x = 47, y = 0, z = -19 }) and not map:barred({ x = 30, y = 0, z = -4 }, { x = 30, y = 0, z = -22 }), 'and lies the right way around')

    -- too near already: anywhere but nearer
    box = { 'a', 40, 0, -20, 0, 2, 6, 80 }
    map:keepOut({ box })
    local spot = { x = 38.2, y = 0, z = -20 }
    check(map:atArea(spot) and map:clear(spot, { x = 20, y = 0, z = -20 }) and map:clear(spot, { x = 38.2, y = 0, z = -10 }), 'from right beside an area away and along it')
    check(map:barred(spot, { x = 38.6, y = 0, z = -20 }), 'but no nearer')
    local s = find(map, a, b)
    check(s.partial and s.barred and math.abs(s.path[#s.path].x - 37.45) < 0.02 and walk(map, a, s.path, 1), 'no way around: the way ends before it')
    check(not map:barred({ x = 30, y = -9, z = -20 }, { x = 50, y = -9, z = -20 }), 'on another floor it bars nothing')
    s = find(map, a, F.at(3, 5))
    check(s.path and not s.partial and not s.barred, 'a way on this side is as before')
    map:keepOut(nil)
    check(map:clear(a, b), 'no areas again')
    map:close()
end

-----------------------------------
-- the list of the zone lines
-----------------------------------
do
    local exits, zones, count, odd = dofile(root .. '/modules/custom/lua/autoplay_exits.lua'), 0, 0, 0
    for zone, boxes in pairs(exits) do
        zones = zones + 1
        for _, box in ipairs(boxes) do
            count = count + 1
            if
                type(zone) ~= 'number' or #box ~= 8 or not box[1]:match('^z%w%w%w$') or
                box[6] <= 0 or box[7] <= 0 or box[8] <= 0
            then
                odd = odd + 1
            end
        end
    end
    check(zones > 190 and count > 800 and odd == 0, string.format('%d zone lines in %d zones, %d odd', count, zones, odd))
end

-----------------------------------
-- files that are no good
-----------------------------------
do
    check(not Nav.open(file .. '-none'), 'no such map')
    F.write(file, { '....' }, { magic = 5 })
    local map, why = Nav.open(file)
    check(not map and why == 'not a walking map', 'another kind of file is refused')
    F.write(file, { '........' })
    local whole = io.open(file, 'rb')
    local bytes = whole:read('*a')
    whole:close()
    local cut = io.open(file, 'wb')
    cut:write(bytes:sub(1, #bytes - 700))
    cut:close()
    map = Nav.open(file)
    local done, problem = map:index(100)
    check(done and (problem or not map:ground(F.at(8, 1))), 'a map that ends too early gives no ground there, and no error')
    map:close()
end

os.remove(file)

-----------------------------------
-- the real maps: random ways of up to 60 yalms must be walkable
-----------------------------------
for _, name in ipairs(real and { 'West_Ronfaure', 'Valkurm_Dunes', 'Maze_of_Shakhrami', 'Crawlers_Nest' } or {}) do
    local map = assert(Nav.open(string.format('%s/%s.nav', real, name)))
    while not map:index(200) do end
    math.randomseed(7)
    local ways, stuck, long = 0, 0, 0
    local places = {}
    for key in pairs(map.places) do places[#places + 1] = key end
    table.sort(places)
    for _ = 1, 400 do
        local key  = places[math.random(#places)]
        local tile = map:tile(key % 65536, math.floor(key / 65536))
        if tile and tile.ground > 0 then
            local corner = tile.verts + tile.polys[math.random(0, tile.ground - 1)].verts[0] * 3
            local a      = map:ground({ x = corner[0], y = -corner[1], z = -corner[2] })
            local turn   = math.random() * 6.28
            local b      = a and map:ground({ x = a.x + math.cos(turn) * 45, y = a.y, z = a.z + math.sin(turn) * 45 }, 5)
            local s      = b and find(map, a, b)
            if s and s.path and not s.partial then
                ways = ways + 1
                local walked = walk(map, a, s.path, 1.8)
                if not walked then stuck = stuck + 1 elseif walked < far(a, b) - 1 then long = long + 1 end
            end
        end
    end

    check(ways > 40 and stuck == 0 and long == 0, string.format('%s: %d ways, %d of them not walkable, %d too short', name, ways, stuck, long))
    map:close()
end

-----------------------------------
-- the real zone lines: where Owl went to Kazham, and pairs of places around every zone line of six zones
-----------------------------------
if real then
    local exits = dofile(root .. '/modules/custom/lua/autoplay_exits.lua')
    local map   = assert(Nav.open(real .. '/Yuhtunga_Jungle.nav'))
    while not map:index(200) do end
    local a, b  = map:ground({ x = -239, y = -0.2, z = 519 }), map:ground({ x = -242, y = 0, z = 540 })
    check(map:clear(a, b), 'to Kazham: the straight line is open without the list')
    map:keepOut(exits[123])
    local s = find(map, a, b, 150)
    check(not map:clear(a, b) and s.barred and nearest(exits[123][1], a, s.path) > 1.49 and s.path[#s.path].z > 528, 'and with it the way ends before the zone line')
    map:close()

    for _, zone in ipairs({ { 123, 'Yuhtunga_Jungle' }, { 103, 'Valkurm_Dunes' }, { 126, 'Qufim_Island' }, { 100, 'West_Ronfaure' }, { 197, 'Crawlers_Nest' }, { 200, 'Garlaige_Citadel' } }) do
        map = assert(Nav.open(string.format('%s/%s.nav', real, zone[2])))
        while not map:index(200) do end
        map:keepOut(exits[zone[1]])
        math.randomseed(5)
        local ways, short, into, stuck = 0, 0, 0, 0
        for _, box in ipairs(exits[zone[1]]) do
            local last = nil
            for _ = 1, 40 do
                local turn, long = math.random() * 6.28, 3 + math.random() * 20
                local spot = map:ground({ x = box[2] + math.cos(turn) * long, y = box[3] + 1, z = box[4] + math.sin(turn) * long }, 1)
                if spot and not map:atArea(spot) then
                    s    = last and find(map, last, spot, 150)
                    ways = ways + (s and s.path and 1 or 0)
                    if s and s.path then
                        short = short + (s.barred and 1 or 0)
                        into  = into + (nearest(box, last, s.path) < 1.45 and 1 or 0)
                        stuck = stuck + (not s.partial and not walk(map, last, s.path, 1) and 1 or 0)
                    end
                    last = spot
                end
            end
        end
        check(ways > 10 and into == 0 and stuck == 0, string.format('%s: %d ways, %d end at a zone line, %d into one, %d not walkable', zone[2], ways, short, into, stuck))
        map:close()
    end
end

print(string.format('test_autoplay_nav: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
