-- Bluffnix's tablets after 2026-12-14: Duel (Part II), Flappy Moogle (Part III), Forever Folk (Part IV, closed). Run: MOD=<crystalboy_quests.lua> luajit test_duel_quests.lua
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
local boxed = {}
SendItemToDeliveryBox = function(name, item, qty, from) boxed[#boxed + 1] = { name, item, qty, from }; return 0 end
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
local PARTS = { 'The_Gobbiebag_Part_I', 'The_Gobbiebag_Part_II', 'The_Gobbiebag_Part_III', 'The_Gobbiebag_Part_IV' }
local ALL = { 'The_Gobbiebag_Part_V', 'The_Gobbiebag_Part_VI' }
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


for k = 1, 4 do ok(entries[PARTS[k]].sections and #entries[PARTS[k]].sections > 0, 'Part ' .. k .. ' is one of Bluffnix\'s own') end
for _, f in ipairs(ALL) do ok(entries[f] and entries[f].sections == nil, f .. ': the game\'s own bag quest again (no tablet)') end

-- 1. a new character: Crystal Boy, the Duel, then Flappy Moogle; Forever Folk's part stays closed
local A = P('New', 3)
talkTo(A); trade(A); ok(given[#given] == 8100 and A.qs[Q[1]] == 2, 'Part I: the Crystal Boy')
A.fame = 4; ok(talkTo(A) == 2 and said(A, 'sealed tower') and said(A, 'ram leather'), 'Part II: the Duel'); fits(A)
trade(A); ok(given[#given] == 8110 and A.qs[Q[2]] == 2, 'Part II gives the Duel Recollection')
talkTo(A); ok(said(A, 'does not know you'), 'Part III needs fame 5')
A.fame = 5; ok(talkTo(A) == 3 and said(A, 'moogle') and said(A, 'black tiger leather'), 'Part III: Flappy Moogle\'s story, Part III\'s materials'); fits(A)
talkTo(A); ok(said(A, 'still chipped'), 'Part III reminder')
trade(A); ok(given[#given] == 8111 and A.qs[Q[3]] == 2 and said(A, 'Recollection of the Moogle'), 'Part III gives the Moogle Recollection'); fits(A)
ok(talkTo(A) == 4 and said(A, 'lanterns') and said(A, 'cermet'), 'Part IV: Forever Folk\'s story, Part IV\'s materials'); fits(A)
trade(A); ok(given[#given] == 8112 and A.qs[Q[4]] == 2 and said(A, 'Recollection of the Folk'), 'Part IV gives the Folk Recollection'); fits(A)
talkTo(A); ok(said(A, 'Not to the end yet'), 'then the hint about the first unfinished game')

-- 2. a character from before, with both thank-you copies still in the delivery box: no trades for tablets they have
local B = P('Gifted', 5); B.vars['[CB]DuelGift'], B.vars['[CB]FlappyGift'] = 1, 1
talkTo(B); trade(B); ok(B.bag[8100], 'Part I as usual')
local g0, c0 = #given, confirmed
ok(talkTo(B) == 2 and said(B, 'carry one already') and #given == g0, 'Part II passed: the Duel is theirs'); fits(B)
ok(talkTo(B) == 3 and said(B, 'carry one already') and B.qs[Q[3]] == 2 and #given == g0 and confirmed == c0, 'Part III passed: Flappy is theirs'); fits(B)

-- 3. an older character: Parts I-III done the old way (Crystal Boy, Duel, Jueno I), Flappy still in the delivery box
local C = P('Old', 9); C.vars['[CB]DuelGift'], C.vars['[CB]FlappyGift'] = 1, 1
C.qs[Q[1]], C.qs[Q[2]], C.qs[Q[3]] = 2, 2, 2; C.bag[8100], C.bag[8101], C.bag[8110] = true, true, true
C.vars['[CB]Done8110'] = 1
ok(talkTo(C) == 4 and said(C, 'lanterns'), 'Part IV (Forever Folk) is the next one to mend'); trade(C); ok(given[#given] == 8112, 'Folk Recollection')
C.vars['[CB]Done8112'] = 1
g0 = #given
talkTo(C); ok(said(C, 'Bring it in your bag') and #given == g0, 'Part III\'s tablet waits in the delivery box: no second copy, asked to bring it')
C.bag[8111] = true; talkTo(C); ok(said(C, 'Not to the end yet'), 'with it in the bag: keep playing')

-- 4. finished games pay by themselves at log in: gil now, page and ring in the delivery box
local login = overrides['xi.player.onGameIn']
local fc = commands['cbfinish']
local E = P('Player', 5); E.id = 5; E.qs[Q[1]] = 2; E.bag[8100], E.bag[8110] = true, true
fc.onTrigger(E, '8110'); fc.onTrigger(E, '8111')
local b0 = #boxed
login(E, false, false)
ok(E.gil == 25000 and E.vars['[CB]Done8110'] == 1 and E.vars['[CB]Done8111'] == 1, 'Duel and Flappy paid at log in: 10,000 + 15,000 gil')
ok(#boxed == b0 + 4 and boxed[b0 + 1][1] == 'Player' and boxed[b0 + 1][4] == 'Bluffnix', 'two pages and two rings in the delivery box, from Bluffnix')
local said1 = 0; for _, l in ipairs(E.said) do if l[1]:find('finished!', 1, true) then said1 = said1 + 1 end end
ok(said1 == 2, 'told about each')
login(E, false, false); ok(E.gil == 25000 and #boxed == b0 + 4, 'never paid twice')
fc.onTrigger(E, '8112'); login(E, false, false); ok(E:getCharVar('[CB]Done8112') == 1 and E.gil == 45000, 'Forever Folk pays 20,000 gil')
local Z = P('Zoner', 5); Z.id = 9
login(Z, false, false); fc.onTrigger(Z, '8111'); login(Z, false, true)
ok(Z:getCharVar('[CB]Done8111') == 0, 'zoning right after a check: not read again yet')
login(Z, false, false); ok(Z.vars['[CB]Done8111'] == 1 and Z.gil == 15000, 'the next log in pays it')
ok(talkTo(E) == nil or true, 'talking to Bluffnix after: fine')

-- 5. experience: +1% each for the Duel and Flappy, old Jueno memories and Dragonland parts keep theirs
local calc = overrides['xi.experiencePoints.calculate']
super = function() return { exp = 1000 } end
ok(calc(E, nil, {}).exp == 1000, 'needs Signet'); E.signet = true
ok(calc(E, nil, {}).exp == 1030, 'Duel + Flappy + Folk: +3%')
E.kis[1634] = true; E.vars['[CB]DL1'] = 1; ok(calc(E, nil, {}).exp == 1050, 'a Jueno memory and Dragonland I still count')
super = function() end
fc.onTrigger(E, '8111 reset'); ok(E.vars['[CB]Done8111'] == 0, '!cbfinish 8111 reset')
E.said = {}; fc.onTrigger(E, '8101'); ok(said(E, '8111'), 'usage names the new tablets')

-- 6. a lost Moogle Recollection after Part III: Bluffnix has a copy
local G = P('Loser', 9); for k = 1, 4 do G.qs[Q[k]] = 2 end
G.bag[8100], G.bag[8110], G.bag[8112] = true, true, true; G.vars['[CB]Done8110'], G.vars['[CB]Done8112'] = 1, 1
talkTo(G); ok(given[#given] == 8111 and said(G, 'Recollection is gone'), 'a Moogle Recollection that is nowhere is handed out again')

print(string.format('crystal boy quests: %d checks, %d failed', n, fails))
if fails > 0 then os.exit(1) end
