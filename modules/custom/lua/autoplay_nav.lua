-----------------------------------
-- Path finder in Lua for auto-play (late/zz_autoplay.lua). It reads the server's own walking maps (navmeshes/*.nav, Recast/Detour
-- tile sets, src/map/navmesh/detour_navmesh.cpp) because Lua can ask the server whether a way exists, but not for the way.
--
-- The map server runs the whole world in one thread, so nothing here works long at once: Map:index and Search:step do so
-- many tiles or polygons and go on at the next call (counted, not timed: os.clock on Windows has steps of 1 ms). Of a map only
-- the list of tiles is read at the start; a tile (32 x 32 yalms, about 6 KB) is read when a way first touches it.
--
--   local map = Nav.open('navmeshes/West_Ronfaure.nav')
--   while not map:index(200) do ... next tick ... end
--   map:clear(from, to, side)              -- can one walk there in a straight line? side: yalms that must be free beside it
--   local search = map:search(from, to)
--   while not search:step(150) do ... next tick ... end
--   search.path                            -- { {x, y, z}, ... } without the start, or nil. search.partial: ends short of it
--   map:along(from, to, most)              -- how far one gets in a straight line: up to the wall
--   map:keepOut(list)                      -- areas that no line, step or way enters. search.barred: ends short because of one
--
-- Places go in and out as the game has them. Inside, y and z are turned around, as Detour wants them.
-----------------------------------
local ffi = require('ffi')

-- (a second load of this file finds the types there)
pcall(ffi.cdef, [[
    #pragma pack(push, 1)
    typedef struct
    {
        int32_t  magic, version, x, y, layer;
        uint32_t userId;
        int32_t  polyCount, vertCount, maxLinkCount, detailMeshCount, detailVertCount, detailTriCount, bvNodeCount;
        int32_t  offMeshConCount, offMeshBase;
        float    walkableHeight, walkableRadius, walkableClimb, bmin[3], bmax[3], bvQuantFactor;
    } autoplay_nav_header;

    typedef struct
    {
        uint32_t firstLink;
        uint16_t verts[6], neis[6], flags;
        uint8_t  vertCount, areaAndType;
    } autoplay_nav_poly;

    typedef struct
    {
        uint32_t vertBase, triBase;
        uint8_t  vertCount, triCount, pad[2];
    } autoplay_nav_detail;

    typedef struct
    {
        int32_t magic, version, numTiles;
        float   orig[3], tileWidth, tileHeight;
        int32_t maxTiles, maxPolys;
    } autoplay_nav_set;
    #pragma pack(pop)
]])

local SET_MAGIC, SET_VERSION   = 0x4D534554, 1 -- 'MSET'
local TILE_MAGIC, TILE_VERSION = 0x444E4156, 7 -- 'DNAV'
local SET_SIZE, TILE_SIZE      = 40, 100
local LINK_SIZE                = 12
local FLAG_DISABLED            = 0x10          -- SAMPLE_POLYFLAGS_DISABLED
local OUTSIDE                  = 0x8000        -- DT_EXT_LINK: this edge lies on the border of its tile
local BERTH                    = 1.5           -- yalms a way keeps from walls where there is room (path_inset.h has the same)
local BODY                     = 0.6           -- half the width that must be free beside a straight line
local HOLE                     = 3             -- yalms of a hole in the net that a step crosses
local MOST_NODES               = 4096          -- ends a search that finds nothing
local KEEP_OUT                 = 1.5           -- yalms around an area that must not be entered
local OTHER_FLOOR              = 4             -- so many yalms above or below such an area, it does not count
local DETOUR                   = 40            -- yalms that a way around such areas may be longer

local Nav = { BERTH = BERTH }

local Map = {}
Map.__index = Map

local Search = {}
Search.__index = Search

local floor, sqrt, abs, min, max, huge = math.floor, math.sqrt, math.abs, math.min, math.max, math.huge

-----------------------------------
-- reading
-----------------------------------
-- The two headers are copied here first: a pointer into a string that nothing else holds is not safe from the garbage collector
local head      = ffi.new('uint8_t[?]', math.max(SET_SIZE, 8 + TILE_SIZE))
local setHead   = ffi.cast('const autoplay_nav_set*', head)
local tileSizes = ffi.cast('const int32_t*', head)
local tileHead  = ffi.cast('const autoplay_nav_header*', head + 8)

function Nav.open(path)
    local file, why = io.open(path, 'rb')
    if not file then
        return nil, why
    end

    local bytes = file:read(SET_SIZE)
    if bytes and #bytes == SET_SIZE then
        ffi.copy(head, bytes, SET_SIZE)
    end

    if
        not bytes or
        #bytes < SET_SIZE or
        setHead.magic ~= SET_MAGIC or
        setHead.version ~= SET_VERSION
    then
        file:close()
        return nil, 'not a walking map'
    end

    return setmetatable({
        file   = file,
        count  = setHead.numTiles,
        known  = 0,        -- tiles in the list so far
        at     = SET_SIZE, -- where the next one starts
        x0     = setHead.orig[0],
        z0     = setHead.orig[2],
        width  = setHead.tileWidth,
        height = setHead.tileHeight,
        places = {},       -- [tile key] = { at, size }
        tiles  = {},       -- [tile key] = the tile read, or false: there is none
        list   = {},       -- the tiles read, by number
    }, Map)
end

function Map:close()
    if self.file then
        self.file:close()
        self.file = nil
    end
end

-- goes on with the list of tiles, so many of them. True when it is complete; an error text with it when the file is no good
function Map:index(tiles)
    for _ = 1, min(tiles, self.count - self.known) do
        self.file:seek('set', self.at)
        local bytes = self.file:read(8 + TILE_SIZE)
        if not bytes or #bytes < 8 + TILE_SIZE then
            self.count = self.known
            return true, 'the walking map ends too early'
        end

        ffi.copy(head, bytes, 8 + TILE_SIZE)
        local size = tileSizes[1]
        if
            tileHead.magic ~= TILE_MAGIC or
            tileHead.version ~= TILE_VERSION or
            size < TILE_SIZE
        then
            self.count = self.known
            return true, 'a tile of the walking map has another format'
        end

        self.places[tileHead.y * 65536 + tileHead.x] = { at = self.at + 8, size = size }
        self.at    = self.at + 8 + size
        self.known = self.known + 1
    end

    return self.known >= self.count
end

-- the tile at this place of the grid, read when it is needed first; false when there is none
function Map:tile(tx, ty)
    local key  = ty * 65536 + tx
    local tile = self.tiles[key]
    if tile ~= nil then
        return tile
    end

    local place = self.places[key]
    if not place or not self.file then
        return false -- (not remembered: the list may still grow)
    end

    self.file:seek('set', place.at)
    local bytes = self.file:read(place.size)
    if not bytes or #bytes < place.size then
        self.tiles[key] = false
        return false
    end

    local base   = ffi.cast('const uint8_t*', bytes)
    local header = ffi.cast('const autoplay_nav_header*', base)
    local verts  = base + TILE_SIZE
    local polys  = verts + header.vertCount * 12
    local detail = polys + header.polyCount * 32 + header.maxLinkCount * LINK_SIZE
    local dverts = detail + header.detailMeshCount * 12
    local dtris  = dverts + header.detailVertCount * 12
    tile =
    {
        bytes  = bytes, -- (the pointers below look into it)
        tx     = tx,
        ty     = ty,
        ground = header.offMeshBase, -- the polygons after these are jumps
        climb  = header.walkableClimb,
        low    = header.bmin[1],
        high   = header.bmax[1],
        verts  = ffi.cast('const float*', verts),
        polys  = ffi.cast('const autoplay_nav_poly*', polys),
        detail = ffi.cast('const autoplay_nav_detail*', detail),
        dverts = ffi.cast('const float*', dverts),
        dtris  = dtris,
        links  = {}, -- [polygon] = ways out of it, made when first asked for
        walls  = {}, -- [polygon] = its edges with nothing behind them
        number = #self.list + 1,
    }
    self.tiles[key]         = tile
    self.list[tile.number] = tile
    return tile
end

local function walkable(tile, p)
    local poly = tile.polys[p]
    return p < tile.ground and bit.band(poly.flags, FLAG_DISABLED) == 0 and poly.areaAndType < 64
end

-----------------------------------
-- what is next to a polygon
-----------------------------------
-- Detour's overlapSlabs: do two border edges, given as (along, height) from low to high, meet?
local function meet(a1, ay1, a2, ay2, b1, by1, b2, by2, climb)
    local lo, hi = max(a1, b1) + 0.01, min(a2, b2) - 0.01
    if lo > hi then
        return false
    end

    local as, bs = (ay2 - ay1) / (a2 - a1), (by2 - by1) / (b2 - b1)
    local d1 = (by1 + bs * (lo - b1)) - (ay1 + as * (lo - a1))
    local d2 = (by1 + bs * (hi - b1)) - (ay1 + as * (hi - a1))
    return d1 * d2 < 0 or min(abs(d1), abs(d2)) <= climb * 2
end

local STEP = { [0] = { 1, 0 }, [2] = { 0, 1 }, [4] = { -1, 0 }, [6] = { 0, -1 } } -- the neighbour tile at each side

-- fills tile.links[p]: { tile, polygon, edge, from, to (parts of the edge), ax, ay, az, bx, by, bz } for each way out, and
-- tile.walls[p]: { ax, az, bx, bz } for each piece of an edge that leads nowhere
function Map:connect(tile, p)
    local links, walls = {}, {}
    local poly, verts  = tile.polys[p], tile.verts
    local count        = poly.vertCount
    for e = 0, count - 1 do
        local a, b          = poly.verts[e] * 3, poly.verts[(e + 1) % count] * 3
        local ax, ay, az    = verts[a], verts[a + 1], verts[a + 2]
        local bx, by, bz    = verts[b], verts[b + 1], verts[b + 2]
        local behind        = poly.neis[e]
        local free          = nil -- the parts of this edge that lead somewhere
        if behind ~= 0 and behind < OUTSIDE then
            if walkable(tile, behind - 1) then
                links[#links + 1] = { tile = tile, poly = behind - 1, edge = e, from = 0, to = 1, ax = ax, ay = ay, az = az, bx = bx, by = by, bz = bz }
                free = { { 0, 1 } }
            end
        elseif behind ~= 0 then
            free = {}
            local side  = behind % 256
            local step  = STEP[side]
            local other = step and self:tile(tile.tx + step[1], tile.ty + step[2])
            if other then
                local acrossX   = side == 0 or side == 4 -- the border runs along z
                local a1, a2    = acrossX and az or ax, acrossX and bz or bx
                local at        = acrossX and ax or az
                local ahead     = a1 < a2
                local wanted    = OUTSIDE + (side + 4) % 8
                local overts    = other.verts
                for q = 0, other.ground - 1 do
                    local opoly = other.polys[q]
                    for f = 0, opoly.vertCount - 1 do
                        if opoly.neis[f] == wanted then
                            local c, d   = opoly.verts[f] * 3, opoly.verts[(f + 1) % opoly.vertCount] * 3
                            local offs   = acrossX and overts[c] or overts[c + 2]
                            local c1, c2 = acrossX and overts[c + 2] or overts[c], acrossX and overts[d + 2] or overts[d]
                            local y1, y2 = overts[c + 1], overts[d + 1]
                            if c1 > c2 then
                                c1, c2, y1, y2 = c2, c1, y2, y1
                            end

                            local met
                            if ahead then
                                met = meet(a1, ay, a2, by, c1, y1, c2, y2, tile.climb)
                            else
                                met = meet(a2, by, a1, ay, c1, y1, c2, y2, tile.climb)
                            end

                            if abs(offs - at) <= 0.01 and met and walkable(other, q) then
                                local t1, t2 = (c1 - a1) / (a2 - a1), (c2 - a1) / (a2 - a1)
                                t1, t2       = max(0, min(t1, t2)), min(1, max(t1, t2))
                                free[#free + 1]   = { t1, t2 }
                                links[#links + 1] =
                                {
                                    tile = other, poly = q, edge = e, from = t1, to = t2,
                                    ax = ax + (bx - ax) * t1, ay = ay + (by - ay) * t1, az = az + (bz - az) * t1,
                                    bx = ax + (bx - ax) * t2, by = ay + (by - ay) * t2, bz = az + (bz - az) * t2,
                                }
                            end
                        end
                    end
                end

                table.sort(free, function(u, v)
                    return u[1] < v[1]
                end)
            end
        end

        local done = 0
        for _, part in ipairs(free or {}) do
            if part[1] > done + 0.004 then
                walls[#walls + 1] = { ax + (bx - ax) * done, az + (bz - az) * done, ax + (bx - ax) * part[1], az + (bz - az) * part[1] }
            end

            done = max(done, part[2])
        end

        if done < 0.996 then
            walls[#walls + 1] = { ax + (bx - ax) * done, az + (bz - az) * done, bx, bz }
        end
    end

    tile.links[p], tile.walls[p] = links, walls
    return links
end

-----------------------------------
-- places on polygons
-----------------------------------
local function inside(tile, p, x, z)
    local poly, verts = tile.polys[p], tile.verts
    local count       = poly.vertCount
    local sign        = 0
    for e = 0, count - 1 do
        local a, b = poly.verts[e] * 3, poly.verts[(e + 1) % count] * 3
        local turn = (verts[b] - verts[a]) * (z - verts[a + 2]) - (verts[b + 2] - verts[a + 2]) * (x - verts[a])
        if turn > 1e-4 then
            if sign < 0 then
                return false
            end

            sign = 1
        elseif turn < -1e-4 then
            if sign > 0 then
                return false
            end

            sign = -1
        end
    end

    return true
end

-- the nearest point of the polygon's border
local function onBorder(tile, p, x, z)
    local poly, verts  = tile.polys[p], tile.verts
    local count        = poly.vertCount
    local best         = huge
    local bx, by, bz   = x, 0, z
    for e = 0, count - 1 do
        local a, b    = poly.verts[e] * 3, poly.verts[(e + 1) % count] * 3
        local ex, ez  = verts[b] - verts[a], verts[b + 2] - verts[a + 2]
        local long    = ex * ex + ez * ez
        local t       = long > 0 and max(0, min(1, ((x - verts[a]) * ex + (z - verts[a + 2]) * ez) / long)) or 0
        local px, pz  = verts[a] + ex * t, verts[a + 2] + ez * t
        local d       = (px - x) * (px - x) + (pz - z) * (pz - z)
        if d < best then
            best, bx, by, bz = d, px, verts[a + 1] + (verts[b + 1] - verts[a + 1]) * t, pz
        end
    end

    return bx, by, bz
end

-- the height of the ground there, from the finer triangles of the polygon
local function heightAt(tile, p, x, z)
    local poly, detail = tile.polys[p], tile.detail[p]
    local corner = {}
    for t = 0, detail.triCount - 1 do
        local tri = tile.dtris + (detail.triBase + t) * 4
        for i = 0, 2 do
            local v = tri[i]
            corner[i] = v < poly.vertCount and tile.verts + poly.verts[v] * 3 or tile.dverts + (detail.vertBase + v - poly.vertCount) * 3
        end

        local a, b, c  = corner[0], corner[1], corner[2]
        local ux, uz   = b[0] - a[0], b[2] - a[2]
        local vx, vz   = c[0] - a[0], c[2] - a[2]
        local wx, wz   = x - a[0], z - a[2]
        local area     = ux * vz - uz * vx
        -- (a few of the finer points have no height in the maps: they stand 13000 yalms up)
        if abs(area) > 1e-9 and max(a[1], b[1], c[1]) < tile.high + 5 then
            local s, r = (wx * vz - wz * vx) / area, (ux * wz - uz * wx) / area
            if s >= -1e-3 and r >= -1e-3 and s + r <= 1.001 then
                -- (some triangles are as thin as a hair: never higher or lower than their corners)
                local y = a[1] + (b[1] - a[1]) * s + (c[1] - a[1]) * r
                return max(min(a[1], b[1], c[1]), min(max(a[1], b[1], c[1]), y))
            end
        end
    end

    local _, y = onBorder(tile, p, x, z)
    return y
end

-- the polygon nearest to a place (inner coordinates) within so many yalms to the side and up or down
function Map:nearest(x, y, z, flat, tall)
    local best, near, bt, bp, bx, by, bz = huge, huge, nil, nil, nil, nil, nil
    for ty = floor((z - flat - self.z0) / self.height), floor((z + flat - self.z0) / self.height) do
        for tx = floor((x - flat - self.x0) / self.width), floor((x + flat - self.x0) / self.width) do
            local tile = self:tile(tx, ty)
            if tile and tile.low - tall <= y and tile.high + tall >= y then
                local verts = tile.verts
                for p = 0, tile.ground - 1 do
                    local poly                   = tile.polys[p]
                    local x1, x2, z1, z2, y1, y2 = huge, -huge, huge, -huge, huge, -huge
                    for i = 0, poly.vertCount - 1 do
                        local v = poly.verts[i] * 3
                        x1, x2  = min(x1, verts[v]), max(x2, verts[v])
                        y1, y2  = min(y1, verts[v + 1]), max(y2, verts[v + 1])
                        z1, z2  = min(z1, verts[v + 2]), max(z2, verts[v + 2])
                    end

                    if
                        x1 <= x + flat and x2 >= x - flat and z1 <= z + flat and z2 >= z - flat and
                        y1 <= y + tall and y2 >= y - tall and walkable(tile, p)
                    then
                        local px, py, pz, d
                        if inside(tile, p, x, z) then
                            px, py, pz = x, heightAt(tile, p, x, z), z
                            d          = max(0, abs(py - y) - tile.climb) ^ 2
                        else
                            px, py, pz = onBorder(tile, p, x, z)
                            d          = (px - x) ^ 2 + (py - y) ^ 2 + (pz - z) ^ 2
                        end

                        if d < best or (d == best and abs(py - y) < near) then
                            if abs(px - x) <= flat and abs(pz - z) <= flat and abs(py - y) <= tall then
                                best, near, bt, bp, bx, by, bz = d, abs(py - y), tile, p, px, py, pz
                            end
                        end
                    end
                end
            end
        end
    end

    return bt, bp, bx, by, bz
end

-- the ground at a place of the game, within so many yalms to the side (2.5 when left out). nil: none there
function Map:ground(at, flat)
    local tile, _, x, y, z = self:nearest(at.x, -at.y, -at.z, flat or 2.5, 5)
    return tile and { x = x, y = -y, z = -z } or nil
end

-----------------------------------
-- straight lines
-----------------------------------
-- walks along the ground from a place on polygon p toward tx, tz. Returns whether it got there, and the last place
function Map:ray(tile, p, x, z, tx, tz)
    local sx, sz, dx, dz = x, z, tx - x, tz - z
    for _ = 1, 256 do
        if inside(tile, p, tx, tz) then
            return true, tx, heightAt(tile, p, tx, tz), tz
        end

        -- the edge through which the line leaves this polygon
        local poly, verts  = tile.polys[p], tile.verts
        local count        = poly.vertCount
        local area         = 0
        for e = 1, count - 2 do
            local a, b, c = poly.verts[0] * 3, poly.verts[e] * 3, poly.verts[e + 1] * 3
            area = area + (verts[b] - verts[a]) * (verts[c + 2] - verts[a + 2]) - (verts[b + 2] - verts[a + 2]) * (verts[c] - verts[a])
        end

        local sign        = area >= 0 and 1 or -1
        local out, edge   = huge, nil
        for e = 0, count - 1 do
            local a, b    = poly.verts[e] * 3, poly.verts[(e + 1) % count] * 3
            local ex, ez  = verts[b] - verts[a], verts[b + 2] - verts[a + 2]
            local speed   = sign * (ex * dz - ez * dx) -- below 0: the line goes out over this edge
            if speed < -1e-9 then
                local t = sign * (ex * (sz - verts[a + 2]) - ez * (sx - verts[a])) / -speed
                if t < out then
                    out, edge = t, e
                end
            end
        end

        if not edge then
            return false, x, heightAt(tile, p, x, z), z
        end

        out          = max(0, min(1, out))
        x, z         = sx + dx * out, sz + dz * out
        local a, b   = poly.verts[edge] * 3, poly.verts[(edge + 1) % count] * 3
        local ex, ez = verts[b] - verts[a], verts[b + 2] - verts[a + 2]
        local part   = ((x - verts[a]) * ex + (z - verts[a + 2]) * ez) / (ex * ex + ez * ez)
        local ntile, npoly
        for _, link in ipairs(tile.links[p] or self:connect(tile, p)) do
            if
                link.edge == edge and
                part >= link.from - 1e-3 and
                part <= link.to + 1e-3
            then
                ntile, npoly = link.tile, link.poly
                break
            end
        end

        if not ntile then
            return false, x, heightAt(tile, p, x, z), z
        end

        tile, p = ntile, npoly
    end

    return false, x, heightAt(tile, p, x, z), z
end

-----------------------------------
-- areas that must not be entered (the zone lines)
-----------------------------------
-- list: { { name, x, y, z of the middle, turn in radians, size along x, y, z before the turn }, ... }, as in autoplay_exits.lua
function Map:keepOut(list)
    self.areas = {}
    for i, box in ipairs(list or {}) do
        self.areas[i] =
        {
            x = box[2], y = box[3], z = box[4], cos = math.cos(box[5]), sin = math.sin(box[5]),
            wide = box[6] / 2, tall = box[7] / 2 + OTHER_FLOOR, deep = box[8] / 2,
        }
    end
end

-- the part of a line (from t1 to t2) that is nearer than half to the middle, on one axis
local function within(at, way, half, t1, t2)
    if abs(way) < 1e-9 then
        return abs(at) < half and t1 or 2, t2
    end

    local a, b = (-half - at) / way, (half - at) / way
    return max(t1, min(a, b)), min(t2, max(a, b))
end

-- how far along the straight line from one place to another (0 to 1) it comes too near to one of the areas. nil: it does not.
-- Whoever stands too near already may go anywhere but nearer
function Map:barred(from, to)
    local first  = nil
    local ex, ez = to.x - from.x, to.z - from.z
    local long   = sqrt(ex * ex + ez * ez)
    for _, area in ipairs(self.areas or {}) do
        local dx, dz = from.x - area.x, from.z - area.z
        local u, v   = dx * area.cos - dz * area.sin, dx * area.sin + dz * area.cos
        local away   = max(abs(u) - area.wide, abs(v) - area.deep)
        if away < long + KEEP_OUT then
            local room   = min(KEEP_OUT, away) - 0.002
            local wide   = area.wide + room
            local deep   = area.deep + room
            local t1, t2 = within(u, ex * area.cos - ez * area.sin, wide, 0, 1)
            t1, t2       = within(v, ex * area.sin + ez * area.cos, deep, t1, t2)
            if
                wide > 0 and
                deep > 0 and
                t1 <= t2 and
                t1 < (first or 2) and
                abs(from.y + (to.y - from.y) * t1 - area.y) <= area.tall
            then
                first = t1
            end
        end
    end

    return first
end

-- is this place in one of the areas, or too near to it?
function Map:atArea(p)
    for _, area in ipairs(self.areas or {}) do
        local dx, dz = p.x - area.x, p.z - area.z
        if
            abs(dx * area.cos - dz * area.sin) < area.wide + KEEP_OUT and
            abs(dx * area.sin + dz * area.cos) < area.deep + KEEP_OUT and
            abs(p.y - area.y) <= area.tall
        then
            return true
        end
    end

    return false
end

-- does this way, from there on, keep out of all areas?
function Map:open(from, way)
    for _, point in ipairs(way) do
        if self:barred(from, point) then
            return false
        end

        from = point
    end

    return true
end

-- can one walk from here to there in a straight line, with room for a body on both sides?
function Map:clear(from, to, side)
    if self:barred(from, to) then
        return false
    end

    local x, z, tx, tz = from.x, -from.z, to.x, -to.z
    local long         = sqrt((tx - x) ^ 2 + (tz - z) ^ 2)
    local sx, sz       = 0, 0
    if long > 0.01 then
        sx, sz = -(tz - z) / long * (side or BODY), (tx - x) / long * (side or BODY)
    end

    for i = -1, 1 do
        local tile, p, px, _, pz = self:nearest(x + sx * i, -from.y, z + sz * i, 0.3, 5)
        if not tile then
            return false
        end

        local ok, _, y = self:ray(tile, p, px, pz, tx + sx * i, tz + sz * i)
        if not ok or abs(y + to.y) > 3 then
            return false -- (a height far off: another floor)
        end
    end

    return true
end

-- one step toward the next point of a way (or along a line that is clear), at most so many yalms. Returns the new place, and
-- false with the old one when no ground is ahead
function Map:step(from, to, most)
    local dx, dz = to.x - from.x, to.z - from.z
    local long   = sqrt(dx * dx + dz * dz)
    local part   = long > most and most / long or 1
    local gx, gz = from.x + dx * part, from.z + dz * part
    if self:barred(from, { x = gx, y = from.y + (to.y - from.y) * part, z = gz }) then
        return from, false
    end

    local tile, p, x, _, z = self:nearest(from.x, -from.y, -from.z, 0.5, 5)
    if tile then
        local ok, _, y = self:ray(tile, p, x, z, gx, -gz)
        if ok then
            return { x = gx, y = -y, z = gz }, true
        end
    end

    -- a line right over a corner of the net counts as blocked in ray, and at a few corners the net has a small hole. Both are
    -- crossed when there is ground on the line not far behind; a wall has none
    local rise = long > 0 and (to.y - from.y) / long or 0
    local went = long * part
    for ahead = went, min(long, went + HOLE), 0.5 do
        local y      = from.y + rise * ahead
        local ground = self:ground({ x = from.x + dx * ahead / long, y = y, z = from.z + dz * ahead / long }, 1.25)
        if ground then
            return { x = gx, y = ahead == went and ground.y or from.y + rise * went, z = gz }, true
        end
    end

    return from, false
end

-- how far one gets from here along a straight line, at most so many yalms: up to the wall, and no further. For places that are not
-- on a way (Map:step looks for ground a little ahead, and behind a wall there may be some)
function Map:along(from, to, most)
    local dx, dz = to.x - from.x, to.z - from.z
    local long   = sqrt(dx * dx + dz * dz)
    local part   = long > most and most / long or 1

    local tile, p, x, _, z = self:nearest(from.x, -from.y, -from.z, 0.5, 5)
    if not tile then
        return from
    end

    local _, ax, ay, az = self:ray(tile, p, x, z, from.x + dx * part, -(from.z + dz * part))
    local place         = { x = ax, y = -ay, z = -az }
    return self:barred(from, place) and from or place
end

-----------------------------------
-- ways
-----------------------------------
local function push(heap, node)
    local i = #heap + 1
    while i > 1 do
        local up = floor(i / 2)
        if heap[up].total <= node.total then
            break
        end

        heap[i] = heap[up]
        i       = up
    end

    heap[i] = node
end

local function pop(heap)
    local top, last, count = heap[1], heap[#heap], #heap - 1
    heap[count + 1] = nil
    if count == 0 then
        return top
    end

    local i = 1
    while true do
        local down = i * 2
        if down > count then
            break
        end

        if down < count and heap[down + 1].total < heap[down].total then
            down = down + 1
        end

        if heap[down].total >= last.total then
            break
        end

        heap[i] = heap[down]
        i       = down
    end

    heap[i] = last
    return top
end

-- a new search. most (optional): give up on ways longer than this many yalms. around: it looks for a way around the areas that
-- must not be entered (Search:step begins that by itself when the short way leads through one)
function Map:search(from, to, most, around)
    local search = setmetatable({ map = self, nodes = {}, heap = {}, seen = 0, most = most or huge, from = from, to = to, around = around }, Search)
    local st, sp, sx, sy, sz = self:nearest(from.x, -from.y, -from.z, 2.5, 5)
    local gt, gp, gx, gy, gz = self:nearest(to.x, -to.y, -to.z, 2.5, 5)
    if not st or not gt then
        search.done, search.why = true, st and 'no ground at the goal' or 'no ground at the start'
        return search
    end

    search.gt, search.gp                = gt, gp
    search.sx, search.sy, search.sz     = sx, sy, sz
    search.gx, search.gy, search.gz     = gx, gy, gz
    local far   = sqrt((gx - sx) ^ 2 + (gy - sy) ^ 2 + (gz - sz) ^ 2)
    local first = { tile = st, poly = sp, x = sx, y = sy, z = sz, cost = 0, left = far, total = far }
    search.nodes[st.number * 65536 + sp] = first
    search.near = first -- the one nearest to the goal, for a way that ends short of it
    push(search.heap, first)
    return search
end

-- goes on over so many polygons. True when it is over: then .path is the way, or nil with .why. With .partial it ends short of
-- the goal, and with .barred too that is because of an area that must not be entered
function Search:step(polygons)
    if self.detour then
        return self:goAround(polygons)
    elseif self.done then
        return true
    elseif not self:spread(polygons) then
        return false
    end

    return self.around or not self:cut()
end

-- the way that was found ends where it comes to an area. True when it did come to one: then it looks for another way first
function Search:cut()
    local at = self.from
    for i, point in ipairs(self.path or {}) do
        local part = self.map:barred(at, point)
        if part then
            part          = max(0, part - 0.05 / max(0.05, sqrt((point.x - at.x) ^ 2 + (point.z - at.z) ^ 2)))
            local x, y, z = at.x + (point.x - at.x) * part, at.y + (point.y - at.y) * part, at.z + (point.z - at.z) * part
            local ground  = self.map:ground({ x = x, y = y, z = z }, 0.5)
            local short   = {}
            for n = 1, i - 1 do
                short[n] = self.path[n]
            end

            short[i]    = { x = x, y = ground and ground.y or y, z = z }
            self.detour = self.map:search(self.from, self.to, min(self.most, self.long + DETOUR), true)
            self.path   = short
            return true
        end

        at = point
    end

    return false
end

function Search:goAround(polygons)
    if not self.detour:step(polygons) then
        return false
    end

    if
        self.detour.path and
        not self.detour.partial and
        self.map:open(self.from, self.detour.path) -- (not when start and goal are on one polygon with an area between them)
    then
        self.path, self.long, self.partial = self.detour.path, self.detour.long, nil
    else
        self.partial, self.barred = true, true
    end

    self.detour = nil
    return true
end

-- where the way goes over this edge (0 to 1 along it): best where the straight line to the goal does. Around the areas it may
-- have to be somewhere else, and nil: nowhere
function Search:over(node, link, best, rim)
    if not self.around then
        return best
    end

    local map, found = self.map, nil
    local here       = { x = node.x, y = -node.y, z = -node.z }
    local last       = link.tile == self.gt and link.poly == self.gp and self.to
    for i = 0, 9 do
        local t = i == 0 and best or rim + (1 - 2 * rim) * (i - 1) / 8
        if not found or abs(t - best) < abs(found - best) then
            local there = { x = link.ax + (link.bx - link.ax) * t, y = -(link.ay + (link.by - link.ay) * t), z = -(link.az + (link.bz - link.az) * t) }
            if not map:barred(here, there) and not (last and map:barred(there, last)) then
                found = t
            end
        end
    end

    return found
end

function Search:spread(polygons)
    local stop         = self.seen + polygons
    local map, heap    = self.map, self.heap
    local nodes        = self.nodes
    local gx, gy, gz   = self.gx, self.gy, self.gz
    while #heap > 0 do
        local node = pop(heap)
        if not node.closed and node.total <= self.most then
            node.closed = true
            self.seen   = self.seen + 1
            if node.tile == self.gt and node.poly == self.gp then
                self.done = true
                self:pull(node)
                return true
            end

            if node.left < self.near.left then
                self.near = node
            end

            for _, link in ipairs(node.tile.links[node.poly] or map:connect(node.tile, node.poly)) do
                local key   = link.tile.number * 65536 + link.poly
                local there = nodes[key]
                if not there or not there.closed then
                    -- where the straight line to the goal crosses this edge, or the end of the edge nearest to that
                    local ex, ez = link.bx - link.ax, link.bz - link.az
                    local rx, rz = gx - node.x, gz - node.z
                    local cross  = ex * rz - ez * rx
                    local t      = 0.5
                    if abs(cross) > 1e-6 then
                        t = ((node.x - link.ax) * rz - (node.z - link.az) * rx) / cross
                    end

                    local rim = min(0.5, BERTH / max(0.01, sqrt(ex * ex + ez * ez)))
                    t         = self:over(node, link, max(rim, min(1 - rim, t)), rim)
                    local x, y, z, cost
                    if t then
                        x, y, z = link.ax + ex * t, link.ay + (link.by - link.ay) * t, link.az + ez * t
                        cost    = node.cost + sqrt((x - node.x) ^ 2 + (y - node.y) ^ 2 + (z - node.z) ^ 2)
                    end

                    if t and (not there or cost < there.cost) then
                        local left  = sqrt((gx - x) ^ 2 + (gy - y) ^ 2 + (gz - z) ^ 2)
                        local fresh = { tile = link.tile, poly = link.poly, x = x, y = y, z = z, cost = cost, left = left, total = cost + left, back = node, link = link }
                        if there then
                            there.closed = true -- (the old one is still in the heap)
                        end

                        nodes[key] = fresh
                        push(heap, fresh)
                    end
                end
            end
        end

        if self.seen >= MOST_NODES then
            break
        end

        if self.seen >= stop then
            return false
        end
    end

    self.done    = true
    self.partial = true
    self.why     = self.seen >= MOST_NODES and 'searched too far' or 'no way there'
    if self.near.back then
        self:pull(self.near)
    end

    return true
end

-- how far along an edge, from this end of it, one is clear of the walls that meet it there (path_inset.cpp vertexOffset)
local function clearOf(walls, x, z, ox, oz, long)
    local ax, az  = (ox - x) / long, (oz - z) / long
    local offset  = 0
    for i = 1, #walls do
        local wall   = walls[i]
        local wx, wz = nil, nil
        if (wall[1] - x) ^ 2 + (wall[2] - z) ^ 2 < 0.0001 then
            wx, wz = wall[3] - wall[1], wall[4] - wall[2]
        elseif (wall[3] - x) ^ 2 + (wall[4] - z) ^ 2 < 0.0001 then
            wx, wz = wall[1] - wall[3], wall[2] - wall[4]
        end

        local size = wx and sqrt(wx * wx + wz * wz) or 0
        if size > 1e-4 then
            local along = (ax * wx + az * wz) / size
            local need  = BERTH
            if along > 0 then
                local sine = sqrt(max(0, 1 - along * along))
                need       = sine > 1e-3 and BERTH / sine or long
            end

            offset = max(offset, need)
        end
    end

    return offset
end

-- the shortest line through the edges that the search crossed (Detour's findStraightPath), with the edges cut shorter near walls
function Search:pull(last)
    local edges, node = {}, last
    while node.back do
        table.insert(edges, 1, node)
        node = node.back
    end

    local ex, ey, ez = self.gx, self.gy, self.gz
    if self.partial then
        ex, ey, ez = last.x, last.y, last.z
    end

    local count = #edges
    local lx, ly, lz, rx, ry, rz = {}, {}, {}, {}, {}, {}
    for i, step in ipairs(edges) do
        local link  = step.link
        local dx, dy, dz = link.bx - link.ax, link.by - link.ay, link.bz - link.az
        local long  = sqrt(dx * dx + dz * dz)
        local t1, t2 = 0, 1
        if long > 1e-4 then
            local walls = {}
            for _, side in ipairs({ step.back, step }) do
                if not side.tile.walls[side.poly] then
                    self.map:connect(side.tile, side.poly)
                end

                for _, wall in ipairs(side.tile.walls[side.poly]) do
                    walls[#walls + 1] = wall
                end
            end

            local c1 = clearOf(walls, link.ax, link.az, link.bx, link.bz, long)
            local c2 = clearOf(walls, link.bx, link.bz, link.ax, link.az, long)
            if c1 + c2 < long then
                t1, t2 = c1 / long, 1 - c2 / long
            else
                t1 = c1 / (c1 + c2)
                t2 = t1
            end
        end

        lx[i], ly[i], lz[i] = link.ax + dx * t1, link.ay + dy * t1, link.az + dz * t1
        rx[i], ry[i], rz[i] = link.ax + dx * t2, link.ay + dy * t2, link.az + dz * t2
    end

    count                                  = count + 1
    lx[count], ly[count], lz[count]        = ex, ey, ez
    rx[count], ry[count], rz[count]        = ex, ey, ez

    -- the funnel: apex, and its left and right side
    local path          = {}
    local px, pz        = self.sx, self.sz
    local ax, az, ai    = px, pz, 0
    local bx, bz, bi    = px, pz, 0
    local i             = 1
    while i <= count do
        local turned = false
        -- the right side
        if (rx[i] - px) * (bz - pz) - (bx - px) * (rz[i] - pz) <= 0 then
            if
                (px == bx and pz == bz) or
                (rx[i] - px) * (az - pz) - (ax - px) * (rz[i] - pz) > 0
            then
                bx, bz, bi = rx[i], rz[i], i
            else
                path[#path + 1] = { x = lx[ai], y = -ly[ai], z = -lz[ai] }
                px, pz          = ax, az
                bx, bz, bi      = ax, az, ai
                i, turned       = ai, true
            end
        end

        if not turned and (lx[i] - px) * (az - pz) - (ax - px) * (lz[i] - pz) >= 0 then
            if
                (px == ax and pz == az) or
                (lx[i] - px) * (bz - pz) - (bx - px) * (lz[i] - pz) < 0
            then
                ax, az, ai = lx[i], lz[i], i
            else
                path[#path + 1] = { x = rx[bi], y = -ry[bi], z = -rz[bi] }
                px, pz          = bx, bz
                ax, az, ai      = bx, bz, bi
                i               = bi
            end
        end

        i = i + 1
    end

    path[#path + 1] = { x = ex, y = -ey, z = -ez }

    -- points that say the same place twice are of no use
    local clean, bx0, bz0, long = {}, self.sx, -self.sz, 0
    for n, point in ipairs(path) do
        local d = sqrt((point.x - bx0) ^ 2 + (point.z - bz0) ^ 2)
        if d > 0.05 or n == #path then
            clean[#clean + 1] = point
            long              = long + d
            bx0, bz0          = point.x, point.z
        end
    end

    if self.around then
        clean, long = self:straighten(edges, clean, long)
    end

    self.path, self.long = clean, long
end

-- the shortest line may cut through an area that the search went around: then from edge to edge as the search went, without the
-- points that are not needed
function Search:straighten(edges, short, long)
    local map, at = self.map, self.from
    if map:open(at, short) then
        return short, long
    end

    local points, way = {}, {}
    for i, node in ipairs(edges) do
        points[i] = { x = node.x, y = -node.y, z = -node.z }
    end

    points[#points + 1] = { x = self.gx, y = -self.gy, z = -self.gz }
    at, long            = self.from, 0
    local i             = 1
    while i <= #points do
        local far = i
        while far < #points and map:clear(at, points[far + 1]) do
            far = far + 1
        end

        long            = long + sqrt((points[far].x - at.x) ^ 2 + (points[far].z - at.z) ^ 2)
        at              = points[far]
        way[#way + 1]   = at
        i               = far + 1
    end

    return way, long
end

return Nav
