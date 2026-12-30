# Fire Engine tests

Each directory under `tests/` (except `golden/`) is an Odin test package.

```bash
./scripts/test.sh                       # everything, -o:none, with -vet -strict-style
FIRE_OPT=speed ./scripts/test.sh        # optimized
FIRE_OPT="none speed" ./scripts/test.sh # both at once (CI runs both)
./scripts/test.sh dsp                   # one package
```

All packages (and opt levels) build and run concurrently, except packages with a
`SERIAL` file. Those are real-device streaming tests, or tests making
system-wide device changes. They compile in parallel and then run one at a
time after the rest, so other work can't preempt their audio threads. Output is printed per
package when everything finishes: one summary line on success, the full log on
failure. Logs stay in `.test_artifacts/.run/`. `FIRE_TIMEOUT` (seconds, default
600) kills a hung package, which then fails. `FIRE_JOBS` caps concurrency
(default: CPU count). Each compile needs about 300 MB.

| Package    | Covers |
|------------|--------|
| `testkit`  | The framework itself: generators, FFT, analyzers, WAV, trap allocator, NaN-sentinel detection, event delivery, and proof that the invariance check catches non-sample-accurate nodes |
| `timebase` | Sample/second/beat/tick/BBT conversions, tempo ramps, meter changes |
| `rt`       | Flush-to-zero, SPSC queue (including a 2-thread stress test) |
| `dsp`      | Smoother, gain, one-pole lowpass |
| `backend`  | Format conversion, block splitting, timestamps, channel selection, loopback through every format and plane layout, xrun/unplug/format events, rt allocations, threaded start/stop (all on the fake driver) |
| `alsa`     | Linux only. Header constants, enumeration; with `snd-aloop` loaded: bit-exact loopback at 1024-frame periods, no rt allocations, timestamp order, start/stop, a forced stall reported as an xrun with recovery, rejected setups (skipped without snd-aloop) |
| `jack`     | Linux (where libjack and jackd exist). A private `jackd -d dummy`: bit-exact loopback by patching our outputs to our inputs, port/client registration → Devices_Changed, server shutdown → Device_Lost, server-owned rate and period |
| `wasapi`   | Windows only. Endpoint listing; with VB-CABLE installed: loopback (exact scaled copy), no rt allocations, timestamp order, start/stop, a forced stall reported as an xrun with recovery, rejected setups (skipped without VB-CABLE) |
| `coreaudio` | macOS only. SDK struct layouts, host clock vs CoreAudio, device listing; with BlackHole 2ch installed: loopback, start/stop, rate-change events (skipped without it) |
| `midi`     | Byte-stream parser (running status, real-time inside messages and SysEx, split/aborted SysEx), sender holding messages for non-scheduling drivers, MIDI 1.0 ⇄ UMP, SysEx packets and reassembly, jitter-free input scheduling over any block split, late/future/out-of-order events, SysEx queue stress, output sender |
| `coremidi` | macOS only. SDK layouts; loopback through our own virtual source and destination: messages, port tags, timestamps, 300- and 1000-byte SysEx, disconnect |
| `alsa_midi` | Linux only. Event layout; loopback through our own virtual ports: messages, port tags, 50 ms queue scheduling with kernel timestamps, 1 KB and 3 KB SysEx, unsubscribe, bad arguments (skipped without snd-seq) |
| `winmm_midi` | Windows only. MIDIHDR layout; through a teVirtualMIDI echo port: messages, 3 KB and 10 KB SysEx (across buffers), sender-held scheduling, Unsupported virtual ports (skipped without loopMIDI's driver) |
| `link`     | Ableton Link (skipped until `./scripts/link.sh` is run): the clock against Link's beat timeline, alone and with a peer; start/stop sync both ways, between peers, joining a session that plays, a start that comes after an xrun, a start taken back. The clock is fed as a device feeds it, by the time that has passed, so late wake-ups don't matter |

## CI

`.github/workflows/ci.yml` runs on every push and pull request:

- **test**, on macOS, Linux (x86-64 and ARM64) and Windows, at `-o:none` and
  `-o:speed`: `scripts/test.sh`. At `-o:none` also the examples, the
  reference, and the app layer type-checked (`odin check`) with each system's
  own code.
- **app**, on Linux: `task deps` (its libraries cached until `taskfiles/deps.yml`
  or a script it runs changes), then `tests/app_ui`, `task app:ui-tests` and the
  widget gallery on Mesa's software Vulkan. Pads' end-to-end tests, in its own
  repository, cover the rest of the app layer.

A failed job uploads `.test_artifacts/` (the app job also its screenshots).
The runners have no sound or MIDI devices: tests that need one skip there.

## Writing a DSP test

Always go through the null backend:

```odin
n := dsp.gain_create()
defer core.node_destroy(&n)

input := kit.buffer_make(2, 48_000, SR, context.temp_allocator)
kit.sine(input.channels[0], SR, 440, 0.5)
kit.buffer_mono_to_all(input)

cfg := kit.default_render_config()
cfg.blocks = kit.Random_Blocks{seed = 1, min = 0, max = cfg.max_block}
cfg.events = {{10_000, core.Param_Value{dsp.GAIN_PARAM_DB, -6}}}   // absolute frame

out, report := kit.render(&n, input, cfg, context.temp_allocator)
defer kit.render_report_destroy(&report)
kit.expect_clean_render(t, report)   // no rt allocs, every sample written & finite
```

Then assert behavior with analyzers: `tone_amplitude`, `response_db` (from an
impulse render), `thd_n_db`, `max_curvature` (clicks), `estimate_latency`,
`compare_buffers`. For any node that takes events, add `expect_block_invariant`
with `standard_block_patterns`.

## What `render` enforces on every `process` call

- `context.allocator` and `context.temp_allocator` are a **trap**: every allocation is counted, and the first call site is recorded.
- Output buffers are pre-filled with **NaN**, so any sample the node didn't write fails `expect_clean_render`.
- **FTZ/DAZ** is on, as on a real audio thread.
- Block sizes follow the configured pattern, including 0-frame blocks and sizes that change every call.
- Events are delivered sorted, with block-relative offsets. `Transport` advances with `frame`, plus the grid and tempo from `tempo_bpm` or a `Tempo_Map`, and one timeline, `RENDER_TIMELINE`, that plays when `playing` is set (from `play_from`, looping over `loop_beats` if given; `grid_start` puts the grid elsewhere, and blocks are split where the timeline starts or wraps, as the clock splits them).
- Each call is timed against its real-time budget (`report.timing`).

`testkit.Probe` is a pass-through node that records the events and transport it
saw. Use it to verify anything that claims to deliver events sample-accurately
(the graph, backends).

## Golden files

`kit.expect_golden(t, golden_dir(), "name", out)` compares against `tests/golden/name.wav`.
A missing or mismatched golden fails the test and writes `expected/actual/diff.wav`
plus `info.txt` into `.test_artifacts/<name>/`. `test.sh` then runs `scripts/plot.py`
to produce `plot.png` (waveform overlay, diff, and spectrum).

Regenerate on purpose only, and look at the plot first:

```bash
FIRE_UPDATE_GOLDEN=1 ./scripts/test.sh dsp
```
