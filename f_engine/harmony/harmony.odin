/*
Music theory: scales and keys, the chords a key makes, voice leading and
voicings, note and chord names, chord progressions, and layouts of a key on
a grid of pads. Plain values and pure procs: nothing is kept between calls,
and only the names (strings) allocate.

Pitches are semitones from a C you choose (middle C, MIDI key 60, say):
0 is that C, 12 the one above, -1 the B below. A degree counts the key's
own notes: 0 is its root, 7 the root an octave up in a 7-note key, and
negative degrees go down.

	k := harmony.Key{scale = .Minor, root = 9} // A minor
	c := harmony.chord_build(k, 3, .Seventh)   // its fourth degree's 7th
	harmony.chord_name(k, c)                   // "iv7 Dm7"
	next := harmony.voice_lead(harmony.chord_build(k, 4, .Triad).notes, c.notes)
	for p in harmony.chord_slice(&next) do play(60 + p)
*/
package harmony

// A scale. The values are stable (apps save them): new ones are appended.
Scale :: enum u8 {
	Chromatic,
	Major,
	Minor,
	Dorian,
	Mixolydian,
	Harmonic_Minor,
	Major_Pentatonic,
	Minor_Pentatonic,
	Blues,
	Phrygian,
	Lydian,
	Locrian,
	Melodic_Minor,
	Phrygian_Dominant,
	Hungarian_Minor,
	Whole_Tone,
	Diminished_Half_Whole,
	Diminished_Whole_Half,
	In_Sen,
	Hirajoshi,
}

// Scale names, for a UI (C strings, as Dear ImGui takes them).
SCALE_NAMES := [Scale]cstring{
	.Chromatic = "Chromatic", .Major = "Major", .Minor = "Minor", .Dorian = "Dorian", .Mixolydian = "Mixolydian",
	.Harmonic_Minor = "Harmonic minor", .Major_Pentatonic = "Major pentatonic", .Minor_Pentatonic = "Minor pentatonic", .Blues = "Blues",
	.Phrygian = "Phrygian", .Lydian = "Lydian", .Locrian = "Locrian", .Melodic_Minor = "Melodic minor",
	.Phrygian_Dominant = "Phrygian dominant", .Hungarian_Minor = "Hungarian minor", .Whole_Tone = "Whole tone",
	.Diminished_Half_Whole = "Diminished (half-whole)", .Diminished_Whole_Half = "Diminished (whole-half)",
	.In_Sen = "Japanese (in-sen)", .Hirajoshi = "Hirajoshi",
}

// The scales in the order a menu lists them: the common ones first.
SCALE_ORDER := [len(Scale)]Scale{
	.Major, .Minor, .Dorian, .Phrygian, .Lydian, .Mixolydian, .Locrian, .Harmonic_Minor, .Melodic_Minor,
	.Phrygian_Dominant, .Hungarian_Minor, .Major_Pentatonic, .Minor_Pentatonic, .Blues, .Whole_Tone,
	.Diminished_Half_Whole, .Diminished_Whole_Half, .In_Sen, .Hirajoshi, .Chromatic,
}

// [rt] The scale's steps within an octave, in semitones from the root.
scale_steps :: proc "contextless" (s: Scale) -> []int {
	@(static, rodata) chromatic := [?]int{0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11}
	@(static, rodata) major := [?]int{0, 2, 4, 5, 7, 9, 11}
	@(static, rodata) minor := [?]int{0, 2, 3, 5, 7, 8, 10}
	@(static, rodata) dorian := [?]int{0, 2, 3, 5, 7, 9, 10}
	@(static, rodata) mixolydian := [?]int{0, 2, 4, 5, 7, 9, 10}
	@(static, rodata) harmonic := [?]int{0, 2, 3, 5, 7, 8, 11}
	@(static, rodata) major_penta := [?]int{0, 2, 4, 7, 9}
	@(static, rodata) minor_penta := [?]int{0, 3, 5, 7, 10}
	@(static, rodata) blues := [?]int{0, 3, 5, 6, 7, 10}
	@(static, rodata) phrygian := [?]int{0, 1, 3, 5, 7, 8, 10}
	@(static, rodata) lydian := [?]int{0, 2, 4, 6, 7, 9, 11}
	@(static, rodata) locrian := [?]int{0, 1, 3, 5, 6, 8, 10}
	@(static, rodata) melodic := [?]int{0, 2, 3, 5, 7, 9, 11}
	@(static, rodata) phrygian_dom := [?]int{0, 1, 4, 5, 7, 8, 10}
	@(static, rodata) hungarian := [?]int{0, 2, 3, 6, 7, 8, 11}
	@(static, rodata) whole := [?]int{0, 2, 4, 6, 8, 10}
	@(static, rodata) dim_hw := [?]int{0, 1, 3, 4, 6, 7, 9, 10}
	@(static, rodata) dim_wh := [?]int{0, 2, 3, 5, 6, 8, 9, 11}
	@(static, rodata) in_sen := [?]int{0, 1, 5, 7, 10}
	@(static, rodata) hirajoshi := [?]int{0, 2, 3, 7, 8}
	switch s {
	case .Chromatic:             return chromatic[:]
	case .Major:                 return major[:]
	case .Minor:                 return minor[:]
	case .Dorian:                return dorian[:]
	case .Mixolydian:            return mixolydian[:]
	case .Harmonic_Minor:        return harmonic[:]
	case .Major_Pentatonic:      return major_penta[:]
	case .Minor_Pentatonic:      return minor_penta[:]
	case .Blues:                 return blues[:]
	case .Phrygian:              return phrygian[:]
	case .Lydian:                return lydian[:]
	case .Locrian:               return locrian[:]
	case .Melodic_Minor:         return melodic[:]
	case .Phrygian_Dominant:     return phrygian_dom[:]
	case .Hungarian_Minor:       return hungarian[:]
	case .Whole_Tone:            return whole[:]
	case .Diminished_Half_Whole: return dim_hw[:]
	case .Diminished_Whole_Half: return dim_wh[:]
	case .In_Sen:                return in_sen[:]
	case .Hirajoshi:             return hirajoshi[:]
	}
	return chromatic[:]
}

// A key: a scale on a root. `octave` moves every pitch made from it.
Key :: struct {
	scale:  Scale,
	root:   int, // 0..11, semitones above C
	octave: int, // octaves up (down below 0)
}

// [rt] Notes an octave of `s` has.
scale_size :: proc "contextless" (s: Scale) -> int { return len(scale_steps(s)) }

// [rt] The pitch of scale degree `degree` (0 = the root; 7 in a 7-note
// scale is the root an octave up).
degree_pitch :: proc "contextless" (k: Key, degree: int) -> int {
	steps := scale_steps(k.scale)
	n := len(steps)
	oct := degree / n if degree >= 0 else (degree - n + 1) / n
	d := degree - oct * n
	return k.root + steps[d] + 12 * (oct + k.octave)
}

// [rt] Whether `pitch` is one of the key's notes, in any octave.
in_key :: proc "contextless" (k: Key, pitch: int) -> bool {
	pc := ((pitch - k.root) % 12 + 12) % 12
	for s in scale_steps(k.scale) do if s == pc do return true
	return false
}

// [rt] The key's notes as a mask of pitch classes from C (bit 0 C ... bit 11 B).
key_mask :: proc "contextless" (k: Key) -> u16 {
	m: u16
	for s in scale_steps(k.scale) do m |= 1 << u16((s + k.root) % 12)
	return m
}

// [rt] `pitch` moved to the nearest note of the key whose pitch classes are
// `mask` (`key_mask`; a tie: the lower). `pitch` itself if the mask is empty.
snap_to_key :: proc "contextless" (mask: u16, pitch: int) -> int {
	if mask == 0 do return pitch
	pc :: proc "contextless" (p: int) -> u16 { return u16((p % 12 + 12) % 12) }
	for d in 0 ..= 6 {
		if mask & (1 << pc(pitch - d)) != 0 do return pitch - d
		if mask & (1 << pc(pitch + d)) != 0 do return pitch + d
	}
	return pitch
}
