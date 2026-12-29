package test_pads_model

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "core:time"

import fc "fire:core"
import pm "../../apps/pads/model"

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

// What the project plays stays; of the rest the newest, up to the budget;
// half-made renderings and an older project's caches go.
@(test)
the_cache_keeps_what_plays_and_the_newest_of_the_rest :: proc(t: ^testing.T) {
	r := rig_make(t, "cache_trim")
	defer rig_destroy(r)
	m := &r.m
	pm.load_onto_pad(m, 0, clicks(r, "loop100.wav", 100, 4))
	render(r, 256)
	pm.set_warp(m, 0, {on = true, mode = .Beats})
	testing.expect(t, warp_ready(r, 0), "rendered")
	warp := pm.project_folder(m.project.dir, .Warp)
	entries, _ := os.read_all_directory_by_path(warp, context.temp_allocator)
	if !testing.expect_value(t, len(entries), 1) do return
	playing, _ := filepath.join({warp, entries[0].name}, context.temp_allocator)
	newer := junk(warp, "undone tones.wav", 1000, time.Hour)
	older := junk(warp, "undone complex.wav", 1000, 48 * time.Hour)
	comp_old := junk(pm.project_folder(m.project.dir, .Comp), "comp 1 1 0.wav", 1000, 72 * time.Hour)
	half := junk(warp, "stopped.wav.part", 500, 0)
	spool := junk(pm.project_folder(m.project.dir, .Spool), "A1-1.wav", 100, 99 * time.Hour)
	legacy, _ := filepath.join({m.project.dir, "warped"}, context.temp_allocator)
	junk(legacy, "x.wav", 10, 0)
	removed := pm.cache_trim(&m.project, keep = 1500)
	testing.expect(t, os.exists(playing), "what plays now kept")
	testing.expect(t, os.exists(newer), "the newest of the rest kept")
	testing.expect(t, !os.exists(older), "past the budget: the older gone")
	testing.expect(t, !os.exists(comp_old), "and the oldest comp")
	testing.expect(t, !os.exists(half), "a half-made rendering gone")
	testing.expect(t, !os.exists(legacy), "an older project's warped/ gone")
	testing.expect(t, os.exists(spool), "takes being recorded left alone")
	testing.expect_value(t, removed, i64(1000 + 1000 + 500 + 10))
}

// Opened again, a warped pad finds its rendering where it was (closing
// trims, but keeps what the project plays).
@(test)
a_reopened_project_keeps_its_renderings :: proc(t: ^testing.T) {
	r := rig_make(t, "cache_reopen")
	defer rig_destroy(r)
	m := &r.m
	pm.load_onto_pad(m, 0, clicks(r, "loop100.wav", 100, 4))
	render(r, 256)
	pm.set_warp(m, 0, {on = true, mode = .Beats})
	testing.expect(t, warp_ready(r, 0), "rendered")
	testing.expect_value(t, pm.model_save(m), fc.Error.None)
	warp := pm.project_folder(m.project.dir, .Warp)
	before, _ := os.read_all_directory_by_path(warp, context.temp_allocator)
	dir := strings.clone(m.project.dir, context.temp_allocator) // (the project's own goes with it)
	testing.expect_value(t, pm.model_load(m, dir), fc.Error.None)
	after, _ := os.read_all_directory_by_path(warp, context.temp_allocator)
	testing.expect_value(t, len(after), len(before))
	render(r, 256)
	testing.expect(t, !pm.warp_rendering(&m.engine, 0), "played at once, not rendered again")
}

// A rig whose renderings are kept outside its project: the project in
// `<name>/Song.pads`, the cache in `<name>/Cache`.
@(private = "file")
outside_rig :: proc(t: ^testing.T, name: string) -> (r: ^Rig, root: string) {
	r = rig_make(t, name)
	root, _ = filepath.join({r.dir, "Cache"}, context.temp_allocator)
	r.m.cache_root = root
	song, _ := filepath.join({r.dir, "Song.pads"}, context.temp_allocator)
	testing.expect_value(t, pm.model_new(&r.m, song), fc.Error.None)
	return
}

@(private = "file")
files_in :: proc(dir: string) -> int {
	entries, _ := os.read_all_directory_by_path(dir, context.temp_allocator)
	return len(entries)
}

// Kept outside the project: nothing of it in the project folder, what an
// earlier Pads left there gone; the renderings go with a rename, and are
// found when it is opened again.
@(test)
renderings_outside_the_project_follow_it :: proc(t: ^testing.T) {
	r, root := outside_rig(t, "cache_outside")
	defer rig_destroy(r)
	m := &r.m
	pm.load_onto_pad(m, 0, clicks(r, "loop100.wav", 100, 4))
	render(r, 256)
	pm.set_warp(m, 0, {on = true, mode = .Beats})
	testing.expect(t, warp_ready(r, 0), "rendered")
	testing.expect_value(t, files_in(pm.cache_folder(&m.project, .Warp)), 1)
	testing.expect(t, strings.has_prefix(m.project.cache, root), "in the cache's folder")
	in_project, _ := filepath.join({m.project.dir, pm.CACHE_FOLDER}, context.temp_allocator)
	testing.expect(t, !os.exists(in_project), "nothing in the project")
	// Renamed: the renderings with it, none made again.
	old := strings.clone(m.project.cache, context.temp_allocator)
	to, _ := filepath.join({r.dir, "Renamed.pads"}, context.temp_allocator)
	testing.expect_value(t, pm.model_move(m, to), fc.Error.None)
	testing.expect(t, m.project.cache != old, "a folder of its new name")
	when ODIN_OS != .Windows do testing.expect(t, !os.exists(old), "its folder moved") // (there copied, while a rendering in it plays)
	testing.expect_value(t, files_in(pm.cache_folder(&m.project, .Warp)), 1)
	render(r, 256)
	testing.expect(t, !pm.warp_rendering(&m.engine, 0), "played at once")
	testing.expect_value(t, files_in(pm.cache_folder(&m.project, .Warp)), 1)
	// An earlier Pads' renderings, in the project: gone when it closes; a
	// take being recorded stays.
	junk(pm.project_folder(to, .Warp), "old.wav", 100, 0)
	spool := junk(pm.project_folder(to, .Spool), "A1-1.wav", 100, 0)
	testing.expect_value(t, pm.model_load(m, to), fc.Error.None)
	testing.expect(t, !os.exists(pm.project_folder(to, .Warp)), "the old ones gone")
	testing.expect(t, os.exists(spool), "the take kept")
	testing.expect(t, !os.exists(old), "nothing left of the old name")
	render(r, 256)
	testing.expect(t, !pm.warp_rendering(&m.engine, 0), "opened again: played at once")
}

// Two samples of one file name, warped alike: a rendering each.
@(test)
samples_of_one_name_have_their_own_renderings :: proc(t: ^testing.T) {
	r, _ := outside_rig(t, "cache_names")
	defer rig_destroy(r)
	m := &r.m
	a, _ := filepath.join({m.project.dir, "Samples", "Imported", "loop.wav"}, context.temp_allocator)
	b, _ := filepath.join({m.project.dir, "Samples", "Recorded", "loop.wav"}, context.temp_allocator)
	for to, k in ([]string{a, b}) {
		os.make_directory_all(filepath.dir(to))
		data, _ := os.read_entire_file(clicks(r, "src.wav", 100 if k == 0 else 90, 4), context.temp_allocator)
		_ = os.write_entire_file(to, data)
		pm.assign_sample(m, k, pm.add_sample(m, to, {sample_rate = SR, channels = 1, frames = 96000 if k == 0 else 128000}))
		pm.set_warp(m, k, {on = true, mode = .Beats, bpm = 100})
	}
	testing.expect(t, warp_ready(r, 0) && warp_ready(r, 1), "rendered")
	testing.expect_value(t, files_in(pm.cache_folder(&m.project, .Warp)), 2)
}

// The sweep: a project gone loses its renderings, and past the budget the
// one closed longest ago; one used today, and what isn't a cache, stay.
@(test)
the_sweep_keeps_the_projects_used_lately :: proc(t: ^testing.T) {
	r := rig_make(t, "cache_sweep")
	defer rig_destroy(r)
	root, _ := filepath.join({r.dir, "Cache"}, context.temp_allocator)
	place :: proc(r: ^Rig, root, name: string, there: bool, age: time.Duration) -> string {
		dir, _ := filepath.join({r.dir, name}, context.temp_allocator)
		if there do os.make_directory_all(dir)
		at := pm.cache_place(root, dir)
		junk(at, "x.wav", 1000, age)
		owner := junk(at, pm.CACHE_OWNER, 0, age)
		_ = os.write_entire_file(owner, transmute([]u8)dir)
		then := time.time_add(time.now(), -age)
		_ = os.change_times(owner, then, then)
		return at
	}
	mine := place(r, root, "Mine.pads", true, 90 * 24 * time.Hour)
	gone := place(r, root, "Gone.pads", false, 0)
	oldest := place(r, root, "Oldest.pads", true, 60 * 24 * time.Hour)
	older := place(r, root, "Older.pads", true, 30 * 24 * time.Hour)
	today := place(r, root, "Today.pads", true, time.Hour)
	other, _ := filepath.join({root, "Something"}, context.temp_allocator)
	junk(other, "y", 5000, 90 * 24 * time.Hour)
	pm.cache_sweep(root, mine, keep = 3500)
	testing.expect(t, !os.exists(gone), "its project gone")
	testing.expect(t, !os.exists(oldest), "closed longest ago")
	testing.expect(t, os.exists(older) && os.exists(today) && os.exists(mine), "within the budget")
	pm.cache_sweep(root, mine, keep = 0)
	testing.expect(t, !os.exists(older) && os.exists(today) && os.exists(mine), "used today, and the open one, stay")
	testing.expect(t, os.exists(other), "not a project's: left alone")
}
