"""scripts/clean-builds.py のテスト（一時フォルダだけを使い、アプリの登録には触れない）"""

import contextlib
import importlib.util
import io
import os
import subprocess
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

PATH = Path(__file__).resolve().parent.parent / "clean-builds.py"
spec = importlib.util.spec_from_file_location("clean_builds", PATH)
cb = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cb)

NOW = time.time()
OLD = NOW - 10 * 86400
LIMIT = NOW - 3 * 86400


class CleanBuildsTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()

    def worktree(self, name, modified=OLD, **fields):
        path = self.root / name
        product = path / "build/Products/utter.app"
        product.mkdir(parents=True)
        (path / "code.swift").write_text("code")
        (product / "binary").write_text("binary")
        subprocess.run(["git", "init", "-q", str(path)], check=True)
        for item in [product / "binary", product, product.parent, path / "build"]:
            os.utime(item, (modified, modified))
        return {"path": path, **fields}

    def clean(self, *worktrees, opened=(), delete=True):
        with contextlib.redirect_stdout(io.StringIO()) as output:
            _, failures = cb.clean_builds(list(worktrees), list(opened), LIMIT, delete)
        self.assertEqual(failures, 0)
        return output.getvalue()

    def assertKept(self, worktree, **options):
        self.clean(worktree, **options)
        self.assertTrue((worktree["path"] / "build/Products/utter.app/binary").exists())

    def test_古い_build_だけを消しコードは残す(self):
        worktree = self.worktree("old")
        self.assertIn("消した", self.clean(worktree))
        self.assertFalse((worktree["path"] / "build").exists())
        self.assertTrue((worktree["path"] / "code.swift").exists())

    def test_既定では消さない(self):
        worktree = self.worktree("old")
        self.assertIn("消す対象", self.clean(worktree, delete=False))
        self.assertKept(worktree, delete=False)

    def test_奥のファイルが1つでも新しければ残す(self):
        worktree = self.worktree("recent")
        os.utime(worktree["path"] / "build/Products/utter.app/binary", (NOW, NOW))
        self.assertKept(worktree)

    def add_package(self, worktree, modified):
        build = worktree["path"] / "Packages/UtterCore/.build"
        build.mkdir(parents=True)
        (build.parent / "Package.swift").write_text("code")
        (build / "object").write_text("object")
        for item in [build / "object", build]:
            os.utime(item, (modified, modified))
        return build

    def test_Package_のビルド結果も消しソースは残す(self):
        worktree = self.worktree("package")
        build = self.add_package(worktree, OLD)
        self.assertIn("2 か所", self.clean(worktree))
        self.assertFalse(build.exists())
        self.assertTrue((build.parent / "Package.swift").exists())

    def test_Package_だけ最近使っていても全部残す(self):
        worktree = self.worktree("package")
        build = self.add_package(worktree, NOW)
        self.assertKept(worktree)
        self.assertTrue((build / "object").exists())

    def test_途中のフォルダがリンクなら先を消さない(self):
        target = self.worktree("target")
        build = self.add_package(target, OLD)
        worktree = self.worktree("link")
        (worktree["path"] / "Packages").symlink_to(target["path"] / "Packages")
        self.assertKept(worktree)
        self.assertTrue((build / "object").exists())

    def test_元のフォルダと実機用も古ければ消す(self):
        for worktree in [self.worktree("main"), self.worktree("device-build", branch="refs/heads/local/device-build")]:
            self.clean(worktree)
            self.assertFalse((worktree["path"] / "build").exists())

    def test_ロック中は残す(self):
        self.assertKept(self.worktree("b", locked=""))

    def add_profile(self, worktree):
        profile = worktree["path"] / cb.KEPT_FILES[0]
        profile.parent.mkdir(parents=True)
        profile.write_text("profile")
        (profile.parent / "binary").write_text("binary")
        for item in [profile, profile.parent / "binary"]:
            os.utime(item, (OLD, OLD))
        return profile

    def test_署名の失効日を読むファイルだけは残す(self):
        worktree = self.worktree("device")
        profile = self.add_profile(worktree)
        self.assertIn("消した", self.clean(worktree))
        self.assertEqual(profile.read_text(), "profile")
        self.assertEqual([path for path in (worktree["path"] / "build").rglob("*") if path.is_file()], [profile])

    def test_残すファイルしかなければ何もしない(self):
        worktree = self.worktree("device")
        self.add_profile(worktree)
        self.clean(worktree)
        self.assertEqual(self.clean(worktree), "")

    def test_使用中は残し名前が似た別のフォルダは区別する(self):
        worktree = self.worktree("used")
        build = worktree["path"] / "build"
        self.assertKept(worktree, opened=[f"{build}/Products/utter.app/binary"])
        self.clean(worktree, opened=[f"{build}-other/file"])
        self.assertFalse(build.exists())

    def test_git_で管理しているファイルがあれば残す(self):
        worktree = self.worktree("tracked")
        subprocess.run(["git", "-C", str(worktree["path"]), "add", "-f", "build"], check=True)
        self.assertKept(worktree)

    def test_リンクの先は消さない(self):
        target = self.worktree("target")
        link = self.root / "link"
        link.mkdir()
        (link / "build").symlink_to(target["path"] / "build")
        self.clean({"path": link})
        self.assertTrue((target["path"] / "build/Products").exists())

    def test_git_で確かめられなければ残す(self):
        worktree = self.worktree("broken")
        with mock.patch.object(cb, "run", side_effect=subprocess.CalledProcessError(128, "git")):
            self.assertKept(worktree)

    def test_worktree_の一覧を読む(self):
        parsed = cb.parse_worktrees(
            "worktree /a b\0HEAD 1\0branch refs/heads/main\0\0worktree /c\0HEAD 2\0detached\0locked\0\0")
        self.assertEqual([w["path"] for w in parsed], [Path("/a b"), Path("/c")])
        self.assertEqual(parsed[0]["branch"], "refs/heads/main")
        self.assertIn("locked", parsed[1])

    def test_実体のない_utter_の登録だけを選ぶ(self):
        existing = self.root / "utter.app"
        (existing / "Contents").mkdir(parents=True)
        (existing / "Contents/Info.plist").write_text("plist")
        ios = self.root / "ios/utter.app"
        ios.mkdir(parents=True)
        (ios / "Info.plist").write_text("plist")
        gone = self.root / "gone dir/utter.app"
        hollow = self.root / "hollow/utter.app"
        (hollow / "Contents/Frameworks").mkdir(parents=True)
        dump = "\n".join(f"path:                       {path} (0x1a2b)" for path in [
            existing, ios, gone, hollow, self.root / "Other.app", "/Volumes/外付け/utter.app"])
        self.assertEqual(cb.stale_registrations(dump), [str(gone), str(hollow)])

    def test_読む許可がないものは無いとみなさない(self):
        with mock.patch.object(cb.os, "lstat", side_effect=PermissionError):
            self.assertFalse(cb.is_missing("/x"))
            self.assertFalse(cb.is_missing_app("/x"))

    def test_使用中か調べられなければ止まる(self):
        with mock.patch.object(cb.subprocess, "run", return_value=mock.Mock(stdout="")):
            with self.assertRaises(RuntimeError):
                cb.open_paths()

    def test_1日に1回だけ動き失敗した日はやり直す(self):
        clean = mock.Mock(side_effect=[1, 0, 0])
        with mock.patch.object(cb, "state_directory", return_value=self.root / "state"), \
                contextlib.redirect_stdout(io.StringIO()):
            days = ["2026-12-27", "2026-12-27", "2026-12-27", "2026-12-28"]
            self.assertEqual([cb.run_once_a_day(clean, day) for day in days], [1, 0, 0, 0])
        self.assertEqual(clean.call_count, 3)


if __name__ == "__main__":
    unittest.main()
