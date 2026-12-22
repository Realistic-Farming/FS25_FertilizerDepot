#!/usr/bin/env python3
"""FD-104: the depot trades only fill types of its own list, the index taken from the name.

Mutation battery: each mutant is a plausible wrong version of the fix; each must turn
FD-104-known_fill_types_test.lua red, and the first failing row is printed so a kill is by a
named row. Every anchor must occur exactly once; the file is restored byte for byte after each
run and its sha256 is checked. A multi-line anchor is written with plain line breaks and is
matched to the file's own line endings (CRLF in a Windows working copy, LF elsewhere).

Not mutated, because the mutant cannot change behaviour (an equivalent mutant):
  - findDepotFillType given the plain list for an order: the later pallet check refuses a name
    with no pallet either way.
  - the string check dropped from findDepotFillType: a non-string name never equals a list name.
Run from the repo root or from tools/test: python3 tools/test/mutate_fd104_known_fill_types.py
"""
import sys, os, subprocess, re, hashlib
HERE = os.path.dirname(os.path.abspath(__file__))
wt = os.path.abspath(os.path.join(HERE, "..", ".."))
tf = "FD-104-known_fill_types_test.lua"

F = "src/DepotSystem.lua"
BUY_GATE = 'if not depotFillType then return false, "fd_error_server", 0 end'
SELL_GATE = 'if not depotFillType then return false, "fd_error_server", 0, 0 end'
ORDER_GATE = 'if not product then return false, "fd_products_no_object" end'
MATCH = "if ft.name == fillTypeName then return ft end"
MUTANTS = [
    ("M1 buy trades any name", F, BUY_GATE, 'if false then return false, "fd_error_server", 0 end', "no list check on buy"),
    ("M2 sell trades any name", F, SELL_GATE, 'if false then return false, "fd_error_server", 0, 0 end', "no list check on sell"),
    ("M3 order accepts any name", F, ORDER_GATE, 'if false then return false, "fd_products_no_object" end', "no list check on order"),
    ("M4 buy keeps the index of the request", F, BUY_GATE + "\n    fillTypeIndex = depotFillType.fillTypeIndex\n",
     BUY_GATE + "\n", "index from the client"),
    ("M5 sell keeps the index of the request", F, SELL_GATE + "\n    fillTypeIndex = depotFillType.fillTypeIndex\n",
     SELL_GATE + "\n", "index from the client"),
    ("M6 order keeps the index of the request", F, ORDER_GATE + "\n    fillTypeIndex = product.fillTypeIndex\n",
     ORDER_GATE + "\n", "index from the client"),
    ("M7 names match without case", F, MATCH, "if ft.name:lower() == fillTypeName:lower() then return ft end", "UREA is urea"),
    ("M8 names match by prefix", F, MATCH, "if ft.name:sub(1, #fillTypeName) == fillTypeName then return ft end",
     "an empty name matches"),
    ("M9 every name matches the first entry", F, MATCH, "if true then return ft end", "any name"),
    ("M10 buy trades only products", F,
     "local depotFillType = self:findDepotFillType(fillTypeName)\n    if not depotFillType then return false, \"fd_error_server\", 0 end",
     "local depotFillType = self:findDepotFillType(fillTypeName, true)\n    if not depotFillType then return false, \"fd_error_server\", 0 end",
     "a listed name with no pallet cannot be bought"),
    ("M11 sell trades only products", F,
     "local depotFillType = self:findDepotFillType(fillTypeName)\n    if not depotFillType then return false, \"fd_error_server\", 0, 0 end",
     "local depotFillType = self:findDepotFillType(fillTypeName, true)\n    if not depotFillType then return false, \"fd_error_server\", 0, 0 end",
     "a listed name with no pallet cannot be sold"),
    ("M12 an order refusal has the wrong key", F, ORDER_GATE, 'if not product then return false, "fd_error_server" end', "key"),
    ("M13 a refusal is not logged", F,
     "    DepotLogger.warning(\"DepotSystem: refused a request for fill type '%s', which is not in the depot's %s list\",\n"
     "        type(fillTypeName) == \"string\" and fillTypeName:sub(1, 40) or type(fillTypeName),\n"
     "        productsOnly and \"product\" or \"fill type\")\n",
     "", "silent refusal"),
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
    tag = "KILLED" if killed else "SURVIVED"
    print(f"{mid}: {tag} {line[line.find('('):][:30]}  first red: {row[:100]}  [{why}]")
print("survivors/bad:", bad, "of", len(MUTANTS))
sys.exit(1 if bad else 0)
