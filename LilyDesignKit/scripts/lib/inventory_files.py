#!/usr/bin/env python3
"""Every one of the design's files, followed from the checkpoint to where it ends up.

The counts in the reports have to add up, and a file that is not installed has to be accounted for
by name, by reason, and by what stands in for it. This writes that table: for each file of the
checkpoint, its blob and SHA-256 as extracted, its adapted SHA-256, where it was installed, what
happened to it, and — when it was not installed — the implementation that takes its place and the
check that holds that implementation to the design's behaviour.

Usage: inventory-files.py <kit> <host> <output.json>
"""

import json
import os
import sys

# Why a file is not installed, and what stands in for it. Keyed by its path under App/Sources. Every
# entry names a replacement and a check; a file may not be left out without both.
NOT_INSTALLED = {
    "Pages/PageModel.swift": {
        "state": "left-to-the-host",
        "reason": "The host builds one PageModel per screen and the design's views read it. The design's copy "
        "declares the same class, and redeclares Route.listsPlaylists, Route.showsPinBadges and Route.pagesOnScroll, "
        "which the host's own PageModel.swift declares, so it cannot compile beside it.",
        "replacedBy": "the host's App/Sources/Pages/PageModel.swift",
        "equivalent": "The design's page views call appear, loadMore, retry, refresh, adoptCached, rearrange, edit, "
        "page, phase, pinned, step, replacements, dragged and shelvesToCome — every one of which the host's model "
        "declares with the same meaning. The one member it declared that the host has never had, "
        "Route.listsAlbums, is declared in Integration/LilyHostAdapter/LilyDesignBridge.swift with the design's own "
        "definition.",
        "checkedBy": "the member list of both files, read side by side; the host's model is what the design's views "
        "are compiled against, so a missing member is a compiler error rather than a silent difference",
    },
    "Components/ScaledFont.swift": {
        "state": "left-to-the-host",
        "reason": "The file declares no type of its own: two methods on View and a private ViewModifier. The host's own "
        "copy of the file is in the build, so a second copy would declare the same two methods twice.",
        "replacedBy": "the host's App/Sources/Components/ScaledFont.swift",
        "equivalent": "Compared against the host at the pinned commit: scaledFont(_:weight:) and cappedTypeSize() are "
        "identical, ScaledFont's body is identical, and its relativeTo table — the twelve point sizes and the eleven "
        "styles they map to — is identical. The host's copy adds headerLabel(_:) and pageTitle(_:), which the design "
        "never had, so nothing the design drew changes.",
        "checkedBy": "a diff of the two files, and the installer's own member check: had scaledFont or cappedTypeSize "
        "differed or been absent, the install would have failed naming the member rather than quietly using the "
        "host's",
    },
}


def install_path(relative):
    """The same mapping the installer uses: the design's directory, and the design's file name."""
    folder, _, name = relative.rpartition("/")
    stem, dot, extension = name.rpartition(".")
    return "App/Sources/LilyDesign/" + (folder + "/" if folder else "") + "Design" + stem + dot + extension


def sha256(path):
    import hashlib

    with open(path, "rb") as handle:
        return hashlib.sha256(handle.read()).hexdigest()


def main():
    if len(sys.argv) != 4:
        raise SystemExit("usage: inventory-files.py <kit> <host> <output.json>")
    kit, host, output = sys.argv[1:4]

    manifest = json.load(open(os.path.join(kit, "docs", "extraction-manifest.json"), encoding="utf-8"))
    report_path = os.path.join(host, ".lilydesign", "install-report.json")
    report = json.load(open(report_path, encoding="utf-8")) if os.path.isfile(report_path) else {"files": []}
    installed = {record["path"]: record for record in report.get("files", [])}

    rows = []
    for record in manifest["files"]:
        destination = record["destination"]
        relative = destination[len("Overlay/App/Sources/"):]
        adapted = os.path.join(kit, "Adapted", "App", "Sources", relative)
        target = install_path(relative)
        row = {
            "path": relative,
            "blob": record["blob"],
            "sourceSha256": record["sha256"],
            "bytes": record["bytes"],
            "mode": record["mode"],
            "adapted": "Adapted/App/Sources/" + relative,
            "adaptedSha256": sha256(adapted) if os.path.isfile(adapted) else None,
            "installed": target,
        }
        if target in installed:
            row["state"] = "installed"
            row["installedSha256"] = installed[target]["sha256"]
        else:
            note = NOT_INSTALLED.get(relative)
            if note:
                row.update(note)
                row["installed"] = None
                row["installedSha256"] = None
            else:
                row["state"] = "not-installed"
                row["reason"] = "not in the install report"
                row["replacedBy"] = None
                row["checkedBy"] = None
        rows.append(row)

    counts = {}
    for row in rows:
        counts[row["state"]] = counts.get(row["state"], 0) + 1

    document = {
        "note": "Every file of the checkpoint, from the blob it was read out of to where it ends up. The install's own "
        "files are the rows whose state is installed; the others are accounted for one by one, with the "
        "implementation that takes their place and the check that holds it to the design's behaviour.",
        "designCommit": manifest["designSource"]["commit"],
        "hostCommit": report.get("hostCommit"),
        "totals": {
            "extracted": len(rows),
            "adapted": sum(1 for row in rows if row["adaptedSha256"]),
            "installed": counts.get("installed", 0),
            "notInstalled": len(rows) - counts.get("installed", 0),
            "addedByAdapter": 1,
        },
        "byState": counts,
        "adapter": {
            "path": "App/Sources/LilyDesign/LilyDesignBridge.swift",
            "source": "Integration/LilyHostAdapter/LilyDesignBridge.swift",
            "why": "the design's theme key and the one Route member the host has never had",
        },
        "files": rows,
    }
    os.makedirs(os.path.dirname(output) or ".", exist_ok=True)
    with open(output, "w", encoding="utf-8") as handle:
        json.dump(document, handle, indent=2)
        handle.write("\n")
    print(
        "inventory: %d extracted, %d adapted, %d installed, %d not installed, 1 added by the adapter"
        % (
            document["totals"]["extracted"],
            document["totals"]["adapted"],
            document["totals"]["installed"],
            document["totals"]["notInstalled"],
        )
    )
    for row in rows:
        if row["state"] != "installed":
            print("  %-40s %s" % (row["path"], row["state"]))


if __name__ == "__main__":
    main()
