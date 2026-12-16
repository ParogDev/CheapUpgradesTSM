# Cheap Upgrades TSM

An unofficial bridge for WoW: Forever. It hands [TradeSkillMaster](https://tradeskillmaster.com)'s AuctionDB prices to
Cheap Upgrades as if they came from a fresh auction house scan, so Cheap Upgrades' upgrade list works from TSM data
without scanning. Neither addon is part of this one, and neither author is involved.

## Requirements

- WoW: Forever (Interface 16001).
- TradeSkillMaster with its AuctionDB data synced through the TSM desktop app.
- Cheap Upgrades.

Without either one the addon loads, does nothing, and `/cutsm` names the one that is missing.

## Install

**WowUp.** Open Get Addons, pick Install from URL, paste `https://github.com/ParogDev/CheapUpgradesTSM` and press
Import. WowUp takes the latest GitHub release and offers updates when a new one comes out.

**By hand.** Download `CheapUpgradesTSM-vX.Y.Z-forever.zip` from
[Releases](https://github.com/ParogDev/CheapUpgradesTSM/releases) and unzip it into
`World of Warcraft\_forever_\Interface\AddOns\`, so the folder is `AddOns\CheapUpgradesTSM`. Don't download the green
Code button's zip: its folder name has `-main` on the end and the game won't load it.

Restart the game after a first install. A `/reload` doesn't pick up a new addon folder.

## How it works

A few seconds after login it goes through the client's item IDs (`C_Item.GetItemInfoInstant`, no server queries), keeps
gear, and asks TSM for each item's price through its public API
(`TSM_API.GetCustomPriceValue("DBMinBuyout", "i:<id>")`). Items TSM has no price for are not on the auction house
and are left out. The list then goes to Cheap Upgrades the same way its own scans do, and Cheap Upgrades scores it
for your spec as usual.

## Limits

- **Random-suffix gear is left out.** TSM's Forever data has one price per item ID, so "of the Bear" and "of the
  Monkey" share a number and their stats are unknown. Cheap Upgrades still prices a variant you search at the
  auction house.
- **Prices are as old as TSM's last sync.** Search an item at the auction house before you buy it.
- **Cheap Upgrades' own scans replace the list.** For TSM only: `/cu others off`, and don't press its Scan button.
- It calls one function inside Cheap Upgrades (`IngestScan`). If a Cheap Upgrades update changes it, `/cutsm`
  says so and hands nothing over.

## Commands

| Command | Does |
|---|---|
| `/cutsm` | Status and the last sweep's numbers |
| `/cutsm run` | Sweep and hand over now |
| `/cutsm source <price>` | Any TSM price string, e.g. `DBMarket` or `min(DBMinBuyout, DBMarket)` |
| `/cutsm source` | Back to `DBMinBuyout` |
| `/cutsm on` / `off` | Sweep at login or not |

## Licence

MIT. TradeSkillMaster and Cheap Upgrades are their authors' work under their own licences; this addon contains
none of their code.
