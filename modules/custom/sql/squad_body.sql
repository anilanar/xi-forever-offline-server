-- Squadmates V2 (2026-12-11): who is whose. One row per character body of a squad mate (a recruited bot player, or a
-- squad mate enlisted as a character). It replaces the file modules/custom/lua/squad_recruits_state.lua, so ownership
-- goes wherever the database goes (backups, restores). custom/cpp/squad_body.cpp makes the same table at start.

CREATE TABLE IF NOT EXISTS `squad_body` (
  `body_charid`  int(10) unsigned NOT NULL,            -- the bot character
  `owner_charid` int(10) unsigned NOT NULL DEFAULT 0,  -- its owner (0: released, its borrowed weapon skills still to take back)
  `recruited_at` int(10) unsigned NOT NULL DEFAULT 0,
  `called`       tinyint(3) unsigned NOT NULL DEFAULT 0, -- 1 called, 0 dismissed
  `name`         varchar(15) NOT NULL DEFAULT '',
  `mjob`         tinyint(3) unsigned NOT NULL DEFAULT 0, -- jobs and levels when last seen (the menu shows them while it is away)
  `mlvl`         tinyint(3) unsigned NOT NULL DEFAULT 0,
  `sjob`         tinyint(3) unsigned NOT NULL DEFAULT 0,
  `slvl`         tinyint(3) unsigned NOT NULL DEFAULT 0,
  `weaponskills` varchar(255) NOT NULL DEFAULT '',     -- weapon skill unlock ids borrowed from the owner, "id,id,..."
  `mate_id`      int(10) unsigned NOT NULL DEFAULT 0,  -- squad_mate.id it was made from (0 = a recruited bot player)
  `built`        tinyint(3) unsigned NOT NULL DEFAULT 0,
  `set_aside`    tinyint(3) unsigned NOT NULL DEFAULT 0, -- a discharged mate's character, kept for the next enlistment
  `snapshot`     varchar(1024) NOT NULL DEFAULT '',    -- the mate's "job:level:exp" rows when it was enlisted
  `guest`        tinyint(3) unsigned NOT NULL DEFAULT 0, -- its owner is a visitor from another world
  `owner_seen`   int(10) unsigned NOT NULL DEFAULT 0,
  `mate_look`    int(10) unsigned NOT NULL DEFAULT 0,  -- race * 256 + face of its mate
  `owner_name`   varchar(15) NOT NULL DEFAULT '',
  `mate_name`    varchar(15) NOT NULL DEFAULT '',
  `strip`        tinyint(3) unsigned NOT NULL DEFAULT 0,
  `bag`          tinyint(3) unsigned NOT NULL DEFAULT 0, -- its inventory and wardrobes hold its owner's things (gear level 3)
  `give_back`    tinyint(3) unsigned NOT NULL DEFAULT 0,
  `give_to`      int(10) unsigned NOT NULL DEFAULT 0,  -- where they go back: the mate's squad bag (its id), 0 the trove
  `recruited`    tinyint(3) unsigned NOT NULL DEFAULT 0,  -- 1 = came as a bot player (!recruit add); its squad row was made from it
  PRIMARY KEY (`body_charid`),
  KEY `owner` (`owner_charid`),
  KEY `mate` (`mate_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
