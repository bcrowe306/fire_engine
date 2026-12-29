/*
Previewing sounds: a file browser's "play this one", straight to an output.

A `Clip` is a sound in memory, at its own sample rate. `clip_load` reads one
from a file (on any thread but the audio one: it blocks), stretching a loop
to a tempo if asked. A `Player` is a graph node that plays one clip from its
start, once; giving it another replaces the one playing.

	node, player := preview.player_create()
	id, _ := graph.add_node(g, node, 0, 2)
	// ... connect it to a gain, or the output; then, on the control thread:
	clip, err := preview.clip_load("kick.wav")
	if err == .None do preview.player_play(player, clip)
	// each frame of the UI:
	preview.player_poll(player) // frees the clips it has finished with

For a loop that plays in time, give the tempo and a stretcher:

	clip, err := preview.clip_load(path, {loop_bpm = 120, stretch = proc(input, output: [][]f32, sample_rate: f64) -> bool {
		return stretch.stretch_to_fit(input, output, sample_rate)
	}})

The sound starts at the next block, not on a beat, and is read between its
frames linearly: a preview, not a sampler (`fire:sampler`).
*/
package preview

import "core:mem"
import "core:sync"

import "fire:audiofile"
import "fire:core"
import tb "fire:timebase"

// --- clips -------------------------------------------------------------------------------

// A sound to preview: stereo, in memory, at its own sample rate (the player
// reads it at the engine's). Make with `clip_make` or `clip_load`; free
// with `clip_destroy`, until `player_play` takes it.
Clip :: struct {
	data:        [2][]f32,
	frames:      int,
	sample_rate: f64, // Hz
	beats:       f64, // the beats `clip_load` stretched it to (0: as it was)
	stops:       u32, // internal: the player's count of stops when it got this
	allocator:   mem.Allocator, // internal
}

// Makes a sound `output` frames long out of `input` (its pitch kept). False
// if it can't. `fire:stretch`'s `stretch_to_fit` does this.
Stretch_Proc :: #type proc(input, output: [][]f32, sample_rate: f64) -> bool

// How `clip_load` reads a file. The zero value reads it whole, as it is.
Load_Settings :: struct {
	max_seconds: f64,          // cut after this long (0: no limit)
	loop_bpm:    f64,          // fit a loop to this tempo (0: don't): one about 1, 2, 4 … 64 beats long there (`timebase.loop_beats`) is stretched to exactly that
	stretch:     Stretch_Proc, // what stretches it (nil: nothing is)
	cancel:      ^bool,        // set (atomically) by another thread to give up (nil: never)
}

// A silent clip, `frames` long. `allocator` also frees it, wherever that
// happens: with clips made on another thread, it must be one threads can
// share.
clip_make :: proc(frames: int, sample_rate: f64, allocator := context.allocator) -> (^Clip, core.Error) {
	if frames < 0 || !(sample_rate > 0) do return nil, .Invalid_Argument
	c := new(Clip, allocator)
	if c == nil do return nil, .Out_Of_Memory
	c.frames, c.sample_rate, c.allocator = frames, sample_rate, allocator
	for &d in c.data {
		ae: mem.Allocator_Error
		d, ae = make([]f32, frames, allocator)
		if ae != nil {
			clip_destroy(c)
			return nil, .Out_Of_Memory
		}
	}
	return c, .None
}

// Frees a clip (nil: nothing).
clip_destroy :: proc(c: ^Clip) {
	if c == nil do return
	for d in c.data do delete(d, c.allocator)
	free(c, c.allocator)
}

// Reads the WAV or AIFF file at `path` (its first two channels; a mono one
// on both sides) into a clip. Blocks: call it on a thread of its own to
// keep a UI moving. Nil and no error when `settings.cancel` was set
// meanwhile; `.Corrupt` for a file with fewer than two frames. `allocator` as
// for `clip_make`.
clip_load :: proc(path: string, settings := Load_Settings{}, allocator := context.allocator) -> (clip: ^Clip, err: audiofile.Error) {
	cancelled :: proc(s: Load_Settings) -> bool { return s.cancel != nil && sync.atomic_load(s.cancel) }
	a := audiofile.read_file(path, allocator) or_return
	defer audiofile.audio_destroy(&a, allocator)
	if len(a.channels) == 0 || len(a.channels[0]) < 2 || !(a.sample_rate > 0) do return nil, .Corrupt
	if cancelled(settings) do return nil, .None
	frames := len(a.channels[0])
	if settings.max_seconds > 0 do frames = min(frames, int(settings.max_seconds * a.sample_rate))
	src := [2][]f32{a.channels[0][:frames], a.channels[min(1, len(a.channels) - 1)][:frames]}
	if settings.stretch != nil {
		if beats := tb.loop_beats(f64(frames) / a.sample_rate, settings.loop_bpm); beats > 0 {
			c, cerr := clip_make(int(beats * 60 / settings.loop_bpm * a.sample_rate + 0.5), a.sample_rate, allocator)
			if cerr != .None do return nil, .Out_Of_Memory
			if settings.stretch(src[:], c.data[:], a.sample_rate) {
				c.beats = beats
				clip = c
			} else do clip_destroy(c) // (too short to stretch: as it is)
		}
	}
	if clip == nil {
		c, cerr := clip_make(frames, a.sample_rate, allocator)
		if cerr != .None do return nil, .Out_Of_Memory
		for &d, k in c.data do copy(d, src[k])
		clip = c
	}
	if cancelled(settings) {
		clip_destroy(clip)
		return nil, .None
	}
	return
}

// --- the player --------------------------------------------------------------------------

// Plays one clip at a time, from its start, once. Created by
// `player_create`, freed with its node. Fields are internal.
Player :: struct {
	pending:  ^Clip, // atomic: control → audio
	retired:  ^Clip, // atomic: audio → control
	current:  ^Clip, // the audio thread's
	pos:      f64,   // in the clip's frames
	rate:     f64,   // the engine's
	fade:     f32,   // 1 while playing; falls to 0 when stopping
	stops:    u32,   // atomic: counts `player_stop`s; a clip given before the last one fades out
	playing:  bool,  // atomic
	position: int,   // atomic: frames into the clip
}

// Frames a stop fades over.
@(private)
STOP_FADE :: 256

@(private)
player_vtable := core.Node_VTable {
	name = "fire.preview",
	prepare = proc(self: rawptr, cfg: core.Prepare_Config, a: mem.Allocator) -> core.Error {
		(^Player)(self).rate = cfg.sample_rate
		return .None
	},
	process = player_process,
	reset   = proc(self: rawptr) {
		sync.atomic_store(&(^Player)(self).playing, false)
	},
	destroy = proc(self: rawptr, a: mem.Allocator) {
		p := (^Player)(self)
		clip_destroy(p.current)
		clip_destroy(sync.atomic_load(&p.pending))
		clip_destroy(sync.atomic_load(&p.retired))
		free(p, a)
	},
}

// Control thread. A preview node (no inputs, 2 outputs), and the handle that
// drives it, valid as long as the node.
player_create :: proc(allocator := context.allocator) -> (core.Node, ^Player) {
	p := new(Player, allocator)
	return core.node_make(&player_vtable, p, allocator), p
}

// Control thread. Plays `clip` from its start at the next block, in place of
// what is playing. The player owns it from here on (don't use it again); of
// several given before the audio thread looks, the last one plays.
player_play :: proc(p: ^Player, clip: ^Clip) {
	clip.stops = sync.atomic_load(&p.stops)
	clip_destroy(sync.atomic_exchange(&p.pending, clip))
}

// Control thread. Stops, with a short fade (256 frames). A clip that hasn't
// started yet never does.
player_stop :: proc(p: ^Player) {
	clip_destroy(sync.atomic_exchange(&p.pending, nil))
	sync.atomic_add(&p.stops, 1)
}

// Any thread. Whether a clip is playing, or about to.
player_playing :: proc(p: ^Player) -> bool {
	return sync.atomic_load(&p.pending) != nil || sync.atomic_load(&p.playing)
}

// Any thread. How far into its clip it is, in the clip's frames; -1 when it
// isn't playing.
player_position :: proc(p: ^Player) -> int {
	return sync.atomic_load(&p.position) if sync.atomic_load(&p.playing) else -1
}

// Control thread. Frees the clip the player last finished with. Call it
// regularly (each frame of a UI): the next clip given waits until the last
// one replaced was collected.
player_poll :: proc(p: ^Player) {
	clip_destroy(sync.atomic_exchange(&p.retired, nil))
}

// [rt]
@(private)
player_process :: proc(self: rawptr, ctx: ^core.Process_Context) {
	p := (^Player)(self)
	out := ctx.outputs
	// A new clip, once the last one given back has been taken.
	// (Taken with a compare-exchange: the control thread may put a newer
	// one in meanwhile, which then waits for the next call.)
	if next := sync.atomic_load(&p.pending); next != nil && sync.atomic_load(&p.retired) == nil {
		if _, ok := sync.atomic_compare_exchange_strong(&p.pending, next, nil); ok {
			sync.atomic_store(&p.retired, p.current)
			p.current = next
			p.pos, p.fade = 0, 1
			sync.atomic_store(&p.position, 0)
			sync.atomic_store(&p.playing, true)
		}
	}
	c := p.current
	if c == nil || !sync.atomic_load(&p.playing) {
		for ch in out do for &v in ch[:ctx.frames] do v = 0
		return
	}
	step := c.sample_rate / p.rate if p.rate > 0 else 1
	stopping := sync.atomic_load(&p.stops) != c.stops
	for i in 0 ..< ctx.frames {
		at := int(p.pos)
		if at + 1 >= c.frames || p.fade <= 0 {
			for ch in out do for &v in ch[i:ctx.frames] do v = 0
			sync.atomic_store(&p.playing, false)
			break
		}
		f := f32(p.pos - f64(at))
		for ch, k in out {
			src := c.data[min(k, 1)]
			ch[i] = (src[at] + (src[at + 1] - src[at]) * f) * p.fade
		}
		if stopping do p.fade -= 1.0 / STOP_FADE
		p.pos += step
	}
	sync.atomic_store(&p.position, int(p.pos))
}
