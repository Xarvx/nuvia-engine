package main

import "core:fmt"
import "core:os"
import "core:path/filepath"

// `nuvia fonts install <ja|ko|zh|tc|all>`: downloads the Noto Sans CJK files (SIL Open Font License) into <nuvia dir>/fonts/.
// The editor uses them to be shown in Japanese, Chinese or Korean (editor/ui_cjk.odin); they are big (10-18 MB), so they are
// not embedded. Needs `curl`. NUVIA_FONTS_URL overrides the base URL (a mirror).

Font_Pack :: struct { id, file, dir, remote: string }

FONT_PACKS :: [?]Font_Pack{
	{"ja", "NotoSansJP.ttf", "notosansjp", "NotoSansJP%5Bwght%5D.ttf"},
	{"ko", "NotoSansKR.ttf", "notosanskr", "NotoSansKR%5Bwght%5D.ttf"},
	{"zh", "NotoSansSC.ttf", "notosanssc", "NotoSansSC%5Bwght%5D.ttf"},
	{"tc", "NotoSansTC.ttf", "notosanstc", "NotoSansTC%5Bwght%5D.ttf"}, // traditional Chinese (zh-TW)
}

fonts_install :: proc(which, nuvia_dir: string) -> bool {
	base := os.get_env("NUVIA_FONTS_URL", context.temp_allocator)
	if base == "" { base = "https://github.com/google/fonts/raw/main/ofl" }
	dest, _ := filepath.join({nuvia_dir, "fonts"}, context.temp_allocator)
	os.make_directory_all(dest)
	found, ok_all := false, true
	for p in FONT_PACKS {
		if which != "all" && which != p.id { continue }
		found = true
		out, _ := filepath.join({dest, p.file}, context.temp_allocator)
		url := fmt.tprintf("%s/%s/%s", base, p.dir, p.remote)
		fmt.printfln("downloading %s ...", url)
		tmp := fmt.tprintf("%s.part", out)
		if !run_tool("download", {"curl", "-fL", "--retry", "2", "-o", tmp, url}) { os.remove(tmp); ok_all = false; continue }
		os.remove(out)
		if os.rename(tmp, out) != nil { fmt.eprintfln("cannot write %s", out); ok_all = false; continue }
		fmt.printfln("installed %s -> %s", p.id, out)
	}
	if !found { fmt.eprintfln("unknown font pack '%s' (ja | ko | zh | tc | all)", which); return false }
	if ok_all {
		// the license text travels with the fonts
		lic, _ := filepath.join({dest, "OFL-NotoSans.txt"}, context.temp_allocator)
		run_tool("download", {"curl", "-fL", "-s", "-o", lic, fmt.tprintf("%s/notosanssc/OFL.txt", base)})
	}
	return ok_all
}
