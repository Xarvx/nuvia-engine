package kscript

Expr :: union {
	^Lit, ^Ident_Expr, ^Self_Expr, ^Unary, ^Binary, ^Call, ^Member, ^Index_Expr,
	^Array_Lit, ^Dict_Lit, ^Ternary,
}

Lit :: struct { value: Value, line: int }
Ident_Expr :: struct { name: string, line: int }
Self_Expr :: struct { line: int }
Unary :: struct { op: Token_Kind, operand: Expr, line: int }
Binary :: struct { op: Token_Kind, left, right: Expr, line: int }
Call :: struct { callee: Expr, args: [dynamic]Expr, line: int }
Member :: struct { object: Expr, name: string, line: int }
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
	name:     string,
	type_name: string, // "" = untyped/inferred
	init:     Expr,    // may be nil
	is_const: bool,
	deferred: bool, // @ready: the initialiser runs when the node is ready (children exist), not when the script is attached
	exported: bool, // @export: the value can be set per node in the scene (inspector / .nscn)
	line:     int,
}
Assign :: struct { target: Expr, op: Token_Kind, value: Expr, line: int }
Expr_Stmt :: struct { expr: Expr, line: int }
If_Stmt :: struct {
	conds:  [dynamic]Expr,
	blocks: [dynamic]Block,
	else_:  Block,
	has_else: bool,
	line: int,
}
While_Stmt :: struct { cond: Expr, body: Block, line: int }
For_Stmt :: struct { var_name: string, iter: Expr, body: Block, line: int }
Return_Stmt :: struct { value: Expr, line: int }
Break_Stmt :: struct { line: int }
Continue_Stmt :: struct { line: int }
Pass_Stmt :: struct { line: int }
Match_Stmt :: struct {
	subject:  Expr,
	patterns: [dynamic]Expr, // nil pattern = wildcard `_`
	blocks:   [dynamic]Block,
	line: int,
}

Param :: struct { name: string, type_name: string, default: Expr }

Func_Decl :: struct {
	name:    string,
	params:  [dynamic]Param,
	ret_type: string,
	body:    Block,
	line:    int,
}

Signal_Decl :: struct { name: string, params: [dynamic]string }

// One .ks file == one class (like GDScript).
Script :: struct {
	path:     string,
	extends:  string, // native class or "" (defaults to Node)
	members:  [dynamic]^Var_Decl,
	signals:  [dynamic]Signal_Decl,
	funcs:    map[string]^Func_Decl,
}
