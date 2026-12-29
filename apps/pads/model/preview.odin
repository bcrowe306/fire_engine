package pads_model

import "core:strings"
import "core:sync"
import "core:thread"

import fc "fire:core"
import "fire:dsp"
import "fire:graph"
import "fire:preview"
import "fire:stretch"

// --- the browser's preview -----------------------------------------------------------------

// The browser's preview: what the engine plays, its volume, and the file
// being decoded (on a thread). Auto-play starts a file when it is
// selected; sync stretches a loop to the tempo while the sequencer plays.
Preview :: struct {
	id, gain_id: graph.Node_Id,
	node:      ^preview.Player,
	volume:    f32, // dB
	sent_db:   f32,
	auto_play: bool,
	sync:      bool,
	path:      string, // the file played (or being decoded)
	loading:   ^Preview_Load,
	// The file's waveform (for the browser) and its length.
	wave:      [PREVIEW_WAVE][2]f32, // min and max per column
	frames:    int,
	rate:      f64,
	beats:     f64, // what sync stretched it to (0: played raw)
}

// Columns of a preview's waveform.
PREVIEW_WAVE :: 256

// A file being decoded for the preview.
Preview_Load :: struct {
	path:   string,
	bpm:    f64, // stretch to this tempo (0: raw)
	clip:   ^preview.Clip,
	wave:   [PREVIEW_WAVE][2]f32,
	done:   bool, // atomic
	cancel: bool, // atomic
	worker: ^thread.Thread,
}

// Longest file a preview decodes, in seconds (the rest is cut).
PREVIEW_MAX_SECONDS :: 600

// [control] Adds the preview's nodes to the graph: player → volume → output.
@(private)
build_preview :: proc(e: ^Engine) -> fc.Error {
	g := e.host.graph
	pv := &e.preview
	node, p := preview.player_create()
	pv.node = p
	pv.id = graph.add_node(g, node, 0, 2) or_return
	pv.gain_id = graph.add_node(g, dsp.gain_create(), 2, 2) or_return
	for c in 0 ..< 2 {
		graph.connect(g, pv.id, c, pv.gain_id, c)
		graph.connect(g, pv.gain_id, c, e.mixer.out_main if e.mixer.built else graph.OUTPUT, c) // (where main plays)
	}
	pv.sent_db = 1 // anything but what it will be
	return .None
}

// Previews file `path`: decodes it on a thread and plays it once it's
// ready (`preview_poll` each frame). With sync on and the sequencer
// playing, a loop is stretched to the tempo first.
preview_play :: proc(e: ^Engine, path: string) {
	pv := &e.preview
	preview_cancel(pv)
	delete(pv.path)
	pv.path = strings.clone(path)
	l := new(Preview_Load)
	l.path = strings.clone(path)
	if pv.sync {
		if _, playing := position(e); playing do l.bpm = e.project.bpm
	}
	pv.loading = l
	l.worker = thread.create_and_start_with_poly_data(l, preview_decode)
}

// Stops the preview (a short fade).
preview_stop :: proc(e: ^Engine) {
	pv := &e.preview
	preview_cancel(pv)
	if pv.node != nil do preview.player_stop(pv.node)
}

// Whether the preview is playing (or about to: decoding).
preview_playing :: proc(e: ^Engine) -> bool {
	pv := &e.preview
	if pv.loading != nil do return true
	return pv.node != nil && preview.player_playing(pv.node)
}

// How far the preview is through its file (0..1), or -1 when it isn't
// playing.
preview_progress :: proc(e: ^Engine) -> f64 {
	pv := &e.preview
	if pv.node == nil || pv.frames <= 0 do return -1
	at := preview.player_position(pv.node)
	return f64(at) / f64(pv.frames) if at >= 0 else -1
}

// Each frame: hands a decoded file to the node, frees the one it gave
// back, and sends the volume.
preview_poll :: proc(e: ^Engine) {
	pv := &e.preview
	if pv.node == nil do return
	preview.player_poll(pv.node)
	if l := pv.loading; l != nil && sync.atomic_load(&l.done) {
		thread.join(l.worker)
		thread.destroy(l.worker)
		pv.loading = nil
		if l.clip != nil {
			pv.wave, pv.frames, pv.rate, pv.beats = l.wave, l.clip.frames, l.clip.sample_rate, l.clip.beats
			preview.player_play(pv.node, l.clip)
			l.clip = nil // (the player's now)
		}
		load_free(l)
	}
	if pv.volume != pv.sent_db {
		graph.set_param(e.host.graph, pv.gain_id, dsp.GAIN_PARAM_DB, f64(pv.volume))
		pv.sent_db = pv.volume
	}
}

// Frees the preview (control side; the graph frees its node).
preview_destroy :: proc(pv: ^Preview) {
	preview_cancel(pv)
	delete(pv.path)
	pv.path = ""
}

@(private)
preview_cancel :: proc(pv: ^Preview) {
	l := pv.loading
	if l == nil do return
	sync.atomic_store(&l.cancel, true)
	thread.join(l.worker)
	thread.destroy(l.worker)
	load_free(l)
	pv.loading = nil
}

@(private)
load_free :: proc(l: ^Preview_Load) {
	preview.clip_destroy(l.clip)
	delete(l.path)
	free(l)
}

// [decode thread] Reads the file, stretches a loop to the tempo if asked,
// and draws its waveform. (On the thread's own allocator, the heap: its
// clip is freed from others.)
@(private)
preview_decode :: proc(l: ^Preview_Load) {
	defer sync.atomic_store(&l.done, true)
	defer free_all(context.temp_allocator)
	c, err := preview.clip_load(l.path, {
		max_seconds = PREVIEW_MAX_SECONDS,
		loop_bpm    = l.bpm,
		stretch     = proc(input, output: [][]f32, sample_rate: f64) -> bool { return stretch.stretch_to_fit(input, output, sample_rate) },
		cancel      = &l.cancel,
	})
	if err != .None || c == nil do return
	// The waveform: each column's lowest and highest (of both channels).
	per := max(c.frames / PREVIEW_WAVE, 1)
	for col in 0 ..< PREVIEW_WAVE {
		lo, hi: f32 = 0, 0
		start := col * c.frames / PREVIEW_WAVE
		for i in start ..< min(start + per, c.frames) {
			for ch in c.data {
				lo = min(lo, ch[i])
				hi = max(hi, ch[i])
			}
		}
		l.wave[col] = {lo, hi}
	}
	l.clip = c
}
