#!/usr/bin/env python3
"""Evaluate a small JSON expression for aws-ecs-monitor shell tests.

The test runner controls expressions; this helper keeps shell tests readable
without embedding Python snippets directly in the shell script.
"""
from __future__ import annotations

import json
import sys

SAFE_GLOBALS = {"__builtins__": {"len": len}}


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: json_eval.py '<expr>'", file=sys.stderr)
        return 2

    data = json.load(sys.stdin)
    result = eval(sys.argv[1], SAFE_GLOBALS, {"d": data})  # noqa: S307 - test helper, controlled expressions
    if isinstance(result, bool):
        print("yes" if result else "no")
    else:
        print(result)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
