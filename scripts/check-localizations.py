#!/usr/bin/env python3
"""Check Localizable.strings parity across all bundled languages.

Every Resources/<lang>.lproj/Localizable.strings must define exactly the
same keys as en.lproj (no missing, no extra, no duplicates), and each
value must carry the same printf-style format specifiers as the English
value (so a translation cannot drop or add a %@ the code passes).
Exits non-zero and prints every mismatch.

Usage: python3 scripts/check-localizations.py
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "Resources"

ENTRY = re.compile(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";\s*$')
SPEC = re.compile(r'%(?:\d+\$)?[-+ #0]*\d*(?:\.\d+)?(?:hh|h|ll|l|z|t|j)?[@diouxXeEfFgGaAcCsSp%]')


def parse(path):
    entries = {}
    duplicates = []
    malformed = []
    for lineno, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = line.strip()
        if not line or line.startswith("//") or line.startswith("/*"):
            continue
        m = ENTRY.match(line)
        if not m:
            malformed.append(f"{path.name}:{lineno}: {line}")
            continue
        key, value = m.groups()
        if key in entries:
            duplicates.append(key)
        entries[key] = value
    return entries, duplicates, malformed


def specifiers(value):
    # %% is a literal percent, not an argument.
    return [s for s in SPEC.findall(value) if s != "%%"]


def main():
    langs = sorted(p.name[: -len(".lproj")] for p in RESOURCES.glob("*.lproj"))
    if "en" not in langs:
        print("en.lproj not found", file=sys.stderr)
        return 1
    reference, ref_dup, ref_bad = parse(RESOURCES / "en.lproj" / "Localizable.strings")
    problems = [f"en: duplicate key {k}" for k in ref_dup]
    problems += [f"en: malformed line {m}" for m in ref_bad]
    for lang in langs:
        if lang == "en":
            continue
        entries, duplicates, malformed = parse(
            RESOURCES / f"{lang}.lproj" / "Localizable.strings")
        problems += [f"{lang}: duplicate key {k}" for k in duplicates]
        problems += [f"{lang}: malformed line {m}" for m in malformed]
        for key in sorted(reference.keys() - entries.keys()):
            problems.append(f"{lang}: missing key {key}")
        for key in sorted(entries.keys() - reference.keys()):
            problems.append(f"{lang}: extra key {key}")
        for key in sorted(reference.keys() & entries.keys()):
            want, got = specifiers(reference[key]), specifiers(entries[key])
            if want != got:
                problems.append(
                    f"{lang}: format specifiers for {key}: en={want} {lang}={got}")
    if problems:
        print("\n".join(problems))
        print(f"check-localizations: {len(problems)} problem(s) "
              f"across {len(langs)} languages", file=sys.stderr)
        return 1
    print(f"check-localizations: {len(langs)} languages, "
          f"{len(reference)} keys each, parity OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
