-- Bluffnix after the Duel Recollection became his first tablet (2026-12-12). Run: MOD=<crystalboy_quests.lua> luajit test_duel_quests.lua
local fails, n = 0, 0
local function ok(c, m) n = n + 1; if not c then fails = fails + 1; print('FAIL ' .. m) end end
local overrides, entries, commands = {}, {}, {}
package.preload['modules/module_utils'] = function()
  Module = {}; function Module:new() return { addOverride = function(_, k, f) overrides[k] = f end } end
end
package.preload['scripts/globals/npc_util'] = function() end
xi = { quest = { id = { jeuno = setmetatable({}, { __index = function(_, k) return k end }) } },
       item = setmetatable({}, { __index = function(_, k) return k end }),
       questStatus = { QUEST_AVAILABLE = 0, QUEST_ACCEPTED = 1, QUEST_COMPLETED = 2 },
       questLog = { JEUNO = 3 }, fameArea = { SANDORIA = 0, BASTOK = 1, WINDURST = 2, JEUNO = 3 }, zone = { LOWER_JEUNO = 245 },
       msg = { channel = { SAY = 0, NS_SAY = 9, SYSTEM_3 = 7 } },
       inv = { INVENTORY = 0, MOG_SAFE = 1, MOG_SATCHEL = 5, MOG_SACK = 6, MOG_CASE = 7, WARDROBE = 8 },
       objType = { PC = 1, TRUST = 2 }, effect = { SIGNET = 253 },
       data = { fame = { rankPoints = { 0, 50, 125, 225, 325, 425, 613, 851, 1053 } } },
       module = { modifyInteractionEntry = function(f, fn) local q = { name = f:match('[^/]+$') }; q.qid = q.name:upper(); fn(q); entries[q.name] = q end,
                  registerCommand = function(name, c) commands[name] = c end } }
zones = { [245] = { text = { GIL_OBTAINED = 77 } } }
local tradeOK, given, confirmed = true, {}, 0
npcUtil = { tradeHasExactly = function(t, want) return tradeOK and (type(want) == 'table') end,
            giveItem = function(p, id)
              if p.full then return false end
              if type(id) == 'number' and p.bag[id] then return false end   -- Rare: never a second one
              given[#given + 1] = id; if type(id) == 'number' then p.bag[id] = true end; return true end,
            giveKeyItem = function(p, ki) p.kis[ki] = true end }
dofile(os.getenv('MOD'))
super = function() end
overrides['xi.server.onServerStart']()
local function P(name, fame)
  local p = { name = name or 'T', fame = fame or 1, qs = {}, said = {}, vars = {}, kis = {}, gil = 0, bag = {} }
  function p:getFameLevel() return self.fame end
  function p:getQuestStatus(log, id) return self.qs[id] or 0 end
  function p:hasCompletedQuest(log, id) return self.qs[id] == 2 end
  function p:confirmTrade() confirmed = confirmed + 1 end
  function p:printToPlayer(t, ch, nm) table.insert(self.said, { t, ch, nm }) end
  function p:timer(ms, fn) fn(self) end
  function p:getName() return self.name end
  function p:getCharVar(v) return self.vars[v] or 0 end
  function p:setCharVar(v, x) self.vars[v] = x end
  function p:hasItem(id, loc) if loc ~= nil then return self.bag[id] == true end return self.bag[id] == true or (self.safe or {})[id] == true end
  function p:addGil(g) self.gil = self.gil + g end
  function p:messageSpecial() end
  function p:getZoneID() return 245 end
  function p:hasKeyItem(k) return self.kis[k] == true end
  function p:delKeyItem(k) self.kis[k] = nil end
  function p:getObjType() return 1 end
  function p:hasStatusEffect(e) return self.signet and e == 253 end
  function p:getID() return self.id or 1 end
  function p:getContainerSize(loc) return (self.sizes or {})[loc] or 80 end
  function p:changeContainerSize(loc, k) self.sizes = self.sizes or {}; self.sizes[loc] = (self.sizes[loc] or 80) + k end
  return p
end
local NOACT = {}
for _, q in pairs(entries) do
  q.noAction = function() return NOACT end
  q.begin = function(_, p) p.qs[q.qid] = 1 end
  q.complete = function(_, p) p.qs[q.qid] = 2; return true end
end
local PARTS = { 'The_Gobbiebag_Part_I', 'The_Gobbiebag_Part_II', 'The_Gobbiebag_Part_III', 'The_Gobbiebag_Part_IV', 'The_Gobbiebag_Part_V', 'The_Gobbiebag_Part_VI' }
local Q = {}; for k, f in ipairs(PARTS) do Q[k] = entries[f].qid end
local function active(p)
  local hits = {}
  for k, f in ipairs(PARTS) do
    for si, sec in ipairs(entries[f].sections) do
      if sec.check(p, p.qs[entries[f].qid] or 0) then hits[#hits + 1] = { k, si, sec } end
    end
  end
  return hits
end
local function talkTo(p)
  p.said = {}; local h = active(p); ok(#h == 1, p.name .. ': one thing at a time (' .. #h .. ')')
  if h[1] then h[1][3][245]['Bluffnix'].onTrigger(p); return h[1][1] end
end
local function trade(p) p.said = {}; local h = active(p); ok(#h == 1 and h[1][3][245]['Bluffnix'].onTrade ~= nil, p.name .. ': a part is waiting for its trade'); if h[1] and h[1][3][245]['Bluffnix'].onTrade then h[1][3][245]['Bluffnix'].onTrade(p, nil, {}) end end
local function said(p, pat) for _, l in ipairs(p.said) do if l[1]:find(pat, 1, true) then return l end end end
local function fits(p) for _, l in ipairs(p.said) do ok(#l[1] <= 150, 'chat line fits: ' .. l[1]:sub(1, 30)) end end

for k = 1, 6 do ok(entries[PARTS[k]].sections and #entries[PARTS[k]].sections > 0, 'Part ' .. k .. ' is one of Bluffnix\'s own') end

-- 1. a character made after the update: the Duel first, then Jueno I-IV, one part later than before
local A = P('New', 3)
talkTo(A); trade(A); ok(given[#given] == 8100 and A.qs[Q[1]] == 2, 'Part I: the Crystal Boy')
talkTo(A); ok(said(A, 'does not know you'), 'Part II needs fame 4')
A.fame = 4; ok(talkTo(A) == 2 and said(A, 'sealed tower') and said(A, 'ram leather') and said(A, 'Goblin Stew'), 'Part II: the Duel\'s story, Part II\'s materials'); fits(A)
talkTo(A); ok(said(A, 'still cloudy'), 'Part II reminder')
trade(A); ok(given[#given] == 8110 and A.qs[Q[2]] == 2 and said(A, 'Recollection of the Duel'), 'Part II gives the Duel Recollection'); fits(A)
talkTo(A); ok(said(A, 'does not know you'), 'Part III needs fame 5')
A.fame = 5; ok(talkTo(A) == 3 and said(A, 'city of stone') and said(A, 'black tiger leather'), 'Part III: Jueno I\'s story, Part III\'s materials'); fits(A)
trade(A); ok(given[#given] == 8101 and said(A, 'Jueno I.'), 'Part III gives Jueno Recollection I'); fits(A)
ok(talkTo(A) == 4 and said(A, 'second part') and said(A, 'cermet'), 'Part IV: Jueno II'); fits(A); trade(A); ok(given[#given] == 8102, 'Part IV gives Jueno Recollection II'); fits(A)
talkTo(A); ok(said(A, 'does not know you'), 'Part V needs fame 6')
A.fame = 6; ok(talkTo(A) == 5 and said(A, 'third part') and said(A, 'rhodonite'), 'Part V: Jueno III'); fits(A); trade(A); ok(given[#given] == 8103, 'Part V gives Jueno Recollection III'); fits(A)
ok(talkTo(A) == 6 and said(A, 'fourth and last') and said(A, 'shakudo'), 'Part VI is open: Jueno IV'); fits(A)
talkTo(A); ok(said(A, 'still worn'), 'Part VI reminder'); fits(A)
trade(A); ok(given[#given] == 8104 and A.qs[Q[6]] == 2, 'Part VI gives Jueno Recollection IV'); fits(A)
talkTo(A); ok(said(A, 'Not to the end yet'), 'then the hint about the first unfinished game')

-- 2. a character from before, nothing done, the thank-you copy still in the delivery box
local B = P('Gifted', 3); B.vars['[CB]DuelGift'] = 1
talkTo(B); trade(B); ok(B.bag[8100], 'Part I as usual')
local g0, c0 = #given, confirmed
ok(talkTo(B) == 2 and said(B, 'carry one already') and B.qs[Q[2]] == 2 and #given == g0 and confirmed == c0, 'Part II costs nothing and gives nothing: the Duel is theirs already (even at fame 3)'); fits(B)
talkTo(B); ok(said(B, 'does not know you') and B.qs[Q[3]] == nil, 'Part III still needs its fame')
B.fame = 5; talkTo(B); trade(B); ok(given[#given] == 8101, 'and gives Jueno I')

-- 3. an older character: Parts I-III done the old way (Crystal Boy, Jueno I and II), plus the thank-you copy
local C = P('Old', 9); C.vars['[CB]DuelGift'] = 1
C.qs[Q[1]], C.qs[Q[2]], C.qs[Q[3]] = 2, 2, 2; C.bag[8100], C.bag[8101], C.bag[8102], C.bag[8110] = true, true, true, true
g0 = #given
ok(talkTo(C) == 4 and said(C, 'that very one already') and C.qs[Q[4]] == 2 and #given == g0, 'Part IV (now Jueno II, which they hold) is passed without a trade'); fits(C)
ok(talkTo(C) == 5 and said(C, 'third part'), 'next: Part V for Jueno III'); trade(C); ok(given[#given] == 8103, 'Jueno III')
talkTo(C); trade(C); ok(given[#given] == 8104 and #given == g0 + 2, 'then Part VI for Jueno IV: two trades for two tablets, as before the change')

-- 4. Part II was in progress the old way when the thank-you arrived: no trade is asked for a tablet they have
local D = P('Midway', 9); D.vars['[CB]DuelGift'] = 1; D.qs[Q[1]] = 2; D.qs[Q[2]] = 1; D.bag[8100] = true
c0 = confirmed
ok(talkTo(D) == 2 and D.qs[Q[2]] == 2 and confirmed == c0, 'a part in progress whose tablet is already theirs is simply done')
ok(talkTo(D) == 3 and said(D, 'city of stone'), 'and Jueno I is the next one to mend')

-- 5. the thank-you Duel is finished before Bluffnix's Part II was ever touched
local E = P('Player', 3); E.vars['[CB]DuelGift'] = 1; E.qs[Q[1]] = 2; E.bag[8100], E.bag[8110] = true, true
local fc = commands['cbfinish']; fc.onTrigger(E, '8110')
g0 = #given
ok(talkTo(E) == 2 and E.gil == 10000 and E.vars['[CB]Done8110'] == 1 and said(E, 'goosebumps'), 'handing in the Duel: 10,000 gil, recorded'); fits(E)
ok(type(given[#given]) == 'table' and given[#given][1] == 4198 and given[#given][2] == 15793, 'with the page and the ring')
local keys = 0; for _ in pairs(E.kis) do keys = keys + 1 end; ok(keys == 0, 'no key item for the Duel')
ok(talkTo(E) == 2 and E.qs[Q[2]] == 2 and E.gil == 10000, 'then Part II is passed, nothing paid twice')
local calc = overrides['xi.experiencePoints.calculate']
super = function() return { exp = 300 } end
ok(calc(E, nil, {}).exp == 300, 'the Duel\'s +1% needs Signet'); E.signet = true; ok(calc(E, nil, {}).exp == 303, 'and counts with it')
E.kis[1634] = true; ok(calc(E, nil, {}).exp == 306, 'on top of the Memory key items')
super = function() end
fc.onTrigger(E, '8110 reset'); ok(E.vars['[CB]Done8110'] == 0, '!cbfinish 8110 reset')
E.said = {}; fc.onTrigger(E, '9999'); ok(said(E, '8110'), 'usage names the Duel')

-- 6. an older character holds Jueno I, finished and not yet told; Part III (its new part) is not done: still paid
local F = P('Teller', 4); F.qs[Q[1]], F.qs[Q[2]] = 2, 2; F.bag[8100], F.bag[8101] = true, true
fc.onTrigger(F, '8101')
ok(talkTo(F) == 3 and F.gil == 10000 and F.kis[1634], 'Jueno I is handed in although its part moved')
ok(talkTo(F) == 3 and F.qs[Q[3]] == 2, 'then its part is passed (fame 4 is enough: the tablet was earned)')

-- 7. a lost Duel after Part II: Bluffnix has a copy
local G = P('Loser', 9); for k = 1, 6 do G.qs[Q[k]] = 2 end
for _, id in ipairs({ 8100, 8101, 8102, 8103, 8104 }) do G.bag[id] = true end
for _, id in ipairs({ 8101, 8102, 8103, 8104 }) do G.vars['[CB]Done' .. id] = 1 end
talkTo(G); ok(given[#given] == 8110 and said(G, 'Recollection is gone'), 'a Duel that is nowhere is handed out again')

print(string.format('duel quests: %d checks, %d failed', n, fails))
if fails > 0 then os.exit(1) end
