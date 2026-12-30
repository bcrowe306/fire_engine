# TODO

Work agreed on but not started. Each item needs a plan before it is built.
Pads' own list is in its repository (https://github.com/bcrowe306/pads).

- **Synth** (`fire:synth`, plan: docs/design/synth.md): the five milestones
  are done. What is left:
  - The filters, now the larger share of the 8-voice budget on ARM.
  - Profile the nine effects of `fire:fx` as a chain on ARM (6.7% of an
    M-series core with all nine on; the chorus's eight delays are the likely
    hot spot).
  - Spectral unison (each unison pair its own morphed buffer) waits on the
    voice budget: 8x the rebuilds, 128 KB an oscillator a voice.
  - Later: MPE (per-note bend, slide, lift) and microtuning (.scl/.kbm/.tun).
- **Control surfaces in the app layer** (`app/core/surfaces.odin`,
  `app/devices`):
  - USB on Android through its USB permission (none on iPad).
  - Surfaces linked into the app, not only loaded (iOS and Android).
