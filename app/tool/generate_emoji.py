# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Run python3 tool/generate_emoji.py [source-directory] from app/."""

from http.client import IncompleteRead
import hashlib
import io
import json
from pathlib import Path
import re
import sys
import time
import unicodedata
import xml.etree.ElementTree as ET
from urllib.request import urlopen

APP = Path(__file__).resolve().parents[1]
CACHE = APP / ".dart_tool/emoji"
KAOMOJI = ("https://raw.githubusercontent.com/kaomojikan/kaomoji-data/"
           "60c92ea4e85279ad42ff525e9a40464ebeb1003e/")
CLDR = "https://raw.githubusercontent.com/unicode-org/cldr/release-48/common/"
# Extra CLDR locales, each with SHA-256 for annotations and annotationsDerived.
# English names are included in emoji-test.txt. CLDR uses underscores in filenames.
LOCALES = [
    ("zh", "92389f71659998736530c72d4dcc86e453fe0be170cde5c5ad27094cab2a2de8",
     "777acebb7c4ed103c34f5605881a2537656e0a17d9d1127518da7cd54f612bcc"),
]
FILES = {
    "emoji-test.txt": ("https://www.unicode.org/Public/17.0.0/emoji/emoji-test.txt",
                       "1d8a944f88d7952f7ef7c5167fef3c67995bcae24543949710231b03a201acda"),
    # https://www.unicode.org/license.txt changes annually, even for old tags.
    "unicode.LICENSE": ((APP / "tool/licenses/unicode.txt").as_uri(),
                        "03a3b92269da0ea598414e4bd3a1684731ab824ee00c25069f1229c8df07210d"),
    "kaomoji.json": (KAOMOJI + "kaomoji.json",
                     "22721e1b31d60fee5a9bd9f26c8639ab4efee2e6c01cec3f674f0e0d1d3aea2b"),
    "kaomoji.LICENSE": (KAOMOJI + "LICENSE",
                        "08cb2c981c94a80ef0b80be68cdec72e54faa8d81c96e3476a23955eb9ba8a3b"),
}


def download(url):
    for attempt in range(3):
        try:
            with urlopen(url, timeout=60) as response:
                return response.read()
        except (OSError, IncompleteRead):
            if attempt == 2:
                raise
            time.sleep(2 ** attempt)


def source(name):
    url, checksum = FILES[name]
    cached = CACHE / name
    if len(sys.argv) > 1:
        data = (Path(sys.argv[1]) / name).read_bytes()
    else:
        if cached.is_file():
            data = cached.read_bytes()
            if hashlib.sha256(data).hexdigest() == checksum:
                return data.decode()
        data = download(url)
    if hashlib.sha256(data).hexdigest() != checksum:
        raise ValueError(f"Review changed source and license before updating {name}")
    CACHE.mkdir(parents=True, exist_ok=True)
    cached.write_bytes(data)
    return data.decode()


def literal(value):
    if isinstance(value, list):
        return '[' + ', '.join(map(literal, value)) + ']'
    text = json.dumps(value, ensure_ascii=False).replace('$', r'\$')
    if "'" in value:
        return text
    return "'" + text[1:-1].replace(r'\"', '"') + "'"


def annotations(locale, primary, derived):
    names, keywords = {}, {}
    for folder, suffix, checksum in [
        ("annotations", "", primary), ("annotationsDerived", "-derived", derived)
    ]:
        if not checksum:
            continue
        filename = f"{locale}{suffix}.xml"
        FILES[filename] = (f"{CLDR}{folder}/{locale}.xml", checksum)
        for annotation in ET.fromstring(source(filename)).iter("annotation"):
            if annotation.text in (None, "↑↑↑", "∅∅∅"):
                continue
            target = names if annotation.get("type") == "tts" else keywords
            target[annotation.get("cp")] = annotation.text
    return names, keywords


translations = {tag: annotations(tag, primary, derived)
                for tag, primary, derived in LOCALES}

groups = {}
variants = {}
for line in source("emoji-test.txt").splitlines():
    if line.startswith("# group: "):
        category = line[9:].split()[0].lower()
        category = {"activities": "activity"}.get(category, category)
    if "; fully-qualified" not in line:
        continue
    glyph, _, name = line.split("# ", 1)[1].split(" ", 2)
    if "skin tone" in name:
        base = re.sub(r"[a-z-]+ skin tone,? ?", "", name).rstrip(": ,")
        base = base.removesuffix(": person, person")
        variants[base].append(glyph)
    else:
        groups.setdefault(category, []).append((glyph, name))
        variants[name] = []

# Merge closely related Japanese tags into compact, localized picker tabs.
tags = {
    "happy": "egao ureshii tehepero",
    "cute": "cute ryosangata",
    "love": "suki tereru",
    "animals": "animal nadenade",
    "surprise": "bikkuri chira",
    "cheer": "ouen kirakira",
    "sad": "cry taoreru",
    "angry": "okoru nageru",
    "sleep": "nemui",
    "food": "mogumogu",
    "other": "copype otaku emoji",
}
labels = {tag: key for key, values in tags.items() for tag in values.split()}
faces = {label: [] for label in tags}
seen = set()
for row in json.loads(source("kaomoji.json")):
    text = row["text"].strip()
    tag = row["categories"][0]
    # Skip multi-line ASCII art, control characters and invisible formatting.
    if tag == "aa" or not text or len(text) > 36 or text in seen:
        continue
    # Older Python Unicode tables classify newer symbols as unassigned (Cn).
    if any(unicodedata.category(c) in {"Cc", "Cf", "Cs", "Co"} for c in text):
        continue
    seen.add(text)
    faces[labels[tag]].append(text)

out = APP / "lib/ui_features/chat/emoji/generated/emoji_catalogue.dart"
with io.StringIO() as f:
    def emit(line):
        print(line, file=f)

    emit("// Do not edit. Generated by tool/generate_emoji.py.")
    emit("// Sources: Unicode Emoji 17.0, CLDR 48 and Kaomojikan.")
    emit("// Licenses for the two data sets are included below.")
    emit("// dart format off")
    emit("part of '../emoji_data.dart';")
    for key in ("unicode", "kaomoji"):
        emit(f"const {key}License = r'''{source(key + '.LICENSE')}''';")
    emit("const _catalogue = <EmojiCategory, List<EmojiEntry>>{")
    for group, entries in groups.items():
        emit(f"  EmojiCategory.{group}: [")
        for glyph, name in entries:
            extra = ", " + literal(variants[name]) if variants[name] else ""
            emit(f"    EmojiEntry({literal(glyph)}, {literal(name)}{extra}),")
        emit("  ],")
    emit("};")
    emit("const _annotations = <String, Map<String, _Annotation>>{")
    for locale, (names, keywords) in translations.items():
        emit(f"  {literal(locale)}: {{")
        for entries in groups.values():
            for glyph, _ in entries:
                key = glyph.replace("\ufe0f", "")
                if key not in names and key not in keywords:
                    continue
                title = names.get(key, "")
                words = [w for w in keywords.get(key, "").split(" | ") if w != title]
                emit(f"    {literal(glyph)}: (name: {literal(title)}, keywords: {literal(' '.join(words))}),")
        emit("  },")
    emit("};")
    emit("const kaomojiGroups = <KaomojiCategory, List<String>>{")
    for label, items in faces.items():
        emit(f"  KaomojiCategory.{label}: [")
        for item in items:
            emit(f"    {literal(item)},")
        emit("  ],")
    emit("};")
    data = f.getvalue().encode("utf-8")

if not out.exists() or out.read_bytes() != data:
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(data)
    print(f"Generated {out.relative_to(APP)}")
