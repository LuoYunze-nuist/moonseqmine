#!/usr/bin/env python3
"""Reject mixed or drifting tools in the pinned release build."""
import subprocess


COMPILER = "v1.0.0-rc2+ca74ebe6d"
TOOLS = "0.1.20261207"


def output(*command):
    result = subprocess.run(command, capture_output=True, text=True, check=True)
    return (result.stdout + result.stderr).strip()


def main():
    versions = output("moon", "version", "--all")
    print(versions)
    actual = {}
    for line in versions.splitlines():
        parts = line.split()
        if len(parts) >= 2:
            actual[parts[0]] = parts[1]
    for tool, expected in (("moon", TOOLS), ("moonc", COMPILER), ("moonrun", TOOLS)):
        if actual.get(tool) != expected:
            raise SystemExit(f"Expected {tool} {expected}, got {actual.get(tool)!r}")
    # A different executable on PATH can disagree with moon's selected root.
    if output("moonc", "-v").split()[:1] != [COMPILER]:
        raise SystemExit("moonc on PATH does not match the pinned compiler")
    if output("moonrun", "--version").split()[:2] != ["moonrun", TOOLS]:
        raise SystemExit("moonrun on PATH does not match the pinned runtime")


if __name__ == "__main__":
    main()
