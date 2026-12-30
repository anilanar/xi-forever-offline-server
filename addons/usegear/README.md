# usegear: use gear you wear or carry, from the bag or a wardrobe (Ashita v4)

The game offers "Use" only for gear in the bag, and the server only takes a use of gear you wear. This addon does the rest:
it asks the server directly for a piece in Wardrobe 1 to 8, and a piece you only carry it puts on, uses and takes off again.

## Install
Copy the `usegear` folder to `C:\XIForeverOffline\Ashita\addons\`, then type `/addon load usegear` in the game. To load it
every time, switch it on in the launcher under Options > Addons.

## Use
- `/usegear warp ring` uses your Warp Ring on yourself. A part of the name is enough, and `emperor ring` finds the
  Emperor Band. A worn piece goes first; the full name of
  a carried piece beats a part of the name of a worn one.
- `/usegear stop` ends it and puts your old gear back.
- `/usegear` lists the worn pieces that have a use, with their charges and the seconds left, and the carried ones that are ready
  and that you can wear now.

## A piece you do not wear
1. It writes down what you wear and puts the piece on (an empty ear or finger first).
2. It waits out the equip delay (3 to 30 seconds, set by the server) and says once how long. Then stand still.
3. It uses the piece.
4. It puts your old gear back from the same bag and slot, also in slots the piece took over (a cloak takes the hat off).

The old gear also comes back when the use fails or is interrupted, after a zone change, after a cutscene, and after
`/addon reload` or a crash: what you wore is kept in `config\addons\usegear\` until it is back. When it cannot put a piece
back within about 30 seconds it says which one.

Good to know
- Some pieces (Haste Belt, Regen Collar and 27 more) work only while you wear them. They stay on until the effect is over.
- A weapon swap sets your TP to 0. In a fight it does not start one, and if a fight starts while it waits, your weapon comes back.
- Taking gear off can lower your HP and MP, as always.
- If a gear set or the phone app changes the same slot in between, that change stays.

When it cannot use the piece it says why in one line: no charge, seconds left, more than one piece fits, wrong job, level or race,
in a fight, Mog House, cutscene, crafting, fishing, or an exp bonus that is still on (the server allows one at a time).

It knows about the Mog House from the first zone change after it was loaded. Before that the server stays silent, and the addon
says so after 3 seconds.
