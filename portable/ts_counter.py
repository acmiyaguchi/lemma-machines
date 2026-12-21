"""Compatibility entry point for the original counter commands."""
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

import ts_machine

if __name__ == "__main__":
    if sys.argv[1:] == ["check"]:
        import ts_conformance
        import ts_models

        with TemporaryDirectory() as tmp:
            ts_conformance.check(Path(tmp), "counter")
            ts_models.check(Path(tmp), "counter")
    else:
        ts_machine.main()
