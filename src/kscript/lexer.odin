package kscript

import "core:strings"
import "core:strconv"
import "core:fmt"

Token_Kind :: enum {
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

Token :: struct {
	kind: Token_Kind,
	text: string, // for Ident / String (already unescaped)
	i:    i64,
	f:    f64,
	line: int,
}

keyword_kind :: proc(word: string) -> (Token_Kind, bool) {
	switch word {
	case "extends":  return .KW_Extends, true
	case "var":      return .KW_Var, true
	case "const":    return .KW_Const, true
	case "func":     return .KW_Func, true
	case "signal":   return .KW_Signal, true
	case "if":       return .KW_If, true
	case "elif":     return .KW_Elif, true
	case "else":     return .KW_Else, true
	case "while":    return .KW_While, true
	case "for":      return .KW_For, true
	case "in":       return .KW_In, true
	case "return":   return .KW_Return, true
	case "break":    return .KW_Break, true
	case "continue": return .KW_Continue, true
	case "pass":     return .KW_Pass, true
	case "and":      return .KW_And, true
	case "or":       return .KW_Or, true
	case "not":      return .KW_Not, true
	case "true":     return .KW_True, true
	case "false":    return .KW_False, true
	case "null":     return .KW_Null, true
	case "self":     return .KW_Self, true
	case "match":    return .KW_Match, true
	}
	return .EOF, false
}

// Tokenize source. On error returns ok=false and a message.
tokenize :: proc(src: string, allocator := context.allocator) -> (tokens: [dynamic]Token, err: string, ok: bool) {
	context.allocator = allocator
	tokens = make([dynamic]Token)
	indents := make([dynamic]int)
	append(&indents, 0)
	defer delete(indents)

	i := 0
	line := 1
	depth := 0 // bracket depth: newlines ignored when > 0
	at_line_start := true
	n := len(src)

	emit :: proc(t: ^[dynamic]Token, k: Token_Kind, line: int) {
		append(t, Token{kind = k, line = line})
	}

	for i < n {
		if at_line_start && depth == 0 {
			// measure indentation
			col := 0
			j := i
			for j < n && (src[j] == ' ' || src[j] == '\t') {
				col += src[j] == '\t' ? 4 : 1
				j += 1
			}
			// blank line or comment-only line: skip entirely
			if j >= n { i = j; break }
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
				if col != indents[len(indents) - 1] {
					return tokens, fmt.aprintf("line %d: inconsistent indentation", line), false
				}
			}
		}

		c := src[i]
		switch {
		case c == '\n':
			i += 1
			if depth == 0 {
				if len(tokens) > 0 && tokens[len(tokens) - 1].kind != .Newline {
					emit(&tokens, .Newline, line)
				}
				at_line_start = true
			}
			line += 1
		case c == '\r' || c == ' ' || c == '\t':
			i += 1
		case c == '#':
			for i < n && src[i] != '\n' { i += 1 }
		case c == '\\' && i + 1 < n && src[i + 1] == '\n':
			i += 2; line += 1
		case is_alpha(c):
			s := i
			for i < n && (is_alpha(src[i]) || is_digit(src[i])) { i += 1 }
			word := src[s:i]
			if k, found := keyword_kind(word); found {
				emit(&tokens, k, line)
			} else {
				append(&tokens, Token{kind = .Ident, text = strings.clone(word), line = line})
			}
		case is_digit(c) || (c == '.' && i + 1 < n && is_digit(src[i + 1])):
			s := i
			is_float := false
			if c == '0' && i + 1 < n && (src[i + 1] == 'x' || src[i + 1] == 'X') {
				i += 2
				for i < n && is_hex(src[i]) { i += 1 }
				v, _ := strconv.parse_i64(src[s:i])
				append(&tokens, Token{kind = .Int, i = v, line = line})
				continue
			}
			for i < n && (is_digit(src[i]) || src[i] == '_') { i += 1 }
			if i < n && src[i] == '.' && i + 1 < n && is_digit(src[i + 1]) {
				is_float = true
				i += 1
				for i < n && (is_digit(src[i]) || src[i] == '_') { i += 1 }
			}
			if i < n && (src[i] == 'e' || src[i] == 'E') {
				k := i + 1
				if k < n && (src[k] == '+' || src[k] == '-') { k += 1 }
				if k < n && is_digit(src[k]) {
					is_float = true
					i = k
					for i < n && is_digit(src[i]) { i += 1 }
				}
			}
			text, _ := strings.remove_all(src[s:i], "_", context.temp_allocator)
			if is_float {
				v, _ := strconv.parse_f64(text)
				append(&tokens, Token{kind = .Float, f = v, line = line})
			} else {
				v, _ := strconv.parse_i64(text)
				append(&tokens, Token{kind = .Int, i = v, line = line})
			}
		case c == '"' || c == '\'':
			q := c
			i += 1
			sb := strings.builder_make()
			closed := false
			for i < n {
				ch := src[i]
				if ch == q { i += 1; closed = true; break }
				if ch == '\n' { break }
				if ch == '\\' && i + 1 < n {
					i += 1
					switch src[i] {
					case 'n': strings.write_byte(&sb, '\n')
					case 't': strings.write_byte(&sb, '\t')
					case 'r': strings.write_byte(&sb, '\r')
					case '0': strings.write_byte(&sb, 0)
					case: strings.write_byte(&sb, src[i])
					}
					i += 1
					continue
				}
				strings.write_byte(&sb, ch)
				i += 1
			}
			if !closed { return tokens, fmt.aprintf("line %d: unterminated string", line), false }
			append(&tokens, Token{kind = .String, text = strings.to_string(sb), line = line})
		case:
			k, len_ := match_punct(src[i:])
			if len_ == 0 {
				return tokens, fmt.aprintf("line %d: unexpected character '%c'", line, c), false
			}
			#partial switch k {
			case .LParen, .LBracket, .LBrace: depth += 1
			case .RParen, .RBracket, .RBrace: depth = max(0, depth - 1)
			}
			i += len_
			emit(&tokens, k, line)
		}
	}

	if len(tokens) > 0 && tokens[len(tokens) - 1].kind != .Newline { emit(&tokens, .Newline, line) }
	for len(indents) > 1 { pop(&indents); emit(&tokens, .Dedent, line) }
	emit(&tokens, .EOF, line)
	return tokens, "", true
}

@(private)
match_punct :: proc(s: string) -> (Token_Kind, int) {
	two :: proc(s: string, a: string) -> bool { return len(s) >= 2 && s[:2] == a }
	switch {
	case two(s, "->"): return .Arrow, 2
	case two(s, ":="): return .ColonAssign, 2
	case two(s, "**"): return .StarStar, 2
	case two(s, "+="): return .PlusAssign, 2
	case two(s, "-="): return .MinusAssign, 2
	case two(s, "*="): return .StarAssign, 2
	case two(s, "/="): return .SlashAssign, 2
	case two(s, "%="): return .PercentAssign, 2
	case two(s, "=="): return .Eq, 2
	case two(s, "!="): return .Neq, 2
	case two(s, "<="): return .Le, 2
	case two(s, ">="): return .Ge, 2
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

@(private) is_alpha :: proc(c: u8) -> bool { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c >= 0x80 }
@(private) is_digit :: proc(c: u8) -> bool { return c >= '0' && c <= '9' }
@(private) is_hex   :: proc(c: u8) -> bool { return is_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F') }
