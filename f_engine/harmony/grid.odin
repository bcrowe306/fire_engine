package harmony

// How a key is laid out on a grid of pads (`grid_note`). The values are
// stable (apps save them): new ones are appended.
Grid_Layout :: enum u8 {
	Fourths,    // each row a fourth above the one below, the key's notes only (the default)
	Thirds,     // each row a third above the one below, the key's notes only
	Sequential, // the key's notes in a line, each row going on where the one below ends
	Chromatic,  // every semitone, each row a fourth up (the key's notes lit, the rest dim)
}

// Grid layouts' names, for a UI (C strings).
GRID_LAYOUT_NAMES := [Grid_Layout]cstring{.Fourths = "Fourths", .Thirds = "Thirds", .Sequential = "Sequential", .Chromatic = "Chromatic"}

// A note of the grid.
Grid_Note :: struct {
	pitch:  int,
	in_key: bool, // the key has it (only Chromatic has others)
	root:   bool, // it is the key's root, in any octave
}

// [rt] The degrees each row climbs in layout `l` on a grid `cols` wide
// (Chromatic: semitones, a fourth): the first of the key's notes a fourth
// (Thirds: a minor third) or more above its root, so a 7-note key's rows
// are a fourth (a third) apart.
grid_row_step :: proc "contextless" (k: Key, l: Grid_Layout, cols: int) -> int {
	first :: proc "contextless" (steps: []int, semis: int) -> int {
		for s, i in steps do if s >= semis do return i
		return len(steps)
	}
	steps := scale_steps(k.scale)
	switch l {
	case .Fourths:    return max(first(steps, 5), 1)
	case .Thirds:     return max(first(steps, 3), 1)
	case .Sequential: return cols
	case .Chromatic:  return 5
	}
	return cols
}

// [rt] What column `col`, row `row` (0, 0 the bottom left) of a grid `cols`
// wide plays in layout `l`: the bottom left is the key's root (in the key's
// octave), along a row the key's next notes (Chromatic: semitones), each
// row `grid_row_step` up.
grid_note :: proc "contextless" (k: Key, l: Grid_Layout, col, row, cols: int) -> (g: Grid_Note) {
	step := grid_row_step(k, l, cols)
	if l == .Chromatic {
		g.pitch = k.root + 12 * k.octave + row * step + col
		g.in_key = in_key(k, g.pitch)
		g.root = ((g.pitch - k.root) % 12 + 12) % 12 == 0
		return
	}
	n := scale_size(k.scale)
	degree := row * step + col
	g.pitch = degree_pitch(k, degree)
	g.in_key = true
	g.root = ((degree % n) + n) % n == 0
	return
}
