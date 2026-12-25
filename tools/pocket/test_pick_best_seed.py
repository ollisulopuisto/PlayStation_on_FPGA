#!/usr/bin/env python3
"""Regression test for the sta-summary -> seed-selection flow used by the
Pocket build workflow: check_sta.setup_slacks parses synthetic Quartus
summaries, pick_best_seed chooses among fabricated fit-artifact dirs.

Run: python3 tools/pocket/test_pick_best_seed.py  (exit 0 = pass)
"""
from __future__ import annotations

import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_sta  # noqa: E402

PICK = Path(__file__).resolve().parent / "pick_best_seed.py"
CHECK = PICK.with_name("check_sta.py")


def summary(*sections: tuple[str, list[tuple[str, float]]]) -> str:
    out = []
    for title, rows in sections:
        out.append(f"+-- {title} " + "-" * 40)
        for clock, slack in rows:
            out.append(f"; {clock} ; {slack:+.3f} ;")
    return "\n".join(out) + "\n"


def quartus_25(**slacks: float) -> str:
    """Quartus 25.1's layout, one clock per analysis."""
    return "".join(f"Type  : Slow 1100mV 85C Model {kind} 'clk'\nSlack : {slack:.3f}\nTNS   : 0.000\n\n"
                   for kind, slack in slacks.items())


def make_fit(root: Path, name: str, seed: int | None, text: str | None, rbf: bool = True) -> Path:
    d = root / name
    d.mkdir(parents=True)
    if seed is not None:
        (d / "seed.txt").write_text(f"{seed}\n")
    if text is not None:
        (d / "ap_core.sta.summary").write_text(text)
    if rbf:
        (d / "ap_core.rbf").write_bytes(b"\x00fake-rbf")
    return d


def run_pick(fits: Path) -> subprocess.CompletedProcess:
    return subprocess.run(
        [sys.executable, str(PICK), str(fits)], capture_output=True, text=True, check=False
    )


def main() -> int:
    checks = 0

    def ok(cond: bool, label: str) -> None:
        nonlocal checks
        checks += 1
        if not cond:
            print(f"FAIL: {label}")
            sys.exit(1)

    # Quartus 25.1's own layout (run 51288455650, seed 6): no tables, one
    # Type/Slack/TNS block per clock.
    with tempfile.TemporaryDirectory() as tmp:
        real = Path(tmp) / "ap_core.sta.summary"
        real.write_text(
            "-----\nTiming Analyzer Summary\n-----\n\n"
            "Type  : Slow 1100mV 85C Model Setup 'pll|divclk'\nSlack : -0.122\nTNS   : -0.122\n\n"
            "Type  : Slow 1100mV 85C Model Setup 'clk_74a'\nSlack : 3.160\nTNS   : 0.000\n\n"
            "Type  : Slow 1100mV 85C Model Hold 'clk_74a'\nSlack : -9.000\nTNS   : 0.000\n"
        )
        ok(check_sta.setup_slacks(real) == [("pll|divclk", -0.122), ("clk_74a", 3.160)], "Quartus 25.1 summary")

    # Every analysis has to hold: a hold violation cannot be cured by a slower clock.
    with tempfile.TemporaryDirectory() as tmp:
        fits = Path(tmp) / "fits"
        make_fit(fits, "fit-1", 1, quartus_25(Setup=0.300, Hold=0.050, Recovery=1.0))
        make_fit(fits, "fit-2", 2, quartus_25(Setup=1.900, Hold=-0.040))
        make_fit(fits, "fit-3", 3, quartus_25(Setup=1.800, **{"Minimum Pulse Width": -0.100}))
        r = run_pick(fits)
        ok(r.returncode == 0 and "best_seed=1" in r.stdout, "hold and pulse width violations excluded")
        for fit, code in (("fit-1", 0), ("fit-2", 1), ("fit-3", 1)):
            r = subprocess.run([sys.executable, str(CHECK), str(fits / fit)], capture_output=True, text=True, check=False)
            ok(r.returncode == code, f"check_sta {fit}: rc={r.returncode} {r.stdout}")

    # Parser: setup section only, hold section ignored.
    text = summary(
        ("Setup Summary", [("clk_sys", 0.341), ("clk_vid", 1.002)]),
        ("Hold Summary", [("clk_sys", -2.500)]),
    )
    with tempfile.TemporaryDirectory() as tmp:
        tables = Path(tmp) / "ap_core.sta.summary"
        tables.write_text(text)
        slacks = check_sta.setup_slacks(tables)
    ok(len(slacks) == 2, "hold section not misread as setup")
    ok(min(v for _, v in slacks) == 0.341, "worst setup slack parsed")

    with tempfile.TemporaryDirectory() as tmp:
        fits = Path(tmp) / "fits"

        # Two closing seeds: higher slack wins even with a higher seed number.
        make_fit(fits, "fit-1", 1, summary(("Setup Summary", [("clk", 0.100)])))
        make_fit(fits, "fit-2", 2, summary(("Setup Summary", [("clk", 0.341)])))
        r = run_pick(fits)
        ok(r.returncode == 0, f"closing seeds select: rc={r.returncode} {r.stderr}")
        ok("best_seed=2" in r.stdout, "highest slack seed selected")

        # A negative-slack seed must not win over a closing one.
        make_fit(fits, "fit-3", 3, summary(("Setup Summary", [("clk", -0.050)])))
        r = run_pick(fits)
        ok(r.returncode == 0 and "best_seed=2" in r.stdout, "negative slack excluded")

        # No closing seed -> exit 1.
        with tempfile.TemporaryDirectory() as tmp2:
            fits2 = Path(tmp2) / "fits"
            make_fit(fits2, "fit-1", 1, summary(("Setup Summary", [("clk", -0.050)])))
            make_fit(fits2, "fit-2", 2, summary(("Setup Summary", [("clk", -1.200)])))
            r = run_pick(fits2)
            ok(r.returncode == 1, "no closing seed exits 1")

        # Unparseable summary is skipped, other closing seed still wins.
        make_fit(fits, "fit-4", 4, "garbage\n")
        r = run_pick(fits)
        ok(r.returncode == 0 and "best_seed=2" in r.stdout, "unparseable skipped")

        # Missing rbf disqualifies.
        with tempfile.TemporaryDirectory() as tmp3:
            fits3 = Path(tmp3) / "fits"
            make_fit(fits3, "fit-1", 1, summary(("Setup Summary", [("clk", 5.000)])), rbf=False)
            make_fit(fits3, "fit-2", 2, summary(("Setup Summary", [("clk", 0.010)])))
            r = run_pick(fits3)
            ok(r.returncode == 0 and "best_seed=2" in r.stdout, "missing rbf disqualified")

    print(f"ok - {checks} checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
