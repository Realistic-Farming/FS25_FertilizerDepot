#!/usr/bin/env python3
"""FD-104 price half: the depot prices a fill type by the price the game registers for it.

Mutation battery: each mutant is a plausible wrong version of the fix; each must turn
FD-104-registered_prices_test.lua red, and the first failing row is printed so a kill is by a
named row. Every anchor must occur exactly once; the file is restored byte for byte after each
run and its sha256 is checked. A multi-line anchor is written with plain line breaks and is
matched to the file's own line endings (CRLF in a Windows working copy, LF elsewhere).

Not mutated, because the mutant cannot change behaviour (an equivalent mutant): dropping the
`p == p` test in registeredPrice, since a NaN also fails `p > 0`.
Run from the repo root or from tools/test: python3 tools/test/mutate_fd104_registered_prices.py
"""
import sys, os, subprocess, re, hashlib
HERE = os.path.dirname(os.path.abspath(__file__))
wt = os.path.abspath(os.path.join(HERE, "..", ".."))
tf = "FD-104-registered_prices_test.lua"

F = "src/integrations/SoilFertilizerBridge.lua"
GATE = "if p ~= nil and p == p and p > 0 and p < math.huge then return p end"
BASE = "local price = registeredPrice(g_fillTypeManager:getFillTypeByIndex(ftIndex))"
MUTANTS = [
    ("M1 getBasePrice reads the old field again", F, BASE,
     "local ft0 = g_fillTypeManager:getFillTypeByIndex(ftIndex); local price = ft0 and ft0.economy and ft0.economy.pricePerLiter",
     "1.00 for every Soil product"),
    ("M2 a zero or negative price is accepted", F, GATE, "if p ~= nil and p == p and p < math.huge then return p end",
     "a free product"),
    ("M3 an infinite price is accepted", F, GATE, "if p ~= nil and p == p and p > 0 then return p end", "infinity"),
    ("M4 the registered price is not converted to a number", F, "local p = ft ~= nil and tonumber(ft.pricePerLiter) or nil",
     "local p = ft ~= nil and ft.pricePerLiter or nil", "a text price"),
    ("M5 the Soil product list reads the old field", F, "local price = registeredPrice(ft) or 1.00",
     "local price = (ft and ft.economy and ft.economy.pricePerLiter) or 1.00", "the list disagrees with the charge"),
    ("M6 the vanilla list reads the old field", F, "local price = registeredPrice(ft) or entry.pricePerLiter",
     "local price = (ft and ft.economy and ft.economy.pricePerLiter) or entry.pricePerLiter",
     "the list disagrees with the charge"),
    ("M7 getBasePrice loses the vanilla table", F, "            return entry.pricePerLiter\n", "            return 1.00\n",
     "a vanilla type with no price"),
    ("M8 getBasePrice's last fallback is free", F, "return 1.00  -- safe fallback", "return 0  -- safe fallback", "an unknown name"),
    ("M9 the Soil list's fallback is free", F, "local price = registeredPrice(ft) or 1.00", "local price = registeredPrice(ft) or 0",
     "a listed product with no price"),
    ("M10 the vanilla list's fallback is free", F, "local price = registeredPrice(ft) or entry.pricePerLiter",
     "local price = registeredPrice(ft) or 0", "a listed vanilla type with no price"),
    ("M11 the registered price is scaled", F, "if price then return price end", "if price then return price * 2 end",
     "twice the price"),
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
