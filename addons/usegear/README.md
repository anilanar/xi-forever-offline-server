# usegear: use worn gear from a wardrobe (Ashita v4)

The game offers "Use" only for gear in the bag. The server takes it from Wardrobe 1 to 8 too, as long as you wear the piece.
This addon asks the server directly.

## Install
Copy the `usegear` folder to `C:\XIForeverOffline\Ashita\addons\`, then type `/addon load usegear` in the game. To load it
every time, switch it on in the launcher under Options > Addons.

## Use
- `/usegear warp ring` uses the Warp Ring you wear, on yourself. A part of the name is enough: `/usegear warp`.
- `/usegear` lists the worn pieces that have a use, with their charges and the seconds left.

Put the piece on yourself first; the addon never changes your gear. Stand still until the use is done. When it cannot use
the piece it says why in one line: not worn, no charge, seconds left, more than one piece fits, Mog House.

It knows about the Mog House from the first zone change after it was loaded. Before that, and in a cutscene, the server stays
silent, and the addon says so after 3 seconds.
