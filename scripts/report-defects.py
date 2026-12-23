#!/usr/bin/env python3
"""この Mac で使っている utter の不具合（クラッシュと error のログ）を見つけ、GitHub の Issue にする。

使い方:
  python3 scripts/report-defects.py                      # 見つけた不具合と、作る予定の Issue を表示する（作らない）
  python3 scripts/report-defects.py --create             # Issue を作る・開き直す
  python3 scripts/report-defects.py --install-schedule   # ログイン時と1時間ごとに --create を実行する（launchd）
  python3 scripts/report-defects.py --uninstall-schedule # 自動の実行をやめる

アプリの機能ではなく、開発者が自分の Mac で動かす道具。アプリは何も送らない（テレメトリを実装しない方針は変えない）。

Issue は公開されるため、載せるのは固定の文言・回数・版・OS・例外の種類・関数名だけにする。
ログの原文、クラッシュログの付加情報（asi。メッセージに値が入りうる）、パス、端末の識別子は載せない。
手順と対象は docs/品質チェック・テスト規約.md「不具合の自動検知」。
"""

import argparse
import contextlib
import fcntl
import hashlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
from collections import namedtuple
from datetime import datetime, timedelta, timezone
from pathlib import Path

REPO = "harry2480/utter"
LABELS = ["bug", "loop:human"]
MAX_NEW_ISSUES = 3
SCHEDULE_LABEL = "utter.report-defects"

APP_EXECUTABLE = "/Applications/utter.app/Contents/MacOS/utter"
# 使っているアプリの場所（/Applications か、利用者のホームの Applications）。ビルドフォルダの中の Applications は含めない。
INSTALLED_PATH = re.compile(r"^(/Users/[^/]+)?/Applications/utter\.app/Contents/")
# クラッシュログでは、ホームの中のパスの途中が「/Users/USER/*/utter.app/…」と伏せられ、入れた場所か分からない
REDACTED_PATH = re.compile(r"^/Users/USER/\*/utter\.app/Contents/")
REPORT_DIRS = [
    Path.home() / "Library/Logs/DiagnosticReports",
    Path("/Library/Logs/DiagnosticReports"),
]
# Bundle ID の接頭辞は人によって違う（UTTER_BUNDLE_ID_PREFIX）ため、末尾とプロセス名で見分ける
BUNDLE_ID = re.compile(r"\.(mac|ios)(\.[A-Za-z0-9.-]+)?$")
SYSTEM_IMAGE = re.compile(r"^/(System|usr/lib)/")
APP_IMAGES = {"utter", "UtterSTTWorker", "UtterKeyboard", "UtterShare"}
CRASH_BUG_TYPE = "309"
# iPhone はたまにしかつながないため、長くさかのぼる
IPHONE_DAYS = 30
COMMAND_TIMEOUT = 180

# 検知した不具合1種類。key が同じものを同じ不具合とみなす。builds は {クラッシュしたバイナリの UUID: 最後に起きた時刻}。
# path は最後に起きた実行ファイルのパス（公開しない）
Defect = namedtuple("Defect", "key title details count last_seen version os_version platform builds path")

# error のログを不具合の種類に分ける規則。上から順に当てはめ、最初に一致したものを使う。
# 種類が None なら想定内の失敗として除く。Issue には一致した文ではなく、ここに書いた固定の文言だけを載せる
LOG_RULES = [
    ("shortcut", r"^イベントタップを作成できません: .*許可は付いているが作成できない",
     "許可があるのにイベントタップを作れない"),
    ("shortcut", r"^OS がイベントタップを止めました.*/listenOnly, .*入力監視=true",
     "OS に止められたイベントタップが再開しない"),
    ("shortcut", r"^OS がイベントタップを止めました.*/defaultTap, .*アクセシビリティ=true",
     "OS に止められたイベントタップが再開しない"),
    ("shortcut", r"RegisterEventHotKey が失敗（OSStatus", "ショートカットの登録を OS に断られる"),
    ("shortcut", r"イベントハンドラを登録できない", "ショートカットのイベントハンドラを登録できない"),
    # 許可がない・ほかのアプリや機能と割当が重なっているなど、利用者の設定で起きるもの
    ("shortcut", r"", None),
    ("settings", r"^ログイン項目の変更に失敗", "ログイン項目を変更できない"),
    ("pet", r"^ペットの位置を保存できませんでした", "ペットの位置を保存できない"),
    ("update", r"^自動更新の設定に誤りがある", "自動更新の設定に誤りがある"),
]
KNOWN_CATEGORIES = {
    "session", "insertion", "translation", "ask", "editMode", "settings", "pet", "update",
    "shortcut", "send", "response",
}


def run_command(arguments, **options):
    return subprocess.run(
        arguments, capture_output=True, text=True, timeout=COMMAND_TIMEOUT, **options)


def parse_time(text):
    """ログ（2026-12-23 10:00:00.123456+0900）・ips（… 10:00:00.00 +0900）・GitHub（…T01:00:00Z）の時刻"""
    match = re.match(r"(\d{4}-\d\d-\d\d)[ T](\d\d:\d\d:\d\d)(?:\.\d+)?\s*(Z|[+-]\d{4})$", text or "")
    if not match:
        return None
    zone = "+0000" if match.group(3) == "Z" else match.group(3)
    return datetime.strptime(f"{match.group(1)} {match.group(2)}{zone}", "%Y-%m-%d %H:%M:%S%z")


def safe(text, limit=120):
    """公開してよい形に整える。パスらしいものは落とし、Markdown・HTML として働く文字を除く"""
    text = str(text or "")
    if re.search(r"(^|[\s(\"'])~?/[^\s/]+/", text):
        return "（省略）"
    text = re.sub(r"[`<>@#|\r\n]", " ", text)
    return re.sub(r"\s+", " ", text).strip()[:limit] or "不明"


def make_key(*parts):
    return hashlib.sha256("\n".join(parts).encode()).hexdigest()[:12]


# --- ログ


def classify_log(category, message):
    """不具合の種類の文言。想定内の失敗なら None"""
    for rule_category, pattern, title in LOG_RULES:
        if category == rule_category and re.search(pattern, message):
            return title
    name = category if category in KNOWN_CATEGORIES else "その他"
    return f"分類していないエラーのログ（{name}）"


def log_defects(lines, os_version, installed=None):
    found = {}
    for line in lines:
        try:
            entry = json.loads(line)
        except ValueError:
            continue
        if entry.get("messageType") not in ("Error", "Fault"):
            continue
        # テスト・ビルドフォルダの中のアプリの分を除く
        path = entry.get("processImagePath") or ""
        if not INSTALLED_PATH.match(path):
            continue
        seen = parse_time(entry.get("timestamp"))
        title = classify_log(entry.get("category") or "", entry.get("eventMessage") or "")
        if title is None or seen is None:
            continue
        found.setdefault(title, []).append((seen, path))

    def version_at(seen, path):
        # 今の版を入れる前に起きたものに、今の版を書かない
        version, installed_at = (installed or {}).get(path, ("不明", None))
        return version if installed_at and seen >= installed_at else "不明"

    return [
        Defect(make_key("log", title), f"macOS: {title}", ["検知元: error のログ"], len(times),
               max(times)[0], version_at(*max(times)), os_version, "mac", {}, max(times)[1])
        for title, times in found.items()
    ]


def read_log(days):
    predicate = (
        '(subsystem == "utter.mac" OR subsystem == "utter.ai") AND messageType >= error '
        f'AND processImagePath ENDSWITH "{APP_EXECUTABLE}"'
    )
    result = run_command(
        ["/usr/bin/log", "show", "--last", f"{days}d", "--style", "ndjson", "--predicate", predicate],
        check=True)
    return result.stdout.splitlines()


# --- クラッシュログ


def parse_crash(text):
    """クラッシュログ（.ips）1件。utter のクラッシュでなければ None"""
    head, _, body = text.partition("\n")
    try:
        header, report = json.loads(head), json.loads(body)
    except ValueError:
        return None
    if str(header.get("bug_type")) != CRASH_BUG_TYPE:
        return None
    bundle = BUNDLE_ID.search(header.get("bundleID") or "")
    seen = parse_time(header.get("timestamp"))
    if not bundle or seen is None or header.get("app_name") not in APP_IMAGES:
        return None
    images = report.get("usedImages") or []
    # シミュレータと、ビルドフォルダの中のアプリの分は除く
    if header.get("is_simulated") or "CoreSimulator" in (report.get("procPath") or ""):
        return None
    if bundle.group(1) == "mac":
        path = report.get("procPath") or ""
        # 場所が伏せられているときは、開発用（Debug）のビルドだけが持つ .debug.dylib で見分ける
        is_debug = any((image.get("name") or "").endswith(".debug.dylib") for image in images)
        if not INSTALLED_PATH.match(path) and (is_debug or not REDACTED_PATH.match(path)):
            return None
    # テストの実行・デバッガから起動した分は除く
    if any("XCTest" in (image.get("name") or "") for image in images):
        return None
    if report.get("parentProc") in ("debugserver", "lldb"):
        return None

    exception = report.get("exception") or {}
    kind = safe(" ".join(filter(None, [exception.get("type"), exception.get("signal")])))
    threads = report.get("threads") or []
    index = report.get("faultingThread")
    frames = threads[index].get("frames") or [] if isinstance(index, int) and index < len(threads) else []

    def image_of(frame):
        position = frame.get("imageIndex")
        in_range = isinstance(position, int) and 0 <= position < len(images)
        return images[position] if in_range else {}

    def place(frame):
        image = image_of(frame)
        name = image.get("name") or "不明"
        # 読み込まれた他社のライブラリ（入力ソースなど）の名前は載せない
        is_public = name.split(".")[0] in APP_IMAGES or SYSTEM_IMAGE.match(image.get("path") or "")
        if not is_public:
            return "ほかのライブラリ"
        return f"{safe(name, 60)}: {safe(frame.get('symbol') or '関数名なし')}"

    # 捕まえていない例外は、投げた場所を先に見る（落ちたスレッドには abort しか残らないことがある）
    stacks = [report.get("lastExceptionBacktrace") or [], frames]
    own = [[place(f) for f in stack if (image_of(f).get("name") or "").split(".")[0] in APP_IMAGES]
           for stack in stacks]
    # utter のコードが積まれていなければ、落ちた場所のシステムの関数で見分ける
    places = (own[0] or own[1] or [place(f) for f in (stacks[0] or frames)])[:3]
    platform = bundle.group(1)
    # Debug のビルド（iPhone に入れる版）はコードが .debug.dylib にあり、本体の UUID は作り直しても変わらない
    debug_name = f"{header.get('app_name')}.debug.dylib"
    code = next((image for image in images if image.get("name") == debug_name), {})
    uuid = str(code.get("uuid") or header.get("slice_uuid") or "")
    builds = {uuid: seen} if re.match(r"[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$", uuid) else {}
    process = safe(header.get("app_name"), 40)
    name = "macOS" if platform == "mac" else "iOS"
    return Defect(
        make_key("crash", platform, process, kind, places[0] if places else ""),
        f"{name}: {process} がクラッシュする（{kind}）",
        ["検知元: クラッシュログ", f"例外: {kind}"] + [f"場所: `{item}`" for item in places],
        1, seen,
        safe(f"{header.get('app_version')} ({header.get('build_version')})", 40),
        safe(header.get("os_version"), 60), platform,
        builds, report.get("procPath") or "")


def merge(defects):
    """同じ不具合をまとめる。版と OS は最後に起きたものにする"""
    merged = {}
    for defect in defects:
        other = merged.get(defect.key)
        if other:
            latest = max(defect, other, key=lambda item: item.last_seen)
            builds = dict(other.builds)
            for build, seen in defect.builds.items():
                builds[build] = max(seen, builds.get(build, seen))
            defect = latest._replace(count=defect.count + other.count, builds=builds)
        merged[defect.key] = defect
    return sorted(merged.values(), key=lambda item: item.last_seen, reverse=True)


def crash_defects(directories, since):
    found = []
    for directory in directories:
        if not directory.is_dir():
            continue
        for path in directory.rglob("*.ips"):
            try:
                defect = parse_crash(path.read_text(errors="replace"))
            except OSError:
                continue
            if defect and defect.last_seen >= since:
                found.append(defect)
    return found


def report_paths(value):
    """devicectl の JSON の中から、utter のクラッシュログの相対パスを集める（同じ名前なら長いほう）"""
    found = {}

    def walk(item):
        if isinstance(item, dict):
            item = list(item.values())
        if isinstance(item, list):
            for child in item:
                walk(child)
        elif isinstance(item, str):
            name = item.rsplit("/", 1)[-1]
            if re.match(r"(utter|UtterKeyboard|UtterShare)-[\d.-]+\.ips$", name):
                found[name] = max(found.get(name, ""), item, key=len)

    walk(value)
    return sorted(found.values())


def copy_iphone_reports(destination):
    """つながっている iPhone のクラッシュログを写し、(結果の文, 調べ残しがないか) を返す"""
    output = Path(destination) / "devicectl.json"

    def devicectl(*arguments):
        result = run_command(["xcrun", "devicectl", *arguments, "--json-output", str(output)])
        return json.loads(output.read_text()) if result.returncode == 0 else None

    listing = devicectl("list", "devices")
    if listing is None:
        return "端末の一覧を取れないため調べていません", False
    reached, copied, failed = 0, 0, 0
    for device in listing["result"]["devices"]:
        properties = device.get("hardwareProperties") or {}
        if properties.get("reality") != "physical" or properties.get("platform") != "iOS":
            continue
        target = ["--device", device["identifier"], "--domain-type", "systemCrashLogs"]
        files = devicectl("device", "info", "files", *target)
        if files is None:
            continue
        reached += 1
        for path in report_paths(files):
            name = path.rsplit("/", 1)[-1]
            copy = run_command(
                ["xcrun", "devicectl", "device", "copy", "from", *target,
                 "--source", path, "--destination", str(Path(destination) / f"{reached}-{name}")])
            copied += copy.returncode == 0
            failed += copy.returncode != 0
    if not reached:
        return "クラッシュログを読める端末がないため調べていません", True
    note = f"（ほかに{failed}件を写せませんでした）" if failed else ""
    return f"クラッシュログ {copied}件{note}", failed == 0


# --- Issue


def marker(key):
    return f"<!-- utter-defect:{key} -->"


def issue_body(defect):
    seen = defect.last_seen.astimezone(timezone(timedelta(hours=9))).strftime("%Y-%m-%d")
    lines = [
        "`scripts/report-defects.py` が自動で作りました。ログの原文と利用者の情報は含みません。", "",
        *[f"- {detail}" for detail in defect.details],
        f"- 回数: {defect.count}（調べた期間の中）",
        f"- 最後に起きた日: {seen}",
        f"- 版: {defect.version}",
        f"- OS: {defect.os_version}",
    ]
    lines += [f"- ビルド: {build}" for build in sorted(defect.builds)]
    lines += ["", "詳しいログは、起きた Mac で `scripts/show-logs.sh` かクラッシュログを見てください。",
              "", marker(defect.key)]
    return "\n".join(lines)


def add_builds(body, builds):
    """Issue の本文に、まだ載っていないビルドの UUID を足す（どのビルドで起きたかを次の判定で使う）"""
    lines = "".join(f"- ビルド: {build}\n" for build in sorted(builds) if build not in body)
    return body.replace("<!-- utter-defect:", lines + "\n<!-- utter-defect:", 1) if lines else body


def installed_time(path, apps):
    """そのパスのアプリを入れた時刻。分からなければ None"""
    if REDACTED_PATH.match(path):
        path = str(Path.home()) + APP_EXECUTABLE
    for executable, (_, installed_at) in apps.items():
        # Worker はアプリの Contents の下にある
        if path.startswith(executable.split("/MacOS/")[0] + "/"):
            return installed_at
    return None


def decide(defect, issues, apps):
    """この不具合をどうするか。("create" | "reopen" | "same-build" | "skip", Issue)。
    same-build は、閉じた後も同じ版で起きていて、開き直さないもの"""
    same = [issue for issue in issues if marker(defect.key) in (issue.get("body") or "")]
    if not same:
        return "create", None
    for issue in same:
        if issue["state"] == "OPEN":
            return "skip", issue
    # 「重複」で閉じたものより、元の Issue を優先する
    issue = max(same, key=lambda item: (item.get("stateReason") != "DUPLICATE", item["number"]))
    closed = parse_time(issue.get("closedAt"))
    is_declined = issue.get("stateReason") in ("NOT_PLANNED", "DUPLICATE")
    if is_declined or closed is None or defect.last_seen <= closed:
        return "skip", issue
    if defect.platform == "mac":
        # 直した版を入れる前の再発では開き直さない
        installed_at = installed_time(defect.path, apps)
        is_new_build = installed_at is not None and closed < installed_at <= defect.last_seen
    else:
        is_new_build = any(
            seen > closed and build not in issue["body"] for build, seen in defect.builds.items())
    return ("reopen" if is_new_build else "same-build"), issue


def gh(*arguments, body=None):
    result = run_command(["gh", *arguments], input=body)
    if result.returncode != 0:
        raise RuntimeError(f"gh {arguments[0]} {arguments[1]} に失敗しました: {result.stderr.strip()}")
    return result.stdout


@contextlib.contextmanager
def exclusive_lock(path=None):
    path = path or Path(tempfile.gettempdir()) / "utter-report-defects.lock"
    with open(path, "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError("ほかの実行が Issue を作っています") from None
        yield


def fetch_issues(repo):
    # 目印はだれでも本文に書けるため、自分が作った Issue だけを見る
    return json.loads(gh(
        "issue", "list", "-R", repo, "--author", "@me", "--state", "all", "--limit", "1000",
        "--json", "number,state,stateReason,createdAt,closedAt,body"))


def report(defects, issues, apps, repo, create, run=gh):
    """不具合ごとに Issue を作る・開き直す。すべて終えられたら True"""
    # 自動の実行は1時間ごとのため、直近1日に作った分も上限に数える
    day_ago = datetime.now(timezone.utc) - timedelta(days=1)
    changed = sum(
        "<!-- utter-defect:" in issue["body"] and parse_time(issue["createdAt"]) > day_ago
        for issue in issues)
    is_complete = True
    for defect in defects:
        action, issue = decide(defect, issues, apps)
        if action in ("create", "reopen"):
            # 表示だけのときは、登録の前に全部を確かめられるように省かない
            if create and changed >= MAX_NEW_ISSUES:
                print(f"上限（1日{MAX_NEW_ISSUES}件）のため後の実行に回します: {defect.title}")
                continue
            changed += 1
        try:
            apply(defect, action, issue, repo, create, run)
        except (OSError, RuntimeError, subprocess.SubprocessError) as error:
            # 1件の失敗で残りを止めない
            is_complete = False
            print(f"{defect.title}: {error}", file=sys.stderr)
    return is_complete


def apply(defect, action, issue, repo, create, run):
    text = issue_body(defect)
    if action == "create":
        if not create:
            print(f"--- 作る予定: {defect.title}\n{text}\n")
            return
        labels = [part for label in LABELS for part in ("--label", label)]
        url = run("issue", "create", "-R", repo, "--title", defect.title, *labels,
                  "--body-file", "-", body=text)
        print(f"作りました: {url.strip()}")
        return

    number = str(issue["number"])
    if action == "reopen" and not create:
        print(f"--- 開き直す予定（#{number}）: {defect.title}\n{text}\n")
        return
    if action == "reopen":
        # 途中で失敗しても説明が残るよう、コメントを先に付ける
        run("issue", "comment", number, "-R", repo, "--body-file", "-",
            body="新しい版でまた起きたため、開き直します。\n\n" + text)
        run("issue", "reopen", number, "-R", repo)
        print(f"開き直しました: #{number} {defect.title}")
    else:
        note = "（閉じた後も同じ版で起きています）" if action == "same-build" else ""
        print(f"そのまま: #{number} {defect.title}{note}")
    # iPhone はどのビルドが新しいかを日時で決められないため、起きたビルドを本文に残しておく
    body = add_builds(issue["body"], defect.builds)
    if create and defect.platform == "ios" and body != issue["body"]:
        run("issue", "edit", number, "-R", repo, "--body-file", "-", body=body)


# --- 自動の実行


def schedule_paths():
    support = Path.home() / "Library/Application Support/utter-report-defects"
    return support / "report-defects.py", Path.home() / f"Library/LaunchAgents/{SCHEDULE_LABEL}.plist"


def install_schedule(repo):
    gh_path = shutil.which("gh")
    if not gh_path:
        raise RuntimeError("gh が見つかりません（brew install gh）。")
    script, agent = schedule_paths()
    # launchd からはデスクトップ・書類フォルダの中を読めないため、外に写したものを動かす
    script.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(__file__, script)
    log = str(Path.home() / "Library/Logs/utter-report-defects.log")
    agent.parent.mkdir(parents=True, exist_ok=True)
    agent.write_bytes(plistlib.dumps({
        "Label": SCHEDULE_LABEL,
        "ProgramArguments": ["/usr/bin/python3", "-u", str(script), "--create", "--repo", repo],
        # 毎時0分。スリープで逃した分は、起きたときに1回動く。電源を切っていた分はログイン時に調べる
        "StartCalendarInterval": {"Minute": 0},
        "RunAtLoad": True,
        "EnvironmentVariables": {"PATH": f"{Path(gh_path).parent}:/usr/bin:/bin"},
        "StandardOutPath": log,
        "StandardErrorPath": log,
    }))
    domain = f"gui/{os.getuid()}"
    subprocess.run(["launchctl", "bootout", f"{domain}/{SCHEDULE_LABEL}"], capture_output=True)
    for _ in range(5):
        # 前の登録の解除が終わるまで、登録に失敗することがある
        result = subprocess.run(["launchctl", "bootstrap", domain, str(agent)], capture_output=True)
        if result.returncode == 0:
            break
        time.sleep(1)
    else:
        raise RuntimeError("自動の実行を登録できませんでした。もう一度実行してください。")
    print(f"今すぐ1回と、ログイン時・1時間ごとに実行します。結果: {log}")


def uninstall_schedule():
    script, agent = schedule_paths()
    subprocess.run(
        ["launchctl", "bootout", f"gui/{os.getuid()}/{SCHEDULE_LABEL}"], capture_output=True)
    for path in (agent, script):
        if path.exists():
            path.unlink()
    print("自動の実行をやめました。")


def installed_apps():
    """使っているアプリの {実行ファイルのパス: (版, 入れた時刻)}"""
    apps = {}
    for home in ("", str(Path.home())):
        executable = Path(home + APP_EXECUTABLE)
        plist = executable.parent.parent / "Info.plist"
        if plist.is_file() and executable.is_file():
            info = plistlib.loads(plist.read_bytes())
            version = f"{info.get('CFBundleShortVersionString')} ({info.get('CFBundleVersion')})"
            # 中のファイルの日時はビルドの日時のことがあるため、入れたときに変わる ctime を使う
            installed = datetime.fromtimestamp(executable.stat().st_ctime, timezone.utc)
            apps[str(executable)] = (safe(version, 40), installed)
    return apps


def main():
    parser = argparse.ArgumentParser(description="utter の不具合を見つけて GitHub の Issue にする")
    parser.add_argument("--create", action="store_true", help="Issue を作る（付けなければ表示だけ）")
    parser.add_argument("--days", type=int, default=3, help="さかのぼる日数（既定は3）")
    parser.add_argument("--repo", default=REPO, help=f"Issue を作るリポジトリ（既定は {REPO}）")
    parser.add_argument("--install-schedule", action="store_true", help="自動の実行を登録する")
    parser.add_argument("--uninstall-schedule", action="store_true", help="自動の実行をやめる")
    options = parser.parse_args()
    if options.install_schedule:
        install_schedule(options.repo)
        return 0
    if options.uninstall_schedule:
        uninstall_schedule()
        return 0

    now = datetime.now(timezone.utc)
    print(f"{datetime.now().strftime('%Y-%m-%d %H:%M')} 直近{options.days}日を調べます")
    apps = installed_apps()
    os_version = "macOS " + run_command(["sw_vers", "-productVersion"]).stdout.strip()
    since = now - timedelta(days=options.days)
    defects = crash_defects(REPORT_DIRS, since)
    # 1か所を調べられなくても、残りは続ける（最後に終了コードで知らせる）
    is_complete = True
    try:
        defects += log_defects(read_log(options.days), os_version, apps)
    except (OSError, subprocess.SubprocessError) as error:
        is_complete = False
        print(f"ログを調べられませんでした: {type(error).__name__}", file=sys.stderr)
    with tempfile.TemporaryDirectory() as directory:
        try:
            message, is_iphone_complete = copy_iphone_reports(directory)
            print(f"iPhone: {message}")
            is_complete = is_complete and is_iphone_complete
        except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError) as error:
            is_complete = False
            print(f"iPhone を調べられませんでした: {type(error).__name__}", file=sys.stderr)
        defects += crash_defects([Path(directory)], now - timedelta(days=max(IPHONE_DAYS, options.days)))
    defects = merge(defects)
    if defects:
        try:
            # 手動と自動の実行が重なって同じ Issue を2つ作らないよう、調べてから作り終えるまで1つだけにする
            with exclusive_lock():
                issues = fetch_issues(options.repo)
                is_reported = report(defects, issues, apps, options.repo, options.create)
        except (OSError, RuntimeError, subprocess.SubprocessError) as error:
            # 既存の Issue が分からないまま作ると重複するため、見つけた内容だけを出す
            print(f"Issue を作りません: {error}", file=sys.stderr)
            for defect in defects:
                print(f"--- {defect.title}\n{issue_body(defect)}\n")
            return 1
        is_complete = is_complete and is_reported
    else:
        print("不具合は見つかりませんでした。")
    return 0 if is_complete else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
