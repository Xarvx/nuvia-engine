# One-off: wraps the translatable English literals of src/editor in T("...") (see src/editor/lang.odin).
import re, glob
keys = set()
for line in open("src/editor/lang/editor.nlf", encoding="utf-8"):
    line = line.rstrip("\n")
    if line.startswith("[") and line.endswith("]"): keys.add(line[1:-1])
skip_files = ("docs.odin", "lang.odin", "welcome_unused.odin")
excl = ("case ", " :: ", "get_container", "open_popup", "begin_popup", "POPUPS", '== "', '!= "', "has_prefix", "has_suffix",
        "set_status(", "log_event(", "println(", "eprintln", "NUVIA_EDITOR", "@(static)")
n = 0
for p in glob.glob("src/editor/*.odin"):
    if p.endswith(skip_files): continue
    out = []
    changed = 0
    for l in open(p, encoding="utf-8").read().split("\n"):
        if l.strip().startswith("//") or any(e in l for e in excl):
            out.append(l); continue
        def rep(m):
            global n
            t = m.group(1)
            if t in keys:
                n += 1
                return 'T("%s")' % t
            return m.group(0)
        nl = re.sub(r'(?<![A-Za-z_(])"((?:[^"\\]|\\.)*)"', rep, l) if False else re.sub(r'"((?:[^"\\]|\\.)*)"', rep, l)
        if nl != l: changed += 1
        out.append(nl)
    open(p, "w", encoding="utf-8", newline="").write("\n".join(out))
    print(p, changed)
print(n, "literals wrapped")
