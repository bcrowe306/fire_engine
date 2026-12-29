package harmony

import "core:fmt"
import "core:strings"

// Note names with sharps, from C.
NOTE_SHARPS := [12]string{"C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"}
// Note names with flats, from C.
NOTE_FLATS := [12]string{"C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"}

// [rt] Whether key `k` is spelled with flats (F, Bb, Eb, Ab, Db major, and the
// minor keys that share their notes).
key_flats :: proc "contextless" (k: Key) -> bool {
	steps := scale_steps(k.scale)
	major := false
	for s in steps do if s == 4 do major = true
	rel := k.root if major || k.scale == .Chromatic else (k.root + 3) % 12
	return rel == 5 || rel == 10 || rel == 3 || rel == 8 || rel == 1
}

// [rt] The name of pitch class `pc` (0 = C) as key `k` spells it.
note_in_key :: proc "contextless" (k: Key, pc: int) -> string {
	x := (pc % 12 + 12) % 12
	return NOTE_FLATS[x] if key_flats(k) else NOTE_SHARPS[x]
}

// The key's name, "C major". Like every name here it is made in
// `allocator`, with scratch in the temporary allocator.
key_name :: proc(k: Key, allocator := context.temp_allocator) -> string {
	return fmt.aprintf("%s %s", note_in_key(k, k.root), strings.to_lower(string(SCALE_NAMES[k.scale]), context.temp_allocator), allocator = allocator)
}

// A chord's symbol, "Dm7" (allocated; "–" for none).
chord_symbol :: proc(k: Key, c: Chord, allocator := context.temp_allocator) -> string {
	if !c.ok do return strings.clone("–", allocator)
	root := note_in_key(k, c.root)
	q: string
	switch c.quality {
	case .Major:      q = ""
	case .Minor:      q = "m"
	case .Diminished: q = "dim"
	case .Augmented:  q = "aug"
	case .Sus4:       q = "sus4"
	case .Sus2:       q = "sus2"
	}
	#partial switch c.variation {
	case .Seventh:
		switch {
		case c.quality == .Major && c.seventh == 11:      q = "maj7"
		case c.quality == .Major:                         q = "7"
		case c.quality == .Minor && c.seventh == 11:      q = "m(maj7)"
		case c.quality == .Minor:                         q = "m7"
		case c.quality == .Diminished && c.seventh == 9:  q = "dim7"
		case c.quality == .Diminished:                    q = "m7b5"
		case c.quality == .Augmented && c.seventh == 11:  q = "maj7#5"
		case c.quality == .Augmented:                     q = "7#5"
		}
	case .Add9:
		q = fmt.tprintf("%sadd9", q) if c.quality == .Major || c.quality == .Minor else fmt.tprintf("%s(add9)", q)
	case .Sixth:
		q = fmt.tprintf("%s6", q)
	case .First_Inversion, .Second_Inversion:
		bass := c.notes.pitches[0]
		return fmt.aprintf("%s%s/%s", root, q, note_in_key(k, bass), allocator = allocator)
	}
	return fmt.aprintf("%s%s", root, q, allocator = allocator)
}

// A chord's roman numeral in key `k`, "ii7" (allocated). By the key's
// degrees in a 7-note key, else by semitones from its root (bIII...); lower
// case for minor and diminished chords.
chord_numeral :: proc(k: Key, c: Chord, allocator := context.temp_allocator) -> string {
	@(static, rodata) ROMAN := [7]string{"I", "II", "III", "IV", "V", "VI", "VII"}
	@(static, rodata) BY_SEMITONE := [12]string{"I", "bII", "II", "bIII", "III", "IV", "#IV", "V", "bVI", "VI", "bVII", "VII"}
	n := scale_size(k.scale)
	base: string
	if n == 7 {
		base = ROMAN[(c.degree % 7 + 7) % 7]
	} else {
		base = BY_SEMITONE[((c.root - k.root) % 12 + 12) % 12]
	}
	if c.ok && (c.quality == .Minor || c.quality == .Diminished) do base = strings.to_lower(base, context.temp_allocator)
	if !c.ok do return strings.clone(base, allocator)
	mark := ""
	if c.quality == .Diminished do mark = "°"
	if c.quality == .Augmented do mark = "+"
	suffix := ""
	#partial switch c.variation {
	case .Seventh:
		switch {
		case c.quality == .Diminished && c.seventh == 10: mark, suffix = "ø", "7"
		case c.seventh == 11:                             suffix = "maj7"
		case:                                             suffix = "7"
		}
	case .Sus4:             suffix = "sus4"
	case .Sus2:             suffix = "sus2"
	case .Add9:             suffix = "add9"
	case .Sixth:            suffix = "6"
	case .First_Inversion:  suffix = "/3"
	case .Second_Inversion: suffix = "/5"
	}
	return fmt.aprintf("%s%s%s", base, mark, suffix, allocator = allocator)
}

// A chord's name: its numeral and its symbol, "ii7 Dm7" (allocated; "–" if
// the key can't make it).
chord_name :: proc(k: Key, c: Chord, allocator := context.temp_allocator) -> string {
	if !c.ok do return strings.clone("–", allocator)
	return fmt.aprintf("%s %s", chord_numeral(k, c), chord_symbol(k, c), allocator = allocator)
}

// MIDI key `key`'s name, "C3" for 60 (allocated).
midi_note_name :: proc(key: int, allocator := context.temp_allocator) -> string {
	k := clamp(key, 0, 127)
	return fmt.aprintf("%s%d", NOTE_SHARPS[k % 12], k / 12 - 2, allocator = allocator)
}
