"""Compare repeated production source lines. Run from repo root with Python 3.10+."""
from collections import Counter
from io import BytesIO
from pathlib import Path
import subprocess
import sys
import tarfile

ROOTS = ("android/app/src/main/java", "ios/CatViewer", "src", "src-tauri/src")
EXTENSIONS = {".kt", ".swift", ".ts", ".rs"}


def sources(ref):
    if ref:
        data = subprocess.check_output(["git", "archive", ref, *ROOTS])
        with tarfile.open(fileobj=BytesIO(data)) as archive:
            for item in archive:
                if item.isfile() and Path(item.name).suffix in EXTENSIONS:
                    yield item.name, archive.extractfile(item).read().decode()
    else:
        for root in ROOTS:
            for path in sorted(Path(root).rglob("*")):
                if path.suffix in EXTENSIONS:
                    yield path.as_posix(), path.read_text(encoding="utf-8")


def repeated(ref):
    # Within each language, charge a later copy once per line, even for overlapping matches.
    seen = set()
    counts = Counter()
    for name, source in sorted(sources(ref)):
        file = Path(name)
        if file.name == "tests.rs" or file.name.endswith("_tests.rs"):
            continue
        lines = [line.strip() for line in source.splitlines()]
        lines = [line for line in lines if line and not line.startswith(("//", "/**", "* ", "import ", "use "))]
        copies = set()
        for start in range(len(lines) - 5):
            block = tuple(lines[start:start + 6])
            if sum(map(len, block)) < 100:
                continue
            key = file.suffix, block
            if key in seen:
                copies.update(range(start, start + 6))
            else:
                seen.add(key)
        counts[file.parts[0]] += len(copies)
    return counts


if __name__ == "__main__":
    for revision in sys.argv[1:] or ["v2.1.15", "-"]:
        result = repeated(None if revision == "-" else revision)
        print(revision, dict(result), "total", result.total())
