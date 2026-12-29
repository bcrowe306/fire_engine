package test_pads_model

import "core:testing"

import pm "../../apps/pads/model"
import "fire:harmony"

// Scale's grid (the layouts themselves: tests/harmony): the bottom left is
// the key's root two octaves under the pad's own note, Scale's octave
// moving it.
@(test)
scales_grid_starts_two_octaves_down :: proc(t: ^testing.T) {
	k := pm.Keys{scale = .Major}
	c := pm.grid_scale_cell(k, .Fourths, 0, 0)
	testing.expect(t, c.pitch == -24 && c.root && c.in_key && c.kind == .Note && c.index == -1, "C two octaves down: a root")
	testing.expect_value(t, pm.grid_scale_cell(k, .Fourths, 0, 1).pitch, -19)
	testing.expect_value(t, pm.grid_scale_cell(k, .Sequential, 0, 1).pitch, -10)
	x := pm.grid_scale_cell(k, .Chromatic, 1, 0)
	testing.expect(t, x.pitch == -23 && !x.in_key && !x.root, "C#: out of key")
	k.root, k.scale, k.octave = 9, .Minor, 1
	testing.expect_value(t, pm.grid_scale_cell(k, .Fourths, 0, 0).pitch, -3)
	testing.expect_value(t, pm.grid_scale_cell(k, .Chromatic, 0, 0).pitch, -3)
}

@(test)
chords_and_progressions_on_the_grid :: proc(t: ^testing.T) {
	c_major := pm.Keys{scale = .Major}
	// Chords: eight columns (the eighth I an octave up), rows the variations.
	testing.expect_value(t, pm.grid_chord_columns(c_major), 8)
	c := pm.grid_chords_cell(c_major, 7, 0)
	testing.expect(t, c.kind == .Chord && c.degree == 7 && c.root && c.variation == .Triad, "I up an octave: the tonic's column")
	testing.expect_value(t, pm.grid_chords_cell(c_major, 2, 7).variation, harmony.Variation.Second_Inversion)
	// A pentatonic key: five columns, the rest none.
	pent := pm.Keys{scale = .Major_Pentatonic}
	testing.expect_value(t, pm.grid_chord_columns(pent), 5)
	testing.expect_value(t, pm.grid_chords_cell(pent, 5, 0).kind, pm.Cell_Kind.None)
	testing.expect(t, !harmony.chord_build(pent, 1, .Triad).ok && harmony.chord_build(pent, 4, .Triad).ok, "no D triad, an Am")
	// Progressions: four chords a row; above them an octave up, then the bass down.
	p, _ := harmony.progression_parse("I V vi IV", "test")
	g := pm.grid_progression_cell(c_major, &p, 2, 0)
	testing.expect(t, g.kind == .Chord && g.index == 2 && g.degree == 5 && g.voicing == .As_Built, "vi")
	testing.expect_value(t, pm.grid_progression_cell(c_major, &p, 2, 1).voicing, harmony.Chord_Voicing.Octave_Up)
	testing.expect_value(t, pm.grid_progression_cell(c_major, &p, 2, 2).voicing, harmony.Chord_Voicing.Bass_Down)
	testing.expect_value(t, pm.grid_progression_cell(c_major, &p, 2, 3).kind, pm.Cell_Kind.None)
	testing.expect_value(t, pm.grid_progression_cell(c_major, &p, 4, 0).kind, pm.Cell_Kind.None)
	// Nine chords: two rows each.
	q, _ := harmony.progression_parse("I ii iii IV V vi vii I IV", "nine")
	testing.expect_value(t, pm.grid_progression_cell(c_major, &q, 0, 1).index, 8)
	testing.expect_value(t, pm.grid_progression_cell(c_major, &q, 1, 1).kind, pm.Cell_Kind.None)
	testing.expect(t, pm.grid_progression_cell(c_major, &q, 0, 2).voicing == .Octave_Up && pm.grid_progression_cell(c_major, &q, 0, 2).index == 0, "the octave up's rows")
	testing.expect_value(t, pm.grid_progression_cell(c_major, &q, 0, 6).kind, pm.Cell_Kind.None)
}
