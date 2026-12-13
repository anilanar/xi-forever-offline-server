-- squad.lua: auto-equip never puts an Animator on a mate that is not a Puppetmaster (2026-12-11, Jaymz, FalconX51:
-- it filled an empty Ranged slot on a mate with a throwing weapon in Ammo). The real helper is cut out of squad.lua.
--   luajit test_squad_auto_animator.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_auto_animator.lua <server folder>')
local f = assert(io.open(SERVER .. '/modules/custom/lua/squad.lua', 'rb')); local source = f:read('*a'):gsub('\r\n', '\n'); f:close()
local a = assert(source:find('function squadAutoAnimatorFits', 1, true)); local b = assert(source:find('function squadAutoPoolFits', a, true))
xi = { job = { PUP = 18 } }
assert(loadstring(source:sub(a, b - 1)))()
local p, x = 0, 0
local function check(c, l) if c then p = p + 1 else x = x + 1 print('FAIL ' .. l) end end
check(squadAutoAnimatorFits({ name = 'bronze_sword' }, { mjob = 1, sjob = 0 }), 'other gear untouched')
check(not squadAutoAnimatorFits({ name = 'animator' }, { mjob = 6, sjob = 13 }), 'THF/NIN: no Animator')
check(not squadAutoAnimatorFits({ name = 'Animator_+1' }, { mjob = 1 }), 'no support job: no Animator +1')
check(not squadAutoAnimatorFits({ name = 'turbo_animator' }, { mjob = 1, sjob = 2 }), 'Turbo Animator too')
check(squadAutoAnimatorFits({ name = 'animator' }, { mjob = 18, sjob = 1 }), 'PUP main: yes')
check(squadAutoAnimatorFits({ name = 'animator' }, { mjob = 1, sjob = 18 }), 'PUP support: yes')
check(squadAutoAnimatorFits({}, { mjob = 1 }) and squadAutoAnimatorFits(nil, nil), 'no name: untouched')
check(not squadAutoAnimatorFits({ name = 'animator' }, nil), 'no mate: no')
check(source:find('squadAutoAnimatorFits(info, mate) then', 1, true) ~= nil, 'auto-equip asks it')
print(p .. ' passed, ' .. x .. ' failed')
os.exit(x == 0 and 0 or 1)
