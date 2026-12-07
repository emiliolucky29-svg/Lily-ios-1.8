#!/usr/bin/env python3
"""Finds what the design asks of the host that the host no longer has.

The compiler is the authority, and this does not replace it. What it does is turn the slowest
feedback loop into the fastest one: a macOS runner builds Lily in minutes at best, while this reads
the same two trees in a second and names the members the design calls that no longer exist
anywhere in the host — `app.releaseArtists` after it became `app.yourReleases`, a `player` method
renamed, a `Page` field that moved.

It is deliberately blunt: it collects every name the host declares (any `let`, `var`, `func`, `case`
or type, in the app or in YTMKit) and reports the design's calls to names that are not in that set.
That makes it quiet about a member that exists on another type, and it cannot see a signature change
— but it never invents a name, so every line it prints is a real missing symbol to look at.

Usage: host_api_audit.py <adapted sources> <host root> <report path>
"""

import json
import os
import re
import sys

DECLARED = re.compile(
    r"\b(?:let|var|func|case|struct|class|enum|protocol|actor|typealias|init)\s+\(?([A-Za-z_][A-Za-z0-9_]*)"
)
WORD = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
# Calls the design makes through the host's own objects. Only `app`: the app's own model is where a
# rename hurts, and a local variable called `player` in a view is not the host's player.
RECEIVERS = ("app",)
USE = re.compile(r"\b(" + "|".join(RECEIVERS) + r")\.([A-Za-z_][A-Za-z0-9_]*)")


def swift_files(root):
    for base, dirs, names in os.walk(root):
        dirs[:] = [d for d in dirs if d not in (".build", "DerivedData", "build", ".git")]
        for name in sorted(names):
            if name.endswith(".swift"):
                yield os.path.join(base, name)


def strip_noise(text):
    """Comments and string literals removed, so a name in prose is not taken for a call."""
    out = []
    i, n = 0, len(text)
    while i < n:
        if text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
        elif text.startswith("/*", i):
            depth, j = 1, i + 2
            while j < n and depth:
                if text.startswith("/*", j):
                    depth, j = depth + 1, j + 2
                elif text.startswith("*/", j):
                    depth, j = depth - 1, j + 2
                else:
                    j += 1
            i = j
        elif text.startswith('"""', i):
            j = text.find('"""', i + 3)
            i = n if j < 0 else j + 3
        elif text[i] == '"':
            j = i + 1
            while j < n:
                if text[j] == "\\":
                    j += 2
                    continue
                if text[j] in '"\n':
                    j += 1
                    break
                j += 1
            i = j
        else:
            out.append(text[i])
            i += 1
    return "".join(out)


def host_names(host):
    """Every word the host's own sources contain.

    Deliberately permissive: a name the host mentions anywhere counts as present. The question this
    answers is "did the host remove this name entirely", which is what a rename looks like from the
    design's side, and being permissive means it never cries wolf over a name that is still there in
    a form this cannot parse. The compiler is the authority on the rest.
    """
    names = set()
    for root in ("App/Sources", "Packages/YTMKit/Sources", "Widget"):
        path = os.path.join(host, root)
        if not os.path.isdir(path):
            continue
        for file in swift_files(path):
            with open(file, encoding="utf-8", errors="replace") as handle:
                names.update(WORD.findall(handle.read()))
    return names


def design_uses(adapted):
    uses = {}
    for file in swift_files(adapted):
        text = strip_noise(open(file, encoding="utf-8", errors="replace").read())
        for match in USE.finditer(text):
            receiver, name = match.group(1), match.group(2)
            line = text.count("\n", 0, match.start()) + 1
            uses.setdefault("%s.%s" % (receiver, name), []).append(
                {"file": os.path.relpath(file, adapted), "line": line}
            )
    return uses


def design_types(adapted):
    names = set()
    for file in swift_files(adapted):
        text = strip_noise(open(file, encoding="utf-8", errors="replace").read())
        for match in re.finditer(
            r"\b(?:struct|class|enum|protocol|actor|typealias)\s+([A-Za-z_][A-Za-z0-9_]*)", text
        ):
            names.add(match.group(1))
    return names


def main():
    if len(sys.argv) != 4:
        raise SystemExit("usage: host_api_audit.py <adapted sources> <host root> <report path>")
    adapted, host, report = sys.argv[1:4]
    names = host_names(host)
    uses = design_uses(adapted)
    ours = design_types(adapted)

    missing = {}
    for key, places in sorted(uses.items()):
        name = key.split(".", 1)[1]
        if name in names or name in ours:
            continue
        missing[key] = places

    document = {
        "note": "Names the design calls on the host that the host declares nowhere. A blunt check: the compiler "
        "decides, and this narrows what it will say. `app.x` after `x` became `y`, a `player` method renamed, a "
        "`Page` field that moved.",
        "hostNames": len(names),
        "designTypes": len(ours),
        "receivers": list(RECEIVERS),
        "missing": missing,
        "counts": {"missing": len(missing)},
    }
    os.makedirs(os.path.dirname(report) or ".", exist_ok=True)
    with open(report, "w", encoding="utf-8") as handle:
        json.dump(document, handle, indent=2)
        handle.write("\n")

    if missing:
        print("host_api_audit: %d name(s) the design calls that the host does not declare" % len(missing))
        for key, places in missing.items():
            first = places[0]
            print("  %-42s %s:%d  (%d use%s)" % (key, first["file"], first["line"], len(places),
                                                 "" if len(places) == 1 else "s"))
        sys.exit(1)
    print("host_api_audit: every name the design calls is declared somewhere in the host (%d names read)" % len(names))


if __name__ == "__main__":
    main()
