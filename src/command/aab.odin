package command

import "core:fmt"

// What Google Play asks for is not an .apk but an .aab: the same pieces, each kind in its folder, from which it makes the .apk of
// every phone. The lists it has inside are in Protocol Buffers, where a value goes after the number of its field.

@(private = "file")
Field :: struct { number: int, value: union { int, string, []byte } }

@(private = "file")
message :: proc(fields: ..Field) -> []byte {
	number :: proc(b: ^[dynamic]byte, value: int) { // seven bits in each byte, the lowest ones first
		v := u64(value)
		for v >= 0x80 { append(b, byte(v) | 0x80); v >>= 7 }
		append(b, byte(v))
	}
	b := make([dynamic]byte, context.temp_allocator)
	for f in fields {
		data: []byte
		switch v in f.value {
		case int:    number(&b, f.number << 3); number(&b, v); continue
		case string: data = transmute([]byte)v
		case []byte: data = v
		}
		number(&b, f.number << 3 | 2)
		number(&b, len(data))
		append(&b, ..data)
	}
	return b[:]
}

// BundleConfig.pb (bundletool's config.proto): how each .apk has to be made. The pack goes without compressing, and so do the
// libraries, at multiples of 16 KB: the same as in our own .apk.
bundle_config :: proc() -> []byte {
	WORKS_LIKE :: "1.18.3" // the version of bundletool that this has been tried with: its habits are the ones of that version
	KB_16 :: 2
	libraries := message({1, 1}, {2, KB_16})
	return message({1, message({2, WORKS_LIKE})}, {2, message({2, libraries})}, {3, message({1, "assets/game.npk"})})
}

// native.pb (files.proto): for which processor is each folder of libraries.
bundle_native :: proc() -> []byte {
	ARM64 :: 3
	return message({1, message({1, "lib/arm64-v8a"}, {2, message({1, message({1, ARM64})})})})
}

// assets.pb: the same for the rest of the files, which are for every phone.
bundle_assets :: proc() -> []byte { return message({1, message({1, "assets"}, {2, []byte{}})}) }

// Where a piece of an .apk goes in an .aab. (In the temp allocator.)
bundle_place :: proc(name: string) -> string {
	switch name {
	case "AndroidManifest.xml": return "base/manifest/AndroidManifest.xml"
	case "classes.dex":         return "base/dex/classes.dex"
	}
	return fmt.tprintf("base/%s", name)
}
