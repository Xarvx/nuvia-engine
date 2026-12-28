package engine

import "core:strings"

// How each language says that there is one of something, or several: the forms it has, with the names of Unicode's CLDR, and
// which of them a number takes. The rules are written as the .po files have them: that way there is only one of each, and the
// rule that a .po brings can be read too.

Plural_Rule :: struct {
	langs: string,
	forms: []string, // in the order of the rule
	rule:  string,   // of n, a whole number: which of the forms
	part:  string,   // the form of the numbers that are not whole, those below `below`; "" = other
	below: f64,
}

// A code with its country goes before the language alone. The last one is for everybody else.
@(private = "file", rodata)
PLURALS := [?]Plural_Rule{
	{" ja zh yue ko vi th id ms lo km my jv su bo dz ig yo wo ", {"other"}, "0", "", 0},
	{" pt-PT ", {"one", "other"}, "n != 1", "", 0},
	{" fr pt hy ff kab ", {"one", "other"}, "n > 1", "one", 2}, // un litre et demi: "1,5 litre"
	{" hi bn fa gu kn am zu as ", {"one", "other"}, "n > 1", "one", 1},
	{" pa ak ln mg nso ti wa si ", {"one", "other"}, "n > 1", "", 0},
	{" da ", {"one", "other"}, "n != 1", "one", 2},
	{" ru uk be ", {"one", "few", "many"}, "n%10==1 && n%100!=11 ? 0 : n%10>=2 && n%10<=4 && (n%100<12 || n%100>14) ? 1 : 2", "", 0},
	{" pl ", {"one", "few", "many"}, "n==1 ? 0 : n%10>=2 && n%10<=4 && (n%100<12 || n%100>14) ? 1 : 2", "", 0},
	{" cs sk ", {"one", "few", "other"}, "n==1 ? 0 : n>=2 && n<=4 ? 1 : 2", "many", 1e15},
	{" sr hr bs sh ", {"one", "few", "other"}, "n%10==1 && n%100!=11 ? 0 : n%10>=2 && n%10<=4 && (n%100<12 || n%100>14) ? 1 : 2", "", 0},
	{" sl hsb dsb ", {"one", "two", "few", "other"}, "n%100==1 ? 0 : n%100==2 ? 1 : n%100==3 || n%100==4 ? 2 : 3", "few", 1e15},
	{" lt ", {"one", "few", "other"}, "n%10==1 && (n%100<11 || n%100>19) ? 0 : n%10>=2 && (n%100<11 || n%100>19) ? 1 : 2", "many", 1e15},
	{" lv ", {"zero", "one", "other"}, "n%10==0 || (n%100>=11 && n%100<=19) ? 0 : n%10==1 && n%100!=11 ? 1 : 2", "", 0},
	{" ro mo ", {"one", "few", "other"}, "n==1 ? 0 : n==0 || (n%100>=1 && n%100<=19) ? 1 : 2", "few", 1e15},
	{" ar ", {"zero", "one", "two", "few", "many", "other"}, "n==0 ? 0 : n==1 ? 1 : n==2 ? 2 : n%100>=3 && n%100<=10 ? 3 : n%100>=11 ? 4 : 5", "", 0},
	{" he iw ", {"one", "two", "other"}, "n==1 ? 0 : n==2 ? 1 : 2", "one", 1},
	{" ga ", {"one", "two", "few", "many", "other"}, "n==1 ? 0 : n==2 ? 1 : n>=3 && n<=6 ? 2 : n>=7 && n<=10 ? 3 : 4", "", 0},
	{" gd ", {"one", "two", "few", "other"}, "n==1 || n==11 ? 0 : n==2 || n==12 ? 1 : n>=3 && n<=19 ? 2 : 3", "", 0},
	{" cy ", {"zero", "one", "two", "few", "many", "other"}, "n==0 ? 0 : n==1 ? 1 : n==2 ? 2 : n==3 ? 3 : n==6 ? 4 : 5", "", 0},
	{" mt ", {"one", "two", "few", "many", "other"}, "n==1 ? 0 : n==2 ? 1 : n==0 || (n%100>=3 && n%100<=10) ? 2 : n%100>=11 && n%100<=19 ? 3 : 4", "", 0},
	{" is mk ", {"one", "other"}, "n%10!=1 || n%100==11", "", 0},
	{" fil tl ceb ", {"one", "other"}, "n!=1 && n!=2 && n!=3 && (n%10==4 || n%10==6 || n%10==9)", "", 0},
	{"", {"one", "other"}, "n != 1", "", 0},
}

plural_rule :: proc(lang: string) -> ^Plural_Rule {
	find :: proc(lang: string) -> ^Plural_Rule {
		buf: [16]u8
		if lang == "" || len(lang) > len(buf) - 2 { return nil }
		buf[0], buf[len(lang) + 1] = ' ', ' '
		copy(buf[1:], lang)
		for &r in PLURALS { if strings.contains(r.langs, string(buf[:len(lang) + 2])) { return &r } }
		return nil
	}
	if r := find(lang); r != nil { return r }
	if dash := strings.index_byte(lang, '-'); dash > 0 { if r := find(lang[:dash]); r != nil { return r } }
	return &PLURALS[len(PLURALS) - 1]
}

// "one", "few", "many", "other"...: the form of that many in a language.
plural_category :: proc(lang: string, n: f64) -> string {
	r := plural_rule(lang)
	many := abs(n)
	if !(many < 1e15) { return "other" }
	whole := i64(many)
	if f64(whole) != many { return r.part != "" && many < r.below ? r.part : "other" }
	return r.forms[clamp(plural_index(r.rule, whole), 0, len(r.forms) - 1)]
}

// ---------------- the rules ----------------

@(private = "file")
Rule_Reader :: struct { src: string, at: int, n: i64, depth: int, bad: bool }

// What a rule says of n: the numbers, the parentheses and the signs of C. -1 = it is not a rule.
plural_index :: proc(rule: string, n: i64) -> int {
	r := Rule_Reader{src = rule, n = n}
	v := rule_either(&r)
	rule_take(&r, "")
	return r.bad || r.at < len(r.src) || v < 0 || v > 99 ? -1 : int(v)
}

@(private = "file")
rule_take :: proc(r: ^Rule_Reader, sign: string) -> bool {
	for r.at < len(r.src) && (r.src[r.at] == ' ' || r.src[r.at] == '\t') { r.at += 1 }
	if !strings.has_prefix(r.src[r.at:], sign) { return false }
	r.at += len(sign)
	return true
}

@(private = "file")
rule_either :: proc(r: ^Rule_Reader) -> i64 { // a ? b : c
	r.depth += 1
	defer r.depth -= 1
	if r.depth > 50 { r.bad = true }
	if r.bad { return 0 }
	v := rule_signs(r, 0)
	if !rule_take(r, "?") { return v }
	yes := rule_either(r)
	if !rule_take(r, ":") { r.bad = true; return 0 }
	no := rule_either(r)
	return v != 0 ? yes : no
}

@(private = "file")
rule_signs :: proc(r: ^Rule_Reader, level: int) -> i64 {
	@(static, rodata) SIGNS := [6][4]string{{"||", "", "", ""}, {"&&", "", "", ""}, {"==", "!=", "", ""}, {"<=", ">=", "<", ">"}, {"+", "-", "", ""}, {"*", "/", "%", ""}}
	if level == len(SIGNS) { return rule_value(r) }
	a := rule_signs(r, level + 1)
	next: for !r.bad {
		for sign in SIGNS[level] {
			if sign == "" || !rule_take(r, sign) { continue }
			b := rule_signs(r, level + 1)
			switch sign {
			case "||": a = i64(a != 0 || b != 0)
			case "&&": a = i64(a != 0 && b != 0)
			case "==": a = i64(a == b)
			case "!=": a = i64(a != b)
			case "<=": a = i64(a <= b)
			case ">=": a = i64(a >= b)
			case "<":  a = i64(a < b)
			case ">":  a = i64(a > b)
			case "+":  a += b
			case "-":  a -= b
			case "*":  a *= b
			case "/", "%":
				if b == 0 || b == -1 { r.bad = true; return 0 }
				a = sign == "/" ? a / b : a % b
			}
			continue next
		}
		break
	}
	return a
}

@(private = "file")
rule_value :: proc(r: ^Rule_Reader) -> (v: i64) {
	switch {
	case rule_take(r, "("):
		v = rule_either(r)
		if !rule_take(r, ")") { r.bad = true }
	case rule_take(r, "!"):
		r.depth += 1
		defer r.depth -= 1
		if r.depth > 50 { r.bad = true; return 0 }
		v = i64(rule_value(r) == 0)
	case rule_take(r, "n"): v = r.n
	case:
		from := r.at
		for r.at < len(r.src) && r.at - from < 15 && r.src[r.at] >= '0' && r.src[r.at] <= '9' { v = v * 10 + i64(r.src[r.at] - '0'); r.at += 1 }
		if r.at == from { r.bad = true }
	}
	return
}
