-----------------------------------
-- Bot players' auction prices by supply and demand (2026-12-16, Anil: "a real economical simulation by bots: they
-- raise/undercut according to demand and supply"). Lua only, for the AH simulator OFF (with it on, ah_sim.py prices).
-- Nothing is conjured: only real listings and real sales count.
--
-- What it knows (kept in log/bots_market.dat, so a restart does not forget it):
--   * every listing a bot puts up (bots_craft.lua calls P.listed)
--   * sales: every MARKET_LOOK seconds bots_craft.lua's market look calls P.look, which reads the auction house
--     (BotAucListings, the newest 520 unsold listings). A bot listing seen up before and now gone before the auction
--     house could have sent it back (EXPIRE) was bought: by you, or by a bot buying gear or materials.
--     Gone at or after EXPIRE: it came back unsold.
--   * supply: the listings of the same item up right now and the cheapest one (bots_craft.lua's aucBook)
-- How a bot prices an item it lists (P.price):
--   anchor  = the median of its sales in the last WINDOW if there are MIN_SALES of them, else the fair price
--   came back unsold since its last sale -> at most the last unsold asking price less LADDER x the times in a row it
--             came back (at most LADDER_MAX): 750000 -> 675000 -> 540000 -> 378000 -> ... until a buyer can pay
--   none up                 -> anchor, a little more per recent sale (up to RAISE_MAX more)
--   sells as fast as listed -> the higher of anchor and the cheapest up (at most anchor x (1 + RAISE_MAX))
--   more up than sells      -> UNDERCUT under the cheapest, never under anchor x FLOOR_SHARE
--   always: above what a shop pays for it, never above what an NPC shop sells it for. When the price it would ask
--   is no better than a shop (shop pay x NPC_MARGIN), it sells it to a shop instead.
-- Logs: "[bots] market sale:", "[bots] market unsold:", "[bots] market: ... (30 min summary)"; the listing line in
-- bots_craft.lua says why it asked that price.
-----------------------------------
local P = { open = {}, sales = {}, unsold = {}, loaded = false, dirty = false, savedAt = 0, sumAt = 0,
    stat = { sales = 0, unsold = 0, gil = 0 } }

P.cfg = {
    PATH        = 'log/bots_market.dat',
    WINDOW      = 7 * 86400, -- sales and returns this recent count
    EXPIRE      = 3 * 86400, -- settings/search.lua EXPIRE_DAYS: the auction house sends a listing back after this
    MIN_SALES   = 3,         -- sales it takes before their median beats the fair price
    UNSOLD_KEEP = 30 * 86400, -- unsold returns this recent count
    LADDER      = 0.10,      -- off the last unsold asking price, times the returns in a row
    LADDER_MAX  = 0.50,
    RAISE_STEP  = 0.05,      -- more per recent sale when none is up
    RAISE_MAX   = 0.30,
    UNDERCUT    = { 0.03, 0.06 },
    FLOOR_SHARE = 0.80,      -- never undercut below this share of the anchor
    NPC_MARGIN  = 1.25,      -- (bots_craft.lua's: a listing must earn this much more than a shop pays)
    SETTLE      = 90,        -- a listing this young is not judged yet (the auction house may not show it yet)
    SUMMARY     = 1800,
}

local function key(id, stack)
    return id * 2 + (stack and 1 or 0)
end

local function load()
    if P.loaded then
        return
    end

    P.loaded = true
    local f = io.open(P.cfg.PATH, 'r')
    if not f then
        return
    end

    for line in f:lines() do
        local kind, a, b, c, d, e, g = line:match('^(%a) (%d+) (%d+) (%d+) (%d+) ?(%d*) ?(%d*)')
        if kind == 'O' then
            -- O seller id stack price t seen
            P.open[#P.open + 1] = { seller = tonumber(a), id = tonumber(b), stack = c == '1', price = tonumber(d),
                t = tonumber(e) or os.time(), seen = g == '1' }
        elseif kind == 'S' then
            -- S id stack price t
            local k = key(tonumber(a), b == '1')
            P.sales[k] = P.sales[k] or {}
            table.insert(P.sales[k], { price = tonumber(c), t = tonumber(d) })
        elseif kind == 'U' then
            -- U id stack t price
            local k = key(tonumber(a), b == '1')
            P.unsold[k] = P.unsold[k] or {}
            table.insert(P.unsold[k], { t = tonumber(c), price = tonumber(d) or 0 })
        end
    end

    f:close()
end

local function prune(t)
    -- (sales are kept as long as returns: the last sale tells which returns came in a row)
    local old = t - P.cfg.UNSOLD_KEEP
    for k, list in pairs(P.sales) do
        local keep = {}
        for _, s in ipairs(list) do
            if s.t >= old then
                keep[#keep + 1] = s
            end
        end

        P.sales[k] = #keep > 0 and keep or nil
    end

    local oldU = t - P.cfg.UNSOLD_KEEP
    for k, list in pairs(P.unsold) do
        local keep = {}
        for _, u in ipairs(list) do
            if u.t >= oldU then
                keep[#keep + 1] = u
            end
        end

        P.unsold[k] = #keep > 0 and keep or nil
    end
end

local function save(t)
    if not P.dirty or t - P.savedAt < 60 then
        return
    end

    prune(t)
    local f = io.open(P.cfg.PATH, 'w')
    if not f then
        return
    end

    for _, o in ipairs(P.open) do
        f:write(string.format('O %d %d %d %d %d %d\n', o.seller, o.id, o.stack and 1 or 0, o.price, o.t, o.seen and 1 or 0))
    end

    for k, list in pairs(P.sales) do
        for _, s in ipairs(list) do
            f:write(string.format('S %d %d %d %d\n', math.floor(k / 2), k % 2, s.price, s.t))
        end
    end

    for k, list in pairs(P.unsold) do
        for _, u in ipairs(list) do
            f:write(string.format('U %d %d %d %d\n', math.floor(k / 2), k % 2, u.t, u.price))
        end
    end

    f:close()
    P.dirty, P.savedAt = false, t
end

-- a bot put a listing up (bots_craft.lua, after BotAucSell)
function P.listed(seller, id, stack, price)
    load()
    P.open[#P.open + 1] = { seller = seller, id = id, stack = stack and true or false, price = price, t = os.time(), seen = false }
    P.dirty = true
end

-- the market look: which bot listings sold, which came back unsold
function P.look()
    load()
    if type(BotAucListings) ~= 'function' then
        return
    end

    local t = os.time()
    local ok, rows = pcall(BotAucListings, 0, 500)
    if not ok or type(rows) ~= 'table' then
        return
    end

    local up = {}
    local n = 0
    for _, l in ipairs(rows) do
        local k = string.format('%d:%d:%d:%d', l.seller or 0, l.id, l.stack and 1 or 0, l.price)
        up[k] = (up[k] or 0) + 1
        n = n + 1
    end

    -- the read holds the newest listings only; when it is full, a listing older than the oldest one of ours it
    -- still shows may simply be out of its reach: those are not judged
    local complete = n < 500
    table.sort(P.open, function(x, y)
        return x.t > y.t
    end)

    local horizon = 0
    local present = {}
    for i, o in ipairs(P.open) do
        local k = string.format('%d:%d:%d:%d', o.seller, o.id, o.stack and 1 or 0, o.price)
        if (up[k] or 0) > 0 then
            up[k] = up[k] - 1
            present[i] = true
            horizon = o.t
            if not o.seen then
                o.seen = true
                P.dirty = true
            end
        end
    end

    local keep = {}
    for i, o in ipairs(P.open) do
        local age = t - o.t
        if present[i] or age < P.cfg.SETTLE then
            keep[#keep + 1] = o
        elseif not complete and o.t < horizon then
            -- (out of the read's reach: still up, or not; forgotten once it must have expired)
            if age < P.cfg.EXPIRE + 86400 then
                keep[#keep + 1] = o
            end
        elseif not o.seen then
            -- never seen up (the auction house refused it, or it went at once): no evidence either way
            if age < 3600 then
                keep[#keep + 1] = o
            end
        else
            local k = key(o.id, o.stack)
            if age < P.cfg.EXPIRE - 300 then
                P.sales[k] = P.sales[k] or {}
                table.insert(P.sales[k], { price = o.price, t = t })
                P.stat.sales, P.stat.gil = P.stat.sales + 1, P.stat.gil + o.price
                print(string.format('[bots] market sale: item %d%s sold for %d gil after %d min', o.id,
                    o.stack and ' (stack)' or '', o.price, math.floor(age / 60)))
            else
                P.unsold[k] = P.unsold[k] or {}
                table.insert(P.unsold[k], { t = t, price = o.price })
                P.stat.unsold = P.stat.unsold + 1
                print(string.format('[bots] market unsold: item %d%s at %d gil came back after %d h', o.id,
                    o.stack and ' (stack)' or '', o.price, math.floor(age / 3600)))
            end

            P.dirty = true
        end
    end

    P.open = keep
    if t - P.sumAt >= P.cfg.SUMMARY then
        if P.sumAt > 0 then
            local items = 0
            for _ in pairs(P.sales) do
                items = items + 1
            end

            print(string.format('[bots] market: %d bot listings watched | last 30 min %d sold (%d gil), %d came back unsold | %d items with sales on record',
                #P.open, P.stat.sales, P.stat.gil, P.stat.unsold, items))
        end

        P.sumAt = t
        P.stat = { sales = 0, unsold = 0, gil = 0 }
    end

    save(t)
end

-- recent sales of an item: count, median price; returns unsold in a row since its last sale, the lowest asking
-- price among them
function P.stats(id, stack)
    load()
    local k = key(id, stack)
    local old = os.time() - P.cfg.WINDOW
    local prices, lastSale = {}, 0
    for _, s in ipairs(P.sales[k] or {}) do
        lastSale = math.max(lastSale, s.t)
        if s.t >= old then
            prices[#prices + 1] = s.price
        end
    end

    local unsold, lowest = 0, nil
    for _, u in ipairs(P.unsold[k] or {}) do
        if u.t > lastSale then
            unsold = unsold + 1
            if u.price > 0 and (not lowest or u.price < lowest) then
                lowest = u.price
            end
        end
    end

    table.sort(prices)
    local median = #prices > 0 and prices[math.floor((#prices + 1) / 2)] or nil
    return #prices, median, unsold, lowest
end

-- the price a bot asks: price, why; or nil, why when a shop pays about as much (sell it there instead).
-- fair: bots_craft.lua's worth of the listing; shopPays: what a shop pays for it (whole stack for a stack);
-- npcSells: what an NPC shop sells it for (whole stack), or nil; book: aucBook (others' listings up now)
function P.price(id, stack, fair, shopPays, npcSells, book)
    local c = P.cfg
    local sold, median, unsold, lowest = P.stats(id, stack)
    local anchor = (sold >= c.MIN_SALES and median) or fair
    if unsold > 0 and lowest then
        anchor = math.min(anchor, lowest * (1 - math.min(c.LADDER_MAX, c.LADDER * unsold)))
    end

    local b = book and book[id]
    local list = b and (stack and b.stacks or b.singles) or nil
    local supply = list and #list or 0
    local cheapest = list and list[1] or nil

    local price, why
    if supply == 0 then
        price = anchor * (1 + math.min(c.RAISE_MAX, c.RAISE_STEP * sold))
        why = string.format('none up, %d sold in 7 days', sold)
    elseif sold >= supply then
        price = math.min(math.max(anchor, cheapest), anchor * (1 + c.RAISE_MAX))
        why = string.format('%d up, %d sold in 7 days: selling', supply, sold)
    else
        local cut = c.UNDERCUT[1] + math.random() * (c.UNDERCUT[2] - c.UNDERCUT[1])
        price = math.max(anchor * c.FLOOR_SHARE, cheapest * (1 - cut))
        why = string.format('%d up from %d, %d sold in 7 days: undercuts', supply, cheapest, sold)
    end

    if unsold > 0 then
        why = why .. string.format(', came back unsold %d times in a row (lowest ask %d)', unsold, lowest or 0)
    end

    price = price * (0.98 + math.random() * 0.04)
    if npcSells and npcSells > shopPays then
        price = math.min(price, npcSells)
    end

    price = math.floor(price)
    if price < shopPays * c.NPC_MARGIN then
        return nil, why .. ': a shop pays about as much'
    end

    return math.max(price, shopPays + 1), why
end

return P
