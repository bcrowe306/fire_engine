package harmony

import "core:fmt"
import "core:strings"

// Chord progressions: roman numerals (a degree of the key and a
// variation), so they follow whatever key they are played in.

// The most chords a progression has.
PROGRESSION_CHORDS :: 16
// The longest progression name kept, in bytes (the last a 0).
PROGRESSION_NAME :: 48

// One chord of a progression: a degree of the key (0 its root; past the
// key's notes, octaves up) and a variation.
Prog_Chord :: struct {
	degree:    int,
	variation: Variation,
}

// A progression: its name and chords.
Progression :: struct {
	name:   [PROGRESSION_NAME]u8,
	count:  int,
	chords: [PROGRESSION_CHORDS]Prog_Chord,
}

// A built-in progression: its name, its style, and its chords as numerals
// (`progression_parse`).
Builtin_Progression :: struct {
	name:   string,
	style:  string,
	chords: string,
}

// The styles the built-in bank is grouped by, in order.
PROGRESSION_STYLES := [?]string{"Pop", "Soul", "Jazz", "Blues", "Cinematic", "Dark", "Modal", "Folk", "Gospel", "Lo-fi"}

// The built-in progressions (common harmony, our own names). Numerals are
// the key's degrees: in a minor key "i iv v" and "I IV V" are the same
// chords.
BUILTIN_PROGRESSIONS := [?]Builtin_Progression{
	{"Sunlit Loop", "Pop", "I V vi IV"},
	{"Open Road", "Pop", "I IV vi V"},
	{"Back Porch", "Pop", "vi IV I V"},
	{"Slow Rise", "Pop", "I vi IV V"},
	{"Glass City", "Pop", "IV I V vi"},
	{"Paper Kites", "Pop", "I V IV V"},
	{"Velvet Room", "Soul", "ii7 V7 I7 vi7"},
	{"Late Bus", "Soul", "I7 iii7 vi7 ii7"},
	{"Honey Glow", "Soul", "IV7 iii7 ii7 I7"},
	{"Corner Booth", "Soul", "vi7 ii7 V7 I7"},
	{"Warm Static", "Soul", "Iadd9 vi7 ii7 V7"},
	{"Turnaround", "Jazz", "I7 vi7 ii7 V7"},
	{"Home Again", "Jazz", "ii7 V7 I7 I7"},
	{"Long Walk", "Jazz", "iii7 vi7 ii7 V7"},
	{"Bridge Lights", "Jazz", "I6 vi7 ii7 V7"},
	{"Blue Hour", "Jazz", "I7 IV7 iii7 vi7 ii7 V7 I7 I7"},
	{"Twelve Bars", "Blues", "I I I I IV IV I I V IV I V"},
	{"Early Change", "Blues", "I IV I I IV IV I I V IV I I"},
	{"Eight Bars", "Blues", "I V IV IV I V I V"},
	{"Minor Shuffle", "Blues", "i i iv i v iv i i"},
	{"Wide Horizon", "Cinematic", "I vi iii IV"},
	{"Tall Ships", "Cinematic", "vi V IV V"},
	{"The Approach", "Cinematic", "IV V vi vi"},
	{"Distant Lights", "Cinematic", "Isus2 V/3 vi IV"},
	{"Long Descent", "Cinematic", "I V/3 vi iii/3 IV I/3 ii V"},
	{"Night Walk", "Dark", "i VI III VII"},
	{"Undertow", "Dark", "i iv v i"},
	{"Cold Stone", "Dark", "i VII VI VII"},
	{"Low Smoke", "Dark", "i VI iv v"},
	{"Ritual", "Dark", "i ii i v"},
	{"Drift", "Modal", "i IV i IV"},
	{"Hard Road", "Modal", "I VII IV I"},
	{"Float", "Modal", "I II I II"},
	{"Sharp Edge", "Modal", "i II i VII"},
	{"Hearth", "Folk", "I IV I V"},
	{"Hillside", "Folk", "I ii IV I"},
	{"Sunday Climb", "Gospel", "IV V iii vi ii V I I"},
	{"Amen", "Gospel", "IV I IV I"},
	{"Rain Window", "Lo-fi", "ii7 V7 iii7 vi7"},
	{"Tape Hiss", "Lo-fi", "Iadd9 IVadd9 vi7 V"},
}

// A progression's name (a slice of `p`).
progression_name :: proc(p: ^Progression) -> string {
	return strings.truncate_to_byte(string(p.name[:]), 0)
}

// Names progression `p` `name` (cut to fit).
progression_set_name :: proc(p: ^Progression, name: string) {
	p.name = {}
	n := min(len(name), PROGRESSION_NAME - 1)
	for n > 0 && n < len(name) && name[n] & 0xC0 == 0x80 do n -= 1 // (not inside a character)
	copy(p.name[:n], name)
}

// The progression the numerals `text` spell: degrees I..VII (either case),
// each with a variation's mark (7, sus4, sus2, add9, 6, /3, /5). False if
// any is not one, or there are more than `PROGRESSION_CHORDS`. (Scratch in the
// temporary allocator.)
progression_parse :: proc(text: string, name: string = "") -> (p: Progression, ok: bool) {
	progression_set_name(&p, name)
	t := text
	for word in strings.fields_iterator(&t) {
		c := parse_numeral(word) or_return
		if p.count >= PROGRESSION_CHORDS do return p, false
		p.chords[p.count] = c
		p.count += 1
	}
	return p, true
}

// One numeral: "ii7", "IVadd9", "V/3".
@(private)
parse_numeral :: proc(word: string) -> (c: Prog_Chord, ok: bool) {
	@(static, rodata) ROMAN := [7]string{"vii", "iii", "vi", "iv", "ii", "v", "i"} // (longest first)
	@(static, rodata) DEGREE := [7]int{6, 2, 5, 3, 1, 4, 0}
	lower := strings.to_lower(word, context.temp_allocator)
	rest := ""
	found := false
	for r, k in ROMAN do if strings.has_prefix(lower, r) {
		c.degree, rest, found = DEGREE[k], lower[len(r):], true
		break
	}
	if !found do return {}, false
	switch rest {
	case "":     c.variation = .Triad
	case "7":    c.variation = .Seventh
	case "sus4": c.variation = .Sus4
	case "sus2": c.variation = .Sus2
	case "add9": c.variation = .Add9
	case "6":    c.variation = .Sixth
	case "/3":   c.variation = .First_Inversion
	case "/5":   c.variation = .Second_Inversion
	case:        return {}, false
	}
	return c, true
}

// Built-in progression `index` (of `BUILTIN_PROGRESSIONS`, clamped), made.
progression_builtin :: proc(index: int) -> Progression {
	b := BUILTIN_PROGRESSIONS[clamp(index, 0, len(BUILTIN_PROGRESSIONS) - 1)]
	p, _ := progression_parse(b.chords, b.name)
	return p
}

// [rt] Chord `index` of progression `p` in key `k`, as built (not ok past
// its chords).
progression_chord :: proc "contextless" (k: Key, p: ^Progression, index: int) -> Chord {
	if index < 0 || index >= p.count do return {}
	c := p.chords[index]
	return chord_build(k, c.degree, c.variation)
}

// A progression chord's numeral as `progression_parse` reads it: "ii7",
// "V/3" (allocated; in lower case where key `k`'s triad there is minor or
// diminished).
progression_numeral :: proc(k: Key, c: Prog_Chord, allocator := context.temp_allocator) -> string {
	@(static, rodata) ROMAN := [7]string{"I", "II", "III", "IV", "V", "VI", "VII"}
	@(static, rodata) MARK := [Variation]string{.Triad = "", .Seventh = "7", .Sus4 = "sus4", .Sus2 = "sus2", .Add9 = "add9", .Sixth = "6", .First_Inversion = "/3", .Second_Inversion = "/5"}
	base := ROMAN[(c.degree % 7 + 7) % 7]
	q := chord_build(k, c.degree, .Triad)
	if q.ok && (q.quality == .Minor || q.quality == .Diminished) do base = strings.to_lower(base, context.temp_allocator)
	return fmt.aprintf("%s%s", base, MARK[c.variation], allocator = allocator)
}
