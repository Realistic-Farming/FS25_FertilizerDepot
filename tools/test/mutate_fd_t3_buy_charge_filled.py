#!/usr/bin/env python3
"""FD-T3: the Buy tab charges for the litres the engine applied.

Mutation battery: each mutant is a plausible wrong version; each must turn FD-T3-buy_charge_filled_test.lua red.
Every anchor must occur exactly once; the file is restored byte for byte after each run.
Run: python3 tools/test/mutate_fd_t3_buy_charge_filled.py
"""
import sys, os, subprocess, re, hashlib
HERE = os.path.dirname(os.path.abspath(__file__))
wt = os.path.abspath(os.path.join(HERE, "..", ".."))
tf = 'FD-T3-buy_charge_filled_test.lua'

F="src/DepotSystem.lua"
MUTANTS=[
("M1 search by Supports again",F,"if veh.getFillUnitAllowsFillType == nil then return false end\n    return veh:getFillUnitAllowsFillType(fuIdx, fillTypeIndex)","if veh.getFillUnitSupportsFillType == nil then return false end\n    return veh:getFillUnitSupportsFillType(fuIdx, fillTypeIndex)","search rule"),
("M2 charge requested litres",F,"-(unitPrice * actualFilled)","-(unitPrice * liters)","charge not the filled"),
("M3 stock by requested litres",F,"math.min(actualFilled, depot.storageLevel[fillTypeName] or 0)","math.min(liters, depot.storageLevel[fillTypeName] or 0)","stock not the filled"),
("M4 no zero-fill refusal",F,"    if actualFilled <= 0 then return false, \"fd_depot_tank_full\", 0 end\n","","zero fill charged"),
("M5 nil return means all",F,"tonumber(actualFilled) or 0","tonumber(actualFilled) or liters","nil as full"),
("M6 no clamp to requested",F,"math.max(0, math.min(liters, tonumber(actualFilled) or 0))","math.max(0, tonumber(actualFilled) or 0)","over-report"),
("M7 balance check skipped",F,"    if farm:getBalance() < cost then return false, \"fd_depot_no_money\", 0 end\n\n    -- Fill first","    -- Fill first","no money gate"),
("M8 price re-read after the fill",F,"-(unitPrice * actualFilled)","-(self._pricing:getBuyPrice(fillTypeName) * actualFilled)","discount lost for the acting farm"),
("M9 charge before fill (money first)",F,"    local actualFilled = vehicle:addFillUnitFillLevel(farmId, unitIndex, liters, fillTypeIndex,\n                                                      ToolType.UNDEFINED, nil)\n    actualFilled = math.max","    g_currentMission:addMoney(-cost, farmId, MoneyType.PURCHASE_FERTILIZER, true, true)\n    local actualFilled = vehicle:addFillUnitFillLevel(farmId, unitIndex, liters, fillTypeIndex,\n                                                      ToolType.UNDEFINED, nil)\n    actualFilled = math.max","charge before fill"),
("M10 stock untouched",F,"        depot.storageLevel[fillTypeName] = (depot.storageLevel[fillTypeName] or 0) - fromStorage\n","","stock never drops"),
("M11 reported litres requested",F,"    return true, \"fd_depot_buy_success\", actualFilled","    return true, \"fd_depot_buy_success\", liters","reports wrong litres"),
("M12 no free-capacity cap",F,"    liters = math.min(liters, freeCapacity)\n","","fills beyond free"),
("M13 any type name idx",F,"local fromStorage = math.min(actualFilled,","local fromStorage = math.min(actualFilled * 2,","stock doubled"),
("M14 refusal key wrong",F,"if actualFilled <= 0 then return false, \"fd_depot_tank_full\", 0 end","if actualFilled <= 0 then return false, \"fd_depot_no_trailer\", 0 end","key"),
]

ns = {"MUTANTS": MUTANTS}
def run():
    r = subprocess.run(["node", "run-tests.mjs"], cwd=os.path.join(wt, "tools/test"), capture_output=True, text=True)
    out = re.sub(r"\x1b\[[0-9;]*m", "", r.stdout + r.stderr)
    line = [l for l in out.splitlines() if tf in l and (l.startswith("x ") or l.startswith("ok "))]
    return r.returncode, (line[0] if line else "(no line)"), out
rc, line, _ = run()
print("baseline:", line)
assert rc == 0, "baseline not green"
bad = 0
for mid, rel, old, new, why in ns["MUTANTS"]:
    path = os.path.join(wt, rel)
    data = open(path, encoding="utf-8", newline="").read()
    # An anchor is written with plain line breaks (or CRLF) and matched to the file's own line
    # endings, so the battery runs the same on a CRLF working copy and on an LF one.
    eol = "\r\n" if "\r\n" in data else "\n"
    old = old.replace("\r\n", "\n").replace("\n", eol)
    new = new.replace("\r\n", "\n").replace("\n", eol)
    if data.count(old) != 1:
        print(mid, "ANCHOR count", data.count(old)); bad += 1; continue
    h = hashlib.sha256(data.encode()).hexdigest()
    try:
        open(path, "w", encoding="utf-8", newline="").write(data.replace(old, new))
        rc, line, out = run()
    finally:
        open(path, "w", encoding="utf-8", newline="").write(data)
    assert hashlib.sha256(open(path, encoding="utf-8", newline="").read().encode()).hexdigest() == h
    killed = line.startswith("x ")
    if not killed: bad += 1
    print(f"{mid}: {'KILLED' if killed else 'SURVIVED'} rc={rc} {line[:110]}  [{why}]")
print("survivors/bad:", bad, "of", len(ns["MUTANTS"]))
sys.exit(1 if bad else 0)
