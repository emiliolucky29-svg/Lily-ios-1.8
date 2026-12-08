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
import re
import shutil
import subprocess
import sys
import tempfile

KIT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
REPORT_PATH = ".lilydesign/install-report.json"
PLAN_VERSION = 2
# The prefix scripts/adapt-lily-design.sh gives every type the design declares, so an occurrence of a
# host call already preceded by it is the design's, not the host's.
DESIGN_PREFIX = "Design"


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
        if not isinstance(destination, str) or not destination.startswith("Overlay/App/Sources/"):
            die("%r is not under Overlay/App/Sources/" % destination)
        # Paths from here on are relative to App/Sources, which is where the design's tree, the adapted
        # tree and the host's own tree all start.
        relative = destination[len("Overlay/App/Sources/"):]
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
    """The adapted tree must hold exactly the design's paths the install may write, and nothing else."""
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
    report_path = os.path.join(KIT, "docs", "adaptation-report.json")
    if not os.path.isfile(report_path):
        die("docs/adaptation-report.json is missing: run scripts/adapt-lily-design.sh")
    try:
        report = json.load(open(report_path, encoding="utf-8"))
    except json.JSONDecodeError as error:
        die("docs/adaptation-report.json is not valid JSON: %s" % error)
    return root, report


def load_exclusions():
    """Files the design has but the install must not write, each with its reason."""
    path = os.path.join(KIT, "Integration", "exclusions.json")
    if not os.path.isfile(path):
        return {}
    try:
        data = json.load(open(path, encoding="utf-8"))
    except json.JSONDecodeError as error:
        die("Integration/exclusions.json is not valid JSON: %s" % error)
    exclusions = {}
    for entry in data.get("files", []):
        if not isinstance(entry, dict) or not isinstance(entry.get("path"), str):
            die("Integration/exclusions.json has an entry without a path")
        if not entry.get("why"):
            die("Integration/exclusions.json excludes %s without saying why" % entry["path"])
        exclusions[entry["path"]] = entry["why"]
    return exclusions


def host_declares(host, name):
    """Whether the host declares this member anywhere, in the app or in the packages it compiles."""
    if name not in _HOST_NAMES:
        _HOST_NAMES[name] = _scan_host(host, name)
    return _HOST_NAMES[name]


_HOST_NAMES = {}


def _scan_host(host, name):
    pattern = re.compile(r"\b(?:let|var|func|case|struct|class|enum|protocol|actor|typealias)\s+\(?" + re.escape(name) + r"\b")
    for root in ("App/Sources", "Packages/YTMKit/Sources", "Widget"):
        path = os.path.join(host, root)
        if not os.path.isdir(path):
            continue
        for base, _dirs, names in os.walk(path):
            for file in names:
                if not file.endswith(".swift"):
                    continue
                try:
                    text = read_text(os.path.join(base, file))
                except UnicodeDecodeError:
                    continue
                if pattern.search(text):
                    return True
    return False


# ---------------------------------------------------------------- the host's own types


def _mask(text):
    """One flag per character: True where it is code rather than literal or comment."""
    mask = []
    i, n = 0, len(text)
    while i < n:
        if text.startswith("//", i):
            j = text.find("\n", i)
            j = n if j < 0 else j
            mask.extend([False] * (j - i))
            i = j
        elif text.startswith("/*", i):
            depth, j = 1, i + 2
            while j < n and depth:
                if text.startswith("/*", j):
                    depth, j = depth + 1, j + 2
                elif text.startswith("*/", j):
                    depth, j = depth - 1, j + 2
                else:
                    j += 1
            mask.extend([False] * (j - i))
            i = j
        elif text.startswith('"""', i):
            j = text.find('"""', i + 3)
            j = n if j < 0 else j + 3
            mask.extend([False] * (j - i))
            i = j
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
            mask.extend([False] * (j - i))
            i = j
        else:
            mask.append(True)
            i += 1
    return mask


def _depths(text):
    """The brace depth of every character, counting code only."""
    mask = _mask(text)
    depths = [0] * len(text)
    depth = 0
    for index, character in enumerate(text):
        if not mask[index]:
            depths[index] = depth
            continue
        if character == "}":
            depth = max(0, depth - 1)
        depths[index] = depth
        if character == "{":
            depth += 1
    return depths, mask


MEMBER_START = re.compile(
    r"^[ \t]*(?:@[A-Za-z_][A-Za-z0-9_]*(?:\([^)]*\))?[ \t]+)*"
    r"(?:(?:public|internal|private|fileprivate|static|class|nonisolated|mutating|override|final)[ \t]+)*"
    r"(?:let|var|func|case|subscript)[ \t]+\(?([A-Za-z_][A-Za-z0-9_]*)",
    re.MULTILINE,
)

# A type the file declares itself, with the attributes and modifiers Swift puts before it: `@Observable
# final class`, `private struct`, `nonisolated enum`. A file's own declarations are what make it worth
# installing; a file whose every member belongs to a type the host owns is not.
OWN_TYPE = re.compile(
    r"^[ \t]*(?:@[A-Za-z_][A-Za-z0-9_]*(?:\([^)]*\))?[ \t]+)*"
    r"(?:(?:public|internal|package|private|fileprivate|final|nonisolated|indirect|open)[ \t]+)*"
    r"(?:struct|class|enum|protocol|actor|typealias)[ \t]+([A-Za-z_][A-Za-z0-9_]*)",
    re.MULTILINE,
)


def declared_types(text):
    """Every type the file declares at its own top level, with its attributes and modifiers allowed for."""
    depths, _mask = _depths(text)
    names = set()
    for match in OWN_TYPE.finditer(text):
        if depths[match.start(1)] == 0:
            names.add(match.group(1))
    return names


def resolve_host_members(text, own_types, host):
    """Drops the members a file adds to the host's own types that the host already declares.

    The design was the whole app, so its files carry extensions on the framework's types (`View`,
    `Image`, `EnvironmentValues`) and on the host's (`Route`, `PlaylistPrivacy`). Compiled beside the
    host's own files, a member declared twice is a compile error, and a member the host lacks is
    something the design genuinely adds. This decides which is which, member by member, against the
    host as it is now.

    Returns (text, dropped, kept, empty).
    """
    depths, mask = _depths(text)
    blocks = []
    for match in re.finditer(r"^[ \t]*(?:(?:public|internal|fileprivate|private|nonisolated)[ \t]+)*extension[ \t]+([A-Za-z_][A-Za-z0-9_]*)", text, re.MULTILINE):
        name = match.group(1)
        if name in own_types:
            continue
        if depths[match.start()] != 0:
            continue
        opening = text.find("{", match.end())
        if opening < 0 or not mask[opening]:
            continue
        depth = 0
        end = None
        for index in range(opening, len(text)):
            if not mask[index]:
                continue
            if text[index] == "{":
                depth += 1
            elif text[index] == "}":
                depth -= 1
                if depth == 0:
                    end = index + 1
                    while end < len(text) and text[end] in " \t":
                        end += 1
                    if end < len(text) and text[end] == "\n":
                        end += 1
                    break
        if end is None:
            continue
        blocks.append((match.start(), end, name, opening))

    dropped = []
    kept = []
    cuts = []
    for start, end, name, opening in blocks:
        body = text[opening:end]
        body_depths, body_mask = _depths(body)
        # Each member of the block begins on its own line at the block's depth, one level in.
        starts = []
        for match in MEMBER_START.finditer(body):
            if body_depths[match.start(1)] != 1:
                continue
            starts.append((match.start(), match.group(1)))
        if not starts:
            continue
        members = []
        for position, (offset, member_name) in enumerate(starts):
            finish = starts[position + 1][0] if position + 1 < len(starts) else len(body)
            # Back off to the line the member starts on, keeping its attributes and doc comment out of the cut.
            line_start = body.rfind("\n", 0, offset) + 1
            members.append((line_start, finish, member_name))
        remove = [(line_start, finish) for line_start, finish, member_name in members if host_declares(host, member_name)]
        for line_start, finish, member_name in members:
            (dropped if host_declares(host, member_name) else kept).append("%s.%s" % (name, member_name))
        if len(remove) == len(members):
            cuts.append((start, end))
        elif remove:
            for line_start, finish in remove:
                cuts.append((opening + line_start, opening + finish))

    for start, end in sorted(cuts, reverse=True):
        text = text[:start] + text[end:]
    text = re.sub(r"\n{3,}", "\n\n", text)
    # A file is worth installing when it declares a type of its own, or when it adds a member to one of
    # the host's types that the host does not have. Only a file with neither is left to the host's own
    # copy: anything else would either lose the design's code or declare the same member twice.
    empty = not own_types and not kept
    return text, dropped, kept, empty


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


def load_profiles(host_commit):
    """The profile edits that apply to this host: `default`, and any keyed by its commit."""
    path = os.path.join(KIT, "Integration", "profiles.json")
    if not os.path.isfile(path):
        return []
    try:
        data = json.load(open(path, encoding="utf-8"))
    except json.JSONDecodeError as error:
        die("Integration/profiles.json is not valid JSON: %s" % error)
    chosen = []
    for entry in data.get("profiles", []):
        if not isinstance(entry, dict):
            die("Integration/profiles.json has an entry that is not an object")
        for key in ("host", "file", "find", "replace", "why"):
            if not isinstance(entry.get(key), str) or not entry.get(key):
                die("Integration/profiles.json has an entry without %r" % key)
        host_key = entry["host"]
        if host_key == "default" or host_commit.startswith(host_key):
            chosen.append(entry)
    return chosen


def apply_profile(text, relative, profiles, applied):
    """The design's file with every profile edit that names it applied, in the order they are written."""
    for entry in profiles:
        if entry["file"] != relative:
            continue
        found = count(text, entry["find"])
        expected = entry.get("count", 1)
        if found != expected:
            die(
                "%s has %d of the text a profile replaces, and the kit expects %d. Either the host moved again, or the "
                "profile no longer applies: read Integration/profiles.json (%r)."
                % (relative, found, expected, entry["why"][:80])
            )
        text = text.replace(entry["find"], entry["replace"])
        applied.append({"file": relative, "host": entry["host"], "why": entry["why"]})
    return text


def install_path(relative):
    """Where a design file goes, under the design's own directory and with the design's own file name.

    The directory keeps the host's tree untouched. The file's base name matters too: Swift writes one
    `.stringsdata` per source file, named after it, so two files of the same base name in one target make
    Xcode fail with "Multiple commands produce …". The design's files keep the host's names — `ArtworkView`,
    `Theme`, `NowPlayingScreen` — so the file is prefixed as well, which is the same mechanical rename the
    types already get, applied to the name of the file that holds them.
    """
    folder, _, name = relative.rpartition("/")
    stem, dot, extension = name.rpartition(".")
    prefixed = DESIGN_PREFIX + stem + dot + extension
    return "App/Sources/LilyDesign/" + (folder + "/" if folder else "") + prefixed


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


def replace_unprefixed(text, literal, replacement):
    """Every occurrence of `literal` that the design's own prefix does not already precede."""
    out = []
    index = 0
    while True:
        found = text.find(literal, index)
        if found < 0:
            out.append(text[index:])
            return "".join(out)
        out.append(text[index:found])
        if text[max(0, found - len(DESIGN_PREFIX)):found] == DESIGN_PREFIX:
            out.append(literal)
        else:
            out.append(replacement)
        index = found + len(literal)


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
        return replace_unprefixed(text, literal, anchor["replacement"])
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
    exclusions = load_exclusions()
    # The design's files, each checked against the manifest. The ones the install must not write are
    # left out of the adapted tree too, so their names stay the host's.
    records = [(relative, digest) for relative, digest in check_design(manifest) if relative not in exclusions]
    adapted_root, adaptation = check_adapted(records)
    anchors, project_edits = load_composition()

    not_installed = {entry["file"]: entry["why"] for entry in adaptation.get("notAdapted", [])}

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
            "notInstalled": [{"path": path, "why": why} for path, why in not_installed.items()],
            "hostMembersSettled": [],
            "profiles": [],
            "counts": {"added": 0, "edited": 0, "replaced": 0, "notInstalled": len(not_installed)},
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
    left_out = []
    settled = []
    profiled = []
    profiles = load_profiles(host_commit)

    # Every type the design declares, across the whole adapted tree, so an extension on one of the design's own
    # types is never mistaken for an extension on the host's. It was per file until the build said otherwise:
    # `extension AlbumColour` lives in AlbumAppearance.swift and `struct AlbumColour` in AlbumPalette.swift, so the
    # block looked foreign and its `color` — a member the host happens to declare somewhere too — was dropped.
    design_types = set()
    for relative, _digest in records:
        if relative in not_installed or relative in exclusions:
            continue
        design_types |= set(declared_types(read_text(os.path.join(adapted_root, relative))))

    for relative, _digest in records:
        if relative in not_installed:
            left_out.append({"path": relative, "why": not_installed[relative]})
            continue
        if relative in exclusions:
            left_out.append({"path": relative, "why": exclusions[relative]})
            continue
        # Every type the design declares is prefixed and every design file that declares one is installed:
        # a design file left out because the host has an identical copy would leave the design's other files
        # referring to a Design… type that nothing declares.
        text = read_text(os.path.join(adapted_root, relative))
        resolved, dropped, kept, empty = resolve_host_members(text, design_types, host)
        if dropped or kept:
            settled.append({"file": relative, "dropped": dropped, "kept": kept})
        # A profile edit is a version-specific correction, applied after the mechanical adaptation and
        # recorded with the reason it exists, so the ZIP carries it and the report names it.
        resolved = apply_profile(resolved, relative, profiles, profiled)
        if empty:
            left_out.append(
                {
                    "path": relative,
                    "why": "every member it declares belongs to a type the host owns and the host still declares it; "
                    "installing it would declare the same member twice. The host's own file is in the build.",
                }
            )
            continue
        # The design's own directory: no path of the host's is written, so no official file can be displaced by a
        # file that happens to share its name.
        target = install_path(relative)
        if os.path.exists(os.path.join(host, target)):
            collisions.append(target)
            continue
        data = resolved.encode("utf-8")
        operations.append(
            {
                "op": "add",
                "path": target,
                "source": "Adapted/App/Sources/" + relative,
                "content": resolved,
                "sha256": sha256_bytes(data),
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
        "notInstalled": left_out,
        "hostMembersSettled": settled,
        "profiles": profiled,
        "counts": {
            "added": sum(1 for o in operations if o["op"] == "add"),
            "edited": sum(1 for o in operations if o["op"] == "edit"),
            "replaced": 0,
            "notInstalled": len(left_out),
        },
        "alreadyInstalled": False,
    }

    return plan


def print_plan(plan):
    print("== The plan for %s at %s" % (plan["host"], plan["hostCommit"][:12]))
    for operation in plan["operations"]:
        print("  %-5s %-44s %s" % (operation["op"], operation["path"], operation.get("anchor", "")))
    print(
        "%d added, %d official file(s) edited, %d replaced, %d of the design's files left to the host"
        % (
            plan["counts"]["added"],
            plan["counts"]["edited"],
            plan["counts"]["replaced"],
            plan["counts"]["notInstalled"],
        )
    )
    for entry in plan["notInstalled"]:
        print("  left to the host: %s" % entry["path"])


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
                if operation.get("content") is not None:
                    data = operation["content"].encode("utf-8")
                else:
                    data = open(os.path.join(KIT, operation["source"]), "rb").read()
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
        "notInstalled": plan.get("notInstalled", []),
        "hostMembersSettled": plan.get("hostMembersSettled", []),
        "profiles": plan.get("profiles", []),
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
    exclusions = load_exclusions()
    records = [(relative, digest) for relative, digest in check_design(manifest) if relative not in exclusions]
    _adapted_root, adaptation = check_adapted(records)
    # The design's files whose own content the install writes: the rest are the host's, or declared by
    # the host's types, and must not be in the build a second time.
    written = {record["path"] for record in report["files"] if record["kind"] == "add"}
    for record in report.get("notInstalled", []):
        check(
            not os.path.exists(os.path.join(host, install_path(record["path"]))),
            "%s is not in the build, as the plan said" % record["path"],
        )
    for entry in adaptation.get("notAdapted", []):
        check(
            not os.path.exists(os.path.join(host, install_path(entry["file"]))),
            "%s is not in the build: %s" % (entry["file"], entry["why"][:60]),
        )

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
    designTheme = os.path.join(host, "App/Sources/LilyDesign/Theme/Theme.swift")
    check(
        not os.path.isfile(designTheme) or "struct DesignTheme" in read_text(designTheme),
        "the design's colours are DesignTheme, in their own file under LilyDesign/",
    )

    print("== Nothing was deleted, and the design's own copies are not in the build")
    removed = [status + " " + path for status, path in host_state(host, set()) if status.strip() == "D"]
    check(not removed, "no file of the host's was deleted")
    for line in removed[:10]:
        print("        " + line)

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
    if plan_out:
        # A dry run writes nothing in the host, so its plan cannot go there either: an output path inside
        # the checkout would be a file the run created, which is what a dry run must not do.
        plan_out = os.path.abspath(plan_out)
        if plan_out == host or plan_out.startswith(host + os.sep):
            die("--plan-out must be outside the host: a dry run writes nothing there")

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
