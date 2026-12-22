--!load: src/config/Constants.lua, src/config/DepotSettings.lua, src/DepotLogger.lua, src/integrations/DepotProStaffBridge.lua, src/integrations/SoilFertilizerBridge.lua, src/integrations/FDNetworkSyncBridge.lua, src/DepotPricing.lua, src/DepotSystem.lua, src/DepotManager.lua
--
-- FD-T3: a Buy-tab purchase charged for litres it did not fill.
--
-- THE DEFECT THIS PINS (development 72f4024): DepotSystem:buyFillType charged the farm for the
-- REQUESTED litres and took depot stock before it filled (src/DepotSystem.lua:266-278) and never
-- compared the litres the engine applied with the litres asked for. The vehicle search accepted a
-- fill unit by getFillUnitSupportsFillType (:90), true for a unit that holds a DIFFERENT product.
-- addFillUnitFillLevel then returns 0 for that unit (FillUnit.lua:1130, the allowFillType branch
-- and its `return 0`), so the farm paid and the depot lost stock for 0 L delivered. A fill that
-- the trailer mass limit cuts short (FillUnit.lua:1146-1151) was charged in full the same way.
--
-- THE ENTRY POINT is the host path of the Buy tab: FDNetworkSyncBridge.sendAction(ACTION_PURCHASE,
-- {depotId, name, index, litres, farm}) with NetworkSync absent, which runs handlePurchase and the
-- real DepotSystem:buyFillType, as the dialog does (src/ui/DepotDialog.lua:505).
--
-- THE FILL UNIT STAND-IN follows the engine's rules, copied by name and line:
--   getFillUnitSupportsFillType  FillUnit.lua:763   the type is on the unit's list
--   getFillUnitAllowsFillType    FillUnit.lua:798   same type held, or level/capacity <= threshold
--   addFillUnitFillLevel         FillUnit.lua:1130  0 unless allowed; applied delta returned
--
--   A  an empty compatible tank fills and pays the full amount; stock drops by the litres
--   B  a unit that holds 500 L UAN32 and supports UREA: no fill, no charge, no stock change
--   C  the engine applies 400 of 1000 L (mass limit): the farm pays for 400, stock drops by 400
--   D  a nearly empty unit of another product (under the threshold) is overwritten and filled
--   E  stock below the litres bought: stock goes to 0, the farm pays the litres filled
--   F  the engine applies nothing (0): no charge, no stock change, a refusal key
--   G  a farm that cannot pay gets no product: the fill is never called
--   H  the first vehicle holds another product, a second one is compatible: the second is filled
--   I  the ProStaff discount is applied to the litres filled
--   J  the Buy tab's own pre-check (findCompatibleVehicle) skips the mixed unit too
--   K  the engine returns nil: treated as 0, no charge
--   L  the engine reports more than was asked: the charge and the report stop at the request
--   M  the discount is the one of the farm that pays, not of the machine's local player
--   N  the balance check uses the litres the unit can take: 700 buys into 300 L of room

DepotLogger.info    = function() end
DepotLogger.warning = function() end
DepotLogger.error   = function() end
DepotLogger.debug   = function() end

local function group(name, fn)
    local ok, err = pcall(fn)
    if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

-- ── engine stand-ins ─────────────────────────────────────
local UREA_IDX, UAN_IDX = 41, 42
local NAMES = { [UREA_IDX] = "UREA", [UAN_IDX] = "UAN32" }
local THRESHOLD = 0.1          -- FillUnit fillTypeChangeThreshold, a fraction of capacity
local PRICE = 2.0              -- per litre, the fill type's registered price (FillTypeDesc.pricePerLiter)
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
        return { name = NAMES[idx], title = NAMES[idx], pricePerLiter = PRICE, economy = {} }
    end,
}

-- a vehicle with one fill unit, behaving by the engine's rules
local function vehicle(node, held, level, capacity, opts)
    opts = opts or {}
    local v = { typeName = "sprayer", rootNode = node, fills = {}, getAttachedImplements = function() return {} end }
    local fu = { fillType = held or 0, fillLevel = level or 0, capacity = capacity or 3000 }
    v.spec_fillUnit = { fillUnits = { fu } }
    local supported = { [UREA_IDX] = true, [UAN_IDX] = true }
    -- #103: the depot fills only the asking farm's own vehicle; every group here acts as farm 1
    -- unless it says otherwise (group M acts as farm 2).
    function v:getOwnerFarmId() return opts.owner or 1 end
    function v:getFillUnitSupportsFillType(_i, ft) return supported[ft] == true end
    function v:getFillUnitAllowsFillType(i, ft)
        if self:getFillUnitSupportsFillType(i, ft) then
            if ft == fu.fillType then return true end
            return fu.fillLevel / math.max(fu.capacity, 0.0001) <= THRESHOLD
        end
        return false
    end
    function v:getFillUnitFreeCapacity() return fu.capacity - fu.fillLevel end
    function v:addFillUnitFillLevel(_farm, _i, delta, ft)
        self.fills[#self.fills + 1] = { delta = delta, ft = ft }
        if opts.addReturns ~= nil then return opts.addReturns() end
        if delta > 0 and not self:getFillUnitAllowsFillType(1, ft) then return 0 end
        local room = opts.massLimit or math.huge          -- litres the mass limit lets in
        local applied = math.min(delta, room, fu.capacity - fu.fillLevel)
        if fu.fillType ~= ft then fu.fillLevel = 0; fu.fillType = ft end
        fu.fillLevel = fu.fillLevel + applied
        return applied
    end
    v.unit = fu
    return v
end

local money, balance, vehicles
local function setup(discount)
    money, balance = {}, 100000
    vehicles = {}
    g_server = {}
    g_localPlayer = { farmId = 1 }
    g_currentMission = {
        getIsServer = function() return true end,
        vehicleSystem = { vehicles = vehicles },
        addMoney = function(_s, amount, farmId) money[#money + 1] = { amount = amount, farmId = farmId } end,
        proStaffManager = discount and { getFertilizerDiscount = function() return discount end } or nil,
    }
    g_farmManager = { getFarmById = function() return { getBalance = function() return balance end } end }
    FDNetworkSyncBridge.active, FDNetworkSyncBridge._ns = false, nil
    local dm = DepotManager.new()
    dm.settings.seasonalPricing = false
    NODE_POS[900] = { 0, 0 }
    local id = dm.depotSystem:registerDepot()
    dm.depots[id] = { rootNode = 900 }
    g_DepotManager = dm
    return dm, id
end

local function place(v, x) NODE_POS[v.rootNode] = { x or 3, 0 }; vehicles[#vehicles + 1] = v; return v end
local function spent() local t = 0; for _, m in ipairs(money) do t = t - m.amount end; return t end
local function buy(depot, litres)
    return FDNetworkSyncBridge.sendAction(FDNetworkSyncBridge.ACTION_PURCHASE,
        { depot, "UREA", UREA_IDX, litres, 1 })
end

-- ── A ────────────────────────────────────────────────────
group("A", function()
    local dm, id = setup()
    dm.depotSystem:setStorageLevel(id, "UREA", 5000)
    local v = place(vehicle(1))
    local handled, ok, key, litres = buy(id, 1000)
    T.eq("A: handled", handled, true)
    T.eq("A: success", ok, true)
    T.eq("A: litres reported", litres, 1000)
    T.eq("A: vehicle holds 1000 L", v.unit.fillLevel, 1000)
    T.eq("A: farm pays 1000 x price", spent(), 2000)
    T.eq("A: stock down by 1000", dm.depotSystem:getStorageLevel(id, "UREA"), 4000)
end)

-- ── B ────────────────────────────────────────────────────
group("B", function()
    local dm, id = setup()
    dm.depotSystem:setStorageLevel(id, "UREA", 5000)
    local v = place(vehicle(2, UAN_IDX, 500))
    local handled, ok, key, litres = buy(id, 1000)
    T.eq("B: not a success", ok, false)
    T.eq("B: refusal key", key, "fd_depot_no_trailer")
    T.eq("B: farm pays nothing", spent(), 0)
    T.eq("B: stock unchanged", dm.depotSystem:getStorageLevel(id, "UREA"), 5000)
    T.eq("B: the unit still holds the UAN32", v.unit.fillType, UAN_IDX)
    T.eq("B: 500 L left", v.unit.fillLevel, 500)
end)

-- ── C ────────────────────────────────────────────────────
group("C", function()
    local dm, id = setup()
    dm.depotSystem:setStorageLevel(id, "UREA", 5000)
    place(vehicle(3, nil, 0, 3000, { massLimit = 400 }))
    local _, ok, _, litres = buy(id, 1000)
    T.eq("C: success", ok, true)
    T.eq("C: reports the 400 L filled", litres, 400)
    T.eq("C: farm pays for 400 L", spent(), 800)
    T.eq("C: stock down by 400", dm.depotSystem:getStorageLevel(id, "UREA"), 4600)
end)

-- ── D ────────────────────────────────────────────────────
group("D", function()
    local dm, id = setup()
    dm.depotSystem:setStorageLevel(id, "UREA", 5000)
    local v = place(vehicle(4, UAN_IDX, 100))      -- 100 / 3000 = 3.3 percent, under 10 percent
    local _, ok, _, litres = buy(id, 1000)
    T.eq("D: success", ok, true)
    T.eq("D: filled 1000", litres, 1000)
    T.eq("D: the unit now holds UREA", v.unit.fillType, UREA_IDX)
    T.eq("D: farm pays 1000 L", spent(), 2000)
end)

-- ── E ────────────────────────────────────────────────────
group("E", function()
    local dm, id = setup()
    dm.depotSystem:setStorageLevel(id, "UREA", 100)
    place(vehicle(5))
    local _, ok, _, litres = buy(id, 1000)
    T.eq("E: success", ok, true)
    T.eq("E: filled 1000", litres, 1000)
    T.eq("E: stock floors at 0", dm.depotSystem:getStorageLevel(id, "UREA"), 0)
    T.eq("E: farm pays all 1000 L", spent(), 2000)
end)

-- ── F ────────────────────────────────────────────────────
group("F", function()
    local dm, id = setup()
    dm.depotSystem:setStorageLevel(id, "UREA", 5000)
    place(vehicle(6, nil, 0, 3000, { massLimit = 0 }))
    local _, ok, key = buy(id, 1000)
    T.eq("F: not a success", ok, false)
    T.eq("F: refusal key", key, "fd_depot_tank_full")
    T.eq("F: no charge", spent(), 0)
    T.eq("F: stock unchanged", dm.depotSystem:getStorageLevel(id, "UREA"), 5000)
end)

-- ── G ────────────────────────────────────────────────────
group("G", function()
    local dm, id = setup()
    balance = 1999                                   -- 1000 L x 2.0 = 2000
    dm.depotSystem:setStorageLevel(id, "UREA", 5000)
    local v = place(vehicle(7))
    local _, ok, key = buy(id, 1000)
    T.eq("G: not a success", ok, false)
    T.eq("G: no money key", key, "fd_depot_no_money")
    T.eq("G: the fill was never called", #v.fills, 0)
    T.eq("G: no charge", spent(), 0)
end)

-- ── H ────────────────────────────────────────────────────
group("H", function()
    local dm, id = setup()
    local first  = place(vehicle(8, UAN_IDX, 500), 2)
    local second = place(vehicle(9), 4)
    local _, ok = buy(id, 1000)
    T.eq("H: success", ok, true)
    T.eq("H: the mixed unit was not touched", #first.fills, 0)
    T.eq("H: the second vehicle was filled", second.unit.fillLevel, 1000)
end)

-- ── I ────────────────────────────────────────────────────
group("I", function()
    local dm, id = setup(0.9)
    place(vehicle(10, nil, 0, 3000, { massLimit = 500 }))
    local _, ok, _, litres = buy(id, 1000)
    T.eq("I: success", ok, true)
    T.eq("I: litres", litres, 500)
    T.ok("I: 500 L x 2.0 x 0.9 = 900", math.abs(spent() - 900) < 1e-6, tostring(spent()))
end)

-- ── J ────────────────────────────────────────────────────
group("J", function()
    local dm, id = setup()
    place(vehicle(11, UAN_IDX, 500))
    local v, u = dm.depotSystem:findCompatibleVehicle(id, UREA_IDX, false, 1)
    T.eq("J: the dialog pre-check finds no vehicle", v, nil)
    place(vehicle(12), 4)
    v, u = dm.depotSystem:findCompatibleVehicle(id, UREA_IDX, false, 1)
    T.ok("J: an empty tank is found", v ~= nil)
    T.eq("J: unit index", u, 1)
end)

-- ── K ────────────────────────────────────────────────────
group("K", function()
    local dm, id = setup()
    dm.depotSystem:setStorageLevel(id, "UREA", 5000)
    place(vehicle(13, nil, 0, 3000, { addReturns = function() return nil end }))
    local _, ok = buy(id, 1000)
    T.eq("K: not a success", ok, false)
    T.eq("K: no charge", spent(), 0)
    T.eq("K: stock unchanged", dm.depotSystem:getStorageLevel(id, "UREA"), 5000)
end)

-- ── L ────────────────────────────────────────────────────
group("L", function()
    local dm, id = setup()
    dm.depotSystem:setStorageLevel(id, "UREA", 5000)
    place(vehicle(14, nil, 0, 3000, { addReturns = function() return 5000 end }))
    local _, ok, _, litres = buy(id, 1000)
    T.eq("L: success", ok, true)
    T.eq("L: reported litres stop at the request", litres, 1000)
    T.eq("L: charge stops at the request", spent(), 2000)
end)

-- ── M ────────────────────────────────────────────────────
group("M", function()
    local dm, id = setup()
    g_currentMission.proStaffManager = { getFertilizerDiscount = function(_s, farmId)
        if farmId == 2 then return 0.5 end
        return 1.0
    end }
    g_localPlayer = { farmId = 1 }                      -- the machine's player is farm 1
    place(vehicle(15, nil, nil, nil, { owner = 2 }))     -- farm 2's own vehicle
    local ok, _, litres = dm.depotSystem:buyFillType(id, "UREA", UREA_IDX, 1000, 2)
    T.eq("M: success", ok, true)
    T.eq("M: litres", litres, 1000)
    T.ok("M: farm 2 pays 1000 x 2.0 x 0.5 = 1000", math.abs(spent() - 1000) < 1e-6, tostring(spent()))
    T.eq("M: charged to farm 2", money[1] and money[1].farmId, 2)
end)

-- ── N ────────────────────────────────────────────────────
group("N", function()
    local dm, id = setup()
    balance = 700
    place(vehicle(16, UREA_IDX, 2700))                  -- 300 L of room
    local _, ok, _, litres = buy(id, 1000)
    T.eq("N: success", ok, true)
    T.eq("N: 300 L filled", litres, 300)
    T.eq("N: pays 600", spent(), 600)
end)
