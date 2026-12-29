package app

import "core:fmt"
import "core:hash"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:time"

// The file in a document's cache folder that says whose it is: the
// document's full path. Its time is when it was last marked. (Users have
// folders with it: the name stays.)
CACHE_OWNER :: "project.txt"

// Where what an app can make again for `document` (its file or folder) is
// kept in `root`, the app's cache folder: a folder of its own, named for
// the document (without `suffix`, its extension) and where it is.
// Temporary allocator; not made. (Users have these folders: the names stay.)
cache_place :: proc(root, document: string, suffix := "") -> string {
	full, err := filepath.abs(document, context.temp_allocator)
	if err != nil do full = document
	full = strings.trim_prefix(full, "/private") // (macOS: /tmp and /private/tmp are one)
	key := hash.fnv64a(transmute([]u8)full)
	path, _ := filepath.join({root, fmt.tprintf("%s %016x", strings.trim_suffix(filepath.base(full), suffix), key)}, context.temp_allocator)
	return path
}

// Makes the cache folder `place` (`cache_place`) and says in it that it is
// `document`'s, used now: what `cache_sweep` goes by. Call it when making
// something in it, and when closing the document.
cache_mark :: proc(place, document: string) {
	if place == "" do return
	if os.make_directory_all(place) != nil && !os.is_dir(place) do return
	owner, _ := filepath.join({place, CACHE_OWNER}, context.temp_allocator)
	full, err := filepath.abs(document, context.temp_allocator)
	_ = os.write_entire_file(owner, transmute([]u8)(full if err == nil else document))
}

// Removes what `root` keeps for `document` (the document gone). `suffix`
// as `cache_place` had it.
cache_forget :: proc(root, document: string, suffix := "") {
	if root == "" || document == "" do return
	os.remove_all(cache_place(root, document, suffix))
}

// Removes from `root` the folders of documents (folders themselves) no
// longer there, and, past `keep` bytes in all, those of the ones closed
// longest ago. Leaves `mine` (the open document's; "" for none), any
// marked in the last day (another run of the app may have it open), and
// folders that aren't a document's cache. Returns the bytes removed.
cache_sweep :: proc(root, mine: string, keep: i64) -> (removed: i64) {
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
