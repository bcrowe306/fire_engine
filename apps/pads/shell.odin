package pads

import "base:runtime"
import "base:intrinsics"
import "core:fmt"
import "core:path/filepath"
import "core:os"
import "core:math"
import "core:strconv"
import "core:strings"
import "core:time"

import app "app:core"
import "app:ui"
import "fire:harmony"
import mfake "fire:midi/fake"
import pa "api"
import pm "model"
import im "deps:imgui"
import sdl "deps:sdl3"
import fc "fire:core"
import "fire:clap"
import "fire:fx"
import "fire:synth"

setup_actions :: proc(a: ^App) {
	acts := &a.actions
	add :: proc(acts: ^ui.Actions, x: ui.Action) { ui.action_add(acts, x) }
	add(acts, {id = "undo", label = "Undo", icon = ui.ICON_UNDO_2, chord = ui.MOD_CMD | i32(im.Key.Z), user = a,
		run = proc(u: rawptr) { pa.history_undo(&(^App)(u).api) },
		enabled = proc(u: rawptr) -> bool { h, _ := pa.history_state(&(^App)(u).api); return h.undo_steps > 0 }})
	add(acts, {id = "redo", label = "Redo", icon = ui.ICON_REDO_2, chord = ui.MOD_CMD | ui.MOD_SHIFT | i32(im.Key.Z), user = a,
		run = proc(u: rawptr) { pa.history_redo(&(^App)(u).api) },
		enabled = proc(u: rawptr) -> bool { h, _ := pa.history_state(&(^App)(u).api); return h.redo_steps > 0 }})
	add(acts, {id = "new", label = "New Project", icon = ui.ICON_FILE_PLUS, chord = ui.MOD_CMD | i32(im.Key.N), user = a,
		run = proc(u: rawptr) { leave((^App)(u), .New) }})
	add(acts, {id = "projects", label = "Projects…", icon = ui.ICON_FOLDER, chord = ui.MOD_CMD | ui.MOD_SHIFT | i32(im.Key.P), user = a,
		run = proc(u: rawptr) { start_page_show((^App)(u)) }})
	add(acts, {id = "open", label = "Open Project…", icon = ui.ICON_FOLDER_OPEN, chord = ui.MOD_CMD | i32(im.Key.O), user = a,
		run = proc(u: rawptr) { project_dialog((^App)(u), .Open) }})
	add(acts, {id = "save", label = "Save", icon = ui.ICON_SAVE, chord = ui.MOD_CMD | i32(im.Key.S), user = a,
		run = proc(u: rawptr) { a := (^App)(u); if save_project(a) do ui.toast(&a.ws.toasts, .Success, "Saved") }})
	add(acts, {id = "save_as", label = "Save As…", icon = ui.ICON_SAVE, chord = ui.MOD_CMD | ui.MOD_SHIFT | i32(im.Key.S), user = a,
		run = proc(u: rawptr) { project_dialog((^App)(u), .Save_As) }})
	add(acts, {id = "rename_project", label = "Rename Project…", icon = ui.ICON_PENCIL, user = a,
		run = proc(u: rawptr) { (^App)(u).proj.rename_open = true }})
	add(acts, {id = "export", label = "Export Audio…", icon = ui.ICON_DOWNLOAD, chord = ui.MOD_CMD | i32(im.Key.E), user = a,
		run = proc(u: rawptr) { (^App)(u).proj.export_open = true }})
	add(acts, {id = "resample", label = "Resample Sequence to Pad", icon = ui.ICON_COPY_PLUS, user = a,
		run = proc(u: rawptr) { start_resample((^App)(u)) }})
	add(acts, {id = "song_mode", label = "Song Mode", icon = ui.ICON_LIST_MUSIC, user = a,
		run = proc(u: rawptr) { a := (^App)(u); pa.transport_set_song_mode(&a.api, !a.m.project.song_mode) },
		checked = proc(u: rawptr) -> bool { return (^App)(u).m.project.song_mode }})
	add(acts, {id = "import", label = "Import Sample…", icon = ui.ICON_FILE_AUDIO, chord = ui.MOD_CMD | i32(im.Key.I), user = a,
		run = proc(u: rawptr) { open_import_dialog((^App)(u)) }})
	add(acts, {id = "import_midi", label = "Import MIDI File…", icon = ui.ICON_MUSIC, user = a,
		run = proc(u: rawptr) { open_midi_dialog((^App)(u)) }})
	add(acts, {id = "export_midi", label = "Export Sequence as MIDI…", icon = ui.ICON_MUSIC, user = a,
		run = proc(u: rawptr) { a := (^App)(u); open_midi_export(a, a.m.project.slot) }})
	add(acts, {id = "export_midi_song", label = "Export Song as MIDI…", icon = ui.ICON_MUSIC, user = a,
		run = proc(u: rawptr) { open_midi_export((^App)(u), -1) },
		enabled = proc(u: rawptr) -> bool { return (^App)(u).m.project.song.count > 0 }})
	add(acts, {id = "clear_pad", label = "Clear Pad", icon = ui.ICON_ERASER, chord = i32(im.Key.Delete), user = a,
		run = proc(u: rawptr) {
			a := (^App)(u)
			switch {
			case editing_notes(a): delete_selection(a)
			case song_editing(a):  song_delete(a)
			case:                  clear_pads(a, selected_pads(a))
			}
		},
		enabled = proc(u: rawptr) -> bool { a := (^App)(u); return editing_notes(a) || song_editing(a) || pm.pad_used(&a.m.project, a.selected) }})
	add(acts, {id = "settings", label = "Settings…", icon = ui.ICON_SETTINGS, chord = ui.MOD_CMD | i32(im.Key.Comma), user = a,
		run = proc(u: rawptr) { (^App)(u).settings.open = true }})
	add(acts, {id = "palette", label = "Command Palette", icon = ui.ICON_SEARCH, chord = ui.MOD_CMD | i32(im.Key.K), user = a,
		run = proc(u: rawptr) { ui.palette_open(&(^App)(u).ws.palette) }})
	add(acts, {id = "theme", label = "Light Theme", icon = ui.ICON_SUN, user = a,
		run = proc(u: rawptr) { a := (^App)(u); pa.ui_set_dark(&a.api, !a.dark) },
		checked = proc(u: rawptr) -> bool { return !(^App)(u).dark }})
	add(acts, {id = "pad_waves", label = "Pad Waveforms", icon = ui.ICON_AUDIO_WAVEFORM, user = a,
		run = proc(u: rawptr) { a := (^App)(u); a.pad_waves = !a.pad_waves },
		checked = proc(u: rawptr) -> bool { return (^App)(u).pad_waves }})
	add(acts, {id = "library", label = "Library", icon = ui.ICON_LIBRARY, chord = ui.MOD_CMD | i32(im.Key.L), user = a,
		run = proc(u: rawptr) { a := (^App)(u); a.ws.left_shown = !a.ws.left_shown },
		checked = proc(u: rawptr) -> bool { return (^App)(u).ws.left_shown }})
	add(acts, {id = "fold_pads", label = "Fold the Pads Area", icon = ui.ICON_PANEL_BOTTOM_CLOSE, chord = ui.MOD_CMD | i32(im.Key.J), user = a,
		run = proc(u: rawptr) { a := (^App)(u); a.ws.bottom_folded = !a.ws.bottom_folded },
		checked = proc(u: rawptr) -> bool { return (^App)(u).ws.bottom_folded }})
	add(acts, {id = "push_window", label = "Push 2 on Screen", icon = ui.ICON_GRID, user = a,
		run = proc(u: rawptr) { a := (^App)(u); a.push_window.open = !a.push_window.open },
		checked = proc(u: rawptr) -> bool { return (^App)(u).push_window.open }})
	add(acts, {id = "reset_layout", label = "Reset Layout", icon = ui.ICON_LAYOUT_DASHBOARD, user = a,
		run = proc(u: rawptr) { ui.workspace_reset_layout(&(^App)(u).ws) }})
	for b in 0 ..< pm.BANKS {
		ids := [pm.BANKS]string{"bank_a", "bank_b", "bank_c", "bank_d", "bank_e", "bank_f", "bank_g", "bank_h"}
		labels := [pm.BANKS]string{"Bank A", "Bank B", "Bank C", "Bank D", "Bank E", "Bank F", "Bank G", "Bank H"}
		add(acts, {id = ids[b], label = labels[b], icon = ui.ICON_LAYOUT_GRID, chord = ui.MOD_CMD | (i32(im.Key._1) + i32(b)), user = a,
			run = bank_actions[b]})
	}
	add(acts, {id = "play", label = "Play / Stop", icon = ui.ICON_PLAY, chord = i32(im.Key.Space), user = a,
		run = proc(u: rawptr) { toggle_play((^App)(u)) }})
	add(acts, {id = "group_pads", label = "Group Selected Pads", icon = ui.ICON_GROUP, chord = ui.MOD_CMD | i32(im.Key.G), user = a,
		run = proc(u: rawptr) { a := (^App)(u); group_selected(a, a.selected) }})
	add(acts, {id = "next_marker", label = "Next Marker", icon = ui.ICON_SKIP_FORWARD, chord = ui.MOD_ALT | i32(im.Key.RightArrow), user = a,
		run = proc(u: rawptr) { marker_step((^App)(u), false) }})
	add(acts, {id = "prev_marker", label = "Previous Marker", icon = ui.ICON_SKIP_BACK, chord = ui.MOD_ALT | i32(im.Key.LeftArrow), user = a,
		run = proc(u: rawptr) { marker_step((^App)(u), true) }})
	add(acts, {id = "record", label = "Record", icon = ui.ICON_CIRCLE_DOT, chord = ui.MOD_CMD | i32(im.Key.R), user = a,
		run = proc(u: rawptr) { toggle_record((^App)(u)) },
		checked = proc(u: rawptr) -> bool { return (^App)(u).capture.armed }})
	add(acts, {id = "metronome", label = "Metronome", icon = ui.ICON_METRONOME, user = a,
		run = proc(u: rawptr) { a := (^App)(u); pa.transport_set_metronome(&a.api, !a.m.engine.metronome) },
		checked = proc(u: rawptr) -> bool { return (^App)(u).m.engine.metronome }})
	add(acts, {id = "quantize", label = "Quantize", icon = ui.ICON_MAGNET, chord = ui.MOD_CMD | i32(im.Key.U), user = a,
		run = proc(u: rawptr) { quantize_now((^App)(u)) }})
	add(acts, {id = "double", label = "Double Sequence", icon = ui.ICON_COPY_PLUS, user = a,
		run = proc(u: rawptr) { a := (^App)(u); pa.sequence_double(&a.api, i64(a.m.project.slot)) }})
	add(acts, {id = "duplicate_sequence", label = "Duplicate Sequence", icon = ui.ICON_COPY_PLUS, chord = ui.MOD_CMD | i32(im.Key.D), user = a,
		run = proc(u: rawptr) {
			a := (^App)(u)
			switch {
			case editing_notes(a): duplicate_selection(a)
			case song_editing(a):  song_duplicate(a)
			case:                  pa.sequence_duplicate(&a.api, i64(a.m.project.slot))
			}
		}})
	add(acts, {id = "rename_sequence", label = "Rename Sequence…", icon = ui.ICON_PENCIL, chord = i32(im.Key.F2), user = a,
		run = proc(u: rawptr) { a := (^App)(u); begin_rename_sequence(a, a.m.project.slot) }})
	add(acts, {id = "copy_bars", label = "Copy Bars to…", icon = ui.ICON_COPY, user = a,
		run = proc(u: rawptr) { a := (^App)(u); begin_copy_bars(a, a.m.project.slot) }})
	add(acts, {id = "copy", label = "Copy Marked Notes", icon = ui.ICON_COPY, chord = ui.MOD_CMD | i32(im.Key.C), user = a,
		run = proc(u: rawptr) { a := (^App)(u); if song_editing(a) do song_copy(a); else do copy_marked(a) },
		enabled = proc(u: rawptr) -> bool { a := (^App)(u); return len(a.seq.sel) > 0 || song_editing(a) }})
	add(acts, {id = "paste", label = "Paste Notes", icon = ui.ICON_CLIPBOARD_PASTE, chord = ui.MOD_CMD | i32(im.Key.V), user = a,
		run = proc(u: rawptr) { a := (^App)(u); if a.song_ui.focused do song_paste(a); else do paste_marked(a) },
		enabled = proc(u: rawptr) -> bool { a := (^App)(u); return a.song_ui.copied_n > 0 if a.song_ui.focused else a.seq_ops.has_part }})
	add(acts, {id = "clear_sequence", label = "Clear Sequence", icon = ui.ICON_TRASH_2, user = a,
		run = proc(u: rawptr) { a := (^App)(u); pa.sequence_clear(&a.api, i64(a.m.project.slot)) }})
	add(acts, {id = "quit", label = "Quit", icon = ui.ICON_LOG_OUT, chord = ui.MOD_CMD | i32(im.Key.Q), user = a,
		run = proc(u: rawptr) { leave((^App)(u), .Quit) }})
	register_commands(a)
	register_selection_actions(a, acts)
}

bank_actions := [pm.BANKS]proc(u: rawptr) {
	proc(u: rawptr) { (^App)(u).bank = 0 },
	proc(u: rawptr) { (^App)(u).bank = 1 },
	proc(u: rawptr) { (^App)(u).bank = 2 },
	proc(u: rawptr) { (^App)(u).bank = 3 },
	proc(u: rawptr) { (^App)(u).bank = 4 },
	proc(u: rawptr) { (^App)(u).bank = 5 },
	proc(u: rawptr) { (^App)(u).bank = 6 },
	proc(u: rawptr) { (^App)(u).bank = 7 },
}

// Edit > History: every step that can be undone (the newest first) and
// redone; choose one to go back (or forward) to just after it.
draw_history_menu :: proc(a: ^App) {
	h, _ := pa.history_state(&a.api)
	if !im.BeginMenu("History", h.undo_steps > 0 || h.redo_steps > 0) do return
	defer im.EndMenu()
	// Redoable, the furthest first (dimmed: undone).
	for k := h.redo_steps - 1; k >= 0; k -= 1 {
		name, _ := pa.history_step_name(&a.api, h.undo_steps + k)
		im.PushStyleColorVec4(.Text, transmute(im.Vec4)ui.theme().text_dim)
		clicked := im.MenuItem(fmt.ctprintf("%s###redo%d", name, h.redo_steps - 1 - k))
		ui.name(fmt.tprintf("history redo %d", k + 1))
		im.PopStyleColor()
		if clicked do pa.history_go_to(&a.api, h.undo_steps + k + 1)
	}
	if h.redo_steps > 0 do im.Separator()
	for k := h.undo_steps - 1; k >= 0; k -= 1 {
		name, _ := pa.history_step_name(&a.api, k)
		back := h.undo_steps - 1 - k // undos to be just after it
		label := fmt.ctprintf("%s%s###undo%d", name, "  (now)" if back == 0 else "", k)
		clicked := im.MenuItem(label, nil, back == 0)
		ui.name(fmt.tprintf("history %d", k + 1))
		if clicked do pa.history_go_to(&a.api, k + 1)
	}
	im.Separator()
	im.TextDisabled("%s", fmt.ctprintf("%d step%s; Cmd+Z undoes one", h.undo_steps, "" if h.undo_steps == 1 else "s"))
}

// Shows view, panel or device page `name` (the API's ui_show).
show_named :: proc(a: ^App, name: string) -> bool {
	switch name {
	case "sample":            show_detail(a, .Sample)
	case "pad", "inspector", "global": show_detail(a, .Global)
	case "env":               show_detail(a, .Env)
	case "filter":            show_detail(a, .Filter)
	case "pitch":             show_detail(a, .Pitch)
	case "lfo":               show_detail(a, .Lfo)
	case "effect", "effects": show_device(a, a.fx)
	case "eq":                show_eq(a)
	case "midi":              show_midi(a)
	case "device": // (the selected pad's chain; a bus's while one is shown: Mix's Buses chose it)
		if a.detail.track.kind != .Bus do show_pad_chain(a, a.selected)
		a.ws.bottom_folded = false
	case "pads":              a.ws.bottom_folded = false
	case "sequence length":    a.controls.length_open = true // (a controller's Fixed Length)
	case "settings": // Settings (a controller's Setup: its own view of them too)
		a.settings.open = true
		a.ctl.settings.refreshed = false
	case "sequence settings":  a.controls.sequence_open = true // the current sequence's (a controller's Fixed Length held)
	case "recording":          a.controls.recording_open = true // recording into a pad (a controller's Record held)
	case "transport":          a.controls.transport_open = true // loop, count-in, the click (a controller's Metronome held)
	case "note repeat":        a.controls.repeat_open = true // the toolbar's note repeat (a controller's Repeat held)
	case "push window":        a.push_window.open = true // Push 2 on the screen (View > Push 2 on Screen)
	case "scale", "key":       a.controls.key_open = true // the project key (a controller's Scale)
	case "progressions":       a.controls.progression_open = true // Progressions mode's progression: the bank, the editor
	case "convert":            a.controls.convert_open = true // the selected pad converted or resampled (a controller's Convert)
	case "copy bars":          begin_copy_bars(a, a.m.project.slot) // (a controller's Clip: Copy Bars)
	case "quantize":           a.controls.quantize_open = true // Quantize's settings (a controller's Quantize held)
	case "automation": // the sequencer's Automation tab (a controller's Automate held)
		a.seq.mode = .Automation
		ui.panel_focus(&a.ws, "sequence")
	case "browser", "library": library_show(a, 0)
	case "devices":            library_show(a, 1)
	case "browse device":      lib_browse_for_device(a)
	case:
		// "lane N": launcher lane N's dialog (1-based; a controller's Select + its upper button).
		if strings.has_prefix(name, "lane ") {
			n, ok := strconv.parse_int(name[5:])
			if !ok || n < 1 || n > pm.MAX_LANES do return false
			a.controls.lane, a.controls.lane_open = n - 1, true
			return true
		}
		// "library NAME": the Library's category NAME ("This Project", "Effects"...).
		if strings.has_prefix(name, "library ") {
			for c, k in lib_categories(a) do if c.name == name[8:] {
				lib_show(a, k)
				a.ws.left_shown = true
				return true
			}
			return false
		}
		// "fx N": performance effect N (1..16) in the device panel.
		if strings.has_prefix(name, "fx ") {
			n, ok := strconv.parse_int(name[3:])
			if !ok || n < 1 || n > pm.PERF_FX do return false
			show_device(a, {.Perf, n - 1, 0})
			return true
		}
		return ui.panel_focus(&a.ws, strings.clone_to_cstring(name, context.temp_allocator))
	}
	return true
}

set_dark :: proc(a: ^App, dark: bool) {
	a.settings.theme = ui.theme_dark() if dark else ui.theme_light()
	appearance_apply(a)
	settings_save(a)
}

draw_menu :: proc(user: rawptr) {
	a := (^App)(user)
	if im.BeginMenu("File") {
		ui.menu_action(&a.actions, "new")
		ui.menu_action(&a.actions, "projects")
		ps, _ := pa.project_state(&a.api)
		if im.BeginMenu("New from Template", ps.templates > 0) {
			for k in 0 ..< ps.templates {
				n, _ := pa.project_template_name(&a.api, k)
				if im.MenuItem(fmt.ctprintf("%s", n)) do leave(a, .New_From, n)
			}
			im.EndMenu()
		}
		ui.menu_action(&a.actions, "open")
		if im.BeginMenu("Open Recent", ps.recent > 0) {
			for k in 0 ..< ps.recent {
				r, _ := pa.project_recent(&a.api, k)
				if im.MenuItem(fmt.ctprintf("%s###recent%d", filepath.base(r), k)) do leave(a, .Open, r)
			}
			im.EndMenu()
		}
		ui.menu_action(&a.actions, "save")
		ui.menu_action(&a.actions, "save_as")
		if im.MenuItem("Save as Template…") {
			a.template = {open = true}
			copy(a.template.name[:63], project_name(a))
		}
		ui.menu_action(&a.actions, "rename_project")
		if im.MenuItem("Clean Up Project…") do cleanup_open(a)
		im.Separator()
		ui.menu_action(&a.actions, "import")
		ui.menu_action(&a.actions, "import_midi")
		ui.menu_action(&a.actions, "export")
		ui.menu_action(&a.actions, "export_midi")
		ui.menu_action(&a.actions, "export_midi_song")
		ui.menu_action(&a.actions, "resample")
		im.Separator()
		ui.menu_action(&a.actions, "settings")
		ui.menu_action(&a.actions, "quit")
		im.EndMenu()
	}
	if im.BeginMenu("Edit") {
		ui.menu_action(&a.actions, "undo")
		ui.menu_action(&a.actions, "redo")
		draw_history_menu(a)
		im.Separator()
		ui.menu_action(&a.actions, "clear_pad")
		im.Separator()
		ui.menu_action(&a.actions, "palette")
		im.EndMenu()
	}
	if im.BeginMenu("Sequence") {
		ui.menu_action(&a.actions, "play")
		ui.menu_action(&a.actions, "record")
		ui.menu_action(&a.actions, "metronome")
		ui.menu_action(&a.actions, "song_mode")
		im.Separator()
		ui.menu_action(&a.actions, "quantize")
		ui.menu_action(&a.actions, "double")
		ui.menu_action(&a.actions, "clear_sequence")
		im.EndMenu()
	}
	if im.BeginMenu("View") {
		if im.BeginMenu("Bank") {
			for id in ([]string{"bank_a", "bank_b", "bank_c", "bank_d", "bank_e", "bank_f", "bank_g", "bank_h"}) do ui.menu_action(&a.actions, id)
			im.EndMenu()
		}
		im.Separator()
		ui.menu_action(&a.actions, "theme")
		ui.menu_action(&a.actions, "pad_waves")
		ui.menu_action(&a.actions, "library")
		ui.menu_action(&a.actions, "fold_pads")
		ui.menu_action(&a.actions, "push_window")
		ui.menu_action(&a.actions, "reset_layout")
		im.EndMenu()
	}
	if im.BeginMenu("Help") {
		if im.MenuItem("About Pads") do a.about.open = true
		ui.name("menu about")
		im.EndMenu()
	}
}

setup_workspace :: proc(a: ^App) {
	w := &a.ws
	ui.workspace_init(w)
	w.toolbar, w.toolbar_user, w.toolbar_h = draw_toolbar, a, TOOLBAR_H
	w.statusbar, w.statusbar_h = draw_statusbar, STATUS_H
	w.left, w.left_user, w.left_title, w.left_shown = draw_browser, a, "Library###browser", true
	ui.panel_add(w, {id = "sequence", title = "Sequence", icon = ui.ICON_LIST_MUSIC, open = true, draw = draw_sequence, user = a}, .Center)
	ui.panel_add(w, {id = "song", title = "Song", icon = ui.ICON_LIST_ORDERED, open = true, draw = draw_song, user = a}, .Center)
	ui.panel_add(w, {id = "mixer", title = "Mixer", icon = ui.ICON_SLIDERS_VERTICAL, open = true, draw = draw_mixer, user = a}, .Center)
	ui.panel_add(w, {id = "perform", title = "Perform", icon = ui.ICON_KEYBOARD_MUSIC, open = true, draw = draw_perform, user = a}, .Center)
	w.bottom, w.bottom_user, w.bottom_title = draw_bottom, a, "Devices###detail"
	ui.panel_focus(w, "sequence")
}

// An "Import Sample" dialog (the system's), onto the selected pad. The
// dialog may answer on another thread: the choice comes back on the bus.
open_import_dialog :: proc(a: ^App) {
	filters := [1]sdl.DialogFileFilter{{name = "Audio", pattern = "wav;aif;aiff;flac;mp3;ogg"}}
	sdl.ShowOpenFileDialog(proc "c" (user: rawptr, files: [^]cstring, filter: i32) {
		if files == nil || files[0] == nil do return
		a := (^App)(user)
		context = runtime.default_context()
		app.post_any_thread(&a.bus, Import_Chosen{strings.clone(string(files[0]))})
	}, a, a.platform.window, &filters[0], 1, nil, false)
}

// A MIDI file dialog: the file goes into the current sequence (drums by
// the MIDI map).
open_midi_dialog :: proc(a: ^App) {
	filters := [1]sdl.DialogFileFilter{{name = "MIDI", pattern = "mid;midi"}}
	sdl.ShowOpenFileDialog(proc "c" (user: rawptr, files: [^]cstring, filter: i32) {
		if files == nil || files[0] == nil do return
		a := (^App)(user)
		context = runtime.default_context()
		app.post_any_thread(&a.bus, Midi_Chosen{strings.clone(string(files[0]))})
	}, a, a.platform.window, &filters[0], 1, nil, false)
}

// A MIDI file chosen in its dialog.
Midi_Chosen :: struct {
	path: string,
}

// Where a MIDI export goes (and what: a sequence, or -1 the song).
Midi_Export_Chosen :: struct {
	path: string,
	slot: int,
}

// The save dialog for a MIDI export of sequence `slot` (-1: the song).
open_midi_export :: proc(a: ^App, slot: int) {
	@(static) pending: int
	pending = slot
	filters := [1]sdl.DialogFileFilter{{name = "MIDI", pattern = "mid"}}
	name := fmt.ctprintf("%s.mid", project_name(a) if slot < 0 else pm.sequence_name(&a.m.project, slot))
	sdl.ShowSaveFileDialog(proc "c" (user: rawptr, files: [^]cstring, filter: i32) {
		if files == nil || files[0] == nil do return
		a := (^App)(user)
		context = runtime.default_context()
		app.post_any_thread(&a.bus, Midi_Export_Chosen{strings.clone(string(files[0])), pending})
	}, a, a.platform.window, &filters[0], 1, name)
}

// A .mid file dropped (on pad `pad`, or -1 the window): on a pad, its notes
// all on that pad, pitched; else as drums by the MIDI map, into the
// current sequence. True if it was one.
drop_midi :: proc(a: ^App, path: string, pad: int) -> bool {
	lower := strings.to_lower(path, context.temp_allocator)
	if !strings.has_suffix(lower, ".mid") && !strings.has_suffix(lower, ".midi") do return false
	slot := a.m.project.slot
	n, r := pa.export_import_midi(&a.api, path, i64(slot), .On_Pad if pad >= 0 else .By_Map, i64(max(pad, 0)))
	if r != .Ok do ui.toast(&a.ws.toasts, .Error, "Could not read that MIDI file")
	else do ui.toast(&a.ws.toasts, .Success, fmt.tprintf("%d notes into %s%s", n, pm.sequence_name(&a.m.project, slot), fmt.tprintf(", on %s", pm.pad_label(pad)) if pad >= 0 else ""))
	return true
}

// A file chosen in the import dialog.
Import_Chosen :: struct {
	path: string,
}

// Loads files chosen in the import dialog onto the selected pad.
subscribe_imports :: proc(a: ^App) {
	app.subscribe(&a.bus, Import_Chosen, proc(user: rawptr, e: ^Import_Chosen) {
		a := (^App)(user)
		defer delete(e.path)
		if pa.pad_load_sample(&a.api, i64(a.selected), e.path) != .Ok do ui.toast(&a.ws.toasts, .Error, "Could not load that file")
	}, a)
	app.subscribe(&a.bus, Plugin_Chosen, proc(user: rawptr, e: ^Plugin_Chosen) {
		a := (^App)(user)
		defer delete(e.path)
		choose_plugin(a, e.path, a.plugin_choice.target)
	}, a)
	app.subscribe(&a.bus, Midi_Export_Chosen, proc(user: rawptr, e: ^Midi_Export_Chosen) {
		a := (^App)(user)
		defer delete(e.path)
		path := e.path if strings.has_suffix(strings.to_lower(e.path, context.temp_allocator), ".mid") else strings.concatenate({e.path, ".mid"}, context.temp_allocator)
		n, r := pa.export_midi(&a.api, path, i64(e.slot))
		if r != .Ok do ui.toast(&a.ws.toasts, .Error, "Could not write that MIDI file")
		else do ui.toast(&a.ws.toasts, .Success, fmt.tprintf("Exported %d notes to %s", n, filepath.base(path)))
	}, a)
	app.subscribe(&a.bus, Midi_Chosen, proc(user: rawptr, e: ^Midi_Chosen) {
		a := (^App)(user)
		defer delete(e.path)
		n, r := pa.export_import_midi(&a.api, e.path, i64(a.m.project.slot))
		if r != .Ok do ui.toast(&a.ws.toasts, .Error, "Could not read that MIDI file")
		else do ui.toast(&a.ws.toasts, .Success, fmt.tprintf("%d notes into sequence %d", n, a.m.project.slot + 1))
	}, a)
}

// --- drive scripts ---------------------------------------------------------------------------

// Pads' own drive-script commands:
//
//	select N              select pad N (0..63)
//	hit N / release N     play pad N, release it
//	load N PATH           load a file onto pad N
//	bank N                show bank N (0..3)
//	browse DIR            show folder DIR in the browser (it goes on the back list)
//	browser up|back|forward|refresh|fav | open|toggle|select REL (under the folder shown) | tab N
//	state                 the app's state as one line of JSON (pads, sequencer, mixer, browser...)
//	crash segv|assert|bounds   crash on purpose (the crash reporter's test)
//	search QUERY (\"\" stops) / preview play|stop|auto on|off|sync on|off|volume DB
//	expect root NAME / expect rows K / expect results K (waits for the search) / expect previewing 0|1 / expect favorites K / expect selected_file NAME
//	set N FIELD VALUE     set a pad field: volume, pan, pitch, mode (0..3), choke, reverse (0/1)
//	chop N equal K        chop pad N into K parts (or: chop N transients SENSITIVITY)
//	expect pad N FIELD VALUE   fail unless pad N's FIELD (sample, name, volume, pan, pitch, mode, start, end, choke) is VALUE
//	expect samples K      fail unless the project holds K samples
//	expect selected N / expect bank N / expect dark 0|1
//	expect undo NAME      fail unless the next undo step is NAME
//	command ID KIND [I [S]] run a command on a target: pad I, note I of sequence S, sequence I, song_clip I, bus I, file PATH, take I
//	panel ID              bring a panel (browser, sequence, song, mixer, perform, pads) or a pad tab (sample, env, filter, pitch, lfo, effects, global) to the front
//	play / stop / rec on|off / metronome on|off   the sequencer
//	slot N (1..32) / bars N / tempo BPM / swing AMOUNT (0..1, on 1/16)
//	note PAD BEAT LENGTH [VELOCITY]   add a note to the current sequence
//	expect notes K / expect playing 0|1 / expect slot N / expect points K
//	expect midi_key PAD KEY / expect struck PAD MIN (it has sounded MIN+ times)
//	mode pads|keys|velocity / scale NAME / chord off|triad|seventh|power
//	arp on|off / repeat on|off / midi KEY VELOCITY (0: off) / learn PAD KEY
//	point PAD volume|pitch|low|mid|high BEAT VALUE / import_midi PATH
//	lane velocity|chance|automation [PARAM]   what the sequence editor's lane shows
//	insert PAD SLOT KIND / busfx BUS SLOT KIND / perf_fx N KIND   (BUS 4 = main; KIND: lowpass, reverb, ring...)
//	plugin BUS SLOT ID PATH / edit_fx pad P S|bus B S|perf N / fx_param ID VALUE (the edited slot)
//	send PAD BUS DB [pre|post]   a pad's send to bus BUS (1..the buses in use; DB -60 = off)
//	addbus / delbus B / busdest B D (0 = main) / busname B NAME   buses: add, delete, route, rename
//	warp PAD on|off [beats|tones|complex|repitch] [BPM]   a pad's warp (its sample's tempo: guessed if not given)
//	plugin_folder PATH / scan_plugins   a folder for plug-ins, and a scan of every folder
//	slicer PAD [FILE] / empty_slicer PAD / slice PAD transients|beats|equal / sampler PAD   slicers
//	midi KEY VEL [PORT] / midi_in PAD all|none|PORT [CH] / arm PAD on|off   MIDI in (by port index), a track's MIDI input, arming
//	route PAD BUS (0 = main) / busvol BUS DB / mute|solo pad N|bus B (toggles) / perf N on|off
//	expect level main|bus B|pad N above|below DB / expect fx KIND
//	save / save_as DIR / rename_project NAME / open DIR / new / export PATH [song] [stems pads|buses] [rate HZ] [bits 16|24|32] [tail S]
//	setting NAME VALUE   a setting, by its settings.ini name ("project.tempo 100", "midi.sync Midi_Clock")
//	param pad|bus|main INDEX sound|insert|volume|pan|send|eq SLOT ID VALUE   any parameter, by reference (its plain units)
//	resample / song add SLOT [REPEATS] | mode on|off | loop on|off | clear / switch end|bar|beat|now / export_dialog [off]
//	expect file PATH / expect song K / expect dirty 0|1 / expect pads_loaded K
//	theme light|dark, action ID
drive_command :: proc(user: rawptr, w: []string) -> bool {
	a := (^App)(user)
	num :: proc(w: []string, i: int) -> int {
		if i >= len(w) do return -1
		v, _ := strconv.parse_int(w[i])
		return v
	}
	numf :: proc(w: []string, i: int) -> f32 {
		if i >= len(w) do return 0
		v, _ := strconv.parse_f32(w[i])
		return v
	}
	pad_ok :: proc(i: int) -> bool { return i >= 0 && i < pm.PADS }
	switch w[0] {
	case "select":
		if i := num(w, 1); pad_ok(i) {
			a.selected = i
			return true
		}
	case "hit":
		if i := num(w, 1); pad_ok(i) {
			press(a, i)
			return true
		}
	case "release":
		if i := num(w, 1); pad_ok(i) {
			release(a, i)
			return true
		}
	case "load":
		if i := num(w, 1); pad_ok(i) && len(w) > 2 {
			if pa.pad_load_sample(&a.api, i64(i), strings.join(w[2:], " ", context.temp_allocator)) != .Ok do return drive_fail(a, "could not load")
			a.selected = i
			return true
		}
	case "take": // take PAD FILE: FILE a take of audio track PAD in the current sequence (at its top)
		if i := num(w, 1); pad_ok(i) && len(w) > 2 {
			if a.m.project.pads[i].kind != .Audio do pa.pad_set_kind(&a.api, i64(i), .Audio)
			if pa.audio_add_take(&a.api, i64(a.m.project.slot), i64(i), strings.join(w[2:], " ", context.temp_allocator)) != .Ok do return drive_fail(a, "could not add the take")
			a.selected = i
			return true
		}
	case "browse":
		if len(w) > 1 {
			return pa.browser_go(&a.api, absolute(strings.join(w[1:], " ", context.temp_allocator))) == .Ok
		}
	case "browser":
		// browser up|back|forward|open REL|toggle REL|select REL|down|tab N|refresh
		b := &a.browser
		if len(w) < 2 do return false
		rel := strings.join(w[2:], " ", context.temp_allocator) if len(w) > 2 else ""
		under, _ := filepath.join({b.root, rel}, context.temp_allocator)
		switch w[1] {
		case "up":      return pa.browser_up(&a.api) == .Ok
		case "back":    return pa.browser_back(&a.api) == .Ok
		case "forward": return pa.browser_forward(&a.api) == .Ok
		case "open":    pa.browser_go(&a.api, under)
		case "toggle":  pa.browser_toggle(&a.api, under)
		case "select":
			pa.browser_select(&a.api, under)
			if pm.is_audio(under) do preview_selected(a, {path = under}, true)
		case "tab":     pa.browser_set_tab(&a.api, i64(num(w, 2)))
		case "refresh": pa.browser_refresh(&a.api)
		case "fav":     pa.browser_add_favorite(&a.api, b.root, "")
		case: return false
		}
		return true
	case "state":
		ui.driver_say(&a.driver, state_json(a))
		return true
	case "crash":
		// crash segv|assert|bounds: the crash reporter's own test (scripts and harnesses only)
		if len(w) < 2 do return false
		switch w[1] {
		case "segv": // (a volatile store: the optimizer may not drop a write through nil)
			intrinsics.volatile_store((^int)(nil), 1)
		case "assert": assert(false, "crash assert")
		case "bounds":
			xs := []int{1, 2}
			i := len(w) // 2: one past the end
			_ = xs[i]
		}
		return true
	case "search":
		q := strings.join(w[1:], " ", context.temp_allocator) if len(w) > 1 else ""
		a.bview.query = {}
		copy(a.bview.query[:len(a.bview.query) - 1], q)
		pa.browser_search(&a.api, q)
		return true
	case "preview":
		// preview stop|play|auto on|off|sync on|off|volume DB
		if len(w) < 2 do return false
		switch w[1] {
		case "stop":   pa.browser_preview_stop(&a.api)
		case "play":   pa.browser_preview(&a.api, a.browser.selected)
		case "auto", "sync", "volume":
			ps, _ := pa.browser_preview_settings(&a.api)
			switch w[1] {
			case "auto":   ps.auto_play = len(w) > 2 && w[2] == "on"
			case "sync":   ps.sync = len(w) > 2 && w[2] == "on"
			case "volume": ps.volume_db = clamp(numf(w, 2), -60, 6)
			}
			pa.browser_set_preview_settings(&a.api, ps)
		case: return false
		}
		return true
	case "bank":
		if b := num(w, 1); b >= 0 && b < pm.BANKS do return pa.perform_set_bank(&a.api, i64(b)) == .Ok
	case "set":
		i := num(w, 1)
		if !pad_ok(i) || len(w) < 4 do return false
		pad := a.m.project.pads[i]
		field: pm.Pad_Field
		switch w[2] {
		case "volume":  pad.volume, field = numf(w, 3), .Volume
		case "pan":     pad.pan, field = numf(w, 3), .Pan
		case "pitch":   pad.pitch, field = numf(w, 3), .Pitch
		case "mode":    pad.mode, field = pm.Pad_Mode(num(w, 3)), .Mode
		case "choke":   pad.choke, field = u8(num(w, 3)), .Choke
		case "reverse": pad.reverse, field = num(w, 3) != 0, .Reverse
		case: return false
		}
		pm.set_pad(&a.m, i, field, "Set", pad)
		return true
	case "chop":
		i := num(w, 1)
		if !pad_ok(i) || len(w) < 4 do return false
		if w[2] == "equal" do pm.chop_to_pads(&a.m, i, pm.Chop_Equal{num(w, 3)})
		else do pm.chop_to_pads(&a.m, i, pm.Chop_Transients{f64(numf(w, 3))})
		return true
	case "theme":
		return pa.ui_set_dark(&a.api, len(w) < 2 || w[1] != "light") == .Ok
	case "mode":
		if len(w) < 2 do return false
		switch w[1] {
		case "pads":         set_play_mode(a, .Pads)
		case "keys", "scale": set_play_mode(a, .Scale)
		case "chords":       set_play_mode(a, .Chords)
		case "progressions": set_play_mode(a, .Progressions)
		case "velocity":     set_play_mode(a, .Velocity)
		case: return false
		}
		return true
	case "scale": // scale NAME: the project key's scale ("harmonic minor")
		if len(w) < 2 do return false
		for sc in harmony.Scale do if strings.equal_fold(string(harmony.SCALE_NAMES[sc]), strings.join(w[1:], " ", context.temp_allocator)) {
			return pa.key_set(&a.api, i64(a.keys.root), pa.Scale(sc)) == .Ok
		}
		return false
	case "root": // root NAME: the project key's root ("F#", "Bb")
		if len(w) < 2 do return false
		for k in 0 ..< 12 do if strings.equal_fold(harmony.NOTE_SHARPS[k], w[1]) || strings.equal_fold(harmony.NOTE_FLATS[k], w[1]) {
			return pa.key_set(&a.api, i64(k), pa.Scale(a.keys.scale)) == .Ok
		}
		return false
	case "chord": // chord off|triad|seventh|power: Scale mode (off) or Chords mode, as Keyboard's chords were
		if len(w) < 2 do return false
		ch: pa.Chord
		switch w[1] {
		case "off":     ch = .Off
		case "triad":   ch = .Triad
		case "seventh": ch = .Seventh
		case "power":   ch = .Power
		case: return false
		}
		k := a.keys
		return pa.perform_set_keys(&a.api, pa.Scale(k.scale), i64(k.root), i64(k.octave), ch) == .Ok
	case "chord_page": // chord_page 0|1: Chords mode's rows
		return pa.perform_set_chord_page(&a.api, i64(num(w, 1))) == .Ok
	case "voicing": // voicing lead|fixed close|open|wide STRUM_MS
		if len(w) < 4 do return false
		sp: pa.Spread
		switch w[2] {
		case "close": sp = .Close
		case "open":  sp = .Open
		case "wide":  sp = .Drop_2
		case: return false
		}
		return pa.key_set_voicing(&a.api, w[1] == "lead", sp, f64(numf(w, 3))) == .Ok
	case "progression": // progression N: the bank's progression N (0-based)
		return pa.progression_use_bank(&a.api, i64(num(w, 1))) == .Ok
	case "arp", "repeat": // arp|repeat [off]: the selected pad's
		fx, _ := pa.sequence_midi_fx(&a.api, i64(a.selected))
		on := len(w) < 2 || w[1] != "off"
		if w[0] == "arp" do fx.arp, fx.repeat = on, fx.repeat && !on
		else do fx.repeat, fx.arp = on, fx.arp && !on
		return pa.sequence_set_midi_fx(&a.api, i64(a.selected), fx) == .Ok
	case "midi":
		// midi KEY VELOCITY [PORT] (0 = note-off; the port's index, 0 by default)
		if len(w) < 3 do return false
		key, vel := num(w, 1), num(w, 2)
		if key < 0 || key > 127 do return false
		port := i64(num(w, 3)) if len(w) > 3 else 0
		return pa.midi_send(&a.api, 0x90 if vel > 0 else 0x80, i64(key), i64(clamp(vel, 0, 127)), port) == .Ok
	case "midi_in":
		// midi_in PAD all|none|INDEX [CHANNEL]: what MIDI plays it (INDEX: an
		// input port's index, as `midi` sends; for scripts without ports)
		i := num(w, 1)
		if !pad_ok(i) || len(w) < 3 do return false
		r: pa.Result
		switch w[2] {
		case "all":  r = pa.midi_set_pad_input(&a.api, i64(i), .All, "", 0)
		case "none": r = pa.midi_set_pad_input(&a.api, i64(i), .None, "", 0)
		case:        r = pa.midi_set_pad_input(&a.api, i64(i), .Port, w[2], i64(clamp(num(w, 3), 0, 16)) if len(w) > 3 else 0)
		}
		if r != .Ok do return false
		pm.sync(&a.m.engine)
		if a.m.project.pads[i].midi_in.mode == .Port do a.m.engine.router.in_port[i] = i16(num(w, 2)) // (no ports here: the index as given)
		return true
	case "input":
		// input PAD main | pad K | bus B (1..) | in CH [stereo] (1..) | none: a pad's input
		i := num(w, 1)
		if !pad_ok(i) || len(w) < 3 do return false
		x: pa.Pad_Input
		switch w[2] {
		case "main": x = {from = .Main}
		case "none": x = {from = .None}
		case "pad":  x = {from = .Pad, source = i64(num(w, 3))}
		case "bus":  x = {from = .Bus, source = i64(max(num(w, 3) - 1, 0))}
		case "in":   x = {channel = i64(max(num(w, 3) - 1, 0)), stereo = len(w) > 4 && w[4] == "stereo"}
		case:        return drive_fail(a, "input PAD main|pad K|bus B|in CH [stereo]")
		}
		return pa.pad_set_input(&a.api, i64(i), x) == .Ok
	case "count_in": // count_in BARS (0..2): bars of click before recording (a new project's: 1)
		if len(w) < 2 do return false
		return pa.transport_set_count_in(&a.api, i64(clamp(num(w, 1), 0, 2))) == .Ok
	case "track_loop": // track_loop PAD BEATS: the pad's own loop in the current sequence (0: none)
		if i := num(w, 1); pad_ok(i) && len(w) > 2 {
			pa.sequence_set_track_loop(&a.api, i64(a.m.project.slot), i64(i), max(f64(numf(w, 2)), 0))
			return true
		}
	case "window": // window LANE ROW (1-based): the launcher's window there
		if len(w) < 3 do return false
		pa.launcher_set_view(&a.api, i64(num(w, 1) - 1), i64(num(w, 2) - 1))
		return true
	case "lanes":
		// lanes add / delete N / name N NAME / move SLOT LANE ROW (all 1-based)
		if len(w) < 2 do return false
		switch w[1] {
		case "add":    pa.launcher_add_lane(&a.api)
		case "delete": pa.launcher_delete_lane(&a.api, i64(num(w, 2) - 1))
		case "name":   if len(w) > 3 do pa.launcher_rename_lane(&a.api, i64(num(w, 2) - 1), strings.join(w[3:], " ", context.temp_allocator))
		case "move":   if len(w) > 4 do pa.launcher_move_sequence(&a.api, i64(num(w, 2) - 1), i64(num(w, 3) - 1), i64(num(w, 4) - 1))
		case: return false
		}
		return true
	case "repeat_all":
		// repeat_all on|off [RATE]: the toolbar's note repeat (RATE: 1/4 1/8 1/8T 1/16 1/16T 1/32 1/32T)
		if len(w) < 2 do return false
		a.m.engine.repeat_all = w[1] == "on"
		if len(w) > 2 do for r, k in RATE_NAMES do if string(r) == w[2] do pa.settings_set_number(&a.api, "note_repeat.rate", f64(k))
		a.m.engine.repeat_all_settings = {rate = a.settings.repeat_rate, gate = a.settings.repeat_gate}
		return true
	case "arm":
		// arm PAD on|off
		i := num(w, 1)
		if !pad_ok(i) do return false
		on := len(w) < 3 || w[2] != "off"
		pa.pad_set_armed(&a.api, i64(i), on)
		if on do a.io.manual += {i}
		else do a.io.manual -= {i}
		return true
	case "learn":
		if i := num(w, 1); pad_ok(i) && len(w) > 2 {
			return pa.midi_learn(&a.api, i64(num(w, 2)), i64(i)) == .Ok
		}
	case "point":
		// point PAD PARAM BEAT VALUE (PARAM: volume, pitch, low, mid, high, cutoff, resonance)
		if len(w) < 5 do return false
		i := num(w, 1)
		if !pad_ok(i) do return false
		param: pm.Lane_Param
		switch w[2] {
		case "volume": param = .Volume
		case "pitch":  param = .Pitch
		case "low":    param = .Eq_Low
		case "mid":    param = .Eq_Mid
		case "high":   param = .Eq_High
		case "cutoff": param = .Cutoff
		case "resonance": param = .Resonance
		case: return false
		}
		lo, hi := pm.lane_range(param)
		return pa.sequence_add_pad_point(&a.api, i64(a.m.project.slot), i64(i), pa.Pad_Lane(param), max(f64(numf(w, 3)), 0), clamp(numf(w, 4), lo, hi)) == .Ok
	case "lane":
		// lane velocity|chance|automation [volume|pitch|low|mid|high]
		if len(w) < 2 do return false
		switch w[1] {
		case "velocity":   a.seq.lane, a.seq.mode = 0, .Notes
		case "chance":     a.seq.lane, a.seq.mode = 1, .Notes
		case "automation": a.seq.mode = .Automation // (the Automation tab)
		case "audio":      a.seq.mode = .Audio // (the Audio tab)
		case: return false
		}
		if len(w) > 2 do for lp in pm.Lane_Param do if strings.has_prefix(strings.to_lower(string(pm.LANE_NAMES[lp]), context.temp_allocator), w[2]) || (w[2] == "low" && lp == .Eq_Low) || (w[2] == "mid" && lp == .Eq_Mid) || (w[2] == "high" && lp == .Eq_High) {
			a.seq.param, a.seq.auto_pad, a.seq.target = lp, -1, {}
			break
		}
		return true
	case "template": // template save NAME | template new NAME: save the project as a template, or a new project from one
		if len(w) < 3 do return false
		name := strings.join(w[2:], " ", context.temp_allocator)
		if w[1] == "save" do return pa.project_save_template(&a.api, name) == .Ok
		return pa.project_new_from_template(&a.api, name, discard_changes = true) == .Ok
	case "export_midi": // export_midi SLOT|song PATH: a sequence (1..) or the song as a MIDI file
		if len(w) < 3 do return false
		slot := -1 if w[1] == "song" else num(w, 1) - 1
		_, r := pa.export_midi(&a.api, strings.join(w[2:], " ", context.temp_allocator), i64(slot))
		return r == .Ok
	case "import_midi":
		if len(w) < 2 do return false
		if _, r := pa.export_import_midi(&a.api, strings.join(w[1:], " ", context.temp_allocator), i64(a.m.project.slot)); r != .Ok do return drive_fail(a, "could not read the MIDI file")
		return true
	case "insert", "busfx", "perf_fx":
		// insert PAD SLOT KIND / busfx BUS SLOT KIND (BUS 0..3, 4 = main) / perf_fx N KIND
		target := pm.Fx_Target{}
		k := 3
		switch w[0] {
		case "insert":  target = {.Pad, num(w, 1), num(w, 2)}
		case "busfx":   target = {.Bus, num(w, 1), num(w, 2)}
		case "perf_fx": target, k = {.Perf, num(w, 1), 0}, 2
		}
		if len(w) <= k do return false
		kind, ok := effect_kind(w[k])
		if !ok do return false
		if pa.effect_set(&a.api, slot_ref(target), i64(kind)) != .Ok do return false
		a.fx = target
		return true
	case "plugin":
		// plugin BUS SLOT ID PATH
		if len(w) < 5 do return false
		t := pm.Fx_Target{.Bus, num(w, 1), num(w, 2)}
		if pa.effect_set_plugin(&a.api, slot_ref(t), strings.join(w[4:], " ", context.temp_allocator), w[3], w[3]) != .Ok do return false
		a.fx = t
		return true
	case "fx_param":
		// fx_param ID VALUE: a setting of the slot being edited
		if len(w) < 3 do return false
		return pa.effect_set_param(&a.api, slot_ref(a.fx), i64(num(w, 1)), f64(numf(w, 2))) == .Ok
	case "edit_fx":
		// edit_fx pad PAD SLOT / edit_fx bus BUS SLOT / edit_fx perf N
		if len(w) < 3 do return false
		switch w[1] {
		case "pad":  a.fx = {.Pad, num(w, 2), num(w, 3)}
		case "bus":  a.fx = {.Bus, num(w, 2), num(w, 3)}
		case "perf": a.fx = {.Perf, num(w, 2), 0}
		case: return false
		}
		show_device(a, a.fx)
		return true
	case "send":
		// send PAD BUS DB [pre|post]
		i, b := num(w, 1), num(w, 2)
		if !pad_ok(i) || b < 1 || b > a.m.project.bus_count || len(w) < 4 do return false
		if pa.param_set(&a.api, {track = .Pad, index = i64(i), device = .Send, slot = i64(b - 1)}, f64(clamp(numf(w, 3), pm.SEND_MIN_DB, 6))) != .Ok do return false
		if len(w) > 4 do pa.effect_set_send_pre(&a.api, i64(i), i64(b - 1), w[4] == "pre")
		return true
	case "route":
		if i := num(w, 1); pad_ok(i) {
			return pa.mixer_set_pad_output(&a.api, i64(i), dest_output(num(w, 2))) == .Ok
		}
	case "slicer": // slicer PAD [FILE]: the pad a slicer (its sample sliced), or FILE loaded into one
		i := num(w, 1)
		if !pad_ok(i) do return false
		if len(w) > 2 do return load_into_slicer(a, i, strings.join(w[2:], " ", context.temp_allocator))
		return pa.pad_set_kind(&a.api, i64(i), .Slicer) == .Ok
	case "empty_slicer": // empty_slicer PAD
		i := num(w, 1)
		if !pad_ok(i) do return false
		pm.empty_slicer(&a.m, i) // api-lint: a slicer without its sample (the pad's sample left as it is)
		return true
	case "slice": // slice PAD transients|beats|equal: slices it again
		i := num(w, 1)
		if !pad_ok(i) || len(w) < 3 do return false
		by := pm.Slice_By.Transients
		switch w[2] {
		case "beats": by = .Beats
		case "equal": by = .Equal
		}
		pm.slice_pad(&a.m, i, by)
		return true
	case "synth": // synth PAD: the pad a synth
		i := num(w, 1)
		if !pad_ok(i) do return false
		return pa.pad_set_kind(&a.api, i64(i), .Synth) == .Ok
	case "synth_param": // synth_param PAD ID VALUE: a synth parameter's plain value
		i := num(w, 1)
		if !pad_ok(i) || len(w) < 4 do return false
		return pa.param_set(&a.api, {track = .Pad, index = i64(i), device = .Sound, param = i64(num(w, 2))}, f64(numf(w, 3))) == .Ok
	case "param": // param pad|bus|main INDEX sound|insert|volume|pan|send|eq SLOT ID VALUE: any parameter (pa.Param_Ref)
		if len(w) < 8 do return false
		ref: pa.Param_Ref
		switch w[1] {
		case "pad":  ref.track = .Pad
		case "bus":  ref.track = .Bus
		case "main": ref.track = .Main
		case: return false
		}
		ok := false
		for d in pa.Device do if strings.to_lower(fmt.tprint(d), context.temp_allocator) == w[3] do ref.device, ok = d, true
		if !ok do return false
		ref.index, ref.slot, ref.param = i64(num(w, 2)), i64(num(w, 4)), i64(num(w, 5))
		v, _ := strconv.parse_f64(w[6])
		if r := pa.param_set(&a.api, ref, v); r != .Ok {
			why, _ := pa.last_error(&a.api)
			return drive_fail(a, why)
		}
		return true
	case "synth_tab": // synth_tab osc|filter|env|lfo|mod|effects|macro|global
		if len(w) < 2 do return false
		for t in Synth_Tab do if strings.to_lower(SYNTH_TAB_NAMES[t], context.temp_allocator) == w[1] {
			a.synth_ui.tab, a.synth_ui.show = t, 2
			return true
		}
		return false
	case "wavetable_editor": // wavetable_editor OSC [new|copy|close]: the editor on oscillator OSC (1..3) of the selected pad
		o := num(w, 1)
		if o < 1 || o > synth.OSCS do return false
		open_wave_editor(a, o - 1)
		if len(w) > 2 && w[2] == "new" do pm.new_wave_doc(&a.m, a.selected, o - 1)
		if len(w) > 2 && w[2] == "copy" do pm.new_wave_doc(&a.m, a.selected, o - 1, true)
		if len(w) > 2 && w[2] == "close" do a.wte.open = false
		return true
	case "wavetable_key": // wavetable_key K [draw|lines|harmonics|audio]: choose keyframe K (1..) in the editor, and its source
		k := num(w, 1)
		a.wte.key = k - 1
		if len(w) > 2 {
			src := a.m.project.pads[a.wte.pad].synth.tables[a.wte.osc]
			d := app.store_get(&a.m.project.wave_docs, src.table)
			if d == nil || k < 1 || k > d.doc.count do return false
			x := d^
			for s, n in KEY_SOURCE_NAMES do if strings.to_lower(s, context.temp_allocator) == w[2] do x.doc.keys[k - 1].source = synth.Key_Source(n)
			pm.set_wave_doc(&a.m, src.table, x, "Keyframe Source")
			app.seal(&a.m.history)
		}
		return true
	case "synth_lfo": // synth_lfo K: the LFO tab shows LFO K (1..8) or random modulator K - 8 (9..12)
		k := num(w, 1)
		if k < 1 || k > synth.LFOS + synth.RANDOMS do return false
		a.synth_ui.lfo = k - 1
		return true
	case "synth_fx": // synth_fx NAME: the effect the Effects tab shows (chorus, compressor, delay, distortion, eq, filter, flanger, phaser, reverb)
		if len(w) < 2 do return false
		for e in fx.Effect do if strings.to_lower(fmt.tprint(e), context.temp_allocator) == w[1] {
			a.synth_ui.effect = e
			return true
		}
		return false
	case "slices_seq": // slices_seq PAD: a sequence of its slices (the next empty slot)
		i := num(w, 1)
		if !pad_ok(i) do return false
		return pm.slices_to_sequence(&a.m, i) >= 0
	case "slice_out": // slice_out PAD K: slice K (1..) onto the next empty pad
		i := num(w, 1)
		if !pad_ok(i) || len(w) < 3 do return false
		return pm.slice_to_pad(&a.m, i, num(w, 2) - 1) >= 0
	case "sampler": // sampler PAD: a slicer a sampler again
		i := num(w, 1)
		if !pad_ok(i) do return false
		return pa.pad_set_kind(&a.api, i64(i), .Sampler) == .Ok
	case "warp": // warp PAD on|off [beats|tones|complex|repitch] [BPM]
		i := num(w, 1)
		if !pad_ok(i) || len(w) < 3 do return false
		wp := a.m.project.pads[i].warp
		wp.on = w[2] == "on"
		if len(w) > 3 do switch w[3] {
		case "beats":   wp.mode = .Beats
		case "tones":   wp.mode = .Tones
		case "complex": wp.mode = .Complex
		case "repitch": wp.mode = .Repitch
		}
		if len(w) > 4 do wp.bpm = f64(numf(w, 4))
		pm.set_warp(&a.m, i, wp)
		app.seal(&a.m.history)
		return true
	case "plugin_folder": // plugin_folder PATH: a folder plug-ins are scanned in
		if len(w) < 2 do return false
		append(&a.settings.plugin_folders, strings.clone(strings.join(w[1:], " ", context.temp_allocator)))
		return true
	case "scan_plugins": // scans now (a library a frame)
		plugins_scan(a)
		return true
	case "addbus": // a bus after the others
		_, r := pa.mixer_add_bus(&a.api)
		return r == .Ok
	case "delbus": // delbus B (1..)
		return pa.mixer_delete_bus(&a.api, i64(num(w, 1) - 1)) == .Ok
	case "busdest": // busdest B D: bus B (1..) to D (0 = main, or a bus); fails if it would loop
		return pa.mixer_set_bus_output(&a.api, i64(num(w, 1) - 1), dest_output(num(w, 2))) == .Ok
	case "busname": // busname B NAME
		if len(w) < 3 do return false
		return pa.mixer_rename_bus(&a.api, i64(num(w, 1) - 1), strings.join(w[2:], " ", context.temp_allocator)) == .Ok
	case "busvol":
		b := num(w, 1)
		if b < 0 || b > pm.BUSES do return false
		return pa.mixer_set_bus_volume(&a.api, i64(b), clamp(numf(w, 2), -60, 6)) == .Ok
	case "mute", "solo":
		// mute pad N / mute bus B (solo likewise); toggles
		if len(w) < 3 do return false
		i := num(w, 2)
		if w[1] == "pad" && pad_ok(i) {
			p := a.m.project.pads[i]
			if w[0] == "mute" do return pa.pad_set_mute(&a.api, i64(i), !p.mute) == .Ok
			return pa.pad_set_solo(&a.api, i64(i), !p.solo) == .Ok
		}
		if w[1] == "bus" && i >= 0 && i <= pm.BUSES {
			bus := pm.bus_of(&a.m, i)^
			if w[0] == "mute" do return pa.mixer_set_bus_mute(&a.api, i64(i), !bus.mute) == .Ok
			return pa.mixer_set_bus_solo(&a.api, i64(i), !bus.solo) == .Ok
		}
	case "perf":
		// perf N on|off: hold (or let go of) performance effect N (0..15)
		i := num(w, 1)
		if i < 0 || i >= pm.PERF_FX do return false
		return pa.effect_hold(&a.api, i64(i), len(w) < 3 || w[2] != "off") == .Ok
	case "save": // (in place, even a new project: no dialog in a script)
		return pa.project_save(&a.api) == .Ok
	case "rename_project":
		if len(w) < 2 do return false
		return rename_project(a, strings.join(w[1:], " ", context.temp_allocator))
	case "save_as":
		if len(w) < 2 do return false
		if r := pa.project_save_as(&a.api, strings.join(w[1:], " ", context.temp_allocator), replace = true); r != .Ok { // (a script's folder from its last run: written over)
			why, _ := pa.last_error(&a.api)
			return drive_fail(a, fmt.tprintf("could not save as: %s", why))
		}
		return true
	case "open":
		if len(w) < 2 do return false
		if !open_project(a, strings.join(w[1:], " ", context.temp_allocator)) do return drive_fail(a, "could not open")
		return true
	case "new":
		new_project(a)
		return true
	case "export":
		// export PATH [song] [stems pads|buses] [rate HZ] [bits 16|24|32] [tail S]
		if len(w) < 2 do return false
		st := pm.Export_Settings{rate = 48_000, encoding = .Int24}
		for k := 2; k < len(w); k += 1 {
			switch w[k] {
			case "song":  st.source = .Song
			case "stems": k += 1; st.stems = .Pads if k < len(w) && w[k] == "pads" else .Buses
			case "rate":  k += 1; st.rate = f64(numf(w, k))
			case "tail":  k += 1; st.tail = f64(numf(w, k))
			case "bits":
				k += 1
				switch num(w, k) {
				case 16: st.encoding = .Int16
				case 32: st.encoding = .Float32
				}
			}
		}
		if _, r := pa.export_now(&a.api, {source = pa.Export_Source(st.source), stems = pa.Export_Stems(st.stems), format = pa.Export_Format(st.encoding), rate = st.rate, tail = st.tail}, w[1]); r != .Ok {
			why, _ := pa.last_error(&a.api)
			return drive_fail(a, why)
		}
		return true
	case "resample":
		start_resample(a)
		return true
	case "song":
		// song add SLOT [REPEATS] [lane L] [at BEAT] [length BEATS] / song mode on|off /
		// song loop on|off / song clear / song tempo BEAT BPM [ramp] / song meter BEAT NUM DEN /
		// song marker BEAT NAME / song range START END | off / song jump MARKER /
		// song clip N (select it, 0: none) / song lane add | song lane L name NAME|mute|solo /
		// song zoom PPB | fit / song scroll BEAT / song tool select|draw
		if len(w) < 2 do return false
		switch w[1] {
		case "add":
			reps := 1
			lane, length := 0, 0.0
			at := -1.0
			k := 3
			if len(w) > 3 && w[3] != "lane" && w[3] != "at" && w[3] != "length" {
				reps = num(w, 3)
				k = 4
			}
			for k + 1 < len(w) {
				switch w[k] {
				case "lane":   lane = num(w, k + 1) - 1
				case "at":     at = f64(numf(w, k + 1))
				case "length": length = f64(numf(w, k + 1))
				case: return false
				}
				k += 2
			}
			if _, r := pa.song_add(&a.api, i64(num(w, 2) - 1), i64(lane), at, max(length, 0), i64(clamp(reps, 1, 64))); r != .Ok do return false
		case "mode":
			pa.transport_set_song_mode(&a.api, len(w) < 3 || w[2] != "off")
		case "loop": // the transport's loop (the song's, a sequence's)
			pa.transport_set_loop(&a.api, len(w) < 3 || w[2] != "off")
		case "clear":
			pa.song_clear(&a.api)
		case "tempo": // song tempo BEAT BPM [ramp]: a tempo point
			if len(w) < 4 do return false
			b, _ := strconv.parse_f64(w[2])
			bpm, _ := strconv.parse_f64(w[3])
			if pa.song_add_tempo_point(&a.api, {beat = max(b, 0), bpm = clamp(bpm, 40, 300), ramp = len(w) > 4 && w[4] == "ramp"}) != .Ok do return false
		case "meter": // song meter BEAT NUM DEN: the time signature from BEAT's bar on
			if len(w) < 5 do return false
			pa.song_set_meter(&a.api, max(f64(numf(w, 2)), 0), i64(num(w, 3)), i64(num(w, 4)))
		case "marker": // song marker BEAT NAME
			if len(w) < 4 do return false
			b, _ := strconv.parse_f64(w[2])
			if _, r := pa.song_add_marker(&a.api, max(b, 0), strings.join(w[3:], " ", context.temp_allocator)); r != .Ok do return false
		case "range": // song range START END (beats) | song range off: the loop range
			if len(w) > 2 && w[2] == "off" {
				pa.song_set_loop(&a.api, false, 0, 0)
			} else if len(w) > 3 {
				x, _ := strconv.parse_f64(w[2])
				y, _ := strconv.parse_f64(w[3])
				if pa.song_set_loop(&a.api, true, x, y) != .Ok do return false
			} else {
				return false
			}
		case "clip": // song clip N: select it (its settings show; 0: none)
			i := clamp(num(w, 2) - 1, -1, a.m.project.song.count - 1)
			a.song_ui.cur = i
			a.song_ui.sel = {} if i < 0 else {i}
		case "lane": // song lane add / song lane L name NAME|mute|solo
			if len(w) > 2 && w[2] == "add" {
				pa.song_add_lane(&a.api)
			} else if len(w) > 3 {
				i := num(w, 2) - 1
				if i < 0 || i >= pm.SONG_LANES do return false
				l, _ := pa.song_lane(&a.api, i64(i))
				switch w[3] {
				case "name": pa.song_rename_lane(&a.api, i64(i), strings.join(w[4:], " ", context.temp_allocator))
				case "mute":
					l.mute = !l.mute
					pa.song_set_lane(&a.api, i64(i), l)
				case "solo":
					l.solo = !l.solo
					pa.song_set_lane(&a.api, i64(i), l)
				case: return false
				}
			} else {
				return false
			}
		case "zoom": // song zoom PPB | fit: points a beat
			a.song_ui.ppb = 0 if len(w) < 3 || w[2] == "fit" else max(numf(w, 2), 0.5)
		case "scroll": // song scroll BEAT: the beat at the left edge
			a.song_ui.scroll = max(f64(numf(w, 2)), 0)
		case "tool": // song tool select|draw
			a.song_ui.tool = .Draw if len(w) > 2 && w[2] == "draw" else .Select
		case "jump": // song jump MARKER: go to marker MARKER (1..)
			k := num(w, 2) - 1
			if k < 0 || k >= a.m.project.song.marker_count do return false
			pa.song_jump(&a.api, a.m.project.song.markers[k].beat)
		case: return false
		}
		return true
	case "switch":
		if len(w) < 2 do return false
		switch w[1] {
		case "end":  pa.launcher_set_quantize(&a.api, .End)
		case "bar":  pa.launcher_set_quantize(&a.api, .Bar)
		case "beat": pa.launcher_set_quantize(&a.api, .Beat)
		case "now":  pa.launcher_set_quantize(&a.api, .Now)
		case: return false
		}
		return true
	case "export_dialog":
		a.proj.export_open = len(w) < 2 || w[1] != "off"
		return true
	case "panel":
		if len(w) < 2 do return false
		return pa.ui_show(&a.api, w[1]) == .Ok
	case "play":
		return pa.transport_play(&a.api) == .Ok
	case "stop":
		return pa.transport_stop(&a.api) == .Ok
	case "rec":
		pm.capture_arm(&a.m, &a.capture, len(w) < 2 || w[1] != "off") // api-lint: Rec armed without starting (a script starts it itself)
		return true
	case "metronome":
		return pa.transport_set_metronome(&a.api, len(w) < 2 || w[1] != "off") == .Ok
	case "mixer": // mixer inserts|eq|sends|io on|off / mixer narrow|wide: the Mixer's bar
		if len(w) < 2 do return false
		on := len(w) < 3 || w[2] != "off"
		switch w[1] {
		case "inserts", "eq", "sends", "io": return pa.settings_set_number(&a.api, fmt.tprintf("mixer.%s", w[1]), 1 if on else 0) == .Ok
		case "narrow": return pa.settings_set_number(&a.api, "mixer.narrow", 1) == .Ok
		case "wide":   return pa.settings_set_number(&a.api, "mixer.narrow", 0) == .Ok
		}
		return false
	case "surface":
		// Control surfaces (through the API):
		//   surface load PATH / surface libs / surface list / surface unload N
		//   surface assign LIB K IN-ID [OUT-ID] / surface detect LIB K on|off
		//   surface press N NAME... [VEL] / release N NAME... / turn N NAME... STEPS / move N NAME... VALUE
		//   surface monitor on|off|show|clear
		//   surface log show|clear|debug on|off (show: the surfaces' log lines)
		if len(w) < 2 do return false
		fail :: proc(a: ^App) -> bool {
			why, _ := pa.last_error(&a.api)
			return drive_fail(a, why)
		}
		// The name after the surface's index, with a number after it (or not).
		name_num :: proc(w: []string, has_num: bool) -> (string, string) {
			if has_num && len(w) > 4 do return strings.join(w[3:len(w) - 1], " ", context.temp_allocator), w[len(w) - 1]
			return strings.join(w[3:], " ", context.temp_allocator), ""
		}
		switch w[1] {
		case "load":
			if len(w) < 3 do return false
			if _, r := pa.surface_load(&a.api, w[2]); r != .Ok do return fail(a)
		case "unload":
			if len(w) < 3 do return false
			if pa.surface_unload(&a.api, i64(num(w, 2))) != .Ok do return fail(a)
		case "list":
			n, _ := pa.surface_count(&a.api)
			for k in 0 ..< n {
				name, _ := pa.surface_name(&a.api, k)
				st, _ := pa.surface_state(&a.api, k)
				ports, _ := pa.surface_ports(&a.api, k)
				ui.driver_say(&a.driver, fmt.tprintf("%d %s: %v on %s", k, name, st, ports))
			}
		case "libs":
			n, _ := pa.surface_library_count(&a.api)
			for l in 0 ..< n {
				path, _ := pa.surface_library_path(&a.api, l)
				why, _ := pa.surface_library_error(&a.api, l)
				m, _ := pa.surface_offered_count(&a.api, l)
				ui.driver_say(&a.driver, fmt.tprintf("%d %s: %s", l, path, why if why != "" else fmt.tprintf("%d surfaces", m)))
				for k in 0 ..< m {
					id, _ := pa.surface_offered_id(&a.api, l, k)
					on, _ := pa.surface_detect(&a.api, l, k)
					ui.driver_say(&a.driver, fmt.tprintf("  %d %s%s", k, id, "" if on else " (detection off)"))
				}
			}
		case "assign":
			if len(w) < 5 do return false
			if _, r := pa.surface_assign(&a.api, i64(num(w, 2)), i64(num(w, 3)), w[4], w[5] if len(w) > 5 else ""); r != .Ok do return fail(a)
		case "detect":
			if len(w) < 5 do return false
			if pa.surface_set_detect(&a.api, i64(num(w, 2)), i64(num(w, 3)), w[4] != "off") != .Ok do return fail(a)
		case "press":
			if len(w) < 4 do return false
			_, last_is_num := strconv.parse_f64(w[len(w) - 1])
			name, v := name_num(w, len(w) > 4 && last_is_num)
			vel := strconv.parse_f64(v) or_else 1
			if pa.surface_press(&a.api, i64(num(w, 2)), name, f32(vel)) != .Ok do return fail(a)
		case "release":
			if len(w) < 4 do return false
			name, _ := name_num(w, false)
			if pa.surface_release(&a.api, i64(num(w, 2)), name) != .Ok do return fail(a)
		case "turn":
			if len(w) < 5 do return false
			name, v := name_num(w, true)
			if pa.surface_turn(&a.api, i64(num(w, 2)), name, i64(strconv.parse_int(v) or_else 1)) != .Ok do return fail(a)
		case "move":
			if len(w) < 5 do return false
			name, v := name_num(w, true)
			if pa.surface_move(&a.api, i64(num(w, 2)), name, strconv.parse_f64(v) or_else 0) != .Ok do return fail(a)
		case "monitor":
			if len(w) < 3 do return false
			switch w[2] {
			case "on", "off": pa.surface_monitor(&a.api, w[2] == "on")
			case "clear": pa.surface_monitor_clear(&a.api)
			case "show":
				n, _ := pa.surface_monitor_count(&a.api)
				for i in 0 ..< n {
					line, _ := pa.surface_monitor_line(&a.api, i)
					ui.driver_say(&a.driver, line)
				}
			case: return false
			}
		case "log":
			if len(w) < 3 do return false
			switch w[2] {
			case "clear": pa.surface_log_clear(&a.api)
			case "debug":
				if len(w) < 4 || (w[3] != "on" && w[3] != "off") do return false
				pa.surface_log_set_debug(&a.api, w[3] == "on")
			case "show":
				n, _ := pa.surface_log_count(&a.api)
				for i in 0 ..< n {
					line, _ := pa.surface_log_line(&a.api, i)
					ui.driver_say(&a.driver, line)
				}
			case: return false
			}
		case:
			return false
		}
		return true
	case "midiport":
		// Pretend controllers (--fake-midi):
		//   midiport plug ID in|out|inout NAME... / midiport unplug ID
		//   midiport play ID HEX... (MIDI from it) / midiport sent ID (what it was sent) / midiport clear
		d := a.fake_midi
		if d == nil do return drive_fail(a, "no pretend MIDI ports: run with --fake-midi")
		if len(w) < 2 do return false
		switch w[1] {
		case "plug":
			if len(w) < 5 do return false
			mfake.plug(d, {id = w[2], name = strings.join(w[4:], " ", context.temp_allocator), input = w[3] != "out", output = w[3] != "in"})
		case "unplug":
			if len(w) < 3 do return false
			mfake.unplug(d, w[2])
		case "play":
			if len(w) < 4 do return false
			bytes := make([dynamic]u8, context.temp_allocator)
			for x in w[3:] do append(&bytes, u8(strconv.parse_uint(x, 16) or_else 0))
			if !mfake.receive(d, w[2], bytes[:]) do return drive_fail(a, "that port isn't open")
		case "sent":
			if len(w) < 3 do return false
			for m in mfake.sent_to(d, w[2]) {
				b := strings.builder_make(context.temp_allocator)
				for x, i in m do fmt.sbprintf(&b, "%s%02X", " " if i > 0 else "", x)
				ui.driver_say(&a.driver, strings.to_string(b))
			}
		case "clear":
			mfake.clear_sent(d)
		case:
			return false
		}
		return true
	case "view":
		// view KIND PAGE W H [PATH]: a view Pads draws for displays (asks for it;
		// says its frame number; PATH: its newest frame as a PNG)
		if len(w) < 5 do return false
		kind: pa.View_Kind
		found := false
		for k in pa.View_Kind do if strings.equal_fold(fmt.tprintf("%v", k), w[1]) {
			kind = k
			found = true
		}
		if !found do return drive_fail(a, "no such view")
		vw, vh := i64(num(w, 3)), i64(num(w, 4))
		buf := make([]u8, vw * vh * 4, context.temp_allocator)
		n, r := pa.view_frame(&a.api, kind, i64(num(w, 2)), vw, vh, raw_data(buf), i64(len(buf)))
		if r != .Ok {
			why, _ := pa.last_error(&a.api)
			return drive_fail(a, why)
		}
		ui.driver_say(&a.driver, fmt.tprintf("frame %d", n))
		if len(w) > 5 && n > 0 {
			os.make_directory_all(filepath.dir(w[5]))
			if err := ui.png_write(w[5], buf, int(vw), int(vh)); err != nil do return drive_fail(a, fmt.tprintf("%v", err))
		}
		return true
	case "usbdev":
		// Pretend USB and HID devices (--fake-usb):
		//   usbdev plug ID VID PID [hid PAGE] (hex ids) / usbdev unplug ID
		//   usbdev send ID HEX... (what it sends) / usbdev written ID (bytes and writes to it)
		//   usbdev save ID PATH (the newest bytes written to it, to a file: a display's frames)
		u := a.fake_usb
		if u == nil do return drive_fail(a, "no pretend USB devices: run with --fake-usb")
		if len(w) < 3 do return false
		switch w[1] {
		case "plug":
			if len(w) < 5 do return false
			vid := u16(strconv.parse_uint(w[3], 16) or_else 0)
			pid := u16(strconv.parse_uint(w[4], 16) or_else 0)
			hid := len(w) > 5 && w[5] == "hid"
			page := u16(strconv.parse_uint(w[6], 16) or_else 0) if hid && len(w) > 6 else 0
			app.devices_fake_plug(u, w[2], vid, pid, hid, page)
		case "unplug":
			if !app.devices_fake_unplug(u, w[2]) do return drive_fail(a, "no such device")
		case "send":
			bytes := make([dynamic]u8, context.temp_allocator)
			for x in w[3:] do append(&bytes, u8(strconv.parse_uint(x, 16) or_else 0))
			if !app.devices_fake_send(u, w[2], bytes[:]) do return drive_fail(a, "no such device")
		case "written":
			n, writes, _, ok := app.devices_fake_written(u, w[2])
			if !ok do return drive_fail(a, "no such device")
			ui.driver_say(&a.driver, fmt.tprintf("%d bytes in %d writes%s", n, writes, ", open" if app.devices_fake_open(u, w[2]) else ""))
		case "save":
			if len(w) < 4 do return false
			_, _, recent, ok := app.devices_fake_written(u, w[2])
			if !ok do return drive_fail(a, "no such device")
			if os.write_entire_file(w[3], recent) != nil do return drive_fail(a, "can't write the file")
			ui.driver_say(&a.driver, fmt.tprintf("%d bytes", len(recent)))
		case:
			return false
		}
		return true
	case "setting": // setting NAME VALUE: a setting by its settings.ini name ("project.tempo 100", "midi.sync Midi_Clock")
		if len(w) < 3 do return false
		if r := pa.settings_set_text(&a.api, w[1], strings.join(w[2:], " ", context.temp_allocator)); r != .Ok {
			why, _ := pa.last_error(&a.api)
			return drive_fail(a, why)
		}
		return true
	case "launch":
		// launch SLOT (in its lane; stopped, it starts) / launch row R [BANK] (scene R of the window, or of an older project's bank) /
		// launch stop COLUMN|all / launch record on|off (Record to Song)
		if len(w) < 2 do return false
		switch w[1] {
		case "row":
			if len(w) < 3 do return false
			pa.launcher_launch_row(&a.api, i64((num(w, 3) - 1) * 4 + num(w, 2) - 1 if len(w) > 3 else a.launch.win_row + num(w, 2) - 1))
		case "stop":
			if len(w) > 2 && w[2] == "all" do pa.launcher_stop_all(&a.api)
			else if len(w) > 2 do pa.launcher_stop_lane(&a.api, i64(num(w, 2)) - 1)
			else do return false
		case "record":
			pa.launcher_set_recording(&a.api, len(w) < 3 || w[2] != "off")
		case:
			k := num(w, 1) - 1
			if k < 0 || k >= pm.SLOTS do return false
			pa.launcher_launch(&a.api, i64(k))
		}
		return true
	case "slot":
		if k := num(w, 1); k >= 1 && k <= pm.SLOTS {
			pa.sequence_select(&a.api, i64(k - 1))
			return true
		}
	case "bars":
		if k := num(w, 1); k >= 1 {
			return pa.sequence_set_bars(&a.api, i64(a.m.project.slot), i64(min(k, pm.MAX_BARS))) == .Ok
		}
	case "note":
		if len(w) < 4 do return false
		i := num(w, 1)
		if !pad_ok(i) do return false
		vel := numf(w, 4) if len(w) > 4 else 0.8
		_, r := pa.sequence_add_note(&a.api, i64(a.m.project.slot), {start = f64(numf(w, 2)), length = f64(numf(w, 3)), pad = i64(i), velocity = vel, probability = 1})
		return r == .Ok
	case "swing":
		return pa.sequence_set_swing(&a.api, i64(a.m.project.slot), clamp(numf(w, 1), 0, 1), .Sixteenth) == .Ok
	case "tempo":
		return pa.transport_set_tempo(&a.api, clamp(f64(numf(w, 1)), 40, 300)) == .Ok
	case "about": // the About dialog
		a.about.open = true
		return true
	case "action":
		return len(w) > 1 && ui.run_action(&a.actions, w[1])
	case "command": // command ID KIND [INDEX [SLOT]]: a command on a target (pad 3, sequence 2...)
		if len(w) < 3 do return false
		t: Target
		ok := false
		for k in Target_Kind do if strings.to_lower(fmt.tprint(k), context.temp_allocator) == w[2] {
			t.kind, ok = k, true
		}
		if !ok do return drive_fail(a, fmt.tprintf("no target kind %s", w[2]))
		if len(w) > 3 do t.index = num(w, 3)
		if len(w) > 4 do t.slot = num(w, 4)
		if t.kind == .Sequence do t.slot = t.index
		if t.kind == .File && len(w) > 3 do t.path = absolute(strings.join(w[3:], " ", context.temp_allocator))
		if !run_command(a, w[1], t) do return drive_fail(a, fmt.tprintf("command %s did not run on %v", w[1], t))
		return true
	case "group": // group PAD... [as NAME]: those pads (0..) under a new group bus / group fold B | unfold B | ungroup B (1..)
		if len(w) < 2 do return false
		switch w[1] {
		case "fold", "unfold":
			return pa.mixer_set_group_folded(&a.api, i64(num(w, 2) - 1), w[1] == "fold") == .Ok
		case "ungroup":
			return pa.mixer_ungroup(&a.api, i64(num(w, 2) - 1)) == .Ok
		}
		pads := make([dynamic]i64, context.temp_allocator)
		name := ""
		for k := 1; k < len(w); k += 1 {
			if w[k] == "as" {
				name = strings.join(w[k + 1:], " ", context.temp_allocator)
				break
			}
			append(&pads, i64(num(w, k)))
		}
		_, r := pa.mixer_group_pads(&a.api, pads[:], name)
		return r == .Ok
	case "sidechain": // sidechain PAD SLOT pad N | bus B | off [listen] [hpf HZ]: insert SLOT (0..) of pad PAD (0..) keyed from pad N (0..) or bus B (0..)
		if len(w) < 4 do return false
		ref := pa.Slot_Ref{place = .Insert, index = i64(num(w, 1)), slot = i64(num(w, 2))}
		kind := pa.Key_Kind.None
		switch w[3] {
		case "pad": kind = .Pad
		case "bus": kind = .Bus
		case "off":
		case: return false
		}
		pa.history_group_begin(&a.api, "Sidechain")
		defer pa.history_group_end(&a.api)
		if pa.effect_set_key(&a.api, ref, kind, i64(num(w, 4))) != .Ok do return false
		listen := false
		for k := 5; k < len(w); k += 1 {
			if w[k] == "listen" do listen = true
			if w[k] == "hpf" && k + 1 < len(w) {
				x, _ := strconv.parse_f32(w[k + 1])
				if pa.effect_set_key_filter(&a.api, ref, x) != .Ok do return false
			}
		}
		if kind != .None do pa.effect_set_key_listen(&a.api, ref, listen)
		return true
	case "plugin_pad": // plugin_pad PAD PATH ID: pad PAD (0..) plays plug-in ID of the CLAP file at PATH (from the working folder), selected
		if len(w) < 4 do return false
		i := num(w, 1)
		name := w[3]
		if lib, err := clap.library_open(absolute(w[2])); err == .None {
			for d in lib.plugins do if d.id == w[3] do name = strings.clone(d.name, context.temp_allocator)
			clap.library_close(lib)
		}
		if pa.device_load_plugin(&a.api, i64(i), absolute(w[2]), w[3], name) != .Ok do return false
		a.selected = i
		show_device(a, {.Instrument, i, 0})
		return true
	case "plugin_editor": // plugin_editor open|close: the selected pad's plug-in's own window
		if len(w) < 2 do return false
		if w[1] == "close" {
			if p := pm.pad_plugin(&a.m.engine, a.selected); p != nil do editor_close(a, p)
			return true
		}
		editor_open(a, {.Instrument, a.selected, 0}) // (headless: it says why it can't)
		return true
	case "plugin_lane": // plugin_lane LANE PARAM: the selected pad's lane LANE (1..8) moves its plug-in's parameter PARAM (an id; 0: none)
		if len(w) < 3 do return false
		id := fc.Param_Id(num(w, 2))
		info := fc.Param_Info{}
		for p in pm.target_params(&a.m.engine, {.Instrument, a.selected, 0}) do if p.id == id do info = p
		pm.set_plugin_lane(&a.m, a.selected, num(w, 1) - 1, info)
		return true
	case "expect":
		return drive_expect(a, w)
	}
	return false
}

// `path` made absolute (from the working folder), temporary allocator.
@(private)
absolute :: proc(path: string) -> string {
	if filepath.is_abs(path) do return path
	cwd, _ := os.get_working_directory(context.temp_allocator)
	full, _ := filepath.join({cwd, path}, context.temp_allocator)
	return full
}

// An effect kind by its name in scripts: lowpass, reverb, ring, ...
@(private)
effect_kind :: proc(name: string) -> (pm.Effect_Kind, bool) {
	for k in pm.Effect_Kind {
		n, _ := strings.replace_all(strings.to_lower(string(pm.EFFECT_NAMES[k]), context.temp_allocator), "-", "", context.temp_allocator)
		n, _ = strings.replace_all(n, " ", "", context.temp_allocator)
		if n == strings.to_lower(name, context.temp_allocator) || strings.has_prefix(n, strings.to_lower(name, context.temp_allocator)) do return k, true
	}
	return .None, false
}

@(private)
drive_fail :: proc(a: ^App, what: string) -> bool {
	ui.driver_error(&a.driver, fmt.tprint("pads: drive:", what))
	return true
}

@(private)
drive_expect :: proc(a: ^App, w: []string) -> bool {
	if len(w) < 3 do return false
	switch w[1] {
	case "level":
		// expect level main|bus B|pad N above|below DB (the meter's level as shown, dB)
		i := 0
		k := 3
		view: [2]Meter_View
		switch w[2] {
		case "main": view = a.mixer.buses[pm.BUSES]
		case "bus":
			if len(w) < 6 do return false
			i, _ = strconv.parse_int(w[3])
			view = a.mixer.buses[clamp(i, 0, pm.BUSES)]
			k = 4
		case "pad":
			if len(w) < 6 do return false
			i, _ = strconv.parse_int(w[3])
			view = a.mixer.pads[clamp(i, 0, pm.PADS - 1)]
			k = 4
		case: return false
		}
		peak := [2]f32{view[0].peak, view[1].peak}
		if len(w) < k + 2 do return false
		lim, _ := strconv.parse_f32(w[k + 1])
		db := 20 * math.log10(max(max(peak[0], peak[1]), 1e-6))
		above := w[k] == "above"
		if above != (db > lim) do return drive_fail(a, fmt.tprintf("expected %s %s %.1f dB, got %.1f dB", w[2], w[k], lim, db))
		return true
	case "fx":
		// expect fx KIND: the slot being edited holds KIND
		s, _ := pm.target_slot(&a.m, a.fx)
		kind, ok := effect_kind(w[2])
		if !ok || s.kind != kind do return drive_fail(a, fmt.tprintf("expected %s in the edited slot, got %s", w[2], pm.slot_name(s)))
		return true
	case "file":
		path := strings.join(w[2:], " ", context.temp_allocator)
		if !os.exists(path) do return drive_fail(a, fmt.tprintf("expected the file %s", path))
		return true
	case "song":
		want, _ := strconv.parse_int(w[2])
		if a.m.project.song.count != want do return drive_fail(a, fmt.tprintf("expected %d song clips, got %d", want, a.m.project.song.count))
		return true
	case "plugin":
		// expect plugin loaded|failed|editor|no-editor: the selected pad's plug-in
		p := pm.pad_plugin(&a.m.engine, a.selected)
		open := false
		for e in a.editors do open ||= p != nil && e.plugin == p
		ok: bool
		switch w[2] {
		case "loaded":    ok = p != nil
		case "failed":    ok = pm.pad_plugin_failed(&a.m.engine, a.selected)
		case "editor":    ok = open
		case "no-editor": ok = !open
		case: return false
		}
		if !ok do return drive_fail(a, fmt.tprintf("expected the plug-in %s", w[2]))
		return true
	case "dirty":
		if pm.model_dirty(&a.m) != (w[2] == "1") do return drive_fail(a, fmt.tprintf("expected dirty %s", w[2]))
		return true
	case "root":
		if filepath.base(a.browser.root) != strings.join(w[2:], " ", context.temp_allocator) do return drive_fail(a, fmt.tprintf("expected the browser in %s, it is in %s", w[2], a.browser.root))
		return true
	case "rows":
		want, _ := strconv.parse_int(w[2])
		if got := len(app.browser_rows(&a.browser)); got != want do return drive_fail(a, fmt.tprintf("expected %d browser rows, got %d", want, got))
		return true
	case "results":
		want, _ := strconv.parse_int(w[2])
		start := time.tick_now()
		for !app.search_done(&a.browser.search) && time.tick_since(start) < 5 * time.Second do time.sleep(time.Millisecond)
		if got := len(app.search_results(&a.browser.search)); got != want do return drive_fail(a, fmt.tprintf("expected %d search results, got %d", want, got))
		return true
	case "previewing":
		start := time.tick_now()
		for a.m.engine.preview.loading != nil && time.tick_since(start) < 3 * time.Second {
			pm.sync(&a.m.engine)
			time.sleep(time.Millisecond)
		}
		if pm.preview_playing(&a.m.engine) != (w[2] == "1") do return drive_fail(a, fmt.tprintf("expected previewing %s", w[2]))
		return true
	case "favorites":
		want, _ := strconv.parse_int(w[2])
		if len(a.browser.favorites) != want do return drive_fail(a, fmt.tprintf("expected %d favourites, got %d", want, len(a.browser.favorites)))
		return true
	case "selected_file":
		if filepath.base(a.browser.selected) != strings.join(w[2:], " ", context.temp_allocator) do return drive_fail(a, fmt.tprintf("expected %s selected in the browser, got %s", w[2], a.browser.selected))
		return true
	case "pads_loaded":
		want, _ := strconv.parse_int(w[2])
		got := 0
		for _, i in a.m.project.pads do if pm.pad_used(&a.m.project, i) do got += 1
		if got != want do return drive_fail(a, fmt.tprintf("expected %d pads with sounds, got %d", want, got))
		return true
	case "points":
		want, _ := strconv.parse_int(w[2])
		got := len(pm.current_sequence(&a.m).points)
		if got != want do return drive_fail(a, fmt.tprintf("expected %d automation points, got %d", want, got))
		return true
	case "midi_key":
		if len(w) < 4 do return false
		want, _ := strconv.parse_int(w[3])
		i, _ := strconv.parse_int(w[2])
		if got := pm.midi_key_of(&a.m, i); got != want do return drive_fail(a, fmt.tprintf("expected pad %d on key %d, got %d", i, want, got))
		return true
	case "struck":
		// expect struck PAD MIN: pad PAD has sounded at least MIN times
		if len(w) < 4 do return false
		i, _ := strconv.parse_int(w[2])
		want, _ := strconv.parse_int(w[3])
		if got := int(pm.struck(&a.m.engine, i)); got < want do return drive_fail(a, fmt.tprintf("expected pad %d struck %d+ times, got %d", i, want, got))
		return true
	case "notes":
		want, _ := strconv.parse_int(w[2])
		got := len(pm.current_sequence(&a.m).notes)
		if got != want do return drive_fail(a, fmt.tprintf("expected %d notes, got %d", want, got))
		return true
	case "playing":
		_, on := pm.position(&a.m.engine)
		if on != (w[2] == "1") do return drive_fail(a, fmt.tprintf("expected playing %s, got %v", w[2], on))
		return true
	case "slot":
		want, _ := strconv.parse_int(w[2])
		if a.m.project.slot + 1 != want do return drive_fail(a, fmt.tprintf("expected slot %d, got %d", want, a.m.project.slot + 1))
		return true
	case "selected", "bank":
		want, _ := strconv.parse_int(w[2])
		got := a.selected if w[1] == "selected" else a.bank
		if got != want do return drive_fail(a, fmt.tprintf("expected %s %d, got %d", w[1], want, got))
		return true
	case "dark":
		want := w[2] == "1"
		if a.dark != want do return drive_fail(a, fmt.tprintf("expected dark %v, got %v", want, a.dark))
		return true
	case "samples":
		want, _ := strconv.parse_int(w[2])
		got := app.store_len(&a.m.project.samples)
		if got != want do return drive_fail(a, fmt.tprintf("expected %d samples, got %d", want, got))
		return true
	case "undo":
		want := strings.join(w[2:], " ", context.temp_allocator)
		got, _ := pa.history_undo_name(&a.api)
		if got != want do return drive_fail(a, fmt.tprintf("expected undo %q, got %q", want, got))
		return true
	case "pad":
		if len(w) < 5 do return false
		i, _ := strconv.parse_int(w[2])
		pad := &a.m.project.pads[i]
		got: string
		switch w[3] {
		case "sample": got = "none" if pad.sample == 0 else pm.pad_sample(&a.m, i).name
		case "name":   got = pm.pad_name(pad)
		case "volume": got = fmt.tprintf("%g", pad.volume)
		case "pan":    got = fmt.tprintf("%g", pad.pan)
		case "pitch":  got = fmt.tprintf("%g", pad.pitch)
		case "mode":   got = fmt.tprintf("%d", int(pad.mode))
		case "start":  got = fmt.tprintf("%d", pad.start)
		case "end":    got = fmt.tprintf("%d", pad.end)
		case "choke":  got = fmt.tprintf("%d", pad.choke)
		case: return false
		}
		want := strings.join(w[4:], " ", context.temp_allocator)
		if got != want do return drive_fail(a, fmt.tprintf("expected pad %d %s %q, got %q", i, w[3], want, got))
		return true
	}
	return false
}
