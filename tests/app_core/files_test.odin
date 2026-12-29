package test_app_core

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "core:time"

import app "app:core"
import fc "fire:core"

// A file of `size` bytes in `dir`, made `age` ago.
@(private = "file")
junk :: proc(dir, name: string, size: int, age: time.Duration) -> string {
	os.make_directory_all(dir)
	path, _ := filepath.join({dir, name}, context.temp_allocator)
	_ = os.write_entire_file(path, make([]u8, size, context.temp_allocator))
	at := time.time_add(time.now(), -age)
	_ = os.change_times(path, at, at)
	return path
}

@(test)
a_new_file_never_takes_a_name_in_use :: proc(t: ^testing.T) {
	dir := scratch("unique")
	for want in ([]string{"take.wav", "take 2.wav", "take 3.wav"}) {
		path := app.unique_path(dir, "take.wav")
		defer delete(path)
		testing.expect_value(t, filepath.base(path), want)
		testing.expect(t, !os.exists(path), "made nothing")
		_ = os.write_entire_file(path, {1})
	}
}

@(test)
a_folder_is_copied_whole_but_what_is_skipped_at_its_top :: proc(t: ^testing.T) {
	dir := scratch("copy")
	from, _ := filepath.join({dir, "from"}, context.temp_allocator)
	to, _ := filepath.join({dir, "a", "to"}, context.temp_allocator)
	in_folder :: proc(folder, rel: string) -> string {
		p, _ := filepath.join({folder, rel}, context.temp_allocator)
		return p
	}
	junk(from, "one", 10, 0)
	junk(in_folder(from, "cache"), "two", 100, 0)
	junk(in_folder(from, "sub/cache"), "three", 1000, 0)
	testing.expect_value(t, app.folder_bytes(from), 1110)
	testing.expect_value(t, app.copy_tree(from, to, skip = {"cache"}), fc.Error.None)
	testing.expect(t, !os.exists(in_folder(to, "cache")), "skipped at the top")
	testing.expect(t, os.exists(in_folder(to, "sub/cache/three")), "not further down")
	testing.expect_value(t, app.folder_bytes(to), 1010)
	testing.expect_value(t, app.copy_tree(in_folder(dir, "missing"), to), fc.Error.Device_Error)
}

// Users have these folders: their names must never change.
@(test)
a_caches_name_and_note_stay_what_they_were :: proc(t: ^testing.T) {
	dir := scratch("cache_place")
	when ODIN_OS != .Windows { // (paths there have a drive)
		testing.expect_value(t, app.cache_place("/c", "/Users/me/My Song.pads", ".pads"), "/c/My Song 7900aac0a8dc983b")
		testing.expect_value(t, app.cache_place("/c", "/private/tmp/x"), app.cache_place("/c", "/tmp/x"))
	}
	testing.expect_value(t, app.CACHE_OWNER, "project.txt")
	song, _ := filepath.join({dir, "Song.pads"}, context.temp_allocator)
	at := app.cache_place(dir, song, ".pads")
	testing.expect(t, strings.has_prefix(filepath.base(at), "Song ") && at != app.cache_place(dir, "Song.pads", ".pads"), "named for the document and where it is")
	app.cache_mark(at, song)
	note, _ := filepath.join({at, "project.txt"}, context.temp_allocator)
	data, _ := os.read_entire_file(note, context.temp_allocator)
	testing.expect_value(t, string(data), song)
	app.cache_forget(dir, song, ".pads")
	testing.expect(t, !os.exists(at), "forgotten")
}

// The sweep: a project gone loses its renderings, and past the budget the
// one closed longest ago; one used today, and what isn't a cache, stay.
@(test)
the_sweep_keeps_the_projects_used_lately :: proc(t: ^testing.T) {
	dir := scratch("cache_sweep")
	root, _ := filepath.join({dir, "Cache"}, context.temp_allocator)
	place :: proc(top, root, name: string, there: bool, age: time.Duration) -> string {
		dir, _ := filepath.join({top, name}, context.temp_allocator)
		if there do os.make_directory_all(dir)
		at := app.cache_place(root, dir, ".pads")
		junk(at, "x.wav", 1000, age)
		app.cache_mark(at, dir)
		owner, _ := filepath.join({at, app.CACHE_OWNER}, context.temp_allocator)
		then := time.time_add(time.now(), -age)
		_ = os.change_times(owner, then, then)
		return at
	}
	mine := place(dir, root, "Mine.pads", true, 90 * 24 * time.Hour)
	gone := place(dir, root, "Gone.pads", false, 0)
	oldest := place(dir, root, "Oldest.pads", true, 60 * 24 * time.Hour)
	older := place(dir, root, "Older.pads", true, 30 * 24 * time.Hour)
	today := place(dir, root, "Today.pads", true, time.Hour)
	other, _ := filepath.join({root, "Something"}, context.temp_allocator)
	junk(other, "y", 5000, 90 * 24 * time.Hour)
	app.cache_sweep(root, mine, keep = 3500)
	testing.expect(t, !os.exists(gone), "its project gone")
	testing.expect(t, !os.exists(oldest), "closed longest ago")
	testing.expect(t, os.exists(older) && os.exists(today) && os.exists(mine), "within the budget")
	app.cache_sweep(root, mine, keep = 0)
	testing.expect(t, !os.exists(older) && os.exists(today) && os.exists(mine), "used today, and the open one, stay")
	testing.expect(t, os.exists(other), "not a project's: left alone")
}
