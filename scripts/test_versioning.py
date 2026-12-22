#!/usr/bin/env python3
"""Unit tests for Markode versioning and release guard scripts.

Run:
    python3 scripts/test_versioning.py
"""

import hashlib
import importlib.util
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
import urllib.error
from pathlib import Path
from unittest import mock

REPO_ROOT = Path(__file__).resolve().parent.parent
SCRIPTS_DIR = REPO_ROOT / "scripts"
BUMP_SCRIPT = SCRIPTS_DIR / "bump_version.py"
FEED_SCRIPT = SCRIPTS_DIR / "make_update_feed.py"
RELEASE_SCRIPT = SCRIPTS_DIR / "release.sh"
CHANGELOG_SCRIPT = SCRIPTS_DIR / "build_changelog.py"
PUBLISH_RELEASE_SCRIPT = SCRIPTS_DIR / "publish_release.sh"
PUBLISH_FEED_SCRIPT = SCRIPTS_DIR / "publish_update_feed.py"
PACKAGE_LOCAL_SCRIPT = SCRIPTS_DIR / "package_local.sh"

RELEASE_ENV_KEYS = (
    "MARKODE_TEAM_ID",
    "NOTARY_PROFILE",
    "MARKODE_RELEASE_VERSION",
    "MARKODE_RELEASE_NOTES",
    "MARKODE_ALLOW_DIRTY",
    "MARKODE_SIGNING_IDENTITY",
    "MARKODE_ARTIFACTS_ROOT",
    "MARKODE_UPDATE_BASE_URL",
)

PUBLISH_ENV_KEYS = (
    "MARKODE_GITHUB_REPO",
    "MARKODE_TEAM_ID",
    "MARKODE_RELEASE_VERSION",
    "MARKODE_ARTIFACTS_ROOT",
    "RELEASE_REF",
)


def run_cmd(args, cwd=None, env=None):
    return subprocess.run(
        args,
        cwd=str(cwd) if cwd is not None else None,
        env=env,
        capture_output=True,
        text=True,
    )


def init_git_repo(repo_dir):
    for cmd in (
        ["git", "init"],
        ["git", "config", "user.name", "Markode Test"],
        ["git", "config", "user.email", "test@example.com"],
        ["git", "config", "commit.gpgsign", "false"],
        ["git", "config", "tag.gpgsign", "false"],
    ):
        proc = run_cmd(cmd, cwd=repo_dir)
        if proc.returncode != 0:
            raise AssertionError("git setup failed (%s): %s" % (cmd, proc.stderr))


def git_commit_all(repo_dir, message):
    add_proc = run_cmd(["git", "add", "-A"], cwd=repo_dir)
    if add_proc.returncode != 0:
        raise AssertionError("git add failed: %s" % add_proc.stderr)
    commit_proc = run_cmd(
        ["git", "commit", "--allow-empty", "-m", message], cwd=repo_dir
    )
    if commit_proc.returncode != 0:
        raise AssertionError("git commit failed: %s" % commit_proc.stderr)


def git_tag(repo_dir, tag_name, annotated=False, force=False):
    cmd = ["git", "tag"]
    if force:
        cmd.append("-f")
    if annotated:
        cmd.extend(["-a", tag_name, "-m", "Release %s" % tag_name])
    else:
        cmd.append(tag_name)
    proc = run_cmd(cmd, cwd=repo_dir)
    if proc.returncode != 0:
        raise AssertionError("git tag failed (%s): %s" % (tag_name, proc.stderr))


def render_project_yml(
    version,
    build,
    release_version="$(MARKETING_VERSION)",
    with_comments=False,
    eol="\n",
):
    v_comment = "  # marketing version" if with_comments else ""
    b_comment = "  # build number" if with_comments else ""
    lines = [
        "name: Markode",
        "settings:",
        "  base:",
        '    SWIFT_VERSION: "6.0"',
        '    MACOSX_DEPLOYMENT_TARGET: "15.0"',
        '    MARKETING_VERSION: "%s"%s' % (version, v_comment),
        '    MARKODE_RELEASE_VERSION: "%s"' % release_version,
        '    CURRENT_PROJECT_VERSION: "%s"%s' % (build, b_comment),
    ]
    return eol.join(lines) + eol


def render_changelog_section(version):
    return (
        "## [%s] - 2026-12-07\n\n"
        "### English\n\n"
        "#### Refinements\n\n"
        "- Verified versioning and release checks for %s.\n\n"
        "### 简体中文\n\n"
        "#### 优化改进\n\n"
        "- 验证 %s 的版本与发布守卫流程。\n"
        % (version, version, version)
    )


def render_changelog(versions):
    sections = "\n".join(render_changelog_section(v) for v in versions)
    return "# Changelog\n\n## [Unreleased]\n\n" + sections


def read_raw_text(path):
    with path.open("r", encoding="utf-8", newline="") as handle:
        return handle.read()


def write_raw_text(path, content):
    with path.open("w", encoding="utf-8", newline="") as handle:
        handle.write(content)


def write_executable(path, content):
    write_raw_text(path, content)
    os.chmod(path, 0o755)


def load_publish_feed_module():
    spec = importlib.util.spec_from_file_location(
        "markode_publish_update_feed", str(PUBLISH_FEED_SCRIPT)
    )
    if spec is None or spec.loader is None:
        raise AssertionError("Could not load publish_update_feed.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class BumpVersionTests(unittest.TestCase):
    def make_repo(
        self,
        version="0.1.0",
        build="2",
        release_version="$(MARKETING_VERSION)",
        with_git=True,
        with_comments=False,
        eol="\n",
    ):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        write_raw_text(
            root / "project.yml",
            render_project_yml(
                version,
                build,
                release_version=release_version,
                with_comments=with_comments,
                eol=eol,
            ),
        )
        if with_git:
            init_git_repo(root)
            git_commit_all(root, "Initial fixture")
        return root

    def run_bump(self, root, *args):
        return run_cmd(
            [sys.executable, str(BUMP_SCRIPT), *args, "--root", str(root)]
        )

    def test_show_prints_current_versions_without_modifying_file(self):
        root = self.make_repo("0.1.0", "2")
        before = read_raw_text(root / "project.yml")

        proc = self.run_bump(root, "--show")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(
            proc.stdout.splitlines(),
            [
                "MARKETING_VERSION: 0.1.0",
                "MARKODE_RELEASE_VERSION: $(MARKETING_VERSION)",
                "CURRENT_PROJECT_VERSION: 2",
            ],
        )
        self.assertEqual(read_raw_text(root / "project.yml"), before)

        bad_combo = self.run_bump(root, "patch", "--show")
        self.assertEqual(bad_combo.returncode, 2)

        bad_build_combo = self.run_bump(root, "--show", "--build", "5")
        self.assertEqual(bad_build_combo.returncode, 2)

    def test_patch_bump_preserves_formatting_comments_and_eols(self):
        root = self.make_repo("0.1.0", "2", with_comments=True, eol="\r\n")

        proc = self.run_bump(root, "patch")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(proc.stdout.strip(), "Markode: 0.1.0 (2) -> 0.1.1 (3)")

        project_text = read_raw_text(root / "project.yml")
        self.assertIn(
            '    MARKETING_VERSION: "0.1.1"  # marketing version\r\n',
            project_text,
        )
        self.assertIn(
            '    MARKODE_RELEASE_VERSION: "$(MARKETING_VERSION)"\r\n',
            project_text,
        )
        self.assertIn(
            '    CURRENT_PROJECT_VERSION: "3"  # build number\r\n',
            project_text,
        )

    def test_minor_and_major_bumps(self):
        root = self.make_repo("0.1.0", "2")

        minor = self.run_bump(root, "minor")
        self.assertEqual(minor.returncode, 0, minor.stderr)
        self.assertEqual(minor.stdout.strip(), "Markode: 0.1.0 (2) -> 0.2.0 (3)")
        self.assertIn(
            'MARKETING_VERSION: "0.2.0"',
            read_raw_text(root / "project.yml"),
        )

        major = self.run_bump(root, "major")
        self.assertEqual(major.returncode, 0, major.stderr)
        self.assertEqual(major.stdout.strip(), "Markode: 0.2.0 (3) -> 1.0.0 (4)")
        project_text = read_raw_text(root / "project.yml")
        self.assertIn('MARKETING_VERSION: "1.0.0"', project_text)
        self.assertIn('CURRENT_PROJECT_VERSION: "4"', project_text)

    def test_build_only_bump_keeps_version(self):
        root = self.make_repo("0.1.0", "2")

        proc = self.run_bump(root, "build")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(proc.stdout.strip(), "Markode: 0.1.0 (2) -> 0.1.0 (3)")
        project_text = read_raw_text(root / "project.yml")
        self.assertIn('MARKETING_VERSION: "0.1.0"', project_text)
        self.assertIn('CURRENT_PROJECT_VERSION: "3"', project_text)

    def test_explicit_version_and_build_override(self):
        root = self.make_repo("0.1.0", "2")

        proc = self.run_bump(root, "0.3.0", "--build", "10")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(proc.stdout.strip(), "Markode: 0.1.0 (2) -> 0.3.0 (10)")
        project_text = read_raw_text(root / "project.yml")
        self.assertIn('MARKETING_VERSION: "0.3.0"', project_text)
        self.assertIn('CURRENT_PROJECT_VERSION: "10"', project_text)

    def test_dry_run_leaves_file_unchanged(self):
        root = self.make_repo("0.1.0", "2")
        before = read_raw_text(root / "project.yml")

        proc = self.run_bump(root, "patch", "--dry-run")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(
            proc.stdout.strip(), "[dry-run] Markode: 0.1.0 (2) -> 0.1.1 (3)"
        )
        self.assertEqual(read_raw_text(root / "project.yml"), before)

    def test_rejects_invalid_actions_downgrades_and_builds(self):
        root = self.make_repo("0.2.1", "5")
        before = read_raw_text(root / "project.yml")

        for bad_action in (
            "0.3",
            "1",
            "0.3.0.1",
            "01.0.0",
            "0.03.0",
            "0.2.02",
            "0.2.2-beta.1",
            "0.2.2-preview.1",
            "0.2.1",
            "0.2.0",
            "0.1.9",
        ):
            with self.subTest(action=bad_action):
                proc = self.run_bump(root, bad_action)
                self.assertNotEqual(proc.returncode, 0)

        for bad_build in ("0", "01", "06", "1.2", "5", "4", "abc"):
            with self.subTest(build=bad_build):
                proc = self.run_bump(root, "patch", "--build", bad_build)
                self.assertNotEqual(proc.returncode, 0)

        self.assertEqual(read_raw_text(root / "project.yml"), before)

    def test_rejects_missing_duplicate_or_hardcoded_release_version(self):
        # Hardcoded prerelease or literal in project.yml must fail cleanly.
        for bad_rel in ("0.1.0-preview.1", "0.1.0-beta.1", "0.1.0"):
            with self.subTest(release_version=bad_rel):
                root = self.make_repo("0.1.0", "2", release_version=bad_rel)
                proc = self.run_bump(root, "patch")
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("MARKODE_RELEASE_VERSION", proc.stderr)

                show_proc = self.run_bump(root, "--show")
                self.assertNotEqual(show_proc.returncode, 0)

        # Missing MARKODE_RELEASE_VERSION must fail cleanly.
        root_missing = self.make_repo("0.1.0", "2")
        write_raw_text(
            root_missing / "project.yml",
            (
                "name: Markode\n"
                "settings:\n"
                "  base:\n"
                '    MARKETING_VERSION: "0.1.0"\n'
                '    CURRENT_PROJECT_VERSION: "2"\n'
            ),
        )
        missing_proc = self.run_bump(root_missing, "patch")
        self.assertNotEqual(missing_proc.returncode, 0)
        self.assertIn("MARKODE_RELEASE_VERSION", missing_proc.stderr)

        # Duplicate MARKODE_RELEASE_VERSION must fail cleanly.
        root_dup = self.make_repo("0.1.0", "2")
        write_raw_text(
            root_dup / "project.yml",
            (
                "name: Markode\n"
                "settings:\n"
                "  base:\n"
                '    MARKETING_VERSION: "0.1.0"\n'
                '    MARKODE_RELEASE_VERSION: "$(MARKETING_VERSION)"\n'
                '    MARKODE_RELEASE_VERSION: "$(MARKETING_VERSION)"\n'
                '    CURRENT_PROJECT_VERSION: "2"\n'
            ),
        )
        dup_proc = self.run_bump(root_dup, "patch")
        self.assertNotEqual(dup_proc.returncode, 0)
        self.assertIn("multiple MARKODE_RELEASE_VERSION", dup_proc.stderr)

    def test_git_tag_monotonicity_across_stable_and_prerelease_tags(self):
        root = self.make_repo("9.9.9", "999")
        # Legacy non-conforming tags with huge version and build must be ignored.
        git_tag(root, "v0.1.0-b10-core")
        git_tag(root, "v9.9.9-b10-core")

        # Valid stable release v0.2.0 (build 10) and prerelease v0.3.0-beta.1 (build 12).
        write_raw_text(root / "project.yml", render_project_yml("0.2.0", "10"))
        git_commit_all(root, "0.2.0")
        git_tag(root, "v0.2.0")

        write_raw_text(root / "project.yml", render_project_yml("0.3.0", "12"))
        git_commit_all(root, "0.3.0-beta.1")
        git_tag(root, "v0.3.0-beta.1")

        # Move working tree back to 0.1.9 (build 11).
        write_raw_text(root / "project.yml", render_project_yml("0.1.9", "11"))
        git_commit_all(root, "0.1.9")

        # patch -> 0.1.10 (13) fails against highest stable tag v0.2.0.
        stale_ver = self.run_bump(root, "patch", "--build", "13")
        self.assertNotEqual(stale_ver.returncode, 0)
        self.assertIn("v0.2.0", stale_ver.stderr)

        # minor -> 0.2.0 (13) also fails because it is <= v0.2.0.
        equal_ver = self.run_bump(root, "minor", "--build", "13")
        self.assertNotEqual(equal_ver.returncode, 0)
        self.assertIn("v0.2.0", equal_ver.stderr)

        # explicit 0.3.0 (build 12) fails against build 12 on v0.3.0-beta.1.
        stale_build = self.run_bump(root, "0.3.0")
        self.assertNotEqual(stale_build.returncode, 0)
        self.assertIn("v0.3.0-beta.1", stale_build.stderr)

        # build-only bump ignores stable version check, still enforces build > 12.
        stale_build_only = self.run_bump(root, "build")
        self.assertNotEqual(stale_build_only.returncode, 0)
        self.assertIn("v0.3.0-beta.1", stale_build_only.stderr)

        ok_build_only = self.run_bump(root, "build", "--build", "13", "--dry-run")
        self.assertEqual(ok_build_only.returncode, 0, ok_build_only.stderr)
        self.assertEqual(
            ok_build_only.stdout.strip(),
            "[dry-run] Markode: 0.1.9 (11) -> 0.1.9 (13)",
        )

        # explicit 0.3.0 --build 13 exceeds both v0.2.0 and build 12, ignoring legacy tags.
        ok = self.run_bump(root, "0.3.0", "--build", "13")
        self.assertEqual(ok.returncode, 0, ok.stderr)
        self.assertEqual(ok.stdout.strip(), "Markode: 0.1.9 (11) -> 0.3.0 (13)")

    def test_skip_git_tag_check_and_non_git_dir(self):
        git_repo = self.make_repo("0.2.0", "10")
        git_tag(git_repo, "v0.2.0")
        write_raw_text(git_repo / "project.yml", render_project_yml("0.1.9", "9"))
        git_commit_all(git_repo, "revert to 0.1.9")

        skipped = self.run_bump(git_repo, "minor", "--skip-git-tag-check")
        self.assertEqual(skipped.returncode, 0, skipped.stderr)
        self.assertEqual(skipped.stdout.strip(), "Markode: 0.1.9 (9) -> 0.2.0 (10)")

        non_git = self.make_repo("0.1.0", "2", with_git=False)
        ok = self.run_bump(non_git, "patch")
        self.assertEqual(ok.returncode, 0, ok.stderr)
        self.assertEqual(ok.stdout.strip(), "Markode: 0.1.0 (2) -> 0.1.1 (3)")


class MakeUpdateFeedTests(unittest.TestCase):
    def make_feed_inputs(self, filename="Markode-0.2.0-3.dmg"):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        work = Path(tmp.name)
        dmg = work / filename
        dmg.write_bytes(b"fake-dmg-content")
        out = work / "updates.json"
        return dmg, out

    def run_feed(
        self,
        dmg,
        out,
        version="0.2.0",
        build="3",
        min_os="15.0",
        base_url="https://github.com/elijah7x/markode/releases/download/v0.2.0",
    ):
        return run_cmd(
            [
                sys.executable,
                str(FEED_SCRIPT),
                "--dmg",
                str(dmg),
                "--version",
                version,
                "--build",
                build,
                "--minimum-system-version",
                min_os,
                "--base-url",
                base_url,
                "--output",
                str(out),
            ]
        )

    def test_accepts_valid_stable_version_build_min_os_and_allowed_hosts(self):
        dmg, out = self.make_feed_inputs()
        proc = self.run_feed(dmg, out, version="0.2.0", build="3", min_os="15.0")
        self.assertEqual(proc.returncode, 0, proc.stderr)

        payload = json.loads(out.read_text(encoding="utf-8"))
        self.assertEqual(payload["schema_version"], 1)
        self.assertEqual(payload["version"], "0.2.0")
        self.assertEqual(payload["build"], "3")
        self.assertEqual(payload["minimum_system_version"], "15.0")
        self.assertEqual(
            payload["download_url"],
            "https://github.com/elijah7x/markode/releases/download/v0.2.0/Markode-0.2.0-3.dmg",
        )
        self.assertEqual(
            payload["sha256"], hashlib.sha256(b"fake-dmg-content").hexdigest()
        )
        self.assertEqual(payload["size"], len(b"fake-dmg-content"))

        # 3-part minimum_system_version and explicit :443 on github.com allowed host.
        proc3 = self.run_feed(
            dmg,
            out,
            version="0.2.0",
            build="3",
            min_os="15.0.1",
            base_url="https://github.com:443/elijah7x/markode/releases/download/v0.2.0",
        )
        self.assertEqual(proc3.returncode, 0, proc3.stderr)
        self.assertEqual(
            json.loads(out.read_text(encoding="utf-8"))["minimum_system_version"],
            "15.0.1",
        )

        # Mirror host elijah.ac.cn remains allowed.
        proc_mirror = self.run_feed(
            dmg,
            out,
            version="0.2.0",
            build="3",
            min_os="15.0",
            base_url="https://elijah.ac.cn/markode/releases/v0.2.0-3",
        )
        self.assertEqual(proc_mirror.returncode, 0, proc_mirror.stderr)

    def test_rejects_invalid_and_prerelease_versions(self):
        dmg, out = self.make_feed_inputs()
        for bad_version in (
            "0.1",
            "1",
            "0.1.0.1",
            "01.0.0",
            "0.01.0",
            "0.1.00",
            "0.1.0-beta.1",
            "0.1.0-preview.1",
        ):
            with self.subTest(version=bad_version):
                proc = self.run_feed(dmg, out, version=bad_version)
                self.assertEqual(proc.returncode, 2)
                self.assertIn("--version", proc.stderr)

    def test_rejects_invalid_builds(self):
        dmg, out = self.make_feed_inputs()
        for bad_build in ("0", "01", "02", "1.2", "abc"):
            with self.subTest(build=bad_build):
                proc = self.run_feed(dmg, out, build=bad_build)
                self.assertEqual(proc.returncode, 2)
                self.assertIn("--build", proc.stderr)

    def test_rejects_invalid_minimum_system_version(self):
        dmg, out = self.make_feed_inputs()
        for bad_min_os in ("015.0", "15", "15.01", "15.0.01", "15.0.1.2"):
            with self.subTest(min_os=bad_min_os):
                proc = self.run_feed(dmg, out, min_os=bad_min_os)
                self.assertEqual(proc.returncode, 2)
                self.assertIn("--minimum-system-version", proc.stderr)

    def test_rejects_disallowed_hosts_non_443_ports_and_userinfo(self):
        dmg, out = self.make_feed_inputs()
        bad_urls = (
            "https://example.com/markode/releases/v0.1.0-2",
            "https://evil.elijah.ac.cn/markode/releases/v0.1.0-2",
            "https://elijah.ac.cn:8443/markode/releases/v0.1.0-2",
            "http://elijah.ac.cn/markode/releases/v0.1.0-2",
            "https://user:pass@elijah.ac.cn/markode/releases/v0.1.0-2",
            "https://elijah.ac.cn/markode/releases/v0.1.0-2?foo=bar",
            "https://elijah.ac.cn/markode/releases/v0.1.0-2#frag",
        )
        for bad_url in bad_urls:
            with self.subTest(base_url=bad_url):
                proc = self.run_feed(dmg, out, base_url=bad_url)
                self.assertEqual(proc.returncode, 2)
                self.assertIn("--base-url", proc.stderr)


class ReleaseCheckOnlyTests(unittest.TestCase):
    def make_release_repo(
        self,
        version="0.1.0",
        build="2",
        release_version="$(MARKETING_VERSION)",
        changelog_versions=None,
    ):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)

        scripts = root / "scripts"
        scripts.mkdir(parents=True)
        for src in (RELEASE_SCRIPT, CHANGELOG_SCRIPT):
            shutil.copy2(src, scripts / src.name)
        kit_cli = REPO_ROOT / "Packages" / "AppUpdateKit" / "CLI" / "update_kit.py"
        dest_kit_cli = root / "Packages" / "AppUpdateKit" / "CLI" / "update_kit.py"
        dest_kit_cli.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(kit_cli, dest_kit_cli)

        self.write_release_files(
            root,
            version=version,
            build=build,
            release_version=release_version,
            changelog_versions=(
                [version] if changelog_versions is None else changelog_versions
            ),
        )
        init_git_repo(root)
        git_commit_all(root, "Initial release %s (%s)" % (version, build))
        return root

    def write_release_files(
        self,
        root,
        version,
        build,
        release_version="$(MARKETING_VERSION)",
        changelog_versions=None,
    ):
        write_raw_text(
            root / "project.yml",
            render_project_yml(version, build, release_version=release_version),
        )
        if changelog_versions is not None:
            (root / "CHANGELOG.md").write_text(
                render_changelog(changelog_versions), encoding="utf-8"
            )

    def run_check_only(self, root, env_overrides=None, extra_args=()):
        env = os.environ.copy()
        for key in RELEASE_ENV_KEYS:
            env.pop(key, None)
        if env_overrides:
            env.update(env_overrides)
        return run_cmd(
            [
                "/bin/bash",
                str(root / "scripts" / "release.sh"),
                "--check-only",
                *extra_args,
            ],
            cwd=root,
            env=env,
        )

    def test_passes_on_bumped_commit_and_already_tagged_head(self):
        # Start with legacy non-conforming tag having huge build number, then 0.1.0, then 0.1.1.
        root = self.make_release_repo(
            version="9.9.9", build="999", changelog_versions=["0.1.0"]
        )
        git_tag(root, "v0.1.0-b10-core")

        self.write_release_files(root, "0.1.0", "2", changelog_versions=["0.1.0"])
        git_commit_all(root, "Release 0.1.0")
        git_tag(root, "v0.1.0")

        self.write_release_files(
            root, "0.1.1", "3", changelog_versions=["0.1.1", "0.1.0"]
        )
        git_commit_all(root, "Release 0.1.1")

        # Passes on valid bumped commit without NOTARY_PROFILE or signing identity.
        proc = self.run_check_only(root)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("PASS:", proc.stdout)

        # Passes when re-running on HEAD tagged with lightweight v0.1.1.
        git_tag(root, "v0.1.1", annotated=False)
        proc_light = self.run_check_only(root)
        self.assertEqual(proc_light.returncode, 0, proc_light.stderr)

        # Passes when re-running on HEAD tagged with annotated v0.1.1.
        git_tag(root, "v0.1.1", annotated=True, force=True)
        proc_annotated = self.run_check_only(root)
        self.assertEqual(proc_annotated.returncode, 0, proc_annotated.stderr)

    def test_dirty_tree_fails_and_allow_dirty_overrides(self):
        root = self.make_release_repo("0.1.0", "2")
        (root / "untracked.txt").write_text("dirty\n", encoding="utf-8")

        dirty = self.run_check_only(root)
        self.assertNotEqual(dirty.returncode, 0)
        self.assertIn("not clean", dirty.stderr)

        allowed = self.run_check_only(root, {"MARKODE_ALLOW_DIRTY": "1"})
        self.assertEqual(allowed.returncode, 0, allowed.stderr)

    def test_changelog_gate_and_release_notes_override(self):
        root = self.make_release_repo("0.1.1", "3", changelog_versions=["0.1.0"])

        # Missing section fails.
        missing = self.run_check_only(root)
        self.assertNotEqual(missing.returncode, 0)
        self.assertIn("0.1.1", missing.stderr)

        # Invalid section (missing 简体中文) fails.
        (root / "CHANGELOG.md").write_text(
            "# Changelog\n\n## [0.1.1]\n\n### English\n\n#### Refinements\n\n- Only English.\n",
            encoding="utf-8",
        )
        git_commit_all(root, "English-only changelog")
        invalid = self.run_check_only(root)
        self.assertNotEqual(invalid.returncode, 0)
        self.assertIn("简体中文", invalid.stderr)

        # Explicit MARKODE_RELEASE_NOTES pointing to non-empty file passes.
        with tempfile.TemporaryDirectory() as notes_dir:
            notes_file = Path(notes_dir) / "notes.md"
            notes_file.write_text("- Custom release notes.\n", encoding="utf-8")
            override_ok = self.run_check_only(
                root, {"MARKODE_RELEASE_NOTES": str(notes_file)}
            )
            self.assertEqual(override_ok.returncode, 0, override_ok.stderr)

            empty_file = Path(notes_dir) / "empty.md"
            empty_file.write_text("", encoding="utf-8")
            override_empty = self.run_check_only(
                root, {"MARKODE_RELEASE_NOTES": str(empty_file)}
            )
            self.assertNotEqual(override_empty.returncode, 0)

            override_missing = self.run_check_only(
                root,
                {"MARKODE_RELEASE_NOTES": str(Path(notes_dir) / "missing.md")},
            )
            self.assertNotEqual(override_missing.returncode, 0)

    def test_invalid_version_build_or_hardcoded_prerelease_fails(self):
        for version, build in (
            ("0.1", "2"),
            ("01.0.0", "2"),
            ("0.01.0", "2"),
            ("0.1.0-beta.1", "2"),
            ("0.1.0", "0"),
            ("0.1.0", "02"),
            ("0.1.0", "1.2"),
        ):
            with self.subTest(version=version, build=build):
                root = self.make_release_repo(version, build)
                proc = self.run_check_only(root)
                self.assertNotEqual(proc.returncode, 0)

        # Hardcoded prerelease in project.yml must be rejected even if valid format.
        for hardcoded in ("0.1.0-preview.1", "0.1.0-beta.1"):
            with self.subTest(hardcoded=hardcoded):
                root = self.make_release_repo(
                    "0.1.0",
                    "2",
                    release_version=hardcoded,
                    changelog_versions=[hardcoded],
                )
                proc = self.run_check_only(root)
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("MARKODE_RELEASE_VERSION", proc.stderr)

        # Invalid release version overrides via env or CLI flag must be rejected.
        root = self.make_release_repo(
            "0.1.0",
            "2",
            changelog_versions=["0.1.0", "0.1.0-beta.0", "0.1.0-beta.01", "0.2.0-beta.1"],
        )
        for bad_override in (
            "0.1.0-beta.0",
            "0.1.0-beta.01",
            "0.2.0-beta.1",
            "0.1.0-rc.1",
        ):
            with self.subTest(override=bad_override):
                proc_env = self.run_check_only(
                    root, {"MARKODE_RELEASE_VERSION": bad_override}
                )
                self.assertNotEqual(proc_env.returncode, 0)
                proc_cli = self.run_check_only(
                    root, extra_args=("--release-version", bad_override)
                )
                self.assertNotEqual(proc_cli.returncode, 0)

    def test_stale_version_or_build_against_previous_tag_fails(self):
        root = self.make_release_repo("0.1.0", "2")
        git_tag(root, "v0.1.0")

        # Same version 0.1.0 on a new commit (non-HEAD tag) fails even with bumped build.
        self.write_release_files(root, "0.1.0", "3", changelog_versions=["0.1.0"])
        git_commit_all(root, "Forgot version bump")
        stale_ver = self.run_check_only(root)
        self.assertNotEqual(stale_ver.returncode, 0)
        self.assertIn("v0.1.0", stale_ver.stderr)

        # Bumped version 0.1.1 with stale build 2 fails.
        self.write_release_files(
            root, "0.1.1", "2", changelog_versions=["0.1.1", "0.1.0"]
        )
        git_commit_all(root, "Forgot build bump")
        stale_build = self.run_check_only(root)
        self.assertNotEqual(stale_build.returncode, 0)
        self.assertIn("build 2", stale_build.stderr)

        # Bumped version 0.1.1 and bumped build 3 passes.
        self.write_release_files(
            root, "0.1.1", "3", changelog_versions=["0.1.1", "0.1.0"]
        )
        git_commit_all(root, "Release 0.1.1")
        ok = self.run_check_only(root)
        self.assertEqual(ok.returncode, 0, ok.stderr)

    def test_prerelease_progression_and_downgrade_rejection(self):
        all_notes = [
            "0.2.0",
            "0.2.0-preview.2",
            "0.2.0-preview.1",
            "0.2.0-beta.3",
            "0.2.0-beta.2",
            "0.2.0-beta.1",
            "0.1.0-beta.1",
            "0.1.0",
        ]
        root = self.make_release_repo("0.1.0", "2", changelog_versions=all_notes)
        self.assertEqual(self.run_check_only(root).returncode, 0)
        git_tag(root, "v0.1.0")

        # Reject 0.1.0-beta.1 after stable v0.1.0 already exists.
        self.write_release_files(root, "0.1.0", "3")
        git_commit_all(root, "Attempt 0.1.0-beta.1 after stable")
        rejected_beta = self.run_check_only(
            root, {"MARKODE_RELEASE_VERSION": "0.1.0-beta.1"}
        )
        self.assertNotEqual(rejected_beta.returncode, 0)
        self.assertIn("v0.1.0", rejected_beta.stderr)

        # 0.1.0 -> 0.2.0-beta.1
        self.write_release_files(root, "0.2.0", "3")
        git_commit_all(root, "0.2.0-beta.1")
        beta1 = self.run_check_only(
            root, {"MARKODE_RELEASE_VERSION": "0.2.0-beta.1"}
        )
        self.assertEqual(beta1.returncode, 0, beta1.stderr)
        git_tag(root, "v0.2.0-beta.1")

        # 0.2.0-beta.1 -> 0.2.0-beta.2 (also exercising --release-version CLI flag)
        self.write_release_files(root, "0.2.0", "4")
        git_commit_all(root, "0.2.0-beta.2")
        beta2 = self.run_check_only(
            root, extra_args=("--release-version", "0.2.0-beta.2")
        )
        self.assertEqual(beta2.returncode, 0, beta2.stderr)
        git_tag(root, "v0.2.0-beta.2")

        # Reject going backward from 0.2.0-beta.2 to 0.2.0-beta.1.
        self.write_release_files(root, "0.2.0", "5")
        git_commit_all(root, "0.2.0-preview.1")
        beta1_again = self.run_check_only(
            root, {"MARKODE_RELEASE_VERSION": "0.2.0-beta.1"}
        )
        self.assertNotEqual(beta1_again.returncode, 0)

        # 0.2.0-beta.2 -> 0.2.0-preview.1
        preview1 = self.run_check_only(
            root, {"MARKODE_RELEASE_VERSION": "0.2.0-preview.1"}
        )
        self.assertEqual(preview1.returncode, 0, preview1.stderr)
        git_tag(root, "v0.2.0-preview.1")

        # Reject 0.2.0-beta.3 after 0.2.0-preview.1 (beta < preview).
        self.write_release_files(root, "0.2.0", "6")
        git_commit_all(root, "0.2.0")
        beta3_after_preview = self.run_check_only(
            root, {"MARKODE_RELEASE_VERSION": "0.2.0-beta.3"}
        )
        self.assertNotEqual(beta3_after_preview.returncode, 0)
        self.assertIn("v0.2.0-preview.1", beta3_after_preview.stderr)

        # 0.2.0-preview.1 -> 0.2.0 stable
        stable = self.run_check_only(root)
        self.assertEqual(stable.returncode, 0, stable.stderr)
        git_tag(root, "v0.2.0")

        # Re-running stable 0.2.0 on already-tagged HEAD succeeds.
        rerun = self.run_check_only(root)
        self.assertEqual(rerun.returncode, 0, rerun.stderr)

        # Reject 0.2.0-preview.2 after stable v0.2.0 (preview < stable).
        self.write_release_files(root, "0.2.0", "7")
        git_commit_all(root, "Attempt preview after stable")
        preview_after_stable = self.run_check_only(
            root, {"MARKODE_RELEASE_VERSION": "0.2.0-preview.2"}
        )
        self.assertNotEqual(preview_after_stable.returncode, 0)
        self.assertIn("v0.2.0", preview_after_stable.stderr)


class ReleaseGuardTests(unittest.TestCase):
    def make_stubbed_release_fixture(
        self, version="0.2.0", build="3", with_nested_macho=True
    ):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        base = Path(tmp.name).resolve()
        root = base / "repo"
        artifacts = base / "artifacts"
        stub_bin = base / "bin"
        log_file = base / "calls.log"
        root.mkdir(parents=True)
        artifacts.mkdir(parents=True)
        stub_bin.mkdir(parents=True)

        scripts = root / "scripts"
        scripts.mkdir(parents=True)
        for src in (RELEASE_SCRIPT, CHANGELOG_SCRIPT, FEED_SCRIPT):
            shutil.copy2(src, scripts / src.name)
        shutil.copy2(REPO_ROOT / "update-kit.json", root / "update-kit.json")
        kit_cli = REPO_ROOT / "Packages" / "AppUpdateKit" / "CLI" / "update_kit.py"
        dest_kit_cli = root / "Packages" / "AppUpdateKit" / "CLI" / "update_kit.py"
        dest_kit_cli.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(kit_cli, dest_kit_cli)

        write_raw_text(root / "project.yml", render_project_yml(version, build))
        (root / "CHANGELOG.md").write_text(
            render_changelog([version]), encoding="utf-8"
        )
        init_git_repo(root)
        git_commit_all(root, "Release %s (%s)" % (version, build))
        head_commit = run_cmd(["git", "rev-parse", "HEAD"], cwd=root).stdout.strip()

        write_executable(
            stub_bin / "xcodegen",
            "#!/bin/sh\nset -eu\nprintf 'xcodegen\\n' >> \"$TEST_LOG\"\n",
        )
        nested_line = (
            "printf 'MACHO_HELPER\\nUNSTRIPPED_DEBUG\\n' > \"$app/Contents/Helpers/Helper\"\n"
            if with_nested_macho
            else ""
        )
        write_executable(
            stub_bin / "xcodebuild",
            (
                "#!/bin/sh\n"
                "set -eu\n"
                "derived=\"\"\n"
                "rel_ver=\"%s\"\n"
                "while [ \"$#\" -gt 0 ]; do\n"
                "  case \"$1\" in\n"
                "    -derivedDataPath) derived=\"$2\"; shift 2 ;;\n"
                "    MARKODE_RELEASE_VERSION=*) rel_ver=\"${1#MARKODE_RELEASE_VERSION=}\"; shift ;;\n"
                "    *) shift ;;\n"
                "  esac\n"
                "done\n"
                "products=\"$derived/Build/Products/Release\"\n"
                "app=\"$products/Markode.app\"\n"
                "mkdir -p \"$app/Contents/MacOS\" \"$app/Contents/Helpers\" "
                "\"$products/Markode.app.dSYM/Contents/Resources/DWARF\"\n"
                "cat > \"$app/Contents/Info.plist\" <<EOF\n"
                "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
                "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" "
                "\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
                "<plist version=\"1.0\">\n"
                "<dict>\n"
                "  <key>CFBundleShortVersionString</key>\n"
                "  <string>%s</string>\n"
                "  <key>MarkodeReleaseVersion</key>\n"
                "  <string>$rel_ver</string>\n"
                "  <key>CFBundleVersion</key>\n"
                "  <string>%s</string>\n"
                "</dict>\n"
                "</plist>\n"
                "EOF\n"
                "printf 'MACHO_MAIN\\nUNSTRIPPED_DEBUG\\n' > \"$app/Contents/MacOS/Markode\"\n"
                "%s"
                "printf 'DSYM\\n' > \"$products/Markode.app.dSYM/Contents/Resources/DWARF/Markode\"\n"
                "printf 'xcodebuild\\n' >> \"$TEST_LOG\"\n"
                % (version, version, build, nested_line)
            ),
        )
        write_executable(
            stub_bin / "lipo",
            "#!/bin/sh\nset -eu\nprintf 'arm64\\n'\n",
        )
        write_executable(
            stub_bin / "file",
            (
                "#!/bin/sh\n"
                "set -eu\n"
                "target=\"\"\n"
                "for arg in \"$@\"; do target=\"$arg\"; done\n"
                "case \"$(basename \"$target\")\" in\n"
                "  Markode|Helper) printf 'Mach-O 64-bit executable arm64\\n' ;;\n"
                "  *) printf 'ASCII text\\n' ;;\n"
                "esac\n"
            ),
        )
        write_executable(
            stub_bin / "strip",
            (
                "#!/bin/sh\n"
                "set -eu\n"
                "printf 'strip %s\\n' \"$*\" >> \"$TEST_LOG\"\n"
                "printf 'STRIPPED\\n' > \"$2\"\n"
            ),
        )
        write_executable(
            stub_bin / "nm",
            (
                "#!/bin/sh\n"
                "set -eu\n"
                "printf 'nm %s\\n' \"$*\" >> \"$TEST_LOG\"\n"
                "target=\"$2\"\n"
                "if grep -q 'UNSTRIPPED_DEBUG' \"$target\" 2>/dev/null; then\n"
                "  printf '0000000000000000 - 00 0001   OSO /Users/builder/DerivedData/a.o\\n'\n"
                "elif [ \"${TEST_NM_LEAK:-0}\" = \"1\" ]; then\n"
                "  printf '0000000000000000 - 00 0001   OSO /Users/builder/leaked.o\\n'\n"
                "else\n"
                "  printf '0000000100000000 T _main\\n'\n"
                "fi\n"
            ),
        )
        write_executable(
            stub_bin / "strings",
            (
                "#!/bin/sh\n"
                "set -eu\n"
                "printf 'strings %s\\n' \"$*\" >> \"$TEST_LOG\"\n"
                "base=\"$(basename \"$1\")\"\n"
                "if [ \"${TEST_STRINGS_LEAK:-0}\" = \"1\" ] && [ \"$base\" = \"Markode\" ]; then\n"
                "  printf '/Users/builder/Markode/App.swift\\n'\n"
                "elif [ \"${TEST_NESTED_STRINGS_LEAK:-0}\" = \"1\" ] && [ \"$base\" = \"Helper\" ]; then\n"
                "  printf '/Users/builder/Markode/Helper.swift\\n'\n"
                "else\n"
                "  printf 'Markode\\n'\n"
                "fi\n"
            ),
        )
        write_executable(
            stub_bin / "codesign",
            (
                "#!/bin/sh\n"
                "set -eu\n"
                "printf 'codesign %s\\n' \"$*\" >> \"$TEST_LOG\"\n"
                "for arg in \"$@\"; do\n"
                "  if [ \"$arg\" = \"-dv\" ]; then\n"
                "    printf 'CodeDirectory v=20500 flags=0x10000(runtime)\\n' >&2\n"
                "    printf 'Authority=Developer ID Application: Test Signer (5WF7HRPLRX)\\n' >&2\n"
                "    printf 'Timestamp=2026-12-22 00:00:00 +0000\\n' >&2\n"
                "    exit 0\n"
                "  fi\n"
                "done\n"
                "exit 0\n"
            ),
        )
        write_executable(
            stub_bin / "diskutil",
            (
                "#!/bin/sh\n"
                "set -eu\n"
                "printf 'diskutil %s\\n' \"$*\" >> \"$TEST_LOG\"\n"
                "out=\"\"\n"
                "for arg in \"$@\"; do out=\"$arg\"; done\n"
                "printf 'FAKE_DMG_PRE_STAPLE\\n' > \"$out\"\n"
            ),
        )
        write_executable(
            stub_bin / "xcrun",
            (
                "#!/bin/sh\n"
                "set -eu\n"
                "printf 'xcrun %s\\n' \"$*\" >> \"$TEST_LOG\"\n"
                "if [ \"${1:-}\" = \"stapler\" ] && [ \"${2:-}\" = \"staple\" ]; then\n"
                "  printf 'STAPLED_TICKET\\n' >> \"$3\"\n"
                "fi\n"
            ),
        )
        write_executable(
            stub_bin / "spctl",
            "#!/bin/sh\nset -eu\nprintf 'spctl %s\\n' \"$*\" >> \"$TEST_LOG\"\n",
        )
        return root, artifacts, stub_bin, log_file, head_commit

    def run_stubbed_release(self, root, artifacts, stub_bin, log_file, extra_env=None):
        env = os.environ.copy()
        for key in RELEASE_ENV_KEYS:
            env.pop(key, None)
        env["PATH"] = str(stub_bin) + os.pathsep + env.get("PATH", "")
        env["MARKODE_SIGNING_IDENTITY"] = "AABBCCDDEEFF00112233445566778899AABBCCDD"
        env["NOTARY_PROFILE"] = "TestNotary"
        env["MARKODE_ARTIFACTS_ROOT"] = str(artifacts)
        env["TEST_LOG"] = str(log_file)
        if extra_env:
            env.update(extra_env)
        return run_cmd(
            ["/bin/bash", str(root / "scripts" / "release.sh")],
            cwd=root,
            env=env,
        )

    def test_strip_before_codesign_post_staple_manifest_and_default_base_url(self):
        root, artifacts, stub_bin, log_file, head_commit = (
            self.make_stubbed_release_fixture("0.2.0", "3")
        )
        proc = self.run_stubbed_release(root, artifacts, stub_bin, log_file)
        self.assertEqual(proc.returncode, 0, proc.stderr)

        calls = log_file.read_text(encoding="utf-8").splitlines()
        strip_indices = [i for i, line in enumerate(calls) if line.startswith("strip -S ")]
        codesign_indices = [i for i, line in enumerate(calls) if line.startswith("codesign ")]
        self.assertEqual(len(strip_indices), 2, calls)
        self.assertTrue(codesign_indices, calls)
        self.assertLess(max(strip_indices), min(codesign_indices), calls)
        self.assertTrue(
            any(line.endswith("Contents/MacOS/Markode") for line in calls if line.startswith("strip -S "))
        )
        self.assertTrue(
            any(line.endswith("Contents/Helpers/Helper") for line in calls if line.startswith("strip -S "))
        )

        dmg_path = artifacts / "local-packages" / "Markode-0.2.0-3.dmg"
        manifest_path = Path(str(dmg_path) + ".json")
        self.assertTrue(manifest_path.is_file())

        expected_post_staple = hashlib.sha256(
            b"FAKE_DMG_PRE_STAPLE\nSTAPLED_TICKET\n"
        ).hexdigest()
        pre_staple = hashlib.sha256(b"FAKE_DMG_PRE_STAPLE\n").hexdigest()
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        self.assertEqual(manifest["commit"], head_commit)
        self.assertEqual(manifest["release_version"], "0.2.0")
        self.assertEqual(manifest["build"], "3")
        self.assertEqual(manifest["sha256"], expected_post_staple)
        self.assertNotEqual(manifest["sha256"], pre_staple)

        feed_path = artifacts / "local-packages" / "markode" / "0.2.0-3" / "updates.json"
        feed = json.loads(feed_path.read_text(encoding="utf-8"))
        self.assertEqual(
            feed["download_url"],
            "https://github.com/elijah7x/markode/releases/download/v0.2.0/Markode-0.2.0-3.dmg",
        )
        self.assertEqual(feed["sha256"], expected_post_staple)

        # Also verify release succeeds when there are no nested Mach-Os (bash 3.2 empty array safety).
        root_no_nested, artifacts_nn, stub_bin_nn, log_file_nn, _ = (
            self.make_stubbed_release_fixture("0.2.0", "3", with_nested_macho=False)
        )
        proc_nn = self.run_stubbed_release(
            root_no_nested, artifacts_nn, stub_bin_nn, log_file_nn
        )
        self.assertEqual(proc_nn.returncode, 0, proc_nn.stderr)

    def test_fails_when_nm_or_strings_still_shows_users_path(self):
        cases = (
            ("nm_leak", {"TEST_NM_LEAK": "1"}, "nm -ap"),
            ("strings_main_leak", {"TEST_STRINGS_LEAK": "1"}, "strings"),
            ("strings_nested_leak", {"TEST_NESTED_STRINGS_LEAK": "1"}, "strings"),
        )
        for label, extra_env, expected_tool in cases:
            with self.subTest(case=label):
                root, artifacts, stub_bin, log_file, _ = (
                    self.make_stubbed_release_fixture("0.2.0", "3")
                )
                proc = self.run_stubbed_release(
                    root, artifacts, stub_bin, log_file, extra_env=extra_env
                )
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("/Users/", proc.stderr)
                self.assertIn(expected_tool, proc.stderr)
                calls = log_file.read_text(encoding="utf-8").splitlines()
                self.assertFalse(
                    any(line.startswith("codesign ") for line in calls), calls
                )


class PackageLocalGuardTests(unittest.TestCase):
    def test_package_local_strips_and_rejects_users_leak_before_install(self):
        for label, extra_env in (
            ("nm_leak", {"TEST_NM_LEAK": "1"}),
            ("strings_leak", {"TEST_STRINGS_LEAK": "1"}),
        ):
            with self.subTest(case=label):
                tmp = tempfile.TemporaryDirectory()
                self.addCleanup(tmp.cleanup)
                base = Path(tmp.name).resolve()
                root = base / "repo"
                stub_bin = base / "bin"
                log_file = base / "calls.log"
                (root / "scripts").mkdir(parents=True)
                stub_bin.mkdir(parents=True)

                shutil.copy2(PACKAGE_LOCAL_SCRIPT, root / "scripts" / "package_local.sh")
                write_raw_text(root / "project.yml", render_project_yml("0.2.0", "3"))

                write_executable(stub_bin / "pgrep", "#!/bin/sh\nexit 1\n")
                write_executable(stub_bin / "xcodegen", "#!/bin/sh\nexit 0\n")
                write_executable(
                    stub_bin / "xcodebuild",
                    (
                        "#!/bin/sh\n"
                        "set -eu\n"
                        "derived=\"\"\n"
                        "rel_ver=\"0.2.0\"\n"
                        "while [ \"$#\" -gt 0 ]; do\n"
                        "  case \"$1\" in\n"
                        "    -derivedDataPath) derived=\"$2\"; shift 2 ;;\n"
                        "    MARKODE_RELEASE_VERSION=*) rel_ver=\"${1#MARKODE_RELEASE_VERSION=}\"; shift ;;\n"
                        "    *) shift ;;\n"
                        "  esac\n"
                        "done\n"
                        "app=\"$derived/Build/Products/Release/Markode.app\"\n"
                        "mkdir -p \"$app/Contents/MacOS\" \"$app/Contents/Helpers\"\n"
                        "cat > \"$app/Contents/Info.plist\" <<EOF\n"
                        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
                        "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" "
                        "\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
                        "<plist version=\"1.0\">\n"
                        "<dict>\n"
                        "  <key>CFBundleShortVersionString</key>\n"
                        "  <string>0.2.0</string>\n"
                        "  <key>MarkodeReleaseVersion</key>\n"
                        "  <string>$rel_ver</string>\n"
                        "  <key>CFBundleVersion</key>\n"
                        "  <string>3</string>\n"
                        "</dict>\n"
                        "</plist>\n"
                        "EOF\n"
                        "printf 'MACHO\\n' > \"$app/Contents/MacOS/Markode\"\n"
                        "printf 'MACHO\\n' > \"$app/Contents/Helpers/Helper\"\n"
                    ),
                )
                write_executable(
                    stub_bin / "codesign",
                    (
                        "#!/bin/sh\n"
                        "set -eu\n"
                        "printf 'codesign %s\\n' \"$*\" >> \"$TEST_LOG\"\n"
                        "for arg in \"$@\"; do\n"
                        "  case \"$arg\" in\n"
                        "    --extract-certificates=*)\n"
                        "      prefix=\"${arg#--extract-certificates=}\"\n"
                        "      printf 'FAKE_DER_CERT' > \"${prefix}0\"\n"
                        "      exit 0\n"
                        "      ;;\n"
                        "    -dv)\n"
                        "      printf 'CodeDirectory v=20500 flags=0x10000(runtime)\\n' >&2\n"
                        "      printf 'Authority=Developer ID Application: Test Signer (5WF7HRPLRX)\\n' >&2\n"
                        "      printf 'Timestamp=2026-12-22 00:00:00 +0000\\n' >&2\n"
                        "      exit 0\n"
                        "      ;;\n"
                        "  esac\n"
                        "done\n"
                        "exit 0\n"
                    ),
                )
                write_executable(
                    stub_bin / "file",
                    (
                        "#!/bin/sh\n"
                        "set -eu\n"
                        "target=\"\"\n"
                        "for arg in \"$@\"; do target=\"$arg\"; done\n"
                        "case \"$(basename \"$target\")\" in\n"
                        "  Markode|Helper) printf 'Mach-O 64-bit executable arm64\\n' ;;\n"
                        "  *) printf 'ASCII text\\n' ;;\n"
                        "esac\n"
                    ),
                )
                write_executable(
                    stub_bin / "strip",
                    "#!/bin/sh\nset -eu\nprintf 'strip %s\\n' \"$*\" >> \"$TEST_LOG\"\n",
                )
                write_executable(
                    stub_bin / "nm",
                    (
                        "#!/bin/sh\n"
                        "set -eu\n"
                        "if [ \"${TEST_NM_LEAK:-0}\" = \"1\" ]; then\n"
                        "  printf '0000000000000000 - 00 0001   OSO /Users/builder/leak.o\\n'\n"
                        "else\n"
                        "  printf '0000000100000000 T _main\\n'\n"
                        "fi\n"
                    ),
                )
                write_executable(
                    stub_bin / "strings",
                    (
                        "#!/bin/sh\n"
                        "set -eu\n"
                        "if [ \"${TEST_STRINGS_LEAK:-0}\" = \"1\" ]; then\n"
                        "  printf '/Users/builder/leak.swift\\n'\n"
                        "else\n"
                        "  printf 'Markode\\n'\n"
                        "fi\n"
                    ),
                )

                env = os.environ.copy()
                env.pop("MARKODE_RELEASE_VERSION", None)
                env["PATH"] = str(stub_bin) + os.pathsep + env.get("PATH", "")
                env["TEST_LOG"] = str(log_file)
                env.update(extra_env)

                proc = run_cmd(
                    ["/usr/bin/env", "zsh", str(root / "scripts" / "package_local.sh")],
                    cwd=root,
                    env=env,
                )
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("/Users/", proc.stderr)
                calls = log_file.read_text(encoding="utf-8").splitlines()
                self.assertTrue(
                    any(line.startswith("strip -S ") for line in calls), calls
                )


class PublishReleaseGuardTests(unittest.TestCase):
    def make_publish_fixture(self, version="0.2.0", build="3"):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        base = Path(tmp.name).resolve()
        origin = base / "origin.git"
        root = base / "repo"
        artifacts = base / "artifacts"
        stub_bin = base / "bin"
        origin.mkdir(parents=True)
        root.mkdir(parents=True)
        artifacts.mkdir(parents=True)
        stub_bin.mkdir(parents=True)

        bare_proc = run_cmd(["git", "init", "--bare"], cwd=origin)
        self.assertEqual(bare_proc.returncode, 0, bare_proc.stderr)

        scripts = root / "scripts"
        scripts.mkdir(parents=True)
        for src in (PUBLISH_RELEASE_SCRIPT, CHANGELOG_SCRIPT):
            shutil.copy2(src, scripts / src.name)
        kit_cli = REPO_ROOT / "Packages" / "AppUpdateKit" / "CLI" / "update_kit.py"
        dest_kit_cli = root / "Packages" / "AppUpdateKit" / "CLI" / "update_kit.py"
        dest_kit_cli.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(kit_cli, dest_kit_cli)

        write_raw_text(root / "project.yml", render_project_yml(version, build))
        (root / "CHANGELOG.md").write_text(
            render_changelog([version]), encoding="utf-8"
        )
        init_git_repo(root)
        git_commit_all(root, "Release %s (%s)" % (version, build))
        recorded_commit = run_cmd(["git", "rev-parse", "HEAD"], cwd=root).stdout.strip()

        add_remote = run_cmd(
            ["git", "remote", "add", "origin", str(origin)], cwd=root
        )
        self.assertEqual(add_remote.returncode, 0, add_remote.stderr)
        push_head = run_cmd(
            ["git", "push", "origin", "HEAD:refs/heads/main"], cwd=root
        )
        self.assertEqual(push_head.returncode, 0, push_head.stderr)

        dmg_path = artifacts / ("Markode-%s-%s.dmg" % (version, build))
        dmg_bytes = b"notarized-markode-dmg"
        dmg_path.write_bytes(dmg_bytes)
        dmg_sha256 = hashlib.sha256(dmg_bytes).hexdigest()
        manifest_path = Path(str(dmg_path) + ".json")
        manifest_path.write_text(
            json.dumps(
                {
                    "schema_version": 1,
                    "commit": recorded_commit,
                    "release_version": version,
                    "version": version,
                    "build": build,
                    "channel": "stable",
                    "dmg": dmg_path.name,
                    "sha256": dmg_sha256,
                },
                indent=2,
            )
            + "\n",
            encoding="utf-8",
        )

        for tool in ("codesign", "xcrun", "spctl"):
            write_executable(stub_bin / tool, "#!/bin/sh\nexit 0\n")

        return root, origin, dmg_path, manifest_path, stub_bin, recorded_commit

    def run_publish_dry_run(self, root, dmg_path, stub_bin):
        env = os.environ.copy()
        for key in PUBLISH_ENV_KEYS:
            env.pop(key, None)
        env["PATH"] = str(stub_bin) + os.pathsep + env.get("PATH", "")
        return run_cmd(
            [
                "/bin/bash",
                str(root / "scripts" / "publish_release.sh"),
                "--dmg",
                str(dmg_path),
                "--dry-run",
            ],
            cwd=root,
            env=env,
        )

    def test_requires_manifest_and_matching_sha256(self):
        root, _, dmg_path, manifest_path, stub_bin, recorded_commit = (
            self.make_publish_fixture("0.2.0", "3")
        )
        git_tag(root, "v0.2.0")
        push_tag = run_cmd(["git", "push", "origin", "v0.2.0"], cwd=root)
        self.assertEqual(push_tag.returncode, 0, push_tag.stderr)

        original_manifest = manifest_path.read_text(encoding="utf-8")

        # Missing <dmg>.json fails.
        manifest_path.unlink()
        missing = self.run_publish_dry_run(root, dmg_path, stub_bin)
        self.assertNotEqual(missing.returncode, 0)
        self.assertIn(".dmg.json", missing.stderr)

        # Mismatched sha256 fails.
        tampered = json.loads(original_manifest)
        tampered["sha256"] = "0" * 64
        manifest_path.write_text(json.dumps(tampered) + "\n", encoding="utf-8")
        bad_sha = self.run_publish_dry_run(root, dmg_path, stub_bin)
        self.assertNotEqual(bad_sha.returncode, 0)
        self.assertIn("SHA-256", bad_sha.stderr)

        # Mismatched build fails.
        bad_build_data = json.loads(original_manifest)
        bad_build_data["build"] = "99"
        manifest_path.write_text(json.dumps(bad_build_data) + "\n", encoding="utf-8")
        bad_build = self.run_publish_dry_run(root, dmg_path, stub_bin)
        self.assertNotEqual(bad_build.returncode, 0)
        self.assertIn("build", bad_build.stderr)

        # Restored valid manifest passes and emits --verify-tag.
        manifest_path.write_text(original_manifest, encoding="utf-8")
        ok = self.run_publish_dry_run(root, dmg_path, stub_bin)
        self.assertEqual(ok.returncode, 0, ok.stderr)
        self.assertIn("--verify-tag", ok.stdout)
        self.assertIn(recorded_commit, ok.stdout)

    def test_requires_tag_locally_and_on_origin_at_recorded_commit(self):
        root, _, dmg_path, _, stub_bin, recorded_commit = (
            self.make_publish_fixture("0.2.0", "3")
        )

        # No tag anywhere fails.
        no_tag = self.run_publish_dry_run(root, dmg_path, stub_bin)
        self.assertNotEqual(no_tag.returncode, 0)
        self.assertIn("does not exist locally", no_tag.stderr)

        # Tag locally only (not on origin) fails.
        git_tag(root, "v0.2.0")
        local_only = self.run_publish_dry_run(root, dmg_path, stub_bin)
        self.assertNotEqual(local_only.returncode, 0)
        self.assertIn("does not exist on origin", local_only.stderr)

        # Tag pointing to wrong commit locally and on origin fails.
        (root / "extra.txt").write_text("next commit\n", encoding="utf-8")
        git_commit_all(root, "Commit after DMG")
        git_tag(root, "v0.2.0", force=True)
        push_wrong = run_cmd(["git", "push", "origin", "v0.2.0"], cwd=root)
        self.assertEqual(push_wrong.returncode, 0, push_wrong.stderr)

        wrong_commit = self.run_publish_dry_run(root, dmg_path, stub_bin)
        self.assertNotEqual(wrong_commit.returncode, 0)
        self.assertIn("differs from recorded DMG commit", wrong_commit.stderr)

        # Annotated tag on recorded commit pushed to origin succeeds even after
        # deleting local tag (verifying offline git fetch --tags origin).
        retag = run_cmd(
            ["git", "tag", "-f", "-a", "v0.2.0", "-m", "Release v0.2.0", recorded_commit],
            cwd=root,
        )
        self.assertEqual(retag.returncode, 0, retag.stderr)
        push_good = run_cmd(["git", "push", "--force", "origin", "v0.2.0"], cwd=root)
        self.assertEqual(push_good.returncode, 0, push_good.stderr)
        del_local = run_cmd(["git", "tag", "-d", "v0.2.0"], cwd=root)
        self.assertEqual(del_local.returncode, 0, del_local.stderr)

        ok = self.run_publish_dry_run(root, dmg_path, stub_bin)
        self.assertEqual(ok.returncode, 0, ok.stderr)
        self.assertIn("--verify-tag", ok.stdout)

        # Divergent local tag (HEAD vs origin's recorded_commit) fails.
        git_tag(root, "v0.2.0", force=True)
        diverged = self.run_publish_dry_run(root, dmg_path, stub_bin)
        self.assertNotEqual(diverged.returncode, 0)


class _FakeHTTPResponse:
    def __init__(self, status=200, headers=None, url="https://release-assets.githubusercontent.com/dmg"):
        self.status = status
        self.headers = headers or {}
        self._url = url

    def getcode(self):
        return self.status

    def geturl(self):
        return self._url

    def read(self, _size=-1):
        return b"x"

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, tb):
        return False


class PublishUpdateFeedGuardTests(unittest.TestCase):
    def make_feed_fixture(self, version="0.2.0", build="3"):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        work = Path(tmp.name).resolve()
        dmg_bytes = b"notarized-stable-dmg-bytes"
        dmg_name = "Markode-%s-%s.dmg" % (version, build)
        dmg_path = work / dmg_name
        dmg_path.write_bytes(dmg_bytes)
        sha256 = hashlib.sha256(dmg_bytes).hexdigest()
        size = len(dmg_bytes)
        download_url = (
            "https://github.com/elijah7x/markode/releases/download/v%s/%s"
            % (version, dmg_name)
        )
        feed_data = {
            "schema_version": 1,
            "version": version,
            "build": build,
            "minimum_system_version": "15.0",
            "download_url": download_url,
            "sha256": sha256,
            "size": size,
            "notes": "Release notes for %s" % version,
            "published_at": "2026-12-22T00:00:00Z",
        }
        feed_path = work / "updates.json"
        feed_path.write_text(json.dumps(feed_data, indent=2) + "\n", encoding="utf-8")
        return feed_path, dmg_path, feed_data

    def test_offline_flag_works_for_dry_run_and_requires_dry_run(self):
        feed_path, dmg_path, _ = self.make_feed_fixture("0.2.0", "3")

        ok = run_cmd(
            [
                sys.executable,
                str(PUBLISH_FEED_SCRIPT),
                "--feed",
                str(feed_path),
                "--dmg",
                str(dmg_path),
                "--dry-run",
                "--offline",
            ]
        )
        self.assertEqual(ok.returncode, 0, ok.stderr)
        self.assertIn("skipped (--offline)", ok.stdout)

        bad = run_cmd(
            [
                sys.executable,
                str(PUBLISH_FEED_SCRIPT),
                "--feed",
                str(feed_path),
                "--dmg",
                str(dmg_path),
                "--offline",
            ]
        )
        self.assertEqual(bad.returncode, 2)
        self.assertIn("--offline requires --dry-run", bad.stderr)

    def test_refuses_mismatched_github_asset_or_unreachable_download_url(self):
        mod = load_publish_feed_module()
        feed_path, dmg_path, feed = self.make_feed_fixture("0.2.0", "3")
        valid_asset = {
            "name": dmg_path.name,
            "state": "uploaded",
            "size": feed["size"],
            "digest": "sha256:" + feed["sha256"],
            "browser_download_url": feed["download_url"],
        }
        valid_release = {
            "tag_name": "v0.2.0",
            "draft": False,
            "prerelease": False,
            "assets": [valid_asset],
        }

        # Missing GitHub release -> refused.
        with mock.patch.object(mod, "gh_api", return_value=None):
            with self.assertRaises(RuntimeError):
                mod.verify_github_release_asset("elijah7x/markode", feed)

        # Draft or prerelease -> refused.
        for bad_release in (
            dict(valid_release, draft=True),
            dict(valid_release, prerelease=True),
            dict(valid_release, assets=[]),
        ):
            with mock.patch.object(mod, "gh_api", return_value=bad_release):
                with self.assertRaises(ValueError):
                    mod.verify_github_release_asset("elijah7x/markode", feed)

        # Asset size mismatch, missing digest, wrong digest -> refused.
        for bad_asset in (
            dict(valid_asset, size=feed["size"] + 1),
            dict(valid_asset, digest=None),
            dict(valid_asset, digest="sha256:" + ("0" * 64)),
            dict(valid_asset, browser_download_url="https://github.com/elijah7x/markode/releases/download/v0.2.0/Wrong.dmg"),
        ):
            rel = dict(valid_release, assets=[bad_asset])
            with mock.patch.object(mod, "gh_api", return_value=rel):
                with self.assertRaises(ValueError):
                    mod.verify_github_release_asset("elijah7x/markode", feed)

        # Unreachable download URL (404 / URLError) -> refused.
        err_404 = urllib.error.HTTPError(
            feed["download_url"], 404, "Not Found", {}, io.BytesIO(b"")
        )
        with mock.patch.object(mod.urllib.request, "urlopen", side_effect=err_404):
            with self.assertRaises(RuntimeError):
                mod.verify_download_url(feed["download_url"], feed["size"])

        with mock.patch.object(
            mod.urllib.request,
            "urlopen",
            side_effect=urllib.error.URLError("offline"),
        ):
            with self.assertRaises(RuntimeError):
                mod.verify_download_url(feed["download_url"], feed["size"])

        # Size mismatch in HTTP response -> refused.
        wrong_len_resp = _FakeHTTPResponse(
            status=200, headers={"Content-Length": str(feed["size"] + 10)}
        )
        with mock.patch.object(mod.urllib.request, "urlopen", return_value=wrong_len_resp):
            with self.assertRaises(ValueError):
                mod.verify_download_url(feed["download_url"], feed["size"])

        # HEAD 405 -> falls back to ranged GET 206 with Content-Range matching size.
        err_405 = urllib.error.HTTPError(
            feed["download_url"], 405, "Method Not Allowed", {}, io.BytesIO(b"")
        )
        ranged_ok = _FakeHTTPResponse(
            status=206,
            headers={"Content-Range": "bytes 0-0/%d" % feed["size"]},
        )
        with mock.patch.object(
            mod.urllib.request, "urlopen", side_effect=[err_405, ranged_ok]
        ):
            status, reported_size, _ = mod.verify_download_url(
                feed["download_url"], feed["size"]
            )
            self.assertEqual(status, 206)
            self.assertEqual(reported_size, feed["size"])

        # Full dry-run and publish succeed when asset digest/size and URL match.
        def fake_gh_api(repo, endpoint, payload=None, method=None, optional=False):
            if endpoint == "releases/tags/v0.2.0":
                return valid_release
            if endpoint == "pages":
                return {"source": {"branch": "gh-pages", "path": "/"}, "cname": None}
            if endpoint == "git/ref/heads/gh-pages":
                return None
            if endpoint == "git/blobs":
                return {"sha": "blobsha123"}
            if endpoint == "git/trees":
                return {"sha": "treesha123"}
            if endpoint == "git/commits":
                return {"sha": "commitsha123"}
            if endpoint == "git/refs":
                return {"ref": "refs/heads/gh-pages"}
            raise AssertionError("Unexpected gh_api call: %s" % endpoint)

        ok_resp = _FakeHTTPResponse(
            status=200, headers={"Content-Length": str(feed["size"])}
        )
        with mock.patch.object(mod, "gh_api", side_effect=fake_gh_api), mock.patch.object(
            mod.urllib.request, "urlopen", return_value=ok_resp
        ):
            self.assertEqual(
                mod.main(
                    ["--feed", str(feed_path), "--dmg", str(dmg_path), "--dry-run"]
                ),
                0,
            )
            self.assertEqual(
                mod.main(["--feed", str(feed_path), "--dmg", str(dmg_path)]),
                0,
            )


if __name__ == "__main__":
    unittest.main()
