package test_harmony

import "core:fmt"
import "core:strings"
import "core:testing"

import "fire:harmony"

// The chord's notes as a slice (temporary).
@(private = "file")
notes_of :: proc(c: harmony.Chord_Notes) -> []int {
	out := make([]int, c.count, context.temp_allocator)
	for i in 0 ..< c.count do out[i] = c.pitches[i]
	return out
}

@(private = "file")
same :: proc(a: []int, b: []int) -> bool {
	if len(a) != len(b) do return false
	for x, i in a do if b[i] != x do return false
	return true
}

// The pitches of row `row` of an 8-wide grid, cells 0..<`n`.
@(private = "file")
row_pitches :: proc(k: harmony.Key, l: harmony.Grid_Layout, row, n: int) -> []int {
	out := make([]int, n, context.temp_allocator)
	for c in 0 ..< n do out[c] = harmony.grid_note(k, l, c, row, 8).pitch
	return out
}

@(test)
a_major_keys_chords_are_its_own_notes :: proc(t: ^testing.T) {
	k := harmony.Key{scale = .Major} // C major
	want := [7]string{"I C", "ii Dm", "iii Em", "IV F", "V G", "vi Am", "vii° Bdim"}
	for w, d in want {
		c := harmony.chord_build(k, d, .Triad)
		testing.expectf(t, c.ok, "degree %d makes a triad", d)
		testing.expect_value(t, harmony.chord_name(k, c), w)
		for p in notes_of(c.notes) do testing.expectf(t, harmony.in_key(k, p), "degree %d: %d in the key", d, p)
	}
	sevenths := [7]string{"Imaj7 Cmaj7", "ii7 Dm7", "iii7 Em7", "IVmaj7 Fmaj7", "V7 G7", "vi7 Am7", "viiø7 Bm7b5"}
	for w, d in sevenths do testing.expect_value(t, harmony.chord_name(k, harmony.chord_build(k, d, .Seventh)), w)
	testing.expect(t, same(notes_of(harmony.chord_build(k, 1, .Seventh).notes), {2, 5, 9, 12}), "Dm7: D F A C")
	testing.expect_value(t, harmony.chord_name(k, harmony.chord_build(k, 0, .Sus4)), "Isus4 Csus4")
	testing.expect_value(t, harmony.chord_name(k, harmony.chord_build(k, 1, .Sus2)), "IIsus2 Dsus2")
	testing.expect_value(t, harmony.chord_name(k, harmony.chord_build(k, 0, .Add9)), "Iadd9 Cadd9")
	testing.expect_value(t, harmony.chord_name(k, harmony.chord_build(k, 1, .Sixth)), "ii6 Dm6")
	// What the key can't make: E's sus4 needs A (yes) and B (yes); B's sus4
	// needs F# (no). E's add9 needs F# (no).
	testing.expect(t, harmony.chord_build(k, 2, .Sus4).ok, "Esus4")
	testing.expect(t, !harmony.chord_build(k, 6, .Sus4).ok, "no Bsus4 in C major")
	testing.expect_value(t, harmony.chord_name(k, harmony.chord_build(k, 2, .Add9)), "–")
	// Past the key's notes: octaves up.
	testing.expect(t, same(notes_of(harmony.chord_build(k, 7, .Triad).notes), {12, 16, 19}), "degree 7: C an octave up")
	// The octave moves them all.
	k.octave = -1
	testing.expect(t, same(notes_of(harmony.chord_build(k, 0, .Triad).notes), {-12, -8, -5}), "an octave down")
}

@(test)
other_scales_chords_and_names :: proc(t: ^testing.T) {
	// Harmonic minor (A): III is augmented, vii a diminished 7th.
	k := harmony.Key{scale = .Harmonic_Minor, root = 9}
	testing.expect_value(t, harmony.chord_name(k, harmony.chord_build(k, 2, .Triad)), "III+ Caug")
	testing.expect_value(t, harmony.chord_name(k, harmony.chord_build(k, 6, .Seventh)), "vii°7 G#dim7")
	testing.expect_value(t, harmony.chord_name(k, harmony.chord_build(k, 0, .Seventh)), "imaj7 Am(maj7)")
	// Flat keys are spelled with flats: F major's IV, D minor's VI.
	f := harmony.Key{scale = .Major, root = 5}
	testing.expect_value(t, harmony.chord_name(f, harmony.chord_build(f, 3, .Triad)), "IV Bb")
	testing.expect_value(t, harmony.key_name(f), "F major")
	d := harmony.Key{scale = .Minor, root = 2}
	testing.expect_value(t, harmony.chord_name(d, harmony.chord_build(d, 5, .Triad)), "VI Bb")
	// A major pentatonic has five degrees: D (its second) has no third,
	// so no triad, but a sus4 (D G A); its numerals go by semitones.
	p := harmony.Key{scale = .Major_Pentatonic}
	testing.expect_value(t, harmony.scale_size(p.scale), 5)
	testing.expect(t, harmony.chord_build(p, 0, .Triad).ok, "C")
	testing.expect(t, !harmony.chord_build(p, 1, .Triad).ok, "no D triad")
	testing.expect_value(t, harmony.chord_name(p, harmony.chord_build(p, 1, .Triad)), "–")
	testing.expect_value(t, harmony.chord_name(p, harmony.chord_build(p, 1, .Sus4)), "IIsus4 Dsus4")
	testing.expect_value(t, harmony.chord_name(p, harmony.chord_build(p, 4, .Triad)), "vi Am")
	// Whole tone: augmented triads only.
	w := harmony.Key{scale = .Whole_Tone}
	for d in 0 ..< 6 do testing.expectf(t, harmony.chord_build(w, d, .Triad).quality == .Augmented, "whole tone %d: augmented", d)
	// Every scale: every chord made is of the key's own notes.
	for s in harmony.Scale do for d in 0 ..< harmony.scale_size(s) do for v in harmony.Variation {
		key := harmony.Key{scale = s, root = 4}
		c := harmony.chord_build(key, d, v)
		if !c.ok do continue
		for x in notes_of(c.notes) do testing.expectf(t, harmony.in_key(key, x), "%v degree %d %v: %d in the key", s, d, v, x)
		testing.expectf(t, harmony.chord_name(key, c) != "–", "%v degree %d %v named", s, d, v)
	}
	// The scales added keep the old ones' values (saved in old files).
	testing.expect_value(t, int(harmony.Scale.Blues), 8)
	testing.expect_value(t, len(harmony.Scale), 20)
}

@(test)
inversions_spread_and_voice_leading :: proc(t: ^testing.T) {
	k := harmony.Key{scale = .Major}
	first := harmony.chord_build(k, 0, .First_Inversion)
	testing.expect(t, same(notes_of(first.notes), {4, 7, 12}), "C/E: E G C")
	testing.expect_value(t, harmony.chord_name(k, first), "I/3 C/E")
	second := harmony.chord_build(k, 0, .Second_Inversion)
	testing.expect(t, same(notes_of(second.notes), {7, 12, 16}), "C/G: G C E")
	testing.expect_value(t, harmony.chord_symbol(k, second), "C/G")
	// Spread: open (the second note up), wide (drop 2).
	c := harmony.chord_build(k, 0, .Triad).notes
	testing.expect(t, same(notes_of(harmony.spread_chord(c, .Open)), {0, 7, 16}), "open: C G E")
	testing.expect(t, same(notes_of(harmony.spread_chord(c, .Drop_2)), {-8, 0, 7}), "drop 2: E C G")
	testing.expect(t, same(notes_of(harmony.spread_chord(c, .Close)), {0, 4, 7}), "close")
	// Voice leading: after C, F as C F A (its second inversion); after
	// that, G as B D G; nothing before: as built.
	f := harmony.chord_build(k, 3, .Triad).notes
	led := harmony.voice_lead(f, c)
	testing.expectf(t, same(notes_of(led), {0, 5, 9}), "F after C: C F A (%v)", notes_of(led))
	g := harmony.voice_lead(harmony.chord_build(k, 4, .Triad).notes, led)
	testing.expectf(t, same(notes_of(g), {-1, 2, 7}), "G after F: B D G (%v)", notes_of(g))
	testing.expect(t, same(notes_of(harmony.voice_lead(f, {})), {5, 9, 12}), "F with none before")
	// chord_voiced: voice leading off plays root position; an inversion
	// variation keeps its inversion either way.
	testing.expect(t, same(notes_of(harmony.chord_voiced(k, 3, .Triad, c)), {0, 5, 9}), "voiced, led")
	testing.expect(t, same(notes_of(harmony.chord_voiced(k, 3, .Triad, c, lead = false)), {5, 9, 12}), "voiced, root position")
	testing.expect(t, same(notes_of(harmony.chord_voiced(k, 0, .First_Inversion, f)), {4, 7, 12}), "an inversion stays")
	testing.expect(t, same(notes_of(harmony.chord_voiced(k, 0, .Triad, {}, spread = .Open)), {0, 7, 16}), "voiced, open")
	testing.expect_value(t, harmony.chord_voiced(harmony.Key{scale = .Major_Pentatonic}, 1, .Triad, c).count, 0)
	// A 7th from a triad: still near.
	g7 := harmony.voice_lead(harmony.chord_build(k, 4, .Seventh).notes, c)
	for p in notes_of(g7) do testing.expectf(t, p >= -5 && p <= 12, "G7 near C (%v)", notes_of(g7))
}

@(test)
notes_snap_to_the_key :: proc(t: ^testing.T) {
	testing.expect_value(t, harmony.key_mask({scale = .Major}), 0b1010_1011_0101)
	testing.expect_value(t, harmony.snap_to_key(0, 6), 6) // (no key: any note)
	// In key: to the nearest note of the key (a tie: the lower).
	mask := harmony.key_mask(harmony.Key{scale = .Major})
	testing.expect_value(t, harmony.snap_to_key(mask, 1), 0)
	testing.expect_value(t, harmony.snap_to_key(mask, 6), 5)
	testing.expect_value(t, harmony.snap_to_key(mask, 7), 7)
	testing.expect_value(t, harmony.snap_to_key(mask, 13), 12) // (an octave up too)
	testing.expect_value(t, harmony.snap_to_key(mask, -2), -3) // (and down: Bb, between A and B, to A)
	e := harmony.key_mask(harmony.Key{scale = .Major, root = 4}) // E major: F#
	testing.expect_value(t, harmony.snap_to_key(e, 5), 4)
	testing.expect_value(t, harmony.snap_to_key(e, 6), 6)
}

@(test)
progressions_parse_and_the_bank :: proc(t: ^testing.T) {
	p, ok := harmony.progression_parse("I V vi IV", "Test")
	testing.expect(t, ok && p.count == 4, "four chords")
	degrees := [4]int{0, 4, 5, 3}
	for c, i in p.chords[:p.count] do testing.expect(t, c.degree == degrees[i] && c.variation == .Triad, "degrees")
	testing.expect_value(t, harmony.progression_name(&p), "Test")
	q, _ := harmony.progression_parse("ii7 V/3 Isus4 IVadd9 vi6 iii/5 viisus2")
	want := [7]harmony.Prog_Chord{{1, .Seventh}, {4, .First_Inversion}, {0, .Sus4}, {3, .Add9}, {5, .Sixth}, {2, .Second_Inversion}, {6, .Sus2}}
	for w, i in want do testing.expectf(t, q.chords[i] == w, "chord %d: %v", i, q.chords[i])
	_, bad := harmony.progression_parse("I X IV")
	testing.expect(t, !bad, "X is no numeral")
	_, long := harmony.progression_parse("I I I I I I I I I I I I I I I I I")
	testing.expect(t, !long, "17 chords are too many")
	// The bank: about 40, every one parses, names unique, styles known.
	testing.expect(t, len(harmony.BUILTIN_PROGRESSIONS) >= 40, "about 40 built in")
	for b, i in harmony.BUILTIN_PROGRESSIONS {
		x, good := harmony.progression_parse(b.chords, b.name)
		testing.expectf(t, good && x.count >= 2, "%s parses", b.name)
		known := false
		for s in harmony.PROGRESSION_STYLES do if s == b.style do known = true
		testing.expectf(t, known, "%s: style %s", b.name, b.style)
		for c, j in harmony.BUILTIN_PROGRESSIONS do if j != i do testing.expectf(t, c.name != b.name, "%s twice", b.name)
	}
	// In a key: C major's I V vi IV, and in A minor the same numerals.
	k := harmony.Key{scale = .Major}
	names := [4]string{"I C", "V G", "vi Am", "IV F"}
	for n, i in names do testing.expect_value(t, harmony.chord_name(k, harmony.progression_chord(k, &p, i)), n)
	am := harmony.Key{scale = .Minor, root = 9}
	testing.expect_value(t, harmony.chord_name(am, harmony.progression_chord(am, &p, 1)), "v Em")
}

@(test)
a_keys_layouts_on_a_grid :: proc(t: ^testing.T) {
	c_major := harmony.Key{scale = .Major, octave = -2}
	// Fourths: C two octaves down at the bottom left, the key's notes along
	// a row, each row a fourth (three of the key's notes) up.
	testing.expect_value(t, harmony.grid_row_step(c_major, .Fourths, 8), 3)
	testing.expect(t, same(row_pitches(c_major, .Fourths, 0, 8), []int{-24, -22, -20, -19, -17, -15, -13, -12}), "C major, row 1")
	testing.expect(t, same(row_pitches(c_major, .Fourths, 1, 3), []int{-19, -17, -15}), "row 2 starts on F")
	c := harmony.grid_note(c_major, .Fourths, 7, 0, 8)
	testing.expect(t, c.root && c.in_key, "C an octave up: a root")
	testing.expect(t, !harmony.grid_note(c_major, .Fourths, 1, 0, 8).root, "D: not")
	// Thirds: rows two notes apart (C, E, G...); Sequential: eight.
	testing.expect_value(t, harmony.grid_note(c_major, .Thirds, 0, 1, 8).pitch, -20)
	testing.expect_value(t, harmony.grid_note(c_major, .Thirds, 0, 2, 8).pitch, -17)
	testing.expect_value(t, harmony.grid_note(c_major, .Sequential, 0, 1, 8).pitch, -10)
	// Chromatic: every semitone, rows a fourth; the key's notes marked.
	x := harmony.grid_note(c_major, .Chromatic, 1, 0, 8)
	testing.expect(t, x.pitch == -23 && !x.in_key && !x.root, "C#: out of key")
	testing.expect(t, harmony.grid_note(c_major, .Chromatic, 0, 1, 8).pitch == -19 && harmony.grid_note(c_major, .Chromatic, 0, 1, 8).in_key, "F above C")
	testing.expect(t, harmony.grid_note(c_major, .Chromatic, 2, 2, 8).root, "C an octave up (row 3, +2): a root")
	// A minor: A at the bottom left, D above it; the octave moves it all.
	a_minor := harmony.Key{scale = .Minor, root = 9, octave = -2}
	testing.expect(t, same(row_pitches(a_minor, .Fourths, 0, 3), []int{-15, -13, -12}), "A B C")
	testing.expect_value(t, harmony.grid_note(a_minor, .Fourths, 0, 1, 8).pitch, -10)
	a_minor.octave = -1
	testing.expect_value(t, harmony.grid_note(a_minor, .Fourths, 0, 0, 8).pitch, -3)
	// A pentatonic key: its fourth up is its fourth note (G: a fifth; minor
	// pentatonic's F a fourth); thirds a note up.
	testing.expect_value(t, harmony.grid_row_step(harmony.Key{scale = .Major_Pentatonic}, .Fourths, 8), 3)
	testing.expect_value(t, harmony.grid_row_step(harmony.Key{scale = .Minor_Pentatonic}, .Fourths, 8), 2)
	testing.expect_value(t, harmony.grid_row_step(harmony.Key{scale = .Minor_Pentatonic}, .Thirds, 8), 1)
	testing.expect_value(t, harmony.grid_row_step(harmony.Key{scale = .Chromatic}, .Fourths, 8), 5)
	// Any width: Sequential's rows go on where the one below ends.
	testing.expect_value(t, harmony.grid_note(c_major, .Sequential, 0, 1, 4).pitch, -17)
}

@(test)
a_chords_voicings :: proc(t: ^testing.T) {
	c := harmony.Chord_Notes{pitches = {0, 4, 7, 0, 0, 0}, count = 3}
	testing.expect_value(t, harmony.voice_chord(c, 0, .As_Built), c)
	up := harmony.voice_chord(c, 0, .Octave_Up)
	testing.expect(t, up.count == 3 && up.pitches[0] == 12 && up.pitches[2] == 19, "an octave up")
	down := harmony.voice_chord(c, 0, .Bass_Down)
	testing.expect(t, down.count == 4 && down.pitches[0] == -12 && down.pitches[1] == 0 && down.pitches[3] == 7, "C under C E G")
	// Voice-led to E G C: its bass C, an octave or more under E.
	led := harmony.Chord_Notes{pitches = {4, 7, 12, 0, 0, 0}, count = 3}
	b := harmony.voice_chord(led, 0, .Bass_Down)
	testing.expect(t, b.count == 4 && b.pitches[0] == -12 && b.pitches[1] == 4, "C below E G C")
	// A full chord keeps its notes.
	full := harmony.Chord_Notes{pitches = {0, 1, 2, 3, 4, 5}, count = 6}
	testing.expect_value(t, harmony.voice_chord(full, 0, .Bass_Down), full)
}

// Apps save these by value: their numbers can't change.
@(test)
saved_values_are_stable :: proc(t: ^testing.T) {
	scales := [?]string{
		"Chromatic", "Major", "Minor", "Dorian", "Mixolydian", "Harmonic_Minor", "Major_Pentatonic", "Minor_Pentatonic", "Blues", "Phrygian",
		"Lydian", "Locrian", "Melodic_Minor", "Phrygian_Dominant", "Hungarian_Minor", "Whole_Tone", "Diminished_Half_Whole",
		"Diminished_Whole_Half", "In_Sen", "Hirajoshi",
	}
	same_names(t, harmony.Scale, scales[:])
	same_names(t, harmony.Variation, {"Triad", "Seventh", "Sus4", "Sus2", "Add9", "Sixth", "First_Inversion", "Second_Inversion"})
	same_names(t, harmony.Spread, {"Close", "Open", "Drop_2"})
	same_names(t, harmony.Grid_Layout, {"Fourths", "Thirds", "Sequential", "Chromatic"})
	same_names(t, harmony.Chord_Voicing, {"As_Built", "Octave_Up", "Bass_Down"})
}

@(private = "file")
same_names :: proc(t: ^testing.T, $E: typeid, want: []string) {
	testing.expectf(t, len(E) == len(want), "%v: %d values", typeid_of(E), len(want))
	for w, i in want do testing.expectf(t, fmt.tprint(E(i)) == w, "%v %d is %v (want %s)", typeid_of(E), i, E(i), w)
}

@(test)
every_scale_is_whole :: proc(t: ^testing.T) {
	listed: [harmony.Scale]int
	for s in harmony.SCALE_ORDER do listed[s] += 1
	for s in harmony.Scale {
		testing.expectf(t, listed[s] == 1, "%v once in the menus' order", s)
		testing.expectf(t, harmony.SCALE_NAMES[s] != "", "%v named", s)
		steps := harmony.scale_steps(s)
		testing.expectf(t, steps[0] == 0 && steps[len(steps) - 1] < 12, "%v: from its root, within an octave", s)
		for x, i in steps[1:] do testing.expectf(t, x > steps[i], "%v rises", s)
		// Degrees below the root: the same notes, octaves down.
		k := harmony.Key{scale = s, root = 3}
		for d in 0 ..< len(steps) do testing.expectf(t, harmony.degree_pitch(k, d - 2 * len(steps)) == harmony.degree_pitch(k, d) - 24, "%v degree %d two octaves down", s, d)
	}
}

@(test)
names_and_numerals :: proc(t: ^testing.T) {
	testing.expect_value(t, harmony.midi_note_name(60), "C3")
	testing.expect_value(t, harmony.midi_note_name(0), "C-2")
	testing.expect_value(t, harmony.midi_note_name(127), "G8")
	testing.expect_value(t, harmony.note_in_key({scale = .Major, root = 5}, 10), "Bb")
	testing.expect_value(t, harmony.note_in_key({scale = .Major}, -2), "A#")
	testing.expect(t, harmony.key_flats({scale = .Minor, root = 0}) && !harmony.key_flats({scale = .Minor, root = 9}), "C minor flats, A minor none")
	// What progression_numeral writes, progression_parse reads back.
	k := harmony.Key{scale = .Major}
	text := "ii7 V/3 Isus4 IVadd9 vi6 iii/5 vii"
	p, ok := harmony.progression_parse(text)
	testing.expect(t, ok, "parses")
	words := make([dynamic]string, context.temp_allocator)
	for c in p.chords[:p.count] do append(&words, harmony.progression_numeral(k, c))
	testing.expect_value(t, strings.join(words[:], " ", context.temp_allocator), text)
	// A built-in one; an index past the bank: its last. No such chord: none.
	b := harmony.progression_builtin(0)
	testing.expect(t, harmony.progression_name(&b) == "Sunlit Loop" && b.count == 4, "the bank's first")
	last := harmony.progression_builtin(10_000)
	testing.expect_value(t, harmony.progression_name(&last), "Tape Hiss")
	testing.expect(t, !harmony.progression_chord(k, &b, 4).ok && !harmony.progression_chord(k, &b, -1).ok, "past its chords")
	// A long name is cut between characters.
	harmony.progression_set_name(&b, "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaéz")
	testing.expect_value(t, len(harmony.progression_name(&b)), 46)
}

// Names are the caller's when given an allocator: each is freed whole (the
// test runner reports leaks and bad frees).
@(test)
names_are_made_in_the_callers_allocator :: proc(t: ^testing.T) {
	k := harmony.Key{scale = .Major}
	for d in 0 ..< 7 do for v in harmony.Variation {
		c := harmony.chord_build(k, d, v) // (some can't be made: "–")
		names := [?]string{
			harmony.chord_name(k, c, context.allocator), harmony.chord_symbol(k, c, context.allocator), harmony.chord_numeral(k, c, context.allocator),
			harmony.key_name(k, context.allocator), harmony.midi_note_name(d, context.allocator), harmony.progression_numeral(k, {d, v}, context.allocator),
		}
		for n in names do testing.expect_value(t, delete(n), nil)
	}
}
