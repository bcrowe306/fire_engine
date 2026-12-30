---
title: Scales, chords and progressions
description: Keys and their chords, voice leading, chord names, progressions and pad layouts with fire:harmony.
---

[`fire:harmony`](/reference/harmony/) is the music theory an instrument, a
sequencer or a controller needs: scales and keys, the chords a key makes,
voice leading, names, progressions, and layouts of a key on a grid of pads.
It has no state and makes no sound: values in, values out.

**Pitches** are semitones from a C you choose, so 0 is that C and 12 the one
above. Add your base key (60, say) to play them. **Degrees** count the key's
own notes from its root, 0; past the last note they go on an octave up, and
below 0 down.

## Keys

```odin
import "fire:harmony"

k := harmony.Key{scale = .Dorian, root = 2} // D dorian
harmony.key_name(k)                         // "D dorian"
harmony.degree_pitch(k, 4)                  // 9: A, its fifth note
harmony.in_key(k, 6)                        // false: F#
```

To keep live notes in the key, make its mask once and snap to it, on the
audio thread if you like:

```odin
mask := harmony.key_mask(k)
pitch = harmony.snap_to_key(mask, pitch) // the nearest note of the key
```

## Chords

`chord_build` makes a chord on a degree from the key's own notes: a triad, a
7th, sus4, sus2, add9, 6th, or an inversion of the triad. `ok` is false when
the key doesn't have the notes, and such a chord is named "–".

```odin
c := harmony.chord_build(k, 0, .Seventh)
harmony.chord_name(k, c)    // "i7 Dm7"
harmony.chord_symbol(k, c)  // "Dm7"
harmony.chord_numeral(k, c) // "i7"
```

To play one after another smoothly, lead each from the one before, then
spread it. Keep the chord as led, not as spread, for the next:

```odin
prev: harmony.Chord_Notes // the last chord (none yet)

next := harmony.voice_lead(c.notes, prev) // the inversion closest to it
prev = next
played := harmony.spread_chord(next, .Open)
for p in harmony.chord_slice(&played) do note_on(60 + p)
```

`chord_voiced` does all of it in one call, and `voice_chord` moves the
result an octave up or doubles its bass below.

## Progressions

A progression is a list of numerals, so it follows any key:

```odin
p, ok := harmony.progression_parse("ii7 V7 I7 vi", "Mine")
for i in 0 ..< p.count do play(harmony.progression_chord(k, &p, i))
```

A numeral is a degree, I to VII in either case, with an optional mark: `7`,
`sus4`, `sus2`, `add9`, `6`, or `/3` and `/5` for the inversions.
`BUILTIN_PROGRESSIONS` has 40, grouped by the styles in
`PROGRESSION_STYLES`; `progression_builtin` makes one by its index.

## A key on a grid of pads

`grid_note` says what a pad plays, for a grid of any width, with the key's
root at the bottom left. `Grid_Layout` chooses the rows: a fourth or a third
apart in the key, the key's notes in one line, or every semitone.

```odin
for row in 0 ..< 8 do for col in 0 ..< 8 {
	n := harmony.grid_note(k, .Fourths, col, row, 8)
	light(col, row, .Root if n.root else .In_Key if n.in_key else .Dim)
}
```

## Threads, memory and saving

- Everything about pitches is marked *Realtime-safe* in the reference: it
  allocates nothing. Making names and parsing progressions allocates
  (names in the allocator you pass, by default the temporary one): do that
  on the control thread.
- `Scale`, `Variation`, `Spread`, `Grid_Layout` and `Chord_Voicing` keep
  their values, so you can save them as numbers. New ones are only added at
  the end.

Pads uses all of it for its Scale, Chords and Progressions modes: see
[its design notes](https://github.com/bcrowe306/pads/blob/main/docs/design/scales-chords.md).
