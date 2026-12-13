-----------------------------------
-- XITrove: squad bags (XiTroveBag*) and Exclusive / Rare items in storage, against the real C++ module and the real
-- (disposable) database. Design: squad-bags-design-2026-12-03.md.
-- A bag is the storage of ONE squad mate of a character, in warehouse_squad_item; the trove stays in warehouse_item.
-----------------------------------
local item =
{
    FIRE_CRYSTAL  = 4096,  -- stacks to 12
    ECHO_DROPS    = 4151,  -- stacks to 12
    ORANGE_JUICE  = 4422,  -- stacks to 12
    WOODEN_ARROW  = 17318, -- stacks to 99 (ammunition: a part of a stack is never moved)
    BRONZE_SWORD  = 16535, -- does not stack
    SMART_GRENADE = 19202, -- Exclusive, not sendable to the same account
    AUGURY_SHELL  = 494,   -- Rare and undeliverable
    HOURGLASS     = 4237,  -- has an onItemDrop script: still refused
}

local counter = 0
local function newReqId()
    counter = counter + 1
    return string.format('b%05d%04d', os.time() % 100000, counter)
end

describe('Module: xitrove squad bags', function()
    local players = {}

    local function spawn()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        players[#players + 1] = p
        assert(XiTroveInfo(p).ok, 'fixture: the trove of a new character')
        return p, XiTroveTest.accid(p)
    end

    local function scopeOf(p)
        return XiTroveTest.scope(p:getID())
    end

    local function mateOf(p, slot)
        local id = XiTroveTest.makeMate(p:getID(), slot or 1)
        assert(id and id > 0, 'fixture: a squad mate')
        return id
    end

    local function slotOf(p, itemId)
        local found = p:findItem(itemId)
        return found and found:getSlotID() or nil
    end

    -- inventory -> the trove (mate nil) or a mate's bag
    local function put(p, mate, itemId, qty, id)
        local slot = slotOf(p, itemId)
        assert(slot, 'fixture: item ' .. itemId .. ' is not in the inventory')
        local view = XiTroveInvSlot(p, slot)
        assert(view.ok, 'fixture: the slot view')
        if mate then
            return XiTroveBagPut(p, mate, scopeOf(p), id or newReqId(), slot, itemId, qty or view.qty, view.fp)
        end

        return XiTrovePut(p, scopeOf(p), id or newReqId(), slot, itemId, qty or view.qty, view.fp)
    end

    local function bagRows(accid, mate)
        local out = {}
        for _, row in ipairs(XiTroveTest.bagRows(accid)) do
            if mate == nil or row.mate_id == mate then
                out[#out + 1] = row
            end
        end

        return out
    end

    local function quantities(rows, itemId)
        local out = {}
        for _, row in ipairs(rows) do
            if row.itemid == itemId then
                out[#out + 1] = row.quantity
            end
        end

        return table.concat(out, ',')
    end

    local function lastLog(accid)
        local rows = XiTroveTest.logRows(accid)
        return rows[#rows], #rows
    end

    local function rev(accid)
        return XiTroveTest.accountRow(accid)[1].rev
    end

    local function state(p, accid)
        local parts = {}
        for _, row in ipairs(XiTroveTest.troveRows(accid)) do
            parts[#parts + 1] = string.format('t%d:%d:%d', row.id, row.itemid, row.quantity)
        end

        for _, row in ipairs(XiTroveTest.bagRows(accid)) do
            parts[#parts + 1] = string.format('b%d:%d:%d:%d', row.id, row.mate_id, row.itemid, row.quantity)
        end

        for _, row in ipairs(XiTroveTest.inventoryRows(p:getID())) do
            parts[#parts + 1] = string.format('i%d:%d:%d', row.slot, row.itemId, row.quantity)
        end

        return table.concat(parts, ' ') .. ' | rev ' .. rev(accid) .. ' | log ' .. #XiTroveTest.logRows(accid) .. ' | gen ' ..
            tostring(XiTroveTest.charVarDb(p:getID(), '[WH]gen'))
    end

    before_each(function()
        XiTroveTest.reset()
        XiTroveTest.setEnabled(true)
        XiTroveTest.coopGuestTable(false)
        players = {}
    end)

    after_each(function()
        XiTroveTest.clearFault()
        XiTroveTest.joinHolder()
        XiTroveTest.joinRaceVoid()
        for _, p in ipairs(players) do
            XiTroveTest.cleanMates(p:getID())
            XiTroveTest.cleanAccount(XiTroveTest.accid(p))
        end

        XiTroveTest.setBagsAvailable(nil)
        XiTroveTest.reset()
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- Exclusive and Rare items in storage (owner decision 2026-12-03)
    ---------------------------------------------------------------------------------------------------------------
    describe('Exclusive and Rare items', function()
        it('an Exclusive item (not sendable to its own account) is deposited and taken out again', function()
            local p, accid = spawn()
            p:addItem(item.SMART_GRENADE)
            local view = XiTroveInvSlot(p, slotOf(p, item.SMART_GRENADE))
            assert(view.policy == '' or view.policy == nil, 'policy of an Exclusive item: ' .. tostring(view.policy))
            local r = put(p, nil, item.SMART_GRENADE)
            assert(r.ok, 'deposit of an Exclusive item: ' .. tostring(r.code))
            assert(p:getItemCount(item.SMART_GRENADE) == 0 and #XiTroveTest.troveRows(accid) == 1, 'it is in the trove')
            local t = XiTroveTake(p, scopeOf(p), newReqId(), r.row, item.SMART_GRENADE, 1)
            assert(t.ok, 'withdrawal of an Exclusive item: ' .. tostring(t.code))
            assert(p:getItemCount(item.SMART_GRENADE) == 1 and #XiTroveTest.troveRows(accid) == 0, 'it is back')
        end)

        it('a Rare, undeliverable item is stored; a second one can be obtained; taking one out while holding one is refused', function()
            local p, accid = spawn()
            p:addItem(item.AUGURY_SHELL)
            local r = put(p, nil, item.AUGURY_SHELL)
            assert(r.ok, 'deposit of a Rare item: ' .. tostring(r.code))
            p:addItem(item.AUGURY_SHELL) -- obtained again while the first lies in the trove
            assert(p:getItemCount(item.AUGURY_SHELL) == 1, 'fixture: a second one in the inventory')
            local before = state(p, accid)
            local t      = XiTroveTake(p, scopeOf(p), newReqId(), r.row, item.AUGURY_SHELL, 1)
            assert(not t.ok and t.code == 'rare', 'a second Rare into one inventory: ' .. tostring(t.code))
            assert(state(p, accid) == before, 'the refusal changed something')
            -- the second one can be stored too: two of one Rare item, in storage
            local r2 = put(p, nil, item.AUGURY_SHELL)
            assert(r2.ok and #XiTroveTest.troveRows(accid) == 2, 'two of one Rare item in the trove: ' .. tostring(r2.code))
            -- and with none in the inventory one comes out
            assert(XiTroveTake(p, scopeOf(p), newReqId(), r.row, item.AUGURY_SHELL, 1).ok, 'a Rare item out again')
        end)

        it('an item with an onItemDrop script is still refused', function()
            local p, accid = spawn()
            p:addItem(item.HOURGLASS)
            local before = state(p, accid)
            local r      = put(p, nil, item.HOURGLASS)
            assert(not r.ok and r.code == 'script', 'the script rule: ' .. tostring(r.code))
            assert(state(p, accid) == before, 'the refusal changed something')
        end)
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- Inventory <-> bag
    ---------------------------------------------------------------------------------------------------------------
    describe('give and take', function()
        it('a stack goes from the inventory into a mate\'s bag and back: the bag table, not the trove; logged; the token moves', function()
            local p, accid = spawn()
            local mate     = mateOf(p)
            p:addItem(item.ECHO_DROPS, 5)
            local gen0 = XiTroveTest.charVarDb(p:getID(), '[WH]gen')
            local rev0 = rev(accid)

            local r = put(p, mate, item.ECHO_DROPS)
            assert(r.ok and r.op == 'bput', 'give: ' .. tostring(r.code))
            assert(p:getItemCount(item.ECHO_DROPS) == 0, 'the inventory still has it')
            assert(#XiTroveTest.troveRows(accid) == 0, 'it went into the trove')
            local rows = bagRows(accid, mate)
            assert(#rows == 1 and rows[1].itemid == item.ECHO_DROPS and rows[1].quantity == 5 and rows[1].owner_charid == p:getID(), 'the bag row')
            assert(rows[1].id == r.row, 'the answer names the bag row')
            local log = lastLog(accid)
            assert(log.op == 'bput' and log.quantity == 5 and log.gen ~= 0 and string.find(log.params, 'bag=' .. mate, 1, true), 'log: ' .. tostring(log.op) .. ' ' .. tostring(log.params))
            assert(rev(accid) == rev0 + 1, 'revision')
            assert(XiTroveTest.charVarDb(p:getID(), '[WH]gen') ~= gen0, 'the generation token did not move')

            -- the reading
            local info = XiTroveBagInfo(p, mate)
            assert(info.ok and info.used == 1 and info.capacity == 150, 'bag info: ' .. tostring(info.used) .. '/' .. tostring(info.capacity))
            local page = XiTroveBagPage(p, mate, 0, 20)
            assert(page.ok and page.count == 1 and page.rows[1].itemId == item.ECHO_DROPS and page.rows[1].qty == 5, 'bag page')
            assert(XiTrovePage(p, 0, 20).count == 0, 'the trove page shows a bag row')
            local one = XiTroveBagItem(p, mate, r.row)
            assert(one.ok and one.qty == 5, 'bag item')
            assert(XiTroveItem(p, r.row).code == 'gone', 'a bag row answered as a trove row')

            -- a part comes back (a plain stackable), then the rest
            local t = XiTroveBagTake(p, mate, scopeOf(p), newReqId(), r.row, item.ECHO_DROPS, 2)
            assert(t.ok and t.op == 'btake' and t.left == 3, 'take a part: ' .. tostring(t.code))
            assert(p:getItemCount(item.ECHO_DROPS) == 2 and quantities(bagRows(accid, mate), item.ECHO_DROPS) == '3', 'after the part')
            local t2 = XiTroveBagTake(p, mate, scopeOf(p), newReqId(), r.row, item.ECHO_DROPS, 3)
            assert(t2.ok and #bagRows(accid, mate) == 0 and p:getItemCount(item.ECHO_DROPS) == 5, 'take the rest: ' .. tostring(t2.code))
            assert(lastLog(accid).op == 'btake', 'log of the take')
        end)

        it('the same request id again replays the answer and moves nothing twice', function()
            local p, accid = spawn()
            local mate     = mateOf(p)
            p:addItem(item.FIRE_CRYSTAL, 6)
            local id    = newReqId()
            local first = put(p, mate, item.FIRE_CRYSTAL, 6, id)
            assert(first.ok, 'give')
            local before = state(p, accid)
            local again  = XiTroveBagPut(p, mate, scopeOf(p), id, 1, item.FIRE_CRYSTAL, 6, string.rep('0', 16))
            assert(not again.ok or again.replay == true, 'a repeated id was carried out again')
            assert(state(p, accid) == before, 'a repeated id changed something')
        end)

        it('another character\'s mate, a mate that does not exist and a missing bag table are refused, nothing changes', function()
            local p, accid = spawn()
            local other    = spawn()
            local theirs   = mateOf(other)
            local mine     = mateOf(p)
            p:addItem(item.FIRE_CRYSTAL, 6)
            local before = state(p, accid)
            assert(put(p, theirs, item.FIRE_CRYSTAL).code == 'nomate', 'another character\'s mate')
            assert(put(p, 4000000000, item.FIRE_CRYSTAL).code == 'nomate', 'a mate that does not exist')
            assert(XiTroveBagInfo(p, theirs).code == 'nomate' and XiTroveBagPage(p, theirs, 0, 20).code == 'nomate', 'reading another character\'s bag')
            XiTroveTest.setBagsAvailable(false)
            assert(put(p, mine, item.FIRE_CRYSTAL).code == 'nobags', 'without the table')
            assert(XiTroveBagsAvailable() == false, 'available without the table')
            assert(state(p, accid) == before, 'a refusal changed something')
            -- the trove itself works without the bag table
            assert(put(p, nil, item.FIRE_CRYSTAL).ok, 'the trove without the bag table')
        end)

        it('a full bag refuses one more stack; the trove\'s own limit is not the bag\'s', function()
            local p, accid = spawn()
            local mate     = mateOf(p)
            for _ = 1, 150 do
                XiTroveTest.insertBagRow(accid, p:getID(), mate, item.BRONZE_SWORD, 1)
            end

            p:addItem(item.FIRE_CRYSTAL, 3)
            local before = state(p, accid)
            local r      = put(p, mate, item.FIRE_CRYSTAL)
            assert(not r.ok and r.code == 'full', 'a 151st stack: ' .. tostring(r.code))
            assert(state(p, accid) == before, 'the refusal changed something')
            assert(put(p, nil, item.FIRE_CRYSTAL).ok, 'the trove is not full')
        end)

        it('an Exclusive piece and a Rare piece go into a bag; ammunition only as a whole stack', function()
            local p, accid = spawn()
            local mate     = mateOf(p)
            p:addItem(item.SMART_GRENADE)
            p:addItem(item.AUGURY_SHELL)
            p:addItem(item.WOODEN_ARROW, 40)
            assert(put(p, mate, item.SMART_GRENADE).ok, 'Exclusive into a bag')
            assert(put(p, mate, item.AUGURY_SHELL).ok, 'Rare into a bag')
            local part = put(p, mate, item.WOODEN_ARROW, 10)
            assert(not part.ok and part.code == 'split', 'a part of a stack of arrows: ' .. tostring(part.code))
            assert(put(p, mate, item.WOODEN_ARROW).ok, 'a whole stack of arrows')
            assert(#bagRows(accid, mate) == 3, 'three stacks in the bag')
        end)

        it('a failure at any step of a give leaves inventory, bag, log and token as they were', function()
            for step = 1, 8 do
                local p, accid = spawn()
                local mate     = mateOf(p)
                p:addItem(item.FIRE_CRYSTAL, 6)
                local before = state(p, accid)
                XiTroveTest.setFault('throw', step)
                local r = put(p, mate, item.FIRE_CRYSTAL)
                XiTroveTest.clearFault()
                assert(not r.ok, 'step ' .. step .. ': the give went through a fault')
                assert(state(p, accid) == before, 'step ' .. step .. ': something changed: ' .. state(p, accid) .. ' / ' .. before)
                assert(p:getItemCount(item.FIRE_CRYSTAL) == 6, 'step ' .. step .. ': the inventory')
            end
        end)
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- Moves that touch no inventory
    ---------------------------------------------------------------------------------------------------------------
    describe('move', function()
        it('trove -> bag -> another bag -> trove: one stack, one place at a time; the token does not move', function()
            local p, accid = spawn()
            local a, b     = mateOf(p, 1), mateOf(p, 2)
            p:addItem(item.BRONZE_SWORD)
            local r = put(p, nil, item.BRONZE_SWORD)
            assert(r.ok, 'fixture: into the trove')
            local gen = XiTroveTest.charVarDb(p:getID(), '[WH]gen')

            local m1 = XiTroveBagMove(p, scopeOf(p), newReqId(), 0, a, r.row, item.BRONZE_SWORD, 1)
            assert(m1.ok and m1.op == 'bmove', 'trove -> bag: ' .. tostring(m1.code))
            assert(#XiTroveTest.troveRows(accid) == 0 and #bagRows(accid, a) == 1, 'after trove -> bag')
            local log = lastLog(accid)
            assert(log.op == 'bmove' and log.gen == 0 and log.itemid == item.BRONZE_SWORD, 'log of a move')

            local m2 = XiTroveBagMove(p, scopeOf(p), newReqId(), a, b, m1.row, item.BRONZE_SWORD, 1)
            assert(m2.ok and #bagRows(accid, a) == 0 and #bagRows(accid, b) == 1, 'bag -> bag: ' .. tostring(m2.code))
            local m3 = XiTroveBagMove(p, scopeOf(p), newReqId(), b, 0, m2.row, item.BRONZE_SWORD, 1)
            assert(m3.ok and #bagRows(accid) == 0 and #XiTroveTest.troveRows(accid) == 1, 'bag -> trove: ' .. tostring(m3.code))
            assert(XiTroveTest.troveRows(accid)[1].from_charid == p:getID(), 'who stored it is kept')
            assert(XiTroveTest.charVarDb(p:getID(), '[WH]gen') == gen, 'a move changed the generation token')
            assert(#XiTroveTest.fenceRows(accid) >= 1, 'the fence row is there')
        end)

        it('a part of a plain stack moves and both halves add up; a part of a stack of arrows does not', function()
            local p, accid = spawn()
            local mate     = mateOf(p)
            p:addItem(item.FIRE_CRYSTAL, 12)
            p:addItem(item.WOODEN_ARROW, 50)
            local c = put(p, nil, item.FIRE_CRYSTAL)
            local w = put(p, nil, item.WOODEN_ARROW)
            assert(c.ok and w.ok, 'fixture')
            local m = XiTroveBagMove(p, scopeOf(p), newReqId(), 0, mate, c.row, item.FIRE_CRYSTAL, 5)
            assert(m.ok and m.left == 7, 'a part: ' .. tostring(m.code))
            assert(quantities(XiTroveTest.troveRows(accid), item.FIRE_CRYSTAL) == '7' and quantities(bagRows(accid, mate), item.FIRE_CRYSTAL) == '5', 'the halves')
            local before = state(p, accid)
            local n      = XiTroveBagMove(p, scopeOf(p), newReqId(), 0, mate, w.row, item.WOODEN_ARROW, 10)
            assert(not n.ok and n.code == 'split', 'a part of arrows: ' .. tostring(n.code))
            assert(state(p, accid) == before, 'the refusal changed something')
        end)

        it('wrong row, wrong item, too many, the same place twice, a full bag: refused, nothing changes', function()
            local p, accid = spawn()
            local mate     = mateOf(p)
            p:addItem(item.FIRE_CRYSTAL, 4)
            local c = put(p, nil, item.FIRE_CRYSTAL)
            local before = state(p, accid)
            local s      = scopeOf(p)
            assert(XiTroveBagMove(p, s, newReqId(), 0, mate, c.row + 999, item.FIRE_CRYSTAL, 1).code == 'gone', 'a row that is not there')
            assert(XiTroveBagMove(p, s, newReqId(), mate, 0, c.row, item.FIRE_CRYSTAL, 1).code == 'gone', 'the row is not in that bag')
            assert(XiTroveBagMove(p, s, newReqId(), 0, mate, c.row, item.ECHO_DROPS, 1).code == 'stale', 'another item')
            assert(XiTroveBagMove(p, s, newReqId(), 0, mate, c.row, item.FIRE_CRYSTAL, 5).code == 'qty', 'more than there is')
            assert(XiTroveBagMove(p, s, newReqId(), 0, 0, c.row, item.FIRE_CRYSTAL, 1).code == 'badreq', 'from the trove to the trove')
            assert(XiTroveBagMove(p, 'ffffffffffffffff', newReqId(), 0, mate, c.row, item.FIRE_CRYSTAL, 1).code == 'epoch', 'another scope')
            for _ = 1, 150 do
                XiTroveTest.insertBagRow(accid, p:getID(), mate, item.BRONZE_SWORD, 1)
            end

            before = state(p, accid)
            assert(XiTroveBagMove(p, s, newReqId(), 0, mate, c.row, item.FIRE_CRYSTAL, 4).code == 'full', 'into a full bag')
            assert(state(p, accid) == before, 'a refusal changed something')
        end)

        it('a failure at any step of a move leaves everything as it was; a repeated id replays', function()
            for step = 1, 8 do
                local p, accid = spawn()
                local mate     = mateOf(p)
                p:addItem(item.FIRE_CRYSTAL, 6)
                local c      = put(p, nil, item.FIRE_CRYSTAL)
                local before = state(p, accid)
                XiTroveTest.setFault('throw', step)
                local r = XiTroveBagMove(p, scopeOf(p), newReqId(), 0, mate, c.row, item.FIRE_CRYSTAL, 6)
                XiTroveTest.clearFault()
                assert(not r.ok, 'step ' .. step .. ': the move went through a fault')
                assert(state(p, accid) == before, 'step ' .. step .. ': something changed')
            end

            local p, accid = spawn()
            local mate     = mateOf(p)
            p:addItem(item.FIRE_CRYSTAL, 6)
            local c  = put(p, nil, item.FIRE_CRYSTAL)
            local id = newReqId()
            assert(XiTroveBagMove(p, scopeOf(p), id, 0, mate, c.row, item.FIRE_CRYSTAL, 6).ok, 'the move')
            local before = state(p, accid)
            local again  = XiTroveBagMove(p, scopeOf(p), id, 0, mate, c.row, item.FIRE_CRYSTAL, 6)
            assert(again.ok and again.replay == true, 'the replay: ' .. tostring(again.code))
            assert(state(p, accid) == before, 'the replay changed something')
        end)
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- What the server itself does: a mate uses one, a trade or a counter becomes items
    ---------------------------------------------------------------------------------------------------------------
    describe('use and add', function()
        it('use takes one at a time, the oldest stack first, down to nothing; then it is refused', function()
            local p, accid = spawn()
            local mate     = mateOf(p)
            XiTroveTest.insertBagRow(accid, p:getID(), mate, item.ECHO_DROPS, 2)
            XiTroveTest.insertBagRow(accid, p:getID(), mate, item.ECHO_DROPS, 1)
            XiTroveTest.insertBagRow(accid, p:getID(), mate, item.ORANGE_JUICE, 3)
            local gen = XiTroveTest.charVarDb(p:getID(), '[WH]gen')
            local stock = XiTroveBagStock(p, mate)
            assert(stock.ok and #stock.items == 2 and stock.items[1].item == item.ECHO_DROPS and stock.items[1].qty == 3 and stock.items[2].qty == 3, 'stock')

            local u1 = XiTroveBagUse(p, mate, item.ECHO_DROPS)
            assert(u1.ok and u1.left == 2 and quantities(bagRows(accid, mate), item.ECHO_DROPS) == '1,1', 'first use: ' .. tostring(u1.code))
            assert(XiTroveBagStock(p, mate).items[1].qty == 2, 'the stock follows a use at once')
            local log = lastLog(accid)
            assert(log.op == 'use' and log.quantity == 1 and log.gen == 0 and log.itemid == item.ECHO_DROPS, 'log of a use')
            local u2 = XiTroveBagUse(p, mate, item.ECHO_DROPS)
            assert(u2.ok and u2.left == 1 and quantities(bagRows(accid, mate), item.ECHO_DROPS) == '1', 'second use: the first stack is gone')
            local u3 = XiTroveBagUse(p, mate, item.ECHO_DROPS)
            assert(u3.ok and u3.left == 0 and quantities(bagRows(accid, mate), item.ECHO_DROPS) == '', 'third use')
            local before = state(p, accid)
            local u4     = XiTroveBagUse(p, mate, item.ECHO_DROPS)
            assert(not u4.ok and u4.code == 'gone', 'a fourth use: ' .. tostring(u4.code))
            assert(state(p, accid) == before, 'a refused use changed something')
            assert(quantities(bagRows(accid, mate), item.ORANGE_JUICE) == '3', 'another item was touched')
            assert(XiTroveTest.charVarDb(p:getID(), '[WH]gen') == gen, 'a use changed the generation token')
        end)

        it('a failure at any step of a use leaves the bag as it was', function()
            for _, step in ipairs({ 1, 2, 3, 6, 7, 8 }) do
                local p, accid = spawn()
                local mate     = mateOf(p)
                XiTroveTest.insertBagRow(accid, p:getID(), mate, item.ECHO_DROPS, 2)
                local before = state(p, accid)
                XiTroveTest.setFault('throw', step)
                local r = XiTroveBagUse(p, mate, item.ECHO_DROPS)
                XiTroveTest.clearFault()
                assert(not r.ok, 'step ' .. step .. ': the use went through a fault')
                assert(state(p, accid) == before, 'step ' .. step .. ': something changed')
            end
        end)

        it('a locked trove refuses a use; so does another character\'s mate', function()
            local p, accid = spawn()
            local other    = spawn()
            local mate     = mateOf(p)
            XiTroveTest.insertBagRow(accid, p:getID(), mate, item.ECHO_DROPS, 2)
            p:addItem(item.FIRE_CRYSTAL, 1)
            assert(put(p, nil, item.FIRE_CRYSTAL).ok, 'fixture: one transfer, so the character has a fence row')
            assert(XiTroveBagUse(other, mate, item.ECHO_DROPS).code == 'nomate', 'another character uses the mate\'s bag')
            XiTroveTest.setFenceGen(accid, p:getID(), 12345) -- a restored character: the fence no longer matches
            local r = XiTroveBagUse(p, mate, item.ECHO_DROPS)
            assert(not r.ok, 'a use behind a broken fence: ' .. tostring(r.code))
            assert(quantities(bagRows(accid, mate), item.ECHO_DROPS) == '2', 'the bag changed')
        end)

        it('add makes plain stacks: full ones and a rest; refused when the bag has no room', function()
            local p, accid = spawn()
            local mate     = mateOf(p)
            local r        = XiTroveBagAdd(p, mate, item.ECHO_DROPS, 30, 'trade')
            assert(r.ok and r.rows == 3, 'add: ' .. tostring(r.code))
            assert(quantities(bagRows(accid, mate), item.ECHO_DROPS) == '12,12,6', 'the stacks: ' .. quantities(bagRows(accid, mate), item.ECHO_DROPS))
            local log = lastLog(accid)
            assert(log.op == 'badd' and log.quantity == 30 and string.find(log.params, 'why=trade', 1, true), 'log of an add')
            for _ = 1, 146 do
                XiTroveTest.insertBagRow(accid, p:getID(), mate, item.BRONZE_SWORD, 1)
            end

            local before = state(p, accid)
            local full   = XiTroveBagAdd(p, mate, item.ECHO_DROPS, 13, 'trade') -- two more stacks, room for one
            assert(not full.ok and full.code == 'full', 'more than fits: ' .. tostring(full.code))
            assert(state(p, accid) == before, 'the refusal changed something')
            assert(XiTroveBagAdd(p, mate, item.HOURGLASS, 1, 'trade').code == 'script', 'an item that is never stored')
        end)

        it('a counter becomes items exactly once: the character variable goes in the same step, and only when it matches', function()
            local p, accid = spawn()
            local mate     = mateOf(p)
            local var      = string.format('[SqM]%d:%d', mate, item.ECHO_DROPS)
            p:setCharVar(var, 7)
            assert(XiTroveTest.charVarDb(p:getID(), var) == 7, 'fixture: the counter is in the database')

            local before = state(p, accid)
            local wrong  = XiTroveBagAdd(p, mate, item.ECHO_DROPS, 9, 'migrate', var)
            assert(not wrong.ok and wrong.code == 'sync', 'another count than the counter holds: ' .. tostring(wrong.code))
            assert(state(p, accid) == before and p:getCharVar(var) == 7, 'the refusal changed something')

            local r = XiTroveBagAdd(p, mate, item.ECHO_DROPS, 7, 'migrate', var)
            assert(r.ok, 'the counter into the bag: ' .. tostring(r.code))
            assert(quantities(bagRows(accid, mate), item.ECHO_DROPS) == '7', 'the items')
            assert(p:getCharVar(var) == 0 and (XiTroveTest.charVarDb(p:getID(), var) or 0) == 0, 'the counter is not empty')

            local again = XiTroveBagAdd(p, mate, item.ECHO_DROPS, 7, 'migrate', var)
            assert(not again.ok and again.code == 'sync', 'the same counter a second time: ' .. tostring(again.code))
            assert(quantities(bagRows(accid, mate), item.ECHO_DROPS) == '7', 'the counter was turned into items twice')
        end)

        it('a failure at any step of a counter becoming items leaves the counter and the bag as they were', function()
            for _, step in ipairs({ 1, 2, 3, 4, 6, 7, 8 }) do
                local p, accid = spawn()
                local mate     = mateOf(p)
                local var      = string.format('[SqJ]%d:%d', mate, item.ORANGE_JUICE)
                p:setCharVar(var, 5)
                local before = state(p, accid)
                XiTroveTest.setFault('throw', step)
                local r = XiTroveBagAdd(p, mate, item.ORANGE_JUICE, 5, 'migrate', var)
                XiTroveTest.clearFault()
                assert(not r.ok, 'step ' .. step .. ': it went through a fault')
                assert(state(p, accid) == before, 'step ' .. step .. ': the bag or the log changed')
                assert(XiTroveTest.charVarDb(p:getID(), var) == 5 and p:getCharVar(var) == 5, 'step ' .. step .. ': the counter changed')
            end
        end)
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- The trove is what it was
    ---------------------------------------------------------------------------------------------------------------
    describe('the trove beside the bags', function()
        it('bag rows are not counted, listed or merged as trove rows', function()
            local p, accid = spawn()
            local mate     = mateOf(p)
            XiTroveTest.insertBagRow(accid, p:getID(), mate, item.FIRE_CRYSTAL, 2)
            XiTroveTest.insertBagRow(accid, p:getID(), mate, item.FIRE_CRYSTAL, 3)
            XiTroveTest.insertTroveRow(accid, item.FIRE_CRYSTAL, 4, '', 0)
            XiTroveTest.insertTroveRow(accid, item.FIRE_CRYSTAL, 5, '', 0)
            assert(XiTroveInfo(p).used == 2, 'the trove counts bag rows: ' .. tostring(XiTroveInfo(p).used))
            assert(XiTrovePage(p, 0, 20).count == 2, 'the trove lists bag rows')
            local m = XiTroveMerge(p, scopeOf(p), newReqId())
            assert(m.ok and m.freed == 1, 'the merge: ' .. tostring(m.code))
            assert(quantities(XiTroveTest.troveRows(accid), item.FIRE_CRYSTAL) == '9', 'the trove after the merge')
            assert(quantities(bagRows(accid, mate), item.FIRE_CRYSTAL) == '2,3', 'the merge touched a bag')
        end)
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- A mate that was removed outside the game: its stacks are never left without an owner
    ---------------------------------------------------------------------------------------------------------------
    describe('stacks of a removed mate', function()
        it('go to the account\'s trove in one step, with what they are; the bags of mates that exist are not touched', function()
            local p, accid = spawn()
            local gone, stays = mateOf(p, 1), mateOf(p, 2)
            XiTroveTest.insertBagRow(accid, p:getID(), gone, item.ECHO_DROPS, 5)
            XiTroveTest.insertBagRow(accid, p:getID(), gone, item.BRONZE_SWORD, 1)
            XiTroveTest.insertBagRow(accid, p:getID(), stays, item.ORANGE_JUICE, 3)
            local none = XiTroveBagRescue(p)
            assert(none.ok and none.stacks == 0, 'nothing to move while every mate exists: ' .. tostring(none.code))
            local logBefore = #XiTroveTest.logRows(accid)
            assert(#XiTroveTest.logRows(accid) == logBefore, 'a rescue of nothing wrote a log row')

            XiTroveTest.deleteMate(gone) -- (as the launcher's Squads page or a restored squad would)
            local r = XiTroveBagRescue(p)
            assert(r.ok and r.stacks == 2, 'the rescue: ' .. tostring(r.code) .. ' ' .. tostring(r.stacks))
            assert(quantities(XiTroveTest.troveRows(accid), item.ECHO_DROPS) == '5' and quantities(XiTroveTest.troveRows(accid), item.BRONZE_SWORD) == '1', 'the trove after')
            assert(#bagRows(accid, gone) == 0 and quantities(bagRows(accid, stays), item.ORANGE_JUICE) == '3', 'the bags after')
            local log = lastLog(accid)
            assert(log.op == 'brescue' and log.quantity == 2 and log.gen == 0, 'log of the rescue')
            local again = XiTroveBagRescue(p)
            assert(again.ok and again.stacks == 0 and #XiTroveTest.troveRows(accid) == 2, 'a second rescue moved something')
        end)

        it('a failure at any step leaves the stacks where they were', function()
            for _, step in ipairs({ 1, 2, 3, 4, 6, 7, 8 }) do
                local p, accid = spawn()
                local gone     = mateOf(p, 1)
                XiTroveTest.insertBagRow(accid, p:getID(), gone, item.ECHO_DROPS, 5)
                XiTroveTest.deleteMate(gone)
                local before = state(p, accid)
                XiTroveTest.setFault('throw', step)
                local r = XiTroveBagRescue(p)
                XiTroveTest.clearFault()
                assert(not r.ok, 'step ' .. step .. ': it went through a fault')
                assert(state(p, accid) == before, 'step ' .. step .. ': something changed')
            end
        end)
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- The chat adapter (modules/custom/lua/xitrove.lua): a bag is named by the mate's slot in the squad
    ---------------------------------------------------------------------------------------------------------------
    describe('the !trove requests for bags', function()
        local X = require('modules/custom/lua/xitrove')

        -- (2026-12-03 evening) bags are level 3 of the launcher's choice for the whole world: these requests are answered
        -- only there (main.XITROVE_SQUAD_BAGS with XITROVE_ENABLED); below it, err|nobags (D15)
        local savedLevel = {}
        local function setLevel(level)
            xi.settings.main.XITROVE_ENABLED    = level >= 2
            xi.settings.main.XITROVE_SQUAD_BAGS = level >= 3
        end

        before_each(function()
            savedLevel.enabled, savedLevel.bags = xi.settings.main.XITROVE_ENABLED, xi.settings.main.XITROVE_SQUAD_BAGS
            setLevel(3)
        end)

        after_each(function()
            xi.settings.main.XITROVE_ENABLED, xi.settings.main.XITROVE_SQUAD_BAGS = savedLevel.enabled, savedLevel.bags
        end)

        local function ask(p, line)
            local raw = {}
            X.handle(p, line, function(l) raw[#raw + 1] = l end)
            local rows = {}
            for i = 1, #raw - 1 do
                local f, start = {}, 1
                for field in string.gmatch(raw[i] .. '|', '(.-)|') do
                    f[#f + 1] = field
                end

                rows[#rows + 1] = { kind = f[4], f[5], f[6], f[7], f[8], f[9], f[10], f[11], f[12], f[13] }
            end

            return rows, raw
        end

        it('bags lists the mates; brows, bput, btake and bmove work by slot; a slot without a mate is refused', function()
            assert(type(GetSquad) == 'function', 'this test build has no squad module (GetSquad): the adapter cannot name a bag')

            local p, accid = spawn()
            local mate     = mateOf(p, 3)
            local scope    = scopeOf(p)
            p:addItem(item.ECHO_DROPS, 5)

            local rows = ask(p, '2 tagaa bags')
            assert(#rows == 2 and rows[1].kind == 'bag' and rows[1][1] == '3' and rows[1][3] == '0' and rows[1][4] == '150', 'bags: ' .. tostring(rows[1] and rows[1].kind))
            assert(rows[2].kind == 'bags' and rows[2][1] == '1' and rows[2][2] == '1', 'the closing line (level 3: bag mode)')
            rows = ask(p, '2 tagab info')
            assert(rows[1].kind == 'info' and rows[1][9] == '1', 'info says this world has bags: ' .. tostring(rows[1][9]))

            local view = XiTroveInvSlot(p, slotOf(p, item.ECHO_DROPS))
            local id   = newReqId()
            rows = ask(p, string.format('2 tagac bput %s %s 3 %d %d 5 %s', scope, id, view.slot, item.ECHO_DROPS, view.fp))
            assert(rows[1].kind == 'ok' and rows[1][1] == 'bput' and rows[1][2] == id, 'bput: ' .. tostring(rows[1].kind) .. ' ' .. tostring(rows[1][1]))
            assert(#bagRows(accid, mate) == 1 and #XiTroveTest.troveRows(accid) == 0, 'the stack is in the bag of the mate in slot 3')
            local row = bagRows(accid, mate)[1].id

            rows = ask(p, string.format('2 tagad brows %s 3 0 200', scope))
            assert(#rows == 2 and rows[1].kind == 'rs' and rows[2].kind == 'rp' and rows[2][1] == '1', 'brows: ' .. tostring(rows[1].kind))
            rows = ask(p, '2 tagae bitem 3 ' .. row)
            assert(rows[1].kind == 'item' and rows[1][2] == tostring(item.ECHO_DROPS) and rows[1][3] == '5', 'bitem')
            rows = ask(p, '2 tagaf binfo 3')
            assert(rows[1].kind == 'binfo' and rows[1][1] == '3' and rows[1][3] == '1' and rows[1][4] == '150' and rows[1][6] == '1', 'binfo')

            rows = ask(p, string.format('2 tagag bmove %s %s 3 0 %d %d 2', scope, newReqId(), row, item.ECHO_DROPS))
            assert(rows[1].kind == 'ok' and rows[1][1] == 'bmove', 'bmove: ' .. tostring(rows[1][1]))
            assert(quantities(bagRows(accid, mate), item.ECHO_DROPS) == '3' and quantities(XiTroveTest.troveRows(accid), item.ECHO_DROPS) == '2', 'after the move')
            rows = ask(p, string.format('2 tagah btake %s %s 3 %d %d 3', scope, newReqId(), row, item.ECHO_DROPS))
            assert(rows[1].kind == 'ok' and rows[1][1] == 'btake' and p:getItemCount(item.ECHO_DROPS) == 3, 'btake')

            -- refusals: no mate in the slot, slot 0 where a bag is meant, the same place twice, another world's scope
            local before = state(p, accid)
            assert(ask(p, '2 tagai binfo 5')[1][1] == 'nomate', 'a slot without a mate')
            assert(ask(p, string.format('2 tagaj brows %s 5 0 200', scope))[1][1] == 'nomate', 'rows of a slot without a mate')
            assert(ask(p, string.format('2 tagak brows %s 0 0 200', scope))[1][1] == 'badreq', 'slot 0 is not a bag')
            assert(ask(p, string.format('2 tagal bmove %s %s 0 0 %d %d 1', scope, newReqId(), row, item.ECHO_DROPS))[1][1] == 'badreq', 'the same place twice')
            assert(ask(p, string.format('2 tagam brows %s 3 0 200', 'ffffffffffffffff'))[1][1] == 'epoch', 'another scope')
            assert(ask(p, '2 tagan binfo 20')[1][1] == 'badreq' and ask(p, '2 tagao bags extra')[1][1] == 'badreq', 'malformed')
            -- (2026-12-11, 18 squad slots) 1-18 mates' slots; 101-118 the squad bag of the mate in slot n - 100 (beside an
            -- enlisted mate's own bags); 19-100 and 119+ are no bag
            assert(ask(p, '2 tagap binfo 12')[1][1] == 'nomate' and ask(p, '2 tagaq binfo 112')[1][1] == 'nomate', 'slots 12 and 112: no mate')
            assert(ask(p, '2 tagas binfo 19')[1][1] == 'badreq' and ask(p, '2 tagat binfo 100')[1][1] == 'badreq'
                and ask(p, '2 tagau binfo 119')[1][1] == 'badreq', 'slots 19, 100 and 119')
            local ov = ask(p, '2 tagar binfo 103')[1]
            assert(ov.kind == 'binfo' and ov[1] == '103' and ov[3] == '0' and ov[4] == '150', 'slot 103: the squad bag of the mate in slot 3')
            assert(state(p, accid) == before, 'a refusal changed something')
        end)

        it('levels 1-2: info says no bags, every bag request is refused with nobags, the bags are left as they are', function()
            assert(type(GetSquad) == 'function', 'this test build has no squad module (GetSquad): the adapter cannot name a bag')

            local p, accid = spawn()
            local mate     = mateOf(p, 3)
            local scope    = scopeOf(p)
            XiTroveTest.insertBagRow(accid, p:getID(), mate, item.ECHO_DROPS, 5)
            p:addItem(item.ECHO_DROPS, 2)
            setLevel(2)
            local before = state(p, accid)

            local rows = ask(p, '2 tagca info')
            assert(rows[1].kind == 'info' and rows[1][9] == '0', 'info at level 2: ' .. tostring(rows[1][9]))
            local view = XiTroveInvSlot(p, slotOf(p, item.ECHO_DROPS))
            local row  = bagRows(accid, mate)[1].id
            for _, line in ipairs({
                '2 tagcb bags',
                '2 tagcc binfo 3',
                string.format('2 tagcd brows %s 3 0 200', scope),
                '2 tagce bitem 3 ' .. row,
                string.format('2 tagcf bput %s %s 3 %d %d 2 %s', scope, newReqId(), view.slot, item.ECHO_DROPS, view.fp),
                string.format('2 tagcg btake %s %s 3 %d %d 1', scope, newReqId(), row, item.ECHO_DROPS),
                string.format('2 tagch bmove %s %s 3 0 %d %d 1', scope, newReqId(), row, item.ECHO_DROPS),
            }) do
                local answer = ask(p, line)
                assert(answer[1].kind == 'err' and answer[1][1] == 'nobags', line .. ': ' .. tostring(answer[1].kind) .. ' ' .. tostring(answer[1][1]))
            end

            assert(state(p, accid) == before, 'a refused bag request changed something')
            assert(quantities(bagRows(accid, mate), item.ECHO_DROPS) == '5', 'the bag was touched')
        end)

        -- (2026-12-03, step 2, D20) at level 3 a mate wears pieces out of its bag: they cannot be taken out while worn
        it('level 3: a piece the mate wears is not taken out of its bag (worn); once taken off it is', function()
            assert(type(GetSquad) == 'function', 'this test build has no squad module (GetSquad): the adapter cannot name a bag')
            local G = require('modules/custom/lua/squad_bag_gear')

            local p, accid = spawn()
            local mate     = mateOf(p, 3)
            local scope    = scopeOf(p)
            local job      = nil
            for _, m in ipairs(GetSquad(p:getID())) do
                if m.id == mate then
                    job = m.mjob
                end
            end

            assert(job and job > 0, 'fixture: the mate\'s job')
            XiTroveTest.insertBagRow(accid, p:getID(), mate, item.BRONZE_SWORD, 1)
            G.set(p, mate, job, 0, item.BRONZE_SWORD) -- (wears it as Main)
            local row    = bagRows(accid, mate)[1].id
            local before = state(p, accid)

            local rows = ask(p, string.format('2 tagda btake %s %s 3 %d %d 1', scope, newReqId(), row, item.BRONZE_SWORD))
            assert(rows[1].kind == 'err' and rows[1][1] == 'worn', 'btake of a worn piece: ' .. tostring(rows[1].kind) .. ' ' .. tostring(rows[1][1]))
            rows = ask(p, string.format('2 tagdb bmove %s %s 3 0 %d %d 1', scope, newReqId(), row, item.BRONZE_SWORD))
            assert(rows[1].kind == 'err' and rows[1][1] == 'worn', 'bmove of a worn piece: ' .. tostring(rows[1][1]))
            assert(state(p, accid) == before, 'a refused request changed something')

            -- level 2: bags are not answered at all (nobags), the outfit of level 3 does not matter there
            setLevel(2)
            assert(ask(p, string.format('2 tagdc btake %s %s 3 %d %d 1', scope, newReqId(), row, item.BRONZE_SWORD))[1][1] == 'nobags', 'level 2')
            setLevel(3)

            G.set(p, mate, job, 0, 0) -- (taken off)
            rows = ask(p, string.format('2 tagdd btake %s %s 3 %d %d 1', scope, newReqId(), row, item.BRONZE_SWORD))
            assert(rows[1].kind == 'ok' and rows[1][1] == 'btake' and p:getItemCount(item.BRONZE_SWORD) == 1, 'btake once taken off: ' .. tostring(rows[1][1]))
        end)

        -- (2026-12-09, B2, the owner's play test) the outfit is squad_equip, the one the Gear view shows and !squad
        -- unequip changes. The char vars SQUAD_BEQ_* of before (where only the starter gear ever landed) are not read:
        -- a starter piece left there does not keep it "worn" after it was taken off.
        it('level 3: the old SQUAD_BEQ_ vars do not count; what is worn is the outfit the Gear view shows', function()
            assert(type(GetSquad) == 'function', 'this test build has no squad module (GetSquad): the adapter cannot name a bag')
            local G = require('modules/custom/lua/squad_bag_gear')

            local p, accid = spawn()
            local mate     = mateOf(p, 3)
            local scope    = scopeOf(p)
            local job      = nil
            for _, m in ipairs(GetSquad(p:getID())) do
                if m.id == mate then
                    job = m.mjob
                end
            end

            assert(job and job > 0, 'fixture: the mate\'s job')
            XiTroveTest.insertBagRow(accid, p:getID(), mate, item.BRONZE_SWORD, 1)
            -- as the owner's world had it: the starter piece in the old vars, and not in the outfit (taken off)
            p:setCharVar('SQUAD_BEQJ_' .. mate, 2 ^ (job - 1))
            p:setCharVar(string.format('SQUAD_BEQ_%d_%d', mate, job * 100 + 0), item.BRONZE_SWORD)
            local row = bagRows(accid, mate)[1].id

            -- worn through the ordinary outfit (squad_equip): refused
            SetSquadEquip(mate, job, 0, item.BRONZE_SWORD)
            assert(G.wornCount(p, (function()
                for _, m in ipairs(GetSquad(p:getID())) do
                    if m.id == mate then
                        return m
                    end
                end
            end)(), item.BRONZE_SWORD, nil) == 1, 'the outfit in squad_equip is what is worn')
            local rows = ask(p, string.format('2 tagde btake %s %s 3 %d %d 1', scope, newReqId(), row, item.BRONZE_SWORD))
            assert(rows[1].kind == 'err' and rows[1][1] == 'worn', 'btake of a piece worn in squad_equip: ' .. tostring(rows[1][1]))

            -- taken off the ordinary way: free, whatever the old vars say
            SetSquadEquip(mate, job, 0, 0)
            rows = ask(p, string.format('2 tagdf btake %s %s 3 %d %d 1', scope, newReqId(), row, item.BRONZE_SWORD))
            assert(rows[1].kind == 'ok' and rows[1][1] == 'btake' and p:getItemCount(item.BRONZE_SWORD) == 1, 'btake with only the old vars: ' .. tostring(rows[1][1]))

            p:setCharVar(string.format('SQUAD_BEQ_%d_%d', mate, job * 100 + 0), 0)
            p:setCharVar('SQUAD_BEQJ_' .. mate, 0)
        end)

        it('listing the bags moves the stacks of a removed mate to the trove', function()
            assert(type(GetSquad) == 'function', 'this test build has no squad module (GetSquad): the adapter cannot name a bag')

            local p, accid = spawn()
            local gone     = mateOf(p, 1)
            XiTroveTest.insertBagRow(accid, p:getID(), gone, item.ECHO_DROPS, 5)
            XiTroveTest.deleteMate(gone)
            local rows = ask(p, '2 tagba bags')
            assert(rows[#rows].kind == 'bags' and rows[#rows][1] == '0', 'the list after: ' .. tostring(rows[#rows].kind))
            assert(#bagRows(accid) == 0 and quantities(XiTroveTest.troveRows(accid), item.ECHO_DROPS) == '5', 'the stack is in the trove')
        end)
    end)
end)
