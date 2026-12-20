# The same note read by Python with the rule written in R9.3 (Cc and bidi -> space; U+0020 only).
#   python3 probe-nul.py
import json, re, unicodedata
def clean(s):
    s = "".join(" " if unicodedata.category(c) == "Cc" or 0x202A <= ord(c) <= 0x202E
                or 0x2066 <= ord(c) <= 0x2069 else c for c in s)
    return re.sub(" +", " ", s).strip(" ")
h = json.loads('[{"data_sha":"d","notes":[{"text":"Rows erased\\u0000 -- do not use v2"}]}]')
print("python reads:", repr(clean(h[0]["notes"][0]["text"])))
