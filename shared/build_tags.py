"""Run python shared/build_tags.py db.text.json.gz with the pinned release asset."""
import gzip
import hashlib
import json
import sys
from pathlib import Path

source = Path(sys.argv[1]).read_bytes()
if hashlib.sha256(source).hexdigest() != "05ac55a60799901e6ebcbefcdc94008b629e5bac6cc48d8d566813c86bceba94":
    raise ValueError("Expected EhTagTranslation/Database v7.30610.1 db.text.json.gz")
database = json.loads(gzip.decompress(source))
entries = {
    "_source": "EhTagTranslation/Database contributors · https://github.com/EhTagTranslation/Database/releases/tag/v7.30610.1",
    "_license": "CC BY-NC-SA 3.0 CN · https://creativecommons.org/licenses/by-nc-sa/3.0/cn/",
    "_changes": "CatViewer extracts display names, normalizes keys and omits descriptions, links and unchanged names.",
}
for group in database["data"]:
    namespace = group["namespace"]
    if namespace == "rows":
        continue
    for raw, value in group["data"].items():
        name = value["name"].strip()
        if name and name != raw:
            key = raw.lower().replace("_", " ").strip()
            entries[f"{namespace}:{key}"] = name
output = Path(__file__).parent / "tags" / "TagTranslations.json"
output.write_text(json.dumps(entries, ensure_ascii=False, sort_keys=True, indent=1) + "\n", encoding="utf-8", newline="\n")
print(len(entries) - 3, "translations")
