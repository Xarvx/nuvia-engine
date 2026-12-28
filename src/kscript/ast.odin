package kscript

import "core:time"

// The syntax tree. The parser builds it; resolve.odin then works out what every name is, once, so that running a script never
// has to look a variable up by its text.

Expr :: union {
	^Lit, ^Ident_Expr, ^Self_Expr, ^Unary, ^Binary, ^Compare, ^Call, ^Member, ^Index_Expr,
	^Array_Lit, ^Dict_Lit, ^Ternary,
}

Lit :: struct { value: Value, line: int }

// What a name turned out to be.
Name_Kind :: enum u8 {
	Other, // not of this script: a property or method of the node, or something global (looked up when it runs)
	Local, // variable or parameter of the function: `index` is its place in the frame
	Field, // variable, constant or signal of the script: `index` is its place in Script.fields
	Func,  // function of the script
}

Ident_Expr :: struct {
	name:   string,
	line:   int,
	kind:   Name_Kind,
	type:   Type, // Local: what it was declared to hold
	index:  int,
	fn:     ^Func_Decl,
	global: ^Global, // Other: found in the globals the first time, and kept
	lacks:  string,  // Other: class of a node known to have no such property (so the global is the right one)
	at:     int,     // the byte of the text where it begins; 0 = it is not written there. The same in all that have a name
}
Self_Expr :: struct { line: int }
Unary :: struct { op: Token_Kind, operand: Expr, line: int }
Binary :: struct { op: Token_Kind, left, right: Expr, line: int }
Compare :: struct { items: [dynamic]Expr, ops: [dynamic]Token_Kind, line: int } // a < b <= c: every item is worked out once

Call_Kind :: enum u8 {
	Value,  // whatever the expression gives must be callable
	Own,    // function of this script: fn
	Name,   // print(...), get_node(...): a global function or a method of the node
	Method, // object.name(...)
}
Call :: struct { callee: Expr, args: [dynamic]Expr, line: int, kind: Call_Kind, fn: ^Func_Decl }

Member :: struct {
	object: Expr,
	name:   string,
	line:   int,
	method: Method, // of the ones lists, texts and vectors have
	own:    bool,   // self.x where x is a field of this script: `index`
	// what the last script it was asked to has under that name (most lines always meet the same one)
	seen:   ^Script,
	index:  int, // field, or -1
	fn:     ^Func_Decl,
	at:     int,
}
Index_Expr :: struct { object, index: Expr, line: int }
Array_Lit :: struct { items: [dynamic]Expr, line: int }
Dict_Lit :: struct { keys, values: [dynamic]Expr, line: int }
Ternary :: struct { cond, then_, else_: Expr, line: int } // `a if c else b`

Stmt :: union {
	^Var_Decl, ^Assign, ^Expr_Stmt, ^If_Stmt, ^While_Stmt, ^For_Stmt,
	^Return_Stmt, ^Break_Stmt, ^Continue_Stmt, ^Pass_Stmt, ^Match_Stmt,
}

Block :: [dynamic]Stmt

Var_Decl :: struct {
	name:      string,
	type_name: string, // "" = holds anything
	type:      Type,
	init:      Expr,   // may be nil
	is_const:  bool,
	deferred:  bool, // @ready: the initialiser runs when the node is ready (children exist), not when the script is attached
	exported:  bool, // @export: the value can be set per node in the scene (inspector / .nscn)
	index:     int,  // its place: in the frame (inside a function) or in Script.fields
	line, at:  int,
}
Assign :: struct { target: Expr, op: Token_Kind, value: Expr, line: int } // op: .Assign, or the operator of += -= *= /= %=
Expr_Stmt :: struct { expr: Expr, line: int }
If_Stmt :: struct {
	conds:    [dynamic]Expr,
	blocks:   [dynamic]Block,
	else_:    Block,
	has_else: bool,
	line:     int,
}
While_Stmt :: struct { cond: Expr, body: Block, line: int }
For_Stmt :: struct {
	var_name: string,
	iter:     Expr,
	body:     Block,
	index:    int,   // place of the variable in the frame
	range:    ^Call, // `for i in range(...)`: counts without making the list
	line, at: int,
}
Return_Stmt :: struct { value: Expr, line: int }
Break_Stmt :: struct { line: int }
Continue_Stmt :: struct { line: int }
Pass_Stmt :: struct { line: int }
Match_Arm :: struct { patterns: [dynamic]Expr, any: bool, block: Block } // any = `_`
Match_Stmt :: struct { subject: Expr, arms: [dynamic]Match_Arm, line: int }

Param :: struct { name: string, type_name: string, type: Type, default: Expr, at: int }

// A variable of a function, for the debugger: which place it uses and between which lines it exists.
Local_Info :: struct { name, type_name: string, index: int, from, to: int }

Func_Decl :: struct {
	name:     string,
	params:   [dynamic]Param,
	required: int, // parameters without a default value (they come first)
	ret_type: string,
	ret:      Type,
	body:     Block,
	line, at: int,
	script:   ^Script,
	slots:    int, // places its variables need
	plain:    bool, // no declared types nor values of their own in its parameters: they need nothing done
	endless:  int,  // times it did not end, one after another (interp.odin: too_far)
	endless_at: time.Tick,
	locals:   [dynamic]Local_Info,
}

Signal_Decl :: struct { name: string, params: [dynamic]string, line, at: int }

Field_Info :: struct {
	name, type_name: string,
	type:            Type,
	is_const:        bool,
	decl:            ^Var_Decl, // nil = a signal
	line, at:        int,
}

// One .ks file == one class (like GDScript).
Script :: struct {
	path:    string,
	hash:    u64,    // of its text: the same file again is the same script
	extends: string, // native class or "" (defaults to Node)
	members: [dynamic]^Var_Decl,
	signals: [dynamic]Signal_Decl,
	funcs:   map[string]^Func_Decl,
	order:   [dynamic]^Func_Decl, // the same functions, as written
	fields:  [dynamic]Field_Info, // signals and variables: an Instance has one value for each
	lookup:  map[string]int,      // name -> place in `fields`
}
