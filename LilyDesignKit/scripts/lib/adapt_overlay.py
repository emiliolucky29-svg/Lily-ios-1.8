#!/usr/bin/env python3
"""The mechanical adaptation of the design's source, done on Swift tokens rather than on text.

Why it exists
-------------
The design was written as a replacement for the whole app, so its types carry the names the
official files carry (`Theme`, `NowPlayingScreen`, `PlayerBar`, `PageScreen`, `TrackRow`, `Metrics`,
`Icons`…). Compiled beside the official sources — which is what installing into a current Lily
means — those names collide, and the 0.2.0 kit resolved the collision by replacing the official
files, which is how official code quietly left the build.

So every type the design declares at the top level of a file is given the design's own prefix:

    struct Theme             ->  struct DesignTheme
    struct NowPlayingScreen  ->  struct DesignNowPlayingScreen
    \\.theme                  ->  \\.designTheme

and nothing else changes. No layout, no animation, no gesture, no colour, no number, no member.
A name is a name. The official types keep their names and their files, untouched.

Why tokens and not a substitution
---------------------------------
`Theme` is also a word in comments, in strings and in the names of the design's own properties.
A search-and-replace would rewrite those too. So the code is separated from literals and comments
first, and only code is renamed. A name after a dot is a member, not a type, and is left alone.

What it removes, and why it may
-------------------------------
The design's copy of the theme file repeats two extensions the official `Theme.swift` already
declares in the same module (`RGB.white`/`.black`/`.mixed`/`.darker`, and `Color.init(rgb:)`). They
are removed by naming the members they declare, and the script refuses to remove a block that
declares anything beyond the members the official file has, rather than cutting a file's tail.
"""

import json
import os
import re
import sys

# What a top-level declaration looks like: attributes, modifiers, then the keyword and the name.
DECLARATION = re.compile(
    r"^[ \t]*(?:@[A-Za-z_][A-Za-z0-9_]*(?:\([^)]*\))?[ \t]+)*"
    r"(?:(?:public|internal|package|final|nonisolated|indirect|open)[ \t]+)*"
    r"(struct|class|enum|protocol|actor|typealias)[ \t]+([A-Za-z_][A-Za-z0-9_]*)",
    re.MULTILINE,
)

# Members the official Theme.swift also declares, per block the design's copy repeats.
REPEATED_EXTENSIONS = [
    ("extension RGB", "RGB", {"white", "black", "mixed", "darker"}),
    ("extension Color", "Color", {"init"}),
]

# Names a prefix would make meaningless, or that belong to the standard library.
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
                if src[j] == '"':
                    j += 1
                    break
                if src[j] == "\n":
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
    """One flag per character: True where it is code rather than literal or comment."""
    mask = []
    for is_code, text in split_code(src):
        mask.extend([is_code] * len(text))
    return mask


def top_level_mask(src):
    """A flag per character: True where it is code and the brace depth there is zero."""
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
    """Every type the file declares at its own top level, in source order."""
    top = top_level_mask(src)
    names = []
    for match in DECLARATION.finditer(src):
        if top[match.start(2)]:
            names.append(match.group(2))
    return names


def rename_code(src, pattern, mapping):
    """The design's names, applied to code only, and never to a member after a dot."""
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
    """The extent of the brace-delimited block starting at `header`, as (start, end) or None."""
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
    """The names a block declares, as written after `let`, `var` or `func`."""
    return set(re.findall(r"\b(?:let|var|func)\s+([A-Za-z_][A-Za-z0-9_]*)", body))


def trim_repeated_extensions(src, report):
    """Removes the extensions the official Theme.swift also declares, naming each symbol it removes."""
    for header, owner, allowed in REPEATED_EXTENSIONS:
        found = block_at(src, header)
        if found is None:
            continue
        start, end = found
        declared = members(src[start:end])
        extra = declared - allowed
        if extra:
            raise SystemExit(
                "adapt_overlay: the block at %r declares %s, beyond the members the official Theme.swift also "
                "declares (%s). Refusing to remove a symbol nothing else provides."
                % (header, ", ".join(sorted(extra)), ", ".join(sorted(allowed)))
            )
        for name in sorted(declared):
            report.append("%s.%s" % (owner, name))
        src = src[:start] + src[end:]
    return src


def read(path):
    with open(path, encoding="utf-8") as handle:
        return handle.read()


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(text)


def main():
    if len(sys.argv) != 4:
        raise SystemExit("usage: adapt_overlay.py <overlay sources> <adapted sources> <report path>")
    source, destination, report_path = sys.argv[1:4]

    files = []
    for root, _dirs, names in os.walk(source):
        for name in sorted(names):
            if name.endswith(".swift"):
                path = os.path.join(root, name)
                files.append((os.path.relpath(path, source), path))
    files.sort()
    if not files:
        raise SystemExit("adapt_overlay: %s holds no Swift file" % source)

    # One pass to learn what the design declares, so every file is renamed with the same map.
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
            if name in mapping and mapping[name] != "Design" + name:
                raise SystemExit(
                    "adapt_overlay: %s is declared in both %s and %s" % (name, owners[name], relative)
                )
            mapping[name] = "Design" + name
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
        if relative == os.path.join("Theme", "Theme.swift"):
            text = trim_repeated_extensions(text, symbols)
        write(os.path.join(destination, relative), text)
        if text != original:
            changed.append({"file": relative, "renamed": names, "removed": symbols})
        removed.extend(symbols)

    # A name declared twice in the adapted tree is a compile error in the host module, so it is caught here.
    seen = {}
    duplicates = []
    for relative, _path in files:
        for name in declared_types(read(os.path.join(destination, relative))):
            if name in seen:
                duplicates.append("%s (%s, %s)" % (name, seen[name], relative))
            seen[name] = relative
    if duplicates:
        raise SystemExit("adapt_overlay: these names are declared twice: " + "; ".join(duplicates))

    document = {
        "note": "Every difference between Overlay/ and Adapted/. Applied by scripts/adapt-lily-design.sh: each type "
        "the design declares at a file's top level is given the design's prefix, and the theme file's repeated "
        "extensions are removed. Nothing else differs: no layout, no animation, no gesture, no number, no member.",
        "renames": {name: mapping[name] for name in sorted(mapping)},
        "files": changed,
        "removedDesignSymbols": sorted(set(removed)),
        "counts": {"files": len(files), "renamedTypes": len(mapping), "changedFiles": len(changed)},
    }
    write(report_path, json.dumps(document, indent=2) + "\n")
    print(
        "adapt_overlay: %d file(s), %d type(s) given the design's prefix, %d file(s) changed, %d symbol(s) removed"
        % (len(files), len(mapping), len(changed), len(set(removed)))
    )


if __name__ == "__main__":
    main()
