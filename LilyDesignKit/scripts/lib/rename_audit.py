#!/usr/bin/env python3
"""Checks that the adaptation renamed identifiers and nothing else.

The mechanical rename touches code tokens. This holds it to that: for every design file, the string
literals, the numeric literals and the comments in `Adapted/` must be exactly the ones in `Overlay/`,
in the same order. A rename that reached into a literal, a comment, a persistence key or a format
string would show up here as a difference, and so would an edit made by hand to an adapted file.

It also checks the other direction: every identifier the rename produced is declared somewhere in the
adapted tree or in the host adapter, so nothing refers to a `Design…` type that does not exist.

Usage: rename_audit.py <kit> <report path>
"""

import json
import os
import re
import sys

LITERAL = re.compile(r'"(?:[^"\\\n]|\\.)*"|\'(?:[^\'\\\n]|\\.)*\'')
NUMBER = re.compile(r"(?<![A-Za-z0-9_.])(?:0x[0-9A-Fa-f_]+|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][-+]?\d+)?)")
DESIGN_TYPE = re.compile(r"\bDesign([A-Z][A-Za-z0-9_]*)")
# A name the adaptation may produce: a type, or a free function — a module's global scope holds both, and the
# third real build's ambiguity was a function.
DECLARED = re.compile(r"\b(?:struct|class|enum|protocol|actor|typealias|func)\s+(Design[A-Za-z0-9_]*)")


def split(src):
    """The source as (code, literals, comments), each in source order."""
    code, literals, comments = [], [], []
    i, n = 0, len(src)
    while i < n:
        if src.startswith("//", i):
            j = src.find("\n", i)
            j = n if j < 0 else j
            comments.append(src[i:j])
            i = j
        elif src.startswith("/*", i):
            depth, j = 1, i + 2
            while j < n and depth:
                if src.startswith("/*", j):
                    depth, j = depth + 1, j + 2
                elif src.startswith("*/", j):
                    depth, j = depth - 1, j + 2
                else:
                    j += 1
            comments.append(src[i:j])
            i = j
        elif src.startswith('"""', i):
            j = src.find('"""', i + 3)
            j = n if j < 0 else j + 3
            literals.append(src[i:j])
            i = j
        elif src[i] == '"':
            j = i + 1
            while j < n:
                if src[j] == "\\":
                    j += 2
                    continue
                if src[j] in '"\n':
                    j += 1
                    break
                j += 1
            literals.append(src[i:j])
            i = j
        else:
            code.append(src[i])
            i += 1
    return "".join(code), literals, comments


def without_removed_blocks(src, removed):
    """The design's file with the blocks the adaptation deliberately removed taken out.

    `Theme.swift` repeats two extensions the official file already declares; the adaptation removes
    them, and their comments and numbers with them. That is a documented removal, not a rename that
    reached too far, so the comparison is made against the file with exactly those blocks gone.
    """
    if not removed:
        return src
    out = src
    # Re-found each time, as cutting one block moves the ones after it.
    while True:
        found = None
        for match in re.finditer(r"^[ \t]*(?:nonisolated[ \t]+)?extension[ \t]+([A-Za-z_][A-Za-z0-9_]*)", out, re.MULTILINE):
            type_name = match.group(1)
            opening = out.find("{", match.end())
            if opening < 0:
                continue
            depth, end = 0, None
            for index in range(opening, len(out)):
                if out[index] == "{":
                    depth += 1
                elif out[index] == "}":
                    depth -= 1
                    if depth == 0:
                        end = index + 1
                        while end < len(out) and out[end] in " \t":
                            end += 1
                        if end < len(out) and out[end] == "\n":
                            end += 1
                        break
            if end is None:
                continue
            body = out[match.start():end]
            members = re.findall(r"\b(?:let|var|func)\s+([A-Za-z_][A-Za-z0-9_]*)", body)
            # The adaptation records the block itself as `Type.*` and each member it declared. A block with no
            # members of its own — `extension Image { init(icon:) }` — is still a block it removed on purpose.
            if "%s.*" % type_name in removed or (members and all("%s.%s" % (type_name, member) in removed for member in members)):
                found = (match.start(), end)
                break
        if not found:
            return out
        out = out[:found[0]] + out[found[1]:]


def files(root):
    for base, _dirs, names in os.walk(root):
        for name in sorted(names):
            if name.endswith(".swift"):
                yield os.path.relpath(os.path.join(base, name), root)


def main():
    if len(sys.argv) != 3:
        raise SystemExit("usage: rename_audit.py <kit> <report path>")
    kit, report_path = sys.argv[1:3]
    overlay = os.path.join(kit, "Overlay", "App", "Sources")
    adapted = os.path.join(kit, "Adapted", "App", "Sources")
    adapter = os.path.join(kit, "Integration", "LilyHostAdapter", "LilyDesignBridge.swift")

    problems = []
    checked = 0
    renamed = set()
    # What the adaptation removed on purpose, per file, from its own report.
    removed_by_file = {}
    report_path_kit = os.path.join(kit, "docs", "adaptation-report.json")
    if os.path.isfile(report_path_kit):
        report = json.load(open(report_path_kit, encoding="utf-8"))
        for entry in report.get("files", []):
            if entry.get("removed"):
                removed_by_file[entry["file"]] = set(entry["removed"])
    for relative in sorted(files(adapted)):
        source = os.path.join(overlay, relative)
        if not os.path.isfile(source):
            problems.append("%s is adapted but not in Overlay/" % relative)
            continue
        checked += 1
        design = without_removed_blocks(open(source, encoding="utf-8").read(), removed_by_file.get(relative, set()))
        before_code, before_literals, before_comments = split(design)
        after_code, after_literals, after_comments = split(open(os.path.join(adapted, relative), encoding="utf-8").read())

        if before_literals != after_literals:
            problems.append("%s: the string literals differ from the design's" % relative)
        if before_comments != after_comments:
            problems.append("%s: the comments differ from the design's" % relative)
        if NUMBER.findall(before_code) != NUMBER.findall(after_code):
            problems.append("%s: the numeric literals differ from the design's" % relative)
        renamed.update("Design" + match.group(1) for match in re.finditer(r"\bDesign([A-Z][A-Za-z0-9_]*)", after_code))

    # Every Design… identifier used must be declared: in the adapted tree, or in the adapter, or be a
    # SwiftUI/Foundation name that merely begins with Design (there are none, but the check stays honest).
    declared = set()
    for relative in files(adapted):
        text = open(os.path.join(adapted, relative), encoding="utf-8").read()
        declared.update(DECLARED.findall(text))
        # A nested type, declared inside another: `struct Word` inside `DesignLyricsPrediction`, is referred
        # to as DesignLyricsPrediction.Word, which the outer name covers.
    if os.path.isfile(adapter):
        declared.update(DECLARED.findall(open(adapter, encoding="utf-8").read()))
    used = set()
    for relative in files(adapted):
        used.update(DESIGN_TYPE.findall(open(os.path.join(adapted, relative), encoding="utf-8").read()))
    used = {"Design" + name for name in used}
    undeclared = sorted(used - declared)
    if undeclared:
        problems.append("these Design… names are used but declared nowhere: %s" % ", ".join(undeclared[:20]))

    # The other half of the rename: a name the design declares must never be used *unprefixed* in a design file.
    # `struct LyricsPanel` becoming `DesignLyricsPanel` is only half the job — a view that still says `LyricsPanel()`
    # would compile, silently, against the host's own panel, which is the exact substitution this kit exists to
    # avoid. So every bare use of a design-declared name in the adapted tree is a finding. The names are read from
    # the adaptation's own report, so the check follows the rename rather than a hand-written list.
    leaks = []
    design_names = set()
    report_file = os.path.join(kit, "docs", "adaptation-report.json")
    if os.path.isfile(report_file):
        design_names = set(json.load(open(report_file, encoding="utf-8")).get("renames", {}))
    if design_names:
        pattern = re.compile(
            r"(?<![A-Za-z0-9_.])(" + "|".join(re.escape(name) for name in sorted(design_names, key=len, reverse=True))
            + r")(?![A-Za-z0-9_])"
        )
        for relative in sorted(files(adapted)):
            text = open(os.path.join(adapted, relative), encoding="utf-8").read()
            code, _literals, _comments = split(text)
            for match in pattern.finditer(code):
                line = code.count("\n", 0, match.start()) + 1
                leaks.append({"file": relative, "line": line, "name": match.group(1)})
    # A leak in one of these would put the host's own implementation behind the design's screen, which is the one
    # failure that would look right until it was used. Anything else is reported, and only these stop the run.
    critical = {
        "NowPlayingScreen", "LyricsPanel", "PlayerBar", "MiniPlayer", "LargeArtwork", "ArtworkView",
        "PlayerBackdrop", "QueuePanel", "LyricsPrediction", "LyricsLayout", "LyricsSweep", "LyricsWordState",
        "LyricsPredictionState", "Theme",
    }
    critical_leaks = [leak for leak in leaks if leak["name"] in critical]
    for leak in critical_leaks[:10]:
        problems.append("%s:%d uses %s, which is the host's own: the design's is Design%s"
                        % (leak["file"], leak["line"], leak["name"], leak["name"]))

    # Every extension on a type the design declares, wherever it is declared. The installer settles a block on a
    # *host* type member by member, so this list is what proves the two kinds are told apart: a block on
    # `DesignAlbumColour` here must never be treated as a block on the host's `AlbumColour`.
    extensions = []
    if design_names:
        for relative in sorted(files(adapted)):
            text = open(os.path.join(adapted, relative), encoding="utf-8").read()
            code, _literals, _comments = split(text)
            for match in re.finditer(r"^[ \t]*(?:(?:public|internal|fileprivate|private|nonisolated)[ \t]+)*"
                                     r"extension[ \t]+(Design[A-Za-z0-9_]*)", code, re.MULTILINE):
                extensions.append({"file": relative, "type": match.group(1)})

    document = {
        "note": "The adaptation's own audit: identifiers may change, literals, numbers and comments may not. "
        "A difference here is a rename that reached too far, or an edit made to an adapted file by hand. It also "
        "names every bare use of a name the design declares, because that use resolves to the host's own type, and "
        "every extension on a type the design declares — including one declared in another file, which the installer "
        "must not mistake for the host's.",
        "filesChecked": checked,
        "designNamesUsed": len(used),
        "designNamesDeclared": len(declared),
        "extensionsOnDesignTypes": extensions,
        "unprefixedUses": leaks,
        "unprefixedCritical": critical_leaks,
        "problems": problems,
        "counts": {"checked": checked, "problems": len(problems), "unprefixedUses": len(leaks)},
    }
    os.makedirs(os.path.dirname(report_path) or ".", exist_ok=True)
    with open(report_path, "w", encoding="utf-8") as handle:
        json.dump(document, handle, indent=2)
        handle.write("\n")

    if problems:
        print("rename_audit: %d problem(s) in %d file(s)" % (len(problems), checked))
        for line in problems[:40]:
            print("  " + line)
        sys.exit(1)
    print(
        "rename_audit: %d file(s) checked; every string literal, number and comment is the design's own; "
        "%d Design… names used, all declared; %d bare use(s) of a design name, %d of them critical"
        % (checked, len(used), len(leaks), len(critical_leaks))
    )


if __name__ == "__main__":
    main()
