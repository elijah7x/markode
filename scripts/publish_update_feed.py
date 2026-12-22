#!/usr/bin/env python3
"""Validate and publish Markode's Stable updates.json feed to the gh-pages branch.

Validates that a schema-v1 Stable updates.json file matches the local notarized DMG
(filename, byte size, SHA-256, HTTPS URL, and Stable X.Y.Z version), rejects prerelease
versions and downgrades relative to the current gh-pages feed, and fast-forwards
updates.json and .nojekyll onto gh-pages via the GitHub Git Database API (`gh api`).

Usage:
    python3 scripts/publish_update_feed.py --feed path/to/updates.json --dmg path/to/Markode-0.1.0-2.dmg --dry-run
    python3 scripts/publish_update_feed.py --feed path/to/updates.json --dmg path/to/Markode-0.1.0-2.dmg
    python3 scripts/publish_update_feed.py --feed path/to/updates.json --dmg path/to/Markode-0.1.0-2.dmg --enable-pages
"""

import argparse
import base64
import hashlib
import json
import re
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path
from urllib.parse import urlparse

DEFAULT_REPO = "elijah7x/markode"
DEFAULT_BRANCH = "gh-pages"
DEFAULT_HTTP_TIMEOUT = 20.0

SEMVER_CORE_RE = re.compile(
    r"\A(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\Z"
)
MIN_SYSTEM_VERSION_RE = re.compile(
    r"\A(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*))?\Z"
)
POSITIVE_INT_RE = re.compile(r"\A[1-9][0-9]*\Z")
SHA256_HEX_RE = re.compile(r"\A[0-9a-f]{64}\Z")
CONTENT_RANGE_RE = re.compile(r"\Abytes\s+\d+-\d+/(\d+)\Z", re.IGNORECASE)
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
        description="Validate Stable updates.json against a local DMG and publish it to gh-pages."
    )
    parser.add_argument(
        "--feed",
        type=Path,
        required=True,
        help="Path to the local schema-v1 Stable updates.json file.",
    )
    parser.add_argument(
        "--dmg",
        type=Path,
        required=True,
        help="Path to the local notarized Stable Markode DMG file.",
    )
    parser.add_argument(
        "--repo",
        default=DEFAULT_REPO,
        help=f"GitHub repository in owner/name form (default: {DEFAULT_REPO}).",
    )
    parser.add_argument(
        "--branch",
        default=DEFAULT_BRANCH,
        help=f"Target branch on GitHub (default: {DEFAULT_BRANCH}).",
    )
    parser.add_argument(
        "--enable-pages",
        action="store_true",
        help="Create the GitHub Pages site on gh-pages (/) if absent.",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Validate feed/DMG consistency and downgrade rules without writing to GitHub.",
    )
    parser.add_argument(
        "--offline",
        action="store_true",
        help="Skip live download URL, GitHub Release asset, and gh-pages checks (requires --dry-run; for offline tests).",
    )
    args = parser.parse_args(argv)
    if args.offline and not args.dry_run:
        parser.error("--offline requires --dry-run")
    return args


def parse_version_key(version_str, build_str):
    """Return a comparable ((major, minor, patch), build) key for a Stable version."""
    if not isinstance(version_str, str) or not SEMVER_CORE_RE.fullmatch(version_str):
        raise ValueError(
            "Only strict 3-part Stable X.Y.Z versions without leading zeros or prerelease "
            f"suffixes are allowed in updates.json: {version_str!r}"
        )
    if not isinstance(build_str, str) or not POSITIVE_INT_RE.fullmatch(build_str):
        raise ValueError(
            f"Feed build must be a positive integer string without leading zeros: {build_str!r}"
        )
    return tuple(int(part) for part in version_str.split(".")), int(build_str)


def sha256_and_size(path):
    digest = hashlib.sha256()
    size = 0
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1_048_576), b""):
            digest.update(chunk)
            size += len(chunk)
    return digest.hexdigest().lower(), size


def load_and_validate_feed(feed_path, dmg_path):
    if not feed_path.is_file():
        raise ValueError(f"Feed file not found: {feed_path}")
    if not dmg_path.is_file():
        raise ValueError(f"DMG file not found: {dmg_path}")

    try:
        feed = json.loads(feed_path.read_text(encoding="utf-8"))
    except ValueError as err:
        raise ValueError(f"Invalid JSON in {feed_path}: {err}") from err

    if not isinstance(feed, dict):
        raise ValueError("updates.json root must be a JSON object")

    schema_version = feed.get("schema_version")
    if type(schema_version) is not int or schema_version != 1:
        raise ValueError(f"Expected schema_version == 1, got {schema_version!r}")

    channel = feed.get("channel")
    if channel is not None and channel != "stable":
        raise ValueError(
            f"Only Stable releases may be published to updates.json; got channel={channel!r}"
        )

    version = feed.get("version")
    build = feed.get("build")
    version_key = parse_version_key(version, build)

    minimum_system_version = feed.get("minimum_system_version")
    if not isinstance(minimum_system_version, str) or not MIN_SYSTEM_VERSION_RE.fullmatch(minimum_system_version):
        raise ValueError(
            "Invalid minimum_system_version (must be 2-or-3-part version without leading zeros): "
            f"{minimum_system_version!r}"
        )

    expected_dmg_name = f"Markode-{version}-{build}.dmg"
    if dmg_path.name != expected_dmg_name:
        raise ValueError(
            f"Local DMG filename '{dmg_path.name}' does not match feed version/build (expected '{expected_dmg_name}')"
        )

    download_url = feed.get("download_url")
    if not isinstance(download_url, str) or not download_url.strip():
        raise ValueError("download_url must be a non-empty string")
    parsed_url = urlparse(download_url)
    host = (parsed_url.hostname or "").lower()
    try:
        port = parsed_url.port
    except ValueError:
        port = -1
    if (
        parsed_url.scheme.lower() != "https"
        or not host
        or parsed_url.username is not None
        or parsed_url.password is not None
        or port not in (None, 443)
        or parsed_url.query
        or parsed_url.fragment
    ):
        raise ValueError(f"download_url must be a clean https URL on default port 443: {download_url}")
    if host not in ALLOWED_DOWNLOAD_HOSTS:
        allowed = ", ".join(sorted(ALLOWED_DOWNLOAD_HOSTS))
        raise ValueError(
            f"download_url host '{host}' is not in Markode's allowed download hosts ({allowed}): {download_url}"
        )
    url_filename = Path(parsed_url.path).name
    if url_filename != expected_dmg_name:
        raise ValueError(
            f"download_url filename '{url_filename}' does not match local DMG '{expected_dmg_name}'"
        )

    feed_sha256 = feed.get("sha256")
    if not isinstance(feed_sha256, str) or not SHA256_HEX_RE.fullmatch(feed_sha256):
        raise ValueError("feed sha256 must be a 64-character lowercase hexadecimal digest")

    feed_size = feed.get("size")
    if type(feed_size) is not int or feed_size <= 0:
        raise ValueError(f"feed size must be a positive integer, got {feed_size!r}")

    notes = feed.get("notes")
    if not isinstance(notes, str):
        raise ValueError("feed notes must be a string")

    published_at = feed.get("published_at")
    if published_at is not None and (not isinstance(published_at, str) or not published_at.strip()):
        raise ValueError("feed published_at must be a non-empty string when present")

    actual_sha256, actual_size = sha256_and_size(dmg_path)
    if actual_size != feed_size:
        raise ValueError(
            f"Local DMG size ({actual_size} bytes) does not match updates.json size ({feed_size} bytes)"
        )
    if actual_sha256 != feed_sha256:
        raise ValueError(
            f"Local DMG SHA-256 ({actual_sha256}) does not match updates.json sha256 ({feed_sha256})"
        )

    return feed, version_key


def gh_api(repo, endpoint, payload=None, method=None, optional=False):
    args = ["gh", "api", f"repos/{repo}/{endpoint}"]
    if method:
        args += ["--method", method]
    if payload is not None:
        args += ["--input", "-"]
    try:
        result = subprocess.run(
            args,
            input=json.dumps(payload) if payload is not None else None,
            text=True,
            capture_output=True,
            check=False,
        )
    except FileNotFoundError as err:
        raise RuntimeError("gh CLI is required for GitHub API requests") from err

    try:
        data = json.loads(result.stdout) if result.stdout.strip() else None
    except ValueError as err:
        raise RuntimeError(f"Invalid GitHub response for {endpoint}") from err

    if result.returncode:
        if optional and isinstance(data, dict) and str(data.get("status")) == "404":
            return None
        stderr = result.stderr.strip()
        detail = f": {stderr}" if stderr else ""
        raise RuntimeError(
            f"GitHub request failed for {endpoint}{detail}; no missing-resource assumption was made"
        )
    return data


def verify_github_release_asset(repo, feed):
    """Verify the GitHub Release for v<version> has the matching DMG asset digest and size."""
    version = feed["version"]
    build = feed["build"]
    expected_name = f"Markode-{version}-{build}.dmg"
    expected_size = feed["size"]
    expected_sha256 = feed["sha256"]
    tag = f"v{version}"

    release = gh_api(repo, f"releases/tags/{tag}", optional=True)
    if release is None:
        raise RuntimeError(
            f"GitHub release {tag} not found in {repo}; publish the GitHub Release before updating the feed"
        )
    if not isinstance(release, dict):
        raise RuntimeError(f"Unexpected GitHub release payload for {tag} in {repo}")
    if release.get("draft"):
        raise ValueError(
            f"GitHub release {tag} in {repo} is still a draft; publish it before updating updates.json"
        )
    if release.get("prerelease"):
        raise ValueError(
            f"GitHub release {tag} in {repo} is marked as a prerelease; refusing to publish it to Stable updates.json"
        )

    assets = release.get("assets")
    if not isinstance(assets, list):
        raise RuntimeError(f"GitHub release {tag} in {repo} has no asset list")

    matching = [
        asset
        for asset in assets
        if isinstance(asset, dict) and asset.get("name") == expected_name
    ]
    if not matching:
        available = sorted(
            str(a.get("name")) for a in assets if isinstance(a, dict) and a.get("name")
        )
        available_str = ", ".join(available) if available else "(none)"
        raise ValueError(
            f"GitHub release {tag} in {repo} has no asset named '{expected_name}' (found: {available_str})"
        )
    asset = matching[0]

    state = asset.get("state")
    if state is not None and state != "uploaded":
        raise ValueError(
            f"GitHub asset '{expected_name}' on {tag} is in state {state!r}, expected 'uploaded'"
        )

    asset_size = asset.get("size")
    if type(asset_size) is not int or asset_size != expected_size:
        raise ValueError(
            f"GitHub asset '{expected_name}' size ({asset_size!r}) does not match updates.json size ({expected_size})"
        )

    raw_digest = asset.get("digest")
    if not isinstance(raw_digest, str) or not raw_digest.lower().startswith("sha256:"):
        raise ValueError(
            f"GitHub asset '{expected_name}' on {tag} is missing a valid sha256 digest ({raw_digest!r}); refusing to publish"
        )
    asset_sha256 = raw_digest.split(":", 1)[1].strip().lower()
    if not SHA256_HEX_RE.fullmatch(asset_sha256):
        raise ValueError(
            f"GitHub asset '{expected_name}' on {tag} has malformed sha256 digest ({raw_digest!r})"
        )
    if asset_sha256 != expected_sha256:
        raise ValueError(
            f"GitHub asset '{expected_name}' SHA-256 ({asset_sha256}) does not match updates.json sha256 ({expected_sha256})"
        )

    browser_url = asset.get("browser_download_url")
    parsed_feed_url = urlparse(feed["download_url"])
    if (
        isinstance(browser_url, str)
        and browser_url
        and (parsed_feed_url.hostname or "").lower() == "github.com"
        and browser_url != feed["download_url"]
    ):
        raise ValueError(
            f"GitHub asset download URL ({browser_url}) does not match updates.json download_url ({feed['download_url']})"
        )

    return asset


def _parse_reported_size(status, headers):
    if status == 206:
        content_range = headers.get("Content-Range")
        if content_range:
            match = CONTENT_RANGE_RE.fullmatch(content_range.strip())
            if match:
                return int(match.group(1))
        return None
    content_length = headers.get("Content-Length")
    if content_length is not None:
        stripped = content_length.strip()
        if stripped.isdigit():
            return int(stripped)
    return None


def verify_download_url(download_url, expected_size, timeout=DEFAULT_HTTP_TIMEOUT):
    """Verify that download_url answers over HTTPS with a matching byte size if reported."""
    base_headers = {"User-Agent": "Markode-Release-Check/1.0"}

    def _probe(method, extra_headers=None):
        headers = dict(base_headers)
        if extra_headers:
            headers.update(extra_headers)
        request = urllib.request.Request(download_url, headers=headers, method=method)
        with urllib.request.urlopen(request, timeout=timeout) as response:
            status = getattr(response, "status", None)
            if status is None:
                status = response.getcode()
            final_url = response.geturl() or download_url
            resp_headers = response.headers
            if method == "GET":
                response.read(1)
            return status, resp_headers, final_url

    try:
        status, resp_headers, final_url = _probe("HEAD")
    except urllib.error.HTTPError as err:
        code = err.code
        err.close()
        if code in (403, 405, 501):
            try:
                status, resp_headers, final_url = _probe("GET", {"Range": "bytes=0-0"})
            except urllib.error.HTTPError as get_err:
                get_code = get_err.code
                get_err.close()
                raise RuntimeError(
                    f"download_url failed ranged GET check with HTTP {get_code}: {download_url}"
                ) from get_err
            except (urllib.error.URLError, OSError) as get_err:
                reason = getattr(get_err, "reason", get_err)
                raise RuntimeError(
                    f"download_url could not be reached ({reason}): {download_url}"
                ) from get_err
        else:
            raise RuntimeError(
                f"download_url failed HEAD check with HTTP {code}: {download_url}"
            ) from err
    except (urllib.error.URLError, OSError) as err:
        reason = getattr(err, "reason", err)
        raise RuntimeError(
            f"download_url could not be reached ({reason}): {download_url}"
        ) from err

    if status not in (200, 206):
        raise RuntimeError(
            f"download_url returned unexpected HTTP status {status}: {download_url}"
        )

    final_scheme = urlparse(final_url).scheme.lower()
    if final_scheme != "https":
        raise RuntimeError(
            f"download_url redirected to non-HTTPS URL ({final_url}): {download_url}"
        )

    reported_size = _parse_reported_size(status, resp_headers)
    if reported_size is not None and reported_size != expected_size:
        raise ValueError(
            f"download_url reported size ({reported_size} bytes) does not match updates.json size ({expected_size} bytes): {download_url}"
        )

    return status, reported_size, final_url


def inspect_remote_feed(repo, branch, feed, new_key):
    """Inspect existing gh-pages head and enforce no-downgrade and schema checks.

    Returns (parent_sha, base_tree_sha, already_identical, previous_summary).
    """
    ref = gh_api(repo, f"git/ref/heads/{branch}", optional=True)
    parent = ref["object"]["sha"] if ref else None
    if not parent:
        return None, None, False, None

    base_tree = gh_api(repo, f"git/commits/{parent}")["tree"]["sha"]
    previous = gh_api(repo, f"contents/updates.json?ref={parent}", optional=True)
    if not previous:
        return parent, base_tree, False, None

    try:
        old = json.loads(base64.b64decode(previous["content"]))
    except (ValueError, KeyError) as err:
        raise ValueError("Existing remote updates.json could not be decoded; refusing to overwrite") from err

    if not isinstance(old, dict) or type(old.get("schema_version")) is not int or old.get("schema_version") != 1:
        raise ValueError("Unknown existing remote updates.json schema; refusing to overwrite")

    old_key = parse_version_key(old.get("version"), old.get("build"))
    if new_key < old_key:
        raise ValueError(
            f"Refusing to downgrade feed from {old['version']} (build {old['build']}) "
            f"to {feed['version']} (build {feed['build']})"
        )

    previous_summary = f"{old['version']} (build {old['build']})"
    return parent, base_tree, (old == feed), previous_summary


def publish_feed(repo, branch, feed, parent, base_tree):
    version = feed["version"]
    build = feed["build"]
    canonical_json = json.dumps(feed, ensure_ascii=False, indent=2) + "\n"

    entries = []
    for name, content in (("updates.json", canonical_json), (".nojekyll", "")):
        sha = gh_api(repo, "git/blobs", {"content": content, "encoding": "utf-8"})["sha"]
        entries.append({"path": name, "mode": "100644", "type": "blob", "sha": sha})

    tree_input = {"tree": entries}
    if base_tree:
        tree_input["base_tree"] = base_tree
    tree_sha = gh_api(repo, "git/trees", tree_input)["sha"]

    commit_sha = gh_api(
        repo,
        "git/commits",
        {
            "message": f"Update Markode feed to v{version} (build {build})",
            "tree": tree_sha,
            "parents": [parent] if parent else [],
        },
    )["sha"]

    if parent:
        # Refuse concurrent publication rather than overwrite another publisher's update.
        current_head = gh_api(repo, f"git/ref/heads/{branch}")["object"]["sha"]
        if current_head != parent:
            raise RuntimeError(
                f"Branch {branch} moved during publication ({parent} -> {current_head}); retry after reviewing"
            )
        gh_api(
            repo,
            f"git/refs/heads/{branch}",
            {"sha": commit_sha, "force": False},
            method="PATCH",
        )
    else:
        gh_api(repo, "git/refs", {"ref": f"refs/heads/{branch}", "sha": commit_sha})

    print(f"Published updates.json and .nojekyll for v{version} (build {build}) to {repo}@{branch}: {commit_sha}")


def print_feed_urls(repo, branch):
    owner, name = repo.split("/", 1)
    print(f"Primary:  https://{owner}.github.io/{name}/updates.json")
    print(f"Fallback: https://raw.githubusercontent.com/{repo}/{branch}/updates.json")


def ensure_pages(repo, branch):
    pages = gh_api(repo, "pages", optional=True)
    expected_source = {"branch": branch, "path": "/"}
    if pages is None:
        gh_api(repo, "pages", {"build_type": "legacy", "source": expected_source})
    elif pages.get("source") != expected_source or pages.get("cname"):
        raise RuntimeError(
            "GitHub Pages already uses a different source or custom domain; configuration was not changed"
        )
    print_feed_urls(repo, branch)


def main(argv):
    args = parse_args(argv)
    if "/" not in args.repo or args.repo.count("/") != 1:
        raise ValueError(f"--repo must be in owner/name format: {args.repo!r}")

    feed, new_key = load_and_validate_feed(args.feed, args.dmg)

    if args.dry_run:
        if args.offline:
            asset_note = "skipped (--offline)"
            url_note = "skipped (--offline)"
            remote_note = "skipped (--offline)"
        else:
            asset = verify_github_release_asset(args.repo, feed)
            asset_note = (
                f"verified ({asset['name']}, {asset['size']} bytes, {asset['digest']})"
            )
            status, reported_size, _ = verify_download_url(
                feed["download_url"], feed["size"]
            )
            size_info = (
                f"{reported_size} bytes"
                if reported_size is not None
                else "size header omitted"
            )
            url_note = f"verified (HTTP {status}, {size_info})"
            parent, _, identical, previous_summary = inspect_remote_feed(
                args.repo, args.branch, feed, new_key
            )
            if identical:
                remote_note = f"already up to date ({previous_summary} at {parent[:12]})"
            elif previous_summary:
                remote_note = f"fast-forward from {previous_summary} ({parent[:12]})"
            elif parent:
                remote_note = f"fast-forward on {args.branch} ({parent[:12]}, no existing updates.json)"
            else:
                remote_note = f"create new root commit on branch {args.branch}"

        print("Dry run validation passed (no GitHub changes made):")
        print(f"  Repository:  {args.repo}")
        print(f"  Branch:      {args.branch}")
        print(f"  Version:     {feed['version']} (build {feed['build']}, channel stable)")
        print(f"  Min macOS:   {feed['minimum_system_version']}")
        print(f"  DMG:         {args.dmg} ({feed['size']} bytes)")
        print(f"  SHA-256:     {feed['sha256']}")
        print(f"  URL:         {feed['download_url']}")
        print(f"  Asset check: {asset_note}")
        print(f"  URL check:   {url_note}")
        print(f"  Files:       updates.json, .nojekyll")
        print(f"  Remote plan: {remote_note}")
        return 0

    verify_github_release_asset(args.repo, feed)
    verify_download_url(feed["download_url"], feed["size"])

    # Check existing Pages ownership before changing any branch content.
    pages = gh_api(args.repo, "pages", optional=True)
    expected_source = {"branch": args.branch, "path": "/"}
    if pages and (pages.get("source") != expected_source or pages.get("cname")):
        raise RuntimeError("Existing GitHub Pages configuration differs; nothing was published")

    parent, base_tree, identical, _ = inspect_remote_feed(args.repo, args.branch, feed, new_key)
    if identical:
        print(f"Feed already describes v{feed['version']} (build {feed['build']}); nothing changed.")
    else:
        publish_feed(args.repo, args.branch, feed, parent, base_tree)

    if args.enable_pages:
        ensure_pages(args.repo, args.branch)
    elif pages is None:
        raise RuntimeError(
            "Feed is published, but GitHub Pages is not enabled; rerun with --enable-pages"
        )
    else:
        print_feed_urls(args.repo, args.branch)
    print("Pages deployment is asynchronous; verify the public JSON after the Pages build completes.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except (RuntimeError, ValueError, OSError, KeyError) as error:
        print(f"error: {error}", file=sys.stderr)
        sys.exit(1)
