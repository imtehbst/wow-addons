# WoW addons

Addons for WoW Forever (Interface 16001).

## ThornsNag (v1.4)

Druid only. When you're in a group and the tank doesn't have Thorns (or has less than 30 seconds left), a Thorns button pops up with the tank's name and a sound plays once. Click the button to cast Thorns on them. It stays hidden in combat and while the tank is out of Thorns range. Where the game hides other players' buffs (dungeons), it goes by when you last cast Thorns on the tank.

- The tank is whoever you set with `/thorns tank`, otherwise anyone with the Tank role, otherwise anyone in Bear Form, Defensive Stance or Righteous Fury with no role set.
- `/thorns` shows who it thinks the tank is. `/thorns help` lists the other commands.
- Shift-drag the button to move it.
- **Omen of Clarity:** when Clearcasting procs, a pulsing icon with a countdown shows below the middle of the screen with a short ping, in combat too. `/thorns ooc` shows its status; `/thorns ooc on`, `off`, `test`, `move`, `sound` and `reset` do what they say. In combat the icon is shown by a Blizzard aura container, so the ping only plays when the game lets addons see your buffs.

## AspectNag (v1.0)

Hunter only. When you have no Aspect up at all, an Aspect of the Hawk button pops up a little below the middle of the screen and a sound plays once. Click it to cast Aspect of the Hawk. Any other Aspect counts as fine, so no reminder. It stays hidden in combat, while mounted, on a flight path or dead, and until you've learned Aspect of the Hawk.

- `/aspectnag` (or `/anag`) shows its status; `/aspectnag on`, `off`, `sound` and `reset` do what they say.
- Shift-drag the button to move it.

## TrueshotNag (v1.0)

Hunter only, and only once you've learned the Trueshot Aura talent. When Trueshot Aura isn't up, a Trueshot Aura button pops up left of AspectNag's spot and a sound plays once. Click it to cast. Hidden in combat, while mounted, on a flight path or dead.

- `/trueshotnag` (or `/tsnag`) shows its status; `/tsnag on`, `off`, `sound` and `reset` do what they say.
- Shift-drag the button to move it.

## OilNag (v1.1)

Druid only. In dungeons and raids, when your main-hand weapon has no oil (or other temporary enchant), a Lesser Mana Oil button pops up and a sound plays once. Click it to put the oil on. `/oilnag` shows its status.

## ProfessionCDTracker (was MoonclothCD)

Moved to its own repo: https://github.com/imtehbst/ProfessionCDTracker

## BagDump (v1.2)

Type `/bagdump` to open a window listing everything in your bags and your quest log, ready to copy and paste.

- `/bagdump check` sorts your quest items into Delete / Check yourself / Keep (uses Questie if installed), and quest item tooltips get a one-line verdict.
- Bank contents are included only while the bank window is open.
- The keyring is listed as the keyring, not as bank.

### Install

Copy the `BagDump` folder into the game's `Interface/AddOns` folder (the same folder your other addons, like MythicSim, are in), then restart the game or type `/reload`.
