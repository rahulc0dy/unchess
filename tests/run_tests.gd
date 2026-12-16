extends SceneTree
## Headless test runner.
##   godot --headless --path . -s tests/run_tests.gd            (all files)
##   godot --headless --path . -s tests/run_tests.gd -- test_ai (one file)

const T := preload("res://tests/t.gd")


## Captures engine/script errors so a test that crashes counts as failed.
class ErrorCatcher extends Logger:
	var errors: Array[String] = []
	var mutex := Mutex.new()

	func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_WARNING:
			return
		mutex.lock()
		errors.append("%s (%s:%d %s)" % [rationale if rationale != "" else code, file, line, function])
		mutex.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass

	func take() -> Array[String]:
		mutex.lock()
		var e := errors.duplicate()
		errors.clear()
		mutex.unlock()
		return e


var catcher := ErrorCatcher.new()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	OS.add_logger(catcher)
	var only: Array = OS.get_cmdline_user_args()
	var files: Array[String] = []
	for f in DirAccess.get_files_at("res://tests"):
		if f.begins_with("test_") and f.ends_with(".gd"):
			if only.is_empty() or f.get_basename() in only:
				files.append(f)
	files.sort()
	var total := 0
	var failed := 0
	for f in files:
		var script: GDScript = load("res://tests/" + f)
		var load_errors := catcher.take()
		if script == null or not script.can_instantiate() or not load_errors.is_empty():
			print("FAIL %s: could not load %s" % [f, load_errors])
			failed += 1
			continue
		var inst = script.new()
		if inst is Node:
			root.add_child(inst)
		for m in script.get_script_method_list():
			var name: String = m["name"]
			if not name.begins_with("test_"):
				continue
			total += 1
			var t := T.new()
			t.current = "%s::%s" % [f.get_basename(), name]
			var start := Time.get_ticks_msec()
			catcher.take()
			await inst.call(name, t)
			for e in catcher.take():
				t.fail("engine error: " + e)
			var ms := Time.get_ticks_msec() - start
			if t.failures.is_empty():
				print("  ok   %s (%d ms)" % [t.current, ms])
			else:
				failed += 1
				for line in t.failures:
					print("FAIL %s" % line)
		if inst is Node:
			inst.queue_free()
	if failed == 0:
		print("ALL PASSED (%d)" % total)
		quit(0)
	else:
		print("FAILED %d/%d" % [failed, total])
		quit(1)
