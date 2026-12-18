package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "engine"

// Export templates are prebuilt runtimes published as GitHub release assets (one .tar.gz per target):
//   https://github.com/<TEMPLATES_REPO>/releases/download/v<engine version>/<target dir>.tar.gz
// `nuvia templates install <windows|linux|macos|android|all>` downloads them into <nuvia dir>/templates/<target>/.
// Needs `curl` and `tar` (both ship with Windows 10+, macOS and Linux). NUVIA_TEMPLATES_URL overrides the base URL
// (e.g. a mirror or a local file server).

TEMPLATES_REPO :: "Xarvx/nuvia-export-templates"

templates_base_url :: proc() -> string {
	if u := os.get_env("NUVIA_TEMPLATES_URL", context.temp_allocator); u != "" { return strings.trim_right(u, "/") }
	return fmt.tprintf("https://github.com/%s/releases/download/v%s", TEMPLATES_REPO, engine.ENGINE_VERSION)
}

templates_install :: proc(which, nuvia_dir: string) -> bool {
	targets := make([dynamic]Export_Target, context.temp_allocator)
	for t in export_targets { if which == "all" || which == t.id { append(&targets, t) } }
	if len(targets) == 0 { fmt.eprintfln("unknown platform '%s' (windows | linux | macos | android | all)", which); return false }

	ok_all := true
	for t in targets {
		dest, _ := filepath.join({nuvia_dir, "templates", t.template_dir}, context.temp_allocator)
		os.make_directory_all(dest)
		archive := fmt.tprintf("%s/.download.tar.gz", dest)
		url := fmt.tprintf("%s/%s.tar.gz", templates_base_url(), t.template_dir)
		fmt.printfln("downloading %s ...", url)
		if !run_tool("download", {"curl", "-fL", "--retry", "2", "-o", archive, url}) {
			fmt.eprintfln("  (is there a release v%s of %s with %s.tar.gz?)", engine.ENGINE_VERSION, TEMPLATES_REPO, t.template_dir)
			ok_all = false
			continue
		}
		extracted := run_tool("extract", {"tar", "-xzf", archive, "-C", dest})
		os.remove(archive)
		if !extracted { ok_all = false; continue }
		fmt.printfln("installed %s -> %s", t.id, dest)
	}
	return ok_all
}
