extends RefCounted
## Tiny assertion helper passed to every test method.

var failures: Array[String] = []
var current := ""


func ok(cond: bool, msg := "expected true") -> bool:
	if not cond:
		failures.append("%s: %s" % [current, msg])
	return cond


func eq(actual, expected, msg := "") -> bool:
	var same: bool = typeof(actual) == typeof(expected) and actual == expected
	if not same and (typeof(actual) in [TYPE_INT, TYPE_FLOAT]) and (typeof(expected) in [TYPE_INT, TYPE_FLOAT]):
		same = actual == expected
	if not same:
		failures.append("%s: %s expected <%s> got <%s>" % [current, msg, str(expected), str(actual)])
	return same


func fail(msg: String) -> void:
	failures.append("%s: %s" % [current, msg])
