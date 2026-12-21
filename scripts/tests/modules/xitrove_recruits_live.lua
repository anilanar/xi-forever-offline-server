-----------------------------------
-- XITrove: a CALLED recruit's own bags (2026-12-21), against the real C++ module and the real (disposable) database.
-- A called recruit is a bot player's character in the world. Its things live in memory, as the player's own do: a
-- transfer changes its rows and then its containers in memory. Here the "recruit" is a second test character in the
-- world whose account is made a bot player's (XiTroveTest.asRecruit), so zoneutils::GetChar finds it as for a bot.
-- (The offline recruit is xitrove_recruits.lua.)
-----------------------------------
local item =
{
    FIRE_CRYSTAL = 4096,  -- stacks to 12
    ECHO_DROPS   = 4151,  -- stacks to 12
    BRONZE_SWORD = 16535, -- does not stack: equipment goes to a Mog Wardrobe
}

local counter = 0
local function newReqId()
    counter = counter + 1
    return string.format('l%05d%04d', os.time() % 100000, counter)
end

describe('Module: xitrove a called recruit\'s own bags', function()
    local players, restore = {}, {}

    local function spawn()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        players[#players + 1] = p
        return p
    end

    local function owner()
        local p = spawn()
        assert(XiTroveInfo(p).ok, 'fixture: the trove of a new character')
        return p, XiTroveTest.accid(p)
    end

    -- a second character in the world, made a bot player's: a called recruit
    local function called()
        local b   = spawn()
        local had = XiTroveTest.asRecruit(b:getID())
        assert(had and had > 0, 'fixture: a called recruit')
        restore[#restore + 1] = { b:getID(), had }
        return b, b:getID()
    end

    local function scopeOf(p)
        return XiTroveTest.scope(p:getID())
    end

    local function put(p, bot, itemId, qty)
        local found = p:findItem(itemId)
        assert(found, 'fixture: item ' .. itemId .. ' is not in the inventory')
        local view = XiTroveInvSlot(p, found:getSlotID())
        assert(view.ok, 'fixture: the slot view')
        return XiTroveRecruitPut(p, bot, scopeOf(p), newReqId(), found:getSlotID(), itemId, qty or view.qty, view.fp)
    end

    -- its rows in the database, as 'loc:slot:item:qty' (gil and its own starting rows of other items left out)
    local function rowOf(bot, itemId)
        for _, row in ipairs(XiTroveTest.inventoryRows(bot)) do
            if row.itemId == itemId and row.slot ~= 0 then
                return row
            end
        end

        return nil
    end

    before_each(function()
        XiTroveTest.reset()
        XiTroveTest.setEnabled(true)
        XiTroveTest.coopGuestTable(false)
        players, restore = {}, {}
    end)

    after_each(function()
        XiTroveTest.clearFault()
        for _, r in ipairs(restore) do
            XiTroveTest.asRecruit(r[1], r[2])
        end

        for _, p in ipairs(players) do
            XiTroveTest.cleanMates(p:getID())
            XiTroveTest.cleanAccount(XiTroveTest.accid(p))
        end

        XiTroveTest.setBagsAvailable(nil)
        XiTroveTest.reset()
    end)

    it('is open while it is called: info says out, and transfers are allowed', function()
        local p = owner()
        local _, bot = called()
        local info = XiTroveRecruitInfo(p, bot)
        assert(info.ok and info.out == true and info.canTransfer == true and info.block == '',
            'info: ' .. tostring(info.code) .. ' block ' .. tostring(info.block))
    end)

    it('put: into its memory and its rows; a piece of equipment into a Mog Wardrobe', function()
        local p, accid = owner()
        local b, bot   = called()
        p:addItem(item.FIRE_CRYSTAL, 6)
        p:addItem(item.BRONZE_SWORD, 1)
        local a = put(p, bot, item.FIRE_CRYSTAL, 4)
        assert(a.ok and a.op == 'rput', 'crystals: ' .. tostring(a.code))
        assert(b:getItemCount(item.FIRE_CRYSTAL) == 4 and p:getItemCount(item.FIRE_CRYSTAL) == 2, 'crystals in memory: ' .. b:getItemCount(item.FIRE_CRYSTAL))
        local row = rowOf(bot, item.FIRE_CRYSTAL)
        assert(row and row.location == 0 and row.quantity == 4, 'crystals row')
        local inMemory = b:getStorageItem(0, row.slot, 255)
        assert(inMemory ~= nil and inMemory:getID() == item.FIRE_CRYSTAL and inMemory:getQuantity() == 4, 'memory and the row name the same slot')
        local s = put(p, bot, item.BRONZE_SWORD)
        assert(s.ok, 'sword: ' .. tostring(s.code))
        local srow = rowOf(bot, item.BRONZE_SWORD)
        assert(srow and srow.location == 8 and b:hasItem(item.BRONZE_SWORD, 8), 'the sword in Mog Wardrobe 1, row and memory')
        assert(XiTroveTest.logRows(accid)[#XiTroveTest.logRows(accid)].op == 'rput', 'the witness')
    end)

    it('take: part of a stack, then a piece it wears comes off and out', function()
        local p      = owner()
        local b, bot = called()
        p:addItem(item.ECHO_DROPS, 5)
        p:addItem(item.BRONZE_SWORD, 1)
        assert(put(p, bot, item.ECHO_DROPS, 5).ok and put(p, bot, item.BRONZE_SWORD).ok, 'fixture: its things')
        local drops = rowOf(bot, item.ECHO_DROPS)
        local t1    = XiTroveRecruitTake(p, bot, scopeOf(p), newReqId(), drops.location * 256 + drops.slot, item.ECHO_DROPS, 2)
        assert(t1.ok and t1.op == 'rtake', 'part: ' .. tostring(t1.code))
        assert(b:getItemCount(item.ECHO_DROPS) == 3 and p:getItemCount(item.ECHO_DROPS) == 2 and rowOf(bot, item.ECHO_DROPS).quantity == 3, 'part: counts')

        b:equipItem(item.BRONZE_SWORD, 8, xi.slot.MAIN)
        assert(b:getEquipID(xi.slot.MAIN) == item.BRONZE_SWORD, 'fixture: it wears the sword')
        local sword = rowOf(bot, item.BRONZE_SWORD)
        local t2    = XiTroveRecruitTake(p, bot, scopeOf(p), newReqId(), sword.location * 256 + sword.slot, item.BRONZE_SWORD, 1)
        assert(t2.ok, 'the worn sword: ' .. tostring(t2.code))
        assert(b:getEquipID(xi.slot.MAIN) == 0 and not b:hasItem(item.BRONZE_SWORD) and p:hasItem(item.BRONZE_SWORD), 'it still has the sword')
        assert(rowOf(bot, item.BRONZE_SWORD) == nil and #XiTroveTest.recruitEquipRows(bot) == 0, 'its rows still name the sword')
    end)

    it('move: from it to the trove and back', function()
        local p, accid = owner()
        local b, bot   = called()
        p:addItem(item.FIRE_CRYSTAL, 7)
        assert(put(p, bot, item.FIRE_CRYSTAL, 7).ok, 'fixture')
        local row = rowOf(bot, item.FIRE_CRYSTAL)
        local m1  = XiTroveRecruitMove(p, bot, scopeOf(p), newReqId(), 'out', 0, row.location * 256 + row.slot, item.FIRE_CRYSTAL, 7)
        assert(m1.ok and b:getItemCount(item.FIRE_CRYSTAL) == 0 and #XiTroveTest.troveRows(accid) == 1, 'recruit -> trove: ' .. tostring(m1.code))
        local trove = XiTroveTest.troveRows(accid)[1]
        local m2    = XiTroveRecruitMove(p, bot, scopeOf(p), newReqId(), 'in', 0, trove.id, item.FIRE_CRYSTAL, 7)
        assert(m2.ok and b:getItemCount(item.FIRE_CRYSTAL) == 7 and #XiTroveTest.troveRows(accid) == 0 and rowOf(bot, item.FIRE_CRYSTAL).quantity == 7,
            'trove -> recruit: ' .. tostring(m2.code))
    end)

    it('a stack it no longer holds as shown is refused, nothing moves', function()
        local p      = owner()
        local b, bot = called()
        p:addItem(item.ECHO_DROPS, 4)
        assert(put(p, bot, item.ECHO_DROPS, 4).ok, 'fixture')
        local row = rowOf(bot, item.ECHO_DROPS)
        b:delItem(item.ECHO_DROPS, 1) -- (it drank one: memory and its row change together, as the game does)
        local t = XiTroveRecruitTake(p, bot, scopeOf(p), newReqId(), row.location * 256 + row.slot, item.ECHO_DROPS, 4)
        assert(t.ok ~= true and (t.code == 'qty' or t.code == 'stale'), 'a stale take: ' .. tostring(t.code))
        assert(b:getItemCount(item.ECHO_DROPS) == 3 and p:getItemCount(item.ECHO_DROPS) == 0, 'something moved')
    end)
end)
