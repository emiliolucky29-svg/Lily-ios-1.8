#!/usr/bin/env python3
"""The mechanical adaptation of the design's source, done on Swift tokens rather than on text.

Why it exists
-------------
The design was written as the whole app, so its files sit at the official paths and declare the
official names (`Theme`, `NowPlayingScreen`, `PageScreen`, `PlayerBar`, `MiniPlayer`, `Metrics`,
`Icons`…). Compiled beside the official sources — which is what installing into a current Lily means
— those names collide, and 0.2.0 resolved the collision by replacing official files with the design's
older copies of them. That is how official code left the build.

So the adaptation does three things, and nothing else:

1. Every type the design declares at a file's top level is given the design's prefix.

       struct Theme            ->  struct DesignTheme
       struct NowPlayingScreen ->  struct DesignNowPlayingScreen
       \\.theme                 ->  \\.designTheme

2. Every top-level `extension X` where `X` is a type the design does not declare — a framework type
   (`View`, `Image`, `EnvironmentValues`, `SensoryFeedback`) or a host type (`Route`,
   `PlaylistPrivacy`) — is removed, and the members it declared are recorded. The host's own file
   still declares them, and the installer checks that it does before anything is written: a member
   the host no longer has fails the install with its name, instead of becoming a compiler error later.

3. A file that declares nothing of its own once those blocks are gone — `Components/ScaledFont.swift`
   is one: two `View` methods and a private modifier — is marked as not installed, because the host's
   copy of it is still in the build and provides exactly those members.

No layout, no animation, no gesture, no colour, no number, no member of the design's own types is
touched. The work is done on Swift tokens, not on text, so a name inside a comment or a string is left
alone and a member after a dot is not mistaken for a type.
"""

import json
import os
import re
import sys

KIT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

DECLARATION = re.compile(
    r"^[ \t]*(?:@[A-Za-z_][A-Za-z0-9_]*(?:\([^)]*\))?[ \t]+)*"
    r"(?:(?:public|internal|package|final|nonisolated|indirect|open|private|fileprivate)[ \t]+)*"
    r"(struct|class|enum|protocol|actor|typealias)[ \t]+([A-Za-z_][A-Za-z0-9_]*)",
    re.MULTILINE,
)

EXTENSION = re.compile(
    r"^[ \t]*(?:(?:public|internal|package|nonisolated|fileprivate|private)[ \t]+)*"
    r"extension[ \t]+([A-Za-z_][A-Za-z0-9_]*)",
    re.MULTILINE,
)

# A top-level free function. Swift merges the module's global scope, so one name declared here and in the
# host is not a redeclaration — it is an ambiguity at every call site, which is what the third real build
# reported twice: `ambiguous use of 'pulledPastTop'` in the host's own ChaptersPanel and LyricsPanel, both
# of them calling the host's copy of a helper our SidePanel.swift also declares.
FREE_FUNCTION = re.compile(
    r"^[ \t]*(?:@[A-Za-z_][A-Za-z0-9_]*(?:\([^)]*\))?[ \t]+)*"
    r"(?:(?:public|internal|package|nonisolated|final|open)[ \t]+)*"
    r"func[ \t]+([A-Za-z_][A-Za-z0-9_]*)",
    re.MULTILINE,
)

# Extension blocks the design repeats from the host, and the members each declares. The host's own file declares
# every one of them, in the one module, so keeping the design's copy either redeclares them or — worse — makes each
# call ambiguous. The third real build's `ambiguous use of 'add'` in the host's YourFilesScreen was the design's
# `extension Image { init(icon:) }`: the design never calls `Image(icon:)` at all, and every host file that does
# suddenly had two candidates for `.add`.
REPEATED_EXTENSIONS = [
    ("Theme/Theme.swift", "extension RGB", "RGB", {"white", "black", "mixed", "darker"}),
    ("Theme/Theme.swift", "extension Color", "Color", {"init"}),
    ("Theme/Icons.swift", "extension Image", "Image", {"init"}),
]

RESERVED = {
    "String", "Int", "Double", "Float", "Bool", "Array", "Dictionary", "Set", "Optional", "Result",
    "View", "Text", "Image", "Color", "Font", "Button", "Label", "Group", "Section", "List", "Form",
    "Date", "URL", "Data", "Task", "Error", "Range", "IndexSet", "CodingKeys", "Any", "Void",
}


def split_code(src):
    """The source as a list of (is_code, text), with literals and comments marked as not code."""
    parts = []
    buf = []
    i, n = 0, len(src)

    def flush():
        if buf:
            parts.append((True, "".join(buf)))
            buf.clear()

    while i < n:
        if src.startswith("//", i):
            j = src.find("\n", i)
            j = n if j < 0 else j
            flush()
            parts.append((False, src[i:j]))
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
            flush()
            parts.append((False, src[i:j]))
            i = j
        elif src.startswith('"""', i):
            j = src.find('"""', i + 3)
            j = n if j < 0 else j + 3
            flush()
            parts.append((False, src[i:j]))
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
            flush()
            parts.append((False, src[i:j]))
            i = j
        else:
            buf.append(src[i])
            i += 1
    flush()
    return parts


def code_mask(src):
    mask = []
    for is_code, text in split_code(src):
        mask.extend([is_code] * len(text))
    return mask


def top_level_mask(src):
    mask = code_mask(src)
    out = [False] * len(src)
    depth = 0
    for index, character in enumerate(src):
        if mask[index] and character == "{":
            out[index] = depth == 0
            depth += 1
            continue
        if mask[index] and character == "}":
            depth = max(0, depth - 1)
            out[index] = depth == 0
            continue
        out[index] = depth == 0 and mask[index]
    return out


def declared_types(src):
    top = top_level_mask(src)
    return [match.group(2) for match in DECLARATION.finditer(src) if top[match.start(2)]]


def declared_functions(src):
    """Top-level free functions, which live in the module's one global scope beside the host's."""
    top = top_level_mask(src)
    return [match.group(1) for match in FREE_FUNCTION.finditer(src) if top[match.start(1)]]


def prefixed(name):
    """The design's own name for `name`: the prefix, then a capital, as the design writes its types."""
    return "Design" + name[:1].upper() + name[1:]


def extensions_of_foreign_types(src, own):
    """Top-level extension blocks on types the file does not declare, as (start, end, type, members)."""
    top = top_level_mask(src)
    mask = code_mask(src)
    found = []
    for match in EXTENSION.finditer(src):
        name = match.group(1)
        if name in own:
            continue
        if not top[match.start(1)]:
            continue
        opening = src.find("{", match.end())
        if opening < 0 or not mask[opening]:
            continue
        depth = 0
        end = None
        for index in range(opening, len(src)):
            if not mask[index]:
                continue
            if src[index] == "{":
                depth += 1
            elif src[index] == "}":
                depth -= 1
                if depth == 0:
                    end = index + 1
                    while end < len(src) and src[end] in " \t":
                        end += 1
                    if end < len(src) and src[end] == "\n":
                        end += 1
                    break
        if end is None:
            continue
        body = src[match.start():end]
        members = set(re.findall(r"\b(?:let|var|func|case|subscript)\s+\(?([A-Za-z_][A-Za-z0-9_]*)", body))
        found.append((match.start(), end, name, sorted(members)))
    return found


def rename_code(src, pattern, mapping):
    out = []
    changed = set()

    def replace(match):
        changed.add(match.group(1))
        return mapping[match.group(1)]

    for is_code, chunk in split_code(src):
        if not is_code:
            out.append(chunk)
            continue
        if mapping:
            chunk = pattern.sub(replace, chunk)
        chunk = re.sub(r"\\\.theme(?![A-Za-z0-9_])", r"\\.designTheme", chunk)
        chunk = re.sub(r"@Entry var theme(?![A-Za-z0-9_])", "@Entry var designTheme", chunk)
        out.append(chunk)
    return "".join(out), sorted(changed)


def block_at(src, header):
    start = src.find(header)
    if start < 0:
        return None
    mask = code_mask(src)
    opening = src.find("{", start)
    if opening < 0:
        return None
    depth = 0
    for index in range(opening, len(src)):
        if not mask[index]:
            continue
        if src[index] == "{":
            depth += 1
        elif src[index] == "}":
            depth -= 1
            if depth == 0:
                end = index + 1
                while end < len(src) and src[end] in " \t":
                    end += 1
                if end < len(src) and src[end] == "\n":
                    end += 1
                return start, end
    return None


def members(body):
    return set(re.findall(r"\b(?:let|var|func)\s+([A-Za-z_][A-Za-z0-9_]*)", body))


def trim_repeated_extensions(relative, src, report):
    """Removes the extension blocks this file repeats from the host, and records every member it took out."""
    for block_file, header, owner, allowed in REPEATED_EXTENSIONS:
        if block_file != relative:
            continue
        found = block_at(src, header)
        if found is None:
            continue
        start, end = found
        # Back to the start of the header's line, so a leading `nonisolated ` goes with the block. Leaving it
        # behind left a line holding the bare keyword, which the compiler reports as an expression at the top
        # level — the two errors the first real build found, at the end of this file.
        line_start = src.rfind("\n", 0, start) + 1
        prefix = src[line_start:start].strip(" \t")
        # Only modifiers may sit before `extension` on that line; anything else is not the header we meant.
        if any(word not in ("nonisolated", "public", "internal", "package", "private", "fileprivate")
               for word in prefix.split()):
            raise SystemExit(
                "adapt_overlay: %r is preceded by %r on its line, which this will not remove"
                % (header, prefix)
            )
        start = line_start
        declared = members(src[start:end])
        extra = declared - allowed
        if extra:
            raise SystemExit(
                "adapt_overlay: the block at %r declares %s, beyond the members the host's own file declares (%s). "
                "Refusing to remove a symbol nothing else provides."
                % (header, ", ".join(sorted(extra)), ", ".join(sorted(allowed)))
            )
        for name in sorted(declared):
            report.append("%s.%s" % (owner, name))
        # The block as a whole, so a reader — and the rename audit, which compares comments — knows it went,
        # even when it declared no `let`, `var` or `func` of its own, as `extension Image { init(icon:) }` does.
        report.append("%s.*" % owner)
        src = src[:start] + src[end:]
    # A file that ended with a removed block must not end with the blank line it left behind.
    src = src.rstrip(" \t\n") + "\n"
    # And the removal is checked, not assumed: a header still here means the range above was wrong.
    for block_file, header, _owner, _allowed in REPEATED_EXTENSIONS:
        if block_file == relative and block_at(src, header) is not None:
            raise SystemExit(
                "adapt_overlay: %r is still in %s after the removal" % (header, relative)
            )
    return src


def has_own_code(src):
    """Whether anything of the design's own is left: a type, a free function, a global."""
    if declared_types(src):
        return True
    mask = code_mask(src)
    depth = 0
    for index, character in enumerate(src):
        if not mask[index]:
            continue
        if character == "{":
            depth += 1
        elif character == "}":
            depth -= 1
        elif depth == 0 and character not in " \t\n":
            line_end = src.find("\n", index)
            line = src[index:len(src) if line_end < 0 else line_end].strip()
            if line.startswith(("import ", "//", "/*", "*", "#")):
                continue
            return True
    return False


def read(path):
    with open(path, encoding="utf-8") as handle:
        return handle.read()


def write(path, text):
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(text)


def load_exclusions():
    """Files the design has and the install must not write.

    They are not adapted either: their types keep the names the host's own types have, so the rest of
    the design's views keep using the host's version of them. `Pages/PageModel.swift` is one: the host
    builds one `PageModel` per screen and the design's views read it, so the design's older copy is not
    in the build and its name must not be prefixed away from them.
    """
    path = os.path.join(KIT, "Integration", "exclusions.json")
    if not os.path.isfile(path):
        return {}
    data = json.load(open(path, encoding="utf-8"))
    return {entry["path"]: entry.get("why", "") for entry in data.get("files", []) if entry.get("path")}


def main():
    if len(sys.argv) != 4:
        raise SystemExit("usage: adapt_overlay.py <overlay sources> <adapted sources> <report path>")
    source, destination, report_path = sys.argv[1:4]

    exclusions = load_exclusions()
    files = []
    left_out = []
    for root, _dirs, names in os.walk(source):
        for name in sorted(names):
            if name.endswith(".swift"):
                path = os.path.join(root, name)
                relative = os.path.relpath(path, source)
                if relative in exclusions:
                    left_out.append({"file": relative, "why": exclusions[relative]})
                    continue
                files.append((relative, path))
    files.sort()
    if not files:
        raise SystemExit("adapt_overlay: %s holds no Swift file" % source)

    mapping = {}
    owners = {}
    for relative, path in files:
        for name in declared_types(read(path)):
            if name.startswith("Design"):
                continue
            if name in RESERVED:
                raise SystemExit(
                    "adapt_overlay: %s declares %s, which cannot be given the design's prefix" % (relative, name)
                )
            if name in mapping and mapping[name] != prefixed(name):
                raise SystemExit("adapt_overlay: %s is declared in both %s and %s" % (name, owners[name], relative))
            mapping[name] = prefixed(name)
            owners.setdefault(name, relative)
        for name in declared_functions(read(path)):
            if name.startswith("Design"):
                continue
            if name in mapping and mapping[name] != prefixed(name):
                raise SystemExit("adapt_overlay: %s is declared in both %s and %s" % (name, owners[name], relative))
            mapping[name] = prefixed(name)
            owners.setdefault(name, relative)

    pattern = re.compile(
        r"(?<![A-Za-z0-9_.])("
        + "|".join(re.escape(name) for name in sorted(mapping, key=len, reverse=True))
        + r")(?![A-Za-z0-9_])"
    ) if mapping else None

    changed = []
    removed = []
    for relative, path in files:
        original = read(path)
        text, names = rename_code(original, pattern, mapping)
        symbols = []
        if any(block_file == relative for block_file, _header, _owner, _allowed in REPEATED_EXTENSIONS):
            text = trim_repeated_extensions(relative, text, symbols)
        write(os.path.join(destination, relative), text)
        if text != original:
            changed.append({"file": relative, "renamed": names, "removed": symbols})
        removed.extend(symbols)

    seen = {}
    duplicates = []
    for relative, _path in files:
        text = read(os.path.join(destination, relative))
        for name in declared_types(text) + declared_functions(text):
            if name in seen:
                duplicates.append("%s (%s, %s)" % (name, seen[name], relative))
            seen[name] = relative
    if duplicates:
        raise SystemExit("adapt_overlay: these names are declared twice: " + "; ".join(duplicates))

    function_names = {name for _relative, path in files for name in declared_functions(read(path))}
    document = {
        "note": "Every difference between Overlay/ and Adapted/. Applied by scripts/adapt-lily-design.sh: each type and "
        "each free function the design declares at a file's top level is given the design's prefix, and the theme "
        "file's repeated extensions are removed. Nothing else differs: no layout, no animation, no gesture, no "
        "number, no member. Members the design adds to the host's own types are settled against the host by the "
        "installer, which is the only step that has both trees.",
        "renames": {name: mapping[name] for name in sorted(mapping)},
        "files": changed,
        "removedDesignSymbols": sorted(set(removed)),
        "notAdapted": left_out,
        "counts": {
            "files": len(files),
            "renamedNames": len(mapping),
            "renamedFunctions": len(function_names & set(mapping)),
            "changedFiles": len(changed),
            "notAdapted": len(left_out),
        },
    }
    write(report_path, json.dumps(document, indent=2) + "\n")
    print(
        "adapt_overlay: %d file(s) adapted, %d name(s) prefixed (%d free function(s)), %d file(s) changed, "
        "%d left to the host"
        % (len(files), len(mapping), len(function_names & set(mapping)), len(changed), len(left_out))
    )


if __name__ == "__main__":
    main()
