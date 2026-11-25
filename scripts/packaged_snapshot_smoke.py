"""Replay saved NUT listings from an independent app built against the local package."""

import argparse
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile


ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="test this exact local package ZIP")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="moonnut-package-") as tmp:
        work = Path(tmp)
        archive = args.archive
        if archive is None:
            build = work / "pack"
            subprocess.run(
                ["moon", "package", "--frozen", "--target-dir", str(build)],
                cwd=ROOT, stdout=sys.stderr, check=True,
            )
            archive, = (build / "publish").glob("pangbit-moonnut-*.zip")
        sdk = work / "sdk"
        with zipfile.ZipFile(archive) as payload:
            payload.extractall(sdk)

        app = work / "app"
        app.mkdir()
        for name in ("moon.pkg", "main.mbt"):
            shutil.copyfile(sdk / "examples" / "power_events" / name, app / name)
        manifest = (sdk / "moon.mod").read_text()
        version, = re.findall(r'^version\s*=\s*"([^"]+)"', manifest, re.MULTILINE)
        async_dep, = re.findall(r'"(moonbitlang/async@[^"]+)"', manifest)
        (app / "moon.mod").write_text(
            'name = "local/power-events"\nversion = "0.1.0"\npreferred_target = "native"\n'
            f'import {{ "pangbit/moonnut@{version}", "{async_dep}" }}\n'
        )
        # Keep the downstream build frozen while resolving MoonNUT only from the ZIP.
        dep = Path(".mooncakes/moonbitlang/async")
        shutil.copytree(ROOT / dep, work / dep)
        subprocess.run(["moon", "work", "init", "sdk", "app"], cwd=work, stdout=sys.stderr, check=True)

        frames = (
            ("OL CHRG", ""),
            ("OB", "ONBATT\n"),
            ("OB LB", "LOWBATT\n"),
            ("OB LB", ""),
            ("OL CHRG", "ONLINE\n"),
        )
        files = []
        expected = ""
        for index, (status, added) in enumerate(frames, 1):
            name = f"sample-{index}.txt"
            (app / name).write_text(f"ups.status: {status}\n")
            files.append(name)
            expected += added
            result = subprocess.run(
                ["moon", "run", "--frozen", "--target", "native", ".", "--", "--snapshots", *files],
                cwd=app, stdout=subprocess.PIPE, text=True, check=True,
            )
            if result.stdout != expected:
                raise SystemExit(
                    f"Snapshot {index} ({status}): expected {expected!r}, got {result.stdout!r}"
                )
        print(result.stdout, end="")


if __name__ == "__main__":
    main()
