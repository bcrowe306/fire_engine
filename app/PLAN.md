# Application layer: plan

A library for building audio applications on Fire Engine (`app/`). The engine
(`f_engine/`) never imports it. It was planned and built together with
[Pads](https://github.com/bcrowe306/pads), a sampler and sequencer now in its own repository; Pads' half of
this plan, done, is in this file's history.

## Decisions

| Topic | Decision |
|-------|----------|
| Layout | `app/` is its own collection (`-collection:app=app`): `app:core` (no GUI), `app:ui` (SDL3 + Dear ImGui). |
| Window, input | SDL3 through Odin's `vendor:sdl3`, **statically linked** (built from pinned source per platform). |
| GUI | Dear ImGui, docking branch, through the odin-imgui bindings vendored in `vendor/imgui/` (MIT), **statically linked**. |
| Renderer | SDL_GPU (Metal on macOS, Vulkan on Linux and the Raspberry Pi, D3D12 on Windows), with ImGui's SDL_GPU backend. |
| Look | A modern flat style built from design tokens (colour, spacing, radius, type), dark and light, switchable at runtime. Open Sans (SIL OFL) as the font, embedded in the binary. |
| Release | One executable per platform: no SDL or ImGui dylibs, fonts and shaders embedded. |

## Library: `app:core` (headless)

Usable without a GUI, so a headless box (a Pi in a pedal) can run the same
model, commands and engine host.

- **Events.** A typed event bus. Publish/subscribe by event type, with
  subscription handles; queued delivery (drained once per frame on the UI
  thread) and immediate delivery. The audio thread publishes through a
  lock-free queue (meters, transport position, MIDI in, recording progress)
  without allocating; the bus forwards on the UI thread.
- **Commands and undo/redo.** A command has `do`, `undo`, a name, and an
  optional `merge` (consecutive knob moves become one undo step).
  Transactions group several commands into one step. The history keeps
  undo and redo stacks with a size limit, a "saved" marker for the
  unsaved-changes flag, and emits events on change. **Every edit to the
  model goes through a command**; widgets never write state directly.
- **State.** The document model as plain structs with stable IDs
  (pads, samples, sequences, slots, buses, effect slots). Changes are
  published as events. Serialization uses the engine's chunk format
  (`core.State_Writer`), versioned per chunk, stored as `fire:session` app
  chunks next to the engine's own state. Preferences (devices, theme,
  recent files, MIDI maps) live in a separate settings file.
- **Engine host.** Owns the audio device, clock, graph, streamer, disk
  writer and node registry. Opens and switches devices, survives a device
  being unplugged (reopens when it returns), renders offline for export.
  A **reconciler** maps the model to the engine: after each command it
  applies the difference (add a node, set a parameter, swap a clip), so
  the model is the source of truth and undo just works.
- **Jobs.** Background work with progress and cancel (decoding, chopping,
  stretching, exporting), reporting through the event bus.

## Library: `app:ui` (SDL3 + ImGui)

- **Platform.** SDL3 window, SDL_GPU device, ImGui docking context, frame
  loop with vsync and an idle mode (redraw only on input or events), high-DPI
  scaling, file drag-and-drop, native open/save dialogs (SDL3's).
- **Theme.** Design tokens to ImGui style and colours; dark and light;
  Open Sans regular, semibold and bold at a few sizes; a small embedded
  icon set (decided at M2, licence permitting).
- **Widgets.** Knob, fader, meter (peak and RMS, peak hold), pad, toggle,
  segmented control, waveform view (zoom, markers, selection), step grid,
  piano roll, automation lane, XY pad. Each returns what the user did; the
  caller turns that into a command.
- **Panels.** A panel interface (title, draw, menu items) with a docked
  layout that is saved; keyboard shortcuts bound to named actions; a
  command palette; notifications (toasts).

## Testing approach

- `app:core` is tested headless like the engine (commands round-trip
  through undo and redo; serialization round-trips; the reconciler leaves
  the engine graph equal to one built directly).
- UI logic is tested by driving ImGui frames without a GPU (input events
  in, commands out). Rendering tests (screenshots) run on the Mac, where a
  GPU is available; the cloud machines skip them.
- Profiling: UI frame time and allocations per frame.
