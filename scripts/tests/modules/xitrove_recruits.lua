-----------------------------------
-- XITrove: a recruit's own bags (XiTroveRecruit*), against the real C++ module and the real (disposable) database.
-- Plan: recruit-bags-s1-plan-2026-12-11.md. At world level 3 an enlisted squad mate's things are its bot character's
-- own inventory and Mog Wardrobes 1-7 (char_inventory); its owner reaches them through the Bag window, only while the
-- character is offline. Before it logs in, what lies in the mate's squad bag goes into them (Fill); released, they go
-- back into the squad bag, then the trove (Empty).
-- A recruit here is a bot character made in the database (XiTroveTest.makeRecruit): never in the world, so "online"
-- is its accounts_sessions row (XiTroveTest.setRecruitOnline), as a logged-in bot player has.
-----------------------------------
local item =
{
    FIRE_CRYSTAL = 4096,  -- stacks to 12
    ECHO_DROPS   = 4151,  -- stacks to 12
    BRONZE_SWORD = 16535, -- does not stack: equipment goes to a Mog Wardrobe
    AUGURY_SHELL = 494,   -- Rare
}

local counter = 0
local function newReqId()
    counter = counter + 1
    return string.format('r%05d%04d', os.time() % 100000, counter)
end

describe('Module: xitrove recruits\' own bags', function()
    local players, recruits = {}, {}

    local function spawn()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        players[#players + 1] = p
        assert(XiTroveInfo(p).ok, 'fixture: the trove of a new character')
        return p, XiTroveTest.accid(p)
    end

    local function recruit(name)
        local id = XiTroveTest.makeRecruit(name or 'Recruita')
        assert(id and id > 0, 'fixture: a recruit character')
        recruits[#recruits + 1] = id
        return id
    end

    local function scopeOf(p)
        return XiTroveTest.scope(p:getID())
    end

    local function slotOf(p, itemId)
        local found = p:findItem(itemId)
        return found and found:getSlotID() or nil
    end

    local function put(p, bot, itemId, qty, id)
        local slot = slotOf(p, itemId)
        assert(slot, 'fixture: item ' .. itemId .. ' is not in the inventory')
        local view = XiTroveInvSlot(p, slot)
        assert(view.ok, 'fixture: the slot view')
        return XiTroveRecruitPut(p, bot, scopeOf(p), id or newReqId(), slot, itemId, qty or view.qty, view.fp)
    end

    -- its rows (the gil row left out): { 'loc:slot:item:qty', ... }
    local function rows(bot)
        local out = {}
        for _, row in ipairs(XiTroveTest.inventoryRows(bot)) do
            if row.slot ~= 0 then
                out[#out + 1] = string.format('%d:%d:%d:%d', row.location, row.slot, row.itemId, row.quantity)
            end
        end

        return table.concat(out, ' ')
    end

    local function bagRows(accid, mate)
        local out = {}
        for _, row in ipairs(XiTroveTest.bagRows(accid)) do
            if mate == nil or row.mate_id == mate then
                out[#out + 1] = string.format('%d:%d', row.itemid, row.quantity)
            end
        end

        return table.concat(out, ' ')
    end

    local function lastLog(accid)
        local all = XiTroveTest.logRows(accid)
        return all[#all], #all
    end

    before_each(function()
        XiTroveTest.reset()
        XiTroveTest.setEnabled(true)
        XiTroveTest.coopGuestTable(false)
        players, recruits = {}, {}
    end)

    after_each(function()
        XiTroveTest.clearFault()
        for _, id in ipairs(recruits) do
            XiTroveTest.cleanRecruit(id)
        end

        for _, p in ipairs(players) do
            XiTroveTest.cleanMates(p:getID())
            XiTroveTest.cleanAccount(XiTroveTest.accid(p))
        end

        XiTroveTest.setBagsAvailable(nil)
        XiTroveTest.reset()
    end)

    it('is available with the bags, and only for a bot character', function()
        local p   = spawn()
        local bot = recruit()
        assert(XiTroveRecruitsAvailable() == true, 'recruits\' bags are not available')
        local info = XiTroveRecruitInfo(p, bot)
        assert(info.ok and info.used == 0 and info.invSize == 30 and info.capacity == 30 + 7 * 80 and info.out == false and info.canTransfer,
            'info: ' .. tostring(info.code) .. ' ' .. tostring(info.capacity))
        assert(XiTroveRecruitInfo(p, p:getID()).code == 'norecruit', 'the player\'s own character')
        local other = spawn()
        -- (a test character's account is the highest id + 1: after a test that made bot players' accounts, 21000000 and up,
        -- it looks like a bot player's too, so the check is only made when it does not)
        local oc = XiTroveRecruitInfo(p, other:getID()).code
        assert(XiTroveTest.accid(other) >= 21000000 or oc == 'norecruit', 'a player\'s character is no recruit: ' .. tostring(oc))
        assert(XiTroveRecruitInfo(p, 0).code == 'badreq', 'no id')
        XiTroveTest.setBagsAvailable(false)
        assert(XiTroveRecruitsAvailable() == false and XiTroveRecruitInfo(p, bot).code == 'norecruit', 'without the bags')
    end)

    it('put: a stack into its inventory, a piece of equipment into its first Mog Wardrobe; written down', function()
        local p, accid = spawn()
        local bot      = recruit()
        p:addItem(item.FIRE_CRYSTAL, 6)
        p:addItem(item.BRONZE_SWORD, 1)
        local a = put(p, bot, item.FIRE_CRYSTAL, 4)
        assert(a.ok and a.op == 'rput', 'crystals: ' .. tostring(a.code))
        local b = put(p, bot, item.BRONZE_SWORD)
        assert(b.ok, 'sword: ' .. tostring(b.code))
        assert(rows(bot) == '0:1:4096:4 8:1:16535:1', 'its rows: ' .. rows(bot))
        assert(p:getItemCount(item.FIRE_CRYSTAL) == 2 and p:getItemCount(item.BRONZE_SWORD) == 0, 'the player\'s side')
        local log = lastLog(accid)
        assert(log.op == 'rput' and log.itemid == item.BRONZE_SWORD and log.item_row == 8 * 256 + 1, 'the witness: ' .. tostring(log.op))
        local info = XiTroveRecruitInfo(p, bot)
        assert(info.used == 2 and info.invUsed == 1, 'info after: ' .. info.used)
        local page = XiTroveRecruitPage(p, bot, 0, 10)
        assert(page.ok and page.count == 2 and page.rows[1].id == 1 and page.rows[2].id == 8 * 256 + 1 and page.rows[2].itemId == item.BRONZE_SWORD,
            'the page')
    end)

    it('put again with the same request id: the first answer, nothing twice', function()
        local p   = spawn()
        local bot = recruit()
        p:addItem(item.FIRE_CRYSTAL, 6)
        local id = newReqId()
        assert(put(p, bot, item.FIRE_CRYSTAL, 6, id).ok, 'first')
        p:addItem(item.FIRE_CRYSTAL, 6)
        local again = put(p, bot, item.FIRE_CRYSTAL, 6, id)
        assert(again.ok and again.replay == true, 'replay: ' .. tostring(again.code))
        assert(rows(bot) == '0:1:4096:6' and p:getItemCount(item.FIRE_CRYSTAL) == 6, 'twice: ' .. rows(bot))
    end)

    it('nothing moves while it is in the world: err out', function()
        local p, accid = spawn()
        local bot      = recruit()
        p:addItem(item.ECHO_DROPS, 3)
        XiTroveTest.setRecruitOnline(bot, true)
        local info = XiTroveRecruitInfo(p, bot)
        assert(info.ok and info.out == true and info.canTransfer == false and info.block == 'out', 'info while out')
        local mate = XiTroveTest.makeMate(p:getID(), 1)
        local _, before = lastLog(accid)
        assert(put(p, bot, item.ECHO_DROPS, 3).code == 'out', 'put while out')
        local fc, ec = XiTroveRecruitFill(p, bot, mate).code, XiTroveRecruitEmpty(p, bot, mate).code
        assert(fc == 'out' and ec == 'out', 'fill / empty while out: ' .. tostring(fc) .. ' ' .. tostring(ec))
        local _, after = lastLog(accid)
        assert(after == before and rows(bot) == '' and p:getItemCount(item.ECHO_DROPS) == 3, 'something moved')
        XiTroveTest.setRecruitOnline(bot, false)
        assert(put(p, bot, item.ECHO_DROPS, 3).ok, 'offline again')
    end)

    it('take: part of a stack, then the rest; a worn piece comes off with it', function()
        local p   = spawn()
        local bot = recruit()
        XiTroveTest.putRecruitItem(bot, 0, 1, item.ECHO_DROPS, 5)
        XiTroveTest.putRecruitItem(bot, 8, 3, item.BRONZE_SWORD, 1)
        XiTroveTest.equipRecruit(bot, 0, 8, 3)
        local t1 = XiTroveRecruitTake(p, bot, scopeOf(p), newReqId(), 1, item.ECHO_DROPS, 2)
        assert(t1.ok and t1.op == 'rtake' and p:getItemCount(item.ECHO_DROPS) == 2 and rows(bot) == '0:1:4151:3 8:3:16535:1',
            'part: ' .. tostring(t1.code) .. ' ' .. rows(bot))
        assert(XiTroveRecruitTake(p, bot, scopeOf(p), newReqId(), 1, item.ECHO_DROPS, 9).code == 'qty', 'more than there is')
        assert(XiTroveRecruitTake(p, bot, scopeOf(p), newReqId(), 1, item.BRONZE_SWORD, 1).code == 'stale', 'another item')
        assert(XiTroveRecruitTake(p, bot, scopeOf(p), newReqId(), 9 * 256 + 1, item.ECHO_DROPS, 1).code == 'badreq', 'not one of its containers')
        local item = XiTroveRecruitPage(p, bot, 0, 10).rows
        assert(item[2].worn == true, 'the sword is shown worn')
        assert(XiTroveRecruitTake(p, bot, scopeOf(p), newReqId(), 8 * 256 + 3, 16535, 1).ok, 'the worn sword')
        assert(#XiTroveTest.recruitEquipRows(bot) == 0 and rows(bot) == '0:1:4151:3', 'it still wears it: ' .. #XiTroveTest.recruitEquipRows(bot))
    end)

    it('a Rare item it has already is refused', function()
        local p   = spawn()
        local bot = recruit()
        XiTroveTest.putRecruitItem(bot, 0, 4, item.AUGURY_SHELL, 1)
        p:addItem(item.AUGURY_SHELL, 1)
        assert(put(p, bot, item.AUGURY_SHELL).code == 'rare', 'a second Rare item')
        assert(p:getItemCount(item.AUGURY_SHELL) == 1, 'the player lost it')
    end)

    it('move: the trove and a squad bag to and from its bags', function()
        local p, accid = spawn()
        local bot      = recruit()
        local mate     = XiTroveTest.makeMate(p:getID(), 1)
        local row      = XiTroveTest.insertTroveRow(accid, item.FIRE_CRYSTAL, 7, '', p:getID())
        local m1       = XiTroveRecruitMove(p, bot, scopeOf(p), newReqId(), 'in', 0, row, item.FIRE_CRYSTAL, 7)
        assert(m1.ok and m1.op == 'rmove' and rows(bot) == '0:1:4096:7' and #XiTroveTest.troveRows(accid) == 0, 'trove -> recruit: ' .. tostring(m1.code))
        local m2 = XiTroveRecruitMove(p, bot, scopeOf(p), newReqId(), 'out', mate, 1, item.FIRE_CRYSTAL, 7)
        assert(m2.ok and rows(bot) == '' and bagRows(accid, mate) == '4096:7', 'recruit -> squad bag: ' .. tostring(m2.code))
        assert(XiTroveRecruitMove(p, bot, scopeOf(p), newReqId(), 'sideways', mate, 1, item.FIRE_CRYSTAL, 1).code == 'badreq', 'no such way')
        assert(XiTroveRecruitMove(p, bot, scopeOf(p), newReqId(), 'out', mate + 999, 1, item.FIRE_CRYSTAL, 1).code == 'nomate', 'not my mate')
    end)

    it('fill: its squad bag into its bags (inventory made 80); what cannot go stays; then empty: back', function()
        local p, accid = spawn()
        local bot      = recruit()
        local mate     = XiTroveTest.makeMate(p:getID(), 1)
        XiTroveTest.insertBagRow(accid, p:getID(), mate, item.FIRE_CRYSTAL, 12)
        XiTroveTest.insertBagRow(accid, p:getID(), mate, item.BRONZE_SWORD, 1)
        XiTroveTest.insertBagRow(accid, p:getID(), mate, item.AUGURY_SHELL, 1)
        XiTroveTest.putRecruitItem(bot, 0, 9, item.AUGURY_SHELL, 1) -- (it has one: the bag's stays)
        local f = XiTroveRecruitFill(p, bot, mate)
        assert(f.ok and f.moved == 2 and f.left == 1, 'fill: ' .. tostring(f.code) .. ' ' .. tostring(f.moved) .. '/' .. tostring(f.left))
        assert(XiTroveTest.recruitStorage(bot) == 80, 'its inventory is ' .. XiTroveTest.recruitStorage(bot))
        assert(bagRows(accid, mate) == '494:1', 'the squad bag: ' .. bagRows(accid, mate))
        assert(rows(bot) == '0:1:4096:12 0:9:494:1 8:1:16535:1', 'its rows: ' .. rows(bot))
        assert(lastLog(accid).op == 'rfill', 'the witness')
        local again = XiTroveRecruitFill(p, bot, mate)
        assert(again.ok and again.moved == 0, 'a second fill moved something')
        -- released: everything goes back, into the squad bag first, then the trove
        XiTroveTest.setCapacity(accid, 100)
        local e = XiTroveRecruitEmpty(p, bot, mate)
        assert(e.ok and e.bag == 3 and e.left == 0, 'empty: ' .. tostring(e.code) .. ' ' .. tostring(e.bag) .. ' ' .. tostring(e.trove))
        assert(rows(bot) == '' and lastLog(accid).op == 'rempty', 'its rows after: ' .. rows(bot))
        -- to the trove (a mate that is gone: 0)
        XiTroveTest.putRecruitItem(bot, 0, 2, item.ECHO_DROPS, 4)
        local t = XiTroveRecruitEmpty(p, bot, 0)
        assert(t.ok and t.trove == 1 and t.bag == 0 and #XiTroveTest.troveRows(accid) == 1, 'to the trove')
    end)

    it('the stock its Gear view reads: its own bags, first slot first', function()
        local p   = spawn()
        local bot = recruit()
        XiTroveTest.putRecruitItem(bot, 8, 2, item.BRONZE_SWORD, 1)
        XiTroveTest.putRecruitItem(bot, 0, 3, item.ECHO_DROPS, 4)
        XiTroveTest.putRecruitItem(bot, 0, 5, item.ECHO_DROPS, 2)
        local s = XiTroveRecruitStock(p, bot)
        assert(s.ok and #s.items == 2 and s.items[1].item == item.ECHO_DROPS and s.items[1].qty == 6 and s.items[2].item == item.BRONZE_SWORD,
            'stock: ' .. tostring(s.code))
    end)
end)
