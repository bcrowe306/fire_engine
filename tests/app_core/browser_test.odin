package test_app_core

import "core:log"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"

import app "app:core"

@(private = "file")
is_wav :: proc(name: string) -> bool {
	return strings.equal_fold(filepath.ext(name), ".wav")
}

@(private = "file")
project_audio :: proc(dir: string) -> string {
	p, _ := filepath.join({dir, "Audio"}, context.temp_allocator)
	return p
}

// A folder tree to browse: Drums/Kicks/kick.wav, Drums/snare.wav,
// Loops/loop.wav, a link to Loops, and a text file (not listed).
@(private = "file")
sample_tree :: proc(dir: string) -> (root: string, linked: bool) {
	root, _ = filepath.join({dir, "tree"}, context.temp_allocator)
	for d in ([]string{"Drums/Kicks", "Loops", ".hidden"}) {
		p, _ := filepath.join({root, d}, context.temp_allocator)
		os.make_directory_all(p)
	}
	put :: proc(root, rel: string) {
		dst, _ := filepath.join({root, rel}, context.temp_allocator)
		_ = os.write_entire_file(dst, {1, 2, 3})
	}
	put(root, "Drums/Kicks/Kick 808.wav")
	put(root, "Drums/snare.WAV")
	put(root, "Loops/loop.wav")
	put(root, ".hidden/kick secret.wav")
	notes, _ := filepath.join({root, "notes.txt"}, context.temp_allocator)
	_ = os.write_entire_file(notes, transmute([]u8)string("not audio"))
	loops, _ := filepath.join({root, "Loops"}, context.temp_allocator)
	link, _ := filepath.join({root, "Linked Loops"}, context.temp_allocator)
	linked = os.symlink(loops, link) == nil // Windows may not allow it
	return
}

@(test)
the_browser_navigates_a_tree_with_history :: proc(t: ^testing.T) {
	dir := scratch("browser_nav")
	root, linked := sample_tree(dir)
	b: app.Browser
	app.browser_init(&b, {lists = is_wav, defaults = {{name = "Start", path = dir}, {name = "Project", project = true}}})
	defer app.browser_destroy(&b)
	// A new browser starts in its first favourite.
	testing.expect_value(t, len(b.favorites), 2)
	testing.expect(t, b.favorites[1].project, "the project's tab")

	app.browser_go(&b, root)
	rows := app.browser_rows(&b)
	names := make([dynamic]string, context.temp_allocator)
	for e in rows do append(&names, e.name)
	// Folders first (the link to a folder too), then audio; no hidden or text files.
	if linked {
		testing.expectf(t, len(rows) == 3 && rows[0].name == "Drums" && rows[1].name == "Linked Loops" && rows[1].is_dir && rows[2].name == "Loops", "the root: %v", names)
	} else {
		testing.expectf(t, len(rows) == 2 && rows[0].name == "Drums" && rows[1].name == "Loops", "the root (no link): %v", names)
	}

	// Into Drums, then up: the root again (up used to read freed memory).
	drums := rows[0].path
	app.browser_go(&b, drums)
	testing.expect_value(t, filepath.base(b.root), "Drums")
	testing.expect(t, app.browser_up(&b), "up")
	testing.expect_value(t, b.root, root)
	// Back to Drums, back to the root, forward to Drums.
	testing.expect(t, app.browser_back(&b), "back")
	testing.expect_value(t, filepath.base(b.root), "Drums")
	testing.expect(t, app.browser_back(&b), "back again")
	testing.expect_value(t, b.root, root)
	testing.expect(t, app.browser_forward(&b), "forward")
	testing.expect_value(t, filepath.base(b.root), "Drums")
	// The path, as clickable parts, ends with the root.
	crumbs := app.browser_crumbs(&b)
	testing.expect(t, len(crumbs) >= 2 && crumbs[len(crumbs) - 1].name == "Drums" && crumbs[len(crumbs) - 2].name == "tree", "crumbs")

	// The tree: open Drums and Kicks in place; the keyboard walks the rows.
	app.browser_go(&b, root)
	app.browser_expand(&b, drums, true)
	kicks, _ := filepath.join({drums, "Kicks"}, context.temp_allocator)
	app.browser_expand(&b, kicks, true)
	rows = app.browser_rows(&b)
	clear(&names)
	for e in rows do append(&names, e.name)
	testing.expectf(t, len(rows) == (6 if linked else 5), "open folders show inside: %v", names)
	testing.expect(t, rows[1].name == "Kicks" && rows[1].depth == 1 && rows[2].name == "Kick 808.wav" && rows[2].depth == 2 && rows[3].name == "snare.WAV", "indented")
	e, _ := app.browser_step(&b, rows, 1)
	testing.expect_value(t, e.name, "Drums") // nothing was selected: the first
	e, _ = app.browser_step(&b, rows, 2)
	testing.expect_value(t, e.name, "Kick 808.wav")
	e, _ = app.browser_step(&b, rows, 100)
	testing.expect_value(t, e.name, "Loops") // stops at the end
	app.browser_toggle(&b, drums)
	testing.expect_value(t, len(app.browser_rows(&b)), 3 if linked else 2)
}

@(test)
favorites_are_tabs_that_persist :: proc(t: ^testing.T) {
	dir := scratch("browser_favs")
	root, _ := sample_tree(dir)
	file, _ := filepath.join({dir, "favorites.txt"}, context.temp_allocator)
	loops, _ := filepath.join({root, "Loops"}, context.temp_allocator)
	{
		b: app.Browser
		app.browser_init(&b, {favorites_file = file, project_folder = project_audio, defaults = {{name = "Start", path = dir}, {name = "Project", project = true}}})
		defer app.browser_destroy(&b)
		i := app.favorite_add(&b, loops)
		testing.expect_value(t, b.favorites[i].name, "Loops")
		testing.expect_value(t, app.favorite_add(&b, loops), i) // once
		testing.expect(t, app.is_favorite(&b, loops), "a favourite")
		app.favorite_rename(&b, i, "My loops")
		app.favorite_move(&b, i, 0)
		app.browser_set_tab(&b, 0)
		testing.expect_value(t, b.root, loops)
		testing.expect_value(t, len(app.browser_rows(&b)), 1)
		// The project tab follows the project.
		app.browser_set_project(&b, dir)
		testing.expect_value(t, app.favorite_dir(&b, 2), project_audio(dir))
		testing.expect(t, app.favorites_save(&b, file), "saved")
	}
	b: app.Browser
	app.browser_init(&b, {favorites_file = file, project_folder = project_audio, defaults = {{name = "Start", path = dir}, {name = "Project", project = true}}})
	defer app.browser_destroy(&b)
	testing.expect_value(t, len(b.favorites), 3)
	testing.expect(t, b.favorites[0].name == "My loops" && b.favorites[0].path == loops, "the order and names come back")
	testing.expect(t, b.favorites[2].project, "the project tab too")
	app.favorite_remove(&b, 0)
	testing.expect_value(t, len(b.favorites), 2)
	app.favorite_remove(&b, 0)
	app.favorite_remove(&b, 0) // the last one stays
	testing.expect_value(t, len(b.favorites), 1)
}

@(test)
search_finds_files_in_every_folder_under_the_tab :: proc(t: ^testing.T) {
	dir := scratch("browser_search")
	root, _ := sample_tree(dir)
	// (Its thread has an allocator of its own: what it found was once freed
	// with this one's.)
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	track.bad_free_callback = mem.tracking_allocator_bad_free_callback_add_to_array
	context.allocator = mem.tracking_allocator(&track)
	defer {
		testing.expect_value(t, len(track.bad_free_array), 0)
		testing.expect_value(t, len(track.allocation_map), 0)
	}
	b: app.Browser
	app.browser_init(&b, {lists = is_wav, defaults = {{name = "Start", path = dir}, {name = "Project", project = true}}})
	defer app.browser_destroy(&b)
	app.favorite_add(&b, root)
	app.browser_set_tab(&b, 2)
	app.browser_search(&b, "KICK")
	deadline := time.tick_now()
	for !app.search_done(&b.search) && time.tick_since(deadline) < 5 * time.Second do time.sleep(time.Millisecond)
	res := app.search_results(&b.search)
	testing.expectf(t, len(res) == 1 && filepath.base(res[0].path) == "Kick 808.wav", "one kick, not the hidden one (%v)", len(res))
	if len(res) == 1 {
		rel, _ := filepath.join({"Drums", "Kicks", "Kick 808.wav"}, context.temp_allocator)
		testing.expect_value(t, res[0].name, rel)
	}
	testing.expect(t, sync.atomic_load(&b.search.scanned) > 0, "it looked")
	// A new query replaces it; "" stops it.
	app.browser_search(&b, "loop")
	for !app.search_done(&b.search) && time.tick_since(deadline) < 5 * time.Second do time.sleep(time.Millisecond)
	testing.expect_value(t, len(app.search_results(&b.search)), 1) // the link isn't followed twice
	app.browser_search(&b, "")
	testing.expect_value(t, len(app.search_results(&b.search)), 0)
	// How fast it looks: the engine's sources (thousands of files, no audio).
	cwd, _ := os.get_working_directory(context.temp_allocator)
	src, _ := filepath.join({cwd, "f_engine"}, context.temp_allocator)
	if os.is_dir(src) {
		app.browser_go(&b, src)
		t0 := time.tick_now()
		app.browser_search(&b, "nothing-is-called-this")
		for !app.search_done(&b.search) && time.tick_since(t0) < 20 * time.Second do time.sleep(time.Millisecond)
		ms := time.duration_milliseconds(time.tick_since(t0))
		n := sync.atomic_load(&b.search.scanned)
		log.infof("search: %d files and folders in %.1f ms (%.0f per ms)", n, ms, f64(n) / max(ms, 0.001))
		testing.expect(t, app.search_done(&b.search) && n > 100, "it got through them")
	}
}
