package command

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "../engine"

// `nuvia new`: a project that already works, to change it from there.

@(private)
new_command :: proc(c: Call) -> bool {
	dir, name := c.words[0], ""
	if len(c.words) > 1 { name = strings.trim_space(c.words[1]) } else if full, err := os.get_absolute_path(dir, context.temp_allocator); err == nil { name = filepath.base(full) }
	kept := make([dynamic]string, context.temp_allocator)
	switch engine.project_new(dir, name, "--empty" in c.options, &kept) {
	case .There_Is_One: fmt.eprintfln("there is already a project in %s", dir); return false
	case .Folder:       fmt.eprintfln("the folder %s cannot be made", dir); return false
	case .File:         fmt.eprintfln("nothing can be written in %s", dir); return false
	case .None:
	}
	for file in kept { fmt.printfln("%s was already there: it stays as it was", file) }
	there := strings.index_byte(dir, ' ') < 0 ? dir : fmt.tprintf("\"%s\"", dir)
	fmt.printfln("Project '%s' made in %s\n  nuvia run %s     to play it\n  nuvia edit %s    to open it in the editor", name, dir, there, there)
	return true
}
