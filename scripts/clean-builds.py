#!/usr/bin/env python3
"""使っていないビルド結果（build/ と Swift Package の .build/）と、実体のないアプリの登録を片付ける。

使い方:
  python3 scripts/clean-builds.py            # 消す対象を表示する（消さない）
  python3 scripts/clean-builds.py --delete   # 完全に削除する（ゴミ箱に入らない）
  python3 scripts/clean-builds.py --daily    # --delete と同じ。その日に実行済みなら何もしない（自動の実行用）

消すのは、3日以上ビルドしていない場所（元のフォルダと各 worktree）のビルド結果だけ。コード・コミット・worktree 自体は消さない。
iOS の署名の失効日を読むファイル（KEPT_FILES）は、消さずに残す。
確かめられないとき（git・lsof の失敗、読めないファイル）は、消さずに残す。
"""

import argparse
import fcntl
import os
import shutil
import subprocess
import sys
import time
from datetime import date
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
# 消さずに残すファイル。scripts/resign-all.sh が、iOS の署名の失効日をここから読む
# （build/device は、置き場所を build/device.noindex に変える前のもの）
KEPT_FILES = tuple(f"{directory}/Build/Products/Debug-iphoneos/utter.app/embedded.mobileprovision"
                   for directory in ("build/device.noindex", "build/device"))
BUILD_PATTERNS = ("build", ".build", "Packages/*/.build", "Apps/*/*/.build", "Verification/*/.build")
APP_NAME = "utter.app"
LSREGISTER = ("/System/Library/Frameworks/CoreServices.framework/Frameworks/"
              "LaunchServices.framework/Support/lsregister")


def run(*arguments):
    """標準出力を返す。失敗したら例外にする"""
    return subprocess.run(
        arguments, check=True, capture_output=True, text=True, errors="replace").stdout


def parse_worktrees(text):
    """git worktree list --porcelain -z の出力を、worktree ごとの辞書にする"""
    worktrees = []
    for field in text.split("\0"):
        key, _, value = field.partition(" ")
        if key == "worktree":
            worktrees.append({"path": Path(value)})
        elif key:
            worktrees[-1][key] = value
    return worktrees


def is_missing(path):
    """本当に無いときだけ True。読む許可がないときは、あるものとして扱う"""
    try:
        os.lstat(path)
    except (FileNotFoundError, NotADirectoryError):
        return True
    except OSError:
        return False
    return False


def is_missing_app(path):
    """アプリが無いか、フォルダだけが残って中身（Info.plist）が無いとき True。一時フォルダの自動の掃除で、フォルダだけが残る"""
    return is_missing(path) or all(
        is_missing(os.path.join(path, name)) for name in ("Contents/Info.plist", "Info.plist"))


def open_paths():
    """開かれているファイルの実際のパス。他の利用者の分を読めないと lsof は失敗を返すため、出力の有無で確かめる"""
    result = subprocess.run(["/usr/sbin/lsof", "-n", "-P", "-Fn"], capture_output=True, text=True, errors="replace")
    paths = [line[1:] for line in result.stdout.splitlines() if line.startswith("n/")]
    if not paths:
        raise RuntimeError("使用中のファイルを調べられませんでした（lsof）。")
    return paths


def kept_files(root):
    """残すファイルのうち、実際にあるもの（リンクは残さない）"""
    return {str(root / name) for name in KEPT_FILES if (root / name).is_file() and not (root / name).is_symlink()}


def newest_and_size(directory, kept=()):
    """消すものの中で最も新しい更新時刻と、その容量。読めないものがあれば例外にする。

    残すファイルは数えない。前の片付けで残ったフォルダは更新時刻が新しくなるため、時刻はファイルだけで見る"""
    def fail(error):
        raise error

    newest = size = 0
    for parent, directories, files in os.walk(directory, onerror=fail):
        for name in directories + files:
            path = os.path.join(parent, name)
            if path in kept:
                continue
            status = os.lstat(path)
            size += status.st_blocks * 512
            if name in files:
                newest = max(newest, status.st_mtime)
    return newest, size


def remove_tree(directory, kept):
    """フォルダを消す。残すファイルが中にあれば、そのファイルと、そこまでのフォルダだけを残す"""
    inside = [path for path in kept if path.startswith(f"{directory}/")]
    if not inside:
        shutil.rmtree(directory)
        return
    for parent, directories, files in os.walk(directory, topdown=False):
        for name in files:
            if os.path.join(parent, name) not in inside:
                os.unlink(os.path.join(parent, name))
        for name in directories:
            path = os.path.join(parent, name)
            if os.path.islink(path):
                os.unlink(path)
            elif not any(kept_path.startswith(f"{path}/") for kept_path in inside):
                os.rmdir(path)


def build_directories(root):
    """worktree の中のビルド結果のフォルダ（build/ と、Swift Package の .build/）"""
    return sorted(path for pattern in BUILD_PATTERNS for path in root.glob(pattern))


def reason_to_keep(worktree, directories, kept, opened, limit):
    """(残す理由, 容量)。消してよければ理由は None。消すものがなければ理由は空文字"""
    root = worktree["path"]
    if "locked" in worktree:
        return "worktree がロックされている", 0
    # 途中のフォルダがリンクのときも、worktree の外を消さないように残す
    if any(path.resolve() != root.resolve() / path.relative_to(root) or not path.is_dir() for path in directories):
        return "フォルダではない", 0
    newest = size = 0
    try:
        if run("git", "-C", str(root), "ls-files", "--", *(str(path.relative_to(root)) for path in directories)):
            return "git で管理しているファイルがある", 0
        for path in directories:
            path_newest, path_size = newest_and_size(path, kept)
            newest, size = max(newest, path_newest), size + path_size
    except (OSError, subprocess.CalledProcessError) as error:
        return f"確かめられない（{type(error).__name__}）", 0
    if not newest:
        return "", 0
    if newest > limit:
        return "最近使った", size
    prefixes = tuple(f"{path.resolve()}/" for path in directories)
    if any(path.startswith(prefixes) for path in opened):
        return "使用中", size
    return None, size


def clean_builds(worktrees, opened, limit, delete):
    """消した（消す）容量の合計と、失敗の数を返す。1つでも最近使っていれば、その場所の分は全部残す"""
    total = failures = 0
    for worktree in worktrees:
        root = worktree["path"]
        directories = build_directories(root)
        if not directories:
            continue
        kept = kept_files(root)
        reason, size = reason_to_keep(worktree, directories, kept, opened, limit)
        if reason is not None:
            if reason:
                print(f"残す: {root}（{reason}）")
            continue
        if delete:
            try:
                for path in directories:
                    remove_tree(str(path), kept)
            except OSError as error:
                print(f"失敗: {root}（{type(error).__name__}）", file=sys.stderr)
                failures += 1
                continue
        print(f"{'消した' if delete else '消す対象'}: {root} のビルド結果 {len(directories)} か所（{size / 1e9:.1f} GB）")
        total += size
    return total, failures


def stale_registrations(dump):
    """登録のうち、実体のない utter.app のパス。外付けディスクは、外しているだけのことがあるため除く"""
    paths = set()
    for line in dump.splitlines():
        if line.startswith("path:"):
            path = line[len("path:"):].strip().rpartition(" (0x")[0]
            if path.endswith("/" + APP_NAME) and not path.startswith("/Volumes/"):
                paths.add(path)
    return sorted(path for path in paths if is_missing_app(path))


def clean_registrations(delete):
    """実体のない登録の数と、外せなかった数を返す"""
    stale = stale_registrations(run(LSREGISTER, "-dump"))
    failures = 0
    if delete:
        for path in stale:
            failures += subprocess.run([LSREGISTER, "-u", path], capture_output=True).returncode != 0
    return len(stale), failures


def state_directory():
    return Path.home() / "Library/Application Support/utter-clean-builds"


def run_once_a_day(clean, today=None):
    """その日にまだ済んでいなければ clean を実行する。同時に始まったときは、先の1つだけが動く"""
    today = today or date.today().isoformat()
    state_directory().mkdir(parents=True, exist_ok=True)
    with open(state_directory() / "last-run", "a+", encoding="utf-8") as stamp:
        try:
            fcntl.flock(stamp, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return 0
        stamp.seek(0)
        if stamp.read().strip() == today:
            return 0
        print(f"== {time.strftime('%Y-%m-%d %H:%M')}")
        status = clean()
        if status == 0:
            # 失敗した日は記録せず、次のきっかけでやり直す
            stamp.seek(0)
            stamp.truncate()
            stamp.write(today)
        return status


def clean(days, delete):
    worktrees = parse_worktrees(run("git", "-C", str(REPO_ROOT), "worktree", "list", "--porcelain", "-z"))
    total, failed_builds = clean_builds(worktrees, open_paths(), time.time() - days * 86400, delete)
    count, failed_registrations = clean_registrations(delete)
    verb = "片付けた" if delete else "片付ける対象（まだ消していない。消すには --delete）"
    print(f"{verb}: ビルド結果 {total / 1e9:.1f} GB、実体のない登録 {count - failed_registrations} 件")
    if failed_registrations:
        print(f"外せなかった登録: {failed_registrations} 件", file=sys.stderr)
    return 1 if failed_builds or failed_registrations else 0


def positive_int(text):
    value = int(text)
    if value < 1:
        raise argparse.ArgumentTypeError("1以上を指定してください")
    return value


def main():
    parser = argparse.ArgumentParser(description="使っていないビルド結果と、実体のないアプリの登録を片付ける")
    parser.add_argument("--days", type=positive_int, default=3, help="この日数ビルドしていなければ消す（既定は3）")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--delete", action="store_true", help="完全に削除する（付けなければ表示だけ）")
    mode.add_argument("--daily", action="store_true", help="1日に1回だけ --delete を実行する")
    arguments = parser.parse_args()
    try:
        if arguments.daily:
            return run_once_a_day(lambda: clean(arguments.days, delete=True))
        return clean(arguments.days, arguments.delete)
    except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
        print(f"片付けられませんでした: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
