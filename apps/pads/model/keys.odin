package pads_model

import "fire:harmony"

// How Pads' play modes use `fire:harmony`: the project key and its voicing,
// what the window's 16 pads and a controller's 8×8 grid play.

// How the 16 pads play (see `play_mode_note`). The values are saved:
// new modes are appended (the menu orders them as `PLAY_MODES` does).
Play_Mode :: enum u8 {
	Pads,         // each pad plays itself
	Scale,        // the pads are the notes of the project key, played on the selected pad (Keyboard before v41)
	Velocity,     // the pads play the selected pad, softest to loudest
	Chords,       // each pad a chord of the key: degrees across, variations up
	Progressions, // each pad a chord of the progression in use, in its order
}

// The play modes as the menus list them.
PLAY_MODES := [5]Play_Mode{.Pads, .Scale, .Chords, .Progressions, .Velocity}

// Play modes' names, as the UI shows them.
PLAY_MODE_NAMES := [Play_Mode]cstring{.Pads = "Pads", .Scale = "Scale", .Velocity = "Velocity", .Chords = "Chords", .Progressions = "Progressions"}

// Whether mode `m` plays the selected pad's notes from the key (Scale,
// Chords, Progressions): its banks are notes or chords, not pads.
note_mode :: proc "contextless" (m: Play_Mode) -> bool {
	return m == .Scale || m == .Chords || m == .Progressions
}

// Strum's most, between two notes of a chord.
MAX_STRUM_MS :: 100

// The project key and how the note modes play it: Scale's octave (-3..3),
// the chords' voicing. Saved with the project.
Keys :: struct {
	using key: harmony.Key,
	no_voice_leading: bool,   // voice leading off (on by default): chords in root position, or the inversion they name
	spread:           harmony.Spread,
	strum_ms:         f32,    // 0..MAX_STRUM_MS between a chord's notes, low note first
	chord_page:       int,    // Chords mode: the variations the window's 4 rows show (0: triad to sus2, 1: add9 to 2nd inversion)
	layout:           harmony.Grid_Layout, // Scale mode on a controller's 8×8 grid (Push 2's Layout)
}

// The pitch Scale mode's pad `pad` (a degree: 0 the key's root) plays.
keyboard_pitch :: proc "contextless" (k: Keys, pad: int) -> int {
	return harmony.degree_pitch(k, pad)
}

// Velocity mode: pad `k`'s velocity (the bottom-left softest, the top-right
// loudest).
velocity_of_pad :: proc "contextless" (pad: int) -> f32 {
	return f32(pad + 1) / 16
}

// Chords mode's pad `pad` (0..15, the bottom left first) in bank `bank`:
// its degree (four a bank, across) and variation (up, four a page).
chords_pad :: proc "contextless" (k: Keys, bank, pad: int) -> (degree: int, v: harmony.Variation) {
	degree = bank * 4 + pad % 4
	row := clamp(k.chord_page, 0, 1) * 4 + pad / 4
	return degree, harmony.Variation(clamp(row, 0, int(max(harmony.Variation))))
}

// ---------------------------------------------------------------------------
// A controller's 8×8 grid (Push 2's pads in the note modes)

// The grid's columns and rows.
GRID_COLS :: 8
GRID_ROWS :: 8

// What a grid cell plays.
Cell_Kind :: enum u8 {
	None,  // nothing (dark)
	Note,  // a note (Scale)
	Chord, // a chord of the key (Chords) or of the progression (Progressions)
	Slice, // a slicer's slice (Scale mode on a slicer)
}

// A cell of the grid: what it plays.
Grid_Cell :: struct {
	kind:      Cell_Kind,
	pitch:     int,  // Note: semitones from the pad's own note; Slice: the slice
	in_key:    bool, // Note: the key has it (only Chromatic has others)
	root:      bool, // Note: the key's root; Chord: built on it (the tonic)
	degree:    int,  // Chord: the degree it is built on (0 the root)
	variation: harmony.Variation,
	index:     int,  // Progressions: its chord's index (else -1)
	voicing:   harmony.Chord_Voicing,
}

// Scale mode's cell `col`, `row` (0, 0 the bottom left) in layout `l`
// (`harmony.grid_note`): the bottom left is the key's root two octaves
// below the pad's own note, Scale's octave moving it.
grid_scale_cell :: proc "contextless" (k: Keys, l: harmony.Grid_Layout, col, row: int) -> Grid_Cell {
	low := k.key
	low.octave -= 2
	n := harmony.grid_note(low, l, col, row, GRID_COLS)
	return {kind = .Note, pitch = n.pitch, in_key = n.in_key, root = n.root, index = -1}
}

// The columns Chords mode's grid has: one a degree of the key (a 7-note
// key's eighth is I an octave up; a key of more notes, its first eight).
grid_chord_columns :: proc "contextless" (k: Keys) -> int {
	n := harmony.scale_size(k.scale)
	return GRID_COLS if n >= 7 else n
}

// Chords mode's cell `col`, `row`: the chord on degree `col` (the key's
// degrees across), variation `row` (from the bottom: triad, 7th, sus4,
// sus2, add9, 6th, first and second inversion). Past the key's degrees:
// none. (Whether the key can make it: `chord_build`.)
grid_chords_cell :: proc "contextless" (k: Keys, col, row: int) -> (c: Grid_Cell) {
	c.index = -1
	if col < 0 || col >= grid_chord_columns(k) || row < 0 || row >= len(harmony.Variation) do return
	n := harmony.scale_size(k.scale)
	c.kind, c.degree, c.variation = .Chord, col, harmony.Variation(row)
	c.root = col % n == 0
	return
}

// Progressions mode's cell `col`, `row`: chord n of progression `p` on
// cell n along the bottom rows (eight a row, as many rows as it needs),
// the rows above them the same chords an octave up, and above those with
// the bass an octave down. The rest: none.
grid_progression_cell :: proc "contextless" (k: Keys, p: ^harmony.Progression, col, row: int) -> (c: Grid_Cell) {
	c.index = -1
	if p.count <= 0 || col < 0 || col >= GRID_COLS || row < 0 do return
	rows := (p.count + GRID_COLS - 1) / GRID_COLS
	block := row / rows
	i := (row % rows) * GRID_COLS + col
	if block >= len(harmony.Chord_Voicing) || i >= p.count do return
	ch := p.chords[i]
	n := harmony.scale_size(k.scale)
	c.kind, c.degree, c.variation, c.index, c.voicing = .Chord, ch.degree, ch.variation, i, harmony.Chord_Voicing(block)
	c.root = n > 0 && ch.degree % n == 0
	return
}
