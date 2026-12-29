package app

import "core:os"
import "core:path/filepath"
import "core:strings"

@(private = "file")
trash_instead: string

// Moves file or folder `path` to the system's Trash (the Recycle Bin, the
// freedesktop Trash), from where the user can put it back. False if it
// couldn't. With `trash_redirect` set, it moves into that folder instead
// (tests, and a run with its own preferences, keep the user's Trash out
// of it).
move_to_trash :: proc(path: string) -> bool {
	if !os.exists(path) do return false
	if trash_instead != "" {
		if os.make_directory_all(trash_instead) != nil && !os.is_dir(trash_instead) do return false
		dest := unique_path(trash_instead, filepath.base(path), context.temp_allocator)
		return os.rename(path, dest) == nil
	}
	return platform_trash(path)
}

// Makes `move_to_trash` move into folder `dir` instead of the system's
// Trash ("": the system's again).
trash_redirect :: proc(dir: string) {
	delete(trash_instead)
	trash_instead = strings.clone(dir)
}
