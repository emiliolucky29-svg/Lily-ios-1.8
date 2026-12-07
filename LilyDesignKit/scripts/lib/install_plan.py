#!/usr/bin/env python3
"""Plans, applies and verifies an install of LilyDesignKit into a Lily checkout.

The rules it enforces
---------------------
* Nothing official is replaced. The design's files are added under App/Sources, each with the
  design's own type names, so the official sources keep their names, their files and their code.
* The only official files written are the ones `Integration/composition.json` names, each through an
  anchor that must be present exactly as many times as the file says. A changed anchor stops the
  install instead of editing the wrong place.
* Every check runs before the first write. Every file is staged and hashed first. A failure while
  writing puts back every file already written.
* A second run with the same kit on the same commit changes nothing: it recognises its own install
  from .lilydesign/install-report.json and verifies each file it recorded. A file edited by hand
  since is reported, never overwritten.
* A dry run writes nothing in the host and nothing in the kit.
"""

import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile

KIT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
REPORT_PATH = ".lilydesign/install-report.json"
PLAN_VERSION = 2


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def sha256_file(path):
    with open(path, "rb") as handle:
        return sha256_bytes(handle.read())


def read_text(path):
    with open(path, encoding="utf-8") as handle:
        return handle.read()


def write_text(path, text):
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="") as handle:
        handle.write(text)


def die(message):
    print("lilydesign: " + message, file=sys.stderr)
    sys.exit(1)


def git(host, *arguments):
    return subprocess.run(
        ["git", "-C", host] + list(arguments), capture_output=True, text=True, check=False
    )


# ---------------------------------------------------------------- the kit


def load_manifest():
    path = os.path.join(KIT, "docs", "extraction-manifest.json")
    if not os.path.isfile(path):
        die("docs/extraction-manifest.json is missing: the kit has no provenance")
    try:
        manifest = json.load(open(path, encoding="utf-8"))
    except json.JSONDecodeError as error:
        die("docs/extraction-manifest.json is not valid JSON: %s" % error)
    if not isinstance(manifest, dict) or not isinstance(manifest.get("files"), list):
        die("docs/extraction-manifest.json has no files list")
    source = manifest.get("designSource")
    if not isinstance(source, dict) or not isinstance(source.get("commit"), str):
        die("docs/extraction-manifest.json does not name the commit the design came from")
    if source.get("files") != len(manifest["files"]):
        die("the manifest says %r files but lists %d" % (source.get("files"), len(manifest["files"])))
    return manifest


def check_design(manifest):
    """Every design file, against its own record. Returns (relative path, sha256) pairs."""
    records = []
    seen = set()
    for record in manifest["files"]:
        if not isinstance(record, dict):
            die("a file record in the manifest is not an object")
        destination = record.get("destination", "")
        if not isinstance(destination, str) or not destination.startswith("Overlay/"):
            die("%r is not under Overlay/" % destination)
        relative = destination[len("Overlay/"):]
        parts = relative.split("/")
        if relative.startswith("/") or "\\" in relative or ".." in parts or "" in parts:
            die("%s is not a plain relative path" % destination)
        if relative in seen:
            die("%s is recorded twice" % destination)
        seen.add(relative)
        path = os.path.join(KIT, destination)
        if os.path.islink(path) or not os.path.isfile(path):
            die("%s is missing from the kit" % destination)
        digest = sha256_file(path)
        if digest != record.get("sha256"):
            die("%s is %s, the manifest says %s" % (destination, digest[:12], str(record.get("sha256"))[:12]))
        if os.path.getsize(path) != record.get("bytes"):
            die("%s is not the length the manifest records" % destination)
        if str(record.get("mode", "100644")) not in ("100644", "100755"):
            die("%s is not a regular file" % destination)
        records.append((relative, digest))
    return records


def check_adapted(records):
    """The adapted tree must hold exactly the design's paths, and nothing else."""
    root = os.path.join(KIT, "Adapted", "App", "Sources")
    if not os.path.isdir(root):
        die("Adapted/ is missing: run scripts/adapt-lily-design.sh")
    present = set()
    for base, _dirs, names in os.walk(root):
        for name in names:
            if name.endswith(".swift"):
                present.add(os.path.relpath(os.path.join(base, name), root))
    expected = {relative for relative, _digest in records}
    missing = expected - present
    extra = present - expected
    if missing:
        die("Adapted/ is missing %s: run scripts/adapt-lily-design.sh" % ", ".join(sorted(missing)[:5]))
    if extra:
        die("Adapted/ holds %s, which the design does not: run scripts/adapt-lily-design.sh" % ", ".join(sorted(extra)[:5]))
    report = os.path.join(KIT, "docs", "adaptation-report.json")
    if not os.path.isfile(report):
        die("docs/adaptation-report.json is missing: run scripts/adapt-lily-design.sh")
    return root


def package_files():
    """The kit's own Swift package, relative to the kit: what the host links as LilyDesignKit."""
    files = []
    for relative in ("Package.swift",):
        if os.path.isfile(os.path.join(KIT, relative)):
            files.append(relative)
    for folder in ("Sources", "Tests"):
        for base, _dirs, names in os.walk(os.path.join(KIT, folder)):
            for name in names:
                files.append(os.path.relpath(os.path.join(base, name), KIT))
    return sorted(files)


def load_composition():
    path = os.path.join(KIT, "Integration", "composition.json")
    if not os.path.isfile(path):
        die("Integration/composition.json is missing")
    try:
        data = json.load(open(path, encoding="utf-8"))
    except json.JSONDecodeError as error:
        die("Integration/composition.json is not valid JSON: %s" % error)
    anchors = data.get("anchors")
    if not isinstance(anchors, list) or not anchors:
        die("Integration/composition.json names no anchors")
    return anchors, data.get("project", [])


# ---------------------------------------------------------------- the host


def host_state(host, installed):
    """The host's own changes, as a set of paths, ignoring the kit's own install."""
    result = git(host, "status", "--porcelain=v1", "-z", "--untracked-files=all")
    if result.returncode != 0:
        die("could not read the state of %s: %s" % (host, result.stderr.strip()))
    fields = result.stdout.split("\0")
    changes = []
    skip = False
    for field in fields:
        if skip:
            skip = False
            continue
        if not field:
            continue
        status, path = field[:2], field[3:]
        if status[0] in "RC":
            skip = True
        changes.append((status, path))
    foreign = []
    for status, path in changes:
        if path.startswith(".lilydesign/"):
            continue
        if path in installed:
            continue
        foreign.append((status, path))
    return foreign


def count(text, needle, skip_prefixed=False):
    """How often a literal occurs, optionally ignoring the ones the design's own prefix already marks."""
    total, start = 0, 0
    while True:
        found = text.find(needle, start)
        if found < 0:
            return total
        start = found + len(needle)
        if skip_prefixed and text[max(0, found - len(DESIGN_PREFIX)):found] == DESIGN_PREFIX:
            continue
        total += 1


def apply_anchor(text, anchor):
    """The file's text with one anchor applied. Raises SystemExit when the anchor is not as expected."""
    kind = anchor["kind"]
    literal = anchor["anchor"]
    expected = anchor.get("count", 1)
    # An occurrence the design's own prefix precedes is the design's call, already composed, not the host's.
    found = count(text, literal, skip_prefixed=(kind == "replace"))
    if found == 0 and kind == "replace" and count(text, anchor["replacement"]) == expected:
        return text
    if found != expected:
        die(
            "%s has %d of %r, and the kit expects %d. The host changed where the design composes: read "
            "docs/integration-points.md, then update Integration/composition.json."
            % (anchor["file"], found, literal, expected)
        )
    if kind == "replace":
        return text.replace(literal, anchor["replacement"])
    if kind == "insert-after-line":
        lines = text.split("\n")
        out = []
        done = 0
        for line in lines:
            out.append(line)
            if literal in line:
                out.append(anchor["insert"])
                done += 1
        if done != expected:
            die("%s: the anchor %r is on %d lines, not %d" % (anchor["file"], literal, done, expected))
        return "\n".join(out)
    die("unknown anchor kind %r in Integration/composition.json" % kind)


def apply_project_edits(text, edits):
    for edit in edits:
        literal = edit["anchor"]
        found = count(text, literal)
        if found != edit.get("count", 1):
            die(
                "Lily.xcodeproj/project.pbxproj has %d of %r, and the kit expects %d. The project changed how it "
                "links packages: read docs/integration-points.md." % (found, literal, edit.get("count", 1))
            )
        if edit.get("mode", "after") == "after":
            text = text.replace(literal, literal + edit["insert"])
        else:
            text = text.replace(literal, edit["insert"] + literal)
    return text


# ---------------------------------------------------------------- plan


def build_plan(host):
    manifest = load_manifest()
    records = check_design(manifest)
    adapted_root = check_adapted(records)
    anchors, project_edits = load_composition()

    if not os.path.isdir(os.path.join(host, ".git")) and git(host, "rev-parse", "--git-dir").returncode != 0:
        die("%s is not a git repository" % host)
    head = git(host, "rev-parse", "HEAD")
    if head.returncode != 0:
        die("%s has no commit checked out" % host)
    host_commit = head.stdout.strip()

    pbx_rel = "Lily.xcodeproj/project.pbxproj"
    pbx = os.path.join(host, pbx_rel)
    if not os.path.isfile(pbx):
        die("no %s in %s" % (pbx_rel, host))
    project = read_text(pbx)
    if "PBXFileSystemSynchronizedRootGroup" not in project or "path = App;" not in project:
        die(
            "the host's project no longer compiles App/ as a synchronized group, so a file added there is not built. "
            "The design cannot be installed this way: read docs/integration-points.md."
        )

    # The install already here, if any.
    report_file = os.path.join(host, REPORT_PATH)
    previous = None
    if os.path.isfile(report_file):
        try:
            previous = json.load(open(report_file, encoding="utf-8"))
        except json.JSONDecodeError:
            die("%s is not valid JSON; the install here cannot be identified" % REPORT_PATH)
        if previous.get("planVersion") != PLAN_VERSION:
            die(
                "%s was written by another version of the kit (plan %r). Install into a fresh checkout, or run "
                "scripts/install-lily-design.sh --uninstall first." % (REPORT_PATH, previous.get("planVersion"))
            )
    manifest_sha = sha256_file(os.path.join(KIT, "docs", "extraction-manifest.json"))

    # An install of the kit already here is recognised before anything is planned, so a second run neither
    # re-edits an anchor it already edited nor reports a plan it will not apply.
    if previous is not None:
        if previous.get("hostCommit") != host_commit or previous.get("kit", {}).get(
            "extractionManifestSha256"
        ) != manifest_sha:
            die(
                "%s carries an install of this kit made at %s with another version of the kit, and is now at %s. "
                "Install into a fresh checkout of the version you mean, or run "
                "scripts/install-lily-design.sh --uninstall first."
                % (host, previous.get("hostCommit", "?")[:12], host_commit[:12])
            )
        drift = []
        for record in previous.get("files", []):
            full = os.path.join(host, record["path"])
            if not os.path.isfile(full):
                drift.append("%s is missing" % record["path"])
            elif sha256_file(full) != record["sha256"]:
                drift.append("%s was edited since the install" % record["path"])
        if drift:
            for line in drift[:20]:
                print("  " + line, file=sys.stderr)
            die(
                "this kit is already installed in %s, and its files are not the ones it wrote any more. Nothing "
                "was changed. Install into a fresh checkout." % host
            )
        return {
            "planVersion": PLAN_VERSION,
            "kit": {
                "extractionManifestSha256": manifest_sha,
                "adaptationReportSha256": sha256_file(os.path.join(KIT, "docs", "adaptation-report.json")),
                "designCommit": manifest["designSource"]["commit"],
                "designFiles": len(records),
            },
            "host": host,
            "hostCommit": host_commit,
            "operations": [],
            "counts": {"added": 0, "edited": 0, "replaced": 0},
            "alreadyInstalled": True,
        }

    foreign = host_state(host, set())
    if foreign:
        for status, path in foreign[:20]:
            print("  %s %s" % (status, path), file=sys.stderr)
        die(
            "%s has changes of its own. Commit them, or install into a fresh checkout: the kit will not install "
            "over work in progress." % host
        )

    operations = []
    collisions = []

    for relative, _digest in records:
        source = os.path.join(adapted_root, relative)
        # The design's own directory: no path of the host's is written, so no official file can be displaced by a
        # file that happens to share its name.
        target = "App/Sources/LilyDesign/" + relative
        digest = sha256_file(source)
        if os.path.exists(os.path.join(host, target)):
            collisions.append(target)
            continue
        operations.append(
            {
                "op": "add",
                "path": target,
                "source": "Adapted/App/Sources/" + relative,
                "sha256": digest,
                "mode": "644",
            }
        )
    if collisions:
        die(
            "the host already has %s, where the design's files go. Remove it, or install into a fresh checkout."
            % ", ".join(sorted(collisions)[:5])
        )

    adapter = os.path.join(KIT, "Integration", "LilyHostAdapter", "LilyDesignBridge.swift")
    if not os.path.isfile(adapter):
        die("Integration/LilyHostAdapter/LilyDesignBridge.swift is missing")
    operations.append(
        {
            "op": "add",
            "path": "App/Sources/LilyDesign/LilyDesignBridge.swift",
            "source": "Integration/LilyHostAdapter/LilyDesignBridge.swift",
            "sha256": sha256_file(adapter),
            "mode": "644",
        }
    )

    # The composition points, applied to the host's own files as they are now.
    edited = {}
    for anchor in anchors:
        path = anchor["file"]
        full = os.path.join(host, path)
        if not os.path.isfile(full):
            die("%s is not in the host, and the design composes into it" % path)
        before = edited.get(path, read_text(full))
        after = apply_anchor(before, anchor)
        if after == before:
            die("%s: the anchor %r changed nothing" % (path, anchor["anchor"]))
        edited[path] = after
    for path, after in edited.items():
        operations.append(
            {
                "op": "edit",
                "path": path,
                "anchor": ", ".join(a["id"] for a in anchors if a["file"] == path),
                "sha256": sha256_bytes(after.encode("utf-8")),
                "content": after,
            }
        )

    project_after = apply_project_edits(project, project_edits)
    if project_after != project:
        operations.append(
            {
                "op": "edit",
                "path": pbx_rel,
                "anchor": ", ".join(e["id"] for e in project_edits),
                "sha256": sha256_bytes(project_after.encode("utf-8")),
                "content": project_after,
            }
        )

    plan = {
        "planVersion": PLAN_VERSION,
        "kit": {
            "extractionManifestSha256": sha256_file(os.path.join(KIT, "docs", "extraction-manifest.json")),
            "adaptationReportSha256": sha256_file(os.path.join(KIT, "docs", "adaptation-report.json")),
            "designCommit": manifest["designSource"]["commit"],
            "designFiles": len(records),
        },
        "host": host,
        "hostCommit": host_commit,
        "operations": operations,
        "counts": {
            "added": sum(1 for o in operations if o["op"] == "add"),
            "edited": sum(1 for o in operations if o["op"] == "edit"),
            "replaced": 0,
        },
        "alreadyInstalled": False,
    }

    return plan


def print_plan(plan):
    print("== The plan for %s at %s" % (plan["host"], plan["hostCommit"][:12]))
    for operation in plan["operations"]:
        print("  %-5s %-44s %s" % (operation["op"], operation["path"], operation.get("anchor", "")))
    print(
        "%d added, %d official file(s) edited, %d replaced"
        % (plan["counts"]["added"], plan["counts"]["edited"], plan["counts"]["replaced"])
    )


# ---------------------------------------------------------------- apply


def apply_plan(plan):
    host = plan["host"]
    if plan["alreadyInstalled"]:
        print("== Already installed, and every file it wrote is still its own: nothing to do")
        return
    staging = tempfile.mkdtemp(prefix="lilydesign-stage.")
    backup = tempfile.mkdtemp(prefix="lilydesign-backup.")
    written = []
    try:
        # Everything staged and hashed before the host is touched.
        for operation in plan["operations"]:
            if operation["op"] == "add":
                source = os.path.join(KIT, operation["source"])
                data = open(source, "rb").read()
            else:
                data = operation["content"].encode("utf-8")
            if sha256_bytes(data) != operation["sha256"]:
                die("the staged content of %s is not what the plan says" % operation["path"])
            staged = os.path.join(staging, operation["path"])
            os.makedirs(os.path.dirname(staged), exist_ok=True)
            open(staged, "wb").write(data)

        print("== Writing")
        for operation in plan["operations"]:
            target = os.path.join(host, operation["path"])
            had = os.path.exists(target)
            if had:
                saved = os.path.join(backup, operation["path"])
                os.makedirs(os.path.dirname(saved), exist_ok=True)
                shutil.copy2(target, saved)
            written.append((operation["path"], had))
            os.makedirs(os.path.dirname(target), exist_ok=True)
            shutil.copyfile(os.path.join(staging, operation["path"]), target)
            if sha256_file(target) != operation["sha256"]:
                raise RuntimeError("%s was written as something other than the plan's content" % operation["path"])
            print("  %s %s" % (operation["op"], operation["path"]))
    except BaseException:
        print("lilydesign: putting back the files already written", file=sys.stderr)
        for path, had in reversed(written):
            target = os.path.join(host, path)
            if had:
                shutil.copy2(os.path.join(backup, path), target)
            else:
                try:
                    os.remove(target)
                except FileNotFoundError:
                    pass
        shutil.rmtree(staging, ignore_errors=True)
        shutil.rmtree(backup, ignore_errors=True)
        print("lilydesign: nothing partial was left in %s" % host, file=sys.stderr)
        raise
    shutil.rmtree(staging, ignore_errors=True)
    shutil.rmtree(backup, ignore_errors=True)

    report = {
        "planVersion": plan["planVersion"],
        "kit": plan["kit"],
        "host": host,
        "hostCommit": plan["hostCommit"],
        "files": [
            {
                "path": operation["path"],
                "kind": "add" if operation["op"] == "add" else "edit",
                "sha256": operation["sha256"],
                "anchor": operation.get("anchor", ""),
                "source": operation.get("source", ""),
            }
            for operation in plan["operations"]
        ],
        "counts": plan["counts"],
    }
    write_text(os.path.join(host, REPORT_PATH), json.dumps(report, indent=2) + "\n")
    print(
        "== Installed: %d files added, %d official file(s) edited, recorded in %s"
        % (plan["counts"]["added"], plan["counts"]["edited"], REPORT_PATH)
    )


def uninstall(host):
    report_file = os.path.join(host, REPORT_PATH)
    if not os.path.isfile(report_file):
        die("no %s in %s: there is no install of the kit to remove" % (REPORT_PATH, host))
    report = json.load(open(report_file, encoding="utf-8"))
    head = git(host, "rev-parse", "HEAD").stdout.strip()
    if report.get("hostCommit") != head:
        die("the install was made at %s, and %s is at %s: check out the version it was made on" % (
            report.get("hostCommit", "?")[:12], host, head[:12]))
    drift = []
    for record in report["files"]:
        full = os.path.join(host, record["path"])
        if os.path.isfile(full) and sha256_file(full) != record["sha256"]:
            drift.append(record["path"])
    if drift:
        die(
            "these files were edited after the install, so removing it would lose work: %s"
            % ", ".join(sorted(drift)[:10])
        )
    for record in report["files"]:
        full = os.path.join(host, record["path"])
        if record["kind"] == "add":
            try:
                os.remove(full)
            except FileNotFoundError:
                pass
        else:
            if git(host, "checkout", "--", record["path"]).returncode != 0:
                die("could not put %s back" % record["path"])
    os.remove(report_file)
    print("uninstall: removed %d added file(s), put back %d edited official file(s)" % (
        sum(1 for r in report["files"] if r["kind"] == "add"),
        sum(1 for r in report["files"] if r["kind"] == "edit")))


# ---------------------------------------------------------------- verify


def verify(host):
    failures = []

    def check(ok, message):
        print(("  ok    " if ok else "  FAIL  ") + message)
        if not ok:
            failures.append(message)

    report_file = os.path.join(host, REPORT_PATH)
    if not os.path.isfile(report_file):
        die("no %s in %s: nothing is installed" % (REPORT_PATH, host))
    report = json.load(open(report_file, encoding="utf-8"))

    manifest = load_manifest()
    records = check_design(manifest)
    adapted_root = check_adapted(records)

    print("== The design's files are the adapted ones")
    bad = []
    for record in report["files"]:
        if record["kind"] != "add":
            continue
        full = os.path.join(host, record["path"])
        if not os.path.isfile(full):
            bad.append("%s is missing" % record["path"])
        elif sha256_file(full) != record["sha256"]:
            bad.append("%s differs" % record["path"])
    check(not bad, "%d added file(s), each the one the plan wrote" % sum(1 for r in report["files"] if r["kind"] == "add"))
    for line in bad[:20]:
        print("        " + line)

    print("== The official files are the host's, apart from the composition points")
    edited = {r["path"] for r in report["files"] if r["kind"] == "edit"}
    installed = {r["path"] for r in report["files"]}
    foreign = host_state(host, installed)
    check(not foreign, "nothing outside the plan changed in the host")
    for status, path in foreign[:20]:
        print("        %s %s" % (status, path))

    print("== Each edited official file is exactly the plan's content")
    for path in sorted(edited):
        full = os.path.join(host, path)
        record = next(r for r in report["files"] if r["path"] == path)
        check(os.path.isfile(full) and sha256_file(full) == record["sha256"], "%s" % path)

    print("== The design is composed where the plan says")
    anchors, project_edits = load_composition()
    by_file = {}
    for anchor in anchors:
        by_file.setdefault(anchor["file"], []).append(anchor)
    for path, file_anchors in by_file.items():
        text = read_text(os.path.join(host, path))
        for anchor in file_anchors:
            if anchor["kind"] == "replace":
                ok = count(text, anchor["replacement"]) == anchor.get("count", 1) and count(
                    text, anchor["anchor"], skip_prefixed=True
                ) == 0
            else:
                ok = anchor["insert"] in text and count(text, anchor["anchor"], skip_prefixed=False) == anchor.get(
                    "count", 1
                )
            check(ok, "%s: %s" % (path, anchor["id"]))
    project = read_text(os.path.join(host, "Lily.xcodeproj/project.pbxproj"))
    for edit in project_edits:
        check(edit["insert"] in project, "project.pbxproj: %s" % edit["id"])

    print("== The host keeps its own theme and its own screens")
    theme = os.path.join(host, "App/Sources/Theme/Theme.swift")
    head = git(host, "show", "HEAD:App/Sources/Theme/Theme.swift")
    check(
        os.path.isfile(theme) and head.returncode == 0 and read_text(theme) == head.stdout,
        "the official Theme.swift is the host's own, byte for byte",
    )
    check(
        not os.path.exists(os.path.join(host, "App/Sources/LilyDesign/Theme/Theme.swift")),
        "the design's colours live under LilyDesign/, not over the official Theme",
    )

    print()
    if failures:
        print("verify-lily-design: %d check(s) failed" % len(failures))
        sys.exit(1)
    print("verify-lily-design: all checks passed")


def main():
    arguments = sys.argv[1:]
    command = "plan"
    host = None
    plan_out = None
    while arguments:
        argument = arguments.pop(0)
        if argument == "--host":
            host = arguments.pop(0)
        elif argument == "--plan-out":
            plan_out = arguments.pop(0)
        elif argument in ("plan", "apply", "verify", "uninstall"):
            command = argument
        elif argument in ("-h", "--help"):
            print(__doc__)
            return
        else:
            die("unknown argument %r" % argument)
    if not host:
        die("--host is required")
    host = os.path.abspath(host)
    if not os.path.isdir(host):
        die("%s is not a directory" % host)

    if command == "verify":
        verify(host)
        return
    if command == "uninstall":
        uninstall(host)
        return

    plan = build_plan(host)
    if plan_out:
        write_text(plan_out, json.dumps(plan, indent=2) + "\n")
        print("the plan is in %s; nothing was written in the host" % plan_out)
    else:
        print_plan(plan)
    if command == "apply":
        apply_plan(plan)


if __name__ == "__main__":
    main()
