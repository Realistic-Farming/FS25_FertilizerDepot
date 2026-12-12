--!load: src/config/Constants.lua, src/config/DepotSettings.lua, src/DepotLogger.lua, src/integrations/DepotProStaffBridge.lua, src/integrations/SoilFertilizerBridge.lua, src/integrations/FDNetworkSyncBridge.lua, src/DepotPricing.lua, src/DepotSystem.lua, src/DepotManager.lua
--
-- FD-T1: the drive-up sell prompt never fires.
--
-- THE DEFECT THIS PINS (development 72f4024): DepotManager:_checkDepotVehicles read
-- g_currentMission.controlledVehicle (src/DepotManager.lua:314). FS25 never assigns that
-- field (it is a FS22 name; no script of the decompiled engine sets it). The vehicle the local
-- player sits in is g_localPlayer:getCurrentVehicle() (dataS/scripts/triggers/LoadTrigger.lua:321).
-- So cv was always nil, the function returned early and the "Sell N L of X to depot for Y?"
-- prompt could not show.
--
-- THE ENTRY POINT is DepotManager:update(dt), which main.lua calls every frame
-- (src/main.lua:138). dt = 600 crosses its 500 ms throttle.
--
--   A  a player in a vehicle holding UREA, parked at the unload node: the prompt shows once
--      with the litres and the product name; the farm and depot ride in the pending sale
--   B  the vehicle is 9 m away (the radius is 8 m): no prompt
--   C  the sprayer is attached to the tractor the player sits in: the attached tank is found
--   D  the player is on foot (getCurrentVehicle returns nil): no prompt, no error
--   E  no local player at all (dedicated server): no prompt, no error
--   F  a vehicle holding nothing the depot trades: no prompt
--   G  "Yes" sends the sale for the depot, product and litres through the host path
--   H  leaving the zone and coming back after the cooldown prompts again; staying does not repeat
--   I  inside the 5 s cooldown after an answered prompt, no new prompt
--   J  a unit of UREA with 0 L in it: no prompt

DepotLogger.info    = function() end
DepotLogger.warning = function() end
DepotLogger.error   = function() end
DepotLogger.debug   = function() end

local function group(name, fn)
    local ok, err = pcall(fn)
    if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

-- ── engine stand-ins ─────────────────────────────────────
local UREA_IDX, WATER_IDX = 41, 7
local NAMES = { [UREA_IDX] = "UREA", [WATER_IDX] = "WATER" }
local NODE_POS = {}            -- node id -> {x, z}
local function node(id, x, z) NODE_POS[id] = { x, z }; return id end
getWorldTranslation = function(n)
    local p = NODE_POS[n]
    if p == nil then error("bad node " .. tostring(n)) end
    return p[1], 0, p[2]
end

g_fillTypeManager = {
    getFillTypeIndexByName = function(_s, name)
        for i, n in pairs(NAMES) do if n == name then return i end end
        return nil
    end,
    getFillTypeNameByIndex = function(_s, idx) return NAMES[idx] end,
    getFillTypeByIndex = function(_s, idx)
        if NAMES[idx] == nil then return nil end
        return { name = NAMES[idx], title = NAMES[idx], economy = { pricePerLiter = 0.5 } }
    end,
}

local function vehicle(rootNodeId, fillTypeIdx, level, attached)
    return {
        typeName = "sprayer", rootNode = rootNodeId,
        spec_fillUnit = { fillUnits = { { fillType = fillTypeIdx, fillLevel = level } } },
        getAttachedImplements = function() return attached or {} end,
    }
end

g_i18n.formatMoney = function(_s, v) return string.format("$%.0f", v) end

local shown = {}
YesNoDialog = { show = function(cb, target, text) shown[#shown + 1] = { cb = cb, target = target, text = text } end }

local function newManager()
    local dm = DepotManager.new()
    dm.depotUnloadNodes[1] = node(100, 500, 500)
    dm.depotNodes[1] = node(101, 540, 540)   -- the building, far from the unload node
    return dm
end

local function seat(v)
    g_localPlayer = { farmId = 3, getCurrentVehicle = function() return v end }
    g_currentMission.controlledVehicle = nil     -- FS25 leaves it unset
end

local function tick(dm) dm:update(600) end

-- ── A ────────────────────────────────────────────────────
group("A", function()
    shown = {}
    local dm = newManager()
    seat(vehicle(node(1, 503, 500), UREA_IDX, 2000))
    tick(dm)
    T.eq("A: one prompt", #shown, 1)
    local text = shown[1] and shown[1].text or ""
    T.ok("A: prompt names the litres", text:find("2000", 1, true) ~= nil, text)
    T.ok("A: prompt names the product", text:find("UREA", 1, true) ~= nil, text)
    local p = dm._pendingDepotSell
    T.ok("A: pending sale recorded", p ~= nil)
    if p then
        T.eq("A: pending depot", p.depotId, 1)
        T.eq("A: pending product", p.fillTypeName, "UREA")
        T.eq("A: pending litres", p.amount, 2000)
        T.eq("A: pending farm", p.farmId, 3)
    end
end)

-- ── B ────────────────────────────────────────────────────
group("B", function()
    shown = {}
    local dm = newManager()
    seat(vehicle(node(2, 509, 500), UREA_IDX, 2000))   -- 9 m from the unload node
    tick(dm)
    T.eq("B: 9 m away, no prompt", #shown, 0)
    seat(vehicle(node(3, 508, 500), UREA_IDX, 2000))   -- exactly 8 m
    tick(dm)
    T.eq("B: 8 m is inside the radius", #shown, 1)
end)

-- ── C ────────────────────────────────────────────────────
group("C", function()
    shown = {}
    local dm = newManager()
    local tank = vehicle(node(4, 503, 500), UREA_IDX, 1500)
    local tractor = vehicle(node(5, 503, 500), nil, 0, { { object = tank } })
    tractor.spec_fillUnit = { fillUnits = {} }
    seat(tractor)
    tick(dm)
    T.eq("C: attached tank found, one prompt", #shown, 1)
    T.ok("C: litres of the attached tank", (shown[1] and shown[1].text or ""):find("1500", 1, true) ~= nil)
end)

-- ── D, E, F ──────────────────────────────────────────────
group("D", function()
    shown = {}
    local dm = newManager()
    seat(nil)
    tick(dm)
    T.eq("D: on foot, no prompt", #shown, 0)
end)

group("E", function()
    shown = {}
    local dm = newManager()
    g_localPlayer = nil
    g_currentMission.controlledVehicle = nil
    tick(dm)
    T.eq("E: no local player, no prompt", #shown, 0)
    g_localPlayer = { farmId = 3 }                    -- a player table without the method
    tick(dm)
    T.eq("E: player without getCurrentVehicle, no prompt", #shown, 0)
end)

group("F", function()
    shown = {}
    local dm = newManager()
    seat(vehicle(node(6, 503, 500), WATER_IDX, 2000))
    tick(dm)
    T.eq("F: water is not a depot product, no prompt", #shown, 0)
end)

-- ── G ────────────────────────────────────────────────────
group("G", function()
    shown = {}
    local dm = newManager()
    seat(vehicle(node(7, 503, 500), UREA_IDX, 2000))
    tick(dm)
    local sent
    local realSend = FDNetworkSyncBridge.sendAction
    FDNetworkSyncBridge.sendAction = function(action, args) sent = { action = action, args = args }; return true end
    local ok, err = pcall(function() shown[1].cb(shown[1].target, true) end)
    FDNetworkSyncBridge.sendAction = realSend
    T.ok("G: callback ran" .. (ok and "" or (": " .. tostring(err))), ok)
    T.eq("G: sell action", sent and sent.action, FDNetworkSyncBridge.ACTION_SELL)
    T.eq("G: depot", sent and sent.args[1], 1)
    T.eq("G: product", sent and sent.args[2], "UREA")
    T.eq("G: litres", sent and sent.args[4], 2000)
    T.eq("G: pending cleared", dm._pendingDepotSell, nil)
end)

-- ── H ────────────────────────────────────────────────────
group("H", function()
    shown = {}
    local dm = newManager()
    local v = vehicle(node(8, 503, 500), UREA_IDX, 2000)
    seat(v)
    tick(dm)
    tick(dm)
    T.eq("H: staying does not repeat the prompt", #shown, 1)
    NODE_POS[8] = { 700, 700 }
    tick(dm)
    NODE_POS[8] = { 503, 500 }
    dm._depotSellCooldown = 0
    tick(dm)
    T.eq("H: leave and return prompts again", #shown, 2)
end)

-- ── I ────────────────────────────────────────────────────
group("I", function()
    shown = {}
    local dm = newManager()
    dm._depotSellCooldown = 4000
    seat(vehicle(node(9, 503, 500), UREA_IDX, 2000))
    dm._proximityTimer = 0
    dm:update(600)       -- the cooldown (4000) minus 600 is still above 0
    T.eq("I: inside the cooldown, no prompt", #shown, 0)
end)

-- ── J ────────────────────────────────────────────────────
group("J", function()
    shown = {}
    local dm = newManager()
    seat(vehicle(node(10, 503, 500), UREA_IDX, 0))
    tick(dm)
    T.eq("J: empty unit, no prompt", #shown, 0)
end)
