"""Add missing per-game compatibility tools to Steam's config.vdf.

usage: steam-compat-tools.py <config.vdf> <{"appid": "tool"} JSON>

Games that already have an entry are left alone, so a choice made in Steam's UI wins. Steam must
not be running: it keeps this file in memory and overwrites it.
"""
import json
import os
import re
import shutil
import sys

path, wanted = sys.argv[1], json.loads(sys.argv[2])
with open(path, encoding="utf-8", errors="surrogateescape", newline="") as f:
    text = f.read()

section = re.search(r'^(\t*)"CompatToolMapping"\n\1\{\n(.*?)^\1\}\n', text, re.M | re.S)
if section:
    indent, body, at = section[1], section[2], section.start(2)
else:
    steam = re.search(r'^(\t*)"Steam"\n\1\{\n', text, re.M)
    if not steam:
        sys.exit(f"{path}: no Steam section, leaving it alone")
    indent, body, at = steam[1] + "\t", "", steam.end()

have = set(re.findall(rf'^{indent}\t"(\d+)"\n', body, re.M))
missing = {app: tool for app, tool in wanted.items() if app not in have}
if not missing:
    sys.exit()

t = indent + "\t"
new = "".join(
    f'{t}"{app}"\n{t}{{\n{t}\t"name"\t\t"{tool}"\n{t}\t"config"\t\t""\n{t}\t"priority"\t\t"250"\n{t}}}\n'
    for app, tool in missing.items()
)
if not section:
    new = f'{indent}"CompatToolMapping"\n{indent}{{\n{new}{indent}}}\n'

tmp = path + ".nix-tmp"
with open(tmp, "w", encoding="utf-8", errors="surrogateescape", newline="") as f:
    f.write(text[:at] + new + text[at:])
shutil.copymode(path, tmp)
os.replace(tmp, path)
print("set", ", ".join(f"{app} -> {tool}" for app, tool in missing.items()))
