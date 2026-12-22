-- Makes a small walking map (.nav, a Detour tile set) from a drawing, for the auto-play tests.
--   local F = dofile(root .. '/modules/custom/tests/autoplay_map_fixture.lua')
--   F.write(path, { '....', '.##.', '....' }, { height = function(col, row) return 0 end })
-- One sign is a square of 8 x 8 yalms: . ground, # nothing, x ground that is switched off. A tile is 4 x 4 signs, as wide as in
-- the real maps. The first sign lies at x 0..8, z 0..-8 (the game's z; the map file turns y and z around).
local ffi = require('ffi')
local F   = { CELL = 8 }

local function int(v) return ffi.string(ffi.new('int32_t[1]', v), 4) end
local function float(v) return ffi.string(ffi.new('float[1]', v), 4) end
local function short(v) return string.char(v % 256, math.floor(v / 256)) end

-- the middle of a square, as a place of the game
function F.at(col, row, dx, dz)
    return { x = (col - 0.5) * F.CELL + (dx or 0), y = 0, z = -(row - 0.5) * F.CELL + (dz or 0) }
end

function F.write(path, rows, opts)
    opts = opts or {}
    local heightAt = opts.height or function() return 0 end -- (at the corners of the squares, col and row from 0)
    local tiles, wide, high = {}, math.ceil(#rows[1] / 4), math.ceil(#rows / 4)
    local function sign(col, row)
        local line = rows[row]
        local s = line and col >= 1 and line:sub(col, col) or ''
        return s ~= '' and s ~= '#' and s or nil
    end

    for ty = 0, high - 1 do
        for tx = 0, wide - 1 do
            local number, count, verts, polys, details, tris = {}, 0, {}, {}, {}, {}
            for row = ty * 4 + 1, ty * 4 + 4 do
                for col = tx * 4 + 1, tx * 4 + 4 do
                    if sign(col, row) then
                        number[row * 100 + col] = count
                        count = count + 1
                    end
                end
            end

            local low, top = 1e9, -1e9
            for row = ty * 4, ty * 4 + 4 do
                for col = tx * 4, tx * 4 + 4 do
                    local y = heightAt(col, row)
                    low, top = math.min(low, y), math.max(top, y)
                    verts[#verts + 1] = float(col * F.CELL) .. float(y) .. float(row * F.CELL)
                end
            end

            for row = ty * 4 + 1, ty * 4 + 4 do
                for col = tx * 4 + 1, tx * 4 + 4 do
                    if sign(col, row) then
                        local c, r = col - tx * 4 - 1, row - ty * 4 - 1
                        local v = { r * 5 + c, (r + 1) * 5 + c, (r + 1) * 5 + c + 1, r * 5 + c + 1 }
                        -- the edges: x-, z+, x+, z-, and the side of the tile they may lie on
                        local sides = { { col - 1, row, 4 }, { col, row + 1, 2 }, { col + 1, row, 0 }, { col, row - 1, 6 } }
                        local neis = {}
                        for e, side in ipairs(sides) do
                            local other = number[side[2] * 100 + side[1]]
                            local border = math.floor((side[1] - 1) / 4) ~= tx or math.floor((side[2] - 1) / 4) ~= ty
                            neis[e] = border and 0x8000 + side[3] or other and other + 1 or 0
                        end

                        local p = int(0)
                        for i = 1, 6 do p = p .. short(v[i] or 0) end
                        for i = 1, 6 do p = p .. short(neis[i] or 0) end
                        polys[#polys + 1] = p .. short(sign(col, row) == 'x' and 0x11 or 1) .. string.char(4, 0)
                        details[#details + 1] = int(0) .. int(#tris) .. string.char(0, 2, 0, 0)
                        tris[#tris + 1] = string.char(0, 1, 2, 0)
                        tris[#tris + 1] = string.char(0, 2, 3, 0)
                    end
                end
            end

            if count > 0 then
                local span = 4 * F.CELL
                local body = int(0x444E4156) .. int(7) .. int(tx) .. int(ty) .. int(0) .. int(0) ..
                    int(count) .. int(#verts) .. int(0) .. int(#details) .. int(0) .. int(#tris) .. int(0) .. int(0) .. int(count) ..
                    float(2) .. float(0) .. float(1) ..
                    float(tx * span) .. float(low) .. float(ty * span) .. float((tx + 1) * span) .. float(top) .. float((ty + 1) * span) .. float(2) ..
                    table.concat(verts) .. table.concat(polys) .. table.concat(details) .. table.concat(tris)
                tiles[#tiles + 1] = int(#tiles + 1) .. int(#body) .. body
            end
        end
    end

    local file = assert(io.open(path, 'wb'))
    file:write(int(opts.magic or 0x4D534554), int(1), int(#tiles), float(0), float(0), float(0), float(4 * F.CELL), float(4 * F.CELL), int(256), int(1024), table.concat(tiles))
    file:close()
end

return F
