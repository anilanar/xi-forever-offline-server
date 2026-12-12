# scplan: skillchain planner (Ashita v4)

Plans skillchains before a fight. It does not track open skillchains.

Install: copy the `scplan` folder to `C:\XIForeverOffline\Ashita\addons\`, then `/addon load scplan`
(or tick it in the launcher under Options > Addons).

Commands:
- `/scplan` (or `/scp`) opens the window and asks the server for the party's weapon skills.
- `/scplan refresh` asks again (after you change weapons or call other mates).
- `/scplan print` writes the best options to the chat log.

The window lists every party member with their weapon skills, then every skillchain the party can
make, strongest first, with its burst elements. Open a skillchain to see each opener > closer order
and the weapon skill pairs. Filters: 2-step / 3-step, minimum level, "With <member>".

Where the weapon skills come from:
- You: the list the server gave your client.
- Squad mates that are out, and bots with their gambit engine on: the server's own list (`!gsq wsl`).
- Anyone else (a mate not called, a bot without gambits): estimated from job, level and the job's best
  weapon type, skill at the level cap. Shown in orange, marked "(est.)".
- The Weapon dropdown lets you try another weapon type for anyone ("what if Gimli used a Great Axe").

Data (`scplan_data.lua`) is generated from the server: `python tools/gen_scplan_data.py <server dir> scplan_data.lua`
(needs PyYAML). Regenerate if a server update changes weapon skills.
