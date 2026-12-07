#!/usr/bin/env python3
"""Extract and validate bilingual release-note sections from CHANGELOG.md.

Supports Stable (X.Y.Z), Preview (X.Y.Z-preview.N), and Beta (X.Y.Z-beta.N)
sections written with `### English` and `### 简体中文` subheadings.

Usage:
    python3 scripts/build_changelog.py --section 0.1.0
    python3 scripts/build_changelog.py --section 0.2.0-preview.1
    python3 scripts/build_changelog.py --section 0.2.0-beta.1
    python3 scripts/build_changelog.py --check 0.1.0
"""

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_CHANGELOG = ROOT / "CHANGELOG.md"

SECTION_HEADER_RE = re.compile(r"^##\s+\[([^\]]+)\](?:\s*-\s*.*|\s*)$")
ANY_H2_RE = re.compile(r"^##(?:\s|$)")
PROMOTABLE_HEADING_RE = re.compile(r"^(#{3,})(\s+.*)$")
FENCE_RE = re.compile(r"^(`{3,}|~{3,})")

LANGUAGE_CATEGORIES = {
    "English": frozenset({"New features", "Refinements", "Bug fixes"}),
    "简体中文": frozenset({"新功能", "优化改进", "问题修复"}),
}


def parse_args(argv):
    parser = argparse.ArgumentParser(
        description="Extract or validate a bilingual release section from CHANGELOG.md."
    )
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument(
        "--section",
        metavar="VERSION",
        help="Extract ## [VERSION], promote ###+ headings one level, and print to stdout.",
    )
    mode.add_argument(
        "--check",
        metavar="VERSION",
        help="Validate that ## [VERSION] has non-empty English and 简体中文 sections.",
    )
    parser.add_argument(
        "--changelog",
        default=str(DEFAULT_CHANGELOG),
        help="Path to CHANGELOG.md (default: repository CHANGELOG.md).",
    )
    return parser.parse_args(argv)


def extract_raw_section(text, version):
    """Return the raw lines inside ## [<version>] or None if the section is missing."""
    lines = text.splitlines()
    collecting = False
    collected = []
    in_fence = False
    fence_char = ""
    fence_len = 0

    for line in lines:
        stripped = line.lstrip()
        fence_match = FENCE_RE.match(stripped)
        if fence_match:
            marker = fence_match.group(1)
            if not in_fence:
                in_fence = True
                fence_char = marker[0]
                fence_len = len(marker)
            elif marker[0] == fence_char and len(marker) >= fence_len:
                in_fence = False
                fence_char = ""
                fence_len = 0

        if not in_fence:
            if not collecting:
                match = SECTION_HEADER_RE.match(line)
                if match and match.group(1).strip() == version:
                    collecting = True
                continue
            if ANY_H2_RE.match(line):
                break

        if collecting:
            collected.append(line)

    if not collecting:
        return None
    return collected


def strip_outer_blank_lines(lines):
    start = 0
    end = len(lines)
    while start < end and lines[start].strip() == "":
        start += 1
    while end > start and lines[end - 1].strip() == "":
        end -= 1
    return lines[start:end]


def promote_headings(lines):
    """Promote ### and deeper ATX headings by one level outside fenced code blocks."""
    promoted = []
    in_fence = False
    fence_char = ""
    fence_len = 0

    for line in lines:
        stripped = line.lstrip()
        fence_match = FENCE_RE.match(stripped)
        if fence_match:
            marker = fence_match.group(1)
            if not in_fence:
                in_fence = True
                fence_char = marker[0]
                fence_len = len(marker)
            elif marker[0] == fence_char and len(marker) >= fence_len:
                in_fence = False
                fence_char = ""
                fence_len = 0
            promoted.append(line)
            continue

        if not in_fence:
            heading_match = PROMOTABLE_HEADING_RE.match(line)
            if heading_match:
                hashes, rest = heading_match.groups()
                promoted.append(hashes[1:] + rest)
                continue

        promoted.append(line)

    return promoted


def validate_section(lines, version):
    """Return a list of validation errors for the raw lines of ## [<version>]."""
    errors = []
    trimmed = strip_outer_blank_lines(lines)
    if not trimmed:
        return [f"section [{version}] is empty"]

    current_lang = None
    current_category = None
    seen_langs = set()
    lang_categories = {}
    lang_bullets = {}
    category_bullets = {}

    in_fence = False
    fence_char = ""
    fence_len = 0

    for line in trimmed:
        stripped = line.strip()
        if not stripped:
            continue

        fence_match = FENCE_RE.match(line.lstrip())
        if fence_match:
            marker = fence_match.group(1)
            if not in_fence:
                in_fence = True
                fence_char = marker[0]
                fence_len = len(marker)
            elif marker[0] == fence_char and len(marker) >= fence_len:
                in_fence = False
                fence_char = ""
                fence_len = 0
            continue

        if in_fence:
            continue

        if line.startswith("### ") and not line.startswith("####"):
            lang = line[4:].strip()
            if lang not in LANGUAGE_CATEGORIES:
                errors.append(
                    f"section [{version}]: unexpected language heading '### {lang}'"
                )
                current_lang = None
                current_category = None
                continue
            if lang in seen_langs:
                errors.append(
                    f"section [{version}]: duplicate language heading '### {lang}'"
                )
            seen_langs.add(lang)
            current_lang = lang
            current_category = None
            lang_categories.setdefault(lang, [])
            lang_bullets.setdefault(lang, 0)
            continue

        if line.startswith("#### ") and not line.startswith("#####"):
            category = line[5:].strip()
            if current_lang is None:
                errors.append(
                    f"section [{version}]: category heading '#### {category}' appears outside a language section"
                )
                continue
            allowed = LANGUAGE_CATEGORIES[current_lang]
            if category not in allowed:
                errors.append(
                    f"section [{version}]: invalid category '#### {category}' under {current_lang} "
                    f"(expected one of: {', '.join(sorted(allowed))})"
                )
                current_category = None
                continue
            if category in lang_categories[current_lang]:
                errors.append(
                    f"section [{version}]: duplicate category '#### {category}' under {current_lang}"
                )
            else:
                lang_categories[current_lang].append(category)
            current_category = category
            category_bullets.setdefault((current_lang, category), 0)
            continue

        if re.match(r"^-\s+\S", stripped):
            if current_lang is None:
                errors.append(
                    f"section [{version}]: bullet appears outside a language section"
                )
            elif current_category is None:
                errors.append(
                    f"section [{version}]: bullet appears under {current_lang} without a category heading"
                )
            else:
                lang_bullets[current_lang] += 1
                category_bullets[(current_lang, current_category)] += 1

    for lang in ("English", "简体中文"):
        if lang not in seen_langs:
            errors.append(f"section [{version}]: missing '### {lang}' section")
            continue
        categories = lang_categories.get(lang, [])
        if not categories:
            errors.append(
                f"section [{version}]: '### {lang}' must contain at least one valid category heading"
            )
        if lang_bullets.get(lang, 0) == 0:
            errors.append(
                f"section [{version}]: '### {lang}' must contain at least one bullet item"
            )
        for category in categories:
            if category_bullets.get((lang, category), 0) == 0:
                errors.append(
                    f"section [{version}]: category '#### {category}' under {lang} has no bullet items"
                )

    return errors


def main(argv):
    args = parse_args(argv)
    changelog_path = Path(args.changelog)
    if not changelog_path.is_file():
        print(f"error: changelog not found: {changelog_path}", file=sys.stderr)
        return 1

    text = changelog_path.read_text(encoding="utf-8")

    if args.section is not None:
        version = args.section.strip()
        raw = extract_raw_section(text, version)
        if raw is None:
            print(
                f"error: section [{version}] not found in {changelog_path.name}",
                file=sys.stderr,
            )
            return 1
        trimmed = strip_outer_blank_lines(raw)
        if not trimmed:
            print(
                f"error: section [{version}] is empty in {changelog_path.name}",
                file=sys.stderr,
            )
            return 1
        promoted = promote_headings(trimmed)
        print("\n".join(promoted))
        return 0

    version = args.check.strip()
    raw = extract_raw_section(text, version)
    if raw is None:
        print(
            f"error: section [{version}] not found in {changelog_path.name}",
            file=sys.stderr,
        )
        return 1

    errors = validate_section(raw, version)
    if errors:
        for err in errors:
            print(f"error: {err}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
