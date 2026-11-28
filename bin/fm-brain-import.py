#!/usr/bin/env python3
"""Preview or copy durable files from a trusted, offline home snapshot."""

import argparse
import csv
import filecmp
import io
import json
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
# Deliberate allowlist: destination brief policies (brief-include.md and all
# brief-addendum* files) are local authority, never imported or quarantined.
CONFIG_FILES = ("backend", "crew-harness", "startup-memory-budget", "calm", "backlog-backend")
TEXT_SUFFIXES = {".md", ".meta", ".status", ".toml", ".json", ".txt", ".log"}
TEXT_LIMIT = 1024 * 1024
ARTIFACT_HEADING = "## Artifacts (kept in old home)"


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


def destination(target, relative):
    for parent in reversed(relative.parents):
        inspect(target / parent, stat.S_ISDIR)
    return target / relative


def durable_text(path, relative, size):
    if size > TEXT_LIMIT or (relative.parts[0] != "config" and path.suffix.lower() not in TEXT_SUFFIXES):
        return False
    with path.open("rb") as stream:
        content = stream.read(TEXT_LIMIT + 1)
    if len(content) > TEXT_LIMIT or b"\0" in content:
        return False
    try:
        content.decode("utf-8")
    except UnicodeDecodeError:
        return False
    return True


def pending(source, target, with_artifacts, skipped=None):
    for path in selected_files(source):
        relative = path.relative_to(source)
        if not with_artifacts:
            info = path.stat()
            if not durable_text(path, relative, info.st_size):
                if skipped is not None:
                    skipped.append((relative, path, info.st_size, info.st_mtime_ns))
                continue
        dest = destination(target, relative)
        if inspect(dest, stat.S_ISREG):
            if not filecmp.cmp(path, dest, shallow=False):
                raise ValueError(f"destination conflict: {relative}")
        else:
            yield path, dest, relative


def publish(dest, write, replace=False):
    dest.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    # Publish a complete private file. Replacement is only used to append to a
    # verified task note in the offline destination.
    staged = tempfile.NamedTemporaryFile(dir=dest.parent, prefix=".brain-import-", delete=False)
    try:
        with staged:
            write(staged)
        if replace:
            os.replace(staged.name, dest)
        else:
            os.link(staged.name, dest)
    finally:
        Path(staged.name).unlink(missing_ok=True)


def copy_new_file(source, dest):
    with source.open("rb") as original:
        publish(dest, lambda staged: shutil.copyfileobj(original, staged))


def artifact_indexes(skipped, target):
    if not skipped:
        return
    listing = io.StringIO(newline="")
    rows = csv.writer(listing, delimiter="\t", lineterminator="\r\n")
    rows.writerow(("relative_path", "absolute_source_path", "bytes", "mtime_ns"))
    home_lines = [ARTIFACT_HEADING, ""]
    task_lines = {}
    for relative, source, size, mtime in sorted(skipped):
        rows.writerow((relative, source, size, mtime))
        # Indented code keeps path punctuation literal in Markdown. JSON string
        # quoting makes paths containing line breaks safe to render and recover.
        line = "    " + json.dumps(str(source), ensure_ascii=False)
        home_lines.append(line)
        if len(relative.parts) >= 3 and relative.parts[1] not in DATA_TREES:
            task_lines.setdefault(relative.parts[1], [ARTIFACT_HEADING, ""]).append(line)

    def payload(lines):
        return ("\n".join(lines) + "\n").encode("utf-8", "backslashreplace")

    notes = [(Path("data/ARTIFACTS.md"), payload(home_lines), False),
             (Path("data/artifacts-index.tsv"), listing.getvalue().encode("utf-8", "surrogateescape"), False)]
    notes.extend((Path("data") / task / "ARTIFACTS.md", payload(lines), True)
                 for task, lines in task_lines.items())
    for relative, body, append in notes:
        dest = destination(target, relative)
        exists = inspect(dest, stat.S_ISREG)
        if exists:
            current = dest.read_bytes()
            if current == body or (append and current.endswith(b"\n\n" + body)):
                continue
            if not append or ARTIFACT_HEADING.encode() in current.splitlines():
                raise ValueError(f"destination conflict: {relative}")
            body = current + (b"\n" if current.endswith(b"\n") else b"\n\n") + body
        yield dest, body, exists


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("old_home", type=Path)
    parser.add_argument("new_home", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true", help="preview only (default)")
    mode.add_argument("--apply", action="store_true", help="copy new files; never overwrite")
    artifacts = parser.add_mutually_exclusive_group()
    artifacts.add_argument("--text-only", action="store_true", help="import UTF-8 durable text up to 1 MiB and index skipped files (default)")
    artifacts.add_argument("--with-artifacts", action="store_true", help="copy all selected files, including media and large files")
    args = parser.parse_args()
    try:
        source, target = root(args.old_home), root(args.new_home)
        if source == target or source in target.parents or target in source.parents:
            raise ValueError("source and destination homes must be disjoint")
        require_offline(target)
        count = 0
        skipped = []
        for _, _, relative in pending(source, target, args.with_artifacts, skipped):
            print(f"would copy {relative}")
            count += 1
        indexes = list(artifact_indexes(skipped, target))
        print(f"{count} files to copy")
        print(f"skipped {len(skipped)} files ({sum(row[2] for row in skipped)} bytes)")
        for dest, _, _ in indexes:
            print(f"would write {dest.relative_to(target)}")
        if args.apply:
            require_offline(target)
            os.umask(0o077)
            for path, dest, relative in pending(source, target, args.with_artifacts):
                copy_new_file(path, dest)
                print(f"copied {relative}")
            for dest, body, replace in indexes:
                publish(dest, lambda staged: staged.write(body), replace)
                print(f"wrote {dest.relative_to(target)}")
        print("Before starting the new home, leave config/brief-include.md and config/brief-addendum* in place.")
    except (OSError, ValueError) as error:
        parser.exit(1, f"fm-brain-import: {error}\n")


if __name__ == "__main__":
    main()
