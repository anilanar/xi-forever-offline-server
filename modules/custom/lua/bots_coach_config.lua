-- Bot coach settings (bots_coach.lua reads this every 10 s; no restart needed). Delete a line to get its default.
-- The coach is switched on per character with !coach on (dry run) / !coach live / !coach off.
return {
    MODEL = 'sonnet',        -- sonnet | opus | haiku (!coach model <m> wins for your character)
    COOLDOWN = 180,          -- seconds between two rethinks of your party (asking in party chat does not wait)
    REVIEW_EVERY = 1200,     -- a routine look after this many seconds ...
    REVIEW_MIN_FIGHTS = 3,   -- ... if at least this many fights happened since the last rethink
    NEAR_WIPE_HPP = 25,      -- the lowest member's HP percent that counts as a near wipe
    MAX_CHANGES = 6,         -- rule changes per bot per rethink
    KEEP_DAYS = 7,           -- days a coach set is kept after its bot was last in your party
    MAX_SETS = 12,           -- coach sets at most
    CALLS_PER_HOUR = 30,     -- rethinks per hour at most
}
