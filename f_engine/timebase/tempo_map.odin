package timebase

import "core:math"
import "core:mem"

// A tempo segment starts at `start` beats with `bpm_start` and ramps linearly
// (in beats) to the next segment's start, reaching `bpm_end`. If bpm_end == bpm_start
// the tempo is constant. The last segment extends forever at bpm_start, and any
// ramp on it is ignored.
Tempo_Point :: struct {
	start:     Beats, // where the segment begins
	bpm_start: f64,   // tempo at `start`
	bpm_end:   f64,   // tempo reached at the *next* point's start
}

// A time signature, e.g. {6, 8} for 6/8.
Meter :: struct {
	numerator:   i32, // beats per bar, in units of the denominator
	denominator: i32, // 2, 4, 8, 16 ...
}

// A meter change. It always starts a bar; the bar before it may be cut short
// (`tempo_map_set_meter_at`).
Meter_Point :: struct {
	bar:   i64, // 0-based bar index where this meter begins
	meter: Meter,
	cut:   Beats, // how much shorter than its meter the bar before is (0: whole)
}

// A musical position as bar, beat and tick, all 0-based. Beats count in the
// meter's denominator (eighths in 6/8), unlike `Beats`, which are quarter notes.
Bar_Beat_Tick :: struct {
	bar:  i64, // 0-based
	beat: i64, // 0-based, in units of the meter denominator
	tick: i64, // 0 ..< ticks per denominator beat
}

// Built and edited on the control thread. The audio thread may read a map that
// is no longer being mutated (publish a new one with an atomic swap).
Tempo_Map :: struct {
	tempos: [dynamic]Tempo_Point, // sorted by start; the first starts at beat 0
	meters: [dynamic]Meter_Point, // sorted by bar; the first starts at bar 0
	// Derived: seconds at each tempo point. Rebuilt by `tempo_map_rebuild`.
	seconds_at: [dynamic]Seconds,
	// Derived: start beat of each meter point.
	meter_beats: [dynamic]Beats,
}

// Control thread. Initializes `m` with one tempo (`bpm`) and one meter, both
// starting at zero. Allocates with `allocator`; free with `tempo_map_destroy`.
tempo_map_init :: proc(m: ^Tempo_Map, bpm: f64 = 120, meter := Meter{4, 4}, allocator := context.allocator) -> mem.Allocator_Error {
	m.tempos      = make([dynamic]Tempo_Point, allocator) or_return
	m.meters      = make([dynamic]Meter_Point, allocator) or_return
	m.seconds_at  = make([dynamic]Seconds, allocator) or_return
	m.meter_beats = make([dynamic]Beats, allocator) or_return
	append(&m.tempos, Tempo_Point{0, bpm, bpm}) or_return
	append(&m.meters, Meter_Point{meter = meter}) or_return
	tempo_map_rebuild(m)
	return nil
}

// Control thread. Frees everything `tempo_map_init` allocated and zeroes `m`.
tempo_map_destroy :: proc(m: ^Tempo_Map) {
	delete(m.tempos)
	delete(m.meters)
	delete(m.seconds_at)
	delete(m.meter_beats)
	m^ = {}
}

// Control thread. Inserts or replaces the tempo point at beat `at` with `bpm`.
// `ramp_to` > 0 ramps linearly (in beats) to that tempo at the next point; < 0
// means constant until the next point. May grow the map's arrays.
tempo_map_set_tempo :: proc(m: ^Tempo_Map, at: Beats, bpm: f64, ramp_to: f64 = -1) -> mem.Allocator_Error {
	assert(bpm > 0)
	p := Tempo_Point{at, bpm, ramp_to > 0 ? ramp_to : bpm}
	i := 0
	for i < len(m.tempos) && m.tempos[i].start < at do i += 1
	if i < len(m.tempos) && m.tempos[i].start == at {
		m.tempos[i] = p
	} else {
		inject_at(&m.tempos, i, p) or_return
	}
	tempo_map_rebuild(m)
	return nil
}

// Control thread. Inserts or replaces the meter change at 0-based `bar`.
// Later changes keep their bars. May grow the map's arrays.
tempo_map_set_meter :: proc(m: ^Tempo_Map, bar: i64, meter: Meter) -> mem.Allocator_Error {
	assert(meter.numerator > 0 && meter.denominator > 0)
	p := Meter_Point{bar = bar, meter = meter}
	i := 0
	for i < len(m.meters) && m.meters[i].bar < bar do i += 1
	if i < len(m.meters) && m.meters[i].bar == bar {
		m.meters[i].meter = meter
	} else {
		inject_at(&m.meters, i, p) or_return
	}
	tempo_map_rebuild(m)
	return nil
}

// Control thread. Inserts or replaces the meter change at beat `at`, which
// starts a bar there: in the middle of one, that bar is cut short. Later
// changes keep their beats (their bars are counted again). May grow the
// map's arrays.
tempo_map_set_meter_at :: proc(m: ^Tempo_Map, at: Beats, meter: Meter) -> mem.Allocator_Error {
	assert(meter.numerator > 0 && meter.denominator > 0)
	at := at
	at = max(at, 0)
	i := 0
	for i < len(m.meters) && m.meter_beats[i] < at - BAR_EPS do i += 1
	if i < len(m.meters) && m.meter_beats[i] <= at + BAR_EPS {
		m.meters[i].meter = meter
	} else {
		reserve(&m.meter_beats, len(m.meters) + 1) or_return
		inject_at(&m.meters, i, Meter_Point{meter = meter}) or_return
		inject_at(&m.meter_beats, i, at) or_return
	}
	for j in max(i, 1) ..< len(m.meters) {
		length := f64(m.meter_beats[j] - m.meter_beats[j - 1])
		bar := beats_per_bar(m.meters[j - 1].meter)
		bars := max(math.ceil((length - f64(BAR_EPS)) / bar), 1)
		cut := bars * bar - length
		m.meters[j].bar = m.meters[j - 1].bar + i64(bars)
		m.meters[j].cut = Beats(cut) if cut > f64(BAR_EPS) else 0
	}
	tempo_map_rebuild(m)
	return nil
}

// A stretch of a tempo map, for `tempo_map_unroll`: from beat `from` up to
// beat `to`.
Tempo_Span :: struct {
	from, to: Beats,
}

// Control thread. Makes `dst` the tempo map of `src` played in `spans`, one
// after the other from beat `at`: what a timeline that counts on needs when
// what it plays goes round a loop or jumps. Each span has the tempos (ramps
// cut where it ends), time signatures and bar lines `src` has there; one that
// begins in the middle of a bar starts a bar. The last goes on past its `to`,
// as `src` does; before `at` it is as at `src`'s start. `dst` is another map
// than `src`, from `tempo_map_init`; what it had is replaced.
//
//	// A song looping beats 8..16, the first four times round:
//	tb.tempo_map_unroll(&m, &song, {{0, 16}, {8, 16}, {8, 16}, {8, 16}})
tempo_map_unroll :: proc(dst, src: ^Tempo_Map, spans: []Tempo_Span, at: Beats = 0) -> mem.Allocator_Error {
	assert(dst != src)
	clear(&dst.tempos)
	clear(&dst.meters)
	append(&dst.tempos, Tempo_Point{0, src.tempos[0].bpm_start, src.tempos[0].bpm_start}) or_return
	append(&dst.meters, Meter_Point{meter = src.meters[0].meter}) or_return
	tempo_map_rebuild(dst)

	// A bar line of `src`'s, where the ones so far don't lead to it or its
	// meter is another.
	place :: proc(dst: ^Tempo_Map, at: Beats, meter: Meter) -> mem.Allocator_Error {
		last := len(dst.meters) - 1
		if dst.meters[last].meter == meter {
			bars := f64(at - dst.meter_beats[last]) / beats_per_bar(meter)
			if abs(bars - math.round(bars)) * beats_per_bar(meter) < f64(BAR_EPS) do return nil
		}
		return tempo_map_set_meter_at(dst, at, meter)
	}

	at := at
	for span, k in spans {
		open := k + 1 == len(spans)
		if !open && span.to <= span.from do continue
		// Meters: at the span's start, at its first bar line, at each change.
		meter, _, beat0 := meter_at_beat(src, span.from)
		place(dst, at, meter) or_return
		bar := beats_per_bar(meter)
		line := beat0 + Beats((math.floor(f64(span.from - beat0 + BAR_EPS) / bar) + 1) * bar)
		for b in src.meter_beats do if b > span.from + BAR_EPS do line = min(line, b)
		if open || line < span.to - BAR_EPS {
			line_meter, _, _ := meter_at_beat(src, line)
			place(dst, at + line - span.from, line_meter) or_return
		}
		for p, i in src.meters do if b := src.meter_beats[i]; b > span.from + BAR_EPS && (open || b < span.to - BAR_EPS) {
			place(dst, at + b - span.from, p.meter) or_return
		}
		// Tempos: the segment the span starts in, and those that start in it.
		for i := tempo_index(src, span.from); i < len(src.tempos); i += 1 {
			p := src.tempos[i]
			start := max(p.start, span.from)
			if !open && start >= span.to do break
			to := p.bpm_start
			if i + 1 < len(src.tempos) {
				to = p.bpm_end
				if !open && src.tempos[i + 1].start > span.to do to = tempo_at(src, span.to)
			}
			point := Tempo_Point{at + start - span.from, tempo_at(src, start), to}
			if last := &dst.tempos[len(dst.tempos) - 1]; last.start == point.start do last^ = point
			else do append(&dst.tempos, point) or_return
		}
		at += span.to - span.from
	}
	tempo_map_rebuild(dst)
	return nil
}

// Beats closer than this are one: a bar line reached by adding up floats.
@(private)
BAR_EPS :: Beats(1e-6)

// Control thread. Recomputes the derived tables (`seconds_at`, `meter_beats`).
// The setters call it; call it yourself only after editing `tempos` or
// `meters` directly.
tempo_map_rebuild :: proc(m: ^Tempo_Map) {
	resize(&m.seconds_at, len(m.tempos))
	t := Seconds(0)
	for i in 0 ..< len(m.tempos) {
		m.seconds_at[i] = t
		if i + 1 < len(m.tempos) {
			t += segment_seconds(m.tempos[i], m.tempos[i + 1].start - m.tempos[i].start, m.tempos[i + 1].start - m.tempos[i].start)
		}
	}
	resize(&m.meter_beats, len(m.meters))
	b := Beats(0)
	for i in 0 ..< len(m.meters) {
		m.meter_beats[i] = b
		if i + 1 < len(m.meters) {
			bars := m.meters[i + 1].bar - m.meters[i].bar
			b += Beats(f64(bars) * beats_per_bar(m.meters[i].meter)) - m.meters[i + 1].cut
		}
	}
}

// [rt] Length of one bar of `meter` in quarter notes (6/8 gives 3).
beats_per_bar :: #force_inline proc "contextless" (meter: Meter) -> f64 {
	return f64(meter.numerator) * 4.0 / f64(meter.denominator)
}

// --- tempo-map conversions ([rt]-safe: read-only, no allocation) -------------

// [rt] Tempo in BPM at beat `b`, following ramps.
tempo_at :: proc "contextless" (m: ^Tempo_Map, b: Beats) -> f64 {
	i := tempo_index(m, b)
	p := m.tempos[i]
	if i + 1 >= len(m.tempos) do return p.bpm_start
	return p.bpm_start + ramp_slope(p, m.tempos[i + 1].start - p.start) * f64(b - p.start)
}

// [rt] Converts a beat position to seconds since transport zero, following
// tempo changes and ramps.
beats_to_seconds :: proc "contextless" (m: ^Tempo_Map, b: Beats) -> Seconds {
	i := tempo_index(m, b)
	p := m.tempos[i]
	length := i + 1 < len(m.tempos) ? m.tempos[i + 1].start - p.start : 0
	return m.seconds_at[i] + segment_seconds(p, b - p.start, length)
}

// [rt] Converts seconds since transport zero to a beat position. Inverse of
// `beats_to_seconds`.
seconds_to_beats :: proc "contextless" (m: ^Tempo_Map, t: Seconds) -> Beats {
	i := len(m.tempos) - 1
	for i > 0 && m.seconds_at[i] > t do i -= 1
	p := m.tempos[i]
	dt := f64(t - m.seconds_at[i])
	if i + 1 >= len(m.tempos) {
		return p.start + Beats(dt * p.bpm_start / 60.0)
	}
	return p.start + ramp_beats(p.bpm_start, ramp_slope(p, m.tempos[i + 1].start - p.start), Seconds(dt))
}

// [rt] Converts a frame position at `sample_rate` (Hz) to a beat position.
samples_to_beats :: proc "contextless" (m: ^Tempo_Map, s: Sample_Time, sample_rate: f64) -> Beats {
	return seconds_to_beats(m, samples_to_seconds(s, sample_rate))
}

// [rt] Converts a beat position to frames at `sample_rate` (Hz), rounding to
// the nearest frame.
beats_to_samples :: proc "contextless" (m: ^Tempo_Map, b: Beats, sample_rate: f64) -> Sample_Time {
	return seconds_to_samples(beats_to_seconds(m, b), sample_rate)
}

// [rt] The meter in effect at beat `b`, with the 0-based bar and the beat
// position where that meter begins.
meter_at_beat :: proc "contextless" (m: ^Tempo_Map, b: Beats) -> (meter: Meter, bar_start: i64, beat_start: Beats) {
	i := len(m.meters) - 1
	for i > 0 && m.meter_beats[i] > b do i -= 1
	return m.meters[i].meter, m.meters[i].bar, m.meter_beats[i]
}

// [rt] Converts a beat position to bar/beat/tick, with `ppq` ticks per quarter
// note. Ticks are rounded to the nearest whole tick.
beats_to_bbt :: proc "contextless" (m: ^Tempo_Map, b: Beats, ppq: i64 = DEFAULT_PPQ) -> Bar_Beat_Tick {
	meter, bar0, beat0 := meter_at_beat(m, b)
	quarters_per_unit := 4.0 / f64(meter.denominator)
	ticks_per_unit := i64(math.round(f64(ppq) * quarters_per_unit))
	units_per_bar := i64(meter.numerator)
	total_ticks := i64(math.round(f64(b - beat0) / quarters_per_unit * f64(ticks_per_unit)))
	ticks_per_bar := units_per_bar * ticks_per_unit
	bar := total_ticks / ticks_per_bar
	rem := total_ticks % ticks_per_bar
	// Rounded up to where the next meter starts, in a bar cut short.
	for p, i in m.meters do if p.bar > bar0 {
		if p.cut > 0 && total_ticks >= i64(math.round(f64(m.meter_beats[i] - beat0) / quarters_per_unit * f64(ticks_per_unit))) do return {p.bar, 0, 0}
		break
	}
	return {bar0 + bar, rem / ticks_per_unit, rem % ticks_per_unit}
}

// [rt] Converts bar/beat/tick (with `ppq` ticks per quarter note) to a beat
// position. Inverse of `beats_to_bbt`.
bbt_to_beats :: proc "contextless" (m: ^Tempo_Map, bbt: Bar_Beat_Tick, ppq: i64 = DEFAULT_PPQ) -> Beats {
	i := len(m.meters) - 1
	for i > 0 && m.meters[i].bar > bbt.bar do i -= 1
	meter := m.meters[i].meter
	quarters_per_unit := 4.0 / f64(meter.denominator)
	ticks_per_unit := f64(ppq) * quarters_per_unit
	b := f64(m.meter_beats[i])
	b += f64(bbt.bar - m.meters[i].bar) * beats_per_bar(meter)
	b += f64(bbt.beat) * quarters_per_unit
	b += f64(bbt.tick) / ticks_per_unit * quarters_per_unit
	return Beats(b)
}

// [rt] Tempo ramp at beat `b`, in bpm per beat (0 when constant).
tempo_slope_at :: proc "contextless" (m: ^Tempo_Map, b: Beats) -> f64 {
	i := tempo_index(m, b)
	if i + 1 >= len(m.tempos) do return 0
	return ramp_slope(m.tempos[i], m.tempos[i + 1].start - m.tempos[i].start)
}

// [rt] The first tempo point or meter change strictly after beat `b`, or
// ok = false if there is none.
next_change_after :: proc "contextless" (m: ^Tempo_Map, b: Beats) -> (at: Beats, ok: bool) {
	for p in m.tempos do if p.start > b {
		at, ok = p.start, true
		break
	}
	for mb in m.meter_beats do if mb > b {
		if !ok || mb < at do at, ok = mb, true
		break
	}
	return
}

// --- internals ---------------------------------------------------------------

@(private)
tempo_index :: proc "contextless" (m: ^Tempo_Map, b: Beats) -> int {
	i := len(m.tempos) - 1
	for i > 0 && m.tempos[i].start > b do i -= 1
	return i
}

// bpm per beat across a segment of `length` beats. Zero for the open-ended last segment.
@(private)
ramp_slope :: #force_inline proc "contextless" (p: Tempo_Point, length: Beats) -> f64 {
	if length <= 0 do return 0
	return (p.bpm_end - p.bpm_start) / f64(length)
}

// Seconds elapsed `db` beats into segment `p` (whose total length is `length` beats).
// dt/db = 60/tempo(b), tempo(b) = t0 + k*b  =>  t = 60/k * ln(1 + k*b/t0)
@(private)
segment_seconds :: proc "contextless" (p: Tempo_Point, db: Beats, length: Beats) -> Seconds {
	return ramp_seconds(p.bpm_start, ramp_slope(p, length), db)
}
