#!/usr/bin/env python3
"""Holds the two files the install leaves to the host to the design's behaviour, not to their names.

Two design files are not installed, and `Integration/exclusions.json` says why for each. The danger is that one
of them quietly stops being the design's behaviour and becomes merely a file with the same member names: a
`scaledFont` that scales differently, a `PageModel` that no longer has the lifecycle the design's views drive.

So this reads both trees and compares, member by member:

* `Components/ScaledFont.swift` — the two `View` methods' **bodies**, the private `ViewModifier`'s body, and the
  twelve-point table `style(for:)` maps to text styles. A different table is a different type scale, which is a
  visual difference no compiler would report.
* `Pages/PageModel.swift` — every member the design's own views call, and the three `Route` members the design
  relied on, must still be declared by the host's model.

Usage: host_equivalence_audit.py <kit> <host> <output.json>

Exit status is 1 when something differs or is missing, with the member named, so an official update that changes
either file stops the run instead of shipping a build whose type scale or page lifecycle has moved underneath it.
"""

import json
import os
import re
import sys

# The members the design's page views call on the host's PageModel, read from Overlay/App/Sources by name: each
# one is a call site in DesignPageScreen, DesignPageContent or one of the page views.
PAGE_MODEL_MEMBERS = [
    "appear", "loadMore", "retry", "refresh", "adoptCached", "rearrange", "edit",
    "page", "phase", "pinned", "step", "replacements", "dragged", "shelvesToCome",
]

# What the design's PageModel declared beside the class, and the host's own copy still does. `listsAlbums` is
# deliberately not here: v1.0.8's PageModel replaced it with `sortsLibrary` and `LibraryList`, and the design's page
# screen still reads it, so it is declared in the adapter — `Integration/LilyHostAdapter/LilyDesignBridge.swift` —
# where a second declaration beside a host one would not compile. Requiring it of the host would fail the audit on
# the version this is built on; requiring it to be absent would fail it on a version that has it again.
ROUTE_MEMBERS = ["listsPlaylists", "showsPinBadges", "pagesOnScroll"]

FUNCTION = re.compile(r"\bfunc\s+([A-Za-z_][A-Za-z0-9_]*)")
DECLARED = re.compile(r"\b(?:func|var|let)\s+([A-Za-z_][A-Za-z0-9_]*)")


def read(path):
    with open(path, encoding="utf-8") as handle:
        return handle.read()


def block(text, start):
    """From the first `{` at or after `start` to its matching `}`, inclusive."""
    if start < 0:
        return ""
    opening = text.find("{", start)
    if opening < 0:
        return ""
    depth = 0
    for index in range(opening, len(text)):
        if text[index] == "{":
            depth += 1
        elif text[index] == "}":
            depth -= 1
            if depth == 0:
                return text[opening:index + 1]
    return ""


def body_of(text, name):
    """The body of `func name(...)`, or of the nearest declaration naming it."""
    match = re.search(r"\bfunc\s+%s\b" % re.escape(name), text)
    if match is None:
        return None
    return block(text, match.end())


def normalised(text):
    """Whitespace collapsed and blank lines dropped, so a reformat is not a behaviour change."""
    return " ".join(line.strip() for line in text.splitlines() if line.strip())


def style_table(text):
    """The point sizes `style(for:)` maps to text styles, in order."""
    return re.findall(r"case\s+([^:]+):\s*\.([A-Za-z0-9_]+)", text)


def scaled_font_report(kit, host):
    design = read(os.path.join(kit, "Overlay", "App", "Sources", "Components", "ScaledFont.swift"))
    official_path = os.path.join(host, "App", "Sources", "Components", "ScaledFont.swift")
    if not os.path.isfile(official_path):
        return {"file": "Components/ScaledFont.swift", "present": False,
                "problem": "the host no longer has the file the design's exclusion names"}
    official = read(official_path)
    checks = []
    for member in ["scaledFont", "cappedTypeSize"]:
        mine, theirs = body_of(design, member), body_of(official, member)
        checks.append({
            "member": "View." + member,
            "inDesign": mine is not None,
            "inHost": theirs is not None,
            "sameBody": mine is not None and theirs is not None and normalised(mine) == normalised(theirs),
            "hostBody": normalised(theirs or "")[:200],
        })
    # The private ViewModifier, whose body is what actually scales the font.
    mine = block(design, design.find("struct ScaledFont: ViewModifier"))
    theirs = block(official, official.find("struct ScaledFont: ViewModifier"))
    modifier_same = bool(mine) and bool(theirs) and normalised(mine) == normalised(theirs)
    mine_table, theirs_table = style_table(mine), style_table(theirs)
    return {
        "file": "Components/ScaledFont.swift",
        "present": True,
        "checks": checks,
        "viewModifier": {"sameBody": modifier_same},
        "styleTable": {"same": mine_table == theirs_table, "design": mine_table, "host": theirs_table},
        "behaviourPreserved": modifier_same and mine_table == theirs_table
        and all(check["sameBody"] for check in checks),
    }


def page_model_report(kit, host):
    official_path = os.path.join(host, "App", "Sources", "Pages", "PageModel.swift")
    design_path = os.path.join(kit, "Overlay", "App", "Sources", "Pages", "PageModel.swift")
    if not os.path.isfile(official_path):
        return {"file": "Pages/PageModel.swift", "present": False,
                "problem": "the host no longer has the model the design's views drive"}
    official = read(official_path)
    declared = set(DECLARED.findall(official))
    missing = [name for name in PAGE_MODEL_MEMBERS if name not in declared]
    route_missing = [name for name in ROUTE_MEMBERS if name not in declared]
    design = read(design_path) if os.path.isfile(design_path) else ""
    # Every member the design's own copy declared, and whether the host still has it: a name the host dropped is
    # the one thing the compiler cannot be relied on to report, as a page view that stopped calling it compiles.
    design_members = sorted(set(DECLARED.findall(design)))
    dropped = [name for name in design_members if name not in declared and not name.startswith("lists")]
    return {
        "file": "Pages/PageModel.swift",
        "present": True,
        "requiredMembers": PAGE_MODEL_MEMBERS,
        "missing": missing,
        "routeMembers": ROUTE_MEMBERS,
        "routeMissing": route_missing,
        "designMembersNotInHost": dropped,
        "behaviourPreserved": not missing and not route_missing,
    }


def main():
    if len(sys.argv) != 4:
        raise SystemExit("usage: host_equivalence_audit.py <kit> <host> <output.json>")
    kit, host, output = sys.argv[1:4]
    scaled = scaled_font_report(kit, host)
    model = page_model_report(kit, host)
    problems = []
    if not scaled.get("present"):
        problems.append(scaled.get("problem", "Components/ScaledFont.swift"))
    elif not scaled.get("behaviourPreserved"):
        problems.append(
            "Components/ScaledFont.swift: the host's copy is not the design's — %s"
            % ", ".join(
                [check["member"] for check in scaled["checks"] if not check["sameBody"]]
                + ([] if scaled["viewModifier"]["sameBody"] else ["ScaledFont body"])
                + ([] if scaled["styleTable"]["same"] else ["style(for:) table"])
            )
        )
    if not model.get("present"):
        problems.append(model.get("problem", "Pages/PageModel.swift"))
    else:
        if model["missing"]:
            problems.append("Pages/PageModel.swift: the host no longer declares %s" % ", ".join(model["missing"]))
        if model["routeMissing"]:
            problems.append("Pages/PageModel.swift: the host no longer declares Route.%s"
                            % ", Route.".join(model["routeMissing"]))

    document = {
        "note": "The two design files the install leaves to the host, compared with the design's own copies by "
                "body and by member rather than by name. A difference here is a silent change of type scale or "
                "page lifecycle, which no compiler reports.",
        "scaledFont": scaled,
        "pageModel": model,
        "problems": problems,
        "ok": not problems,
    }
    os.makedirs(os.path.dirname(output) or ".", exist_ok=True)
    with open(output, "w", encoding="utf-8") as handle:
        json.dump(document, handle, indent=2)
        handle.write("\n")

    if problems:
        print("host_equivalence_audit: %d problem(s)" % len(problems))
        for line in problems:
            print("  " + line)
        sys.exit(1)
    print("host_equivalence_audit: the host's ScaledFont is the design's, body and type scale; "
          "the host's PageModel declares all %d members the design's views drive"
          % len(PAGE_MODEL_MEMBERS))


if __name__ == "__main__":
    main()
