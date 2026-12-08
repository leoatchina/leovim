#!/usr/bin/env python3
"""Final acceptance gate for vim9debug.

Runs the Vim test controller in a clean process with VIM9DEBUG_TEST_ONLY
removed, parses that run's own report, and refuses partial/skipped results.
"""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
EXPECTED_SUITES = [
    "test_ui_layout.vim",
    "test_config_templates.vim",
    "test_installer_registry.vim",
    "test_dap_and_hooks.vim",
    "test_spec_contract.vim",
]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--baseline", action="store_true",
                        help="accepted for compatibility; the same full gate is run")
    parser.add_argument("--timeout", type=int, default=330)
    args = parser.parse_args()
    if args.timeout <= 0:
        print("ACCEPTANCE FAIL: timeout must be a positive number of seconds")
        return 2

    fd, report_path = tempfile.mkstemp(prefix="vim9debug-acceptance-", suffix=".log")
    os.close(fd)
    os.unlink(report_path)

    env = os.environ.copy()
    env.pop("VIM9DEBUG_TEST_ONLY", None)
    vim = env.get("VIM", "vim")
    cmd = [
        vim, "--clean", "-Nu", "NONE", "-Es",
        "-c", f"set rtp+={ROOT}",
        "-c", f"let g:vim9debug_test_report = {report_path!r}",
        "-c", "runtime plugin/vim9debug.vim",
        "-S", str(ROOT / "tests" / "run_all.vim"),
        "-c", "qall!",
    ]
    try:
        proc = subprocess.run(cmd, cwd=ROOT, env=env, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              timeout=args.timeout)
    except subprocess.TimeoutExpired:
        print(f"ACCEPTANCE FAIL: vim controller timed out after {args.timeout}s")
        return 1

    try:
        report = Path(report_path).read_text()
    except OSError as exc:
        print(f"ACCEPTANCE FAIL: missing independent report: {exc}")
        print(proc.stdout[-4000:])
        return 1

    problems = []
    if proc.returncode != 0:
        problems.append(f"vim controller exited {proc.returncode}")
    for suite in EXPECTED_SUITES:
        if not re.search(rf"\[PASS\]\s+{re.escape(suite)}\b", report):
            problems.append(f"suite is not PASS in this report: {suite}")
    match = re.search(r"^json: (\{.*\})\s*$", report, re.MULTILINE)
    if not match:
        problems.append("machine-readable json report line missing")
        data = {}
    else:
        try:
            data = json.loads(match.group(1))
        except json.JSONDecodeError as exc:
            problems.append(f"machine report is invalid JSON: {exc}")
            data = {}
    if data:
        if data.get("suites_passed") != len(EXPECTED_SUITES):
            problems.append(f"expected {len(EXPECTED_SUITES)} passed suites, got {data.get('suites_passed')}")
        if data.get("suites_ran") != len(EXPECTED_SUITES):
            problems.append(f"expected {len(EXPECTED_SUITES)} run suites, got {data.get('suites_ran')}")
        if data.get("skipped") != 0:
            problems.append(f"skipped suites present: {data.get('skipped')}")
        if data.get("failures") != 0:
            problems.append(f"failures present: {data.get('failures')}")
        if data.get("audit_findings") != 0:
            problems.append(f"python audit findings present: {data.get('audit_findings')}")
        if data.get("doc_problems") != 0:
            problems.append(f"documentation problems present: {data.get('doc_problems')}")

    if problems:
        print("ACCEPTANCE FAIL:")
        for problem in problems:
            print("  - " + problem)
        print(f"report: {report_path}")
        print("--- report tail ---")
        print("\n".join(report.splitlines()[-30:]))
        if proc.stdout.strip():
            print("--- vim output tail ---")
            print("\n".join(proc.stdout.splitlines()[-20:]))
        return 1

    print(f"ACCEPTANCE PASS (final): {len(EXPECTED_SUITES)}/{len(EXPECTED_SUITES)} suites passed, skipped=0")
    print(f"report: {report_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
