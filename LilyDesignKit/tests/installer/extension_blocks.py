#!/usr/bin/env python3
"""Every extension on a type the design declares is installed, and its body is the design's, not a lookalike.

The installer settles extension blocks member by member against the host, so a block can be kept and still lose a
member, or be kept with a member that differs. This compares each one *by body*: every `extension Design…` in the
adapted tree must be in the installed file with exactly the same text, whitespace collapsed.

What it covers, in one rule rather than one check per shape: types declared in another file than their extension,
nested types (`extension DesignLyricsPrediction.Word`), private and fileprivate extensions, generic constraints,
initialisers, computed properties, protocol conformances and free functions, because it is the body that is compared.

Usage: extension_blocks.py <adapted sources> <installed sources>

Exit status is 1 with the file and the type named for each block that is missing or differs.
"""

import os
import sys


def blocks(text):
    """Every `extension Name { … }` in the text, as (name, whitespace-collapsed body)."""
    found = []
    index = 0
    while True:
        start = text.find("extension ", index)
        if start < 0:
            return found
        name_start = start + len("extension ")
        name_end = name_start
        while name_end < len(text) and (text[name_end].isalnum() or text[name_end] in "_."):
            name_end += 1
        name = text[name_start:name_end]
        opening = text.find("{", name_end)
        if opening < 0:
            return found
        depth = 0
        end = None
        for at in range(opening, len(text)):
            if text[at] == "{":
                depth += 1
            elif text[at] == "}":
                depth -= 1
                if depth == 0:
                    end = at + 1
                    break
        if end is None:
            return found
        found.append((name, " ".join(text[start:end].split())))
        index = end


def install_path(relative):
    """The same mapping the installer uses: the design's directory, and the design's file name."""
    folder, _, name = relative.rpartition("/")
    stem, dot, extension = name.rpartition(".")
    prefixed = "Design" + stem + dot + extension
    return folder + "/" + prefixed if folder else prefixed


def main():
    if len(sys.argv) != 3:
        raise SystemExit("usage: extension_blocks.py <adapted sources> <installed sources>")
    adapted, installed = sys.argv[1:3]
    problems = []
    checked = 0
    for root, _directories, names in os.walk(adapted):
        for name in sorted(names):
            if not name.endswith(".swift"):
                continue
            source = os.path.join(root, name)
            relative = os.path.relpath(source, adapted)
            for type_name, body in blocks(open(source, encoding="utf-8").read()):
                # Only the design's own types: a block on a host type is settled against the host on purpose.
                if not type_name.startswith("Design"):
                    continue
                checked += 1
                target = os.path.join(installed, install_path(relative))
                if not os.path.isfile(target):
                    problems.append("%s: extension %s is in a file that is not installed" % (relative, type_name))
                    continue
                theirs = blocks(open(target, encoding="utf-8").read())
                matching = [theirs_body for theirs_name, theirs_body in theirs if theirs_name == type_name]
                if not matching:
                    problems.append("%s: extension %s was lost" % (relative, type_name))
                elif body not in matching:
                    problems.append("%s: extension %s differs from the design's" % (relative, type_name))
    if problems:
        print("extension_blocks: %d problem(s) in %d extension(s)" % (len(problems), checked))
        for line in problems:
            print("  " + line)
        sys.exit(1)
    print(
        "extension_blocks: %d extension(s) on the design's own types, each installed with the design's body"
        % checked
    )


if __name__ == "__main__":
    main()
