package pads

import padslink "padslink:."
import "deps:libusb"

// The licences of Pads and of what it is built from, built into the
// binary: a Pads that is one file (a bare download) carries them, and the
// About box shows them.
License :: struct {
	name: string, // what it covers, and its licence: "SDL3 (zlib)"
	text: string,
}

@(private = "file") PADS_LICENSE :: #load("LICENSE", string)
@(private = "file") ENGINE_LICENSE :: #load("../../LICENSE", string)
@(private = "file") SDL_LICENSE :: #load("../../vendor/sdl3/LICENSE-SDL.txt", string)
@(private = "file") IMGUI_LICENSE :: #load("../../vendor/imgui/LICENSE", string)
@(private = "file") CLAP_LICENSE :: #load("../../vendor/clap/LICENSE", string)
@(private = "file") OPEN_SANS_LICENSE :: #load("../../vendor/fonts/OpenSans/OFL.txt", string)
@(private = "file") LUCIDE_LICENSE :: #load("../../vendor/fonts/Lucide/LICENSE", string)
when libusb.AVAILABLE {
	@(private = "file") LIBUSB_LICENSE :: #load("../../vendor/libusb/COPYING.libusb", string)
} else {
	@(private = "file") LIBUSB_LICENSE :: ""
}

// libusb is linked in statically: where its source is, and Pads' own, to
// relink it with another libusb (the LGPL's terms). The tag is
// scripts/libusb.sh's LIBUSB_TAG.
@(private = "file") LIBUSB_NOTE :: "Pads links libusb v1.0.29 statically. Its source: https://github.com/libusb/libusb/tree/v1.0.29. Pads' own source, to build it with another libusb: https://github.com/bcrowe306/fire_engine.\n\n"

// The licences built in, Pads' first; Link's and libusb's only when they
// are built in too.
licenses :: proc(allocator := context.temp_allocator) -> []License {
	out := make([dynamic]License, 0, 10, allocator)
	append(&out, License{"Pads (GPL-3.0-or-later)", PADS_LICENSE})
	append(&out, License{"Fire Engine (MIT)", ENGINE_LICENSE})
	append(&out, License{"SDL3 (zlib)", SDL_LICENSE})
	append(&out, License{"Dear ImGui (MIT)", IMGUI_LICENSE})
	append(&out, License{"CLAP (MIT)", CLAP_LICENSE})
	append(&out, License{"Open Sans (OFL)", OPEN_SANS_LICENSE})
	append(&out, License{"Lucide (ISC)", LUCIDE_LICENSE})
	if padslink.LICENSE_TEXT != "" {
		append(&out, License{"Ableton Link", padslink.LICENSE_TEXT})
		append(&out, License{"Ableton Link (GPL-2.0)", padslink.GPL2_TEXT})
	}
	if LIBUSB_LICENSE != "" {
		append(&out, License{"libusb (LGPL-2.1)", LIBUSB_NOTE + LIBUSB_LICENSE})
	}
	return out[:]
}
