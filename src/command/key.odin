package command

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "../editor"
import "../engine"

// The key that signs a game of Android. A phone only takes a new version of a game from who has the key of the old one, and so does
// Google Play: it is the most valuable thing a game has, and it belongs to who makes it (--key). Without one there is a key for
// trying things, the same for all the games of this computer, which no shop takes.
//
// Its password never goes in the words of a command, where any program can read it, nor in a file: it is asked here, or it is in
// NUVIA_KEY_PASS (from where the tools of Java take it).

@(private)
Key :: struct {
	path, name: string,
	own:        bool, // it is of who makes the game
}

@(private = "file")
KEY_PASS :: editor.KEY_PASS

@(private = "file")
TRY_PASS :: "android" // the usual one for a key that protects nothing

// nuvia key <file>
@(private)
key_command :: proc(c: Call) -> bool {
	key_make(c.words[0]) or_return
	fmt.printfln("  To use it: nuvia export android <project> --aab --key %s", c.words[0])
	return true
}

@(private = "file")
key_make :: proc(path: string) -> bool {
	if os.exists(path) { fmt.eprintfln("there is already something at %s, and a key is never written over another one", path); return false }
	if !password_known() {
		word, given := terminal_secret("a password for it, of 6 letters or more: ")
		if !given { fmt.eprintfln("it needs a password: write it when it is asked, in a terminal, or leave it in %s", KEY_PASS); return false }
		if again, _ := terminal_secret("the same one again: "); again != word { fmt.eprintln("they are not the same: no key has been made"); return false }
		os.set_env(KEY_PASS, word) // only for the programs that are started from here
	}
	if len(os.get_env(KEY_PASS, context.temp_allocator)) < 6 { fmt.eprintln("the password needs 6 letters or more"); return false }
	if dir := filepath.dir(path); dir != "" && !os.exists(dir) { os.make_directory_all(dir) }
	name := key_name_for(path)
	run_program("keytool", {java_tool("keytool"), "-genkeypair", "-keystore", path, "-storetype", "PKCS12", "-storepass:env", KEY_PASS,
		"-alias", name, "-keyalg", "RSA", "-keysize", "2048", "-validity", "10000", "-dname", fmt.tprintf("CN=%s", name)}) or_return
	fmt.printfln("the key '%s' is in %s", name, path)
	fmt.println("  Keep a copy of it and of its password, out of the project: without them there are no new versions of your games.")
	return true
}

// What a new key is called: as its file. Anybody can read it in the game, so it says nothing else.
key_name_for :: proc(path: string) -> string {
	name := strings.to_lower(filepath.stem(path), context.temp_allocator)
	sb := strings.builder_make(context.temp_allocator)
	for c in name { if c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '-' || c == '_' { strings.write_rune(&sb, c) } }
	return strings.builder_len(sb) == 0 ? "game" : strings.to_string(sb)
}

@(private = "file")
password_known :: proc() -> bool { return os.get_env(KEY_PASS, context.temp_allocator) != "" }

// new: if there is none, it is made.
@(private)
key_find :: proc(path, name: string, new: bool) -> (key: Key, ok: bool) {
	if path == "" { return key_for_trying() }
	if new && !os.exists(path) { key_make(path) or_return }
	key = {path, name, true}
	if !os.exists(path) || os.is_dir(path) { fmt.eprintfln("there is no key at %s: nuvia key <file> makes one", path); return }
	if !password_known() {
		word, given := terminal_secret(fmt.tprintf("the password of %s: ", path))
		if !given { fmt.eprintfln("the password of the key %s is needed: write it when it is asked, in a terminal, or leave it in %s", path, KEY_PASS); return }
		os.set_env(KEY_PASS, word)
	}
	list, ran, opened := run_program_says("keytool", {java_tool("keytool"), "-J-Duser.language=en", "-list", "-v", "-keystore", path, "-storepass:env", KEY_PASS})
	if !ran { return }
	if !opened {
		if strings.contains(list, "password was incorrect") { fmt.eprintfln("that is not the password of %s", path); return }
		line, _ := strings.split_lines_iterator(&list) // the rest is of no use to anybody
		fmt.eprintfln("%s cannot be used to sign: %s", path, line)
		return
	}
	names := key_names(list)
	switch {
	case len(names) == 0: fmt.eprintfln("%s has no key that can sign", path); return
	case name != "":
		for n in names { if strings.equal_fold(n, name) { key.name = n; return key, true } }
		fmt.eprintfln("%s has no key called '%s': it has %s", path, name, strings.join(names, ", ", context.temp_allocator))
		return
	case len(names) > 1:
		fmt.eprintfln("%s has more than one key: say which one with --key-name: %s", path, strings.join(names, ", ", context.temp_allocator))
		return
	}
	key.name = names[0]
	return key, true
}

// The names of the keys, in what `keytool -list -v` says. (In the temp allocator.)
key_names :: proc(list: string) -> []string {
	names := make([dynamic]string, context.temp_allocator)
	rest, last := list, ""
	for line in strings.split_lines_iterator(&rest) {
		l := strings.trim_space(line)
		if strings.has_prefix(l, "Alias name: ") { last = l[len("Alias name: "):] }
		if l == "Entry type: PrivateKeyEntry" && last != "" { append(&names, last); last = "" }
	}
	return names[:]
}

@(private = "file")
key_for_trying :: proc() -> (key: Key, ok: bool) {
	dir := fmt.tprintf("%s/.nuvia", engine.home_dir())
	key = {fmt.tprintf("%s/debug.keystore", dir), "nuviadebug", false}
	if os.exists(key.path) { return key, true }
	os.make_directory_all(dir)
	fmt.printfln("a key to sign the games that are being tried: %s", key.path)
	ok = run_program("keytool", {java_tool("keytool"), "-genkeypair", "-keystore", key.path, "-storepass", TRY_PASS, "-keypass", TRY_PASS,
		"-alias", key.name, "-keyalg", "RSA", "-keysize", "2048", "-validity", "10000", "-dname", "CN=Nuvia Debug,O=Nuvia"})
	return
}

@(private)
sign_apk :: proc(signer: string, key: Key, from, to: string) -> bool {
	pass := key.own ? "env:" + KEY_PASS : "pass:" + TRY_PASS
	return run_program("apksigner", {java_tool("java"), "-jar", signer, "sign", "--ks", key.path, "--ks-key-alias", key.name, "--ks-pass", pass, "--key-pass", pass,
		"--min-sdk-version", fmt.tprint(OLDEST_ANDROID), "--v4-signing-enabled", "false", "--alignment-preserved", "true", "--out", to, from})
}

@(private)
sign_aab :: proc(key: Key, from, to: string) -> bool {
	return run_program("jarsigner", {java_tool("jarsigner"), "-keystore", key.path, key.own ? "-storepass:env" : "-storepass", key.own ? KEY_PASS : TRY_PASS, "-signedjar", to, from, key.name})
}
