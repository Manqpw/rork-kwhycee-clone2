#!/usr/bin/env python3
"""One-off mechanical split of BrowserViewModel.swift into extension files.

Cuts verified 1-based inclusive line ranges out of the core file and writes
them, unchanged, into `BrowserViewModel+<Name>.swift` next to it. Then any
`private` / `private(set)` member that is referenced from a different
`BrowserViewModel*.swift` file is made internal with a `// used by +X` note,
because `private` does not reach across files in Swift.

Run once from the repo root; it refuses to run twice (the ranges are only
valid against the pre-split file).
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VM_DIR = ROOT / "ios" / "FaceSwapLiveApp" / "ViewModels"
CORE = VM_DIR / "BrowserViewModel.swift"

# name -> (doc comment, [(start, end), ...]) ; 1-based inclusive line ranges
# against the pre-split file (2267 lines).
FILES: dict[str, tuple[str, list[tuple[int, int]]]] = {
    "Navigation": (
        "Address bar, history, home and bookmarks.",
        [(332, 388), (2200, 2209)],
    ),
    "Sources": (
        "Loading, converting and clearing the four media slots.",
        [(389, 902)],
    ),
    "Stealth": (
        "Stealth switches and the device-matched media layer the page reads.",
        [(903, 1051)],
    ),
    "Pipeline": (
        "Pipeline health: the heartbeat watchdog, quiet reloads and the look-in.\n"
        "/// The state it reads lives in the core file under \"Pipeline health\".",
        [(1111, 1266)],
    ),
    "Queue": (
        "Freeze, sequence advance, re-inject and slot swapping.",
        [(1267, 1465)],
    ),
    "Prompts": (
        "Messages from the page: status pings, camera and motion prompts and\n"
        "/// the answers handed back.",
        [(1466, 1687), (1755, 1797)],
    ),
    "Motion": (
        "The real CoreMotion feed pumped into the page at 30 Hz.",
        [(1688, 1754)],
    ),
    "Photos": (
        "Writing a slot into the photo library for the native picker.",
        [(1799, 1859)],
    ),
    "Wipe": (
        "Burn / wipe everything, and the constraint log harvest.",
        [(2116, 2199), (2211, 2266)],
    ),
}

EXPECTED_LINE_COUNT = 2267


def main() -> None:
    lines = CORE.read_text().split("\n")
    if len(lines) - 1 != EXPECTED_LINE_COUNT and len(lines) != EXPECTED_LINE_COUNT:
        sys.exit(f"refusing: core has {len(lines)} lines, expected {EXPECTED_LINE_COUNT}")

    moved: set[int] = set()
    for name, (doc, ranges) in FILES.items():
        chunks: list[str] = []
        for start, end in ranges:
            for n in range(start, end + 1):
                if n in moved:
                    sys.exit(f"line {n} claimed twice")
                moved.add(n)
            chunk = lines[start - 1:end]
            while chunk and not chunk[0].strip():
                chunk.pop(0)
            while chunk and not chunk[-1].strip():
                chunk.pop()
            chunks.append("\n".join(chunk))
        body = "\n\n".join(chunks)
        out = (
            "import AVFoundation\n"
            "import Foundation\n"
            "import UIKit\n"
            "import WebKit\n\n"
            f"/// {doc}\n"
            "extension BrowserViewModel {\n\n"
            f"{body}\n"
            "}\n"
        )
        (VM_DIR / f"BrowserViewModel+{name}.swift").write_text(out)

    kept = [l for i, l in enumerate(lines, start=1) if i not in moved]
    # Collapse runs of 3+ blank lines left by the cuts.
    collapsed: list[str] = []
    for l in kept:
        if not l.strip() and len(collapsed) >= 2 and not collapsed[-1].strip() and not collapsed[-2].strip():
            continue
        collapsed.append(l)
    CORE.write_text("\n".join(collapsed))

    relax_private()


DECL = re.compile(
    r"^(?P<indent>\s*)(?P<prefix>(?:nonisolated\s+)?)(?P<vis>private(?:\(set\))?)\s+"
    r"(?P<rest>(?:static\s+)?(?:func|var|let)\s+(?P<name>[A-Za-z_][A-Za-z0-9_]*))"
)


def relax_private() -> None:
    files = sorted(VM_DIR.glob("BrowserViewModel*.swift"))
    texts = {f: f.read_text() for f in files}
    for f, text in texts.items():
        out: list[str] = []
        changed = False
        for line in text.split("\n"):
            m = DECL.match(line)
            if not m:
                out.append(line)
                continue
            name = m.group("name")
            users = []
            for g, other in texts.items():
                if g == f:
                    continue
                if re.search(rf"\b{re.escape(name)}\b", other):
                    users.append(g.stem.replace("BrowserViewModel", "") or "core")
            if not users:
                out.append(line)
                continue
            users = sorted(set(users))
            note = f"{m.group('indent')}// used by {', '.join(users)}"
            new = f"{m.group('indent')}{m.group('prefix')}{line[m.end('vis'):].lstrip()}"
            out.append(note)
            out.append(new)
            changed = True
        if changed:
            f.write_text("\n".join(out))


if __name__ == "__main__":
    main()
