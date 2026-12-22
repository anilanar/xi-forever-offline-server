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

print(string.format('test_autoplay_nav: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
