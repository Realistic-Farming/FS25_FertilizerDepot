#!/usr/bin/env python3
"""FD-T1: the drive-up sell prompt reads the local player's vehicle.

Mutation battery: each mutant is a plausible wrong version; each must turn FD-T1-drive_up_sell_prompt_test.lua red.
Every anchor must occur exactly once; the file is restored byte for byte after each run.
Run: python3 tools/test/mutate_fd_t1_drive_up_prompt.py
"""
import sys, os, subprocess, re, hashlib
HERE = os.path.dirname(os.path.abspath(__file__))
wt = os.path.abspath(os.path.join(HERE, "..", ".."))
tf = 'FD-T1-drive_up_sell_prompt_test.lua'

F="src/DepotManager.lua"
CV_BLOCK="""    local cv = nil
    if g_localPlayer ~= nil and type(g_localPlayer.getCurrentVehicle) == "function" then
        cv = g_localPlayer:getCurrentVehicle()
    end
"""
MUTANTS=[
("M1 old FS22 field",F,CV_BLOCK,"    local cv = g_currentMission and g_currentMission.controlledVehicle\n","revert"),
("M2 no player nil guard",F,"if g_localPlayer ~= nil and type(g_localPlayer.getCurrentVehicle) == \"function\" then","if true then","dedicated server crash"),
("M3 no method guard",F,"if g_localPlayer ~= nil and type(g_localPlayer.getCurrentVehicle) == \"function\" then","if g_localPlayer ~= nil then","player table without method"),
("M4 radius 7",F,"VEHICLE_UNLOAD_PROXIMITY= 8.0","VEHICLE_UNLOAD_PROXIMITY= 7.0","radius"),
("M5 radius 9.5",F,"VEHICLE_UNLOAD_PROXIMITY= 8.0","VEHICLE_UNLOAD_PROXIMITY= 9.5","radius too wide"),
("M6 strict <",F,"if dist <= VEHICLE_UNLOAD_PROXIMITY then\n                    nearId = id","if dist < VEHICLE_UNLOAD_PROXIMITY then\n                    nearId = id","boundary"),
("M7 no attached scan",F,"        if v.getAttachedImplements then\n            for _, impl in pairs(v:getAttachedImplements() or {}) do","        if false then\n            for _, impl in pairs(v:getAttachedImplements() or {}) do","trailer behind tractor"),
("M8 prompt every tick",F,"    if nearId ~= self._nearUnloadDepotId then\n        local prev = self._nearUnloadDepotId\n        self._nearUnloadDepotId = nearId\n","    if true then\n        local prev = nil\n        self._nearUnloadDepotId = nearId\n","repeat prompt"),
("M9 no cooldown",F,"if self._depotSellCooldown <= 0 then\n                self:_tryShowDepotSellDialog","if true then\n                self:_tryShowDepotSellDialog","cooldown"),
("M10 empty unit counts",F,"if lvl > 0 and fu.fillType","if lvl >= 0 and fu.fillType","0 L prompt"),
("M11 any fill type",F,"if ftName and knownTypes[ftName] then","if ftName then","water prompt"),
("M12 sale args swapped",F,"ctx.depotId, ctx.fillTypeName, ctx.fillTypeIndex, ctx.amount, ctx.farmId,","ctx.fillTypeName, ctx.depotId, ctx.fillTypeIndex, ctx.amount, ctx.farmId,","arg order"),
("M13 pending not cleared",F,"    self._pendingDepotSell = nil\n    self._depotSellCooldown = DEPOT_SELL_COOLDOWN","    self._depotSellCooldown = DEPOT_SELL_COOLDOWN","stale pending"),
("M14 near id never kept",F,"        self._nearUnloadDepotId = nearId\n        if nearId and not prev then","        if nearId and not prev then","state"),
("M15 farm 0",F,"local farmId = g_localPlayer and g_localPlayer.farmId or 0\n    local revenue","local farmId = 0\n    local revenue","farm binding"),
("M16 litres wrong",F,"        amount       = found.amount,\n        farmId","        amount       = 1,\n        farmId","litres"),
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
