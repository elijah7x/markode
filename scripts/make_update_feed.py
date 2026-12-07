#!/usr/bin/env python3
"""Generate a schema-v1 updates.json feed for a notarized Stable Markode DMG.

updates.json serves Stable releases only; Preview and Beta releases ship via
GitHub Prereleases.
"""

import argparse
import hashlib
import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlparse


SEMVER_CORE_RE = re.compile(
    r"\A(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\Z"
)
POSITIVE_INT_RE = re.compile(r"\A[1-9][0-9]*\Z")
MIN_SYSTEM_VERSION_RE = re.compile(
    r"\A(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*))?\Z"
)
ALLOWED_DOWNLOAD_HOSTS = frozenset(
    {
        "elijah.ac.cn",
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
    }
)


def parse_args(argv):
    parser = argparse.ArgumentParser(
        description=(
            "Write a schema-v1 update feed JSON for a Stable Markode DMG "
            "(Preview and Beta releases ship via GitHub Prereleases)."
        )
    )
    parser.add_argument("--dmg", required=True, help="Path to the DMG file.")
    parser.add_argument(
        "--version",
        required=True,
        help="Stable 3-part SemVer marketing version (X.Y.Z, no leading zeros or prerelease suffix).",
    )
    parser.add_argument(
        "--build",
        required=True,
        help="Positive integer build number string (no leading zeros).",
    )
    parser.add_argument(
        "--base-url",
        required=True,
        help="HTTPS directory URL the DMG will be served from.",
    )
    parser.add_argument(
        "--notes-file",
        default=None,
        help="Optional path to Markdown release notes.",
    )
    parser.add_argument(
        "--minimum-system-version",
        default="15.0",
        help="Minimum supported macOS version (default: 15.0).",
    )
    parser.add_argument("--output", required=True, help="Output JSON file path.")
    return parser.parse_args(argv)


def sha256_and_size(path):
    digest = hashlib.sha256()
    size = 0
    with path.open("rb") as handle:
        while True:
            chunk = handle.read(1024 * 1024)
            if not chunk:
                break
            digest.update(chunk)
            size += len(chunk)
    return digest.hexdigest().lower(), size


def main(argv):
    args = parse_args(argv)

    base_url = args.base_url.strip()
    parsed = urlparse(base_url)
    host = (parsed.hostname or "").lower()
    try:
        port = parsed.port
    except ValueError:
        port = -1
    if (
        parsed.scheme.lower() != "https"
        or not host
        or parsed.username is not None
        or parsed.password is not None
        or port not in (None, 443)
        or parsed.query
        or parsed.fragment
    ):
        print(
            f"error: --base-url must be a clean https URL on default port 443: {base_url}",
            file=sys.stderr,
        )
        return 2
    if host not in ALLOWED_DOWNLOAD_HOSTS:
        allowed = ", ".join(sorted(ALLOWED_DOWNLOAD_HOSTS))
        print(
            f"error: --base-url host '{host}' is not in Markode's allowed download hosts ({allowed}): {base_url}",
            file=sys.stderr,
        )
        return 2

    dmg_path = Path(args.dmg)
    if not dmg_path.is_file():
        print(f"error: DMG not found: {dmg_path}", file=sys.stderr)
        return 1

    version = args.version.strip()
    build = args.build.strip()
    minimum_system_version = args.minimum_system_version.strip()

    if not SEMVER_CORE_RE.fullmatch(version):
        print(
            "error: --version must be strict 3-part SemVer X.Y.Z without leading "
            "zeros or prerelease suffix (e.g. 1.2.3); updates.json serves Stable "
            f"releases only while Preview and Beta ship via GitHub Prereleases: {version}",
            file=sys.stderr,
        )
        return 2

    if not POSITIVE_INT_RE.fullmatch(build):
        print(
            f"error: --build must be a positive integer without leading zeros (e.g. 2): {build}",
            file=sys.stderr,
        )
        return 2

    if not MIN_SYSTEM_VERSION_RE.fullmatch(minimum_system_version):
        print(
            "error: --minimum-system-version must be a 2-or-3-part version "
            f"without leading zeros (e.g. 15.0 or 15.0.1): {minimum_system_version}",
            file=sys.stderr,
        )
        return 2

    notes = ""
    if args.notes_file is not None:
        notes_path = Path(args.notes_file)
        if not notes_path.is_file():
            print(f"error: notes file not found: {notes_path}", file=sys.stderr)
            return 1
        notes = notes_path.read_text(encoding="utf-8")

    sha256, size = sha256_and_size(dmg_path)
    if size <= 0:
        print(f"error: DMG file is empty: {dmg_path}", file=sys.stderr)
        return 1

    published_at = (
        datetime.now(timezone.utc)
        .replace(microsecond=0)
        .isoformat()
        .replace("+00:00", "Z")
    )
    download_url = base_url.rstrip("/") + "/" + dmg_path.name

    payload = {
        "schema_version": 1,
        "version": version,
        "build": build,
        "minimum_system_version": minimum_system_version,
        "download_url": download_url,
        "sha256": sha256,
        "size": size,
        "notes": notes,
        "published_at": published_at,
    }

    output_path = Path(args.output)
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(
        json.dumps(payload, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    print(output_path)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
