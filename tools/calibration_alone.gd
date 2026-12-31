extends SceneTree
## Prints `CALIBRATION_ALONE <ms> on <CPU>`: the playtest's calibration workload with no game running. CI prints it before
## the bot, so one job's log has both readings of one machine, which is what `calibration.reference_ms`
## (docs/perf/playtest-budget.json) has to be set from: a CPU's name does not give its speed.

const RunnerCalibration := preload("res://src/tests/runner_calibration.gd")

func _init() -> void:
	print("CALIBRATION_ALONE %.2f ms on %s" % [RunnerCalibration.measure(), OS.get_processor_name()])
	quit(0)
