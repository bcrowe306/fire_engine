package audiofile

import "core:math"
import "core:mem"
import "core:os"
import "core:strings"

// --- whole files -------------------------------------------------------------------------

// A sound held in memory: planar f32, every channel the same length. Free
// with `audio_destroy` (or with the arena it was allocated in).
Audio :: struct {
	channels:    [][]f32,
	sample_rate: f64, // Hz
}

// Reads all of the WAV or AIFF file at `path` into memory, allocated with
// `allocator`: free with `audio_destroy`. A file damaged part way gives what
// could be read of it. Blocks on I/O.
read_file :: proc(path: string, allocator := context.allocator) -> (audio: Audio, err: Error) {
	r := open(path, allocator) or_return
	defer close(r)
	frames := int(r.info.frames)
	a := Audio{sample_rate = r.info.sample_rate}
	ae: mem.Allocator_Error
	a.channels, ae = make([][]f32, r.info.channels, allocator)
	if ae != nil do return {}, .Out_Of_Memory
	for &c in a.channels {
		c, ae = make([]f32, frames, allocator)
		if ae != nil {
			audio_destroy(&a, allocator)
			return {}, .Out_Of_Memory
		}
	}
	n, rerr := read(r, a.channels, frames)
	if rerr != .None && n == 0 {
		audio_destroy(&a, allocator)
		return {}, rerr
	}
	for &c in a.channels do c = c[:n]
	return a, .None
}

// Frees what `read_file` allocated.
audio_destroy :: proc(a: ^Audio, allocator := context.allocator) {
	for c in a.channels do delete(c, allocator)
	delete(a.channels, allocator)
	a^ = {}
}

// Writes `audio` to `path` as a WAV, whole or not at all: into
// `<path>.part`, renamed once it is complete (an existing `path` is
// replaced only then). Blocks on I/O.
write_file :: proc(path: string, audio: Audio, encoding := Sample_Format.Float32) -> Error {
	part, ae := strings.concatenate({path, ".part"})
	if ae != nil do return .Out_Of_Memory
	defer delete(part)
	s := default_writer_settings(audio.sample_rate, len(audio.channels))
	s.encoding = encoding
	w := writer_create(part, s) or_return
	err := writer_write(w, audio.channels, len(audio.channels[0]))
	if cerr := writer_close(w); err == .None do err = cerr
	if err == .None && os.rename(part, path) != nil do err = .Io_Error
	if err != .None do os.remove(part)
	return err
}

// --- levels ------------------------------------------------------------------------------

// The loudest sample of the WAV or AIFF file at `path`, in dB (0: full
// scale; -200: silent). Read a block at a time, so a long file takes little
// memory. Blocks on I/O.
peak_db :: proc(path: string) -> (db: f32, err: Error) {
	peak: f32
	s := scan_open(path) or_return
	defer scan_close(&s)
	for {
		n := scan_next(&s)
		if n == 0 do break
		for c in s.channels do for v in c[:n] do peak = max(peak, abs(v))
	}
	return 20 * f32(math.log10(f64(max(peak, 1e-10)))), .None
}

// The first frame of the WAV or AIFF file at `path` where any channel
// reaches `level_db` (0: full scale), or -1 if none does. Read a block at a
// time. Blocks on I/O.
first_above :: proc(path: string, level_db: f32) -> (frame: i64, err: Error) {
	level := f32(math.pow(10, f64(level_db) / 20))
	s, oerr := scan_open(path)
	if oerr != .None do return -1, oerr
	defer scan_close(&s)
	at: i64
	for {
		n := scan_next(&s)
		if n == 0 do return -1, .None
		for i in 0 ..< n do for c in s.channels do if abs(c[i]) >= level do return at + i64(i), .None
		at += i64(n)
	}
}

// A file read a block at a time.
@(private)
Scan :: struct {
	reader:   ^Reader,
	channels: [][]f32, // SCAN_FRAMES each
}

@(private)
SCAN_FRAMES :: 4096

@(private)
scan_open :: proc(path: string) -> (s: Scan, err: Error) {
	s.reader = open(path) or_return
	s.channels = make([][]f32, s.reader.info.channels)
	for &c in s.channels do c = make([]f32, SCAN_FRAMES)
	return
}

// Frames read into `s.channels`: 0 at the end, or where reading fails.
@(private)
scan_next :: proc(s: ^Scan) -> int {
	n, err := read(s.reader, s.channels, SCAN_FRAMES)
	return n if err == .None else 0
}

@(private)
scan_close :: proc(s: ^Scan) {
	for c in s.channels do delete(c)
	delete(s.channels)
	close(s.reader)
}
