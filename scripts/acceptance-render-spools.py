#!/usr/bin/env python3
"""Render the published consumer allowlist from the immutable release index."""

import json
import sys


families = [
    ("hqtjg", "codethread/kanban.spool", {"codethread/kanban": "."}, {}),
    ("7qeqm", "codethread/agent-harness.spool", {"ct.spools/agent-run": "agent-run", "ct.spools/delegation": "delegation", "ct.spools/bench": "bench"}, {}),
    ("c64re", "codethread/devflow.spool", {"codethread/devflow": ".", "codethread/devflow-kanban-adapter": "kanban-adapter"}, {}),
    ("r5hsa", "codethread/dresser.spool", {"ct.spools/dresser": "."}, {}),
    ("6ohul", "codethread/notebook.spool", {"ct.spools/notebook": "notebook", "ct.spools/notebook2": "notebook2", "ct.spools/review": "review"}, {}),
    ("yhtv9", "codethread/standup.spool", {"avh.spools/standup": "."}, {"ct.spools/notebook": "v6"}),
    ("4ea4v", "codethread/tidy.spool", {"mira.spools/tidy": "."}, {"ct.spools/review": "v6"}),
]


def clj_map(values):
    return "{" + " ".join(f'{key} "{value}"' for key, value in values.items()) + "}"


def main():
    with open(sys.argv[1], encoding="utf-8") as handle:
        releases = json.load(handle)["releases"]
    lines = [
        "{:spools",
        ' {millstrand.spools/batteries {:millstrand/source-root "spools/batteries"}',
        '  millstrand.spools/guild {:millstrand/source-root "spools/guild"}',
        '  millstrand.spools/workflow {:millstrand/source-root "spools/workflow"}',
    ]
    for key, family, roots, requires in families:
        release = releases[key]
        fields = [
            f':git/url "https://github.com/{release["repository"]}.git"',
            f':git/tag "{release["tag"]}"',
            f':git/sha "{release["peeled-sha"]}"',
            ':millstrand/min "v1"',
            f":roots {clj_map(roots)}",
        ]
        if requires:
            fields.append(f":requires {clj_map(requires)}")
        lines.append(f"  {family} {{{' '.join(fields)}}}")
    lines.append("}}")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
