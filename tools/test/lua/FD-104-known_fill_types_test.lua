--!load: src/config/Constants.lua, src/config/DepotSettings.lua, src/DepotLogger.lua, src/integrations/DepotProStaffBridge.lua, src/integrations/SoilFertilizerBridge.lua, src/integrations/FDNetworkSyncBridge.lua, src/DepotPricing.lua, src/DepotSystem.lua, src/DepotManager.lua
--
-- #104: the purchase, sale and product order actions take a fill type name and index from the
-- client. For a name outside the depot's list the depot kept the index the client sent, so any
-- fill type the engine knows could be bought or sold at the 1.00 fallback price, whatever it is
-- worth, and every made-up name added a permanent storage entry to the depot, which goes into
-- the save and into every state snapshot.
--
-- The rule now: only a name in the depot's fill type list is traded (a product order: only a
-- name in its product list), and the index always comes from that list, never from the request.
-- A refused request changes nothing: no money, no stock, no storage entry, no fill.
--
-- THE ENTRY POINTS are the ones the game uses: the host path of the Buy, Sell and Order actions
-- (FDNetworkSyncBridge.sendAction, which binds the acting farm to the local player's farm and runs
-- the real DepotSystem), and DepotSystem called directly with odd arguments.
--
--   A  a listed name still buys and sells, the index taken from the name
--   B  buy: a name outside the list is refused, whatever index it claims
--   C  sell: the same, including a real type that is not the depot's (WATER in the trailer)
--   D  made-up names leave no storage entry, however many are sent
--   E  order: only a product-list name; the index is taken from the name
--   F  odd arguments (no name, a number, an empty name) are refused, not raised
--   A also holds that a listed name with no physical product (UAN32) still buys and sells,
--   and that every refusal is logged while a normal trade logs nothing.
--
-- Control: against origin/development 1df5b84 this file must FAIL (B, C, D, E, F) and PASS after.

DepotLogger.info    = function() end
local warnings = 0
DepotLogger.warning = function() warnings = warnings + 1 end
DepotLogger.error   = function() end
DepotLogger.debug   = function() end

local function group(name, fn)
    local ok, err = pcall(fn)
    if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

-- ── engine stand-ins (as FD-103) ──────────────────────────
local UREA_IDX, UAN_IDX, WATER_IDX = 41, 42, 99
-- WATER is a real engine fill type that is not one of the depot's products
local NAMES = { [UREA_IDX] = "UREA", [UAN_IDX] = "UAN32", [WATER_IDX] = "WATER" }
local PALLET = { [UREA_IDX] = "pallets/bigBag_urea.xml" }      -- only urea has a physical product
local PRICE = 2.0
local NODE_POS = {}
getWorldTranslation = function(n) local p = NODE_POS[n]; return p[1], 0, p[2] end
ToolType = { UNDEFINED = 1 }
MoneyType = { PURCHASE_FERTILIZER = 1, HARVEST_INCOME = 2 }
VehiclePropertyState = { OWNED = 1 }
VehicleLoadingState = { OK = 1 }
local spawned = 0
VehicleLoadingData = { new = function()
    return {
        setFilename = function() end, setPosition = function() end, setPropertyState = function() end,
        setOwnerFarmId = function() end, load = function() spawned = spawned + 1 end,
    }
end }

g_fillTypeManager = {
    getFillTypeIndexByName = function(_s, name)
        for i, n in pairs(NAMES) do if n == name then return i end end
        return nil
    end,
    getFillTypeNameByIndex = function(_s, idx) return NAMES[idx] end,
    getFillTypeByIndex = function(_s, idx)
        if NAMES[idx] == nil then return nil end
        return { name = NAMES[idx], title = NAMES[idx], palletFilename = PALLET[idx], pricePerLiter = PRICE, economy = {} }
    end,
}

local function vehicle(node, held, level, capacity)
    local v = { typeName = "trailer", rootNode = node, fills = {}, getAttachedImplements = function() return {} end }
    local fu = { fillType = held or 0, fillLevel = level or 0, capacity = capacity or 3000 }
    v.spec_fillUnit = { fillUnits = { fu } }
    function v:getOwnerFarmId() return 1 end
    function v:getFillUnitSupportsFillType() return true end
    function v:getFillUnitAllowsFillType(_i, ft) return ft == fu.fillType or fu.fillLevel == 0 end
    function v:getFillUnitFreeCapacity() return fu.capacity - fu.fillLevel end
    function v:getFillUnitFillLevel() return fu.fillLevel end
    function v:addFillUnitFillLevel(_farm, _i, delta, ft)
        self.fills[#self.fills + 1] = { delta = delta, ft = ft }
        local applied = math.min(delta, fu.capacity - fu.fillLevel)
        if fu.fillType ~= ft then fu.fillLevel = 0; fu.fillType = ft end
        fu.fillLevel = fu.fillLevel + applied
        return applied
    end
    v.unit = fu
    return v
end

local money, vehicles, dm, depotId
local function setup()
    money, vehicles, spawned, warnings = {}, {}, 0, 0
    g_server = {}
    g_localPlayer = { farmId = 1 }
    g_currentMission = {
        getIsServer = function() return true end,
        vehicleSystem = { vehicles = vehicles },
        addMoney = function(_s, amount, farmId) money[#money + 1] = { amount = amount, farmId = farmId } end,
    }
    g_farmManager = { getFarmById = function() return { getBalance = function() return 100000 end } end }
    FDNetworkSyncBridge.active, FDNetworkSyncBridge._ns = false, nil
    dm = DepotManager.new()
    dm.settings.seasonalPricing = false
    NODE_POS[900] = { 0, 0 }
    depotId = dm.depotSystem:registerDepot()
    dm.depots[depotId] = { rootNode = 900 }
    g_DepotManager = dm
    return dm, depotId
end

local function place(v) NODE_POS[v.rootNode] = { 3, 0 }; vehicles[#vehicles + 1] = v; return v end
local function net() local t = 0; for _, m in ipairs(money) do t = t + m.amount end; return t end
local function storageKeys()
    local n = 0
    for _ in pairs(dm.depotSystem:getDepot(depotId).storageLevel) do n = n + 1 end
    return n
end
local function buy(name, idx, litres)
    return FDNetworkSyncBridge.sendAction(FDNetworkSyncBridge.ACTION_PURCHASE, { depotId, name, idx, litres or 500, 1 })
end
local function sell(name, idx, litres)
    return FDNetworkSyncBridge.sendAction(FDNetworkSyncBridge.ACTION_SELL, { depotId, name, idx, litres or 500, 1 })
end
local function order(name, idx, qty)
    return FDNetworkSyncBridge.sendAction(FDNetworkSyncBridge.ACTION_PRODUCT_ORDER, { depotId, name, idx, qty or 1, 1 })
end

-- ── A. a listed name still trades, the index from the name ─
group("A", function()
    setup()
    dm.depotSystem:setStorageLevel(depotId, "UREA", 5000)
    local v = place(vehicle(1))
    local _, ok = buy("UREA", UREA_IDX, 500)
    T.eq("A1 a listed name buys", ok, true)
    T.eq("A2 the trailer holds the litres", v.unit.fillLevel, 500)
    T.eq("A3 as urea", v.unit.fillType, UREA_IDX)
    T.eq("A4 and the farm pays the price per litre", net(), -1000)

    setup()
    dm.depotSystem:setStorageLevel(depotId, "UREA", 5000)
    local v2 = place(vehicle(1))
    local _, ok2 = buy("UREA", UAN_IDX, 500)
    T.eq("A5 a wrong index is ignored: the purchase succeeds", ok2, true)
    T.eq("A6 and the fill is the type of the NAME", v2.unit.fillType, UREA_IDX)

    setup()
    local v3 = place(vehicle(1, UREA_IDX, 800))
    local _, ok3 = sell("UREA", 12345, 800)
    T.eq("A7 a listed name sells whatever index it claims", ok3, true)
    T.eq("A8 and the trailer is drained", v3.unit.fillLevel, 0)
    T.eq("A9 and the farm is paid", net() > 0, true)
    T.eq("A10 and the stock is under the name", dm.depotSystem:getStorageLevel(depotId, "UREA"), 800)
    T.eq("A11 a normal trade logs nothing", warnings, 0)

    -- a listed name that has no physical product (no pallet) trades through the Buy and Sell tabs
    setup()
    dm.depotSystem:setStorageLevel(depotId, "UAN32", 5000)
    local v4 = place(vehicle(1))
    local _, ok4 = buy("UAN32", UAN_IDX, 500)
    T.eq("A12 a listed name with no pallet buys", ok4, true)
    T.eq("A13 as UAN32", v4.unit.fillType, UAN_IDX)
    setup()
    local v5 = place(vehicle(1, UAN_IDX, 600))
    local _, ok5 = sell("UAN32", UAN_IDX, 600)
    T.eq("A14 and sells", ok5, true)
    T.eq("A15 draining the trailer", v5.unit.fillLevel, 0)
end)

-- ── B. buy: a name outside the list is refused ────────────
group("B", function()
    for _, c in ipairs({
        { "MADE_UP",  UREA_IDX },   -- a real index for a name that is not the depot's
        { "MADE_UP",  WATER_IDX },
        { "MADE_UP",  0 },
        { "MADE_UP",  -1 },
        { "WATER",    WATER_IDX },  -- a real engine type, not the depot's
        { "urea",     UREA_IDX },   -- the wrong case is a different name
        { "UREA ",    UREA_IDX },
    }) do
        setup()
        dm.depotSystem:setStorageLevel(depotId, "UREA", 5000)
        local v = place(vehicle(1))
        local keys = storageKeys()
        local handled, ok, key = buy(c[1], c[2], 500)
        T.eq("B1 buy '" .. c[1] .. "' with index " .. tostring(c[2]) .. " is refused", ok, false)
        T.eq("B2 the trailer was never asked to take anything", #v.fills, 0)
        T.eq("B3 nobody is charged", #money, 0)
        T.eq("B4 no storage entry appears", storageKeys(), keys)
        T.eq("B5 urea stock is unchanged", dm.depotSystem:getStorageLevel(depotId, "UREA"), 5000)
        T.ok("B6 the refusal is logged", warnings > 0)
    end
end)

-- ── C. sell: the same, including a real type that is not the depot's ──
group("C", function()
    setup()
    local water = place(vehicle(1, WATER_IDX, 2000))
    local keys = storageKeys()
    local _, ok, key = sell("WATER", WATER_IDX, 2000)
    T.eq("C1 selling water (a real fill type, not a depot product) is refused", ok, false)
    T.eq("C2 the trailer keeps its water", water.unit.fillLevel, 2000)
    T.eq("C3 nobody is paid", #money, 0)
    T.eq("C4 no storage entry for it", storageKeys(), keys)
    T.ok("C4w and the refusal is logged", warnings > 0)

    setup()
    local v = place(vehicle(1, UREA_IDX, 800))
    local _, ok2 = sell("MADE_UP", UREA_IDX, 800)
    T.eq("C5 a made-up name over a real urea load is refused", ok2, false)
    T.eq("C6 the load is untouched", v.unit.fillLevel, 800)
    T.eq("C7 nobody is paid", #money, 0)
    T.eq("C8 and the depot gained no stock", dm.depotSystem:getStorageLevel(depotId, "UREA"), 0)
end)

-- ── D. made-up names leave no trace ───────────────────────
group("D", function()
    setup()
    local v = place(vehicle(1, UREA_IDX, 3000))
    local before = storageKeys()
    for i = 1, 25 do
        sell("MADE_UP_" .. i, UREA_IDX, 100)
        buy("MADE_UP_" .. i, UREA_IDX, 100)
        order("MADE_UP_" .. i, UREA_IDX, 1)
    end
    T.eq("D1 twenty five made-up names add no storage entry", storageKeys(), before)
    T.eq("D2 and move no money", #money, 0)
    T.eq("D3 and nothing is spawned", spawned, 0)
    T.eq("D4 and the trailer is untouched", v.unit.fillLevel, 3000)
end)

-- ── E. order: only a product name; the index from the name ─
group("E", function()
    setup()
    dm.depotSystem:setStorageLevel(depotId, "UREA", 5000)
    local _, ok, key = order("MADE_UP", UREA_IDX, 1)
    T.eq("E1 a made-up name with a pallet type's index is refused", ok, false)
    T.eq("E2 with the no-object key", key, "fd_products_no_object")
    T.eq("E3 nobody is charged", #money, 0)
    T.eq("E4 nothing is spawned", spawned, 0)
    T.eq("E5 the stock is unchanged", dm.depotSystem:getStorageLevel(depotId, "UREA"), 5000)
    T.ok("E5w and the refusal is logged", warnings > 0)

    setup()
    local _, ok2, key2 = order("UAN32", UREA_IDX, 1)
    T.eq("E6 a listed name with no pallet, sent with a pallet type's index, is refused", ok2, false)
    T.eq("E7 nobody is charged", #money, 0)

    setup()
    dm.depotSystem:setStorageLevel(depotId, "UREA", 5000)
    local _, ok3 = order("UREA", UREA_IDX, 1)
    T.eq("E8 a product name orders as before", ok3, true)
    T.eq("E9 and is charged", net() < 0, true)
    T.eq("E10 and a pallet is spawned", spawned, 1)

    setup()
    dm.depotSystem:setStorageLevel(depotId, "UREA", 5000)
    local _, ok4 = order("UREA", UAN_IDX, 1)
    T.eq("E11 the index is taken from the name: urea with another index orders urea", ok4, true)
    T.eq("E12 and a pallet is spawned", spawned, 1)
end)

-- ── F. odd arguments are refused, not raised ──────────────
group("F", function()
    setup()
    dm.depotSystem:setStorageLevel(depotId, "UREA", 5000)
    local v = place(vehicle(1, UREA_IDX, 800))
    for i, name in ipairs({ "", 7, true, {} }) do
        local okc, ok1 = pcall(function() return (dm.depotSystem:buyFillType(depotId, name, UREA_IDX, 100, 1)) end)
        T.ok("F1." .. i .. " buy with name " .. tostring(name) .. " does not raise", okc)
        T.eq("F2." .. i .. " and is refused", ok1, false)
        local oks, ok2 = pcall(function() return (dm.depotSystem:sellFillType(depotId, name, UREA_IDX, 100, 1)) end)
        T.ok("F3." .. i .. " sell does not raise", oks)
        T.eq("F4." .. i .. " and is refused", ok2, false)
        local oko, ok3 = pcall(function() return (dm.depotSystem:orderProduct(depotId, name, UREA_IDX, 1, 0, 0, 1)) end)
        T.ok("F5." .. i .. " order does not raise", oko)
        T.eq("F6." .. i .. " and is refused", ok3, false)
    end
    local okn, ok4 = pcall(function() return (dm.depotSystem:buyFillType(depotId, nil, UREA_IDX, 100, 1)) end)
    T.ok("F7 a nil name does not raise", okn)
    T.eq("F8 and is refused", ok4, false)
    T.eq("F9 the load is untouched", v.unit.fillLevel, 800)
    T.eq("F10 nobody moved money", #money, 0)
end)
