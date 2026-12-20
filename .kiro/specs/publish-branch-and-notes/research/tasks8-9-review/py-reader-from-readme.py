# A notes reader written only from tests/testthat/fixtures/reader-cases/README.md ("Notes"),
# run on the stored history of each case, compared with its expect.notes.
#   python3 py-reader-from-readme.py tests/testthat/fixtures/reader-cases/notes-shown tests/testthat/fixtures/reader-cases/notes-malformed
import io, json, re, sys, unicodedata, zipfile, os
def clean(s):
    s = s.split("\x00", 1)[0]
    s = "".join(" " if unicodedata.category(c) == "Cc" or 0x202A <= ord(c) <= 0x202E
                or 0x2066 <= ord(c) <= 0x2069 else c for c in s)
    return re.sub(" +", " ", s).strip(" ")
def note_lines(history, data_sha, name, version):
    texts = [n["text"] for e in history if isinstance(e, dict) and e.get("data_sha") == data_sha
             and isinstance(e.get("notes"), list)
             for n in e["notes"] if isinstance(n, dict) and isinstance(n.get("text"), str)]
    out = []
    for t in texts:
        t = clean(t)
        if not t: continue
        if len(t) > 500: t = t[:500] + " ... [truncated]"
        if t not in out: out.append(t)
    if not out: return None
    res = [f"Notes on {name}, version {version[:8]}:"] + ["  - " + t for t in out[:10]]
    if len(out) > 10: res.append(f"  ... and {len(out) - 10} more")
    return res
for case in sys.argv[1:]:
    c = json.load(open(os.path.join(case, "case.json"), encoding="utf-8"))
    name = c["call"]["name"]
    z = zipfile.ZipFile(os.path.join(case, "storage.zip"))
    member = [m for m in z.namelist() if m.endswith(f"{name}/.metadata/version_history.json")][0]
    h = json.load(io.TextIOWrapper(z.open(member), encoding="utf-8"))
    got = note_lines(h, c["expect"]["data_sha"], name, c["expect"]["version"])
    print(os.path.basename(case.rstrip("/")), "match" if got == c["expect"].get("notes") else "MISMATCH")
