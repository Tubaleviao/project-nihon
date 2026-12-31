#!/usr/bin/env python3
"""Phase 174 gate: median of N playtest reports against the p95 process-time budget.

usage: check_playtest_budget.py REPORT.json [REPORT.json ...]
       check_playtest_budget.py --self-test   prove the flight gate accepts and rejects fixtures

Each report is a `--playtest-bot --playtest-no-budget` run. A step fails when the median over the runs
of its p95 process time exceeds budget * 1.25 (docs/perf/playtest-budget.json), so one noisy run on a
shared runner does not fail an unrelated PR. Also fails when the native builder was not loaded.

Phase 393: GitHub hands out runners of several speeds, and a slow one reads walk and craft at 1.5x a fast one on
the same commit. Every run times a fixed workload that uses no game code (`calibration_ms`,
src/tests/runner_calibration.gd), and the budgets of the steps in `calibration.steps` are multiplied by the runs' median of it over the budget
file's `calibration.reference_ms`, within `min_scale` and `max_scale`. Fight is not among them: it reads no slower on a slow runner, so scaling it would
only let a regression through. A report without it, or one made by another
version of the workload, fails: a budget may only change with an entry in `history` (tools/check_budget_history.js).

Phase 189: also fails when the median over the runs of the flight step's collision and contents ms per
attached chunk (`flight.near_ms_per_attach`, the phases the near ring removes) is over FLIGHT_MAX_SHARE of
the median of its record flight, flown in the same run with the near ring off, i.e. the Phase 187 behaviour
(`flight.record_near_ms_per_attach`). The whole chunk pump (`main_ms_per_attach`, `record_ms_per_attach`)
and its per-phase breakdown are printed, not gated: mesh upload and dispatch are not the near ring's to cut,
and their share varies with the machine.

Phase 190: also fails when the median worker ms per local chunk crossing of the gated flight
(`flight.worker_ms_per_crossing`, coarse chunks beyond the near ring) is over FLIGHT_WORKER_MAX_SHARE of the
record flight's (`flight.record_worker_ms_per_crossing`, every chunk at full detail, i.e. Phase 189).

Phase 263: also fails when the median over the runs of a step's median edit-to-visible time
(`edit_visible.ms_p50`, from a dig's completion to its chunk's mesh attached) is over its budget, or a step named
there recorded no edit. The budget file's `edit_visible` table names it in frames at a target rate
(`{ "target_fps": 60, "frames": { "mine": 2 } }`: 33.3 ms). PR #648 review: the time is gated, not the frames
counted, because a main-thread build attaches in the frame it was asked for however long that frame is. The p95 of
the five or six edits a run makes is its worst one, which one runner stall decides, so it is printed, not gated.
"""
import json
import os
import re
import statistics
import sys
from pathlib import Path

HEADROOM = 1.25
ROOT = Path(__file__).resolve().parent.parent
BUDGET = ROOT / "docs" / "perf" / "playtest-budget.json"
BOT = ROOT / "src" / "tests" / "playtest_bot.gd"


def bot_const(name, source=None):
    """Phase 194 (#504): a share is defined once, in the bot (`const NAME := 0.5` or `:= 1.0 / 3.0`)."""
    text = source if source is not None else BOT.read_text()
    m = re.search(rf"^const {name} := ([0-9.]+)(?: / ([0-9.]+))?\b", text, re.M)
    if not m:
        raise SystemExit(f"check_playtest_budget: no `const {name}` in {BOT}")
    return float(m.group(1)) / (float(m.group(2)) if m.group(2) else 1.0)


FLIGHT_MAX_SHARE = bot_const("FLIGHT_MAX_SHARE")
FLIGHT_WORKER_MAX_SHARE = bot_const("FLIGHT_WORKER_MAX_SHARE")
EDIT_VISIBLE_KEY = "edit_visible"
CALIBRATION_KEY = "calibration"


def runner_scale(reports, budgets):
    """(scale, failures): how much slower than the reference the runs' own machine was."""
    table = budgets[CALIBRATION_KEY]
    bad = [r for r in reports if r.get("calibration_version") != table["version"]
           or not isinstance(r.get("calibration_ms"), (int, float)) or not 0 < r["calibration_ms"] < float("inf")]
    if bad or not reports:
        return 1.0, [f"{len(bad)} of {len(reports)} reports have no calibration time of version {table['version']}"]
    ms, ref = statistics.median(r["calibration_ms"] for r in reports), float(table["reference_ms"])
    scale = min(max(ms / ref, float(table["min_scale"])), float(table["max_scale"]))
    cpus = " / ".join(sorted({str(r.get("calibration_cpu", "unnamed CPU")) for r in reports}))
    line = f"runner: calibration {ms:.2f} ms on {cpus} (reference {ref:.2f} ms), budgets of {', '.join(table['steps'])} x{scale:.2f}"
    print(line)
    if os.environ.get("GITHUB_ACTIONS") == "true":
        print(f"::notice title=Runner calibration::{line}")
    return scale, []


def check(reports, budgets):
    scale, failures = runner_scale(reports, budgets)
    if not all(r.get("native_builder") is True for r in reports):
        failures.append("native_builder is not true in every report (the GDScript fallback ran)")
    for step, budget in budgets.items():
        if not isinstance(budget, (int, float)):
            continue  # a table of its own (calibration, edit_visible, history)
        p95s = [s["process_ms"]["p95"] for r in reports for s in r["steps"] if s["step"] == step]
        if not p95s:
            failures.append(f"step {step} is in no report")
            continue
        med = statistics.median(p95s)
        limit = budget * HEADROOM * (scale if step in budgets[CALIBRATION_KEY]["steps"] else 1.0)
        print(f"{step}: median p95 process {med:.1f} ms of {len(p95s)} runs "
              f"(budget {budget} ms, limit {limit:.1f} ms on this runner)")
        if med > limit:
            failures.append(f"step {step}: median p95 process time {med:.1f} ms is over {limit:.1f} ms")
    return failures


def check_flight(reports, max_share=FLIGHT_MAX_SHARE):
    flights = [s["flight"] for r in reports for s in r["steps"]
               if s["step"] == "flight" and s.get("flight", {}).get("record_attached", 0) > 0
               and s["flight"].get("attached", 0) > 0 and "record_near_ms_per_attach" in s["flight"]]
    if not flights:
        return ["no report has a flight step that attached chunks on both flights"]
    total = statistics.median(f["main_ms_per_attach"] for f in flights)
    total_record = statistics.median(f["record_ms_per_attach"] for f in flights)
    print(f"flight: median main thread {total:.1f} ms per attached chunk of {len(flights)} runs "
          f"(near ring off: {total_record:.1f} ms; report only)")
    med = statistics.median(f["near_ms_per_attach"] for f in flights)
    record = statistics.median(f["record_near_ms_per_attach"] for f in flights)
    limit = record * max_share
    line = (f"flight: median collision and contents {med:.1f} ms per attached chunk of {len(flights)} runs "
            f"(near ring off: {record:.1f} ms, limit {limit:.1f} ms)")
    print(line)
    for label, field in (("near ring on ", "phases_ms_per_attach"), ("near ring off", "record_phases_ms_per_attach")):
        phases = sorted({p for f in flights for p in f.get(field, {})})
        if phases:
            print(f"  {label}: " + ", ".join(
                f"{p} {statistics.median(f.get(field, {}).get(p, 0.0) for f in flights):.2f}" for p in phases))
    if os.environ.get("GITHUB_ACTIONS") == "true":
        print(f"::notice title=Flight collision and contents per attached chunk::{line}")
    if med > limit:
        return [f"flight: median {med:.1f} ms per attached chunk is over {limit:.1f} ms "
                f"({max_share:.0%} of the near-ring-off record's collision and contents)"]
    return []


def check_flight_worker(reports, max_share=FLIGHT_WORKER_MAX_SHARE):
    flights = [s["flight"] for r in reports for s in r["steps"]
               if s["step"] == "flight" and s.get("flight", {}).get("crossings", 0) > 0
               and s["flight"].get("record_crossings", 0) > 0 and "record_worker_ms_per_crossing" in s["flight"]]
    if not flights:
        return ["no report has a flight step that crossed chunks on both flights with worker times"]
    med = statistics.median(f["worker_ms_per_crossing"] for f in flights)
    record = statistics.median(f["record_worker_ms_per_crossing"] for f in flights)
    limit = record * max_share
    line = (f"flight: median worker {med:.1f} ms per chunk crossing of {len(flights)} runs "
            f"(every chunk at full detail: {record:.1f} ms, limit {limit:.1f} ms)")
    print(line)
    if os.environ.get("GITHUB_ACTIONS") == "true":
        print(f"::notice title=Flight worker ms per crossing::{line}")
    if med > limit:
        return [f"flight: median worker {med:.1f} ms per crossing is over {limit:.1f} ms "
                f"({max_share:.0%} of the full-detail record's)"]
    return []


def edit_visible_limit_ms(frames, fps):
    return frames * 1000.0 / max(fps, 1.0)


def check_edit_visible(reports, budgets):
    failures = []
    table = budgets.get(EDIT_VISIBLE_KEY, {})
    fps = float(table.get("target_fps", 60))
    for step, frames in table.get("frames", {}).items():
        limit = edit_visible_limit_ms(float(frames), fps)
        recs = [s.get("edit_visible", {}) for r in reports for s in r["steps"] if s["step"] == step]
        recs = [e for e in recs if e.get("edits", 0) > 0]
        if not recs:
            failures.append(f"step {step}: no report recorded an edit-to-visible time")
            continue
        med = statistics.median(e["frames_p95"] for e in recs)
        ms = statistics.median(e["ms_p50"] for e in recs)
        p95 = statistics.median(e["ms_p95"] for e in recs)
        line = (f"{step}: median edit-to-visible {ms:.1f} ms of {len(recs)} runs (p95 {med:.0f} frames / {p95:.1f} ms) "
                f"(queue {statistics.median(e['queue_ms_p95'] for e in recs):.1f} ms, "
                f"build {statistics.median(e['build_ms_p95'] for e in recs):.1f} ms; "
                f"limit {limit:.1f} ms, {frames} frames at {fps:.0f} Hz)")
        print(line)
        if os.environ.get("GITHUB_ACTIONS") == "true":
            print(f"::notice title=Edit to visible::{line}")
        if ms > limit:
            failures.append(f"step {step}: median edit-to-visible {ms:.1f} ms is over {limit:.1f} ms "
                            f"({frames} frames at {fps:.0f} Hz)")
    return failures


def self_test():
    def report(ms, record, total=10.0, total_record=15.0):
        return {"steps": [{"step": "flight", "flight": {
            "attached": 20, "main_ms_per_attach": total, "near_ms_per_attach": ms,
            "record_attached": 20, "record_ms_per_attach": total_record, "record_near_ms_per_attach": record}}]}
    cases = [
        # the CI runner of PR #503: the whole pump at 62% of the record, its collision and contents far under half
        ("the whole pump over half, the near-ring phases under",
         [report(2.5, 10, 10.8, 17.4), report(2.4, 9.6, 11, 17), report(3, 11, 12, 19)], True),
        ("a report without the near-ring fields",
         [{"steps": [{"step": "flight", "flight": {"attached": 20, "main_ms_per_attach": 1, "record_attached": 20,
                                                   "record_ms_per_attach": 9}}]}], False),
        ("a third of the record", [report(7, 21), report(8, 24), report(6, 20)], True),
        ("one noisy run of three", [report(7, 21), report(30, 20), report(8, 22)], True),
        ("over half the record", [report(12, 20), report(11, 21), report(13, 22)], False),
        ("no flight step", [{"steps": []}], False),
        ("a record flight that attached nothing",
         [{"steps": [{"step": "flight", "flight": {"attached": 5, "main_ms_per_attach": 1, "record_attached": 0,
                                                   "record_ms_per_attach": 0}}]}], False),
    ]
    bad = 0
    for name, reports, ok in cases:
        if (not check_flight(reports)) != ok:
            print(f"self-test: the flight gate got '{name}' wrong")
            bad += 1

    def worker(ms, record, crossings=30, record_crossings=30):
        return {"steps": [{"step": "flight", "flight": {
            "crossings": crossings, "worker_ms_per_crossing": ms,
            "record_crossings": record_crossings, "record_worker_ms_per_crossing": record}}]}
    worker_cases = [
        ("a fifth of the record", [worker(40, 200), worker(45, 210), worker(38, 190)], True),
        ("one noisy run of three", [worker(40, 200), worker(150, 200), worker(50, 205)], True),
        ("half the record", [worker(100, 200), worker(110, 205), worker(95, 190)], False),
        ("a record flight that never crossed", [worker(40, 200, 30, 0)], False),
        ("a report without the worker fields",
         [{"steps": [{"step": "flight", "flight": {"crossings": 30, "record_crossings": 30}}]}], False),
    ]
    for name, reports, ok in worker_cases:
        if (not check_flight_worker(reports)) != ok:
            print(f"self-test: the flight worker gate got '{name}' wrong")
            bad += 1
    def edit(frames, edits=6, ms=None, p95=None):
        ms = frames * 16.0 if ms is None else ms
        return {"steps": [{"step": "mine", "edit_visible": {
            "edits": edits, "frames_p95": frames, "ms_p50": ms, "ms_p95": ms if p95 is None else p95,
            "queue_ms_p95": 0.0, "build_ms_p95": 5.0}}]}
    table = {"walk": 18, EDIT_VISIBLE_KEY: {"target_fps": 60, "frames": {"mine": 2}}}
    edit_cases = [
        ("one frame", [edit(1), edit(1), edit(2)], True),
        ("one slow run of three", [edit(1), edit(9), edit(2)], True),
        ("three frames", [edit(3), edit(3), edit(4)], False),
        ("one frame of 60 ms (a long main-thread build)", [edit(1, ms=60.0), edit(1, ms=55.0), edit(1, ms=70.0)], False),
        ("one frame of 34 ms, just over two frames at 60 Hz", [edit(1, ms=34.0)] * 3, False),
        ("two frames of 15 ms each", [edit(2, ms=30.0)] * 3, True),
        ("a stall on one edit of two runs", [edit(1, ms=9.0, p95=60.0), edit(1, ms=9.0), edit(1, ms=9.0, p95=56.0)], True),
        ("no edit recorded", [edit(1, 0)], False),
        ("no mine step", [{"steps": []}], False),
    ]
    for name, reports, ok in edit_cases:
        if (not check_edit_visible(reports, table)) != ok:
            print(f"self-test: the edit-to-visible gate got '{name}' wrong")
            bad += 1
    def steps(walk, craft, cal, version=1, fight=20):
        return {"native_builder": True, "calibration_ms": cal, "calibration_version": version, "steps": [
            {"step": "walk", "process_ms": {"p95": walk}}, {"step": "craft", "process_ms": {"p95": craft}},
            {"step": "fight", "process_ms": {"p95": fight}}]}
    speeds = {"walk": 18, "craft": 18, "fight": 23, "history": [], CALIBRATION_KEY: {
        "version": 1, "reference_ms": 4.0, "min_scale": 1.0, "max_scale": 1.6, "steps": ["walk", "craft"]}}
    speed_cases = [
        ("a reference runner inside its budgets", [steps(18, 16, 4.0)] * 3, True),
        ("a slow runner, everything 1.4x slower", [steps(25, 23, 5.6)] * 3, True),
        ("a reference runner at the slow runner's times", [steps(25, 23, 4.0)] * 3, False),
        ("a slow runner with a real regression", [steps(25, 40, 5.6)] * 3, False),
        ("a slow runner with a slower fight, which the scale does not excuse", [steps(25, 23, 5.6, fight=35)] * 3, False),
        ("one slow calibration of three", [steps(18, 30, 5.6), steps(18, 30, 4.0), steps(18, 30, 4.0)], False),
        ("a runner over the largest scale", [steps(40, 20, 40.0)] * 3, False),
        ("a fast runner is not held to less than the budget", [steps(22, 20, 2.0)] * 3, True),
        ("a report without a calibration time", [steps(10, 10, None)] * 3, False),
        ("a report of another workload", [steps(10, 10, 4.0, 2)] * 3, False),
    ]
    for name, reports, ok in speed_cases:
        if (not check(reports, speeds)) != ok:
            print(f"self-test: the process-time gate got '{name}' wrong")
            bad += 1
    if check([steps(1.0, 1.0, 4.0)], {**speeds, EDIT_VISIBLE_KEY: table[EDIT_VISIBLE_KEY]}):
        print("self-test: the process-time gate read the edit table as a step")
        bad += 1
    for src, want in (("const FLIGHT_MAX_SHARE := 0.5   ## note", 0.5), ("const FLIGHT_MAX_SHARE := 1.0 / 3.0", 1.0 / 3.0)):
        if abs(bot_const("FLIGHT_MAX_SHARE", src) - want) > 1e-9:
            print(f"self-test: the bot constant reader got '{src}' wrong")
            bad += 1
    print("self-test: ok" if not bad else f"self-test: {bad} case(s) wrong")
    return 1 if bad else 0


def main(argv):
    if not argv:
        print(__doc__)
        return 2
    if argv == ["--self-test"]:
        return self_test()
    reports = [json.loads(Path(a).read_text()) for a in argv]
    failures = check(reports, json.loads(BUDGET.read_text()))
    failures += check_flight(reports)
    failures += check_flight_worker(reports)
    failures += check_edit_visible(reports, json.loads(BUDGET.read_text()))
    for f in failures:
        print(f"FAIL: {f}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
