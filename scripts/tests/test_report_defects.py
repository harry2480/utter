"""scripts/report-defects.py のテスト（ネットワーク・ログ・端末に触れない）"""

import importlib.util
import json
import unittest
from datetime import timedelta
from pathlib import Path

PATH = Path(__file__).resolve().parent.parent / "report-defects.py"
spec = importlib.util.spec_from_file_location("report_defects", PATH)
rd = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rd)

APP = "/Users/someone" + rd.APP_EXECUTABLE
NOW = rd.parse_time("2026-12-23 10:00:00.123456+0900")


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

    def test_merges_by_place(self):
        merged = rd.merge([rd.parse_crash(crash()), rd.parse_crash(crash(uuid="bbbbbbbb-0000-0000-0000-000000000000")),
                           rd.parse_crash(crash(symbol="Other.run()"))])
        self.assertEqual(sorted(d.count for d in merged), [1, 2])

    def test_symbol_cannot_inject_markup(self):
        self.assertEqual(rd.safe("a`<!-- @x -->"), "a !-- x --")
        self.assertEqual(rd.safe("open /Users/someone/a"), "（省略）")


if __name__ == "__main__":
    unittest.main()
