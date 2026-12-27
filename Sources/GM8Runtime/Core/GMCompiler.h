// FGplay GameMaker 8 runtime — GML 8 compiler (source → resolved AST).
#pragma once

#include <memory>
#include <string>
#include <vector>

#include "GMValue.h"

namespace gm8 {

class Game;
struct Ctx;
using BuiltinFn = Value (*)(Game& g, Ctx& ctx, const Value* args, int argc);

struct BuiltinFunction {
    const char* name;
    BuiltinFn fn;
    int minArgs;
    int maxArgs;  // -1 = variadic
};

enum class NK : uint8_t {
    // Expressions
    Const,
    Local,       // id = slot
    Arg,         // id = argument number
    ArgIndexed,  // argument[idx1]
    Field,       // self field or globalvar, id = symbol
    FieldOf,     // owner.symbol
    Global,      // global.symbol
    Builtin,     // builtin variable of self (or global builtin), id = builtin var id
    BuiltinOf,   // owner.builtin
    Unary,
    Binary,
    CallBuiltin,
    CallScript,  // id = script index
    CallUnknown, // unresolved function name in cv
    // Statements
    Block,
    Assign,
    ExprStmt,
    If,
    While,
    DoUntil,
    For,
    Repeat,
    With,
    Switch,
    Case,
    Default,
    Break,
    Continue,
    Exit,
    Return,
    GlobalvarDecl,
    Nop,
};

enum Op : uint8_t {
    OpNone,
    OpAdd, OpSub, OpMul, OpDiv, OpIntDiv, OpMod,
    OpAnd, OpOr, OpXor,
    OpBitAnd, OpBitOr, OpBitXor, OpShl, OpShr,
    OpEq, OpNe, OpLt, OpLe, OpGt, OpGe,
    OpNot, OpNeg, OpComplement, OpPlus,
    // assignment kinds
    OpAssign,
};

struct Node {
    NK k;
    uint8_t op = OpNone;
    int32_t id = 0;
    Value cv;
    Node* owner = nullptr;
    Node* idx1 = nullptr;
    Node* idx2 = nullptr;
    Node* a = nullptr;
    Node* b = nullptr;
    Node* c = nullptr;
    Node* d = nullptr;
    std::vector<Node*> list;
    const BuiltinFunction* fn = nullptr;
    int line = 0;
};

struct Code {
    std::string name;
    std::vector<std::unique_ptr<Node>> arena;
    Node* root = nullptr;
    int localCount = 0;
    bool ok = true;
    std::string error;
};

// Name tables the compiler resolves against.
class CompileEnv {
public:
    virtual ~CompileEnv() = default;
    virtual int symbol(const std::string& name) = 0;
    virtual int builtinVar(const std::string& name) = 0;  // -1 if none
    virtual bool constant(const std::string& name, Value& out) = 0;
    virtual const BuiltinFunction* function(const std::string& name) = 0;
    virtual int script(const std::string& name) = 0;  // -1 if none
};

std::unique_ptr<Code> compileGML(const std::string& source, const std::string& name, CompileEnv& env);

} // namespace gm8
