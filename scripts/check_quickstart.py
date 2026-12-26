#!/usr/bin/env python3
"""Run the README's test-only example against this checkout, not the registry."""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]


def main():
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    intro = readme.split("## 安装与快速开始\n")[1].split("\n## ")[0]
    blocks = re.findall(r"^```(\w*)\n(.*?)^```$", intro, re.MULTILINE | re.DOTALL)
    if [lang for lang, _ in blocks] != ["", "sh", "text", "moonbit", "sh"]:
        raise SystemExit("Expected module, install, imports, test and run blocks in README")
    module, install, imports, test, command = (body for _, body in blocks)
    manifest = (ROOT / "moon.mod").read_text(encoding="utf-8")
    fields = dict(re.findall(r'^(name|version) = "([^"]+)"$', manifest, re.MULTILINE))
    dependency = f"{fields['name']}@{fields['version']}"
    if install.strip() != f"moon add {dependency}":
        raise SystemExit("README dependency must match moon.mod")
    args = ["moon", "test", ".", "--target", "wasm-gc", "--deny-warn"]
    if command.split() != args:
        raise SystemExit("README must run the strict quickstart test")

    with tempfile.TemporaryDirectory() as tmp:
        lib = Path(tmp) / "lib"
        client = Path(tmp) / "client"
        client.mkdir()
        shutil.copytree(ROOT / "src", lib / "src")
        shutil.copyfile(ROOT / "moon.mod", lib / "moon.mod")
        # Replace only the network install. No production file may mask an unused import.
        (client / "moon.work").write_text('members = [".", "../lib"]\n', encoding="utf-8")
        (client / "moon.mod").write_text(
            module + f'import {{\n  "{dependency}",\n}}\n', encoding="utf-8"
        )
        (client / "moon.pkg").write_text(imports, encoding="utf-8")
        (client / "quickstart_wbtest.mbt").write_text(test, encoding="utf-8")
        result = subprocess.run(
            args, cwd=client, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, encoding="utf-8",
        )
        print(result.stdout, end="")
        if result.returncode or "Total tests: 1, passed: 1, failed: 0" not in result.stdout:
            raise SystemExit("Expected exactly one passing README test")


if __name__ == "__main__":
    main()
