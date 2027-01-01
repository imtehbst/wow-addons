# WoW addons

Addons for WoW Forever (Interface 16001).

## Nags (v1.4.0)

All the reminders and proc alerts in one addon (it replaced ThornsNag, AspectNag, TrueshotNag, OilNag, CenserNag, RFNag and ProcPing; their code is in this repo's history). Only the parts for your class run:

- **Druid:** Thorns on the tank (click to cast), Clearcasting alert, mana oil, Arcane Censer, Insight / Blue Dragon arcs.
- **Hunter:** Aspect of the Hawk and Trueshot Aura reminders.
- **Warlock:** Demon Skin reminder (switches to Demon Armor once you learn it): shows when it's off or has under a minute left, click to cast. `/demonskin` (or `/demonarmor`) for its settings.
- **Paladin:** a button when Righteous Fury, your aura or a blessing is missing; click to cast. Righteous Fury is left out while your group role is Healer or Damage. `/palnag`
- **Any class:** Righteous Fury on a paladin tank, a warning when you or a paladin in your group has no aura on (`/auranag`), auto combat logging in raids.

`/nags` opens the options page (Esc > Options > AddOns > Nags): each part has On, Raid / Dungeon / Open world, In combat, and Sound. The **Test all**, **Unlock all** and **Reset positions** buttons there (or `/nags test`, `/nags unlock`, `/nags lock`, `/nags reset`) show every alert, let you shift-drag the buttons and drag the arcs, and put them back. `/nags status` says what's running here. The old slash commands (`/thorns`, `/procping`, `/rfnag`...) still work.

It keeps the game's work small: your buffs are read once per change and shared by every part, there is one 1-second timer for the whole addon that skips parts that are off here, and Thorns keeps a tank list instead of checking the whole raid every second.

Install: copy the `Nags` folder into `Interface/AddOns`. Self-check: `python tests/check_nags_addon.py .` (needs `pip install lupa`).

## ProfessionCDTracker (was MoonclothCD)

Moved to its own repo: https://github.com/imtehbst/ProfessionCDTracker

## BagDump (v1.4)

Type `/bagdump` to open a window listing everything in your bags and your quest log, ready to copy and paste.

- `/bagdump check` sorts your quest items into Delete / Check yourself / Keep (uses Questie if installed), and quest item tooltips get a one-line verdict.
- On an item that starts a quest you have not done, the tooltip says "Check yourself" and names the quest, with or without Questie.
- Quests in collapsed zones are read too; those zones are closed again afterwards.
- Bank contents are included only while the bank window is open.
- The keyring is listed as the keyring, not as bank.

### Install

Copy the `BagDump` folder into the game's `Interface/AddOns` folder (the same folder your other addons, like MythicSim, are in), then restart the game or type `/reload`.

Self-check: `python tests/check_bagdump.py .` (needs `pip install lupa`).
