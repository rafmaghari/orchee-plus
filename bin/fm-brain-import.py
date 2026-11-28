#!/usr/bin/env python3
"""Preview or copy durable files from a trusted, offline home snapshot."""

import argparse
import filecmp
import os
from pathlib import Path
import shutil
import stat
import tempfile

DATA_FILES = (
    "captain.md", "captain-shared.md", "projects.md", "backlog.md",
    "done-archive.md", "learnings.md", "decisions.md",
)
DATA_TREES = ("learnings", "reports", "evidence")
CONFIG_FILES = ("backend", "crew-harness", "startup-memory-budget", "calm", "backlog-backend")


def inspect(path, expected):
    """Check a path without following links; return whether it exists."""
    try:
        st = path.lstat()
    except FileNotFoundError:
        return False
    if not expected(st.st_mode) or (stat.S_ISREG(st.st_mode) and st.st_nlink != 1):
        raise ValueError(f"expected an ordinary, unlinked path: {path}")
    return True


def root(path):
    if not inspect(path, stat.S_ISDIR):
        raise ValueError(f"home must be an existing directory: {path}")
    return path.resolve(strict=True)


def require_offline(home):
    if inspect(home / "state", stat.S_ISDIR):
        for marker in ("state/.lock", "state/.lock.acquire"):
            if os.path.lexists(home / marker):
                raise ValueError(f"destination is not offline: {marker} exists")


def entries(directory):
    with os.scandir(directory) as children:
        for entry in children:
            if not entry.name.startswith(".") and entry.name not in {"state", "keys", "__pycache__"}:
                yield entry


def tree_files(path):
    if inspect(path, stat.S_ISDIR):
        for entry in entries(path):
            child = Path(entry.path)
            if entry.is_dir(follow_symlinks=False):
                yield from tree_files(child)
            elif inspect(child, stat.S_ISREG):
                yield child


def selected_files(home):
    data = home / "data"
    if inspect(data, stat.S_ISDIR):
        for name in DATA_FILES:
            path = data / name
            if inspect(path, stat.S_ISREG):
                yield path
        for name in DATA_TREES:
            yield from tree_files(data / name)
        for entry in entries(data):
            if entry.name not in DATA_TREES and entry.is_dir(follow_symlinks=False):
                task = Path(entry.path)
                report = task / "report.md"
                if inspect(report, stat.S_ISREG):
                    yield report
                yield from tree_files(task / "evidence")
    config = home / "config"
    if inspect(config, stat.S_ISDIR):
        for name in CONFIG_FILES:
            path = config / name
            if inspect(path, stat.S_ISREG):
                yield path


def pending(source, target):
    for path in selected_files(source):
        relative = path.relative_to(source)
        for parent in reversed(relative.parents):
            inspect(target / parent, stat.S_ISDIR)
        dest = target / relative
        if inspect(dest, stat.S_ISREG):
            if not filecmp.cmp(path, dest, shallow=False):
                raise ValueError(f"destination conflict: {relative}")
        else:
            yield path, dest, relative


def copy_new_file(source, dest):
    dest.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    # Publish a complete private file without overwriting an existing path.
    with tempfile.NamedTemporaryFile(dir=dest.parent, prefix=".brain-import-") as staged:
        with source.open("rb") as original:
            shutil.copyfileobj(original, staged)
        staged.flush()
        os.link(staged.name, dest)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("old_home", type=Path)
    parser.add_argument("new_home", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true", help="preview only (default)")
    mode.add_argument("--apply", action="store_true", help="copy new files; never overwrite")
    args = parser.parse_args()
    try:
        source, target = root(args.old_home), root(args.new_home)
        if source == target or source in target.parents or target in source.parents:
            raise ValueError("source and destination homes must be disjoint")
        require_offline(target)
        count = 0
        for _, _, relative in pending(source, target):
            print(f"would copy {relative}")
            count += 1
        print(f"{count} files to copy")
        if args.apply:
            require_offline(target)
            os.umask(0o077)
            for path, dest, relative in pending(source, target):
                copy_new_file(path, dest)
                print(f"copied {relative}")
    except (OSError, ValueError) as error:
        parser.exit(1, f"fm-brain-import: {error}\n")


if __name__ == "__main__":
    main()
