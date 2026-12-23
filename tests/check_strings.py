#!/usr/bin/env python3
"""Verify Localizable.strings parity across all 11 languages.

Every language must define exactly the same keys, with the same
format specifiers (%@, %ld, %lu, %d, %.1fx, ...) in the same order,
and no duplicate keys. Usage: python3 tests/check_strings.py
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LANGS = ["en", "ja", "zh-Hans", "zh-Hant", "ko", "es", "fr", "de",
         "pt", "it", "ru"]
ENTRY = re.compile(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";\s*$')
SPEC = re.compile(r"%(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?(?:hh|h|ll|l|z|t|j)?[@diouxXeEfFgGaAcCsSp%]")


def parse(path):
    entries = {}
    for number, line in enumerate(
            path.read_text(encoding="utf-8").splitlines(), 1):
        line = line.strip()
        if not line or line.startswith("//") or line.startswith("/*"):
            continue
        match = ENTRY.match(line)
        if not match:
            raise SystemExit(f"{path}:{number}: unparseable line: {line!r}")
        key, value = match.groups()
        if key in entries:
            raise SystemExit(f"{path}:{number}: duplicate key {key!r}")
        entries[key] = value
    return entries


def main():
    tables = {}
    for lang in LANGS:
        path = ROOT / "Resources" / f"{lang}.lproj" / "Localizable.strings"
        tables[lang] = parse(path)
        print(f"{lang}: {len(tables[lang])} keys")
    reference = tables["en"]
    failed = False
    for lang in LANGS[1:]:
        table = tables[lang]
        for key in sorted(set(reference) - set(table)):
            print(f"{lang}: missing {key!r}")
            failed = True
        for key in sorted(set(table) - set(reference)):
            print(f"{lang}: extra {key!r}")
            failed = True
        for key in sorted(set(reference) & set(table)):
            ref_specs = SPEC.findall(reference[key])
            specs = SPEC.findall(table[key])
            if ref_specs != specs:
                print(f"{lang}: {key!r} format {specs} != en {ref_specs}")
                failed = True
    if failed:
        raise SystemExit("strings parity FAILED")
    print("strings parity OK")


if __name__ == "__main__":
    main()
