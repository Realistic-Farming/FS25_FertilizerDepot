#!/usr/bin/env python3
"""FD-105: a product order rounds the quantity down and gives back a failed pallet's share.

Mutation battery: each mutant is a plausible wrong version of the fix; each must turn
FD-105-order_charge_spawn_test.lua red, and the first failing row is printed so a kill is by a
named row. Every anchor must occur exactly once; the file is restored byte for byte after each
run and its sha256 is checked. A multi-line anchor is written with plain line breaks and is
matched to the file's own line endings (CRLF in a Windows working copy, LF elsewhere).
Run from the repo root or from tools/test: python3 tools/test/mutate_fd105_order_charge_spawn.py
"""
import sys, os, subprocess, re, hashlib
HERE = os.path.dirname(os.path.abspath(__file__))
wt = os.path.abspath(os.path.join(HERE, "..", ".."))
tf = "FD-105-order_charge_spawn_test.lua"

F = "src/DepotSystem.lua"
CLAMP = "quantity = math.max(1, math.min(DepotConstants.MAX_PRODUCT_QUANTITY, math.floor(requested)))"
REFUND = "g_currentMission:addMoney(unitCost, farmId, MoneyType.PURCHASE_FERTILIZER, true, true)"
STOCK = "self:setStorageLevel(depotId, fillTypeName, (depot.storageLevel[fillTypeName] or 0) + unitStock)"
MUTANTS = [
    ("M1 no rounding", F, CLAMP, "quantity = math.max(1, math.min(DepotConstants.MAX_PRODUCT_QUANTITY, requested))",
     "2.5 units charged"),
    ("M2 rounds up", F, CLAMP, "quantity = math.max(1, math.min(DepotConstants.MAX_PRODUCT_QUANTITY, math.ceil(requested)))",
     "2.5 becomes 3"),
    ("M3 no cap", F, CLAMP, "quantity = math.max(1, math.floor(requested))", "more than the largest order"),
    ("M4 no minimum of one unit", F, CLAMP, "quantity = math.min(DepotConstants.MAX_PRODUCT_QUANTITY, math.floor(requested))",
     "0.4 becomes none"),
    ("M5 a NaN quantity is accepted", F, '    if requested ~= requested then return false, "fd_error_server" end\n', "",
     "NaN"),
    ("M6 a failed unit gives no price back", F, REFUND, "local _ = unitCost", "refund missing"),
    ("M7 a failed unit gives no stock back", F, STOCK, "local _ = unitStock", "stock refund missing"),
    ("M8 a failed unit refunds the whole order", F, REFUND,
     "g_currentMission:addMoney(cost, farmId, MoneyType.PURCHASE_FERTILIZER, true, true)", "refund too large"),
    ("M9 a failed unit returns the whole order's stock", F, STOCK,
     "self:setStorageLevel(depotId, fillTypeName, (depot.storageLevel[fillTypeName] or 0) + takenFromStock)",
     "stock refund too large"),
    ("M10 the refund goes to another farm", F, REFUND,
     "g_currentMission:addMoney(unitCost, 1, MoneyType.PURCHASE_FERTILIZER, true, true)", "wrong farm"),
    ("M11 the refund is a charge", F, REFUND,
     "g_currentMission:addMoney(-unitCost, farmId, MoneyType.PURCHASE_FERTILIZER, true, true)", "sign"),
    ("M12 a callback that fires twice refunds twice", F, "            if settled then return end\n", "", "double refund"),
    ("M13 an OK with no vehicle is not a failure", F,
     "if state ~= VehicleLoadingState.OK or vehicles == nil or vehicles[1] == nil then",
     "if state ~= VehicleLoadingState.OK then", "no vehicle, no refund"),
    ("M14 the stock share is the whole unit", F, "local unitStock = takenFromStock / quantity",
     "local unitStock = litresNeeded / quantity", "gives back stock it never took"),
    ("M15 the price share uses the unrounded quantity", F, "local unitCost  = cost / quantity",
     "local unitCost  = cost / math.max(1, requested)", "fractional order refund"),
    ("M16 the stock taken is not capped at what is stored", F, "local takenFromStock = math.min(litresNeeded, stored)",
     "local takenFromStock = litresNeeded", "negative stock"),
    ("M17 a failed spawn is not logged", F,
     "                DepotLogger.warning(\"Product spawn failed for %s unit %d/%d; its price and stock are given back\",\n"
     "                    fillTypeName, i, quantity)\n", "", "silent failure"),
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
    eol = "\r\n" if "\r\n" in data else "\n"
    old_e = old.replace("\r\n", "\n").replace("\n", eol)
    new_e = new.replace("\r\n", "\n").replace("\n", eol)
    if data.count(old_e) != 1:
        print(mid, "ANCHOR count", data.count(old_e)); bad += 1; continue
    h = hashlib.sha256(data.encode()).hexdigest()
    try:
        open(path, "w", encoding="utf-8", newline="").write(data.replace(old_e, new_e))
        rc, line, row = run()
    finally:
        open(path, "w", encoding="utf-8", newline="").write(data)
    assert hashlib.sha256(open(path, encoding="utf-8", newline="").read().encode()).hexdigest() == h
    killed = line.startswith("x ")
    if not killed: bad += 1
    print(f"{mid}: {'KILLED' if killed else 'SURVIVED'} {line[line.find('('):][:30]}  first red: {row[:100]}  [{why}]")
print("survivors/bad:", bad, "of", len(MUTANTS))
sys.exit(1 if bad else 0)
