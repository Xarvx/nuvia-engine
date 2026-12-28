package kscript

import "core:fmt"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

Token_Kind :: enum u8 {
	EOF, Newline, Indent, Dedent,
	Ident, Int, Float, String,
	// keywords
	KW_Extends, KW_Var, KW_Const, KW_Func, KW_Signal, KW_If, KW_Elif, KW_Else,
	KW_While, KW_For, KW_In, KW_Return, KW_Break, KW_Continue, KW_Pass,
	KW_And, KW_Or, KW_Not, KW_True, KW_False, KW_Null, KW_Self, KW_Match,
	// punctuation
	LParen, RParen, LBracket, RBracket, LBrace, RBrace,
	Comma, Colon, Dot, Arrow, ColonAssign,
	Plus, Minus, Star, Slash, Percent, StarStar,
	Assign, PlusAssign, MinusAssign, StarAssign, SlashAssign, PercentAssign,
	Eq, Neq, Lt, Le, Gt, Ge,
	At, Dollar, // @annotation and $NodePath
}

// How each keyword and sign is written.
@(rodata)
TOKEN_SIGN := [Token_Kind]string{
	.EOF = "", .Newline = "", .Indent = "", .Dedent = "", .Ident = "", .Int = "", .Float = "", .String = "",
	.KW_Extends = "extends", .KW_Var = "var", .KW_Const = "const", .KW_Func = "func", .KW_Signal = "signal", .KW_If = "if",
	.KW_Elif = "elif", .KW_Else = "else", .KW_While = "while", .KW_For = "for", .KW_In = "in", .KW_Return = "return",
	.KW_Break = "break", .KW_Continue = "continue", .KW_Pass = "pass", .KW_And = "and", .KW_Or = "or", .KW_Not = "not",
	.KW_True = "true", .KW_False = "false", .KW_Null = "null", .KW_Self = "self", .KW_Match = "match",
	.LParen = "(", .RParen = ")", .LBracket = "[", .RBracket = "]", .LBrace = "{", .RBrace = "}",
	.Comma = ",", .Colon = ":", .Dot = ".", .Arrow = "->", .ColonAssign = ":=",
	.Plus = "+", .Minus = "-", .Star = "*", .Slash = "/", .Percent = "%", .StarStar = "**",
	.Assign = "=", .PlusAssign = "+=", .MinusAssign = "-=", .StarAssign = "*=", .SlashAssign = "/=", .PercentAssign = "%=",
	.Eq = "==", .Neq = "!=", .Lt = "<", .Le = "<=", .Gt = ">", .Ge = ">=", .At = "@", .Dollar = "$",
}

// What a token is for whoever reads an error message.
token_text :: proc(k: Token_Kind) -> string {
	#partial switch k {
	case .EOF:         return "the end of the file"
	case .Newline:     return "the end of the line"
	case .Indent:      return "extra indentation"
	case .Dedent:      return "less indentation"
	case .Ident:       return "a name"
	case .Int, .Float: return "a number"
	case .String:      return "a text"
	case .KW_Extends ..= .KW_Match: return fmt.tprintf("the keyword '%s'", TOKEN_SIGN[k])
	}
	return fmt.tprintf("'%s'", TOKEN_SIGN[k])
}

Token :: struct {
	kind: Token_Kind,
	text: string, // for Ident / String (already unescaped)
	i:    i64,
	f:    f64,
	line: int,
	at:   int, // an Ident: the byte of the text where it begins
}

keyword_kind :: proc(word: string) -> (Token_Kind, bool) {
	for k in Token_Kind.KW_Extends ..= Token_Kind.KW_Match { if TOKEN_SIGN[k] == word { return k, true } }
	return .EOF, false
}

// Could a script use it as the name of something? One word, and not one of the language.
is_name :: proc(s: string) -> bool {
	if s == "" || is_digit(s[0]) { return false }
	for i := 0; i < len(s); {
		w := name_char(s[i:])
		if w == 0 && !is_digit(s[i]) { return false }
		i += max(w, 1)
	}
	_, taken := keyword_kind(s)
	return !taken
}

// Splits the source in tokens. On error `err` is not empty and `line` says where. Texts are made with `allocator`.
tokenize :: proc(src: string, allocator := context.allocator) -> (tokens: [dynamic]Token, err: string, line: int) {
	context.allocator = allocator
	tokens = make([dynamic]Token, 0, len(src) / 4 + 8)
	indents := make([dynamic]int, context.temp_allocator)
	append(&indents, 0)
	Open :: struct { kind: Token_Kind, line: int }
	open := make([dynamic]Open, context.temp_allocator) // brackets waiting for theirs: line ends do not count inside

	i := 0
	line = 1
	at_line_start := true
	n := len(src)
	if strings.has_prefix(src, "\uFEFF") { i = 3 } // some editors put an invisible mark at the start of the file

	emit :: proc(t: ^[dynamic]Token, k: Token_Kind, line: int) { append(t, Token{kind = k, line = line}) }

	for i < n {
		if at_line_start && len(open) == 0 {
			col := 0
			j := i
			for j < n {
				size, width := blank(src[j:])
				if size == 0 { break }
				col += width
				j += size
			}
			// blank line or only a comment: it does not count
			if j >= n { break }
			if src[j] == '\n' || src[j] == '\r' || src[j] == '#' {
				for j < n && src[j] != '\n' { j += 1 }
				if j < n { j += 1 }
				line += 1
				i = j
				continue
			}
			i = j
			at_line_start = false
			top := indents[len(indents) - 1]
			if col > top {
				append(&indents, col)
				emit(&tokens, .Indent, line)
			} else if col < top {
				for col < indents[len(indents) - 1] {
					pop(&indents)
					emit(&tokens, .Dedent, line)
				}
				if col != indents[len(indents) - 1] { return tokens, fmt.aprintf("inconsistent indentation: this line is not in line with any of the blocks above%s", mixed_indent(src)), line }
			}
		}

		c := src[i]
		switch {
		case c == '\n':
			i += 1
			if len(open) == 0 {
				if len(tokens) > 0 && tokens[len(tokens) - 1].kind != .Newline { emit(&tokens, .Newline, line) }
				at_line_start = true
			}
			line += 1
		case c == '\r' || c == ' ' || c == '\t':
			i += 1
		case c == '#':
			for i < n && src[i] != '\n' { i += 1 }
		case c == '\\' && (strings.has_prefix(src[i + 1:], "\n") || strings.has_prefix(src[i + 1:], "\r\n")): // goes on in the next line
			i += src[i + 1] == '\r' ? 3 : 2
			line += 1
		case is_digit(c) || (c == '.' && i + 1 < n && is_digit(src[i + 1])):
			t, size, bad := read_number(src[i:])
			if bad != "" { return tokens, bad, line }
			t.line = line
			append(&tokens, t)
			i += size
		case c == '"' || c == '\'':
			text, size, bad := read_text(src[i:])
			if bad != "" { return tokens, bad, line }
			append(&tokens, Token{kind = .String, text = text, line = line})
			i += size
		case name_char(src[i:]) > 0:
			from := i
			for i < n { w := name_char(src[i:]); if w == 0 && !is_digit(src[i]) { break }; i += max(w, 1) }
			word := src[from:i]
			if k, found := keyword_kind(word); found { emit(&tokens, k, line) } else { append(&tokens, Token{kind = .Ident, text = strings.clone(word), line = line, at = from}) }
		case c >= 0x80:
			size, _ := blank(src[i:])
			if size == 0 { r, _ := utf8.decode_rune_in_string(src[i:]); return tokens, odd_char(r), line }
			i += size
		case strings.has_prefix(src[i:], "//"): return tokens, "comments begin with #, not with //. (To divide it is /: between two int it already gives an int)", line
		case strings.has_prefix(src[i:], "/*"): return tokens, "comments begin with #, in every line of them", line
		case (c == '+' || c == '-') && i + 1 < n && src[i + 1] == c && line_ends(src[i + 2:]):
			return tokens, fmt.aprintf("there is no '%c%c': write x %c= 1", c, c, c), line
		case:
			k, size := match_punct(src[i:])
			if size == 0 {
				switch {
				case strings.has_prefix(src[i:], "&&"): return tokens, "unexpected character '&': write 'and'", line
				case strings.has_prefix(src[i:], "||"): return tokens, "unexpected character '|': write 'or'", line
				case c == '!': return tokens, "unexpected character '!': write 'not'", line
				case c == ';': return tokens, "unexpected character ';': write one statement per line", line
				}
				return tokens, odd_char(rune(c)), line
			}
			#partial switch k {
			case .LParen, .LBracket, .LBrace: append(&open, Open{k, line})
			case .RParen, .RBracket, .RBrace:
				opener := k == .RParen ? Token_Kind.LParen : (k == .RBracket ? .LBracket : .LBrace)
				if len(open) == 0 { return tokens, fmt.aprintf("this '%s' closes nothing", TOKEN_SIGN[k]), line }
				o := pop(&open)
				if o.kind != opener { return tokens, fmt.aprintf("this '%s' cannot close the '%s' of line %d", TOKEN_SIGN[k], TOKEN_SIGN[o.kind], o.line), line }
			}
			i += size
			emit(&tokens, k, line)
		}
	}
	if len(open) > 0 { return tokens, fmt.aprintf("this '%s' is never closed", TOKEN_SIGN[open[len(open) - 1].kind]), open[len(open) - 1].line }

	if len(tokens) > 0 && tokens[len(tokens) - 1].kind != .Newline { emit(&tokens, .Newline, line) }
	for len(indents) > 1 { pop(&indents); emit(&tokens, .Dedent, line) }
	emit(&tokens, .EOF, line)
	return tokens, "", line
}

// Bytes of the blank that `s` starts with, and how many columns it takes; 0 bytes = it is not one. Text copied from a web page brings
// some that look like a space and are not, and some that cannot be seen at all.
@(private)
blank :: proc(s: string) -> (size, width: int) {
	switch s[0] {
	case ' ':  return 1, 1
	case '\t': return 1, 4
	case 0 ..< 0x80: return 0, 0
	}
	r, w := utf8.decode_rune_in_string(s)
	switch r {
	case '\u00A0', '\u2007', '\u202F': return w, 1
	case '\u3000': return w, 2
	case '\u00AD', '\u200B', '\u200E', '\u200F', '\u2060', '\uFEFF': return w, 0
	}
	return 0, 0
}

// Is there nothing else in this line but a ')' or a comment?
@(private = "file")
line_ends :: proc(s: string) -> bool {
	rest := strings.trim_left(s, " \t\r")
	return rest == "" || rest[0] == '\n' || rest[0] == '#' || rest[0] == ')'
}

@(private = "file")
odd_char :: proc(r: rune) -> string {
	switch r {
	case '“', '”', '„', '«', '»', '‘', '’', '´', '`': return strings.clone("these quotes come from a text editor: write plain \" or '")
	case '。': return strings.clone("'。' is a full stop of another keyboard: write '.'")
	case '、': return strings.clone("'、' is a comma of another keyboard: write ','")
	case '「', '」': return strings.clone("write plain \" around a text")
	case '\uFF01' ..= '\uFF5E': return fmt.aprintf("'%c' is the wide one of a Chinese or Japanese keyboard: write '%c'", r, r - 0xFEE0)
	case 0 ..< 0x20, 0x7F ..< 0xA0, utf8.RUNE_ERROR: return fmt.aprintf("there is something here that cannot be seen (U+%04X): write this line again, and save the file as UTF-8", int(r))
	}
	return fmt.aprintf("unexpected character '%c'", r)
}

// For what is wrong with the indentation: what they see in line may not be, with tabs in some lines and spaces in others.
@(private)
mixed_indent :: proc(src: string) -> string {
	tabs, spaces, num := 0, 0, 0
	text := src
	for line in strings.split_lines_iterator(&text) {
		num += 1
		if strings.trim_space(line) == "" { continue }
		if line[0] == '\t' && tabs == 0 { tabs = num }
		if line[0] == ' ' && spaces == 0 { spaces = num }
	}
	return tabs > 0 && spaces > 0 ? fmt.tprintf(". Line %d begins with a tab and line %d with spaces: use only one of the two", tabs, spaces) : ""
}

// 12, 1_000, 0xFF, 0b1010, 3.5, .5, 2e-3
@(private)
read_number :: proc(s: string) -> (t: Token, size: int, err: string) {
	i := 0
	base := u64(10)
	if len(s) > 1 && s[0] == '0' {
		switch s[1] {
		case 'x', 'X': base, i = 16, 2
		case 'b', 'B': base, i = 2, 2
		}
	}
	whole := true
	from := i
	for i < len(s) && (is_digit(s[i]) || s[i] == '_' || (base == 16 && is_hex(s[i]))) { i += 1 }
	if base == 10 {
		if i + 1 < len(s) && s[i] == '.' && is_digit(s[i + 1]) {
			whole = false
			i += 1
			for i < len(s) && (is_digit(s[i]) || s[i] == '_') { i += 1 }
		}
		if i < len(s) && (s[i] == 'e' || s[i] == 'E') {
			k := i + 1
			if k < len(s) && (s[k] == '+' || s[k] == '-') { k += 1 }
			if k < len(s) && is_digit(s[k]) {
				whole = false
				i = k
				for i < len(s) && is_digit(s[i]) { i += 1 }
			}
		}
	}
	if w := i < len(s) ? name_char(s[i:]) : 0; w > 0 || i == from {
		for i < len(s) { x := name_char(s[i:]); if x == 0 && !is_digit(s[i]) { break }; i += max(x, 1) }
		return {}, 0, fmt.aprintf("'%s' is not a number (names cannot start with a digit)", s[:i])
	}
	if !whole {
		text, _ := strings.remove_all(s[:i], "_", context.temp_allocator)
		v, ok := strconv.parse_f64(text)
		if !ok { return {}, 0, fmt.aprintf("'%s' is not a number", s[:i]) }
		return Token{kind = .Float, f = v}, i, ""
	}
	v: u64
	for k in from ..< i {
		if s[k] == '_' { continue }
		d := u64(hex_digit(s[k]))
		if d >= base { return {}, 0, fmt.aprintf("'%s' is not a number", s[:i]) }
		if v > (u64(max(i64)) - d) / base { return {}, 0, fmt.aprintf("%s is too big for an int", s[:i]) }
		v = v * base + d
	}
	return Token{kind = .Int, i = i64(v)}, i, ""
}

// "text" or 'text', with \n \t \r \0 \" \' \\ and \u00e1
@(private)
read_text :: proc(s: string) -> (text: string, size: int, err: string) {
	quote := s[0]
	i := 1
	sb := strings.builder_make()
	loop: for i < len(s) && s[i] != '\n' {
		c := s[i]
		i += 1
		if c == quote { return strings.to_string(sb), i, "" }
		if c != '\\' || i >= len(s) { strings.write_byte(&sb, c); continue }
		c = s[i]
		i += 1
		switch c {
		case 'n': strings.write_byte(&sb, '\n')
		case 't': strings.write_byte(&sb, '\t')
		case 'r': strings.write_byte(&sb, '\r')
		case '0': strings.write_byte(&sb, 0)
		case 'u':
			code := 0
			for k in 0 ..< 4 {
				if i + k >= len(s) || !is_hex(s[i + k]) { strings.builder_destroy(&sb); return "", 0, "\\u needs four hexadecimal digits, like \\u00e1" }
				code = code * 16 + hex_digit(s[i + k])
			}
			i += 4
			strings.write_rune(&sb, rune(code))
		case '\n': break loop
		case: strings.write_byte(&sb, c)
		}
	}
	strings.builder_destroy(&sb)
	return "", 0, fmt.aprintf("this text is never closed: there is no %c at its end", quote)
}

@(private)
match_punct :: proc(s: string) -> (Token_Kind, int) {
	if len(s) >= 2 {
		switch s[:2] {
		case "->": return .Arrow, 2
		case ":=": return .ColonAssign, 2
		case "**": return .StarStar, 2
		case "+=": return .PlusAssign, 2
		case "-=": return .MinusAssign, 2
		case "*=": return .StarAssign, 2
		case "/=": return .SlashAssign, 2
		case "%=": return .PercentAssign, 2
		case "==": return .Eq, 2
		case "!=": return .Neq, 2
		case "<=": return .Le, 2
		case ">=": return .Ge, 2
		}
	}
	switch s[0] {
	case '(': return .LParen, 1
	case ')': return .RParen, 1
	case '[': return .LBracket, 1
	case ']': return .RBracket, 1
	case '{': return .LBrace, 1
	case '}': return .RBrace, 1
	case ',': return .Comma, 1
	case ':': return .Colon, 1
	case '.': return .Dot, 1
	case '+': return .Plus, 1
	case '-': return .Minus, 1
	case '*': return .Star, 1
	case '/': return .Slash, 1
	case '%': return .Percent, 1
	case '=': return .Assign, 1
	case '<': return .Lt, 1
	case '>': return .Gt, 1
	case '@': return .At, 1
	case '$': return .Dollar, 1
	}
	return .EOF, 0
}

// Bytes of the letter (of any alphabet) or _ that `s` starts with; 0 = it is not one.
@(private)
name_char :: proc(s: string) -> int {
	c := s[0]
	if c < 0x80 { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' ? 1 : 0 }
	r, w := utf8.decode_rune_in_string(s)
	switch r {
	case utf8.RUNE_ERROR, '×', '÷', '\uFEFF', 0x2000 ..= 0x2BFF, 0x3000 ..= 0x3004, 0x3008 ..= 0x3030, 0xFF00 ..= 0xFF0F, 0xFF1A ..= 0xFF20: return 0 // signs and spaces
	case 0x80 ..= 0xBF: return r == 'ª' || r == 'º' || r == 'µ' ? w : 0
	}
	return w
}
@(private) hex_digit :: proc(c: u8) -> int { return is_digit(c) ? int(c - '0') : int(c | 0x20 - 'a') + 10 }
@(private) is_digit :: proc(c: u8) -> bool { return c >= '0' && c <= '9' }
@(private) is_hex   :: proc(c: u8) -> bool { return is_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F') }
