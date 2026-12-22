--!load: src/config/Constants.lua, src/config/DepotSettings.lua, src/DepotLogger.lua, src/integrations/DepotProStaffBridge.lua, src/integrations/SoilFertilizerBridge.lua, src/DepotPricing.lua
--
-- #104, the price half: the depot read a fill type's price from `ft.economy.pricePerLiter`, a field
-- the game never sets. The engine's fill type (FillTypeDesc.lua) carries its price as
-- `pricePerLiter` and keeps an `economy` table that holds only the price history and the
-- seasonal factors. So the first branch never fired: the six vanilla types took the depot's
-- built-in table, and every Soil Fertilizer product was charged the flat 1.00 a litre, buying
-- and selling alike (the sell price is the buy price times the sell ratio).
--
-- The rule now: the price is the one the game registers for the fill type (`pricePerLiter`,
-- a positive finite number); only when a type has none does the depot fall back to its table
-- (vanilla types) or 1.00 (anything else), as before.
--
-- THE FILL TYPE STAND-IN has the engine's real shape: `pricePerLiter` and an empty `economy`
-- table. The registered numbers are Soil Fertilizer's own (fillTypes.xml) and the game's
-- (maps_fillTypes.xml).
--
--   A  Soil products are priced by the game's price, not 1.00
--   B  the vanilla six follow the game too, where it differs from the built-in table
--   C  a type with no usable registered price falls back as before
--   D  the old field is not read
--   E  the depot's fill type list and getBasePrice agree
--   F  the consequence through DepotPricing: buy, sell back, and a cheap organic product
--
-- Control: against origin/development 7f388fa this file must FAIL (A, B, D, E, F) and PASS after.

DepotLogger.info    = function() end
DepotLogger.warning = function() end
DepotLogger.error   = function() end
DepotLogger.debug   = function() end

local function group(name, fn)
    local ok, err = pcall(fn)
    if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

-- ── the engine's fill types, in their real shape ──────────
local REG = {   -- name = { index, registered price }
    UREA = { 41, 0.55 }, UAN32 = { 42, 0.74 }, MAP = { 43, 0.85 }, COMPOST = { 44, 0.03 },
    BIOSOLIDS = { 45, 0.03 }, GYPSUM = { 46, 0.10 }, LIQUID_AMS = { 47, 0.23 },
    FERTILIZER = { 50, 1.60 }, LIQUIDFERTILIZER = { 51, 1.20 }, LIME = { 52, 0.225 },
    LIQUIDMANURE = { 53, 0.033 }, DIGESTATE = { 54, 0.033 }, MANURE = { 55, 0.033 },
}
local BYIDX = {}
for name, v in pairs(REG) do BYIDX[v[1]] = name end

local extra = {}   -- fill types a row adds or overrides: name -> { index, price, economy }
local function ftOf(idx)
    for name, e in pairs(extra) do if e and e[1] == idx then return name, e end end
    local name = BYIDX[idx]
    if name and extra[name] ~= false then return name, REG[name] end
    return nil
end
g_fillTypeManager = {
    getFillTypeIndexByName = function(_s, name)
        if extra[name] == false then return nil end        -- a row can hide a name from the engine
        if extra[name] then return extra[name][1] end
        return REG[name] and REG[name][1] or nil
    end,
    getFillTypeByIndex = function(_s, idx)
        local name, e = ftOf(idx)
        if not name then return nil end
        -- FillTypeDesc: pricePerLiter, and economy = {} (history and factors only)
        return { name = name, title = name, pricePerLiter = e[2], economy = e[3] or {} }
    end,
}

local bridge, pricing
local function setup(overrides)
    extra = overrides or {}
    g_currentMission = {}
    g_DepotManager = { settings = DepotSettings.new() }
    g_DepotManager.settings.seasonalPricing = false
    bridge = SoilFertilizerBridge.new()
    pricing = DepotPricing.new(bridge)
    g_localPlayer = { farmId = 1 }
end
local function near(a, b) return math.abs(a - b) < 1e-9 end

-- ── A. Soil products are priced by the game ───────────────
group("A", function()
    setup()
    for _, name in ipairs({ "UREA", "UAN32", "MAP", "COMPOST", "BIOSOLIDS", "GYPSUM", "LIQUID_AMS" }) do
        T.ok("A1 " .. name .. " is priced at the registered " .. REG[name][2], near(bridge:getBasePrice(name), REG[name][2]),
            tostring(bridge:getBasePrice(name)))
    end
end)

-- ── B. the vanilla six follow the game ────────────────────
group("B", function()
    setup()
    for _, name in ipairs({ "FERTILIZER", "LIQUIDFERTILIZER", "LIME", "LIQUIDMANURE", "DIGESTATE", "MANURE" }) do
        T.ok("B1 " .. name .. " is priced at the registered " .. REG[name][2], near(bridge:getBasePrice(name), REG[name][2]),
            tostring(bridge:getBasePrice(name)))
    end
end)

-- ── C. no usable registered price: the old fallbacks ──────
group("C", function()
    -- a vanilla type with no price registered falls back to the depot's table
    for _, bad in ipairs({ 0, -1, 0 / 0, math.huge, "x" }) do
        setup({ LIME = { 52, bad } })
        T.ok("C1 LIME with registered price " .. tostring(bad) .. " falls back to the table (0.20)", near(bridge:getBasePrice("LIME"), 0.20),
            tostring(bridge:getBasePrice("LIME")))
        setup({ UREA = { 41, bad } })
        T.ok("C2 UREA with registered price " .. tostring(bad) .. " falls back to 1.00", near(bridge:getBasePrice("UREA"), 1.00),
            tostring(bridge:getBasePrice("UREA")))
    end
    setup()
    T.ok("C3 a name the game does not know is 1.00 as before", near(bridge:getBasePrice("NO_SUCH_TYPE"), 1.00))
    setup({ DIGESTATE = false })
    T.ok("C4 a vanilla name the game does not know takes the table (0.15)", near(bridge:getBasePrice("DIGESTATE"), 0.15),
        tostring(bridge:getBasePrice("DIGESTATE")))
    setup({ UREA = { 41, 0.55 } })
    T.ok("C5 a registered price is used as it is", near(bridge:getBasePrice("UREA"), 0.55))
end)

-- ── D. the old field is not read ──────────────────────────
group("D", function()
    -- the wrong field set to a different number: the engine's price wins
    setup({ UREA = { 41, 0.55, { pricePerLiter = 9.0 } } })
    T.ok("D1 economy.pricePerLiter is not read", near(bridge:getBasePrice("UREA"), 0.55), tostring(bridge:getBasePrice("UREA")))
    -- with no registered price, the old field is still not a source
    setup({ UREA = { 41, 0, { pricePerLiter = 9.0 } } })
    T.ok("D2 and not a fallback either", near(bridge:getBasePrice("UREA"), 1.00), tostring(bridge:getBasePrice("UREA")))
end)

-- ── E. the list and getBasePrice agree ────────────────────
group("E", function()
    setup()
    local list = bridge:getFillTypeList()
    T.ok("E1 the depot lists fill types", #list > 0)
    for _, ft in ipairs(list) do
        T.ok("E2 " .. ft.name .. ": the list's price is the price charged", near(ft.pricePerLiter, bridge:getBasePrice(ft.name)),
            tostring(ft.pricePerLiter) .. " vs " .. tostring(bridge:getBasePrice(ft.name)))
    end
    local seen = {}
    for _, ft in ipairs(list) do seen[ft.name] = ft.pricePerLiter end
    T.ok("E3 UREA is listed at 0.55", seen.UREA ~= nil and near(seen.UREA, 0.55))
    T.ok("E4 LIQUIDFERTILIZER is listed at 1.20", seen.LIQUIDFERTILIZER ~= nil and near(seen.LIQUIDFERTILIZER, 1.20))

    -- the list falls back like getBasePrice when a type has no usable registered price
    setup({ UREA = { 41, 0 } })
    local s2 = {}
    for _, ft in ipairs(bridge:getFillTypeList()) do s2[ft.name] = ft.pricePerLiter end
    T.ok("E5 a Soil product with no registered price is listed at 1.00", s2.UREA ~= nil and near(s2.UREA, 1.00))
    setup({ LIME = { 52, 0 } })
    local s3 = {}
    for _, ft in ipairs(bridge:getFillTypeList()) do s3[ft.name] = ft.pricePerLiter end
    T.ok("E6 a vanilla type with no registered price is listed at the table price 0.20", s3.LIME ~= nil and near(s3.LIME, 0.20))
end)

-- ── F. the consequence through DepotPricing ───────────────
group("F", function()
    setup()
    T.ok("F1 1000 L of urea costs 550", near(pricing:calculateBuyCost("UREA", 1000, 1), 550))
    T.ok("F2 selling it back pays 80 percent of that: 440", near(pricing:calculateSellRevenue("UREA", 1000), 440))
    T.ok("F3 selling 1000 L of compost pays 24, not 800", near(pricing:calculateSellRevenue("COMPOST", 1000), 24))
    T.ok("F4 buying 1000 L of compost costs 30, not 1000", near(pricing:calculateBuyCost("COMPOST", 1000, 1), 30))
    T.ok("F5 a round trip never pays: sell price below buy price for every listed product", (function()
        for _, ft in ipairs(bridge:getFillTypeList()) do
            if pricing:getSellPrice(ft.name) > pricing:getBuyPrice(ft.name, 1) then return false end
        end
        return true
    end)())
    T.ok("F6 the buy multiplier still applies on top", (function()
        g_DepotManager.settings.buyMultiplier = 1.5
        return near(pricing:getBuyPrice("UREA", 1), 0.55 * 1.5)
    end)())
end)
