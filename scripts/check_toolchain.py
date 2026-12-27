#!/usr/bin/env python3
"""Reject mixed or drifting tools in the pinned release build."""
import argparse
import subprocess


RELEASE = ("v1.0.0-rc3+59b6157b9", "0.1.20261218")
RC2 = ("v1.0.0-rc2+ca74ebe6d", "0.1.20261207")


def output(*command):
    result = subprocess.run(command, capture_output=True, text=True, check=True)
    return (result.stdout + result.stderr).strip()


def main():
    parser = argparse.ArgumentParser()
    baseline = parser.add_mutually_exclusive_group()
    baseline.add_argument("--rc3", action="store_true", help="Check the RC3 release build (default)")
    baseline.add_argument("--rc2", action="store_true", help="Check the RC2 compatibility build")
    compiler, tools = RC2 if parser.parse_args().rc2 else RELEASE
    versions = output("moon", "version", "--all")
    print(versions)
    actual = {}
    for line in versions.splitlines():
        parts = line.split()
        if len(parts) >= 2:
            actual[parts[0]] = parts[1]
    for tool, expected in (("moon", tools), ("moonc", compiler), ("moonrun", tools)):
        if actual.get(tool) != expected:
            raise SystemExit(f"Expected {tool} {expected}, got {actual.get(tool)!r}")
    # A different executable on PATH can disagree with moon's selected root.
    if output("moonc", "-v").split()[:1] != [compiler]:
        raise SystemExit("moonc on PATH does not match the pinned compiler")
    if output("moonrun", "--version").split()[:2] != ["moonrun", tools]:
        raise SystemExit("moonrun on PATH does not match the pinned runtime")


if __name__ == "__main__":
    main()
