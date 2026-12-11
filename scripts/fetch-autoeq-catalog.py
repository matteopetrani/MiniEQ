#!/usr/bin/env python3
"""Builds Resources/AutoEQCatalog.json from the AutoEq results repository.

Each entry is one headphone model measured by one source: its preamp and its
parametric filters. AutoEq's ParametricEQ.txt files use the
"8_PEAKING_WITH_SHELVES" config (low shelf 105 Hz, high shelf 10 kHz, both
Q 0.7, plus 8 peaks), which is exactly what autoeq.app gives for
"eqMac (Expert Equalizer)".

Usage:  python3 scripts/fetch-autoeq-catalog.py [--limit N] [--workers N]

The file list comes from AutoEq's results/INDEX.md and every file from
raw.githubusercontent.com, so the GitHub API (and its rate limit) is not used.

Only the standard library is used, so it runs anywhere python3 exists.
AutoEq is MIT-licensed (https://github.com/jaakkopasanen/AutoEq); the
measurements belong to their respective publishers (Rtings, oratory1990,
Crinacle, …). Keep the attribution if you publish the catalog.
"""

import argparse
import concurrent.futures as futures
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

REPO = "jaakkopasanen/AutoEq"
RAW = f"https://raw.githubusercontent.com/{REPO}/master/"
# "- [Model](./source/[rig ]form/Model) by source[ on rig]"
INDEX_RE = re.compile(r"^- \[.*\]\((\./.*)\) by ")
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "AutoEQCatalog.json")

PREAMP_RE = re.compile(r"Preamp:\s*(-?[\d.]+)\s*dB", re.IGNORECASE)
FILTER_RE = re.compile(
    r"Filter\s*\d+\s*:\s*ON\s+([A-Z]+)\s+Fc\s+(-?[\d.]+)\s*Hz"
    r"(?:\s+Gain\s+(-?[\d.]+)\s*dB)?"
    r"(?:\s+Q\s+(-?[\d.]+))?",
    re.IGNORECASE,
)
# AutoEq writes "LSC"/"HSC"; MiniEQ uses the short names.
TYPE_MAP = {
    "PK": "PK", "PEQ": "PK", "MODAL": "PK",
    "LS": "LS", "LSC": "LS", "LOWSHELF": "LS",
    "HS": "HS", "HSC": "HS", "HIGHSHELF": "HS",
    "NO": "NO", "NOTCH": "NO",
    "LP": "LP", "LPQ": "LP", "HP": "HP", "HPQ": "HP",
}
FORMS = ("over-ear", "in-ear", "earbud")


def fetch(url: str, timeout: int = 30, attempts: int = 4) -> bytes:
    request = urllib.request.Request(url, headers={"User-Agent": "MiniEQ-catalog-builder"})
    for attempt in range(attempts):
        try:
            with urllib.request.urlopen(request, timeout=timeout) as response:
                return response.read()
        except urllib.error.HTTPError as error:
            if error.code == 404 or attempt == attempts - 1:
                raise
        except (OSError, TimeoutError):
            if attempt == attempts - 1:
                raise
        time.sleep(1.5 * (attempt + 1))
    raise RuntimeError("unreachable")


def result_paths() -> list[str]:
    """ParametricEQ.txt paths for every result listed in results/INDEX.md."""
    paths = []
    for line in fetch(RAW + "results/INDEX.md").decode("utf-8").splitlines():
        match = INDEX_RE.match(line)
        if not match:
            continue
        folder = urllib.parse.unquote(match.group(1)[2:])  # drop "./"
        model = folder.rsplit("/", 1)[-1]
        paths.append(f"results/{folder}/{model} ParametricEQ.txt")
    return paths


class Manufacturers:
    """Brand lookup from AutoEq's own dbtools/manufacturers.tsv: one brand per
    line, canonical name first, then aliases."""

    def __init__(self, text: str):
        self.names: list[tuple[str, str]] = []
        for line in text.splitlines():
            names = [n.strip() for n in line.split("\t") if n.strip()]
            for name in names:
                self.names.append((name.lower(), names[0]))
        # Longest alias first, so "Final Audio" wins over "Final".
        self.names.sort(key=lambda pair: len(pair[0]), reverse=True)

    def brand(self, model: str) -> str:
        lowered = model.lower()
        for alias, canonical in self.names:
            if lowered == alias or lowered.startswith(alias + " "):
                return canonical
        return model.split(" ")[0]


def parse(path: str, text: str, manufacturers: Manufacturers) -> dict | None:
    preamp = PREAMP_RE.search(text)
    filters = []
    for kind, freq, gain, q in FILTER_RE.findall(text):
        mapped = TYPE_MAP.get(kind.upper())
        if not mapped:
            continue
        gain_value = float(gain) if gain else 0.0
        q_value = float(q) if q else (0.71 if mapped in ("LP", "HP") else 0.7)
        filters.append(f"{mapped},{float(freq):.0f},{gain_value:.1f},{q_value:.2f}")
    if not filters:
        return None

    # results/<source>/[<rig> ]<form>/<model>/<model> ParametricEQ.txt
    parts = path.split("/")
    model = parts[-2]
    source = parts[1]
    form_dir = parts[-3] if len(parts) >= 5 else ""
    form = next((f for f in FORMS if form_dir.endswith(f)), "")
    rig = form_dir[: -len(form)].strip() if form else form_dir
    if rig:
        source = f"{source} ({rig})"

    return {
        "m": model,
        "b": manufacturers.brand(model),
        "s": source,
        "c": form,
        "p": round(float(preamp.group(1)), 1) if preamp else 0.0,
        "f": ";".join(filters),
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--limit", type=int, default=0, help="stop after N files (debugging)")
    parser.add_argument("--workers", type=int, default=16)
    parser.add_argument("--out", default=OUT)
    args = parser.parse_args()

    manufacturers = Manufacturers(fetch(RAW + "dbtools/manufacturers.tsv").decode("utf-8"))
    files = result_paths()
    print(f"{len(files)} results listed in INDEX.md", file=sys.stderr)
    if args.limit:
        files = files[: args.limit]
    print(f"Fetching {len(files)} profiles…", file=sys.stderr)

    entries = []
    failures = 0

    def work(path: str):
        try:
            text = fetch(RAW + urllib.parse.quote(path)).decode("utf-8", "replace")
            return parse(path, text, manufacturers)
        except Exception as error:  # noqa: BLE001 - report and continue
            print(f"  ! {path}: {error}", file=sys.stderr)
            return None

    with futures.ThreadPoolExecutor(max_workers=args.workers) as pool:
        for done, entry in enumerate(pool.map(work, files), 1):
            if entry:
                entries.append(entry)
            else:
                failures += 1
            if done % 500 == 0:
                print(f"  {done}/{len(files)}", file=sys.stderr)

    entries.sort(key=lambda e: (e["m"].lower(), e["s"].lower()))
    catalog = {
        "version": 2,
        "source": f"https://github.com/{REPO}",
        "config": "8_PEAKING_WITH_SHELVES (autoeq.app: eqMac Expert Equalizer)",
        "license": "MIT (AutoEq); measurements belong to their publishers",
        "count": len(entries),
        "profiles": entries,
    }
    with open(args.out, "w", encoding="utf-8") as handle:
        json.dump(catalog, handle, ensure_ascii=False, separators=(",", ":"))
    size = os.path.getsize(args.out)
    print(f"Wrote {len(entries)} profiles ({failures} failures), {size/1024/1024:.2f} MB -> {args.out}",
          file=sys.stderr)
    return 0 if entries and failures < len(files) * 0.05 else 1


if __name__ == "__main__":
    raise SystemExit(main())
