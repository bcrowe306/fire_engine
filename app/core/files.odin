package app

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"

import fc "fire:core"

// The user's Documents folder, or their home if they have none.
user_documents_folder :: proc(allocator := context.allocator) -> string {
	home := os.get_env("HOME", context.temp_allocator)
	if home == "" do home = os.get_env("USERPROFILE", context.temp_allocator)
	docs, _ := filepath.join({home, "Documents"}, context.temp_allocator)
	return strings.clone(docs if os.is_dir(docs) else home, allocator)
}

// The folder above `dir` (temporary allocator), or "" at the top of the
// file system.
parent_of :: proc(dir: string) -> string {
	d := strings.trim_right(dir, "/\\")
	if d == "" do return ""
	parent := filepath.dir(d) // a view of `d`: copied before anything frees it
	if parent == "" || parent == "." || parent == d do return ""
	return strings.clone(parent, context.temp_allocator)
}

// A path for a new file named `name` in folder `dir`: `dir/name`, or
// `dir/name 2.ext`, `dir/name 3.ext`... whichever is free. Makes nothing.
unique_path :: proc(dir, name: string, allocator := context.allocator) -> string {
	p, _ := filepath.join({dir, name}, context.temp_allocator)
	ext := filepath.ext(name)
	stem := strings.trim_suffix(name, ext)
	for n := 2; os.exists(p); n += 1 {
		p, _ = filepath.join({dir, fmt.tprintf("%s %d%s", stem, n, ext)}, context.temp_allocator)
	}
	return strings.clone(p, allocator)
}

// Copies folder `from` into `to` (made if missing), its folders too, but
// not what is named in `skip` directly inside `from`. Files already there
// are written over; an error leaves what was copied.
copy_tree :: proc(from, to: string, skip: []string = nil) -> fc.Error {
	if os.make_directory_all(to) != nil && !os.is_dir(to) do return .Device_Error
	h, err := os.open(from)
	if err != nil do return .Device_Error
	infos, _ := os.read_dir(h, -1, context.temp_allocator)
	os.close(h)
	for fi in infos {
		if slice.contains(skip, fi.name) do continue
		src, _ := filepath.join({from, fi.name}, context.temp_allocator)
		dst, _ := filepath.join({to, fi.name}, context.temp_allocator)
		if fi.type == .Directory {
			copy_tree(src, dst) or_return
			continue
		}
		data, rerr := os.read_entire_file(src, context.temp_allocator)
		if rerr != nil do return .Device_Error
		if os.write_entire_file(dst, data) != nil do return .Device_Error
	}
	return .None
}

// The bytes of every file in folder `dir`, its folders' too (0 if it
// can't be read).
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
