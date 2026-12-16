extends Node
## The app was renamed from Unchess to Uncastle, which moves the folder Godot
## keeps the player's files in. Progress is carried over from the old folder.

const OLD := "user://test_rename_old"
const NEW := "user://test_rename_new"


func _dirs() -> Array[String]:
	return [ProjectSettings.globalize_path(OLD), ProjectSettings.globalize_path(NEW)]


func _clean() -> void:
	for d in _dirs():
		if DirAccess.dir_exists_absolute(d):
			for f in DirAccess.get_files_at(d):
				DirAccess.remove_absolute(d.path_join(f))
			for sub in DirAccess.get_directories_at(d):
				for f in DirAccess.get_files_at(d.path_join(sub)):
					DirAccess.remove_absolute(d.path_join(sub).path_join(f))
				DirAccess.remove_absolute(d.path_join(sub))
			DirAccess.remove_absolute(d)


func _write(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func test_progress_carried_over(t) -> void:
	_clean()
	var d := _dirs()
	_write(d[0].path_join("save.json"), "{\"coins\": 5}")
	_write(d[0].path_join("account.cfg"), "[account]")
	_write(d[0].path_join("save_42.json"), "{}")
	_write(d[0].path_join("logs/godot.log"), "log")
	t.eq(FormerName.carry_over(d[0], d[1]), 3, "the save, account and account save are copied")
	t.eq(FileAccess.get_file_as_string(d[1].path_join("save.json")), "{\"coins\": 5}")
	t.ok(FileAccess.file_exists(d[1].path_join("account.cfg")))
	t.ok(not DirAccess.dir_exists_absolute(d[1].path_join("logs")), "engine folders are left behind")
	t.ok(FileAccess.file_exists(d[0].path_join("save.json")), "the old copy is kept")
	_clean()


func test_existing_progress_never_overwritten(t) -> void:
	_clean()
	var d := _dirs()
	_write(d[0].path_join("save.json"), "old")
	_write(d[1].path_join("save.json"), "new")
	t.eq(FormerName.carry_over(d[0], d[1]), 0)
	t.eq(FileAccess.get_file_as_string(d[1].path_join("save.json")), "new", "Uncastle's own progress wins")
	_clean()


func test_nothing_to_carry(t) -> void:
	_clean()
	var d := _dirs()
	t.eq(FormerName.carry_over(d[0], d[1]), 0, "no old folder, nothing happens")
	t.ok(not DirAccess.dir_exists_absolute(d[1]))
	_clean()


func test_old_folder_is_next_to_the_new_one(t) -> void:
	t.eq(FormerName.old_dir("/home/a/.local/share/godot/app_userdata/Uncastle"), "/home/a/.local/share/godot/app_userdata/Unchess")


## Test runs must never create or open the player's real save (one made by a
## test would also stop the carry-over above).
func test_tests_never_use_the_real_save(t) -> void:
	t.ok(Services.startup_save_path() != "user://save.json", "tests start on a save of their own")
