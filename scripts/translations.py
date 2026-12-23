#!/usr/bin/env python3
"""Keeps every translation of the app and the website complete and consistent.

English is the source: the app's String Catalogs (App/Localizable.xcstrings,
App/InfoPlist.xcstrings, HitherCore's Localizable.xcstrings) and the site's
docs/_data/i18n/en.json. Languages are the rows of docs/_data/languages.yml;
the app also has en-AU, en-CA and en-GB, copied from English.

  scripts/translations.py export         strings some language still lacks -> scratch/translations/source.json
                                         (delete a changed string's translations first; a changed app
                                         string has a new key, so it is always exported)
  scripts/translations.py import <dir>   merge <dir>/<code>.json ({"id": "text"}, ids from the last export),
                                         then mark right-to-left text, write the site's menu labels and
                                         language folders, and check
  scripts/translations.py check          fail if anything is missing or inconsistent (release.sh runs it)
"""
import json
import re
import sys
import unicodedata
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CATALOGS = {
    "a": ROOT / "App/Localizable.xcstrings",
    "p": ROOT / "App/InfoPlist.xcstrings",
    "c": ROOT / "Core/Sources/HitherCore/Resources/Localizable.xcstrings",
}
DOCS = ROOT / "docs"
SITE = DOCS / "_data/i18n"
MENU = DOCS / "_data/menu.json"
SOURCE = ROOT / "scratch/translations/source.json"
ENGLISH_VARIANTS = ["en-AU", "en-CA", "en-GB"]
UNTRANSLATED = {"Hither", "XXXX-XXXX-XXXX-XXXX"}

# The menu labels the site shows, taken from the app so they always match it.
MENU_LABELS = {
    "bring_both": ("c", "Bring Both Here"),
    "devices": ("a", "Devices"),
    "other_mac": ("a", "Other Mac"),
    "link_other_mac": ("a", "Link Your Other Mac…"),
    "link": ("a", "Link"),
    "let_go_asleep": ("a", "Let Go When This Mac Sleeps or Shuts Down"),
    "launch_at_login": ("a", "Launch at Login"),
    "check_updates": ("a", "Check for Updates…"),
    "report_issue": ("a", "Report an Issue…"),
    "quit": ("a", "Quit Hither"),
}
# Text that names a button or menu item: (part of the English, the labels it names).
QUOTED_LABELS = [
    ("then click Link on both", ["Link"]),
    ("Clicked Link on", ["Link"]),
    ("Now click Link on", ["Link"]),
    ("then click Try Again", ["Try Again"]),
    ("choose Let Go in Hither's menu", ["Let Go"]),
    ("Choose yours under Devices", ["Devices"]),
    ("choose Other Mac › Link Your Other Mac…", ["Other Mac", "Link Your Other Mac…"]),
    ("› Use a Code Instead › Type a Code", ["Use a Code Instead", "Type a Code From Your Other Mac"]),
]
SPECIFIER = re.compile(r"%(?:\d+\$)?@")
# macOS sets a text's direction from its first letter, so right-to-left text that
# starts with "Hither" or a device's name needs an invisible mark in front.
RIGHT_TO_LEFT_MARK = "\u200f"
MARKUP = re.compile(r"\{/?\w+\}|</?\w+>")


def languages():
    rows = re.findall(r'^- \{ code: "?([\w-]+)"?,.*?slug: "?([\w-]*)"?,', (DOCS / "_data/languages.yml").read_text(), re.M)
    return dict(rows)


def right_to_left():
    return set(re.findall(r'^- \{ code: "?([\w-]+)"?,.*?dir: rtl\b', (DOCS / "_data/languages.yml").read_text(), re.M))


def directed(code, text, rtl):
    """The text as the app needs it: see RIGHT_TO_LEFT_MARK."""
    if code not in rtl:
        return text
    text = text.lstrip(RIGHT_TO_LEFT_MARK)
    first = next((unicodedata.bidirectional(c) for c in SPECIFIER.sub("A", text) if c.isalpha()), "R")
    return text if first in ("R", "AL") else RIGHT_TO_LEFT_MARK + text


def load(path):
    return json.loads(path.read_text()) if path.exists() else {}


def save(path, data, separators=(",", ": ")):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2, separators=separators) + "\n")


def save_catalog(path, data):
    # Xcode's own layout (which may lack a final newline), so its edits diff cleanly.
    ending = "\n" if path.read_text().endswith("\n") else ""
    for entry in data["strings"].values():
        if "localizations" in entry:
            entry["localizations"] = dict(sorted(entry["localizations"].items()))
    text = json.dumps(data, ensure_ascii=False, indent=2, separators=(",", " : "))
    path.write_text(re.sub(r"\{\}", "{\n\n    }", text) + ending)


def value(entry, code):
    return entry.get("localizations", {}).get(code, {}).get("stringUnit", {}).get("value")


def translatable(catalog):
    """key -> (entry, English text) for everything that needs translating."""
    return {k: (e, value(e, "en") or k) for k, e in catalog["strings"].items()
            if k not in UNTRANSLATED and e.get("shouldTranslate", True)}


def export():
    codes = [c for c in languages() if c != "en"]
    out = {}
    for prefix, path in CATALOGS.items():
        for i, (key, (entry, english)) in enumerate(translatable(load(path)).items(), 1):
            if any(value(entry, c) is None for c in codes):
                out[f"{prefix}{i}"] = {"key": key, "text": english, **({"note": entry["comment"]} if "comment" in entry else {})}
    site = {c: load(SITE / f"{c}.json") for c in codes}
    for key, english in load(SITE / "en.json").items():
        if any(key not in site[c] for c in codes):
            out[key] = {"key": key, "text": english}
    save(SOURCE, out)
    print(f"{len(out)} strings to translate in {SOURCE.relative_to(ROOT)}")


def merge(folder):
    source, codes, rtl = load(SOURCE), languages(), right_to_left()
    catalogs = {p: load(path) for p, path in CATALOGS.items()}

    def put(prefix, key, code, text):
        entry = catalogs[prefix]["strings"][key]
        entry.setdefault("localizations", {})[code] = {"stringUnit": {"state": "translated", "value": directed(code, text, rtl)}}

    for file in sorted(Path(folder).glob("*.json")):
        code = file.stem
        if code not in codes:
            continue
        site = load(SITE / f"{code}.json")
        for id_, text in load(file).items():
            if id_ not in source:
                sys.exit(f"{file}: unknown id {id_}")
            if re.fullmatch(r"[acp]\d+", id_):
                put(id_[0], source[id_]["key"], code, text)
            else:
                site[id_] = text
        save(SITE / f"{code}.json", {k: site[k] for k in load(SITE / "en.json") if k in site})
    for prefix, catalog in catalogs.items():
        for key, (_, english) in translatable(catalog).items():
            for code in ENGLISH_VARIANTS:
                put(prefix, key, code, english)
            for code in rtl:
                if text := value(catalog["strings"][key], code):
                    put(prefix, key, code, text)
        save_catalog(CATALOGS[prefix], catalog)
    save(MENU, site_menu(catalogs, codes))
    for code, slug in codes.items():
        page = DOCS / slug / "index.html"
        page.parent.mkdir(exist_ok=True)
        page.write_text(f'---\nlayout: home\nlang: "{code}"\n---\n')


def site_menu(catalogs, codes):
    menu = {}
    for code in codes:
        def text(prefix, key):
            entry = catalogs[prefix]["strings"][key]
            return (value(entry, code) or value(entry, "en") or key).lstrip(RIGHT_TO_LEFT_MARK)
        labels = {name: text(p, key) for name, (p, key) in MENU_LABELS.items()}
        for kind in ("Keyboard", "Mouse"):
            labels[f"bring_{kind.lower()}"] = text("c", "Bring %@ Here").replace("%@", text("c", kind))
        labels["send_to"] = text("a", "Send to %@").replace("%@", "{mac}")
        labels["on_mac"] = text("c", "%@: on %@").replace("%1$@", "{device}").replace("%2$@", "{mac}")
        menu[code] = labels
    return menu


def check():
    problems, codes, rtl = [], languages(), right_to_left()
    catalogs = {p: load(path) for p, path in CATALOGS.items()}
    labels = {k: e for k, (e, _) in translatable(catalogs["a"]).items()}
    for prefix, catalog in catalogs.items():
        for key, (entry, english) in translatable(catalog).items():
            for code in [c for c in codes if c != "en"] + ENGLISH_VARIANTS:
                text = value(entry, code)
                where = f"{code} {CATALOGS[prefix].name} “{key[:50]}”"
                if not text or not text.strip():
                    problems.append(f"{where}: missing")
                    continue
                if text != directed(code, text, rtl):
                    problems.append(f"{where}: needs a right-to-left mark in front: {text}")
                want, got = set(SPECIFIER.findall(english)), set(SPECIFIER.findall(text))
                # A sentence that names the devices twice may name them once.
                if got != want and not ("While another Mac has the" in key and got == {"%1$@"}):
                    problems.append(f"{where}: arguments {sorted(got)}, not {sorted(want)}")
                if english.endswith("…") != text.endswith("…"):
                    problems.append(f"{where}: “…” at the end differs: {text}")
                for part, names in QUOTED_LABELS:
                    for name in names if part in key else []:
                        label = (value(labels[name], code) or name).strip(f"…{RIGHT_TO_LEFT_MARK} ")
                        if label not in text:
                            problems.append(f"{where}: doesn't name “{label}” as the app does: {text}")
    english_site = load(SITE / "en.json")
    for code, slug in codes.items():
        site = load(SITE / f"{code}.json")
        if set(site) != set(english_site):
            problems.append(f"{code} site: missing or extra {sorted(set(site) ^ set(english_site))}")
        for key in set(site) & set(english_site):
            if sorted(MARKUP.findall(site[key])) != sorted(MARKUP.findall(english_site[key])):
                problems.append(f"{code} site {key}: placeholders or tags differ from the English")
            if not site[key].strip():
                problems.append(f"{code} site {key}: empty")
        if not (DOCS / slug / "index.html").exists():
            problems.append(f"{code} site: no page")
    if load(MENU) != site_menu(catalogs, codes):
        problems.append("docs/_data/menu.json differs from the app's menu: run scripts/translations.py import <empty folder>")
    print("\n".join(problems) or f"All {len(codes) + len(ENGLISH_VARIANTS)} languages complete and consistent.")
    return not problems


if __name__ == "__main__":
    command = sys.argv[1:]
    if command == ["export"]:
        export()
    elif len(command) == 2 and command[0] == "import":
        merge(command[1])
        sys.exit(not check())
    elif command == ["check"]:
        sys.exit(not check())
    else:
        sys.exit(__doc__)
