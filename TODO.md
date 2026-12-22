# TODO: FS25_FertilizerDepot

> Ecosystem role: **Soil and Crops** · Part of the Realistic Farming connected suite
> Status: FILLED from the ecosystem audit/baseline, kept current.
> Convention: `[ ]` open · `[~]` in progress · `[x]` done · `[!]` blocked. Newest at the top of each section.

## From the ecosystem audit (Arissani)
- [ ] Add `g_currentMission.depotManager` handle; keep the `Mission00.load` PREPEND hook (do not change to APPEND).
- [ ] Remove the FSBaseMission.mouseEvent and draw hooks (same violation class as WorkplaceTriggers addModEventListener); move to MasterHUD.
- [ ] Confirm the SoilFertilizer fill-type stock feature is in scope.

## Bugs
- [x] Money-authority (F15-class, 6 addMoney sites): VERIFIED server-gated in live source. DepotSystem's four (277/350/393/485) each sit behind an early `if not g_server then return` in their function (243/290/363/452); DeliverySystem's two (confirmPickup:173, cancelDelivery:219) run only from server-gated events (DepotDeliveryPickupEvent / DepotDeliveryCancelEvent :run, `if not g_server`), and the FDCancelDelivery console command is guarded too (DepotManager:867). The 2026-07-09 money-authority sweep flagged 6 ungated sites, but it grepped `getIsServer` and missed the `g_server` guards. Not a bug.
- [x] WV-002 hardcoded modName (issue #24): replaced with `g_currentModName` in PlaceableDepot.lua, main.lua (x2), DepotHUD.lua. Commit a0c87d2.

## Features / enhancements

- [x] Esc framework table freeze (Depot guest, #49): shared grid restated per show; 1.0.3.59.
- [~] In-game: Depot table keeps its columns after visiting another Esc guest in the same session.
- [x] Depot pricing integrations (C4, 3320ecf): ProStaff discount (DepotProStaffBridge), MDM price modifier registration (DepotMarketDynamicsBridge), FuelCosts diesel read (DepotFuelCostsBridge). Committed to development 2026-07-28.
- [ ] Companion read API: 7 read functions on `depotManager` (isActive-guarded, read-only).

## Cross-mod integration
- [x] ProStaffCoOp: DepotProStaffBridge reads fertilizer discount from proStaffManager (C4, 3320ecf).
- [x] MarketDynamics: DepotMarketDynamicsBridge registers a FerilizerDepot price modifier (C4, 3320ecf).
- [x] FuelCosts: DepotFuelCostsBridge reads diesel price from fuelCostsManager for display (C4, 3320ecf).
- [x] StateLedger: N/A by design - per-depot state is placeable-attached (base-game placeable save), settings go to SettingsHub. No central SL module (matches Arissani's readiness assessment). Own FSCareerMissionInfo settings save kept as the standalone fallback.
- [x] NetworkSync: C1 bridges shipped (FDNetworkSyncBridge, dual channel DepotSync + DeliverySync). PR #20 merged to main 2026-07-28.
- [x] MasterHUD: `FertilizerDepot_HUD` bridged (commit 69fce53); own FSBaseMission.draw stands down when active. Mouse/interact input stays on the own hook (MasterHUD owns draw ordering, not input).
- [x] SettingsHub: `FertilizerDepot` module bridged (bare name, selfPersisted, 5 settings as enum over the preset tables; commit 69fce53). Shift+D DepotSettingsDialog kept.
- [ ] SoilFertilizer read via `g_currentMission.soilFertilityManager` (detection) + `g_fillTypeManager` (stock); TaxMod consumes spend history.

## Docs / localization
- [x] Version stamped in modDesc.xml (v1.0.3.1).
- [ ] Keep all 26 languages in step for any new setting.

## Blocked / waiting on
- [~] Bedrock migrations: SettingsHub + MasterHUD DONE (commit 69fce53); StateLedger N/A by design. Only the NetworkSync transactional bridge remains (deferred - needs the NS build-brief, see Cross-mod integration).

## 2026-10-04 (Fred): the shared RF Esc door (Wizard, #86)

- [x] The four shared door files at the suite's STOCK page set, byte-same in all ten door mods; StockGuard's STOCK page chrome inert without StockGuard; the herd-advisory panel hidden.
- [~] In game (owed): TESTING row 413.

## 2026-10-05 (Fred): the Esc side panel's info box (Wizard, #88)

- [x] The side info boxes start clear of the selected tab; text bodies 352 and 348 px wide, so line length and the right edge are unchanged; byte-same in all ten door mods.
- [~] In game (owed): TESTING row 446.

## 2026-10-06 (Fred): six translation values restored (MAINTENANCE row 220)

- [x] fd_settings_apply (jp, kr, uk) and input_FD_OPEN_SETTINGS (jp, ru, uk) back to the text each key was created with.
- [~] In game (owed): TESTING row 484.

## 2026-10-06 (Fred): title and description restored from history (MAINTENANCE row 227)

- [x] modDesc.xml lines 8 to 74: 42 lines back to f437e84's text; the English em dash written as a spaced hyphen.
- [~] In game (owed): TESTING row 488.

## 2026-10-08 (Fred): Soil detection handle (MAINTENANCE row 252)

- [x] `src/integrations/SoilFertilizerBridge.lua` `isInstalled`: the mission handle first. Bar `MAINT-252-soil_handle_entry_test.lua`, battery `tools/test/mutate_maint252.py`, 1 of 1.
- [~] In game (owed): TESTING row 512.

## 2026-10-08 (Fred): SettingsHub reader (MAINTENANCE row 258)

- [x] `src/integrations/DepotSettingsHubBridge.lua`: `readValue` (the table `applyChange` writes), passed as `read` in the registration. Bar `MAINT-258-hub_reader_entry_test.lua` (main.lua's registration site, the depot's own dialog apply); battery `tools/test/mutate_maint258.py`, 2 of 2.
- [~] In game (owed): TESTING row 519.

## 2026-10-12 (Fred (via Desk)): Products orders like the Buy tab (Tyson's ruling)

- [x] `src/DepotSystem.lua` `orderProduct`: takes min(order, stock) from storage and no longer refuses short stock. `src/ui/DepotDialog.lua` `onProductConfirm`: the client-side stock check is gone. `src/gui/FdGuideDialog.lua` PAGE4: the Products lines. Bar `products_like_bulk_test.lua` (from `onProductConfirm` through `FDNetworkSyncBridge.sendAction` into `orderProduct`), 15 of 15; control on development 9 fail; mutants 3 of 3 killed.
- [~] In game (owed): TESTING row 550.

## 2026-10-14 (Fred (via Desk)): keyboard defaults (Wizard, #92)

- [x] `modDesc.xml`: FDEP_OPEN_SETTINGS (renamed from FD_OPEN_SETTINGS) on Right Ctrl + Q, FD_INTERACT on Right Ctrl + E; `src/main.lua` registers the renamed action; the 26 translation files carry the renamed key.
- [~] In game (owed): TESTING row 533.

## 2026-10-14 (Fred (via Desk)): build packaging (MAINTENANCE row 309)

- [x] `build.py`: keeps the `.git` file out of the zip. In a git worktree `.git` is a file, not a directory, so EXCLUDE_DIRS alone let it into the zip.
- [x] Built from a worktree before and after this change: development's zip had 97 entries, one of them the worktree `.git` file; this branch's has 96, with exactly that file removed, every other entry byte-identical (CRC), nothing added.
- Build tooling only, no in-game check (TESTING row 571).

## 2026-12-12: Buy tab charges the litres filled

- [x] `src/DepotSystem.lua`: `vehicleFillUnitAccepts` uses `getFillUnitAllowsFillType`; `buyFillType` reads the price once, checks the balance on the requested litres, fills, then charges `price x actualFilled` and takes `min(actualFilled, stock)`; a 0 L fill returns `fd_depot_tank_full` and charges nothing. Bar `FD-T3-buy_charge_filled_test.lua` goes through `FDNetworkSyncBridge.sendAction(ACTION_PURCHASE, ...)`; battery `tools/test/mutate_fd_t3_buy_charge_filled.py`, 14 of 14.
- [~] In game (owed): buy UREA with a sprayer half full of UAN32 near the depot; expect no charge.
- [ ] Known gaps, not part of this change: the 0 L refusal reuses the "tank is full" text, also for a mass-limit refusal; the balance check uses the requested litres, so a farm that could pay only for a mass-limited part is refused; a Products order (bag or tank) still charges before its spawn.

## 2026-12-12: drive-up sell prompt reads the local player's vehicle

- [x] `src/DepotManager.lua` `_checkDepotVehicles`: the seated vehicle comes from `g_localPlayer:getCurrentVehicle()` (nil without a local player, so a dedicated server does nothing). Bar `FD-T1-drive_up_sell_prompt_test.lua` goes through `DepotManager:update(dt)`; battery `tools/test/mutate_fd_t1_drive_up_prompt.py`, 16 of 16.
- [~] In game (owed): drive a sprayer with UREA to the unload marker, answer Yes, check the sale and the money.
- [ ] Known gaps, not part of this change: the same dead field is still the fallback in `_checkDepotProximity` (harmless while `g_localPlayer.rootNode` answers first); the sale request names no vehicle, so the server drains the first vehicle near the depot that holds the product, whoever owns it (no owner check yet); the prompt also shows for products the hall takes as production input.

## 2026-12-22: depot settings are admin only

- [x] `src/integrations/FDNetworkSyncBridge.lua`: the Settings action is registered `adminOnly = true`; `handleSettings` accepts the host's own call (`runLocal` passes a third argument that a remote call cannot carry) or a master user, refuses everything else with a log line, and stores a value only when it matches an entry of the settings dialog's option lists (`CAPACITY_OPTIONS`, `SELL_RATIO_OPTIONS`, `BUY_MULT_OPTIONS`), as that entry. It syncs only when a setting changed.
- [~] In game (owed): on a server, as the admin change the buy multiplier in the depot settings and check the Buy tab price follows; a second player who is not an admin must not be able to change it.
- [ ] Known gaps, not part of this change: the Settings Hub route (`DepotSettingsHubBridge` `applyChange`) writes `g_DepotManager.settings` without its own range check and relies on the hub's admin gate; a settings file on disk with a value outside the list is still loaded as it is.

## 2026-12-22: depot vehicle search takes the asking farm's own vehicles

- [x] `src/DepotSystem.lua`: `isOwnedByFarm`; `findVehicleNearPosition`, `findCompatibleVehicle` and `buildNearbyFillMap` take the asking farm and skip a vehicle, or an attached implement, whose `getOwnerFarmId()` is not that farm; with no farm they find nothing. `buyFillType` and `sellFillType` pass the farm they act for. `src/ui/DepotDialog.lua`: the Sell tab list and the Buy tab pre-check ask as the local player's farm.
- [~] In game (owed): two farms in a multiplayer session; farm 2 parks a loaded trailer at a depot; farm 1 opens the Sell tab and must not see it, and a sell request for that product must be refused.
- [ ] Known gaps, not part of this change: the server still does not check that the player is at the depot or may use it; a vehicle with no owner (farm 0) is refused too, so a public vehicle cannot be sold from or filled here.

## 2026-12-22: depot fill type names are checked

- [x] `src/DepotSystem.lua`: `findDepotFillType(name, productsOnly)` returns the depot's own entry for a name in its fill type list (its product list for an order) and logs a refusal otherwise; `buyFillType`, `sellFillType` and `orderProduct` refuse a name it does not find and take the fill type index from the entry, never from the request. A refused request returns `fd_error_server` (buy, sell) or `fd_products_no_object` (order); no new text.
- [~] In game (owed): with a second player on a server, a Buy and a Sell of a listed product still work. The dialogs only offer listed names, so a normal player sees no difference.
- [ ] Known gaps, not part of this change: the price per litre (`SoilFertilizerBridge:getBasePrice` reads `ft.economy.pricePerLiter`, which the game does not set, so only the six vanilla types use the built-in table and every other product is priced at the 1.00 fallback); a save that already holds a storage entry for a made-up name keeps it.

## 2026-12-22: product order refunds a failed pallet

- [x] `src/DepotSystem.lua` `orderProduct`: `quantity` is `math.floor`ed before the clamp (NaN refused); the price and the stock are still taken up front, and each unit keeps its share (`unitCost`, `unitStock`); the load callback of a unit whose spawn is not `VehicleLoadingState.OK`, or returns no vehicle, gives that share back once (a `settled` flag), to the ordering farm.
- [~] In game (owed): order one to five bags or tanks on the Products tab and check the money and the stock follow the pallets that appear.
- [ ] Known gaps, not part of this change: a spawn whose callback never fires keeps its charge; the price per litre (see the fill type entry above).

## 2026-12-22: depot batteries read each file's line endings

- [x] `tools/test/mutate_fd102_settings_admin.py` and `tools/test/mutate_fd_t3_buy_charge_filled.py`: an anchor and its replacement are converted to the line endings the target file has (CRLF or LF) before it is counted and applied; the restore stays byte for byte (sha256 checked).
- Test tooling only, no in-game check.

## 2026-12-22: depot price is the registered price

- [x] `src/integrations/SoilFertilizerBridge.lua`: `registeredPrice(ft)` reads `ft.pricePerLiter` (a positive finite number, else nil); `getFillTypeList` and `getBasePrice` use it, then the `VANILLA_FILL_TYPES` table (vanilla names), then 1.00. `economy.pricePerLiter` is not read any more. `DepotPricing` is unchanged.
- [~] In game (owed): open a depot and check the Buy tab price of urea against Soil's registered 0.55 a litre (with the depot's seasonal factor and buy multiplier on top), and that compost costs a few cents a litre.
- [ ] Known gaps, not part of this change: a type whose registered price is 0 is priced by the table or 1.00 and not at 0; the depot's own balance (the sell ratio and the seasonal factors) is not retuned for the lower prices.

## 2026-12-22: drive-up prompt battery reads the file's line endings

- [x] `tools/test/mutate_fd_t1_drive_up_prompt.py`: an anchor and its replacement are converted to the line endings the target file has (CRLF or LF) before it is counted and applied; the restore stays byte for byte (sha256 checked).
- Test tooling only, no in-game check.
