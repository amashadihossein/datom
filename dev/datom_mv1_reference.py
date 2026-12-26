"""datom-mv1 version id, written from the encoding rules alone (no R code read)."""
import hashlib, json, struct, sys

IDENTITY = {"colnames", "custom", "data_sha", "hash_algo", "kind", "ncol", "nrow",
            "original_file_sha", "parents", "source_lineage", "table_type"}

def h(*parts): return hashlib.sha256(b"".join(parts)).digest()
def text(s): return h(b"\x01", s.encode("utf-8"))

def value(x):
    if x is None: return h(b"\x04")
    if isinstance(x, bool): return h(b"\x03", b"\x01" if x else b"\x00")
    if isinstance(x, (int, float)): return h(b"\x02", struct.pack("<d", float(x) + 0.0))
    if isinstance(x, str): return text(x)
    if isinstance(x, list): return h(b"\x05", *map(value, x))
    return h(b"\x06", *(text(k) + value(x[k]) for k in sorted(x, key=lambda k: k.encode("utf-8"))))

def version_id(doc):
    fields = {k: v for k, v in doc.items() if k in IDENTITY}
    if isinstance(fields.get("colnames"), str): fields["colnames"] = [fields["colnames"]]
    return h(b"\x07", b"datom-mv1", value(fields)).hex()

if __name__ == "__main__":
    with open(sys.argv[1], encoding="utf-8") as f:
        vectors = json.load(f)
    bad = [v["name"] for v in vectors
           if version_id(json.loads(v["document"])) != v["version_id"]]
    print(f"Python: {len(vectors) - len(bad)} of {len(vectors)} vectors match")
    for name in bad:
        print(" ", name)
    sys.exit(1 if bad or not vectors else 0)
