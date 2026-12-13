local fails, n = 0, 0
local function ok(c, m) n = n + 1; if not c then fails = fails + 1; print('FAIL ' .. m) end end
local overrides = {}
package.preload['modules/module_utils'] = function()
  Module = {}; function Module:new() return { addOverride = function(_, k, f) overrides[k] = f end } end
end
xi = { msg = { channel = { SYSTEM_3 = 7 } } }
local sent, code, known = {}, 0, true
SendItemToDeliveryBox = function(name, item, qty, from) sent[#sent + 1] = { name, item, qty, from }; return code end
GetItemByID = function(id) return known and {} or nil end
dofile(os.getenv('MOD'))
super = function() return 'r' end
local function P(name) local p = { name = name, vars = {}, bag = {}, said = {} }
  function p:getCharVar(v) return self.vars[v] or 0 end
  function p:setCharVar(v, x) self.vars[v] = x end
  function p:hasItem(id) return self.bag[id] == true end
  function p:getName() return self.name end
  function p:getID() return 1 end
  function p:printToPlayer(t) self.said[#self.said + 1] = t end
  return p end
local login, create = overrides['xi.player.onGameIn'], overrides['xi.player.charCreate']
local V = '[CB]DuelGift'
local a = P('Old')
ok(login(a, false, true) == 'r' and #sent == 0, 'zoning: nothing')
login(a, false, false)
ok(#sent == 1 and sent[1][1] == 'Old' and sent[1][2] == 8110 and sent[1][3] == 1 and a.vars[V] == 1, 'an existing character: one in the delivery box, marked 1')
ok(#a.said == 2 and a.said[1]:find('Duel Recollection') and a.said[2]:find('Bluffnix'), 'told, with where to get a Crystal Boy')
for _, l in ipairs(a.said) do ok(#l <= 150, 'line fits') end
login(a, false, false); ok(#sent == 1, 'only once')
local b = P('Owner'); b.bag[8100] = true; login(b, false, false); ok(#b.said == 1, 'no Bluffnix hint for a Crystal Boy owner')
local c = P('Made'); create(c); ok(c.vars[V] == 2, 'a new character is marked 2')
login(c, true, false); login(c, false, false); ok(#sent == 2 and c.vars[V] == 2, 'and never gets the delivery (Bluffnix has it)')
local d = P('First'); login(d, true, false); ok(d.vars[V] == 2 and #sent == 2, 'a first log in without the creation hook: also new')
local e = P('Has'); e.bag[8110] = true; login(e, false, false); ok(e.vars[V] == 2 and #sent == 2, 'one already: only marked')
local f = P('Bot'); f.vars['[Bot]Started'] = 1; login(f, false, false); ok(f.vars[V] == nil and #sent == 2, 'bots: nothing')
code = 3; local g = P('Fail'); login(g, false, false); ok(g.vars[V] == 0 and #g.said == 0, 'a failed send is tried again')
code = 0; login(g, false, false); ok(g.vars[V] == 1, 'and then goes through')
known = false; local h = P('Wait'); local before = #sent; login(h, false, false); ok(#sent == before and h.vars[V] == nil, 'item not on the server yet: waits')
known = true; login(h, false, false); ok(#sent == before + 1 and h.vars[V] == 1, 'and is sent once it is')
print(string.format('duel gift: %d checks, %d failed', n, fails)); if fails > 0 then os.exit(1) end
