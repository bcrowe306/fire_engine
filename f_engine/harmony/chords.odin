package harmony

// The chords a degree of a key has. The values are stable (apps save them
// in progressions): new ones are appended.
Variation :: enum u8 {
	Triad,
	Seventh,
	Sus4,
	Sus2,
	Add9,
	Sixth,
	First_Inversion,  // the triad, its third in the bass
	Second_Inversion, // the triad, its fifth in the bass
}

// Variation names, for a UI (C strings).
VARIATION_NAMES := [Variation]cstring{
	.Triad = "Triad", .Seventh = "7th", .Sus4 = "sus4", .Sus2 = "sus2", .Add9 = "add9", .Sixth = "6th",
	.First_Inversion = "1st inversion", .Second_Inversion = "2nd inversion",
}

// The most notes a chord has (a 7th or add9: four; room for a bass note).
MAX_CHORD_NOTES :: 6

// A chord's notes: pitches, low to high.
Chord_Notes :: struct {
	pitches: [MAX_CHORD_NOTES]int,
	count:   int,
}

// [rt] The notes of `c`, as a slice of it.
chord_slice :: proc "contextless" (c: ^Chord_Notes) -> []int { return c.pitches[:c.count] }

// A triad's kind.
Quality :: enum u8 {
	Major,
	Minor,
	Diminished,
	Augmented,
	Sus4,
	Sus2,
}

// A chord of the key as built: its notes in root position (or the
// inversion its variation names), and what it is, for its name.
Chord :: struct {
	notes:     Chord_Notes,
	ok:        bool,    // the key has the notes it needs (else none: "–")
	root:      int,     // the root's pitch
	quality:   Quality,
	seventh:   int,     // its seventh's semitones above the root (9, 10, 11), or 0
	added:     int,     // an added note's semitones above the root (9: a 6th, 14: a 9th), or 0
	inversion: int,     // 0, 1 (third in the bass), 2 (fifth in the bass)
	degree:    int,     // the degree it is built on (0 the root)
	variation: Variation,
}

// [rt] Chord `v` on degree `degree` of key `k` (0 the root; past the key's
// notes, octaves up), made of the key's own notes. A third, fifth, seventh
// or added note the key doesn't have: `ok` is false and it has no name ("–").
chord_build :: proc "contextless" (k: Key, degree: int, v: Variation) -> (c: Chord) {
	c.degree, c.variation = degree, v
	root := degree_pitch(k, degree)
	c.root = root
	has :: proc "contextless" (k: Key, root, semis: int) -> bool { return in_key(k, root + semis) }
	pick :: proc "contextless" (k: Key, root: int, choices: []int) -> int {
		for x in choices do if has(k, root, x) do return x
		return -1
	}
	add :: proc "contextless" (c: ^Chord, p: int) {
		c.notes.pitches[c.notes.count] = p
		c.notes.count += 1
	}
	// A 7-note key stacks its own thirds (degree + 2, + 4, + 6: a harmonic
	// minor's G# B D F, not G# C E); others look for the intervals among
	// their notes.
	seven := scale_size(k.scale) == 7
	step :: proc "contextless" (k: Key, degree, root, by: int) -> int { return degree_pitch(k, degree + by) - root }
	only :: proc "contextless" (got, want: int) -> int { return got if got == want else -1 }
	third, fifth := -1, -1
	switch v {
	case .Sus4:
		third, fifth = pick(k, root, []int{5}), pick(k, root, []int{7})
		if seven do third, fifth = only(step(k, degree, root, 3), 5), only(step(k, degree, root, 4), 7)
		c.quality = .Sus4
	case .Sus2:
		third, fifth = pick(k, root, []int{2}), pick(k, root, []int{7})
		if seven do third, fifth = only(step(k, degree, root, 1), 2), only(step(k, degree, root, 4), 7)
		c.quality = .Sus2
	case .Triad, .Seventh, .Add9, .Sixth, .First_Inversion, .Second_Inversion:
		if seven {
			third, fifth = step(k, degree, root, 2), step(k, degree, root, 4)
		} else {
			third = pick(k, root, []int{4, 3})
			if third == 4 do fifth = pick(k, root, []int{7, 8})
			if third == 3 do fifth = pick(k, root, []int{7, 6})
		}
		switch {
		case third == 4 && fifth == 7: c.quality = .Major
		case third == 4 && fifth == 8: c.quality = .Augmented
		case third == 3 && fifth == 7: c.quality = .Minor
		case third == 3 && fifth == 6: c.quality = .Diminished
		case: third = -1 // (no triad of ours: a 7-note key's odd third or fifth)
		}
	}
	if third < 0 || fifth < 0 do return
	add(&c, root)
	add(&c, root + third)
	add(&c, root + fifth)
	#partial switch v {
	case .Seventh:
		choices: []int
		#partial switch c.quality {
		case .Diminished: choices = []int{10, 9}
		case .Augmented:  choices = []int{11, 10}
		case:             choices = []int{10, 11}
		}
		c.seventh = pick(k, root, choices)
		if seven do c.seventh = step(k, degree, root, 6)
		if c.seventh < 9 || c.seventh > 11 do return
		add(&c, root + c.seventh)
	case .Add9:
		if !has(k, root, 14) do return
		c.added = 14
		add(&c, root + 14)
	case .Sixth:
		if (c.quality != .Major && c.quality != .Minor) || !has(k, root, 9) do return
		c.added = 9
		add(&c, root + 9)
	case .First_Inversion:
		c.inversion = 1
		c.notes.pitches[0] += 12
	case .Second_Inversion:
		c.inversion = 2
		c.notes.pitches[0] += 12
		c.notes.pitches[1] += 12
	}
	sort_chord(&c.notes)
	c.ok = true
	return
}

// Sorts a chord's notes low to high.
@(private)
sort_chord :: proc "contextless" (n: ^Chord_Notes) {
	for i in 1 ..< n.count {
		x := n.pitches[i]
		j := i
		for j > 0 && n.pitches[j - 1] > x {
			n.pitches[j] = n.pitches[j - 1]
			j -= 1
		}
		n.pitches[j] = x
	}
}

// How far chord `a` is from chord `b`: each note's distance to the other's
// nearest, both ways (so a triad and a 7th compare too).
@(private)
chord_distance :: proc "contextless" (a, b: Chord_Notes) -> int {
	near :: proc "contextless" (p: int, to: Chord_Notes) -> int {
		best := max(int)
		for i in 0 ..< to.count do best = min(best, abs(p - to.pitches[i]))
		return best
	}
	d := 0
	for i in 0 ..< a.count do d += near(a.pitches[i], b)
	for i in 0 ..< b.count do d += near(b.pitches[i], a)
	return d
}

// [rt] Voice leading: of chord `c`'s inversions (each within an octave of
// where it was built), the closest to `prev`, the chord played before. `c`
// as it is when there was none (`prev` empty).
voice_lead :: proc "contextless" (c: Chord_Notes, prev: Chord_Notes) -> Chord_Notes {
	if prev.count == 0 || c.count < 2 do return c
	best := c
	best_d := chord_distance(c, prev)
	low := c.pitches[0]
	centre :: proc "contextless" (n: Chord_Notes) -> int {
		s := 0
		for i in 0 ..< n.count do s += n.pitches[i]
		return s
	}
	for inv in 0 ..< c.count do for shift in ([3]int{-12, 0, 12}) {
		x: Chord_Notes
		x.count = c.count
		for i in 0 ..< c.count {
			k := (i + inv) % c.count
			x.pitches[i] = c.pitches[k] + (12 if i + inv >= c.count else 0) + shift
		}
		sort_chord(&x)
		if abs(x.pitches[0] - low) > 12 do continue
		d := chord_distance(x, prev)
		if d < best_d || (d == best_d && abs(centre(x) - centre(c)) < abs(centre(best) - centre(c))) {
			best, best_d = x, d
		}
	}
	return best
}

// [rt] Chord `c` spread as `s` says.
spread_chord :: proc "contextless" (c: Chord_Notes, s: Spread) -> Chord_Notes {
	x := c
	if x.count < 3 do return x
	switch s {
	case .Close:
	case .Open:   x.pitches[1] += 12
	case .Drop_2: x.pitches[x.count - 2] -= 12
	}
	sort_chord(&x)
	return x
}

// [rt] Chord `v` on degree `degree` of key `k`, ready to play: led from
// `prev`, the chord before it (`voice_lead`, unless `lead` is false or the
// variation names an inversion), then spread. Its count is 0 if the key
// can't make it. To lead the next chord from the closest voicing, pass one
// that isn't spread.
chord_voiced :: proc "contextless" (k: Key, degree: int, v: Variation, prev: Chord_Notes, lead := true, spread := Spread.Close) -> Chord_Notes {
	c := chord_build(k, degree, v)
	if !c.ok do return {}
	n := c.notes
	if lead && v != .First_Inversion && v != .Second_Inversion do n = voice_lead(n, prev)
	return spread_chord(n, spread)
}

// How a chord's notes are spread over the octaves, after voice leading
// (`spread_chord`). The values are stable: new ones are appended.
Spread :: enum u8 {
	Close,  // as built: within an octave or so
	Open,   // the second note from the bottom an octave up
	Drop_2, // wide: the second note from the top an octave down
}

// Spread names, for a UI (C strings).
SPREAD_NAMES := [Spread]cstring{.Close = "Close", .Open = "Open", .Drop_2 = "Wide (drop 2)"}

// How a chord is doubled or moved when it is played (`voice_chord`). The
// values are stable: new ones are appended.
Chord_Voicing :: enum u8 {
	As_Built,  // as voice leading and the spread play it
	Octave_Up, // the same, an octave up
	Bass_Down, // with its bass note doubled an octave below the lowest
}

// [rt] Chord notes `c` (as played: voice-led and spread) voiced `v`: an octave
// up, or with `bass` (the chord's lowest note as built: its root, or the
// note an inversion names) doubled below its lowest note, an octave or
// more down. A chord with no room for another note keeps its own.
voice_chord :: proc "contextless" (c: Chord_Notes, bass: int, v: Chord_Voicing) -> Chord_Notes {
	x := c
	if x.count == 0 do return x
	switch v {
	case .As_Built:
	case .Octave_Up:
		for i in 0 ..< x.count do x.pitches[i] += 12
	case .Bass_Down:
		if x.count >= MAX_CHORD_NOTES do break
		low := x.pitches[0]
		d := ((low - bass) % 12 + 12) % 12
		for i := x.count; i > 0; i -= 1 do x.pitches[i] = x.pitches[i - 1]
		x.pitches[0] = low - d - 12
		x.count += 1
	}
	return x
}
