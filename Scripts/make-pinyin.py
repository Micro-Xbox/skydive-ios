#!/usr/bin/env python3
"""Derive the offline keyboard's single-character index from Unicode 15.1 Unihan.

Run against the local Debian unicode-data package only. CI uses the checked-in
derived data, not a network download. See Examples/PadKeyboard/Unicode-License.txt.
"""
import bz2
from collections import defaultdict
from pathlib import Path
import re
import unicodedata

root = Path("/usr/share/unicode")
output = Path(__file__).resolve().parents[1] / "Examples/PadKeyboard/Pinyin.tsv"
freq = {}
data = defaultdict(dict)


def entries(name):
    with bz2.open(root / ("Unihan_" + name + ".txt.bz2"), "rt", encoding="utf8") as source:
        if "Unicode version: 15.1.0" not in "".join(next(source) for _ in range(8)):
            raise ValueError("Expected Unicode 15.1.0")
        for line in source:
            if not line.startswith("U+"):
                continue
            code, key, field = line.strip().split("\t")
            point = int(code[2:], 16)
            if 0x4E00 <= point <= 0x9FFF:
                yield chr(point), key, field


def add(char, raw, weight):
    plain = unicodedata.normalize("NFD", raw.lower()).replace("u\u0308", "v")
    syllable = "".join(c for c in plain if c.isascii() and c.isalpha())
    if syllable:
        data[syllable][char] = max(weight, data[syllable].get(char, 0))


for char, key, field in entries("DictionaryLikeData"):
    if key == "kFrequency":
        freq[char] = int(field)
for char, key, field in entries("Readings"):
    if key == "kHanyuPinlu":
        for syllable, count in re.findall(r"([^ ()]+)\((\d+)\)", field):
            add(char, syllable, int(count))
    if key == "kMandarin":
        for syllable in field.split():
            add(char, syllable, 0)

def common_simplified(c):
    try:
        c.encode("gb2312")
        return True
    except UnicodeEncodeError:
        return False


with output.open("w", encoding="utf8") as dest:
    dest.write("# Derived from Unihan 15.1.0 © 2023 Unicode, Inc. See Unicode-License.txt.\n")
    for syllable in sorted(data):
        characters = sorted(data[syllable], key=lambda c: (not common_simplified(c), -data[syllable][c], freq.get(c, 10), c))
        dest.write(syllable + "\t" + "".join(characters) + "\n")
print(len(data), "syllables,", len(set().union(*data.values())), "unique Han characters")
