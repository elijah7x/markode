#!/usr/bin/env python3
"""Unit tests for Markode versioning and release guard scripts.

Run:
    python3 scripts/test_versioning.py
"""

import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
SCRIPTS_DIR = REPO_ROOT / "scripts"
BUMP_SCRIPT = SCRIPTS_DIR / "bump_version.py"
FEED_SCRIPT = SCRIPTS_DIR / "make_update_feed.py"
RELEASE_SCRIPT = SCRIPTS_DIR / "release.sh"
CHANGELOG_SCRIPT = SCRIPTS_DIR / "build_changelog.py"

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
    def make_feed_inputs(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        work = Path(tmp.name)
        dmg = work / "Markode-0.1.0-2.dmg"
        dmg.write_bytes(b"fake-dmg-content")
        out = work / "updates.json"
        return dmg, out

    def run_feed(
        self,
        dmg,
        out,
        version="0.1.0",
        build="2",
        min_os="15.0",
        base_url="https://elijah.ac.cn/markode/releases/v0.1.0-2",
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
        proc = self.run_feed(dmg, out, version="0.1.0", build="2", min_os="15.0")
        self.assertEqual(proc.returncode, 0, proc.stderr)

        payload = json.loads(out.read_text(encoding="utf-8"))
        self.assertEqual(payload["schema_version"], 1)
        self.assertEqual(payload["version"], "0.1.0")
        self.assertEqual(payload["build"], "2")
        self.assertEqual(payload["minimum_system_version"], "15.0")
        self.assertEqual(
            payload["download_url"],
            "https://elijah.ac.cn/markode/releases/v0.1.0-2/Markode-0.1.0-2.dmg",
        )
        self.assertEqual(
            payload["sha256"], hashlib.sha256(b"fake-dmg-content").hexdigest()
        )
        self.assertEqual(payload["size"], len(b"fake-dmg-content"))

        # 3-part minimum_system_version and explicit :443 on github.com allowed host.
        proc3 = self.run_feed(
            dmg,
            out,
            version="0.1.0",
            build="2",
            min_os="15.0.1",
            base_url="https://github.com:443/elijah7x/markode/releases/download/v0.1.0",
        )
        self.assertEqual(proc3.returncode, 0, proc3.stderr)
        self.assertEqual(
            json.loads(out.read_text(encoding="utf-8"))["minimum_system_version"],
            "15.0.1",
        )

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


if __name__ == "__main__":
    unittest.main()
