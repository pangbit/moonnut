"""Run the native checks and three read-only user scenarios on Linux."""

from pathlib import Path
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]


def run(*args):
    subprocess.run(args, cwd=ROOT, check=True)


def main():
    run("moon", "check", "--target", "native")
    run("moon", "build", "--frozen", "--target", "native")
    run("moon", "test", "--frozen", "--target", "native", "snapshot_test.mbt")
    binaries = ROOT / "_build/native/debug/build"
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        for script, tool, extra in (
            ("upsrw_options_integration.py", "upsrw", []),
            ("upslog_logfile_integration.py", "upslog", []),
            ("upslog_recovery_integration.py", "upslog", ["--scenario", "shared-file"]),
        ):
            run(sys.executable, "scripts/" + script, "--binary", binaries / "cmd" / tool / (tool + ".exe"),
                "--evidence", work / (script + ".json"), *extra)
        run(sys.executable, "scripts/cli_json_smoke.py",
            "--binary", binaries / "examples/query/query.exe")
        for options in ([], ["--partial-list"]):
            run(sys.executable, "scripts/sample_services_integration.py", *options,
                binaries / "examples/sample_services/sample_services.exe")
        run(sys.executable, "scripts/power_events_integration.py",
            binaries / "examples/power_events/power_events.exe")
        run(sys.executable, "scripts/packaged_snapshot_smoke.py")


if __name__ == "__main__":
    main()
