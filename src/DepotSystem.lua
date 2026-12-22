-- =========================================================
-- FS25 Fertilizer Depot - Storage & Transaction System
-- =========================================================

---@class DepotSystem
DepotSystem = DepotSystem or {}
local DepotSystem_mt = Class(DepotSystem)

function DepotSystem.new(pricing)
    local self = setmetatable({}, DepotSystem_mt)
    self._pricing   = pricing
    self._depots    = {}   -- [depotId] = depot state table
    self._nextId    = 1
    return self
end

-- ─── Depot Registration ──────────────────────────────────

function DepotSystem:registerDepot()
    local id = self._nextId
    self._nextId = self._nextId + 1
    self._depots[id] = {
        id           = id,
        storageLevel = {},  -- [fillTypeName] = liters
    }
    return id
end

function DepotSystem:unregisterDepot(depotId)
    self._depots[depotId] = nil
end

function DepotSystem:getDepot(depotId)
    return self._depots[depotId]
end

-- ─── Storage Helpers ─────────────────────────────────────

function DepotSystem:getStorageLevel(depotId, fillTypeName)
    local depot = self._depots[depotId]
    if not depot then return 0 end
    return depot.storageLevel[fillTypeName] or 0
end

function DepotSystem:setStorageLevel(depotId, fillTypeName, liters)
    local depot = self._depots[depotId]
    if not depot then return end
    local cap = (g_DepotManager and g_DepotManager.settings.storageCapacity)
                or DepotConstants.STORAGE_CAPACITY
    local clamped = math.max(0, math.min(cap, liters))
    depot.storageLevel[fillTypeName] = clamped
end

-- Returns table: {[fillTypeName] = {current, capacity}} for all known fill types.
function DepotSystem:getStorageInfo(depotId)
    local depot = self._depots[depotId]
    if not depot then return {} end
    local info = {}
    local fillTypes = g_DepotManager and g_DepotManager.sfBridge:getFillTypeList() or {}
    for _, ft in ipairs(fillTypes) do
        info[ft.name] = {
            current  = depot.storageLevel[ft.name] or 0,
            capacity = DepotConstants.STORAGE_CAPACITY,
        }
    end
    return info
end

--- #104: the depot's own entry for a fill type name a client sent, or nil. Only a name in the
--- depot's fill type list is traded (for an order, only a name in its product list), and the
--- index always comes from that entry, never from the request. A refusal is logged so an admin
--- can see it.
---@param fillTypeName any
---@param productsOnly boolean|nil  true for a product order
---@return table|nil  { name, fillTypeIndex, ... }
function DepotSystem:findDepotFillType(fillTypeName, productsOnly)
    local sf = g_DepotManager and g_DepotManager.sfBridge or nil
    if type(fillTypeName) == "string" and sf ~= nil then
        local list = productsOnly and sf:getProductFillTypeList() or sf:getFillTypeList()
        for _, ft in ipairs(list) do
            if ft.name == fillTypeName then return ft end
        end
    end
    DepotLogger.warning("DepotSystem: refused a request for fill type '%s', which is not in the depot's %s list",
        type(fillTypeName) == "string" and fillTypeName:sub(1, 40) or type(fillTypeName),
        productsOnly and "product" or "fill type")
    return nil
end

-- ─── Vehicle Search ──────────────────────────────────────

local VEHICLE_SEARCH_RADIUS_SQ       = 8  * 8   -- 8m: parked trailers/sprayers at depot building
local VEHICLE_UNLOAD_SEARCH_RADIUS_SQ = 15 * 15  -- 15m: spawned pallets near unload zone (may drift after physics)

local function collectVehiclesRecursive(v, list)
    table.insert(list, v)
    local ok, impls = pcall(function() return v:getAttachedImplements() end)
    if ok and impls then
        for _, impl in ipairs(impls) do
            if impl.object then
                collectVehiclesRecursive(impl.object, list)
            end
        end
    end
end

-- Finds a compatible vehicle+fillUnit near a world position (px, pz).
-- forSell=true  → unit currently HAS the fill type loaded.
-- forSell=false → unit can ACCEPT the fill type and has free capacity.
-- "Accept" is getFillUnitAllowsFillType, the check addFillUnitFillLevel itself makes
-- (FillUnit.lua:798, :1130): the unit holds the same type, or is below the type-change
-- threshold. getFillUnitSupportsFillType only says the type is on the unit's list, so a
-- unit holding a different product passed it and then took 0 L.
local function vehicleFillUnitAccepts(veh, fuIdx, fillTypeIndex)
    if veh.getFillUnitAllowsFillType == nil then return false end
    return veh:getFillUnitAllowsFillType(fuIdx, fillTypeIndex)
end

--- #103: whether `veh` belongs to `farmId`. The depot sells and fills the asking farm's own
--- vehicles only; an attached trailer is checked on its own owner, not its tractor's. With no
--- farm, or a vehicle that cannot say who owns it, the answer is no.
local function isOwnedByFarm(veh, farmId)
    if type(farmId) ~= "number" or veh == nil or type(veh.getOwnerFarmId) ~= "function" then return false end
    return veh:getOwnerFarmId() == farmId
end

local function findVehicleNearPosition(px, pz, fillTypeIndex, forSell, radiusSq, farmId)
    if not g_currentMission then return nil, nil end

    local rSq = radiusSq or VEHICLE_SEARCH_RADIUS_SQ
    local vehicleList = g_currentMission.vehicleSystem and g_currentMission.vehicleSystem.vehicles or {}
    local totalVehicles, inRange, rejectType, rejectFull, rejectOwner = 0, 0, 0, 0, 0

    for _, vehicle in ipairs(vehicleList) do
        if vehicle and vehicle.rootNode then
            totalVehicles = totalVehicles + 1
            local vx, _, vz = getWorldTranslation(vehicle.rootNode)
            local dx, dz = vx - px, vz - pz
            local distSq = dx * dx + dz * dz
            if DepotLogger._debug then
                DepotLogger.debug("  vehicle '%s' dist=%.1fm inRange=%s",
                    tostring(vehicle.typeName or "?"), math.sqrt(distSq), tostring(distSq <= rSq))
            end
            if distSq <= rSq then
                inRange = inRange + 1
                local targets = {}
                collectVehiclesRecursive(vehicle, targets)
                for _, veh in ipairs(targets) do
                    local spec = veh.spec_fillUnit
                    local mine = isOwnedByFarm(veh, farmId)
                    if spec and spec.fillUnits and not mine then rejectOwner = rejectOwner + 1 end
                    if spec and spec.fillUnits and mine then
                        for fuIdx, fillUnit in ipairs(spec.fillUnits) do
                            if forSell then
                                if fillUnit.fillType == fillTypeIndex and (fillUnit.fillLevel or 0) > 0 then
                                    return veh, fuIdx
                                end
                            else
                                local accepts = vehicleFillUnitAccepts(veh, fuIdx, fillTypeIndex)
                                local free = accepts and (veh:getFillUnitFreeCapacity(fuIdx) or 0) or 0
                                if DepotLogger._debug then
                                    DepotLogger.debug("    fu[%d] fillType=%s accepts=%s free=%.0f",
                                        fuIdx, tostring(fillUnit.fillType), tostring(accepts), free)
                                end
                                if accepts and free > 0 then
                                    return veh, fuIdx
                                elseif not accepts then
                                    rejectType = rejectType + 1
                                elseif free <= 0 then
                                    rejectFull = rejectFull + 1
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    DepotLogger.debug("Vehicle search failed: origin=(%.0f,%.0f) ftIdx=%s total=%d inRange=%d rejectType=%d rejectFull=%d rejectOwner=%d",
        px, pz, tostring(fillTypeIndex), totalVehicles, inRange, rejectType, rejectFull, rejectOwner)
    return nil, nil
end

-- Single-pass scan: returns {[fillTypeIndex] = {vehicle, unitIndex, fillLevel}} for all
-- fill units that have content AND are within range of any of the depot's search nodes.
-- Used by refreshSellTab to avoid N separate vehicle scans (one per fill type).
-- Only vehicles owned by farmId are listed (#103); with no farm the map is empty.
function DepotSystem:buildNearbyFillMap(depotId, farmId)
    local placeable = g_DepotManager and g_DepotManager.depots[depotId]
    if not placeable or not placeable.rootNode then return {} end
    if not g_currentMission then return {} end

    local positions = {}
    local px, _, pz = getWorldTranslation(placeable.rootNode)
    table.insert(positions, {x = px, z = pz, rSq = VEHICLE_SEARCH_RADIUS_SQ})

    local unloadNode = g_DepotManager.depotUnloadNodes[depotId]
    if unloadNode then
        local ux, _, uz = getWorldTranslation(unloadNode)
        table.insert(positions, {x = ux, z = uz, rSq = VEHICLE_UNLOAD_SEARCH_RADIUS_SQ})
    end

    local spawnNode = g_DepotManager.depotProductSpawnNodes[depotId]
    if spawnNode then
        local sx, _, sz = getWorldTranslation(spawnNode)
        table.insert(positions, {x = sx, z = sz, rSq = VEHICLE_UNLOAD_SEARCH_RADIUS_SQ})
    end

    local result = {}
    local vehicleList = g_currentMission.vehicleSystem and g_currentMission.vehicleSystem.vehicles or {}

    for _, vehicle in ipairs(vehicleList) do
        if vehicle and vehicle.rootNode then
            local vx, _, vz = getWorldTranslation(vehicle.rootNode)
            local inRange = false
            for _, pos in ipairs(positions) do
                local dx, dz = vx - pos.x, vz - pos.z
                if dx * dx + dz * dz <= pos.rSq then
                    inRange = true
                    break
                end
            end
            if inRange then
                local targets = {}
                collectVehiclesRecursive(vehicle, targets)
                for _, veh in ipairs(targets) do
                    local spec = veh.spec_fillUnit
                    if spec and spec.fillUnits and isOwnedByFarm(veh, farmId) then
                        for fuIdx, fillUnit in ipairs(spec.fillUnits) do
                            local ftIdx = fillUnit.fillType
                            if ftIdx and ftIdx > 0 and not result[ftIdx] then
                                local level = fillUnit.fillLevel or 0
                                if level > 0 then
                                    result[ftIdx] = {vehicle = veh, unitIndex = fuIdx, fillLevel = level}
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    return result
end

-- Public wrapper using the depot's root node as search origin. Only a vehicle owned by
-- farmId is found (#103); with no farm nothing is.
function DepotSystem:findCompatibleVehicle(depotId, fillTypeIndex, forSell, farmId)
    local placeable = g_DepotManager and g_DepotManager.depots[depotId]
    if not placeable or not placeable.rootNode then return nil, nil end

    local px, _, pz = getWorldTranslation(placeable.rootNode)
    local v, u = findVehicleNearPosition(px, pz, fillTypeIndex, forSell, nil, farmId)
    if v then return v, u end

    -- Search near unload node (vehicle sell zone)
    local unloadNode = g_DepotManager.depotUnloadNodes[depotId]
    if unloadNode then
        local ux, _, uz = getWorldTranslation(unloadNode)
        local v, u = findVehicleNearPosition(ux, uz, fillTypeIndex, forSell, VEHICLE_UNLOAD_SEARCH_RADIUS_SQ, farmId)
        if v then return v, u end
    end

    -- Search near product spawn node (palletTrigger) — bags/tanks are placed here after purchase.
    -- Use the same larger radius since spawned pallets may drift slightly after physics settles.
    local spawnNode = g_DepotManager.depotProductSpawnNodes[depotId]
    if spawnNode then
        local sx, _, sz = getWorldTranslation(spawnNode)
        return findVehicleNearPosition(sx, sz, fillTypeIndex, forSell, VEHICLE_UNLOAD_SEARCH_RADIUS_SQ, farmId)
    end

    return nil, nil
end

-- ─── Buy Transaction (from Depot dialog, vehicle must be near DEPOT) ─────
-- Returns: success (bool), message key (string), actualLiters (number)
function DepotSystem:buyFillType(depotId, fillTypeName, fillTypeIndex, requestedLiters, farmId)
    if not g_server then return false, "fd_error_server", 0 end

    local depot = self._depots[depotId]
    if not depot then return false, "fd_error_depot", 0 end

    -- #104: only a fill type of the depot's own list is traded, and its index comes from that
    -- list, never from the request (which also guards against SoilFertilizer index drift).
    local depotFillType = self:findDepotFillType(fillTypeName)
    if not depotFillType then return false, "fd_error_server", 0 end
    fillTypeIndex = depotFillType.fillTypeIndex

    local liters = math.max(DepotConstants.MIN_PURCHASE_LITERS,
                   math.min(DepotConstants.MAX_PURCHASE_LITERS, requestedLiters))

    local vehicle, unitIndex = self:findCompatibleVehicle(depotId, fillTypeIndex, false, farmId)
    if not vehicle then return false, "fd_depot_no_trailer", 0 end

    local freeCapacity = vehicle:getFillUnitFreeCapacity(unitIndex)
    if freeCapacity <= 0 then return false, "fd_depot_tank_full", 0 end
    liters = math.min(liters, freeCapacity)

    -- One price per litre, read once, so the charge below cannot differ from the check.
    local unitPrice = self._pricing:getBuyPrice(fillTypeName, farmId)
    local cost = unitPrice * liters

    local farm = g_farmManager and g_farmManager:getFarmById(farmId)
    if not farm then return false, "fd_error_farm", 0 end
    if farm:getBalance() < cost then return false, "fd_depot_no_money", 0 end

    -- Fill first, charge for what went in. The engine returns the litres it applied
    -- (FillUnit.lua:1130, appliedDelta), 0 on every refusal: a different product in the
    -- unit, the trailer mass limit, a full unit.
    local actualFilled = vehicle:addFillUnitFillLevel(farmId, unitIndex, liters, fillTypeIndex,
                                                      ToolType.UNDEFINED, nil)
    actualFilled = math.max(0, math.min(liters, tonumber(actualFilled) or 0))
    DepotLogger.info("Depot fill result: vehicle='%s' fu=%d requested=%.0f filled=%.0f type=%s",
        tostring(vehicle.typeName or "?"), unitIndex, liters, actualFilled, fillTypeName)
    if actualFilled <= 0 then return false, "fd_depot_tank_full", 0 end

    local fromStorage = math.min(actualFilled, depot.storageLevel[fillTypeName] or 0)
    if fromStorage > 0 then
        depot.storageLevel[fillTypeName] = (depot.storageLevel[fillTypeName] or 0) - fromStorage
    end

    g_currentMission:addMoney(-(unitPrice * actualFilled), farmId, MoneyType.PURCHASE_FERTILIZER, true, true)

    return true, "fd_depot_buy_success", actualFilled
end

-- ─── Product Order (bigBag / liquidTank spawn) ───────────
-- Deducts storage, charges farm, spawns one or more physical pallet objects near the depot.
-- Returns: success (bool), message key (string)
function DepotSystem:orderProduct(depotId, fillTypeName, fillTypeIndex, quantity, spawnX, spawnZ, farmId)
    if not g_server then return false, "fd_error_server" end

    local depot = self._depots[depotId]
    if not depot then return false, "fd_error_depot" end

    -- #104: only a product of the depot's own product list is ordered, and its index comes from
    -- that list, never from the request (which also guards against SF drift).
    local product = self:findDepotFillType(fillTypeName, true)
    if not product then return false, "fd_products_no_object" end
    fillTypeIndex = product.fillTypeIndex

    local fillType = g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
    if not fillType or not fillType.palletFilename or fillType.palletFilename == "" then
        return false, "fd_products_no_object"
    end

    -- #105: whole units only. The quantity is rounded down (an order below one unit is one unit,
    -- as before), so the price is for the pallets the loop below really requests.
    local requested = tonumber(quantity) or 1
    if requested ~= requested then return false, "fd_error_server" end
    quantity = math.max(1, math.min(DepotConstants.MAX_PRODUCT_QUANTITY, math.floor(requested)))
    local litresNeeded = quantity * DepotConstants.PRODUCT_LITRES_PER_UNIT

    -- As the Buy tab does (buyFillType): stored litres go first and the market covers
    -- the rest, so an empty depot still fills an order. The price is the same either
    -- way. Tyson's ruling of 2026-10-12; before it, an order larger than the stock was
    -- refused, so a new depot could never sell a bag or a tank.
    local stored = depot.storageLevel[fillTypeName] or 0

    local cost = self._pricing:calculateBuyCost(fillTypeName, litresNeeded, farmId)
    local farm = g_farmManager and g_farmManager:getFarmById(farmId)
    if not farm then return false, "fd_error_farm" end
    if farm:getBalance() < cost then return false, "fd_depot_no_money" end

    local takenFromStock = math.min(litresNeeded, stored)
    depot.storageLevel[fillTypeName] = stored - takenFromStock
    g_currentMission:addMoney(-cost, farmId, MoneyType.PURCHASE_FERTILIZER, true, true)

    -- #105: the price and the stock are taken for every unit up front, as before; a unit whose
    -- pallet does not spawn gives back its own share of both, once.
    local unitCost  = cost / quantity
    local unitStock = takenFromStock / quantity

    -- Spawn objects side by side (1.5m apart along world X)
    local palletFile = fillType.palletFilename
    for i = 1, quantity do
        local offsetX = (i - 1) * 1.5
        local data = VehicleLoadingData.new()
        data:setFilename(palletFile)
        data:setPosition(spawnX + offsetX, nil, spawnZ)  -- nil Y = terrain height auto-resolve
        data:setPropertyState(VehiclePropertyState.OWNED)
        data:setOwnerFarmId(farmId)
        local settled = false
        data:load(function(_, vehicles, state, _)
            if settled then return end
            settled = true
            if state ~= VehicleLoadingState.OK or vehicles == nil or vehicles[1] == nil then
                DepotLogger.warning("Product spawn failed for %s unit %d/%d; its price and stock are given back",
                    fillTypeName, i, quantity)
                g_currentMission:addMoney(unitCost, farmId, MoneyType.PURCHASE_FERTILIZER, true, true)
                self:setStorageLevel(depotId, fillTypeName, (depot.storageLevel[fillTypeName] or 0) + unitStock)
                return
            end
            -- Fill the spawned vehicle to its full capacity.
            -- BigBags pre-fill via XML so addFillUnitFillLevel just tops them off (no-op if already full).
            -- Liquid IBC pallets spawn empty and need an explicit fill.
            -- We pre-deducted PRODUCT_LITRES_PER_UNIT from depot; deduct any extra here so stock
            -- accounting matches the actual fill amount.
            for _, veh in ipairs(vehicles or {}) do
                local spec = veh.spec_fillUnit
                if spec and spec.fillUnits then
                    for fuIdx = 1, #spec.fillUnits do
                        if veh:getFillUnitSupportsFillType(fuIdx, fillTypeIndex) then
                            local cap = veh:getFillUnitCapacity(fuIdx) or 0
                            if cap > 0 then
                                -- Deduct additional stock if the container holds more than the pre-deducted amount
                                local extra = math.max(0, cap - DepotConstants.PRODUCT_LITRES_PER_UNIT)
                                if extra > 0 then
                                    local remaining = math.max(0, depot.storageLevel[fillTypeName] or 0)
                                    local taken = math.min(extra, remaining)
                                    depot.storageLevel[fillTypeName] = remaining - taken
                                    cap = DepotConstants.PRODUCT_LITRES_PER_UNIT + taken
                                end
                                veh:addFillUnitFillLevel(farmId, fuIdx, cap,
                                    fillTypeIndex, ToolType.UNDEFINED, nil)
                                DepotLogger.info("Filled spawned %s: %.0fL %s",
                                    tostring(veh.typeName or "?"), cap, fillTypeName)
                            end
                            break
                        end
                    end
                end
            end
        end)
    end

    DepotLogger.info("Product order: %s ×%d (%.0fL) cost=$%.2f farm=%d",
        fillTypeName, quantity, litresNeeded, cost, farmId)

    return true, "fd_products_ordered"
end

-- ─── Sell Transaction ────────────────────────────────────
-- Returns: success (bool), message key (string), liters sold (number), revenue (number)
function DepotSystem:sellFillType(depotId, fillTypeName, fillTypeIndex, requestedLiters, farmId)
    if not g_server then return false, "fd_error_server", 0, 0 end

    local depot = self._depots[depotId]
    if not depot then return false, "fd_error_depot", 0, 0 end

    -- #104: only a fill type of the depot's own list is traded, and its index comes from that
    -- list, never from the request (which also guards against SoilFertilizer index drift).
    local depotFillType = self:findDepotFillType(fillTypeName)
    if not depotFillType then return false, "fd_error_server", 0, 0 end
    fillTypeIndex = depotFillType.fillTypeIndex

    local vehicle, unitIndex = self:findCompatibleVehicle(depotId, fillTypeIndex, true, farmId)
    if not vehicle then return false, "fd_depot_no_trailer", 0, 0 end

    local available = vehicle:getFillUnitFillLevel(unitIndex)
    if available <= 0 then return false, "fd_depot_tank_empty", 0, 0 end

    local liters = math.min(requestedLiters or available, available)

    local cap = (g_DepotManager and g_DepotManager.settings.storageCapacity)
                or DepotConstants.STORAGE_CAPACITY
    local currentStored = depot.storageLevel[fillTypeName] or 0
    local space = cap - currentStored
    liters = math.min(liters, math.max(0, space))
    if liters <= 0 then return false, "fd_depot_storage_full", 0, 0 end

    local revenue = self._pricing:calculateSellRevenue(fillTypeName, liters)

    vehicle:addFillUnitFillLevel(farmId, unitIndex, -liters, fillTypeIndex,
                                 ToolType.UNDEFINED, nil)

    depot.storageLevel[fillTypeName] = currentStored + liters

    g_currentMission:addMoney(revenue, farmId, MoneyType.HARVEST_INCOME, true, true)

    return true, "fd_depot_sell_success", liters, revenue
end

-- ─── Save / Load ─────────────────────────────────────────

function DepotSystem:saveToXML(xmlFile, depotId, basePath)
    local depot = self._depots[depotId]
    if not depot then return end
    DepotLogger.info("DepotSystem: Saving depot #%d to path '%s'", depotId, basePath)
    local i = 0
    for name, liters in pairs(depot.storageLevel) do
        if liters and liters > 0 then
            local path = basePath .. ".fill(" .. i .. ")"
            xmlFile:setString(path .. "#type", name)
            xmlFile:setFloat(path  .. "#liters", liters)
            DepotLogger.info("DepotSystem: Saved key='%s', name='%s', value=%.0fL", path, name, liters)
            i = i + 1
        end
    end
end

function DepotSystem:loadFromXML(xmlFile, depotId, basePath)
    local depot = self._depots[depotId]
    if not depot then return end
    DepotLogger.info("DepotSystem: Loading depot #%d from path '%s'", depotId, basePath)
    local i = 0
    while true do
        local path = basePath .. ".fill(" .. i .. ")"
        local name = xmlFile:getString(path .. "#type")
        if not name then 
            DepotLogger.info("DepotSystem: No more fill types found at index %d", i)
            break 
        end
        local liters = xmlFile:getFloat(path .. "#liters", 0)
        local cap = (g_DepotManager and g_DepotManager.settings.storageCapacity) or DepotConstants.STORAGE_CAPACITY
        depot.storageLevel[name] = math.max(0, math.min(cap, liters))
        DepotLogger.info("DepotSystem: Loaded key='%s', name='%s', value=%.0fL", path, name, liters)
        i = i + 1
    end
end
