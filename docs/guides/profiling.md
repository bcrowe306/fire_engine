---
title: Profiling
description: Measuring where the engine and its apps spend their time with Spall traces (fire:prof), the trace summary, and perf on Linux.
---

Fire Engine and its apps have to fit small machines (a Raspberry Pi 4 or 5, a low-end x86
laptop, an ARM laptop), so changes made for speed are measured first and
judged by their numbers on the ARM test machine, not only on a fast Mac.

## Zones: `fire:prof`

`fire:prof` records named zones into a [Spall](https://gravitymoth.com/spall/)
trace (Odin's `core:prof/spall`). It is off unless the build has
`-define:FIRE_PROF=true`; then `prof.zone` costs a few nanoseconds, and off
it compiles to nothing, so zones stay in the code.

```odin
import "fire:prof"

draw_mixer :: proc(a: ^App) {
	prof.zone("mixer") // ends with the scope
	...
	prof.begin("strips")
	...
	prof.end()
}
```

Every thread writes into a buffer of its own (32 MB, made on its first
zone) and names itself with `prof.thread_name`. A full buffer is written
out on its own thread (shown as "Spall Trace Buffer Flush"); on the audio
thread that is a syscall, so a profiling build is for measuring, not for
playing live.

What is zoned now:

- **Audio:** the device callback (`audio callback`), each block of the
  graph (`graph`) and each node in it, by type (`node_type_name`: its
  `type_id`, else its vtable's `name`); the graph's worker threads; in
  Synth 1, each voice step (`synth voice`), its oscillators (`synth osc`)
  and filters (`synth filter`), and its effects chain (`synth effects`).
- **UI:** the frame (`frame`) and its parts (`api_frame`, `host_update`,
  `fake audio`, `workspace`, `project_frame`, `sync`, `editors_frame`),
  every panel by its title (`Mixer`, `Sequence`, ...), the toolbar and
  status bar, SDL's events (`events`), `im.Render` and the GPU draw
  (`gpu draw`).

## Recording a trace

Call `prof.start(path)` and `prof.stop()` around what to measure, in a build
with `-define:FIRE_PROF=true`. [Pads](https://github.com/bcrowe306/pads) does it with `--trace FILE` in
its profiling build:

```bash
task app:pads-prof                       # in Pads' repository
.build/app/pads-prof --trace pads.spall  # use it; the trace is written when it quits
```

Open the file at [gravitymoth.com/spall](https://gravitymoth.com/spall/) for
a timeline, or summarize it:

```bash
python3 scripts/prof.py pads.spall --per frame --budget graph=5333
python3 scripts/prof.py before.spall after.spall --compare --per frame
```

For each thread (graph workers merged), each zone's calls, total and self
time (less the zones inside it), the median and 99th percentile of one
call, and with `--per frame` its time per frame. `--budget ZONE=US` sets a
zone's calls against a budget: an audio block of 256 frames at 48 kHz is
5333 µs, a frame at 60 a second 16667 µs.

## The benchmark

Pads' `scripts/profile.sh` is the benchmark of the whole: it plays a heavy
project (eight synth pads of three
oscillators × four unison voices and two filters, four with chorus and
reverb, holding chords; drums and a chopped loop; inserts, a bus reverb)
headless on the fake device, with each main view shown (Sequence, Mixer,
Song, Perform), and an empty project; a trace and a summary of each go into
DIR. On a machine without a GPU, `gpu draw` is the software renderer's.

## Cache and branch counters: perf (Linux)

```bash
perf stat -e cycles,instructions,cache-misses,L1-dcache-load-misses,LLC-load-misses,dTLB-load-misses,branch-misses -- \
  .build/app/pads-prof --fake --headless --profile 600 --drive .build/profile/heavy-sequence.txt
perf record -F 1999 -g -- .build/app/pads-prof --fake --headless --profile 600 --drive .build/profile/heavy-sequence.txt
perf report --no-children --sort symbol
```

Virtual machines may not pass the hardware counters through (perf then
reports them `<not supported>`); `perf record` still samples by time.

## What it has found

Measured 2026-11-14, the heavy project's audio alone (`heavy-audio`) on the
ARM machine (AWS t4g.small: 2 Graviton2 cores), as a share of a 256-frame
block:

| | median | p99 |
|---|---|---|
| before | 43.3% | 47.2% |
| after the reverb, chorus and loudness meter | 32.5% | 37.9% |
| after the pads' strips and flat EQ bands | 30.0% | 34.0% |
| after the effects' second round | 28.3% | 32.5% |
| after the chorus's interleaved lines | 27.5% | 31.0% |

- **The reverb** (Synth 1's, and the inserts' and buses', which are the
  same): its delays' wander called `sin` or `cos` sixteen times a sample;
  now a point turned a step each sample gives the four phases it needs.
  Its sixteen lines run as four `#simd[4]f32` rows of the 4 × 4 grid it
  mixes them in. 71 → 40 µs a block on an M-series core.
- **The chorus**: its eight delays (a pair a voice) ran one at a time,
  each working out the same filter and mix; now they share those
  (`delay_shared`), and run four at a time, a lane a delay. 67 → 33 µs.
- **The loudness meter** (the master's): its true-peak interpolator ran
  four 12-tap filters a sample in f64, each tap's index taken modulo the
  history; now the four phases are one `#simd[4]f32` sum over a history
  written twice (so the last 12 samples are always in a row). 106 → 12 µs a
  block on ARM; the readings are the same.

- **The pads' strips**: after its inserts each pad ran four nodes, a mute
  gain, its fader, a meter and an output gain, each with its own graph
  bookkeeping; now one `dsp.Strip` (`fire.strip`) does all four, its
  outputs the strip's out and its pre- and post-fader taps.
- **The EQ** (each pad's): a bell or shelf at 0 dB is now skipped (it
  passes its input exactly), so a pad's flat EQ costs nothing. On ARM,
  the graph workers' time in the EQ, gains, meters and strips went from
  397 ms to 182 ms of the heavy run.

- **The effects, a second round** (`tools/fx_bench` times each alone; all
  the same output, bit for bit, at any block size and setting):
  - the reverb's sixteen lines are four interleaved rows (`Line4`): a
    row is written with one vector, and read with its clamps and indices
    worked out a vector at a time. 40 → 22 µs a block on an M-series core.
  - the phaser runs its two sides in one loop, their state in locals:
    each side's twelve all-passes are one long chain of dependent sums a
    sample, and two chains side by side keep the core busy. 46 → 24 µs.
  - the soft clip on the delays' feedback (`clip_large`) is skipped
    below its knee, where it is the input itself: the chorus 28 → 20 µs,
    the delay and flanger 6 → 5 µs.
  - the compressor's powers are skipped while an envelope sits at its
    threshold (the ratio is then 1).

  - the chorus's eight delays keep their lines as two `Line4`s a side
    (four delays a group), as the reverb's: 20 → 14 µs on an M-series
    core, 61 → 49 µs on ARM. A voice switched on (more voices while it
    plays) starts clean, its lanes cleared, where before it played on
    from what it held when it stopped.

  On ARM, Synth 1's effects 1091 → 828 ms of the heavy run (the gain is
  smaller there than on the Mac's wider cores).

Synth effects went from 45% of the graph workers' time to 30%, then a
sixth less again. What is
left, largest first: the synth's voices (oscillators, filters: SIMD
unison already), its effects (on ARM, the reverb and compressor still
about 60 µs a block each, the chorus 49: the compressor's six powers a
sample, the chorus's and reverb's reads from their lines, a lane at a
time), and the inserts.

In the UI (per frame, on an M-series core; ARM is four to five times
that): the API's change subscriptions built a snapshot of every topic
each frame, though Pads itself subscribes to none (47 µs; 89 µs on
ARM); now only topics someone subscribes to are looked at, and a topic's
first subscriber takes its snapshot (0.1 µs). What a frame gives the GPU
is modest (`pads --profile` prints it: 6,600 to 23,000 vertices, 90 to
315 draw commands), well within a Raspberry Pi's GPU. The rest is spread
out: the Mixer's strips (about 10 µs each), the device editor (60 µs),
the Sequence view (55 µs). For small machines **Settings > Appearance >
Frame rate** caps the frames a second (60 or 30): the UI's cost goes with
its frames.

## Smaller pieces

- `tools/synth_bench`: Synth 1's voices against their budget, with one
  thing taken away at a time.
- `tools/fx_bench`: each effect of `fire:fx` (Synth 1's chain, Pads'
  inserts and bus effects) alone, with a hash of its output to show a
  change kept the sound (`varied`: other settings than the defaults).
- `tools/node_bench`: each engine node, and a mix of tracks.
- `gallery --profile N`: the CPU time of N frames drawn flat out.
