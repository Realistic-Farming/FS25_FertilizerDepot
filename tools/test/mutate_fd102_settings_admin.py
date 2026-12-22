#!/usr/bin/env python3
"""FD-102: only an admin changes the depot settings, and only to a value the dialog offers.

Mutation battery: each mutant is a plausible wrong version of the fix; each must turn
FD-102-settings_admin_only_test.lua red, and the first failing row is printed so a kill is
by a named row. Every anchor must occur exactly once; the file is restored byte for byte after
each run and its sha256 is checked. FDNetworkSyncBridge.lua is CRLF, so a multi-line anchor
spells the line break as \\r\\n.
Run from the repo root or from tools/test: python3 tools/test/mutate_fd102_settings_admin.py
"""
import sys, os, subprocess, re, hashlib
HERE = os.path.dirname(os.path.abspath(__file__))
wt = os.path.abspath(os.path.join(HERE, "..", ".."))
tf = "FD-102-settings_admin_only_test.lua"

F = "src/integrations/FDNetworkSyncBridge.lua"
GATE = "if hostCall ~= true and not isAdminUser(userId) then"
TOL = "if math.abs(option - n) < 0.001 then return option end"
MUTANTS = [
    ("M1 the action is registered open again", F,
     "adminOnly = true, onAction = ACTION_HANDLERS[FDNetworkSyncBridge.ACTION_SETTINGS]",
     "adminOnly = false, onAction = ACTION_HANDLERS[FDNetworkSyncBridge.ACTION_SETTINGS]", "no admin gate at registration"),
    ("M2 no gate in the handler", F, GATE, "if false then", "anyone who reaches the handler may change"),
    ("M3 any user with an id passes", F, GATE, "if hostCall ~= true and userId == nil then", "a manager is enough"),
    ("M4 a call with no host mark is trusted", F, GATE, "if hostCall == false and not isAdminUser(userId) then",
     "a remote call with no user is the host"),
    ("M5 the host's own call carries no mark", F,
     "results = { pcall(handler, nil, args, true) }", "results = { pcall(handler, nil, args) }", "the host is refused"),
    ("M6 no user counts as admin", F,
     "    if userId == nil then return false end\r\n    local mission = g_currentMission",
     "    if userId == nil then return true end\r\n    local mission = g_currentMission", "nobody is an admin"),
    ("M7 any resolved user counts as admin", F, "return user:getIsMasterUser() == true", "return user ~= nil", "manager is admin"),
    ("M8 any number is the first option", F, TOL, "if math.abs(option - n) < 1e9 then return option end", "range check gone"),
    ("M9 the sent number is stored, not the option", F, TOL, "if math.abs(option - n) < 0.001 then return n end", "off-list near value stored"),
    ("M10 any number is accepted", F, "    return nil\r\nend\r\n\r\n--- Depot settings are server-wide",
     "    return n\r\nend\r\n\r\n--- Depot settings are server-wide", "no range check at all"),
    ("M11 capacity reads the sell ratio list", F, "offeredValue(DepotSettings.CAPACITY_OPTIONS, value)",
     "offeredValue(DepotSettings.SELL_RATIO_OPTIONS, value)", "wrong list"),
    ("M12 sell ratio reads the buy multiplier list", F, "offeredValue(DepotSettings.SELL_RATIO_OPTIONS, value)",
     "offeredValue(DepotSettings.BUY_MULT_OPTIONS, value)", "wrong list"),
    ("M13 buy multiplier reads the sell ratio list", F, "offeredValue(DepotSettings.BUY_MULT_OPTIONS, value)",
     "offeredValue(DepotSettings.SELL_RATIO_OPTIONS, value)", "wrong list"),
    ("M14 a refused change still syncs", F, "    if not changed then\r\n", "    if false then\r\n", "sync on refusal"),
    ("M15 an accepted change never syncs", F,
     "    FDNetworkSyncBridge.syncNow()\r\nend\r\n\r\n-- Action id -> handler",
     "end\r\n\r\n-- Action id -> handler", "clients never learn"),
    ("M16 seasonal pricing never counts as changed", F,
     "s.seasonalPricing = (value == \"true\")\r\n        changed = true", "s.seasonalPricing = (value == \"true\")", "no sync for it"),
    ("M17 debug logging never counts as changed", F,
     "DepotLogger._debug = s.debugLogging\r\n        changed = true", "DepotLogger._debug = s.debugLogging", "no sync for it"),
    ("M18 purchase locked to admins too", F,
     "ns:registerAction(FDNetworkSyncBridge.ACTION_PURCHASE, {\r\n            adminOnly = false",
     "ns:registerAction(FDNetworkSyncBridge.ACTION_PURCHASE, {\r\n            adminOnly = true", "collateral on the transactions"),
    ("M19 a non-admin refusal is not logged", F,
     "DepotLogger.warning(\"FDNetworkSyncBridge: non-admin settings change blocked (userId=%s)\", tostring(userId))",
     "local _ = tostring(userId)", "silent refusal"),
    ("M20 an out-of-list refusal is not logged", F,
     "DepotLogger.warning(\"FDNetworkSyncBridge: settings change refused (key=%s, value=%s)\",\r\n            tostring(key), tostring(value))",
     "local _ = key", "silent refusal"),
    ("M21 a wide tolerance", F, TOL, "if math.abs(option - n) < 2 then return option end", "off-list values near an option pass"),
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
        rc, line, row = run()
    finally:
        open(path, "w", encoding="utf-8", newline="").write(data)
    assert hashlib.sha256(open(path, encoding="utf-8", newline="").read().encode()).hexdigest() == h
    killed = line.startswith("x ")
    if not killed: bad += 1
    print(f"{mid}: {'KILLED' if killed else 'SURVIVED'} {line[line.find('('):][:30]}  first red: {row[:110]}  [{why}]")
print("survivors/bad:", bad, "of", len(MUTANTS))
sys.exit(1 if bad else 0)
