"""Read the newest CHANGELOG.md section and tell the release workflows whether to publish it.

Writes RELEASE_NOTES.md and, in GitHub Actions, the outputs `version` and `released`. A section counts as released only
when its header has a date, as in `## [1.8.0-build-153] - 2026-12-14`. An `Unreleased` section is never published.
"""

import os
import re
import sys
from pathlib import Path

HEADER = re.compile(r"^## \[(?P<version>[^\]]+)\](?: - (?P<status>.+?))?[ \t]*$", re.MULTILINE)
VERSION = re.compile(r"\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?")
DATE = re.compile(r"\d{4}-\d{2}-\d{2}")


def release_info(changelog):
    """Return (version, released, notes) for the newest section, skipping an empty `## [Unreleased]` heading."""
    headers = list(HEADER.finditer(changelog))
    ends = [header.start() for header in headers[1:]] + [len(changelog)]
    for header, end in zip(headers, ends):
        notes = changelog[header.end():end].strip()
        if header["version"] == "Unreleased" and not notes:
            continue
        numbered = VERSION.fullmatch(header["version"]) is not None
        return header["version"], numbered and DATE.fullmatch(header["status"] or "") is not None, notes
    raise ValueError("No version found in CHANGELOG.md")


def main():
    try:
        version, released, notes = release_info(Path("CHANGELOG.md").read_text(encoding="utf-8"))
    except ValueError as error:
        print(f"::error::{error}")
        return 1
    Path("RELEASE_NOTES.md").write_text(notes + "\n", encoding="utf-8")
    print(f"Version: {version} ({'released' if released else 'unreleased'})")
    if output := os.environ.get("GITHUB_OUTPUT"):
        with open(output, "a", encoding="utf-8") as file:
            file.write(f"version={version}\nreleased={str(released).lower()}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
