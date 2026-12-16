class_name FormerName
extends RefCounted
## The app was called Unchess before it was Uncastle. Godot keeps the player's
## files in a folder named after the app, so on a computer the first launch as
## Uncastle copies the progress over. The old folder is never changed. (On
## Android the new package is a separate app, so there is nothing to find.)

const OLD_NAME := "Unchess"


## The old app's folder, next to this one.
static func old_dir(user_dir: String) -> String:
	return user_dir.get_base_dir().path_join(OLD_NAME)


## Copies the old app's saves and settings (top-level .json and .cfg files)
## unless this app already has progress of its own. Returns how many it copied.
static func carry_over(from_dir: String, to_dir: String) -> int:
	if not DirAccess.dir_exists_absolute(from_dir) or FileAccess.file_exists(to_dir.path_join("save.json")):
		return 0
	var files := Array(DirAccess.get_files_at(from_dir)).filter(func(f: String): return f.get_extension() in ["json", "cfg"])
	if files.is_empty():
		return 0
	DirAccess.make_dir_recursive_absolute(to_dir)
	var copied := 0
	for f in files:
		if not FileAccess.file_exists(to_dir.path_join(f)) and DirAccess.copy_absolute(from_dir.path_join(f), to_dir.path_join(f)) == OK:
			copied += 1
	return copied
