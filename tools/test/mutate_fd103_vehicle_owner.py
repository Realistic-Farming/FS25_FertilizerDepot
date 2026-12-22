#!/usr/bin/env python3
"""FD-103: the depot sells and fills only the asking farm's own vehicles.

Mutation battery: each mutant is a plausible wrong version of the fix; each must turn
FD-103-vehicle_owner_test.lua red, and the first failing row is printed so a kill is by a named
row. Every anchor must occur exactly once; the file is restored byte for byte after each run and
its sha256 is checked.
Run from the repo root or from tools/test: python3 tools/test/mutate_fd103_vehicle_owner.py
"""
import sys, os, subprocess, re, hashlib
HERE = os.path.dirname(os.path.abspath(__file__))
wt = os.path.abspath(os.path.join(HERE, "..", ".."))
tf = "FD-103-vehicle_owner_test.lua"

F = "src/DepotSystem.lua"
D = "src/ui/DepotDialog.lua"
GUARD = 'if type(farmId) ~= "number" or veh == nil or type(veh.getOwnerFarmId) ~= "function" then return false end'
MAPLOOP = "if spec and spec.fillUnits and isOwnedByFarm(veh, farmId) then"
MUTANTS = [
    ("M1 the search ignores the owner", F, "if spec and spec.fillUnits and mine then", "if spec and spec.fillUnits then",
     "a foreign trailer is sold or filled"),
    ("M2 the Sell tab list ignores the owner", F, MAPLOOP, "if spec and spec.fillUnits then", "a foreign load is listed"),
    ("M3 every vehicle counts as owned", F, "return veh:getOwnerFarmId() == farmId", "return true", "the helper says yes"),
    ("M4 only other farms' vehicles count", F, "return veh:getOwnerFarmId() == farmId", "return veh:getOwnerFarmId() ~= farmId",
     "the rule inverted"),
    ("M5 no farm is accepted", F, GUARD, 'if veh == nil or type(veh.getOwnerFarmId) ~= "function" then return false end',
     "an unowned vehicle matches no farm"),
    ("M6 a vehicle with no owner getter counts as owned", F,
     'or type(veh.getOwnerFarmId) ~= "function" then return false end',
     'or type(veh.getOwnerFarmId) ~= "function" then return true end', "fail open"),
    ("M7 the root search drops the farm", F, "findVehicleNearPosition(px, pz, fillTypeIndex, forSell, nil, farmId)",
     "findVehicleNearPosition(px, pz, fillTypeIndex, forSell, nil, nil)", "own vehicles found nowhere"),
    ("M8 the unload node search drops the farm", F,
     "local v, u = findVehicleNearPosition(ux, uz, fillTypeIndex, forSell, VEHICLE_UNLOAD_SEARCH_RADIUS_SQ, farmId)",
     "local v, u = findVehicleNearPosition(ux, uz, fillTypeIndex, forSell, VEHICLE_UNLOAD_SEARCH_RADIUS_SQ)", "unload zone"),
    ("M9 the spawn node search drops the farm", F,
     "return findVehicleNearPosition(sx, sz, fillTypeIndex, forSell, VEHICLE_UNLOAD_SEARCH_RADIUS_SQ, farmId)",
     "return findVehicleNearPosition(sx, sz, fillTypeIndex, forSell, VEHICLE_UNLOAD_SEARCH_RADIUS_SQ)", "pallets"),
    ("M10 the purchase does not pass the farm", F, "self:findCompatibleVehicle(depotId, fillTypeIndex, false, farmId)",
     "self:findCompatibleVehicle(depotId, fillTypeIndex, false)", "buy finds nothing"),
    ("M11 the sale does not pass the farm", F, "self:findCompatibleVehicle(depotId, fillTypeIndex, true, farmId)",
     "self:findCompatibleVehicle(depotId, fillTypeIndex, true)", "sell finds nothing"),
    ("M12 the search checks the tractor, not the trailer", F, "local mine = isOwnedByFarm(veh, farmId)",
     "local mine = isOwnedByFarm(vehicle, farmId)", "attached implements by the root's owner"),
    ("M13 the list checks the tractor, not the trailer", F, MAPLOOP,
     "if spec and spec.fillUnits and isOwnedByFarm(vehicle, farmId) then", "attached implements by the root's owner"),
    ("M14 the Sell tab does not ask for the farm", D,
     "system:buildNearbyFillMap(self.depotId, g_localPlayer and g_localPlayer.farmId)",
     "system:buildNearbyFillMap(self.depotId)", "dialog site"),
    ("M15 the Buy pre-check does not ask for the farm", D,
     "system:findCompatibleVehicle(self.depotId, ft.fillTypeIndex, false, farmId)",
     "system:findCompatibleVehicle(self.depotId, ft.fillTypeIndex, false)", "dialog site"),
    ("M16 the list function forgets its farm argument", F, "function DepotSystem:buildNearbyFillMap(depotId, farmId)",
     "function DepotSystem:buildNearbyFillMap(depotId)", "own load not listed"),
    ("M17 the wrapper forgets its farm argument", F, "function DepotSystem:findCompatibleVehicle(depotId, fillTypeIndex, forSell, farmId)",
     "function DepotSystem:findCompatibleVehicle(depotId, fillTypeIndex, forSell)", "own vehicle not found"),
    ("M18 no local player falls back to farm 1 on the Sell tab", D,
     "system:buildNearbyFillMap(self.depotId, g_localPlayer and g_localPlayer.farmId)",
     "system:buildNearbyFillMap(self.depotId, g_localPlayer and g_localPlayer.farmId or 1)", "a fallback farm on the list"),
]


def run():
    r = subprocess.run(["node", "run-tests.mjs"], cwd=os.path.join(wt, "tools", "test"), capture_output=True, text=True)
    out = re.sub(r"\x1b\[[0-9;]*m", "", r.stdout + r.stderr)
    lines = out.splitlines()
    line, row = "(no line)", ""
    for i, l in enumerate(lines):
        if tf in l and (l.startswith("x ") or l.startswith("ok ")):
            line = l
            for m in lines[i + 1:i + 12]:
                if m.strip().startswith("FAIL"):
                    row = m.strip()
                    break
            break
    return r.returncode, line, row


rc, line, _ = run()
print("baseline:", line)
assert rc == 0 and line.startswith("ok "), "baseline not green"
bad = 0
for mid, rel, old, new, why in MUTANTS:
    path = os.path.join(wt, rel)
    data = open(path, encoding="utf-8", newline="").read()
    if data.count(old) != 1:
        print(mid, "ANCHOR count", data.count(old)); bad += 1; continue
    h = hashlib.sha256(data.encode()).hexdigest()
    try:
        open(path, "w", encoding="utf-8", newline="").write(data.replace(old, new))
        rc, line, row = run()
    finally:
        open(path, "w", encoding="utf-8", newline="").write(data)
    assert hashlib.sha256(open(path, encoding="utf-8", newline="").read().encode()).hexdigest() == h
    killed = line.startswith("x ")
    if not killed: bad += 1
    print(f"{mid}: {'KILLED' if killed else 'SURVIVED'} {line[line.find('('):][:30]}  first red: {row[:100]}  [{why}]")
print("survivors/bad:", bad, "of", len(MUTANTS))
sys.exit(1 if bad else 0)
