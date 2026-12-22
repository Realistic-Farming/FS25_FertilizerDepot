--!load: src/config/Constants.lua, src/config/DepotSettings.lua, src/DepotLogger.lua, src/integrations/DepotProStaffBridge.lua, src/integrations/SoilFertilizerBridge.lua, src/integrations/FDNetworkSyncBridge.lua, src/DepotPricing.lua, src/DepotSystem.lua, src/DepotManager.lua, src/ui/DepotDialog.lua
--
-- #103: the depot searched for a vehicle near it by distance and fill type and never asked whose
-- vehicle it was. In multiplayer a player standing next to another farm's trailer could sell that
-- farm's load, and was paid for it, or fill that farm's nearly empty trailer at the buyer's cost.
-- The Sell tab listed such a trailer too. The search now takes only vehicles (and attached
-- trailers, each checked on its own) that belong to the asking farm.
--
-- THE ENTRY POINTS are the ones the game uses: the host path of the Sell and Buy actions
-- (FDNetworkSyncBridge.sendAction, which binds the acting farm to the local player's farm and
-- runs the real DepotSystem), the Sell tab's buildNearbyFillMap, and the Buy tab's pre-check
-- findCompatibleVehicle (src/ui/DepotDialog.lua:310, :498).
--
--   A  sell: the farm's own trailer is sold and paid to that farm
--   B  sell: another farm's trailer is refused, untouched and unpaid, whichever comes first in the list
--   C  sell: an unowned vehicle is refused (a strict rule: only the asking farm's own)
--   D  sell: attached trailers are checked one by one (a tractor of mine pulling a foreign trailer)
--   E  buy: only the asking farm's own vehicle is filled; a foreign one is not, and nothing is charged
--   F  the Sell tab list shows only the asking farm's load
--   G  the Buy tab pre-check finds only the asking farm's vehicle
--   H  a vehicle near the product spawn node or the unload node is found for its owner only
--   I  the dialog asks as the local player's farm (Sell tab list, Buy tab pre-check)
--
-- Control: against origin/development 3536db0 this file must FAIL (B, C, D, E, F, G, H) and PASS
-- after the fix.

DepotLogger.info    = function() end
DepotLogger.warning = function() end
DepotLogger.error   = function() end
DepotLogger.debug   = function() end

local function group(name, fn)
    local ok, err = pcall(fn)
    if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

-- ── engine stand-ins (the same rules as FD-T3) ────────────
local UREA_IDX, UAN_IDX = 41, 42
local NAMES = { [UREA_IDX] = "UREA", [UAN_IDX] = "UAN32" }
local THRESHOLD = 0.1
local PRICE = 2.0
local NODE_POS = {}
getWorldTranslation = function(n) local p = NODE_POS[n]; return p[1], 0, p[2] end
ToolType = { UNDEFINED = 1 }
MoneyType = { PURCHASE_FERTILIZER = 1, HARVEST_INCOME = 2 }

g_fillTypeManager = {
    getFillTypeIndexByName = function(_s, name)
        for i, n in pairs(NAMES) do if n == name then return i end end
        return nil
    end,
    getFillTypeNameByIndex = function(_s, idx) return NAMES[idx] end,
    getFillTypeByIndex = function(_s, idx)
        if NAMES[idx] == nil then return nil end
        return { name = NAMES[idx], title = NAMES[idx], economy = { pricePerLiter = PRICE } }
    end,
}

-- a vehicle with one fill unit, an owner, and optionally attached implements
local function vehicle(node, owner, held, level, capacity, implements)
    local v = { typeName = "trailer", rootNode = node, fills = {} }
    v.getAttachedImplements = function()
        local out = {}
        for _, o in ipairs(implements or {}) do out[#out + 1] = { object = o } end
        return out
    end
    local fu = { fillType = held or 0, fillLevel = level or 0, capacity = capacity or 3000 }
    v.spec_fillUnit = { fillUnits = { fu } }
    local supported = { [UREA_IDX] = true, [UAN_IDX] = true }
    function v:getOwnerFarmId() return owner end
    function v:getFillUnitSupportsFillType(_i, ft) return supported[ft] == true end
    function v:getFillUnitAllowsFillType(i, ft)
        if self:getFillUnitSupportsFillType(i, ft) then
            if ft == fu.fillType then return true end
            return fu.fillLevel / math.max(fu.capacity, 0.0001) <= THRESHOLD
        end
        return false
    end
    function v:getFillUnitFreeCapacity() return fu.capacity - fu.fillLevel end
    function v:getFillUnitFillLevel() return fu.fillLevel end
    function v:addFillUnitFillLevel(_farm, _i, delta, ft)
        self.fills[#self.fills + 1] = { delta = delta, ft = ft }
        if delta > 0 and not self:getFillUnitAllowsFillType(1, ft) then return 0 end
        local applied = math.min(delta, fu.capacity - fu.fillLevel)
        if fu.fillType ~= ft then fu.fillLevel = 0; fu.fillType = ft end
        fu.fillLevel = fu.fillLevel + applied
        return applied
    end
    v.unit = fu
    return v
end

local money, vehicles, dm, depotId
local function setup(askingFarm)
    money, vehicles = {}, {}
    g_server = {}
    g_localPlayer = { farmId = askingFarm or 1 }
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

local function place(v, x) NODE_POS[v.rootNode] = { x or 3, 0 }; vehicles[#vehicles + 1] = v; return v end
local function paidTo(farm) local t = 0; for _, m in ipairs(money) do if m.farmId == farm then t = t + m.amount end end; return t end
local function moneyMoves() return #money end
local function sell(litres)
    return FDNetworkSyncBridge.sendAction(FDNetworkSyncBridge.ACTION_SELL, { depotId, "UREA", UREA_IDX, litres, 1 })
end
local function buy(litres)
    return FDNetworkSyncBridge.sendAction(FDNetworkSyncBridge.ACTION_PURCHASE, { depotId, "UREA", UREA_IDX, litres, 1 })
end

-- ── A. the farm's own trailer is sold ─────────────────────
group("A", function()
    setup(1)
    local own = place(vehicle(1, 1, UREA_IDX, 1500))
    local handled, ok, key, soldL, revenue = sell(800)
    T.eq("A1 handled", handled, true)
    T.eq("A2 the sale succeeds", ok, true)
    T.eq("A3 800 litres leave the trailer", own.unit.fillLevel, 700)
    T.eq("A4 and arrive in the depot's stock", dm.depotSystem:getStorageLevel(depotId, "UREA"), 800)
    T.ok("A5 the asking farm is paid", paidTo(1) > 0)
    T.eq("A6 nobody else is paid", paidTo(2), 0)
    setup(2)
    local own2 = place(vehicle(1, 2, UREA_IDX, 1000))
    local _, ok2 = sell(1000)
    T.eq("A7 farm 2 sells its own trailer", ok2, true)
    T.eq("A8 and farm 2 is the one paid", paidTo(2) > 0 and paidTo(1) == 0, true)
    T.eq("A9 farm 2's trailer is empty", own2.unit.fillLevel, 0)
end)

-- ── B. another farm's trailer is not sold ─────────────────
group("B", function()
    setup(1)
    local foreign = place(vehicle(1, 2, UREA_IDX, 1500))
    local handled, ok, key = sell(800)
    T.eq("B1 handled", handled, true)
    T.eq("B2 the sale is refused", ok, false)
    T.eq("B3 with the no-trailer key", key, "fd_depot_no_trailer")
    T.eq("B4 the other farm's load is untouched", foreign.unit.fillLevel, 1500)
    T.eq("B5 and its trailer was never asked to drain", #foreign.fills, 0)
    T.eq("B6 nobody is paid", moneyMoves(), 0)
    T.eq("B7 the depot stock did not grow", dm.depotSystem:getStorageLevel(depotId, "UREA"), 0)

    -- the foreign trailer is first in the list, the farm's own second: the farm's own is sold
    setup(1)
    local f1 = place(vehicle(1, 2, UREA_IDX, 1500))
    local o1 = place(vehicle(2, 1, UREA_IDX, 900))
    local _, ok1 = sell(900)
    T.eq("B8 foreign first, own second: the sale succeeds", ok1, true)
    T.eq("B9 the own trailer is drained", o1.unit.fillLevel, 0)
    T.eq("B10 the foreign trailer is untouched", f1.unit.fillLevel, 1500)
    T.eq("B11 only the asking farm is paid", paidTo(1) > 0 and paidTo(2) == 0, true)

    -- the other way round
    setup(1)
    local o2 = place(vehicle(1, 1, UREA_IDX, 900))
    local f2 = place(vehicle(2, 2, UREA_IDX, 1500))
    sell(900)
    T.eq("B12 own first, foreign second: the own is drained", o2.unit.fillLevel, 0)
    T.eq("B13 and the foreign one is untouched", f2.unit.fillLevel, 1500)

    -- the claimed farm in the request (slot 5) is never what decides
    setup(1)
    local f3 = place(vehicle(1, 2, UREA_IDX, 1500))
    local handled3, ok3 = FDNetworkSyncBridge.sendAction(FDNetworkSyncBridge.ACTION_SELL,
        { depotId, "UREA", UREA_IDX, 800, 2 })
    T.eq("B14 a request that claims to be farm 2 does not unlock farm 2's trailer", ok3, false)
    T.eq("B15 and it stays full", f3.unit.fillLevel, 1500)
end)

-- ── C. an unowned vehicle is refused ──────────────────────
group("C", function()
    for _, owner in ipairs({ 0, false }) do
        setup(1)
        local v = place(vehicle(1, owner or nil, UREA_IDX, 1500))
        local _, ok = sell(800)
        T.eq("C1 a vehicle with owner " .. tostring(owner) .. " is not sold", ok, false)
        T.eq("C2 and keeps its load", v.unit.fillLevel, 1500)
    end
    setup(1)
    local nogetter = place(vehicle(1, 1, UREA_IDX, 1500))
    nogetter.getOwnerFarmId = nil
    local _, okn = sell(800)
    T.eq("C3 a vehicle that cannot say who owns it is not sold", okn, false)
end)

-- ── D. attached trailers count one by one ─────────────────
group("D", function()
    setup(1)
    local foreignTrailer = vehicle(3, 2, UREA_IDX, 1500)
    local myTractor = place(vehicle(1, 1, 0, 0, 100, { foreignTrailer }))
    NODE_POS[3] = { 3, 0 }
    local _, ok = sell(800)
    T.eq("D1 my tractor pulling another farm's trailer: the trailer is not sold", ok, false)
    T.eq("D2 and keeps its load", foreignTrailer.unit.fillLevel, 1500)

    setup(1)
    local myTrailer = vehicle(3, 1, UREA_IDX, 1200)
    local theirTractor = place(vehicle(1, 2, 0, 0, 100, { myTrailer }))
    NODE_POS[3] = { 3, 0 }
    local _, ok2 = sell(1200)
    T.eq("D3 another farm's tractor pulling my trailer: my trailer is sold", ok2, true)
    T.eq("D4 and is drained", myTrailer.unit.fillLevel, 0)
    T.eq("D5 and I am paid", paidTo(1) > 0, true)
end)

-- ── E. a purchase fills only the asking farm's vehicle ────
group("E", function()
    setup(1)
    dm.depotSystem:setStorageLevel(depotId, "UREA", 5000)
    local foreign = place(vehicle(1, 2))
    local handled, ok, key = buy(1000)
    T.eq("E1 a foreign empty trailer is not filled", ok, false)
    T.eq("E2 with the no-trailer key", key, "fd_depot_no_trailer")
    T.eq("E3 it was never asked to take anything", #foreign.fills, 0)
    T.eq("E4 nobody is charged", moneyMoves(), 0)
    T.eq("E5 the depot stock is unchanged", dm.depotSystem:getStorageLevel(depotId, "UREA"), 5000)

    setup(1)
    dm.depotSystem:setStorageLevel(depotId, "UREA", 5000)
    local f2 = place(vehicle(1, 2))
    local o2 = place(vehicle(2, 1))
    local _, ok2 = buy(1000)
    T.eq("E6 foreign first, own second: the purchase succeeds", ok2, true)
    T.eq("E7 the own vehicle is filled", o2.unit.fillLevel, 1000)
    T.eq("E8 the foreign one is not", f2.unit.fillLevel, 0)
    T.eq("E9 the buyer pays and nobody else", paidTo(1) < 0 and paidTo(2) == 0, true)

    setup(1)
    dm.depotSystem:setStorageLevel(depotId, "UREA", 5000)
    local own = place(vehicle(1, 1))
    local _, ok3 = buy(1000)
    T.eq("E10 the own empty trailer is filled as before", ok3, true)
    T.eq("E11 with the litres asked for", own.unit.fillLevel, 1000)
end)

-- ── F. the Sell tab lists only the asking farm's load ─────
group("F", function()
    setup(1)
    place(vehicle(1, 2, UREA_IDX, 1500))
    local map = dm.depotSystem:buildNearbyFillMap(depotId, 1)
    T.eq("F1 another farm's load is not listed", map[UREA_IDX], nil)

    setup(1)
    local f = place(vehicle(1, 2, UREA_IDX, 1500))
    local o = place(vehicle(2, 1, UREA_IDX, 700))
    local m2 = dm.depotSystem:buildNearbyFillMap(depotId, 1)
    T.ok("F2 the own load is listed", m2[UREA_IDX] ~= nil)
    T.eq("F3 with the litres of the own trailer, not the foreign one", m2[UREA_IDX] and m2[UREA_IDX].fillLevel, 700)
    T.eq("F4 and the own vehicle is the one named", m2[UREA_IDX] and m2[UREA_IDX].vehicle, o)

    setup(1)
    place(vehicle(1, 1, UREA_IDX, 700))
    local m3 = dm.depotSystem:buildNearbyFillMap(depotId, nil)
    T.eq("F5 with no asking farm the list is empty", next(m3), nil)
    local m4 = dm.depotSystem:buildNearbyFillMap(depotId, 2)
    T.eq("F6 the other farm sees nothing of it", m4[UREA_IDX], nil)

    -- an attached trailer is listed by its own owner, not its tractor's
    setup(1)
    local foreignTrailer = vehicle(3, 2, UREA_IDX, 1500)
    place(vehicle(1, 1, 0, 0, 100, { foreignTrailer }))
    local m5 = dm.depotSystem:buildNearbyFillMap(depotId, 1)
    T.eq("F7 my tractor pulling another farm's loaded trailer: the trailer is not listed", m5[UREA_IDX], nil)
    setup(1)
    local myTrailer = vehicle(3, 1, UREA_IDX, 1200)
    place(vehicle(1, 2, 0, 0, 100, { myTrailer }))
    local m6 = dm.depotSystem:buildNearbyFillMap(depotId, 1)
    T.eq("F8 another farm's tractor pulling my trailer: it is listed", m6[UREA_IDX] and m6[UREA_IDX].vehicle, myTrailer)
end)

-- ── G. the Buy tab pre-check ──────────────────────────────
group("G", function()
    setup(1)
    place(vehicle(1, 2))
    local v, u = dm.depotSystem:findCompatibleVehicle(depotId, UREA_IDX, false, 1)
    T.eq("G1 a foreign trailer is not found for the buy", v, nil)

    setup(1)
    place(vehicle(1, 2))
    local own = place(vehicle(2, 1))
    local v2, u2 = dm.depotSystem:findCompatibleVehicle(depotId, UREA_IDX, false, 1)
    T.eq("G2 the own trailer is found", v2, own)
    T.eq("G3 with its unit index", u2, 1)

    setup(1)
    place(vehicle(1, 1))
    local v3 = dm.depotSystem:findCompatibleVehicle(depotId, UREA_IDX, false, nil)
    T.eq("G4 with no asking farm nothing is found", v3, nil)

    setup(1)
    place(vehicle(1, 1, UREA_IDX, 800))
    local v4 = dm.depotSystem:findCompatibleVehicle(depotId, UREA_IDX, true, 2)
    T.eq("G5 for a sale, farm 2 does not find farm 1's load", v4, nil)
    local v5 = dm.depotSystem:findCompatibleVehicle(depotId, UREA_IDX, true, 1)
    T.ok("G6 and farm 1 does", v5 ~= nil)

    setup(1)
    place(vehicle(1, nil, UREA_IDX, 800))
    T.eq("G7 an unowned vehicle is not found for no farm either",
        dm.depotSystem:findCompatibleVehicle(depotId, UREA_IDX, true, nil), nil)
end)

-- ── H. a pallet near the product spawn node ───────────────
group("H", function()
    setup(1)
    NODE_POS[901] = { 12, 0 }                    -- 12 m from the depot root, beyond its 8 m radius
    dm.depotProductSpawnNodes[depotId] = 901
    local foreignPallet = place(vehicle(5, 2, UREA_IDX, 500), 12)
    local ownPallet     = place(vehicle(6, 1, UREA_IDX, 500), 13)
    local v = dm.depotSystem:findCompatibleVehicle(depotId, UREA_IDX, true, 1)
    T.eq("H1 at the spawn node the own pallet is found", v, ownPallet)
    setup(1)
    NODE_POS[901] = { 12, 0 }
    dm.depotProductSpawnNodes[depotId] = 901
    place(vehicle(5, 2, UREA_IDX, 500), 12)
    local v2 = dm.depotSystem:findCompatibleVehicle(depotId, UREA_IDX, true, 1)
    T.eq("H2 a foreign pallet there is not found", v2, nil)

    -- the unload node has its own search
    setup(1)
    NODE_POS[902] = { 12, 0 }
    dm.depotUnloadNodes[depotId] = 902
    place(vehicle(5, 2, UREA_IDX, 500), 12)
    local ownAtUnload = place(vehicle(6, 1, UREA_IDX, 500), 13)
    local v3 = dm.depotSystem:findCompatibleVehicle(depotId, UREA_IDX, true, 1)
    T.eq("H3 at the unload node the own vehicle is found", v3, ownAtUnload)
    setup(1)
    NODE_POS[902] = { 12, 0 }
    dm.depotUnloadNodes[depotId] = 902
    place(vehicle(5, 2, UREA_IDX, 500), 12)
    T.eq("H4 a foreign vehicle there is not found",
        dm.depotSystem:findCompatibleVehicle(depotId, UREA_IDX, true, 1), nil)
end)

-- ── I. the dialog asks as the local player's farm ─────────
group("I", function()
    setup(1)
    local seen = {}
    g_DepotManager = { depotSystem = {
        buildNearbyFillMap = function(_self, _depot, farm) seen.mapFarm = farm; seen.mapCalled = true; return {} end,
        findCompatibleVehicle = function(_self, _depot, _ft, forSell, farm)
            seen.checkFarm = farm; seen.forSell = forSell; seen.checkCalled = true
            return nil, nil
        end,
    } }
    local function dlg()
        return setmetatable({
            depotId = 7, orderAmount = 1000,
            selectedFillType = { name = "UREA", fillTypeIndex = UREA_IDX, displayName = "Urea" },
            fillTypes = { { name = "UREA", fillTypeIndex = UREA_IDX } },
            statusText = { setText = function() end },
        }, { __index = DepotDialog })
    end
    g_localPlayer = { farmId = 3 }
    pcall(function() dlg():refreshSellTab() end)
    T.eq("I1 the Sell tab asks for the local player's farm", seen.mapFarm, 3)
    seen = {}
    pcall(function() dlg():onConfirmOrder() end)
    T.eq("I2 the Buy tab pre-check asks as the local player's farm", seen.checkFarm, 3)
    T.eq("I3 and it is a buy search", seen.forSell, false)
    g_localPlayer = nil
    seen = {}
    pcall(function() dlg():refreshSellTab() end)
    T.eq("I4 with no local player the Sell tab did ask", seen.mapCalled, true)
    T.eq("I5 and for no farm", seen.mapFarm, nil)
    seen = {}
    pcall(function() dlg():onConfirmOrder() end)
    T.eq("I6 with no local player the Buy pre-check keeps its farm 1 fallback", seen.checkFarm, 1)
end)
