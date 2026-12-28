package command

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

// `nuvia fonts install`: the Noto Sans of Japanese, Korean and Chinese (SIL Open Font License), for the editor to be shown in
// those languages (editor/ui_cjk.odin). They are big, from 10 to 18 MB, and so they do not come inside. They go to
// <folder of nuvia>/fonts/. NUVIA_FONTS_URL says another place to bring them from.

@(private = "file")
Font_Pack :: struct { id, language, file, remote: string }

@(private = "file")
FONT_PACKS := []Font_Pack{
	{"ja", "Japanese", "NotoSansJP.ttf", "notosansjp/NotoSansJP%5Bwght%5D.ttf"},
	{"ko", "Korean", "NotoSansKR.ttf", "notosanskr/NotoSansKR%5Bwght%5D.ttf"},
	{"zh", "Chinese (simplified)", "NotoSansSC.ttf", "notosanssc/NotoSansSC%5Bwght%5D.ttf"},
	{"tc", "Chinese (traditional)", "NotoSansTC.ttf", "notosanstc/NotoSansTC%5Bwght%5D.ttf"},
}

@(private)
fonts_command :: proc(c: Call) -> bool {
	folder := fmt.tprintf("%s/fonts", filepath.dir(c.program))
	if len(c.words) == 0 {
		for p in FONT_PACKS { fmt.printfln("  %s  %-22s %s", p.id, p.language, os.exists(fmt.tprintf("%s/%s", folder, p.file)) ? "here" : fmt.tprintf("it is not here: nuvia fonts install %s", p.id)) }
		return true
	}
	if c.words[0] != "install" || len(c.words) < 2 { help_of(c.command); return false }
	base := strings.trim_right(os.get_env("NUVIA_FONTS_URL", context.temp_allocator), "/")
	if base == "" { base = "https://github.com/google/fonts/raw/main/ofl" }
	os.make_directory_all(folder)
	found, all_ok := false, true
	for p in FONT_PACKS {
		if c.words[1] != "all" && c.words[1] != p.id { continue }
		found = true
		if !download(fmt.tprintf("%s/%s", base, p.remote), fmt.tprintf("%s/%s", folder, p.file)) { all_ok = false }
	}
	if !found { fmt.eprintfln("there are no letters called '%s': it can be ja, ko, zh, tc, all", c.words[1]); return false }
	if all_ok { all_ok = download(fmt.tprintf("%s/notosanssc/OFL.txt", base), fmt.tprintf("%s/OFL-NotoSans.txt", folder)) } // the licence travels with them
	if all_ok { fmt.printfln("in %s", folder) }
	return all_ok
}
