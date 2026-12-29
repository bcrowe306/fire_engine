package ui

import "base:runtime"
import "core:debug/trace"

// The crash reporter: on a fatal signal (a bad pointer, a failed
// assertion, a bounds check) the app prints what it was doing — the last
// drive or control command — and a back trace (with names and lines in a
// `-debug` build), then dies as it would have. A harness reads it from
// standard error. Install it with `crash_install` once, at start.

@(private) crash_last: [512]u8
@(private) crash_last_len: int
@(private) crash_installed: bool
@(private) crash_reported: bool // once: a trap after an assertion's report doesn't report again

// Records what the app is doing (the command being run), for a crash
// report. Cheap: a copy into a fixed buffer.
crash_note :: proc "contextless" (what: string) {
	n := min(len(what), len(crash_last))
	for i in 0 ..< n do crash_last[i] = what[i]
	crash_last_len = n
}

// Installs the crash reporter for fatal signals (on Windows, unhandled
// exceptions). For Odin's assertion failures (assert, bounds checks) too,
// set `context.assertion_failure_proc = ui.crash_assertion` in main.
crash_install :: proc() {
	if crash_installed do return
	crash_installed = true
	_crash_install()
}

// Prints the report: the cause, the last command, the stack.
@(private)
crash_report :: proc "contextless" (cause: string) {
	if crash_reported do return
	crash_reported = true
	context = runtime.default_context()
	runtime.print_string("\n=== CRASH: ")
	runtime.print_string(cause)
	runtime.print_string("\n=== last command: ")
	runtime.print_string(string(crash_last[:crash_last_len]) if crash_last_len > 0 else "(none)")
	runtime.print_string("\n=== back trace:\n")
	bt := trace.capture(skip = 2)
	lines, err := trace.resolve(bt, context.temp_allocator, context.temp_allocator)
	if err != nil {
		runtime.print_string("\t(could not resolve: ")
		runtime.print_string(trace.resolve_err_string(err))
		runtime.print_string(")\n")
	} else {
		trace.print(lines)
	}
	// The addresses as they are, and where this procedure was loaded: a
	// release ships its debug symbols apart, so its lines are found from
	// these afterwards (docs/guides/building.md, "Crash reports").
	runtime.print_string("=== addresses (crash_report at ")
	crash_print_hex(uintptr(rawptr(crash_report)))
	runtime.print_string("):")
	for pc in bt.trace[:bt.len] {
		runtime.print_string(" ")
		crash_print_hex(uintptr(pc))
	}
	runtime.print_string("\n=== end of crash report\n")
}

// Prints `v` in hex ("0x1f3a"), without allocating.
@(private)
crash_print_hex :: proc "contextless" (v: uintptr) {
	digits := "0123456789abcdef"
	buf: [2 + 2 * size_of(uintptr)]u8
	i := len(buf)
	for x := v; ; x >>= 4 {
		i -= 1
		buf[i] = digits[x & 0xf]
		if x < 16 do break
	}
	i -= 2
	buf[i], buf[i + 1] = '0', 'x'
	runtime.print_string(string(buf[i:]))
}

// An assertion failure procedure that reports (as a crash), then stops.
crash_assertion :: proc(prefix, message: string, loc: runtime.Source_Code_Location) -> ! {
	crash_report(prefix)
	runtime.default_assertion_failure_proc(prefix, message, loc)
}
