package pads_model

import "core:path/filepath"
import "core:slice"
import "core:strings"

import app "app:core"

// Audio files the browser lists (by extension, any case).
AUDIO_EXTS := []string{".wav", ".aif", ".aiff", ".flac", ".mp3", ".ogg"}

// Starts the Library's browser (an `app.Browser`): sounds and MIDI files,
// the favourites in `favorites_file`, or Documents and the project's
// samples if there are none.
browser_init :: proc(b: ^app.Browser, favorites_file := "") {
	defaults := []app.Favorite{
		{name = "Documents", path = app.user_documents_folder(context.temp_allocator)},
		{name = "Project", project = true},
	}
	app.browser_init(b, {favorites_file = favorites_file, defaults = defaults, lists = is_listed, project_folder = project_samples_root})
}

// Whether the browser lists a file: a sound, or a MIDI file (to drag onto
// a pad or the sequence).
is_listed :: proc(name: string) -> bool {
	return is_audio(name) || is_midi(name)
}

// Whether a file is a MIDI file (by its name).
is_midi :: proc(name: string) -> bool {
	ext := strings.to_lower(filepath.ext(name), context.temp_allocator)
	return ext == ".mid" || ext == ".midi"
}

// Whether `name` is an audio file (by its name).
is_audio :: proc(name: string) -> bool {
	ext := strings.to_lower(filepath.ext(name), context.temp_allocator)
	return slice.contains(AUDIO_EXTS, ext)
}
