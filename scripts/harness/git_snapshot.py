"""Short-lived Git read optimizations. No verdict, worktree or cross-call cache."""
from __future__ import annotations

from collections import Counter
from contextlib import contextmanager
from contextvars import ContextVar
from io import BytesIO
from pathlib import Path
import re
import subprocess

from .contracts import ContractValidationError


class ControlBlobs:
    def __init__(self, root: Path, head: str):
        self.root = root
        self.head = head
        self._files: dict[str, bytes] = {}
        self._blobs: dict[bytes, bytes] = {}
        self._plain: set[str] = set()
        self._loaded = False

    def git(self, *args: str, data: bytes | None = None) -> bytes:
        return subprocess.run(
            ["git", "--no-replace-objects", *args], cwd=self.root, input=data,
            capture_output=True, check=True, timeout=30,
        ).stdout

    def _load(self) -> None:
        # Only prefetch small regular control inputs. All other requests retain
        # the individual Git path, including unusual names and symbolic links.
        listing = self.git("ls-tree", "-r", "-l", "-z", self.head, "--",
                           "config/control", "docs/control/mvp-act0-r1")
        ids = {}
        total = 0
        for entry in listing.split(b"\0"):
            if not entry:
                continue
            meta, name = entry.split(b"\t", 1)
            mode, kind, oid, size = meta.split()
            if (mode not in (b"100644", b"100755") or kind != b"blob"
                    or not name.endswith((b".json", b".log")) or not name.isascii()
                    or int(size) > 1_000_000 or total + int(size) > 16_000_000):
                continue
            self._files[name.decode("ascii")] = oid
            ids[oid] = int(size)
            total += int(size)
        raw = BytesIO(self.git("cat-file", "--batch", data=b"".join(oid + b"\n" for oid in ids)))
        for oid, length in ids.items():
            expected = oid + b" blob " + str(length).encode() + b"\n"
            if raw.readline() != expected:
                raise ContractValidationError("GIT_SNAPSHOT_BLOB_HEADER_INVALID")
            content = raw.read(length)
            if len(content) != length or raw.read(1) != b"\n":
                raise ContractValidationError("GIT_SNAPSHOT_BLOB_TRUNCATED")
            self._blobs[oid] = content
        # Raw equality is sufficient for LF content without Git transformations.
        names = b"".join(p.encode() + b"\0" for p in self._files)
        attrs = self.git("check-attr", "-z", "--stdin", "filter", "ident",
                         "working-tree-encoding", data=names).split(b"\0")
        for i in range(0, len(attrs) - 9, 9):
            if all(attrs[j] in (b"unset", b"unspecified") for j in (i+2, i+5, i+8)):
                self._plain.add(attrs[i].decode("ascii"))
        self._loaded = True

    def content(self, path: str, *, plain: bool = False) -> bytes | None:
        if not self._loaded:
            self._load()
        if plain and path not in self._plain:
            return None
        return self._blobs.get(self._files.get(path, b""))


_PINNED: ContextVar[dict | None] = ContextVar("harness_control_blobs", default=None)


@contextmanager
def pinned_reads():
    token = _PINNED.set({})
    try:
        yield
    finally:
        _PINNED.reset(token)


def pinned_text(root: Path, args: tuple[str, ...]) -> str | None:
    batches = _PINNED.get()
    if batches is None or len(args) != 2 or args[0] != "show":
        return None
    head, _, path = args[1].partition(":")
    if not re.fullmatch("[0-9a-f]{40}", head) or not path.startswith("config/control/"):
        return None
    key = (root, head)
    if key not in batches:
        batches[key] = ControlBlobs(root, head)
    raw = batches[key].content(path)
    return raw.decode("utf-8").strip() if raw is not None else None


class Snapshot(ControlBlobs):
    def __init__(self, root: Path):
        self.root = root
        self.anchor = self.identity()
        super().__init__(root, self.anchor[0].strip().decode("ascii"))
        self._additions: dict[str, str] | None = None
        self._ancestors: set[str] | None = None

    def identity(self) -> tuple[bytes, bytes, bytes]:
        return (self.git("rev-parse", "--verify", "HEAD"),
                self.git("branch", "--show-current"),
                self.git("for-each-ref", "--format=%(refname) %(objectname)",
                         "refs/remotes/origin/main", "refs/heads/main", "refs/replace"))

    def ancestors(self) -> set[str]:
        if self._ancestors is None:
            self._ancestors = set(self.git("rev-list", self.head).decode("ascii").splitlines())
        return self._ancestors

    def single_add(self, relative: str) -> str | None:
        """Prove the common simple case. Ambiguous histories use per-path Git."""
        if not relative.startswith("config/control/harness/executions/"):
            return None
        if self._additions is None:
            self._additions = self._read_additions()
        return self._additions.get(relative)

    def _read_additions(self) -> dict[str, str]:
        # Compare every parent, with path simplification and renames disabled.
        # Only one introduction outside merges is admissible. A merge may
        # propagate an existing file from an unchanged parent, never invent
        # one, edit one, or choose between two different versions.
        raw = self.git("log", "--full-history", "--root", "-m", "--no-renames",
                       "--format=%x00%H %P%x00", "--name-status", "-z",
                       self.head, "--", "config/control/harness/executions")
        additions: dict[str, str] = {}
        uncertain: set[str] = set()
        merges: Counter[tuple[str, str]] = Counter()
        tokens = iter(t for t in raw.split(b"\0") if t)
        commit = ""
        parents = 0
        for token in tokens:
            if re.fullmatch(rb"[a-f0-9]{40}(?: [a-f0-9]{40})* ?", token):
                commit, *refs = token.decode("ascii").split()
                parents = len(refs)
                continue
            path = next(tokens, None)
            if path is None or not commit or not path.startswith(b"config/control/harness/executions/"):
                return {}
            name = path.decode("utf-8", "surrogateescape")
            if token.lstrip(b"\n") != b"A":
                uncertain.add(name)
            elif parents > 1:
                merges[commit, name] += 1
                if merges[commit, name] >= parents:
                    uncertain.add(name)
            elif name in additions:
                uncertain.add(name)
            else:
                additions[name] = commit
        return {name: oid for name, oid in additions.items() if name not in uncertain}


_ACTIVE: ContextVar[Snapshot | None] = ContextVar("harness_snapshot", default=None)


def active(root: Path) -> Snapshot | None:
    current = _ACTIVE.get()
    return current if current is not None and current.root == root else None


@contextmanager
def scoped_reads(root: Path):
    snapshot = Snapshot(root)
    token = _ACTIVE.set(snapshot)
    try:
        yield snapshot
        if snapshot.identity() != snapshot.anchor:
            raise ContractValidationError("GIT_SNAPSHOT_CHANGED_RETRY")
    finally:
        _ACTIVE.reset(token)
