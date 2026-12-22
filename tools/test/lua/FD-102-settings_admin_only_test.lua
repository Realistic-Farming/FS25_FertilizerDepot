--!load: src/config/Constants.lua, src/config/DepotSettings.lua, src/DepotLogger.lua, src/DepotPricing.lua, src/integrations/FDNetworkSyncBridge.lua
--
-- #102: the depot Settings action. Before the fix it was registered adminOnly = false, the
-- handler let any farm manager through, and it stored tonumber(value) with no range check,
-- so one farm manager could set a negative buyMultiplier (a purchase then pays the buyer) or
-- a sellRatio above 1 (buying and selling the same litres back is a gain on every cycle) for
-- every farm. A remote sender with no user skipped the whole check.
--
-- The rule now: only an admin (a master user) or the host's own call changes the settings,
-- and only to a value the settings dialog offers. Every row goes through the registered
-- handler, the way NetworkSync calls it, or through sendAction, the way the dialog does.
--
-- Control: against origin/development b36b7be this file must FAIL (the manager changes the
-- prices, out-of-list values are stored, the action is not admin only) and PASS after the fix.

local warnings = 0
DepotLogger.info    = function() end
DepotLogger.warning = function() warnings = warnings + 1 end
DepotLogger.error   = function() end
DepotLogger.debug   = function() end

local syncs = 0

-- ── NetworkSync stand-in: a mirror of NetworkSync:_applyAction on origin/development ──
-- (src/NetworkSync.lua:327-358): a remote sender with no resolved user is refused for every
-- action, adminOnly is checked against the master user, the handler runs under pcall as
-- onAction(userId, args) and gets no third argument.
local function fakeNS()
    local ns = { actions = {} }
    function ns:registerAction(id, def) self.actions[id] = def end
    function ns:registerModule() end
    function ns:markDirty() end
    function ns:syncNow() syncs = syncs + 1 end
    function ns:_applyAction(id, args, conn)
        local a = self.actions[id]
        if a == nil then return end
        local userId = nil
        if conn ~= nil then
            local user = g_currentMission.userManager:getUserByConnection(conn)
            local uid = (user ~= nil and user.getId ~= nil) and user:getId() or nil
            if uid == nil then return end
            if a.adminOnly and (user == nil or not user:getIsMasterUser()) then return end
            userId = uid
        end
        pcall(a.onAction, userId, args)
    end
    function ns:requestAction(id, args)
        self:_applyAction(id, args, self._conn or "conn-mgr")
        return true
    end
    return ns
end

local userMgr = { getId = function() return 501 end, getIsMasterUser = function() return false end }
local userAdm = { getId = function() return 502 end, getIsMasterUser = function() return true  end }
g_currentMission.userManager = {
    getUserByConnection = function(_self, conn)
        if conn == "conn-mgr" then return userMgr end
        if conn == "conn-adm" then return userAdm end
        return nil
    end,
    getUserByUserId = function(_self, id)
        if id == 501 then return userMgr end
        if id == 502 then return userAdm end
        return nil
    end,
}
local function farmOf(id) return { getId = function() return id end, isSpectator = false,
                                   isUserFarmManager = function() return true end } end
g_farmManager = {
    getFarmByUserId = function(_self, uid)
        if uid == 501 then return farmOf(3) end
        if uid == 502 then return farmOf(4) end
        return nil
    end,
}

local ACTION = FDNetworkSyncBridge.ACTION_SETTINGS
local ns

local function setup(mode)
    g_DepotManager = { settings = DepotSettings.new(), depots = {}, depotProductSpawnNodes = {}, depotUnloadNodes = {} }
    warnings, syncs = 0, 0
    g_currentMission.missionDynamicInfo = { isMultiplayer = (mode == "remote") }
    g_currentMission.getIsServer = function() return mode ~= "remote" end
    g_currentMission.networkSync = nil
    g_networkSync = nil
    ns = nil
    if mode == "absent-host" then
        g_server = {}
    elseif mode == "absent-client" then
        g_server = nil
    else
        g_server = {}
        ns = fakeNS()
        g_networkSync = ns
    end
    FDNetworkSyncBridge.register()
    return ns
end

local function s() return g_DepotManager.settings end
local function snapshot()
    return { buy = s().buyMultiplier, sell = s().sellRatio, cap = s().storageCapacity,
             season = s().seasonalPricing, debug = s().debugLogging }
end
local function same(a, b)
    return a.buy == b.buy and a.sell == b.sell and a.cap == b.cap and a.season == b.season and a.debug == b.debug
end
local function fromRemote(conn, key, value)
    ns:_applyAction(ACTION, { key, value }, conn)
end
local function directToHandler(userId, key, value)
    -- what an older NetworkSync that does not enforce adminOnly would do: onAction(userId, args)
    pcall(ns.actions[ACTION].onAction, userId, { key, value })
end

-- ── A. registration ───────────────────────────────────────
setup("remote")
T.eq("A1 the Settings action is registered admin only", ns.actions[ACTION] ~= nil and ns.actions[ACTION].adminOnly, true)
T.eq("A2 purchase stays open to every farm", ns.actions[FDNetworkSyncBridge.ACTION_PURCHASE].adminOnly, false)
T.eq("A3 sell stays open to every farm", ns.actions[FDNetworkSyncBridge.ACTION_SELL].adminOnly, false)
T.eq("A4 order stays open to every farm", ns.actions[FDNetworkSyncBridge.ACTION_PRODUCT_ORDER].adminOnly, false)

-- ── B. a farm manager who is not an admin changes nothing, by either door ──
local KEYS = {
    { "buyMultiplier",   "-5"            },
    { "buyMultiplier",   "1.25"          },
    { "sellRatio",       "3"             },
    { "sellRatio",       "0.9"           },
    { "storageCapacity", "999999999999"  },
    { "storageCapacity", "100000"        },
    { "seasonalPricing", "false"         },
    { "debugLogging",    "true"          },
}
for i, kv in ipairs(KEYS) do
    setup("remote")
    local before = snapshot()
    fromRemote("conn-mgr", kv[1], kv[2])
    T.ok("B1." .. i .. " a manager through NetworkSync cannot set " .. kv[1] .. "=" .. kv[2], same(before, snapshot()))
    setup("remote")
    before = snapshot()
    directToHandler(501, kv[1], kv[2])
    T.ok("B2." .. i .. " a manager reaching the handler directly cannot set " .. kv[1] .. "=" .. kv[2], same(before, snapshot()))
    T.eq("B2." .. i .. "s and nothing is synced", syncs, 0)
    T.ok("B2." .. i .. "w and the refusal is logged", warnings > 0)
end

-- ── C. a sender with no user is not the host ─────────────
setup("remote")
local b0 = snapshot()
directToHandler(nil, "buyMultiplier", "1.25")
T.ok("C1 a call with no user and no host mark changes nothing", same(b0, snapshot()))
T.ok("C1w and it is logged", warnings > 0)
setup("remote")
b0 = snapshot()
fromRemote("conn-none", "buyMultiplier", "1.25")
T.ok("C2 a connection with no user (the join window) changes nothing", same(b0, snapshot()))

-- ── D. an admin changes any value the dialog offers, and nothing else ──
local OFFERED = {
    { "buyMultiplier",   "1.25",   "buy",    1.25   },
    { "buyMultiplier",   "0.75",   "buy",    0.75   },
    { "sellRatio",       "0.9",    "sell",   0.9    },
    { "sellRatio",       "0.5",    "sell",   0.5    },
    { "storageCapacity", "100000", "cap",    100000 },
    { "storageCapacity", "10000",  "cap",    10000  },
    { "seasonalPricing", "false",  "season", false  },
    { "debugLogging",    "true",   "debug",  true   },
}
for i, o in ipairs(OFFERED) do
    setup("remote")
    fromRemote("conn-adm", o[1], o[2])
    T.eq("D" .. i .. " an admin sets " .. o[1] .. " to " .. o[2], snapshot()[o[3]], o[4])
    T.eq("D" .. i .. "s and the change is synced once", syncs, 1)
end

-- a value within the dialog's tolerance is stored as the list's own number, not as sent
setup("remote")
fromRemote("conn-adm", "sellRatio", "0.9004")
T.eq("D9 a value within tolerance is stored as the list's own number", s().sellRatio, 0.9)
setup("remote")
fromRemote("conn-adm", "storageCapacity", "100000.0004")
T.eq("D10 the same for the storage capacity", s().storageCapacity, 100000)

local NOT_OFFERED = {
    { "buyMultiplier",   "-5"        }, { "buyMultiplier",   "0"          }, { "buyMultiplier",   "0.85"  },
    { "buyMultiplier",   "99"        }, { "buyMultiplier",   "abc"        }, { "buyMultiplier",   ""      },
    { "buyMultiplier",   "1e999"     }, { "buyMultiplier",   0 / 0        }, { "buyMultiplier",   math.huge },
    { "buyMultiplier",   -math.huge  }, { "buyMultiplier",   true         }, { "buyMultiplier",   nil     },
    { "sellRatio",       "3"         }, { "sellRatio",       "1.01"       }, { "sellRatio",       "-0.5"  },
    { "sellRatio",       0 / 0       }, { "sellRatio",       math.huge    },
    { "storageCapacity", "0"         }, { "storageCapacity", "-1"         }, { "storageCapacity", "999999999999" },
    { "storageCapacity", 0 / 0       }, { "storageCapacity", math.huge    }, { "storageCapacity", "50001" },
}
for i, kv in ipairs(NOT_OFFERED) do
    setup("remote")
    local before = snapshot()
    fromRemote("conn-adm", kv[1], kv[2])
    T.ok("E" .. i .. " an admin cannot set " .. kv[1] .. " to " .. tostring(kv[2]), same(before, snapshot()))
    T.eq("E" .. i .. "s and nothing is synced", syncs, 0)
    T.ok("E" .. i .. "w and it is logged", warnings > 0)
end

-- an unknown key or a key that is not a string changes nothing and syncs nothing
setup("remote")
local b1 = snapshot()
fromRemote("conn-adm", "buyMultiplierX", "1.25")
fromRemote("conn-adm", 7, "1.25")
fromRemote("conn-adm", nil, "1.25")
T.ok("F1 an unknown key changes nothing", same(b1, snapshot()))
T.eq("F2 an unknown key syncs nothing", syncs, 0)

-- ── G. the host: the dialog's own path (sendAction, host) still works ──
for _, mode in ipairs({ "host", "absent-host" }) do
    setup(mode)
    local ok = FDNetworkSyncBridge.sendAction(ACTION, { "buyMultiplier", "1.5" })
    T.eq("G1 " .. mode .. ": the host sets an offered value", s().buyMultiplier, 1.5)
    T.ok("G1h " .. mode .. ": and it is handled", ok == true)
    local before = snapshot()
    FDNetworkSyncBridge.sendAction(ACTION, { "buyMultiplier", "-5" })
    FDNetworkSyncBridge.sendAction(ACTION, { "sellRatio", "3" })
    FDNetworkSyncBridge.sendAction(ACTION, { "storageCapacity", "0" })
    T.ok("G2 " .. mode .. ": the host cannot set a value the dialog does not offer", same(before, snapshot()))
end
setup("absent-client")
T.eq("G3 a client with no NetworkSync cannot send the action", FDNetworkSyncBridge.sendAction(ACTION, { "buyMultiplier", "1.25" }), false)
T.eq("G3b and nothing changed", s().buyMultiplier, 1.00)

-- ── H. what the bug cost: a purchase pays the buyer, a sell loop gains ──
local sf = { getBasePrice = function() return 2.0 end }
DepotProStaffBridge = { getDiscount = function() return 1 end }
setup("remote")
local pricing = DepotPricing.new(sf)
local baseBuy  = pricing:getBuyPrice("UREA", 3)
local baseSell = pricing:getSellPrice("UREA")
fromRemote("conn-mgr", "buyMultiplier", "-5")
fromRemote("conn-mgr", "sellRatio", "3")
directToHandler(501, "buyMultiplier", "-5")
directToHandler(501, "sellRatio", "3")
T.ok("H1 after a manager's attempt a purchase still charges the buyer", pricing:calculateBuyCost("UREA", 1000, 3) > 0)
T.eq("H2 and the price is the one it was", pricing:getBuyPrice("UREA", 3), baseBuy)
T.ok("H3 buying and selling the same litres back is never a gain", pricing:getSellPrice("UREA") <= pricing:getBuyPrice("UREA", 3))
T.eq("H4 and the sell price is the one it was", pricing:getSellPrice("UREA"), baseSell)
