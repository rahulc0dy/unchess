@tool
extends EditorPlugin
## Adds the sign-in plugin to Android exports (see export_plugin.gd).

var _export: EditorExportPlugin


func _enter_tree() -> void:
	_export = preload("res://addons/uncastle_signin/export_plugin.gd").new()
	add_export_plugin(_export)


func _exit_tree() -> void:
	remove_export_plugin(_export)
	_export = null
