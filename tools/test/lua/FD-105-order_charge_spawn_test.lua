--!load: src/config/Constants.lua, src/config/DepotSettings.lua, src/DepotLogger.lua, src/integrations/DepotProStaffBridge.lua, src/integrations/SoilFertilizerBridge.lua, src/integrations/FDNetworkSyncBridge.lua, src/DepotPricing.lua, src/DepotSystem.lua, src/DepotManager.lua
--
-- #105: a product order took the full price, and the stock for every unit, before any pallet
-- had spawned, and a unit whose pallet failed to spawn gave nothing back (the failure branch
-- only logged). The quantity was clamped but not rounded: an order for 2.5 was charged for 2.5
-- units while the loop spawned 2.
--
-- The rule now: the quantity is rounded down (an order below one unit is one unit, as before);
-- the price and the stock are still taken up front, so the balance check and the immediate
-- charge are unchanged; a unit whose pallet does not spawn gives back its share of the price
-- and of the stock it took, once.
--
-- THE ENTRY POINT is the host path of the Order action (FDNetworkSyncBridge.sendAction, which
-- binds the acting farm to the local player's farm and runs the real DepotSystem:orderProduct),
-- and DepotSystem called directly for arguments the bridge already refuses. The engine's
-- asynchronous spawn is modelled: VehicleLoadingData:load queues its callback and the row calls
-- it with the state the engine would report.
--
--   A  every pallet spawns: charged for the units, stock taken, as before
--   B  one pallet fails: its price and stock come back, the others are filled
--   C  every pallet fails: nothing is kept
--   D  the depot holds less than the order: only the stock actually taken comes back
--   E  fractional and out of range quantities are rounded down and clamped
--   F  a callback that fires twice refunds once; a spawn that reports OK with no vehicle is a failure
--   G  the refund goes to the ordering farm, positive, of the purchase money type
--
-- Control: against origin/development 393e7fd this file must FAIL (B, C, D, E, F, G) and PASS
-- after the fix.

local warnings = 0
DepotLogger.info    = function() end
DepotLogger.warning = function() warnings = warnings + 1 end
DepotLogger.error   = function() end
DepotLogger.debug   = function() end

local function group(name, fn)
    local ok, err = pcall(fn)
    if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

-- ── engine stand-ins ──────────────────────────────────────
local UREA_IDX = 41
local NAMES = { [UREA_IDX] = "UREA" }
local PRICE = 2.0
local NODE_POS = {}
getWorldTranslation = function(n) local p = NODE_POS[n]; return p[1], 0, p[2] end
ToolType = { UNDEFINED = 1 }
MoneyType = { PURCHASE_FERTILIZER = 1, HARVEST_INCOME = 2 }
VehiclePropertyState = { OWNED = 1 }
VehicleLoadingState = { OK = 1, ERROR = 2 }

g_fillTypeManager = {
    getFillTypeIndexByName = function(_s, name)
        for i, n in pairs(NAMES) do if n == name then return i end end
        return nil
    end,
    getFillTypeNameByIndex = function(_s, idx) return NAMES[idx] end,
    getFillTypeByIndex = function(_s, idx)
        if NAMES[idx] == nil then return nil end
        return { name = NAMES[idx], title = NAMES[idx], palletFilename = "pallets/bigBag_urea.xml",
                 pricePerLiter = PRICE, economy = {} }
    end,
}

-- the asynchronous spawn: load() queues the callback, the row fires it
local pending, positions = {}, {}
VehicleLoadingData = { new = function()
    local d = {}
    function d:setFilename() end
    function d:setPosition(x) positions[#positions + 1] = x end
    function d:setPropertyState() end
    function d:setOwnerFarmId(id) self.farmId = id end
    function d:load(cb) pending[#pending + 1] = cb end
    return d
end }

local filled
local function newPallet()
    local veh = { typeName = "bigBag", spec_fillUnit = { fillUnits = { {} } } }
    function veh:getFillUnitSupportsFillType() return true end
    function veh:getFillUnitCapacity() return 1000 end
    function veh:addFillUnitFillLevel(_farm, _fu, amount) filled = filled + 1; return amount end
    return veh
end
local function fire(i, state, noVehicle)
    local cb = pending[i]
    cb(nil, noVehicle and {} or { newPallet() }, state or VehicleLoadingState.OK)
end

local money, dm, depotId
local function setup(stock, balance)
    money, pending, positions, filled, warnings = {}, {}, {}, 0, 0
    g_server = {}
    g_localPlayer = { farmId = 1 }
    g_currentMission = {
        getIsServer = function() return true end,
        vehicleSystem = { vehicles = {} },
        addMoney = function(_s, amount, farmId, moneyType)
            money[#money + 1] = { amount = amount, farmId = farmId, moneyType = moneyType }
        end,
    }
    g_farmManager = { getFarmById = function() return { getBalance = function() return balance or 1000000 end } end }
    FDNetworkSyncBridge.active, FDNetworkSyncBridge._ns = false, nil
    dm = DepotManager.new()
    dm.settings.seasonalPricing = false
    NODE_POS[900] = { 0, 0 }
    depotId = dm.depotSystem:registerDepot()
    dm.depots[depotId] = { rootNode = 900 }
    g_DepotManager = dm
    dm.depotSystem:setStorageLevel(depotId, "UREA", stock or 5000)
    return dm, depotId
end

local function net() local t = 0; for _, m in ipairs(money) do t = t + m.amount end; return t end
local function stock() return dm.depotSystem:getStorageLevel(depotId, "UREA") end
local function order(qty)
    return FDNetworkSyncBridge.sendAction(FDNetworkSyncBridge.ACTION_PRODUCT_ORDER, { depotId, "UREA", UREA_IDX, qty, 1 })
end
local UNIT = 2000   -- one unit: 1000 L at 2.0 a litre

-- ── A. every pallet spawns ────────────────────────────────
group("A", function()
    setup(5000)
    local handled, ok = order(2)
    T.eq("A1 the order is accepted", ok, true)
    T.eq("A2 the price of both units is taken at once, before any pallet exists", net(), -2 * UNIT)
    T.eq("A3 and the stock of both units", stock(), 3000)
    T.eq("A4 two spawns were requested", #pending, 2)
    fire(1); fire(2)
    T.eq("A5 once both spawn the charge stands", net(), -2 * UNIT)
    T.eq("A6 and both pallets are filled", filled, 2)
    T.eq("A7 and the stock stands", stock(), 3000)
    T.eq("A8 nothing was logged", warnings, 0)
    T.eq("A9 the pallets stand 1.5 m apart", positions[2] - positions[1], 1.5)
end)

-- ── B. one pallet fails ───────────────────────────────────
group("B", function()
    setup(5000)
    order(3)
    T.eq("B1 three units are charged up front", net(), -3 * UNIT)
    fire(1)
    fire(2, VehicleLoadingState.ERROR)
    fire(3)
    T.eq("B2 the failed unit gives its price back: two units remain charged", net(), -2 * UNIT)
    T.eq("B3 and its stock: 3000 litres were taken, 1000 come back", stock(), 3000)
    T.eq("B4 the other two pallets are filled", filled, 2)
    T.ok("B5 the failure is logged", warnings > 0)
end)

-- ── C. every pallet fails ─────────────────────────────────
group("C", function()
    setup(5000)
    order(3)
    fire(1, VehicleLoadingState.ERROR); fire(2, VehicleLoadingState.ERROR); fire(3, VehicleLoadingState.ERROR)
    T.eq("C1 nothing is kept of the price", net(), 0)
    T.eq("C2 nor of the stock", stock(), 5000)
    T.eq("C3 no pallet was filled", filled, 0)
end)

-- ── D. the depot holds less than the order ────────────────
group("D", function()
    setup(400)
    order(2)
    T.eq("D1 both units are charged in full, the market covers the rest", net(), -2 * UNIT)
    T.eq("D2 and the 400 stored litres are taken", stock(), 0)
    fire(1, VehicleLoadingState.ERROR)
    T.eq("D3 a failed unit gives back its full price", net(), -UNIT)
    T.eq("D4 but only the stock it took: 200 of the 400 litres", stock(), 200)
    fire(2, VehicleLoadingState.ERROR)
    T.eq("D5 both failed: no money kept", net(), 0)
    T.eq("D6 and the 400 litres are back", stock(), 400)
end)

-- ── E. the quantity is rounded down and clamped ───────────
group("E", function()
    for _, c in ipairs({
        { 2.5, 2 }, { 2.999, 2 }, { 1.0000001, 1 }, { 0.4, 1 }, { 1, 1 }, { 5, 5 }, { 5.5, 5 }, { 7, 5 }, { 100, 5 },
    }) do
        setup(50000)
        order(c[1])
        T.eq("E1 an order for " .. tostring(c[1]) .. " spawns " .. c[2], #pending, c[2])
        T.eq("E2 and is charged for " .. c[2], net(), -c[2] * UNIT)
        T.eq("E3 and takes the stock of " .. c[2], stock(), 50000 - c[2] * 1000)
    end
    setup(5000)
    order(2.5)
    fire(1, VehicleLoadingState.ERROR)
    T.eq("E11 a failed unit of a fractional order is refunded one unit's price", net(), -UNIT)
    T.eq("E12 and one unit's stock", stock(), 4000)
    setup(5000)
    local ok0, r0 = pcall(function() return (dm.depotSystem:orderProduct(depotId, "UREA", UREA_IDX, 0 / 0, 0, 0, 1)) end)
    T.ok("E4 a NaN quantity does not raise", ok0)
    T.eq("E5 and is refused", r0, false)
    T.eq("E6 nothing is charged", #money, 0)
    T.eq("E7 nothing is spawned", #pending, 0)
    local r1 = dm.depotSystem:orderProduct(depotId, "UREA", UREA_IDX, nil, 0, 0, 1)
    T.eq("E8 no quantity is one unit, as before", r1, true)
    T.eq("E9 and one pallet is requested", #pending, 1)
    setup(50000)
    dm.depotSystem:orderProduct(depotId, "UREA", UREA_IDX, math.huge, 0, 0, 1)
    T.eq("E10 an infinite quantity is the largest order", #pending, 5)
end)

-- ── F. a callback that fires twice, and an OK with no vehicle ──
group("F", function()
    setup(5000)
    order(2)
    fire(1, VehicleLoadingState.ERROR)
    fire(1, VehicleLoadingState.ERROR)
    T.eq("F1 a failed unit is refunded once even if its callback fires twice", net(), -UNIT)
    T.eq("F2 and its stock comes back once", stock(), 4000)
    fire(2)
    T.eq("F3 a spawned unit stays charged", net(), -UNIT)

    setup(5000)
    order(1)
    fire(1, VehicleLoadingState.OK, true)
    T.eq("F4 a spawn that reports OK with no vehicle is a failure: refunded", net(), 0)
    T.eq("F5 and the stock is back", stock(), 5000)
    T.eq("F6 and nothing is filled", filled, 0)
end)

-- ── G. who is refunded ────────────────────────────────────
group("G", function()
    setup(5000)
    order(1)
    fire(1, VehicleLoadingState.ERROR)
    local charge, refund = money[1], money[2]
    T.eq("G1 there is one charge and one refund", #money, 2)
    T.eq("G2 the refund is positive", refund and refund.amount, UNIT)
    T.eq("G3 it goes to the ordering farm", refund and refund.farmId, 1)
    T.eq("G4 as the same money type as the charge", refund and refund.moneyType, charge and charge.moneyType)

    setup(5000)
    dm.depotSystem:orderProduct(depotId, "UREA", UREA_IDX, 1, 0, 0, 3)
    fire(1, VehicleLoadingState.ERROR)
    T.eq("G5 an order of farm 3 is refunded to farm 3", money[2] and money[2].farmId, 3)
end)
