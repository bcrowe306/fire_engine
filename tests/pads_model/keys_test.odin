package test_pads_model

import "core:os"
import "core:path/filepath"
import "core:testing"

import pm "../../apps/pads/model"
import fc "fire:core"
import "fire:harmony"
import kit "fire:testkit"

@(test)
chords_mode_pads :: proc(t: ^testing.T) {
	k := pm.Keys{scale = .Major}
	// Pad 1 (bottom left): I triad; pad 5 (the row above): I 7th; pad 4:
	// IV; bank B's first: V.
	d, v := pm.chords_pad(k, 0, 0)
	testing.expect(t, d == 0 && v == .Triad, "pad 1")
	d, v = pm.chords_pad(k, 0, 4)
	testing.expect(t, d == 0 && v == .Seventh, "pad 5")
	d, v = pm.chords_pad(k, 0, 3)
	testing.expect(t, d == 3 && v == .Triad, "pad 4")
	d, v = pm.chords_pad(k, 1, 15)
	testing.expect(t, d == 7 && v == .Sus2, "bank B, pad 16")
	k.chord_page = 1
	d, v = pm.chords_pad(k, 0, 12)
	testing.expect(t, d == 0 && v == .Second_Inversion, "page 2, pad 13")
	// The play modes keep their values (saved in old files).
	testing.expect_value(t, int(pm.Play_Mode.Velocity), 2)
	testing.expect_value(t, int(pm.Play_Mode.Progressions), 4)
}

@(test)
progression_files_round_trip :: proc(t: ^testing.T) {
	dir, _ := filepath.join({kit.artifacts_root(), "pads_model", "progressions"}, context.temp_allocator)
	os.remove_all(dir)
	p, _ := harmony.progression_parse("ii7 V7 I7 vi", "Mine")
	p.chords[3].variation = .First_Inversion
	path, err := pm.progression_save(&p, dir, "Late: Night")
	testing.expect_value(t, err, fc.Error.None)
	names := pm.progression_list(dir)
	testing.expect(t, len(names) == 1 && names[0] == "Late- Night", "listed by its file's name")
	back, rerr := pm.progression_read(path)
	testing.expect_value(t, rerr, fc.Error.None)
	testing.expect_value(t, harmony.progression_name(&back), "Late: Night")
	testing.expect_value(t, back.count, 4)
	for c, i in p.chords[:p.count] do testing.expect(t, back.chords[i] == c, "chords")
	_, missing := pm.progression_read("/no/such/file.fprog")
	testing.expect(t, missing != .None, "a missing file")
	_, empty := pm.progression_save(&p, dir, "  ")
	testing.expect_value(t, empty, fc.Error.Invalid_Argument)
}

@(test)
the_key_voicing_and_progression_are_saved :: proc(t: ^testing.T) {
	r := rig_make(t, "keys_save")
	defer rig_destroy(r)
	m := &r.m
	testing.expect_value(t, pm.model_new(m, r.dir), fc.Error.None)
	v := &m.project.view
	v.play_mode = .Progressions
	v.keys = {scale = .Hirajoshi, root = 7, octave = 2, no_voice_leading = true, spread = .Drop_2, strum_ms = 35, chord_page = 1, layout = .Chromatic}
	v.progression, _ = harmony.progression_parse("vi IV I V", "Back Porch")
	m.project.pads[2].midi_fx.arp_in_key = true
	testing.expect_value(t, pm.model_save(m), fc.Error.None)
	r2 := rig_make(t, "keys_save_2")
	defer rig_destroy(r2)
	testing.expect_value(t, pm.model_load(&r2.m, m.project.dir), fc.Error.None)
	w := r2.m.project.view
	testing.expect_value(t, w.play_mode, pm.Play_Mode.Progressions)
	testing.expect_value(t, w.keys, v.keys)
	testing.expect_value(t, harmony.progression_name(&w.progression), "Back Porch")
	testing.expect_value(t, w.progression.count, 4)
	testing.expect_value(t, w.progression.chords[0].degree, 5)
	testing.expect(t, r2.m.project.pads[2].midi_fx.arp_in_key && !r2.m.project.pads[1].midi_fx.arp_in_key, "pad 3's arpeggiator In key")
}

// A project from before the project key (v40): Keyboard mode with its
// chords on (D dorian, an octave down) opens in Chords mode, its key the
// project key, voice leading on.
@(test)
an_old_keyboard_project_opens_in_chords_mode :: proc(t: ^testing.T) {
	r := rig_make(t, "keys_v40")
	defer rig_destroy(r)
	dir, _ := filepath.join({r.dir, "Old.pads"}, context.temp_allocator)
	testing.expect_value(t, os.make_directory(dir), nil)
	file, _ := filepath.join({dir, "project.fire"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(file, #load("fixtures/keyboard_v40.pads/project.fire")) == nil, "the fixture copied")
	testing.expect_value(t, pm.model_load(&r.m, dir), fc.Error.None)
	v := r.m.project.view
	testing.expect_value(t, v.play_mode, pm.Play_Mode.Chords)
	testing.expect(t, v.keys.scale == .Dorian && v.keys.root == 2 && v.keys.octave == -1, "the key kept")
	testing.expect(t, !v.keys.no_voice_leading && v.keys.spread == .Close && v.keys.strum_ms == 0, "voicing: the defaults")
	testing.expect_value(t, v.selected, 3)
	testing.expect_value(t, v.progression.count, 0)
}

// Strum: a chord's notes come through the router a strum apart (in
// frames, low note first), the same at any block size, without
// allocating; their note-offs keep the order.
@(test)
strum_offsets_a_chords_notes_by_frames :: proc(t: ^testing.T) {
	Run :: struct { frame: i64, on: bool }
	run :: proc(t: ^testing.T, blocks: kit.Block_Pattern) -> [dynamic]Run {
		node, r := pm.router_create()
		defer fc.node_destroy(&node)
		r.midi_out[0] = {on = true, channel = 0, key = 36}
		r.out_port[0] = 0
		// C E G, 20 ms apart; let go 50 ms after.
		for p, i in ([3]i8{0, 4, 7}) {
			pm.router_push(r, {pad = 0, on = true, velocity = 1, pitch = p, keyboard = true, delay_ms = 20 * f32(i)})
		}
		for p, i in ([3]i8{0, 4, 7}) {
			pm.router_push(r, {pad = 0, on = false, pitch = p, keyboard = true, delay_ms = 50 + 20 * f32(i)})
		}
		cfg := kit.default_render_config()
		cfg.out_channels = 0
		cfg.tail_frames = 6000
		cfg.blocks = blocks
		_, rep := kit.render(&node, kit.buffer_make(0, 0, 48_000, context.temp_allocator), cfg, context.temp_allocator)
		kit.expect_clean_render(t, rep)
		testing.expect_value(t, rep.rt_allocations, 0)
		out := make([dynamic]Run, context.temp_allocator)
		for e in rep.events_out {
			if m, ok := e.payload.(fc.Midi_Raw); ok do append(&out, Run{i64(e.time), m.bytes[0] & 0xF0 == 0x90})
		}
		return out
	}
	want := [6]Run{{0, true}, {960, true}, {1920, true}, {2400, false}, {3360, false}, {4320, false}}
	for blocks in ([]kit.Block_Pattern{kit.Fixed_Blocks{512}, kit.Fixed_Blocks{1}, kit.Fixed_Blocks{37}, kit.Random_Blocks{seed = 7, min = 0, max = 512}}) {
		got := run(t, blocks)
		testing.expectf(t, len(got) == len(want), "%v: six notes (%v)", blocks, got[:])
		if len(got) != len(want) do continue
		for w, i in want do testing.expectf(t, got[i] == w, "%v: note %d at %v (want %v)", blocks, i, got[i], w)
	}
}

// A strummed chord recorded: each note where it sounded, a strum apart.
@(test)
a_strummed_chord_records_with_its_offsets :: proc(t: ^testing.T) {
	r := blips(t, "keys_strum_rec")
	defer rig_destroy(r)
	m := &r.m
	c: pm.Capture
	defer pm.capture_destroy(&c)
	pm.capture_arm(m, &c, true)
	pm.play(&m.engine)
	render(r, 24_000) // beat 1 (120 bpm)
	for p, i in ([3]i8{0, 4, 7}) do pm.hit(&m.engine, 0, true, 0.8, p, keyboard = true, delay_ms = 25 * f32(i))
	render(r, 12_000)
	for p, i in ([3]i8{0, 4, 7}) do pm.hit(&m.engine, 0, false, 0, p, keyboard = true, delay_ms = 25 * f32(i))
	render(r, 12_000)
	pm.capture_poll(m, &c)
	pm.capture_arm(m, &c, false)
	s := pm.current_sequence(m)
	testing.expectf(t, len(s.notes) == 3, "three notes (%v)", s.notes)
	if len(s.notes) != 3 do return
	starts: [3]f64
	for n in s.notes do starts[clamp((int(n.pitch) + 1) / 4, 0, 2)] = n.start
	// 25 ms is 0.05 of a beat at 120 bpm.
	testing.expectf(t, abs(starts[1] - starts[0] - 0.05) < 0.003 && abs(starts[2] - starts[1] - 0.05) < 0.003, "a strum apart (%v)", starts)
}
