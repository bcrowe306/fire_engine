package pads_model

import "core:fmt"
import "core:hash"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:time"

import app "app:core"

// How much of a project's cache the project doesn't use now is kept
// (renderings for a warp mode or a comp undone, a tempo played before):
// past this, the oldest go.
CACHE_KEEP_BYTES :: 1 << 30

// How much every project's renderings together may come to, where they are
// kept outside the projects: past this, the projects closed longest ago
// lose theirs (made again when they are opened).
CACHE_ALL_BYTES :: 4 << 30

// The file in a project's cache folder that says whose it is.
CACHE_OWNER :: "project.txt"

// Where project folder `dir`'s renderings are kept in `root` (temporary
// allocator): a folder of its own, named for it and where it is.
cache_place :: proc(root, dir: string) -> string {
	full, err := filepath.abs(dir, context.temp_allocator)
	if err != nil do full = dir
	full = strings.trim_prefix(full, "/private") // (macOS: /tmp and /private/tmp are one)
	key := hash.fnv64a(transmute([]u8)full)
	path, _ := filepath.join({root, fmt.tprintf("%s %016x", strings.trim_suffix(filepath.base(full), ".pads"), key)}, context.temp_allocator)
	return path
}

// Gives project `p` its place in `root` ("": its renderings stay in it).
@(private)
project_cache_place :: proc(p: ^Project, root: string) {
	p.cache = "" if root == "" || p.dir == "" else intern(p, cache_place(root, p.dir))
}

// The folder project `p`'s renderings `f` (Warp, Comp) are in (temporary
// allocator; not made).
cache_folder :: proc(p: ^Project, f: Project_Folder) -> string {
	if p.cache == "" do return project_folder(p.dir, f)
	path, _ := filepath.join({p.cache, FOLDER_PARTS[f][1]}, context.temp_allocator)
	return path
}

// Makes project `p`'s cache folder outside it, and says in it whose it is.
@(private)
cache_mark :: proc(p: ^Project) {
	if p.cache == "" do return
	if os.make_directory_all(p.cache) != nil && !os.is_dir(p.cache) do return
	owner, _ := filepath.join({p.cache, CACHE_OWNER}, context.temp_allocator)
	full, err := filepath.abs(p.dir, context.temp_allocator)
	_ = os.write_entire_file(owner, transmute([]u8)(full if err == nil else p.dir))
}

// Removes what `root` keeps for project folder `dir` (the project gone).
cache_forget :: proc(root, dir: string) {
	if root == "" || dir == "" do return
	os.remove_all(cache_place(root, dir))
}

// What a rendering of the file at `path` is named by, besides its name:
// where it is in the project, its size and when it was written. (A project
// made where another was, or a file changed outside, is rendered anew.)
@(private)
source_key :: proc(p: ^Project, path: string) -> u64 {
	size, at: i64
	if fi, err := os.stat(path, context.temp_allocator); err == nil do size, at = fi.size, time.to_unix_nanoseconds(fi.modification_time)
	return hash.fnv64a(transmute([]u8)fmt.tprintf("%s|%d|%d", stored_path(p.dir, path), size, at))
}

// Removes from `root` the folders of projects no longer there, and, past
// `keep` bytes in all, those of the projects closed longest ago. Leaves
// `mine`, any used in the last day (another Pads may have it open), and
// folders that aren't a project's cache. Returns the bytes removed.
cache_sweep :: proc(root, mine: string, keep: i64 = CACHE_ALL_BYTES) -> (removed: i64) {
	h, err := os.open(root)
	if err != nil do return
	infos, _ := os.read_dir(h, -1, context.temp_allocator)
	os.close(h)
	Other :: struct { path: string, size: i64, time: time.Time }
	others := make([dynamic]Other, context.temp_allocator)
	total := folder_bytes(mine) if mine != "" else 0
	for fi in infos {
		if fi.type != .Directory do continue
		path, _ := filepath.join({root, fi.name}, context.temp_allocator)
		if path == mine do continue
		owner, _ := filepath.join({path, CACHE_OWNER}, context.temp_allocator)
		data, rerr := os.read_entire_file(owner, context.temp_allocator)
		if rerr != nil do continue
		size := folder_bytes(path)
		if !os.is_dir(strings.trim_space(string(data))) {
			if os.remove_all(path) == nil do removed += size
			continue
		}
		total += size
		if oi, oerr := os.stat(owner, context.temp_allocator); oerr == nil do append(&others, Other{path, size, oi.modification_time})
	}
	slice.sort_by(others[:], proc(a, b: Other) -> bool { return time.diff(a.time, b.time) > 0 }) // oldest first
	for o in others {
		if total <= keep || time.since(o.time) < 24 * time.Hour do break
		if os.remove_all(o.path) != nil do continue
		total -= o.size
		removed += o.size
	}
	return
}

// Trims project `p`'s cache (its warp and comp renderings): keeps every
// rendering it plays now (its warped pads at the project's tempo and each
// sequence's, its audio parts' comps), and of the rest the newest, up to
// `keep` bytes; removes the others, and what a rendering left half-made.
// Removes an older project's `warped/` and `renders/` (caches nothing
// names now); where renderings are kept outside the project, those an
// earlier Pads left in it too, and other projects' past their share
// (`cache_sweep`). `cache/recording` is left alone. Call with no rendering
// under way (`engine_clear` / `engine_destroy` first). Returns what was
// removed, in bytes.
cache_trim :: proc(p: ^Project, keep: i64 = CACHE_KEEP_BYTES) -> (removed: i64) {
	if p.dir == "" do return
	for old in ([]string{"warped", "renders"}) {
		d, _ := filepath.join({p.dir, old}, context.temp_allocator)
		if os.is_dir(d) {
			removed += folder_bytes(d)
			os.remove_all(d)
		}
	}
	if p.cache != "" {
		for f in ([]Project_Folder{.Warp, .Comp}) {
			d := project_folder(p.dir, f)
			if !os.is_dir(d) do continue
			removed += folder_bytes(d)
			os.remove_all(d)
		}
		d, _ := filepath.join({p.dir, CACHE_FOLDER}, context.temp_allocator)
		if os.is_dir(d) do os.remove(d) // (only if nothing is left in it)
		if os.is_dir(p.cache) do cache_mark(p) // (closed now)
		removed += cache_sweep(filepath.dir(p.cache), p.cache)
	}
	wanted := cache_wanted(p)
	Spare :: struct { path: string, size: i64, time: time.Time }
	spare := make([dynamic]Spare, context.temp_allocator)
	for f in ([]Project_Folder{.Warp, .Comp}) {
		dir := cache_folder(p, f)
		h, err := os.open(dir)
		if err != nil do continue
		infos, _ := os.read_dir(h, -1, context.temp_allocator)
		os.close(h)
		for fi in infos {
			if fi.type == .Directory do continue
			path, _ := filepath.join({dir, fi.name}, context.temp_allocator)
			if strings.has_suffix(fi.name, ".part") { // (a rendering stopped half-way)
				if os.remove(path) == nil do removed += fi.size
				continue
			}
			if path in wanted do continue
			append(&spare, Spare{path, fi.size, fi.modification_time})
		}
	}
	slice.sort_by(spare[:], proc(a, b: Spare) -> bool { return time.diff(b.time, a.time) > 0 }) // newest first (b to a forward: a is newer)
	kept: i64
	for s in spare {
		if kept + s.size <= keep {
			kept += s.size
			continue
		}
		if os.remove(s.path) == nil do removed += s.size
	}
	return
}

// The cache files project `p` plays now (temporary allocator).
@(private)
cache_wanted :: proc(p: ^Project) -> map[string]bool {
	wanted := make(map[string]bool, allocator = context.temp_allocator)
	tempos := make([dynamic]f64, context.temp_allocator)
	append(&tempos, p.bpm)
	for _, slot in p.sequences do if t := sequence_tempo(p, slot); !slice.contains(tempos[:], t) do append(&tempos, t)
	for pad in p.pads {
		if !pad.warp.on do continue
		s := app.store_get(&p.samples, pad.sample)
		if s == nil do continue
		tr := warp_transpose(pad)
		for t in tempos {
			r := warp_ratio(pad, t)
			if r == 1 && tr == 0 do continue
			wanted[warp_path(p, s.path, pad.warp, r, tr)] = true
		}
	}
	for slot in 0 ..< len(p.sequences) do for pad in 0 ..< PADS {
		if p.clips[slot][pad].part == 0 do continue
		wanted[comp_path(p, slot, pad, part_of(p, slot, pad))] = true
	}
	return wanted
}

// The bytes of every file in folder `dir`, its folders' too.
@(private)
folder_bytes :: proc(dir: string) -> (n: i64) {
	h, err := os.open(dir)
	if err != nil do return
	infos, _ := os.read_dir(h, -1, context.temp_allocator)
	os.close(h)
	for fi in infos {
		if fi.type == .Directory {
			sub, _ := filepath.join({dir, fi.name}, context.temp_allocator)
			n += folder_bytes(sub)
		} else do n += fi.size
	}
	return
}
