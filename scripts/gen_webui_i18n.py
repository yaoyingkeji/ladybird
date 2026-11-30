#!/usr/bin/env python3
"""Regenerate the WebUI translation dictionary in ``i18n.js`` from Qt Linguist.

``UI/Qt/translations/ladybird_zh_CN.ts`` is the only source of translations.
Only the region between the two marker comments in
``Base/res/ladybird/about-pages/i18n.js`` is rewritten; the runtime around it
is maintained by hand.

Usage::

    python3 scripts/gen_webui_i18n.py             # regenerate in place
    python3 scripts/gen_webui_i18n.py --check     # verify only (for CI)

Paths default to the repository containing this script, and can be overridden
with ``--ts`` and ``--i18n``.
"""

from __future__ import annotations

import argparse
import difflib
import json
import re
import sys
import xml.etree.ElementTree as ET
from collections import Counter
from pathlib import Path

BEGIN_MARKER = "// BEGIN GENERATED TRANSLATIONS"
END_MARKER = "// END GENERATED TRANSLATIONS"
WEBUI_CONTEXT = "WebUI"
ENTRY_INDENT = " " * 12
PLACEHOLDER_RE = re.compile(r"\{[^{}]*\}")

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_TS = REPO_ROOT / "UI" / "Qt" / "translations" / "ladybird_zh_CN.ts"
DEFAULT_I18N = REPO_ROOT / "Base" / "res" / "ladybird" / "about-pages" / "i18n.js"


class GenerationError(Exception):
    """Bad input that must not result in a partially updated i18n.js."""


def element_text(element: ET.Element) -> str:
    """Return the translated text, including Qt's ``<byte value="…">`` nodes."""
    parts = [element.text or ""]
    for child in element:
        if child.tag == "byte":
            parts.append(child.get("value", ""))
        else:
            parts.append(element_text(child))
        parts.append(child.tail or "")
    return "".join(parts)


def read_ts(ts_path: Path) -> tuple[dict[str, str], int]:
    """Extract finished WebUI translations; report how many messages were skipped."""
    try:
        root = ET.parse(ts_path).getroot()
    except (OSError, ET.ParseError) as error:
        raise GenerationError(f"cannot read {ts_path}: {error}") from error

    contexts = [
        context
        for context in root.findall("context")
        if (context.findtext("name") or "").strip() == WEBUI_CONTEXT
    ]
    if len(contexts) != 1:
        raise GenerationError(
            f"expected exactly one {WEBUI_CONTEXT!r} context in {ts_path}, found {len(contexts)}"
        )

    translations: dict[str, str] = {}
    skipped = 0
    for message in contexts[0].findall("message"):
        source_node = message.find("source")
        translation_node = message.find("translation")
        if source_node is None or translation_node is None:
            skipped += 1
            continue

        source = element_text(source_node)
        translation = element_text(translation_node)
        if (
            not source
            or message.get("unfinished") is not None
            or translation_node.get("type") == "unfinished"
            or not translation.strip()
        ):
            skipped += 1
            continue

        if translation_node.find("numerusform") is not None or message.get("numerus") == "yes":
            raise GenerationError(
                f"plural translation is not supported by i18n.js: {source!r}"
            )

        source_placeholders = Counter(PLACEHOLDER_RE.findall(source))
        translation_placeholders = Counter(PLACEHOLDER_RE.findall(translation))
        if source_placeholders != translation_placeholders:
            missing = list((source_placeholders - translation_placeholders).elements())
            extra = list((translation_placeholders - source_placeholders).elements())
            raise GenerationError(
                f"placeholder mismatch for {source!r}: missing {missing}, unexpected {extra}"
            )

        if source in translations:
            raise GenerationError(f"duplicate WebUI source string: {source!r}")
        translations[source] = translation

    if not translations:
        raise GenerationError(f"no finished WebUI translations found in {ts_path}")
    return translations, skipped


def js_literal(value: str) -> str:
    """Emit a JSON string literal, which is also a valid JS string literal."""
    literal = json.dumps(value, ensure_ascii=False)
    # JSON permits raw U+2028/U+2029, older JavaScript string literals do not.
    return literal.replace("\u2028", "\\u2028").replace("\u2029", "\\u2029")


def generated_lines(translations: dict[str, str]) -> list[str]:
    # sorted() makes regeneration byte-for-byte reproducible regardless of .ts ordering.
    return [
        f"{ENTRY_INDENT}{js_literal(source)}: {js_literal(translations[source])},\n"
        for source in sorted(translations)
    ]


def render(i18n_text: str, translations: dict[str, str], path: Path) -> str:
    lines = i18n_text.splitlines(keepends=True)
    starts = [index for index, line in enumerate(lines) if line.strip() == BEGIN_MARKER]
    ends = [index for index, line in enumerate(lines) if line.strip() == END_MARKER]
    if len(starts) != 1 or len(ends) != 1 or starts[0] >= ends[0]:
        raise GenerationError(
            f"{path} must contain exactly one {BEGIN_MARKER} before one {END_MARKER}"
        )
    return "".join(lines[: starts[0] + 1] + generated_lines(translations) + lines[ends[0] :])


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ts", type=Path, default=DEFAULT_TS, help="Qt Linguist .ts input")
    parser.add_argument("--i18n", type=Path, default=DEFAULT_I18N, help="i18n.js to update")
    parser.add_argument(
        "--check",
        action="store_true",
        help="do not write; fail if i18n.js differs from the generated result",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    try:
        translations, skipped = read_ts(args.ts)
        current = args.i18n.read_text(encoding="utf-8")
        expected = render(current, translations, args.i18n)
    except (GenerationError, OSError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1

    print(f"{args.ts}: {len(translations)} WebUI translations ({skipped} skipped)")

    if current == expected:
        print(f"{args.i18n}: up to date")
        return 0

    if args.check:
        diff = difflib.unified_diff(
            current.splitlines(keepends=True),
            expected.splitlines(keepends=True),
            fromfile=str(args.i18n),
            tofile=f"{args.i18n} (generated)",
        )
        sys.stderr.writelines(diff)
        print(f"error: {args.i18n} is out of date; run {Path(__file__).name}", file=sys.stderr)
        return 1

    args.i18n.write_text(expected, encoding="utf-8")
    print(f"{args.i18n}: regenerated")
    return 0


if __name__ == "__main__":
    sys.exit(main())
