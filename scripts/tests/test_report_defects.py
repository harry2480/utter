"""scripts/report-defects.py のテスト（ネットワーク・ログ・端末に触れない）"""

import contextlib
import importlib.util
import io
import json
import plistlib
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest import mock

PATH = Path(__file__).resolve().parent.parent / "report-defects.py"
spec = importlib.util.spec_from_file_location("report_defects", PATH)
rd = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rd)

APP = "/Users/someone" + rd.APP_EXECUTABLE
NOW = rd.parse_time("2026-12-23 10:00:00.123456+0900")

BUILD_A = "aaaaaaaa-0000-0000-0000-000000000000"
BUILD_B = "bbbbbbbb-0000-0000-0000-000000000000"


def log_line(message, category="pet", path=APP, kind="Error"):
    return json.dumps({
        "messageType": kind, "processImagePath": path, "category": category,
        "eventMessage": message, "timestamp": "2026-12-23 10:00:00.123456+0900"})


def crash(symbol="Foo.bar()", bundle="com.example.voice.mac", image="utter", bug_type="309",
          uuid="aaaaaaaa-0000-0000-0000-000000000000", app="utter", time="2026-12-23 10:00:00.00 +0900", **report):
    header = {
        "bug_type": bug_type, "bundleID": bundle, "app_name": app, "app_version": "0.1",
        "build_version": "1", "os_version": "macOS 27.2.1 (26C1)", "slice_uuid": uuid,
        "timestamp": time}
    body = {
        "exception": {"type": "EXC_CRASH", "signal": "SIGABRT"}, "faultingThread": 0,
        "procPath": APP, "asi": {"lib": ["秘密の本文"]},
        "threads": [{"frames": [
            {"imageIndex": 0, "symbol": "abort"}, {"imageIndex": 1, "symbol": symbol}]}],
        "usedImages": [
            {"name": "libsystem_c.dylib", "path": "/usr/lib/system/libsystem_c.dylib"},
            {"name": image, "path": "/Users/someone/x"}], **report}
    return json.dumps(header) + "\n" + json.dumps(body)


class LogTests(unittest.TestCase):
    def test_counts_same_failure_once(self):
        lines = [log_line("ペットの位置を保存できませんでした")] * 2 + ["壊れた行"]
        defects = rd.log_defects(lines, "macOS 27")
        self.assertEqual([(d.title, d.count) for d in defects], [("macOS: ペットの位置を保存できない", 2)])

    def test_ignores_tests_and_notices(self):
        lines = [
            log_line("ペットの位置を保存できませんでした", path="/x/xctest"),
            log_line("ペットの位置を保存できませんでした", path="/repo/build" + rd.APP_EXECUTABLE),
            log_line("ペットの位置を保存できませんでした", kind="Default")]
        self.assertEqual(rd.log_defects(lines, ""), [])

    def test_ignores_expected_shortcut_failures(self):
        self.assertIsNone(rd.classify_log("shortcut", "録音ショートカット: 登録できません: 入力監視の許可がない"))
        self.assertIsNotNone(rd.classify_log(
            "shortcut", "イベントタップを作成できません: x, 許可は付いているが作成できない（…）"))
        stopped = "OS がイベントタップを止めました（タイムアウト）: 修飾キー単独/listenOnly, タップを外しました, "
        self.assertIsNone(rd.classify_log("shortcut", stopped + "入力監視=false, アクセシビリティ=true"))
        self.assertIsNotNone(rd.classify_log("shortcut", stopped + "入力監視=true, アクセシビリティ=false"))
        self.assertIsNotNone(rd.classify_log(
            "shortcut", "録音ショートカット: 登録できません: RegisterEventHotKey が失敗（OSStatus -1）"))

    def test_uses_version_of_the_app_that_failed(self):
        hour = timedelta(hours=1)
        installed = {APP: ("0.2", NOW - hour), rd.APP_EXECUTABLE: ("0.1", NOW - hour)}
        message = "ペットの位置を保存できませんでした"

        def version(path, apps):
            return rd.log_defects([log_line(message, path=path)], "", apps)[0].version

        self.assertEqual(version(APP, installed), "0.2")
        self.assertEqual(version(rd.APP_EXECUTABLE, installed), "0.1")
        self.assertEqual(version(APP, {APP: ("0.2", NOW + hour)}), "不明")

    def test_unknown_message_is_not_published(self):
        defect = rd.log_defects([log_line("本文が混ざった文", category="ask")], "macOS")[0]
        self.assertNotIn("本文が混ざった文", defect.title + rd.issue_body(defect))


class CrashTests(unittest.TestCase):
    def test_reads_own_frame_without_private_data(self):
        defect = rd.parse_crash(crash())
        body = rd.issue_body(defect)
        self.assertIn("utter: Foo.bar()", body)
        for private in ("秘密の本文", "/Users", "someone", "com.example"):
            self.assertNotIn(private, defect.title + body)

    def test_ignores_other_reports(self):
        self.assertIsNone(rd.parse_crash(crash(app="other")))
        self.assertIsNone(rd.parse_crash(crash(bug_type="298")))
        self.assertIsNone(rd.parse_crash(crash(image="XCTestCore")))
        self.assertIsNone(rd.parse_crash(crash(parentProc="debugserver")))
        self.assertIsNone(rd.parse_crash("壊れたファイル"))
        build = "/Users/someone/build/Debug/utter.app/Contents/MacOS/utter"
        self.assertIsNone(rd.parse_crash(crash(procPath=build)))
        simulator = "/Users/USER/Library/Developer/CoreSimulator/Devices/X/utter.app/utter"
        self.assertIsNone(rd.parse_crash(crash(bundle="com.example.ios", procPath=simulator)))

    def test_redacted_home_path(self):
        path = "/Users/USER/*/utter.app/Contents/MacOS/utter"
        self.assertIsNotNone(rd.parse_crash(crash(procPath=path)))
        self.assertIsNone(rd.parse_crash(crash(procPath=path, image="utter.debug.dylib")))

    def test_finds_place_of_uncaught_exception(self):
        defect = rd.parse_crash(crash(
            image="Other.dylib", lastExceptionBacktrace=[{"imageIndex": 1, "symbol": "secretVendor"}]))
        self.assertIn("場所: `ほかのライブラリ`", defect.details)
        self.assertNotIn("secretVendor", rd.issue_body(defect))

    def test_finds_iphone_reports_in_listing(self):
        listing = {"files": [{"name": "utter-2026-12-23-101010.ips",
                              "path": "Retired/utter-2026-12-23-101010.ips"}, {"name": "x.ips"}]}
        self.assertEqual(rd.report_paths(listing), ["Retired/utter-2026-12-23-101010.ips"])

    def test_publishes_only_uuid_as_build(self):
        self.assertEqual(rd.parse_crash(crash(uuid="someone@example.com")).builds, {})

    def test_uses_uuid_of_debug_code(self):
        images = [{"name": "libsystem_c.dylib"}, {"name": "utter.debug.dylib", "uuid": BUILD_B}]
        defect = rd.parse_crash(crash(bundle="com.example.ios", uuid=BUILD_A, usedImages=images))
        self.assertEqual(list(defect.builds), [BUILD_B])

    def test_merges_by_place(self):
        merged = rd.merge([rd.parse_crash(crash()), rd.parse_crash(crash(uuid="bbbbbbbb-0000-0000-0000-000000000000")),
                           rd.parse_crash(crash(symbol="Other.run()"))])
        self.assertEqual(sorted(d.count for d in merged), [1, 2])

    def test_symbol_cannot_inject_markup(self):
        self.assertEqual(rd.safe("a`<!-- @x -->"), "a !-- x --")
        self.assertEqual(rd.safe("open /Users/someone/a"), "（省略）")


class IssueTests(unittest.TestCase):
    def setUp(self):
        self.defect = rd.log_defects([log_line("ペットの位置を保存できませんでした")], "macOS")[0]

    def issue(self, state="CLOSED", closed="2026-12-20T00:00:00Z", reason="COMPLETED"):
        return {"number": 7, "state": state, "closedAt": closed, "stateReason": reason,
                "createdAt": "2026-12-01T00:00:00Z",
                "body": rd.issue_body(self.defect)}

    def test_decides(self):
        installed = NOW - timedelta(hours=1)
        before_fix = NOW - timedelta(days=10)
        cases = [
            ([], installed, "create"),
            ([self.issue(state="OPEN", closed=None)], installed, "skip"),
            ([self.issue()], installed, "reopen"),
            ([self.issue()], before_fix, "same-build"),
            ([self.issue()], None, "same-build"),
            ([self.issue(reason="DUPLICATE")], installed, "skip"),
            ([self.issue(reason="NOT_PLANNED")], installed, "skip"),
            ([self.issue(closed="2026-12-23T05:00:00Z")], installed, "skip"),
        ]
        for issues, installed_at, expected in cases:
            apps = {APP: ("", installed_at)} if installed_at else {}
            self.assertEqual(rd.decide(self.defect, issues, apps)[0], expected)

    def iphone(self, uuid, time="2026-12-23 10:00:00.00 +0900"):
        return rd.parse_crash(crash(bundle="com.example.voice.ios.keyboard", uuid=uuid, time=time))

    def test_iphone_reopens_only_for_other_build(self):
        old, new = self.iphone(BUILD_A), self.iphone(BUILD_B)
        issue = {**self.issue(), "body": rd.issue_body(old)}
        self.assertEqual(rd.decide(old, [issue], {})[0], "same-build")
        self.assertEqual(rd.decide(new, [issue], {})[0], "reopen")
        # 新しいビルドで起きたのが閉じる前だけなら、開き直さない
        mixed = rd.merge([old, self.iphone(BUILD_B, "2026-12-19 10:00:00.00 +0900")])[0]
        self.assertEqual(rd.decide(mixed, [issue], {})[0], "same-build")

    def test_iphone_records_builds_in_body(self):
        body = rd.issue_body(self.iphone(BUILD_A))
        new = self.iphone(BUILD_B)
        for issue in ({**self.issue(state="OPEN", closed=None), "body": body},
                      {**self.issue(), "body": body}):
            edits = [text for arguments, text in self.report([new], True, [issue])
                     if arguments[1] == "edit"]
            self.assertEqual(len(edits), 1)
            self.assertIn(BUILD_A, edits[0])
            self.assertIn(BUILD_B, edits[0])
            self.assertEqual(rd.decide(new, [{**self.issue(), "body": edits[0]}], {})[0], "same-build")

    def report(self, defects, create, issues=()):
        calls = []

        def run(*arguments, body=None):
            calls.append((arguments, body))
            return "https://example.com/1"

        with contextlib.redirect_stdout(io.StringIO()):
            rd.report(defects, list(issues), {}, "o/r", create, run=run)
        return calls

    def test_uses_install_time_of_the_app_that_failed(self):
        hour = timedelta(hours=1)
        # ホームの utter は閉じた後に入れ直し、/Applications の utter は古いまま
        apps = {str(Path.home()) + rd.APP_EXECUTABLE: ("", NOW - hour),
                rd.APP_EXECUTABLE: ("", NOW - timedelta(days=10))}
        worker = rd.APP_EXECUTABLE.replace("MacOS/utter", "XPCServices/W.xpc/Contents/MacOS/W")
        for path, expected in ((rd.APP_EXECUTABLE, "same-build"), (worker, "same-build"),
                               ("/Users/USER/*/utter.app/Contents/MacOS/utter", "reopen")):
            defect = self.defect._replace(path=path)
            self.assertEqual(rd.decide(defect, [self.issue()], apps)[0], expected)

    def test_lock_refuses_second_run(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "lock"
            with rd.exclusive_lock(path), self.assertRaises(RuntimeError):
                with rd.exclusive_lock(path):
                    pass
            with rd.exclusive_lock(path):
                pass

    def test_duplicate_does_not_hide_original(self):
        duplicate = {**self.issue(reason="DUPLICATE"), "number": 9}
        action, issue = rd.decide(self.defect, [self.issue(), duplicate], {APP: ("", NOW - timedelta(hours=1))})
        self.assertEqual((action, issue["number"]), ("reopen", 7))

    def test_reopen_explains_first(self):
        calls = self.report([self.iphone(BUILD_B)], True,
                            [{**self.issue(), "body": rd.issue_body(self.iphone(BUILD_A))}])
        self.assertEqual([arguments[1] for arguments, _ in calls], ["comment", "reopen", "edit"])

    def test_continues_after_failure(self):
        titles = []

        def run(*arguments, body=None):
            titles.append(arguments)
            if len(titles) == 1:
                raise RuntimeError("失敗")
            return ""

        defects = [self.defect._replace(key=str(n)) for n in range(2)]
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            self.assertFalse(rd.report(defects, [], {}, "o/r", True, run=run))
        self.assertEqual(len(titles), 2)

    def test_preview_sends_nothing(self):
        self.assertEqual(self.report([self.defect], create=False), [])

    def test_limits_new_issues(self):
        defects = [self.defect._replace(key=str(n)) for n in range(5)]
        calls = self.report(defects, create=True)
        self.assertEqual(len(calls), rd.MAX_NEW_ISSUES)
        self.assertIn("loop:human", calls[0][0])

    def test_preview_shows_all_details(self):
        defects = [self.defect._replace(key=str(n)) for n in range(5)]
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            rd.report(defects, [], {}, "o/r", False)
        self.assertEqual(output.getvalue().count("最後に起きた日"), 5)

    def test_counts_issues_created_in_last_day(self):
        now = datetime.now(timezone.utc)
        recent, old = ((now - timedelta(hours=hours)).strftime("%Y-%m-%dT%H:%M:%SZ") for hours in (2, 30))
        marked = {**self.issue(state="OPEN", closed=None), "body": rd.marker("other")}
        issues = [{**marked, "createdAt": recent}, {**marked, "createdAt": old},
                  {**marked, "createdAt": recent, "body": "手で作った Issue"}]
        defects = [self.defect._replace(key=str(n)) for n in range(5)]
        self.assertEqual(len(self.report(defects, True, issues)), rd.MAX_NEW_ISSUES - 1)


class ScheduleTests(unittest.TestCase):
    def test_runs_at_login_and_every_hour(self):
        with tempfile.TemporaryDirectory() as home, \
                mock.patch.object(rd.Path, "home", return_value=Path(home)), \
                mock.patch.object(rd.shutil, "which", return_value="/opt/homebrew/bin/gh"), \
                mock.patch.object(rd.subprocess, "run") as run, \
                contextlib.redirect_stdout(io.StringIO()):
            run.return_value.returncode = 0
            rd.install_schedule("o/r")
            script, agent = rd.schedule_paths()
            job = plistlib.loads(agent.read_bytes())
            self.assertTrue(script.is_file())
        self.assertTrue(job["RunAtLoad"])
        self.assertEqual(job["StartCalendarInterval"], {"Minute": 0})
        self.assertEqual(job["ProgramArguments"][2:], [str(script), "--create", "--repo", "o/r"])


if __name__ == "__main__":
    unittest.main()
