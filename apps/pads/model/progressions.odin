package pads_model

import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"

import fc "fire:core"
import "fire:harmony"

// Progressions (`harmony.Progression`) in files: your own in the settings
// folder (`PROGRESSION_EXT`, as synth presets are), the one in use in the
// project.

// A progression file's extension.
PROGRESSION_EXT :: ".fprog"
// Chunk tag of a progression file.
PROGRESSION_TAG :: fc.Tag{'P', 'R', 'O', 'G'}
// Version of the progression chunk this version writes.
PROGRESSION_VERSION :: 1

// Writes progression `p` (its name, its chords).
write_progression :: proc(w: ^fc.State_Writer, p: ^harmony.Progression) {
	fc.write_string(w, harmony.progression_name(p))
	fc.write_int(w, p.count)
	for c in p.chords[:p.count] {
		fc.write_int(w, c.degree)
		fc.write_u8(w, u8(c.variation))
	}
}

// Reads a progression `write_progression` wrote.
read_progression :: proc(r: ^fc.State_Reader, p: ^harmony.Progression) {
	p^ = {}
	harmony.progression_set_name(p, fc.read_string(r))
	p.count = clamp(fc.read_int(r), 0, harmony.PROGRESSION_CHORDS)
	for &c in p.chords[:p.count] {
		c.degree = clamp(fc.read_int(r), 0, 48)
		c.variation = harmony.Variation(min(fc.read_u8(r), u8(max(harmony.Variation))))
	}
}

// Saves progression `p` as `name` in folder `dir` (made if it is
// missing): its path (temporary allocator).
progression_save :: proc(p: ^harmony.Progression, dir: string, name: string) -> (path: string, err: fc.Error) {
	if strings.trim_space(name) == "" do return "", .Invalid_Argument
	if !os.is_dir(dir) && os.make_directory_all(dir) != nil do return "", .Device_Error
	x := p^
	harmony.progression_set_name(&x, name)
	w: fc.State_Writer
	fc.state_writer_init(&w, context.temp_allocator)
	fc.begin_chunk(&w, PROGRESSION_TAG, PROGRESSION_VERSION)
	write_progression(&w, &x)
	fc.end_chunk(&w)
	data := fc.state_writer_bytes(&w) or_return
	path, _ = filepath.join({dir, strings.concatenate({safe_file_name(name), PROGRESSION_EXT}, context.temp_allocator)}, context.temp_allocator)
	if os.write_entire_file(path, data) != nil do return "", .Device_Error
	return path, .None
}

// Reads the progression at `path`.
progression_read :: proc(path: string) -> (p: harmony.Progression, err: fc.Error) {
	data, rerr := os.read_entire_file(path, context.temp_allocator)
	if rerr != nil do return {}, .Device_Error
	r := fc.state_reader(data)
	c, ok := fc.read_chunk(&r)
	if !ok || c.tag != PROGRESSION_TAG || c.version > PROGRESSION_VERSION do return {}, .Invalid_Data
	cr := fc.chunk_reader(c)
	read_progression(&cr, &p)
	return p, .None
}

// The progressions in folder `dir`: their names, in order (temporary
// allocator).
progression_list :: proc(dir: string) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	h, err := os.open(dir)
	if err != nil do return nil
	defer os.close(h)
	infos, _ := os.read_dir(h, -1, context.temp_allocator)
	for fi in infos do if strings.has_suffix(fi.name, PROGRESSION_EXT) do append(&out, strings.trim_suffix(fi.name, PROGRESSION_EXT))
	slice.sort(out[:])
	return out[:]
}
