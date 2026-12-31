package test_link

import "core:log"
import "core:math"
import "core:testing"
import "core:time"

import "fire:core"
import "fire:link"
import "fire:rt"
import abl "fire:sys/abl_link"
import tb "fire:timebase"
import "fire:transport"

SR :: 48_000.0
BLOCK :: 480 // 10 ms

BLOCK_NS :: u64(BLOCK * 1e9 / SR)

// A clock run in real time, as a device would. Blocks follow each other with
// no gap, each stamped with the time it starts; a thread that wakes late
// catches up. (A block per sleep, stamped with the time then, falls behind
// wherever sleeps run long: 10 ms take 20 to 45 on GitHub's macOS runners,
// and to the clock every block is then an xrun.)
Device :: struct {
	c:       ^transport.Clock,
	next_ns: u64, // when the next block starts; 0 before the first
	// The last block's start, and the grid there.
	last_ns: u64,
	grid:    f64,
}

// Runs every block that has started by now.
run_due :: proc(d: ^Device) {
	now := rt.host_time_ns()
	if d.next_ns == 0 do d.next_ns = now
	for d.next_ns <= now {
		ctx := core.Process_Context{frames = BLOCK}
		d.last_ns = d.next_ns
		transport.process(d.c, &ctx, proc(user: rawptr, seg: ^core.Process_Context) {
			d := (^Device)(user)
			if seg.transport.host_ns == d.last_ns do d.grid = f64(seg.transport.grid)
		}, d, d.last_ns)
		d.next_ns += BLOCK_NS
	}
}

// Runs `devices` for `span`.
run_for :: proc(span: time.Duration, devices: ..^Device) {
	start := time.tick_now()
	for {
		for d in devices do run_due(d)
		if time.tick_since(start) >= span do return
		time.sleep(5 * time.Millisecond)
	}
}

// Link's own time (µs) at host time `host_ns`.
link_time :: proc(l: abl.Link, host_ns: u64) -> i64 {
	// Read between two host times close together, so that this thread losing
	// the CPU in between doesn't show as a difference.
	best := max(u64)
	offset: i64
	for _ in 0 ..< 20 {
		before := rt.host_time_ns()
		us := abl.clock_micros(l)
		after := rt.host_time_ns()
		if after - before < best {
			best = after - before
			offset = us - i64(before + best / 2) / 1000
		}
	}
	return i64(host_ns) / 1000 + offset
}

// The beat Link `l` gives for host time `host_ns`. Comparing at the block's own
// time keeps the check independent of how late this thread runs.
link_beat_at :: proc(l: abl.Link, state: abl.Session_State, host_ns: u64, quantum: f64) -> f64 {
	abl.capture_app_session_state(l, state)
	return abl.beat_at_time(state, link_time(l, host_ns), quantum)
}

// Alone in a session: the clock's grid is Link's beat timeline, and local
// tempo changes become the session tempo.
@(test)
clock_follows_link_alone :: proc(t: ^testing.T) {
	testing.set_fail_timeout(t, 30 * time.Second)
	c, _ := transport.create(transport.default_settings(SR))
	defer transport.destroy(c)
	l, err := link.create(120)
	testing.expect_value(t, err, core.Error.None)
	defer link.destroy(l)
	transport.set_sync(c, link.sync(l))
	transport.set_tempo(c, 97)
	probe := abl.create_session_state()
	defer abl.destroy_session_state(probe)
	// Link moves audio-thread commits to the app side on its own thread, so
	// give it time on a loaded machine.
	d := Device{c = c}
	diff := 0.0
	ok := false
	for _ in 0 ..< 100 {
		run_for(50 * time.Millisecond, &d)
		diff = d.grid - link_beat_at(l.handle, probe, d.last_ns, 4)
		if link.session_tempo(l) == 97 && abs(diff) < 0.02 {
			ok = true
			break
		}
	}
	testing.expectf(t, ok, "session tempo %v (want 97); clock grid differs from Link by %v beats", link.session_tempo(l), diff)
	testing.expect_value(t, transport.status(c).tempo_bpm, 97)
	transport.set_sync(c, {})
	run_for(20 * time.Millisecond, &d)
}

// Two members of one session on this machine: a tempo change by the peer
// reaches the clock, and both agree on the beat phase.
@(test)
clock_and_peer_agree :: proc(t: ^testing.T) {
	testing.set_fail_timeout(t, 60 * time.Second)
	c, _ := transport.create(transport.default_settings(SR))
	defer transport.destroy(c)
	l, _ := link.create(120)
	defer link.destroy(l)
	peer := abl.create(120)
	defer abl.destroy(peer)
	state := abl.create_session_state()
	defer abl.destroy_session_state(state)

	transport.set_sync(c, link.sync(l))
	link.enable(l, true)
	abl.enable(peer, true)
	d := Device{c = c}
	found := false
	for _ in 0 ..< 100 {
		run_for(50 * time.Millisecond, &d)
		if link.peers(l) > 0 {
			found = true
			break
		}
	}
	if !found {
		log.warn("no Link peer discovered within 5 s (no multicast on this network?); skipping the two-peer checks")
		transport.set_sync(c, {})
		run_for(20 * time.Millisecond, &d)
		return
	}

	abl.capture_app_session_state(peer, state)
	abl.set_tempo(state, 141, abl.clock_micros(peer))
	abl.commit_app_session_state(peer, state)
	ok := false
	for _ in 0 ..< 100 {
		run_for(50 * time.Millisecond, &d)
		// Link sends tempo as whole microseconds per beat: 141 arrives as 140.99997.
		if abs(transport.status(c).tempo_bpm - 141) < 1e-3 {
			ok = true
			break
		}
	}
	testing.expect(t, ok, "the peer's tempo never reached the clock")
	run_for(200 * time.Millisecond, &d)
	phase_diff := math.mod(d.grid - link_beat_at(peer, state, d.last_ns, 4) + 2, 4) - 2
	testing.expectf(t, abs(phase_diff) < 0.02, "phase differs from the peer by %v beats", phase_diff)

	// And our tempo changes reach the peer.
	transport.set_tempo(c, 88)
	run_for(100 * time.Millisecond, &d)
	reached := false
	for _ in 0 ..< 100 {
		abl.capture_app_session_state(peer, state)
		if abs(abl.tempo(state) - 88) < 1e-3 {
			reached = true
			break
		}
		run_for(50 * time.Millisecond, &d)
	}
	testing.expect(t, reached, "our tempo never reached the peer")
	transport.set_sync(c, {})
	run_for(20 * time.Millisecond, &d)
}

Start_Stop_Rig :: struct {
	using device: Device,
	song:         core.Timeline_Id,
	l:            ^link.Link,
}

// A clock with a song that `l`'s session starts and stops.
rig_make :: proc(r: ^Start_Stop_Rig) {
	r.c, _ = transport.create(transport.default_settings(SR))
	r.song, _ = transport.add_timeline(r.c)
	r.l, _ = link.create(120)
	transport.set_sync(r.c, link.sync(r.l, r.song))
	link.enable_start_stop(r.l, true)
}

rig_destroy :: proc(r: ^Start_Stop_Rig) {
	transport.set_sync(r.c, {})
	run_for(20 * time.Millisecond, r)
	link.destroy(r.l)
	transport.destroy(r.c)
}

// Runs `r` until `cond` holds, for up to 5 s.
run_until :: proc(r: ^Start_Stop_Rig, cond: proc(r: ^Start_Stop_Rig) -> bool) -> bool {
	for _ in 0 ..< 100 {
		run_for(50 * time.Millisecond, r)
		if cond(r) do return true
	}
	return false
}

song_playing :: proc(r: ^Start_Stop_Rig) -> bool {
	_, playing, _ := transport.timeline_status(r.c, r.song)
	return playing
}

song_stopped :: proc(r: ^Start_Stop_Rig) -> bool { return !song_playing(r) }

song_at :: proc(r: ^Start_Stop_Rig) -> f64 {
	pos, _, _ := transport.timeline_status(r.c, r.song)
	return f64(pos)
}

session_playing :: proc(r: ^Start_Stop_Rig) -> bool { return link.session_playing(r.l) }

session_stopped :: proc(r: ^Start_Stop_Rig) -> bool { return !session_playing(r) }

// Sets the session's play state from outside the clock, as a peer would, at
// host time `at_ns`.
set_session_playing :: proc(l: ^link.Link, playing: bool, at_ns: u64) {
	at_us := link_time(l.handle, at_ns)
	abl.capture_app_session_state(l.handle, l.app)
	abl.set_is_playing(l.app, playing, at_us)
	abl.commit_app_session_state(l.handle, l.app)
}

// Beats from the session's start to the end of the clock's last block, which
// is the time `song_at` is for.
beats_since_start :: proc(r: ^Start_Stop_Rig) -> f64 {
	now := link_beat_at(r.l.handle, r.l.app, r.next_ns, 4)
	return now - abl.beat_at_time(r.l.app, abl.time_for_is_playing(r.l.app), 4)
}

// Start/stop sync alone in a session: the timeline's starts and stops become
// the session's, and the session's (another app's, here the app thread's)
// start and stop it at the time they name.
@(test)
start_stop_follows_the_session :: proc(t: ^testing.T) {
	testing.set_fail_timeout(t, 60 * time.Second)
	r: Start_Stop_Rig
	rig_make(&r)
	defer rig_destroy(&r)
	testing.expect(t, link.is_start_stop_enabled(r.l))
	run_for(50 * time.Millisecond, &r)
	testing.expect(t, !link.session_playing(r.l))

	// Here → session.
	transport.play(r.c, r.song)
	testing.expect(t, run_until(&r, session_playing), "a local start never reached the session")
	transport.stop(r.c, r.song)
	testing.expect(t, run_until(&r, session_stopped), "a local stop never reached the session")

	// Session → here, at the time it names: a start 300 ms ahead.
	pos0 := song_at(&r)
	start_ns := rt.host_time_ns() + 300_000_000
	set_session_playing(r.l, true, start_ns)
	run_for(100 * time.Millisecond, &r)
	// (On a stalled machine the blocks may have passed the start by now; the
	// position below still shows an early one.)
	if r.next_ns < start_ns do testing.expect(t, !song_playing(&r), "started before the session's start time")
	testing.expect(t, run_until(&r, song_playing), "the session's start never started the song")
	// Started at the session's start beat: it has played the beats since.
	pos, since := song_at(&r) - pos0, beats_since_start(&r)
	testing.expectf(t, abs(pos - since) < 0.02, "song at %v beats, session started %v beats ago", pos, since)
	set_session_playing(r.l, false, rt.host_time_ns())
	testing.expect(t, run_until(&r, song_stopped), "the session's stop never stopped the song")
	// The clock's own starts and stops aren't echoed back as local ones.
	testing.expect(t, !link.session_playing(r.l))

	// Joining a session that plays: the song starts on its next quantum.
	link.enable_start_stop(r.l, false)
	run_for(20 * time.Millisecond, &r)
	pos0 = song_at(&r)
	set_session_playing(r.l, true, rt.host_time_ns() - 1_000_000_000) // started a second ago
	link.enable_start_stop(r.l, true)
	testing.expect(t, run_until(&r, song_playing), "joining a playing session didn't start the song")
	pos, since = song_at(&r) - pos0, beats_since_start(&r)
	off := math.mod(since - pos + 2, 4) - 2
	testing.expectf(t, abs(off) < 0.02, "song at %v is off the session's phase (%v beats since its start)", pos, since)

	// Off: the session no longer moves it.
	link.enable_start_stop(r.l, false)
	run_for(20 * time.Millisecond, &r)
	set_session_playing(r.l, false, rt.host_time_ns())
	run_for(200 * time.Millisecond, &r)
	testing.expect(t, song_playing(&r), "stopped by the session with start/stop sync off")
}

// The clock loses time (an xrun) between hearing of a start and its beat: the
// song still starts on the session's beat, not later by what was lost. And a
// start taken back before its beat never happens.
@(test)
session_start_survives_an_xrun :: proc(t: ^testing.T) {
	testing.set_fail_timeout(t, 60 * time.Second)
	r: Start_Stop_Rig
	rig_make(&r)
	defer rig_destroy(&r)
	run_for(50 * time.Millisecond, &r)

	start_ns := r.next_ns + 1_000_000_000
	set_session_playing(r.l, true, start_ns)
	testing.expect(t, run_until(&r, session_playing), "the start never reached the session")
	run_for(200 * time.Millisecond, &r)
	r.next_ns += 300_000_000 // blocks that never ran
	testing.expect(t, run_until(&r, song_playing), "the session's start never started the song")
	pos, since := song_at(&r), beats_since_start(&r)
	testing.expectf(t, abs(pos - since) < 0.02, "song at %v beats, session started %v beats ago", pos, since)
	set_session_playing(r.l, false, rt.host_time_ns())
	testing.expect(t, run_until(&r, song_stopped), "the session's stop never stopped the song")

	set_session_playing(r.l, true, r.next_ns + 1_000_000_000)
	run_for(200 * time.Millisecond, &r)
	set_session_playing(r.l, false, rt.host_time_ns())
	run_for(1200 * time.Millisecond, &r)
	testing.expect(t, !song_playing(&r), "a start taken back still started the song")
}

// The clock loses time while the song plays: a moment later the song is where
// the session is again, not behind it by what was lost.
@(test)
a_playing_song_catches_up_after_an_xrun :: proc(t: ^testing.T) {
	testing.set_fail_timeout(t, 60 * time.Second)
	r: Start_Stop_Rig
	rig_make(&r)
	defer rig_destroy(&r)
	run_for(50 * time.Millisecond, &r)
	set_session_playing(r.l, true, r.next_ns + 100_000_000)
	testing.expect(t, run_until(&r, song_playing), "the session's start never started the song")
	run_for(200 * time.Millisecond, &r)
	for gap in ([]u64{300_000_000, 30_000_000}) {
		r.next_ns += gap // blocks that never ran
		run_for(time.Duration(gap) + 300 * time.Millisecond, &r)
		pos, since := song_at(&r), beats_since_start(&r)
		testing.expectf(t, abs(pos - since) < 0.02, "after %d ms lost: song at %v beats, session started %v beats ago", gap / 1_000_000, pos, since)
	}
}

// Two members with start/stop sync: one's start starts the other on the same
// beat phase, and its stop stops it.
@(test)
start_stop_between_peers :: proc(t: ^testing.T) {
	testing.set_fail_timeout(t, 60 * time.Second)
	a, b: Start_Stop_Rig
	rig_make(&a)
	defer rig_destroy(&a)
	rig_make(&b)
	defer rig_destroy(&b)
	link.enable(a.l, true)
	link.enable(b.l, true)
	// Both clocks run on this thread, block by block, from the same time: their
	// songs' positions are for the same moment.
	a.next_ns = rt.host_time_ns()
	b.next_ns = a.next_ns
	both :: proc(a, b: ^Start_Stop_Rig, cond: proc(a, b: ^Start_Stop_Rig) -> bool, tries: int) -> bool {
		for _ in 0 ..< tries {
			run_for(50 * time.Millisecond, a, b)
			if cond(a, b) do return true
		}
		return false
	}
	found := both(&a, &b, proc(a, b: ^Start_Stop_Rig) -> bool { return link.peers(a.l) > 0 && link.peers(b.l) > 0 }, 100)
	if !found {
		log.warn("no Link peer discovered within 5 s (no multicast on this network?); skipping")
		return
	}
	transport.play(a.c, a.song, tb.Quantize.Bar)
	started := both(&a, &b, proc(a, b: ^Start_Stop_Rig) -> bool { return song_playing(a) && song_playing(b) }, 200)
	if !testing.expect(t, started, "a's start never started b") do return
	run_for(200 * time.Millisecond, &a, &b)
	for a.next_ns != b.next_ns do run_due(&a if a.next_ns < b.next_ns else &b) // (a block started between the two)
	pa, pb := song_at(&a), song_at(&b)
	testing.expectf(t, abs(pa - pb) < 0.05, "a at %v beats, b at %v", pa, pb)

	transport.stop(b.c, b.song)
	stopped := both(&a, &b, proc(a, b: ^Start_Stop_Rig) -> bool { return !song_playing(a) && !song_playing(b) }, 200)
	testing.expect(t, stopped, "b's stop never stopped a")
}
