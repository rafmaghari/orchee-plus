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
import sys
import tempfile
from contextlib import ExitStack

DATA_FILES = (
    "captain.md", "captain-shared.md", "projects.md", "backlog.md",
    "done-archive.md", "learnings.md", "decisions.md",
)
DATA_TREES = ("learnings", "reports", "evidence")
# Deliberate allowlist for extensionless settings in both import modes.
CONFIG_FILES = ("backend", "crew-harness", "startup-memory-budget", "calm", "backlog-backend")
DATA_SUFFIXES = {".md", ".toml", ".json"}
TASK_SUFFIXES = {".md", ".txt", ".json"}
CONFIG_SUFFIXES = DATA_SUFFIXES | {".conf", ".ini", ".txt", ".yaml", ".yml"}
MEDIA_SUFFIXES = set("""
    .aac .avif .bmp .flac .gif .heic .ico .jpeg .jpg .m4a .m4v .mov .mp3 .mp4
    .ogg .pdf .png .svg .tif .tiff .wav .webm .webp .zip .tgz
""".split())
PRIVATE_NAMES = {"state", "keys", "__pycache__"}
TASK_TEXT_LIMIT = 1024 * 1024
ARTIFACT_HEADING = "## Artifacts (kept in old home)"
ARTIFACTS_NOTE = "ARTIFACTS.md"
ARTIFACTS_TSV = Path("data/artifacts-index.tsv")
ARTIFACTS_COLUMNS = ("relative_path", "absolute_source_path", "bytes", "mtime_ns", "reason")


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
            if not entry.name.startswith(".") and entry.name not in PRIVATE_NAMES:
                yield entry


def tree_files(path):
    if inspect(path, stat.S_ISDIR):
        for entry in entries(path):
            child = Path(entry.path)
            if entry.is_dir(follow_symlinks=False):
                yield from tree_files(child)
            elif inspect(child, stat.S_ISREG):
                yield child


def legacy_selected_files(home):
    """Keep --with-artifacts on its original selection, without text filtering."""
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


def inventory(directory, inaccessible):
    """Walk the source itself for metadata, including hidden entries, never following links."""
    try:
        with os.scandir(directory) as children:
            entries_by_name = sorted(children, key=lambda entry: entry.name)
    except (FileNotFoundError, PermissionError) as error:
        inaccessible(directory, error, directory_entry=True)
        return
    for entry in entries_by_name:
        path = Path(entry.path)
        try:
            info = entry.stat(follow_symlinks=False)
        except (FileNotFoundError, PermissionError) as error:
            try:
                directory_entry = entry.is_dir(follow_symlinks=False)
            except OSError:
                directory_entry = None
            inaccessible(path, error, directory_entry)
            continue
        if stat.S_ISDIR(info.st_mode):
            yield from inventory(path, inaccessible)
        else:
            yield path, info


def task_note(relative):
    return (len(relative.parts) == 3 and relative.parts[0] == "data"
            and relative.parts[1] not in DATA_TREES)


def brief_policy(name):
    return name == "brief-include.md" or (name.startswith("brief-addendum") and name.endswith(".md"))


def local_setting(relative):
    if len(relative.parts) == 2 and relative.parts[0] == "config":
        if brief_policy(relative.name):
            return "brief"
        if relative.name == "gh-accounts":
            return "gh-accounts"
    return None


def in_note_scope(relative):
    area, *parts = relative.parts
    if area == "data" and len(parts) > 2 and parts[0] != "learnings":
        return False
    if any(part.startswith(".") or part in PRIVATE_NAMES for part in parts):
        return False
    suffix = relative.suffix.lower()
    if area == "config":
        if any(part.startswith(("brief-include", "brief-addendum", "firstmate-role")) or part == "gh-accounts"
               for part in parts):
            return False
        if any(word in part.lower() for part in parts for word in
               (".env", "token", "secret", "password", "credential", "private-key", "api-key", "api_key")):
            return False
        return (len(parts) == 1 and relative.name in CONFIG_FILES) or suffix in CONFIG_SUFFIXES
    if len(parts) == 1:
        return suffix in DATA_SUFFIXES and relative.name != ARTIFACTS_NOTE
    if parts[0] == "learnings":
        return True
    return task_note(relative) and suffix in TASK_SUFFIXES and relative.name != ARTIFACTS_NOTE


def text_reason(path, info, limited):
    if limited and info.st_size >= TASK_TEXT_LIMIT:
        return "too-large"
    if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
        raise ValueError(f"expected an ordinary, unlinked source note: {path}")
    try:
        with path.open(encoding="utf-8", newline="") as stream:
            for chunk in iter(lambda: stream.read(65536), ""):
                if "\0" in chunk:
                    return "binary"
    except UnicodeDecodeError:
        return "binary"
    return None


def pending_destination(source, target, relative):
    dest = destination(target, relative)
    if not inspect(dest, stat.S_ISREG):
        return dest
    if not filecmp.cmp(source, dest, shallow=False):
        raise ValueError(f"destination conflict: {relative}")
    return None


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


def note_indexes(source, target, totals, imported_tasks):
    if not totals:
        return
    lines = [ARTIFACT_HEADING, "", "See artifacts-index.tsv for individual files.", ""]
    pointers = []
    for directory, (count, size, media, unavailable) in sorted(totals.items()):
        # Quote directory paths so punctuation and embedded line breaks stay literal.
        label = json.dumps(str(source / directory), ensure_ascii=False)
        summary = f"    {label}: {count} files, {size} bytes, {media} media"
        if unavailable:
            summary += f", {unavailable} inaccessible"
        lines.append(summary)
        if directory in imported_tasks:
            pointers.append((directory / ARTIFACTS_NOTE, [ARTIFACT_HEADING, "", summary, "",
                            "See ../artifacts-index.tsv for individual files."], True))
    for relative, contents, append in [(Path("data") / ARTIFACTS_NOTE, lines, False), *pointers]:
        body = ("\n".join(contents) + "\n").encode("utf-8", "backslashreplace")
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


def plan_notes(source, target, apply, resources):
    copies, imported_tasks, totals = [], set(), {}
    count = size = unavailable = 0
    config = target / "config"
    local_settings = set()
    if inspect(config, stat.S_ISDIR):
        with os.scandir(config) as children:
            local_settings = {setting for child in children if (setting := local_setting(Path("config") / child.name))}
    copied_brief = False
    index = destination(target, ARTIFACTS_TSV)
    existing = staged = None
    row_buffer = io.StringIO(newline="")
    writer = csv.writer(row_buffer, delimiter="\t", lineterminator="\r\n")

    def record(row):
        if existing is None and staged is None:
            return  # Dry-run has nothing to compare or stage.
        writer.writerow(row)
        body = row_buffer.getvalue().encode("utf-8", "surrogateescape")
        row_buffer.seek(0)
        row_buffer.truncate()
        if existing is not None and existing.read(len(body)) != body:
            raise ValueError(f"destination conflict: {ARTIFACTS_TSV}")
        if staged is not None:
            staged.write(body)

    def record_artifact(path, relative, info, reason):
        nonlocal count, size, unavailable, existing, staged
        if count == 0:
            if inspect(index, stat.S_ISREG):
                existing = resources.enter_context(index.open("rb"))
            elif apply:
                # An inherited TMPDIR could point at the old home.
                staged = resources.enter_context(tempfile.TemporaryFile(dir=target))
            record(ARTIFACTS_COLUMNS)
        length = info.st_size if info is not None else 0
        record((relative, path, info.st_size if info is not None else None,
                info.st_mtime_ns if info is not None else None, reason))
        count += 1
        size += length
        unavailable += reason == "inaccessible"
        group = Path(*relative.parts[:2]) if relative.parts[0] == "data" and len(relative.parts) >= 3 else Path(relative.parts[0])
        total = totals.setdefault(group, [0, 0, 0, 0])
        total[0] += 1
        total[1] += length
        total[2] += reason == "media"
        total[3] += reason == "inaccessible"

    def can_copy(relative, setting):
        if setting:
            return setting not in local_settings
        return relative.suffix.lower() not in MEDIA_SUFFIXES and in_note_scope(relative)

    def inaccessible(path, error, directory_entry):
        relative = path.relative_to(source)
        # Unscannable note-bearing directories can hide durable notes. Classify
        # them by whether a direct child could be a note, not by their suffix.
        if (directory_entry is not True and can_copy(relative, local_setting(relative))
                or directory_entry is not False and in_note_scope(relative / "note.md")):
            raise error
        record_artifact(path, relative, None, "inaccessible")

    for area in ("data", "config"):
        directory = source / area
        if not inspect(directory, stat.S_ISDIR):
            continue
        for path, info in inventory(directory, inaccessible):
            relative = path.relative_to(source)
            setting = local_setting(relative)
            if can_copy(relative, setting):
                reason = text_reason(path, info, limited=bool(setting) or task_note(relative))
                if reason is None:
                    if task_note(relative):
                        imported_tasks.add(relative.parent)
                    dest = pending_destination(path, target, relative)
                    if dest is not None:
                        copies.append((path, dest, info.st_size))
                        copied_brief |= setting == "brief"
                    continue
            else:
                reason = "media" if relative.suffix.lower() in MEDIA_SUFFIXES else "subdir"
            # These destination-owned settings are not artifacts. Keep them out
            # of the index consistently, including after an inheritance rerun.
            if setting:
                continue
            if stat.S_ISREG(info.st_mode) and not os.access(path, os.R_OK):
                record_artifact(path, relative, None, "inaccessible")
            else:
                record_artifact(path, relative, info, reason)
    if existing is not None and existing.read(1):
        raise ValueError(f"destination conflict: {ARTIFACTS_TSV}")
    if staged is not None:
        staged.seek(0)
    indexes = list(note_indexes(source, target, totals, imported_tasks))
    return copies, indexes, index if count and existing is None else None, staged, count, size, unavailable, copied_brief


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("old_home", type=Path)
    parser.add_argument("new_home", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true", help="preview only (default)")
    mode.add_argument("--apply", action="store_true", help="copy new files; never overwrite")
    artifacts = parser.add_mutually_exclusive_group()
    artifacts.add_argument("--text-only", action="store_true", help="import only durable notes and settings; index skipped data and config files (default)")
    artifacts.add_argument("--with-artifacts", action="store_true", help="copy all selected files, including media and large files")
    args = parser.parse_args()
    try:
        source, target = root(args.old_home), root(args.new_home)
        if source == target or source in target.parents or target in source.parents:
            raise ValueError("source and destination homes must be disjoint")
        require_offline(target)
        with ExitStack() as resources:
            if args.with_artifacts:
                copies = []
                for path in legacy_selected_files(source):
                    dest = pending_destination(path, target, path.relative_to(source))
                    if dest is not None:
                        copies.append((path, dest, path.stat().st_size))
                indexes, index, staged, count, size, unavailable = [], None, None, 0, 0, 0
            else:
                copies, indexes, index, staged, count, size, unavailable, copied_brief = plan_notes(
                    source, target, args.apply, resources)
            copy_size = sum(item[2] for item in copies)
            for path, _, _ in copies:
                print(f"would copy {path.relative_to(source)}")
            print(f"{len(copies)} files to copy ({copy_size} bytes)")
            for dest, _, _ in indexes:
                print(f"would write {dest.relative_to(target)}")
            if index is not None:
                print(f"would write {ARTIFACTS_TSV}")
            if args.apply:
                require_offline(target)
                os.umask(0o077)
                for path, dest, _ in copies:
                    copy_new_file(path, dest)
                    print(f"copied {path.relative_to(source)}")
                for dest, body, replace in indexes:
                    publish(dest, lambda output: output.write(body), replace)
                    print(f"wrote {dest.relative_to(target)}")
                if staged is not None:
                    publish(index, lambda output: shutil.copyfileobj(staged, output))
                    print(f"wrote {ARTIFACTS_TSV}")
                print(f"copied {len(copies)} files ({copy_size} bytes)")
            print(f"{'indexed' if args.apply else 'would index'} {count} files ({size} bytes)")
            if not args.with_artifacts:
                print(f"inaccessible: {unavailable} (included in index count; contents of inaccessible directories unknown)")
                brief = ("copied" if args.apply else "would copy") if copied_brief else "kept destination"
                print(f"brief policy: {brief}")
        print("Before starting the new home, leave config/brief-include.md and config/brief-addendum* in place.")
    except (OSError, ValueError) as error:
        parser.exit(1, f"fm-brain-import: {error}\n")


if __name__ == "__main__":
    main()
