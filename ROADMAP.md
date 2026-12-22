# Roadmap: FS25_FertilizerDepot

> Ecosystem role: **Soil and Crops** · Part of the Realistic Farming connected suite
> Status: FILLED from the ecosystem audit/baseline.
> Forward-looking only. Shipped history lives in CHANGELOG.md and the releases.

## How to use this file
- Populate the milestones below from the audit baseline once it lands.
- Each item should be small enough to map to a `TODO.md` entry.
- Keep it honest: near-term is committed, mid-term is intended, long-term is aspirational.

## Current baseline
- Version at baseline: not stamped in source (confirm/stamp modDesc.xml)
- Audit reference: ecosystem-dev-tracking Point 1-5 (FS25_FertilizerDepot, 2026-06-30)
- Baseline date: 2026-06-30

## Near-term (next release cycle)

- [x] Esc framework table freeze (Depot guest, #49, 2026-08-15): the shared 4-bay column grid is restated on every show, including the even-4-bay variant. Merged; 1.0.3.59.
- [x] NetworkSync migration: C1 bridges shipped (FDNetworkSyncBridge, dual channel DepotSync + DeliverySync). PR #20 merged to main 2026-07-28.
- [x] Depot pricing integrations (C4, 3320ecf): ProStaff discount (DepotProStaffBridge), MDM price modifier registration (DepotMarketDynamicsBridge), FuelCosts diesel read (DepotFuelCostsBridge). Committed to development 2026-07-28.
- [ ] Add the `g_currentMission.depotManager` mission handle (Point 1); keep the `Mission00.load` PREPEND hook (required for placeable registration).
- [x] MasterHUD: HUD draw bridged (69fce53); own FSBaseMission.draw stands down when active. Mouse/interact input stays on the own hook by design (MasterHUD owns draw ordering, not input).

## Mid-term (this season)
- [x] StateLedger: N/A by design (per-depot state is placeable-attached to the base-game placeable save); settings persist via SettingsHub, own FSCareerMissionInfo save kept as the fallback.
- [x] SettingsHub: `FertilizerDepot` module bridged (selfPersisted, 5 settings; commit 69fce53). Shift+D DepotSettingsDialog kept.
- [ ] Expose the 7 companion read functions on `depotManager` (TaxMod spend history, FarmTablet).
- [x] DeliveryHUD right-click keybind conflict (issue #24): Wizard build COMPLETE (dedicated unbound FD_HUD_EDIT InputAction). Pending PR to main.

## Long-term / aspirational
- [ ] Richer depot logistics (delivery scheduling, capacity tiers) without breaking the read API.

## Cross-mod / ecosystem dependencies
- [x] ProStaffCoOp: fertilizer discount read via DepotProStaffBridge (C4).
- [x] MarketDynamics: price modifier registration via DepotMarketDynamicsBridge (C4).
- [x] FuelCosts: diesel price read via DepotFuelCostsBridge (C4).
- [ ] SoilFertilizer fill-type stock integration (blocks on: `g_currentMission.soilFertilityManager` + `g_fillTypeManager`; feature confirmation).
- [x] Bedrock: ALL FOUR DONE — SettingsHub + MasterHUD (69fce53), NetworkSync C1 bridges shipped (PR #20 merged), StateLedger N/A by design.

## Deferred / parked
- Remove the `g_DepotManager` getfenv alias: parked for v2 (kept now for backward compat).

## 2026-10-04 (Fred): the shared RF Esc door at the suite's STOCK page set (Wizard, #86)

- [x] The four shared Esc door files (`xml/gui/RfPdaMenuPage.xml`, `src/gui/RfPdaMenuPage.lua`, `src/gui/RfEscModules.lua`, `xml/gui/rfEscProfiles.xml`) are at the set every door mod carries, byte-same in all ten (Wizard's STOCK page chain build, #86, merged at 038c305d): wider sheet cells, the explanation band at up to four lines, the ids and callbacks StockGuard's STOCK page uses (inert without StockGuard), the hidden ids and profiles of DairyCore's herd-advisory panel, ProStaff in the closed-module list, and Soil Fertilizer's AUTO target card kept.
- The door's in-game check is TESTING row 413. Docs by Fred's catch-up, on Tyson's word of 2026-10-04.

## 2026-10-05 (Fred): the Esc side panel's info box clear of the selected tab (Wizard, #88)

- [x] The shared Esc door file `xml/gui/RfPdaMenuPage.xml`, byte-same in all ten door mods (Wizard, #88, merged at 8b4b761c): the side info boxes (`rfSideInfoShell`, `wcSideInfoShell`, `mdSideInfoShell`, `csSideInfoShell`) take an explicit position and size, 16 px further right and 16 px narrower (384 to 368 px), so the dark box starts clear of the selected tab's lime edge and its right edge stays where it was. The side text bodies narrow by the same 16 px, to 352 px (the main side text, from 368) and 348 px (the Worker Costs and Market Dynamics side help, from 364), so the text starts 16 px further right and each line ends where it did.
- The change's in-game check is TESTING row 446. Docs by Fred's catch-up, on Tyson's word of 2026-10-05.

## 2026-10-06 (Fred): the settings dialog's Apply button and the open-settings key readable in Japanese, Korean, Russian and Ukrainian (MAINTENANCE row 220)

- [x] Six translation values (`fd_settings_apply` in jp, kr and uk; `input_FD_OPEN_SETTINGS` in jp, ru and uk) had been saved through the Windows cp1252 code page since 287c7de4 (2026-07-28), so those players saw garbled text on the Apply button and the key binding. Each is restored to the exact text its key was created with (380e626 and 94303bc). The Ukrainian Apply had lost a byte in a later dash fix, so it is taken from that source, not decoded; it matches the decode of 287c7de4. Row 62's count missed these six because a strict cp1252 round trip rejects the byte cp1252 leaves undefined. No other value changes.

## 2026-10-06 (Fred): the mod's title and description readable again in every language (MAINTENANCE row 227)

- [x] 42 lines of the title and description in `modDesc.xml` (lines 8 to 74) had been damaged in one commit, 06ea086 (2026-08-08), and again by a later re-encoding: the text was read through the DOS cp850 code page and saved as cp1252, which turned some letters into '+' or '-' and others into bytes that later became U+FFFD, and the result was then double encoded. 39 of the lines showed garbled characters; three (German lines 8 and 50, Turkish line 22) had lost their letters to plain '+' signs ("D++ngerdepot"). Each line is restored from f437e84 (2026-07-28), the last commit before the damage. Replaying the two damage steps on f437e84 reproduces all 68 lines from 7 to 74 at development exactly, so the restore is exact. The English description's one em dash is written as a spaced hyphen. No other line changes, and the version line stays.

## 2026-10-08 (Fred): the depot sees Soil & Fertilizer in a game (MAINTENANCE row 252)

- [x] `SoilFertilizerBridge:isInstalled` read the bare global `g_SoilFertilityManager`, which Soil sets only in its own mod environment, so the depot logged "SF installed: false" with Soil loaded. It now reads `g_currentMission.soilFertilityManager` first, as the depot's other bridges read theirs. Design origin none (the line is from the first scaffold).
- The in-game check is TESTING row 512.

## 2026-10-08 (Fred): the Tablet shows the depot's own settings changes (MAINTENANCE row 258)

- [x] The depot registers with SettingsHub as selfPersisted, so the hub showed the values the depot registered with, and a change made in the depot's own settings dialog (which goes through the depot's NetworkSync settings action) never reached the Tablet. The registration now passes SettingsHub a reader that answers the depot's live settings, so a dialog change shows in the Tablet at once on the host and on every client within a second. Needs SettingsHub's row 258 reader support (SettingsHub #26); with an older SettingsHub the reader is ignored. Design origin none.
- The in-game check is TESTING row 519.

## 2026-10-12 (Fred (via Desk)): bags and tanks order like the Buy tab (Tyson's ruling)

- [x] A Products tab order no longer needs the depot to hold the whole order. Stored litres go first and the market covers the rest, at the same price, as the Buy tab already did. A new depot can now sell a bag or a tank; before, it refused with "Insufficient depot stock for this order." until a player had sold product into it. The guide's Products page says so.
- The in-game check is TESTING row 550.

## 2026-10-14 (Fred (via Desk)): keyboard defaults (Wizard, #92)

- [x] The depot settings action is renamed from FD_OPEN_SETTINGS to FDEP_OPEN_SETTINGS, because Farm Dashboard declares the same action name and the game could not tell the two apart, and it is bound to Right Ctrl + Q. The depot interact action FD_INTERACT is bound to Right Ctrl + E. Both were unbound. In the 26 translation files only the key name changes; three rf_live_key_* strings are added with no reader in this mod. (Wizard's #92, merged at f197c366 on 2026-10-13, one PR of his keyboard-defaults wave.)
- The in-game check is TESTING row 533. Docs by Fred's catch-up (R-51), on Tyson's word of 2026-10-14.

## 2026-10-14 (Fred (via Desk)): the build script packs only the mod (MAINTENANCE row 309)

- [x] `build.py` keeps the `.git` file out of the zip. In a git worktree `.git` is a file, not a directory, so EXCLUDE_DIRS alone let it into the zip.
- Build tooling only, no in-game check (TESTING row 571). Found by a fleet sweep that built every mod once from development in a throwaway worktree, on Tyson's word of 2026-10-14.

## 2026-12-12: a Buy-tab purchase pays for the litres that went in (buy charge fix)

- [x] A purchase now fills the vehicle first and charges the farm, and takes depot stock, only for the litres the engine applied. Before, the farm paid for the requested litres even when a unit holding a different product, or the trailer mass limit, let in 0 L or less. The vehicle search now uses the engine's own `getFillUnitAllowsFillType`, so a unit holding another product is skipped and the next compatible one is found. A fill of 0 L charges nothing and says the tank is full.
- [x] Tests: new bar `FD-T3-buy_charge_filled_test.lua` (54 rows, 18 fail on development); mutation battery 14 of 14 killed.
- [~] Not proved: in game. It needs a placed depot and a vehicle near it.

## 2026-12-12: the drive-up sell prompt shows (drive-up sell prompt fix)

- [x] Driving a vehicle that holds a depot product to within 8 m of a depot's unload marker now asks "Sell N L of X to depot for Y?". The check read `g_currentMission.controlledVehicle`, a FS22 field that FS25 never sets, so the prompt could never show. It now reads the vehicle the local player sits in, `g_localPlayer:getCurrentVehicle()`.
- [x] Tests: new bar `FD-T1-drive_up_sell_prompt_test.lua` (26 rows, 14 fail on development); mutation battery 16 of 16 killed.
- [~] Not proved: in game. The prompt opens a Yes/No dialog and needs a placed depot, a loaded sprayer and a seated player.

## 2026-12-22: only an admin changes the depot settings (settings admin gate fix)

- [x] The depot Settings action is admin only now, and its handler checks for a master user itself instead of letting any farm manager through. Before, one farm manager could set a negative buy multiplier (a purchase then paid the buyer) or a sell ratio above 1 (selling the same litres back was a gain) for every farm, and a remote call with no user skipped the check altogether. The host's own call and an admin still change the settings, and only to a value the settings dialog offers (#102).
- [x] Tests: new bar `FD-102-settings_admin_only_test.lua` (140 rows, 108 fail on development); mutation battery 21 of 21 killed.
- [~] Not proved: in game with a second player on a server. The Settings Hub route writes the same settings and is not changed here.

## 2026-12-22: the depot sells and fills only the asking farm's own vehicles (vehicle owner fix)

- [x] The depot looked for a vehicle near it by distance and fill type and never asked whose vehicle it was. In multiplayer a player standing next to another farm's trailer could sell that farm's load and be paid for it, or fill that farm's nearly empty trailer at the buyer's cost, and the Sell tab listed such a trailer. The search now takes only vehicles that belong to the asking farm; an attached trailer is checked on its own owner, not its tractor's (#103).
- [x] Tests: new bar `FD-103-vehicle_owner_test.lua` (70 rows, 42 fail on development); mutation battery 18 of 18 killed. The older buy bar `FD-T3-buy_charge_filled_test.lua` gives its vehicles an owner and its battery still kills 14 of 14.
- [~] Not proved: in game with two farms. Not part of this change: the server does not check that the player stands at the depot or may use that depot (the issue names both), and a farm that contracts for another farm still cannot sell or fill that farm's vehicles here.

## 2026-12-22: the depot trades only its own fill types (fill type list fix)

- [x] The Buy, Sell and product order actions took a fill type name and index from the client and, for a name outside the depot's list, kept the client's index. Any fill type the engine knows could be bought or sold, and every made-up name added a permanent storage entry that goes into the save. Now only a name in the depot's fill type list is traded (an order: only a name in its product list), the index always comes from that entry, and a refusal is logged and changes nothing (#104).
- [x] Tests: new bar `FD-104-known_fill_types_test.lua` (111 rows, 59 fail on development); mutation battery 13 of 13 killed. The bulk order bar `products_like_bulk_test.lua` now uses the real fill type bridge.
- [~] Not proved: in game. Not part of this change: the price per litre. The depot reads the price from a field the game does not set, so most products are priced by a fallback; fixing that moves every price and is a separate change (#104 stays open for it).

## 2026-12-22: a product order charges only for pallets that spawn (order charge fix)

- [x] A product order took the full price and the stock for every unit before any pallet had spawned, and a unit whose pallet failed to spawn gave nothing back; the quantity was clamped but not rounded, so an order for 2.5 was charged for 2.5 units while two pallets spawned. Now the quantity is rounded down (an order below one unit is still one unit), the price and the stock are still taken up front, and a unit whose pallet does not spawn gives back its own share of both, once (#105).
- [x] Tests: new bar `FD-105-order_charge_spawn_test.lua` (70 rows, 30 fail on development); mutation battery 17 of 17 killed.
- [~] Not proved: in game. A failed spawn is hard to provoke by hand; the bar models the engine's asynchronous spawn and its result.

## 2026-12-22: the depot mutation batteries match anchors to the file's line endings (battery tooling)

- [x] `mutate_fd102_settings_admin.py` wrote its multi-line anchors with CRLF and `mutate_fd_t3_buy_charge_filled.py` with plain line breaks, so each reported "ANCHOR count 0" and ran nothing on a working copy with the other line endings (for example a Windows checkout with CRLF files against the repository's plain line breaks). Both now match an anchor to the file's own line endings, as the newer batteries do.
- [x] Checked on a CRLF working copy and on a temporary LF one: 21 of 21 and 14 of 14 mutants killed on both.
- Test tooling only, no in-game check.

## 2026-12-22: the depot prices a product by the price the game registers (depot price fix)

- [x] The depot read a fill type's price from `ft.economy.pricePerLiter`, a field the game never sets (the engine keeps the price in `pricePerLiter` and uses the `economy` table only for the price history and the seasonal factors). So the six vanilla types took the depot's built-in table and every Soil Fertilizer product was charged a flat 1.00 a litre, buying and selling alike. The depot now uses the registered price, and only a type with no usable price falls back to the table or 1.00. Most prices go down: Soil products now run from 0.03 a litre (compost, biosolids) to 0.90 (urea 0.55, UAN32 0.74); liquid fertilizer is 1.20 (was 1.65), lime 0.225 (0.20), liquid manure, digestate and manure 0.033 (0.10 to 0.15) (#104).
- [x] Tests: new bar `FD-104-registered_prices_test.lua` (52 rows, 22 fail on development); mutation battery 11 of 11 killed. The fill type stand-ins of five older bars now carry the price in `pricePerLiter` with an empty `economy` table, as the engine's fill types do.
- [~] Not proved: in game. Not changed here: the seasonal factor and the buy multiplier and sell ratio settings, which apply on top of the price as before.

## 2026-12-22: the drive-up prompt battery matches anchors to the file's line endings (battery tooling)

- [x] `mutate_fd_t1_drive_up_prompt.py` wrote its multi-line anchors with plain line breaks, so on a working copy with CRLF files (a Windows checkout against the repository's plain line breaks) nine of its sixteen mutants reported "ANCHOR count 0" and ran nothing. It now matches an anchor to the file's own line endings, as the other depot batteries do.
- [x] Checked on a CRLF working copy and on a temporary LF one: 16 of 16 mutants killed on both.
- Test tooling only, no in-game check.
