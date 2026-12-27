// FGplay GameMaker 8 runtime — GML 8 lexer, parser and name resolution.
#include "GMCompiler.h"

#include <cctype>
#include <cstdlib>
#include <stdexcept>
#include <unordered_map>
#include <unordered_set>

namespace gm8 {

namespace {

enum class TT : uint8_t { End, Ident, Real, String, Punct, Keyword };

struct Tok {
    TT t;
    std::string s;
    double num = 0;
    int line = 0;
};

struct ParseError : std::runtime_error {
    explicit ParseError(const std::string& m) : std::runtime_error(m) {}
};

const std::unordered_set<std::string>& keywords() {
    static const std::unordered_set<std::string> k = {
        "var", "globalvar", "if", "then", "else", "while", "do", "until", "for", "repeat", "with",
        "switch", "case", "default", "break", "continue", "exit", "return", "begin", "end",
        "and", "or", "xor", "not", "div", "mod"};
    return k;
}

std::vector<Tok> lex(const std::string& src) {
    std::vector<Tok> out;
    size_t i = 0, n = src.size();
    int line = 1;
    static const char* const puncts[] = {":=", "==", "!=", "<>", "<=", ">=", "&&", "||", "^^", "<<", ">>",
                                         "+=", "-=", "*=", "/=", "&=", "|=", "^="};
    while (i < n) {
        unsigned char c = static_cast<unsigned char>(src[i]);
        if (c == '\n') { ++line; ++i; continue; }
        if (std::isspace(c)) { ++i; continue; }
        if (c == '/' && i + 1 < n && src[i + 1] == '/') {
            while (i < n && src[i] != '\n') ++i;
            continue;
        }
        if (c == '/' && i + 1 < n && src[i + 1] == '*') {
            i += 2;
            while (i + 1 < n && !(src[i] == '*' && src[i + 1] == '/')) {
                if (src[i] == '\n') ++line;
                ++i;
            }
            i = (i + 2 <= n) ? i + 2 : n;
            continue;
        }
        if (std::isalpha(c) || c == '_') {
            size_t s = i;
            while (i < n && (std::isalnum(static_cast<unsigned char>(src[i])) || src[i] == '_')) ++i;
            Tok t;
            t.s = src.substr(s, i - s);
            t.t = keywords().count(t.s) ? TT::Keyword : TT::Ident;
            t.line = line;
            out.push_back(std::move(t));
            continue;
        }
        if (std::isdigit(c) || (c == '.' && i + 1 < n && std::isdigit(static_cast<unsigned char>(src[i + 1])))) {
            size_t s = i;
            while (i < n && (std::isdigit(static_cast<unsigned char>(src[i])) || src[i] == '.')) ++i;
            Tok t;
            t.t = TT::Real;
            std::string num = src.substr(s, i - s);
            // GM8 ignores any second decimal point.
            size_t dot = num.find('.');
            if (dot != std::string::npos) {
                size_t second = num.find('.', dot + 1);
                if (second != std::string::npos) num = num.substr(0, second);
            }
            t.num = std::strtod(num.c_str(), nullptr);
            t.line = line;
            out.push_back(std::move(t));
            continue;
        }
        if (c == '$') {
            size_t s = ++i;
            while (i < n && std::isxdigit(static_cast<unsigned char>(src[i]))) ++i;
            Tok t;
            t.t = TT::Real;
            t.num = s == i ? 0.0 : static_cast<double>(std::strtoull(src.substr(s, i - s).c_str(), nullptr, 16));
            t.line = line;
            out.push_back(std::move(t));
            continue;
        }
        if (c == '"' || c == '\'') {
            size_t s = ++i;
            while (i < n && static_cast<unsigned char>(src[i]) != c) {
                if (src[i] == '\n') ++line;
                ++i;
            }
            Tok t;
            t.t = TT::String;
            t.s = src.substr(s, i - s);
            t.line = line;
            out.push_back(std::move(t));
            if (i < n) ++i;
            continue;
        }
        bool matched = false;
        for (const char* p : puncts) {
            if (src.compare(i, 2, p) == 0) {
                out.push_back(Tok{TT::Punct, p, 0, line});
                i += 2;
                matched = true;
                break;
            }
        }
        if (matched) continue;
        if (std::strchr("+-*/&|^~!<>=()[]{},;:.", c)) {
            out.push_back(Tok{TT::Punct, std::string(1, static_cast<char>(c)), 0, line});
            ++i;
            continue;
        }
        ++i;  // unknown character: GM8 would refuse to compile; skip it.
    }
    out.push_back(Tok{TT::End, "", 0, line});
    return out;
}

class Parser {
public:
    Parser(std::vector<Tok> toks, Code& code, CompileEnv& env) : toks_(std::move(toks)), code_(code), env_(env) {
        // GM8 scopes `var` declarations to the whole code block.
        for (size_t k = 0; k + 1 < toks_.size(); ++k) {
            if (toks_[k].t == TT::Keyword && toks_[k].s == "var") {
                size_t j = k + 1;
                while (j < toks_.size() && toks_[j].t == TT::Ident) {
                    if (!locals_.count(toks_[j].s)) {
                        int slot = static_cast<int>(locals_.size());
                        locals_[toks_[j].s] = slot;
                    }
                    if (j + 1 < toks_.size() && toks_[j + 1].t == TT::Punct && toks_[j + 1].s == ",") j += 2;
                    else break;
                }
            }
        }
    }

    Node* program() {
        Node* block = make(NK::Block);
        while (peek().t != TT::End) block->list.push_back(statement());
        code_.localCount = static_cast<int>(locals_.size());
        return block;
    }

private:
    const Tok& peek(size_t o = 0) const { return toks_[std::min(p_ + o, toks_.size() - 1)]; }
    const Tok& next() {
        const Tok& t = toks_[p_];
        if (p_ + 1 < toks_.size()) ++p_;
        return t;
    }
    bool isP(const char* s, size_t o = 0) const { return peek(o).t == TT::Punct && peek(o).s == s; }
    bool isK(const char* s, size_t o = 0) const { return peek(o).t == TT::Keyword && peek(o).s == s; }
    bool acceptP(const char* s) {
        if (isP(s)) { next(); return true; }
        return false;
    }
    bool acceptK(const char* s) {
        if (isK(s)) { next(); return true; }
        return false;
    }
    void expectP(const char* s) {
        if (!acceptP(s)) fail(std::string("se esperaba '") + s + "'");
    }
    [[noreturn]] void fail(const std::string& m) {
        throw ParseError("línea " + std::to_string(peek().line) + ": " + m + " (cerca de '" + peek().s + "')");
    }

    Node* make(NK k) {
        auto n = std::make_unique<Node>();
        n->k = k;
        n->line = peek().line;
        Node* raw = n.get();
        code_.arena.push_back(std::move(n));
        return raw;
    }
    Node* makeConst(Value v) {
        Node* n = make(NK::Const);
        n->cv = std::move(v);
        return n;
    }

    void optSemi() { while (acceptP(";")) {} }

    Node* statement() {
        if (acceptP(";")) return make(NK::Nop);
        if (isP("{") || isK("begin")) {
            next();
            Node* b = make(NK::Block);
            while (!isP("}") && !isK("end")) {
                if (peek().t == TT::End) fail("bloque sin cerrar");
                b->list.push_back(statement());
            }
            next();
            return b;
        }
        if (peek().t == TT::Keyword) {
            const std::string kw = peek().s;
            if (kw == "var") {
                next();
                while (peek().t == TT::Ident) {
                    next();
                    if (!acceptP(",")) break;
                }
                optSemi();
                return make(NK::Nop);
            }
            if (kw == "globalvar") {
                next();
                Node* g = make(NK::GlobalvarDecl);
                while (peek().t == TT::Ident) {
                    Node* s = make(NK::Const);
                    s->id = env_.symbol(next().s);
                    g->list.push_back(s);
                    if (!acceptP(",")) break;
                }
                optSemi();
                return g;
            }
            if (kw == "if") {
                next();
                Node* n = make(NK::If);
                n->a = expression();
                acceptK("then");
                n->b = statement();
                optSemi();
                if (acceptK("else")) n->c = statement();
                return n;
            }
            if (kw == "while") {
                next();
                Node* n = make(NK::While);
                n->a = expression();
                acceptK("do");
                n->b = statement();
                return n;
            }
            if (kw == "do") {
                next();
                Node* n = make(NK::DoUntil);
                n->b = statement();
                optSemi();
                if (!acceptK("until")) fail("se esperaba 'until'");
                n->a = expression();
                optSemi();
                return n;
            }
            if (kw == "for") {
                next();
                expectP("(");
                Node* n = make(NK::For);
                n->c = isP(";") ? make(NK::Nop) : simpleStatement();
                optSemi();
                n->a = isP(";") ? makeConst(Value(1.0)) : expression();
                optSemi();
                n->d = isP(")") ? make(NK::Nop) : simpleStatement();
                optSemi();
                expectP(")");
                n->b = statement();
                return n;
            }
            if (kw == "repeat") {
                next();
                Node* n = make(NK::Repeat);
                n->a = expression();
                n->b = statement();
                return n;
            }
            if (kw == "with") {
                next();
                Node* n = make(NK::With);
                n->a = expression();
                acceptK("do");
                n->b = statement();
                return n;
            }
            if (kw == "switch") {
                next();
                Node* n = make(NK::Switch);
                n->a = expression();
                if (!acceptP("{") && !acceptK("begin")) fail("se esperaba '{' tras switch");
                while (!isP("}") && !isK("end")) {
                    if (peek().t == TT::End) fail("switch sin cerrar");
                    if (acceptK("case")) {
                        Node* c = make(NK::Case);
                        c->a = expression();
                        if (!acceptP(":")) fail("se esperaba ':'");
                        n->list.push_back(c);
                    } else if (acceptK("default")) {
                        Node* c = make(NK::Default);
                        if (!acceptP(":")) fail("se esperaba ':'");
                        n->list.push_back(c);
                    } else {
                        n->list.push_back(statement());
                    }
                }
                next();
                return n;
            }
            if (kw == "break") { next(); optSemi(); return make(NK::Break); }
            if (kw == "continue") { next(); optSemi(); return make(NK::Continue); }
            if (kw == "exit") { next(); optSemi(); return make(NK::Exit); }
            if (kw == "return") {
                next();
                Node* n = make(NK::Return);
                n->a = expression();
                optSemi();
                return n;
            }
        }
        Node* s = simpleStatement();
        optSemi();
        return s;
    }

    static bool isLValue(const Node* n) {
        switch (n->k) {
        case NK::Local: case NK::Arg: case NK::ArgIndexed: case NK::Field: case NK::FieldOf:
        case NK::Global: case NK::Builtin: case NK::BuiltinOf:
            return true;
        default:
            return false;
        }
    }

    Node* simpleStatement() {
        int line = peek().line;
        Node* lhs = postfix();
        static const char* const assigns[] = {"=", ":=", "+=", "-=", "*=", "/=", "&=", "|=", "^="};
        static const uint8_t ops[] = {OpAssign, OpAssign, OpAdd, OpSub, OpMul, OpDiv, OpBitAnd, OpBitOr, OpBitXor};
        for (size_t k = 0; k < sizeof(ops); ++k) {
            if (isP(assigns[k])) {
                next();
                if (!isLValue(lhs)) fail("asignación a algo que no es una variable");
                Node* n = make(NK::Assign);
                n->line = line;
                n->op = ops[k];
                n->a = lhs;
                n->b = expression();
                return n;
            }
        }
        if (lhs->k == NK::CallBuiltin || lhs->k == NK::CallScript || lhs->k == NK::CallUnknown) {
            Node* n = make(NK::ExprStmt);
            n->line = line;
            n->a = lhs;
            return n;
        }
        fail("sentencia no válida");
    }

    // Precedence (low → high): && || ^^ | comparisons | & | ^ | << >> | + - | * / div mod | unary
    Node* expression() { return boolean(); }

    Node* binary(uint8_t op, Node* l, Node* r) {
        Node* n = make(NK::Binary);
        n->op = op;
        n->a = l;
        n->b = r;
        return n;
    }

    Node* boolean() {
        Node* l = comparison();
        while (true) {
            uint8_t op = OpNone;
            if (isP("&&") || isK("and")) op = OpAnd;
            else if (isP("||") || isK("or")) op = OpOr;
            else if (isP("^^") || isK("xor")) op = OpXor;
            if (op == OpNone) return l;
            next();
            l = binary(op, l, comparison());
        }
    }

    Node* comparison() {
        Node* l = bitwise();
        while (true) {
            uint8_t op = OpNone;
            if (isP("=") || isP("==")) op = OpEq;
            else if (isP("!=") || isP("<>")) op = OpNe;
            else if (isP("<")) op = OpLt;
            else if (isP("<=")) op = OpLe;
            else if (isP(">")) op = OpGt;
            else if (isP(">=")) op = OpGe;
            if (op == OpNone) return l;
            next();
            l = binary(op, l, bitwise());
        }
    }

    Node* bitwise() {
        Node* l = shift();
        while (true) {
            uint8_t op = OpNone;
            if (isP("&")) op = OpBitAnd;
            else if (isP("|")) op = OpBitOr;
            else if (isP("^")) op = OpBitXor;
            if (op == OpNone) return l;
            next();
            l = binary(op, l, shift());
        }
    }

    Node* shift() {
        Node* l = additive();
        while (true) {
            uint8_t op = OpNone;
            if (isP("<<")) op = OpShl;
            else if (isP(">>")) op = OpShr;
            if (op == OpNone) return l;
            next();
            l = binary(op, l, additive());
        }
    }

    Node* additive() {
        Node* l = multiplicative();
        while (true) {
            uint8_t op = OpNone;
            if (isP("+")) op = OpAdd;
            else if (isP("-")) op = OpSub;
            if (op == OpNone) return l;
            next();
            l = binary(op, l, multiplicative());
        }
    }

    Node* multiplicative() {
        Node* l = unary();
        while (true) {
            uint8_t op = OpNone;
            if (isP("*")) op = OpMul;
            else if (isP("/")) op = OpDiv;
            else if (isK("div")) op = OpIntDiv;
            else if (isK("mod")) op = OpMod;
            if (op == OpNone) return l;
            next();
            l = binary(op, l, unary());
        }
    }

    Node* unary() {
        uint8_t op = OpNone;
        if (isP("!") || isK("not")) op = OpNot;
        else if (isP("-")) op = OpNeg;
        else if (isP("~")) op = OpComplement;
        else if (isP("+")) op = OpPlus;
        if (op == OpNone) return postfix();
        next();
        Node* child = unary();
        if (child->k == NK::Const && child->cv.isReal()) {
            double v = child->cv.real();
            if (op == OpNeg) return makeConst(Value(-v));
            if (op == OpPlus) return child;
        }
        Node* n = make(NK::Unary);
        n->op = op;
        n->a = child;
        return n;
    }

    void indices(Node* n) {
        if (acceptP("[")) {
            n->idx1 = expression();
            if (acceptP(",")) n->idx2 = expression();
            expectP("]");
        }
    }

    Node* postfix() {
        Node* n = primary();
        while (true) {
            if (isP(".") && peek(1).t == TT::Ident) {
                next();
                std::string name = next().s;
                int bv = env_.builtinVar(name);
                Node* m;
                bool ownerIsGlobal = n->k == NK::Const && n->cv.isReal() && n->cv.real() == -5.0;
                if (bv >= 0) {
                    m = make(ownerIsGlobal ? NK::Builtin : NK::BuiltinOf);
                    m->id = bv;
                } else if (ownerIsGlobal) {
                    m = make(NK::Global);
                    m->id = env_.symbol(name);
                } else {
                    m = make(NK::FieldOf);
                    m->id = env_.symbol(name);
                }
                if (m->k == NK::BuiltinOf || m->k == NK::FieldOf) m->owner = n;
                indices(m);
                n = m;
                continue;
            }
            return n;
        }
    }

    Node* primary() {
        const Tok& t = peek();
        if (t.t == TT::Real) { next(); return makeConst(Value(t.num)); }
        if (t.t == TT::String) { next(); return makeConst(Value(t.s)); }
        if (acceptP("(")) {
            Node* e = expression();
            expectP(")");
            return e;
        }
        if (t.t != TT::Ident) fail("se esperaba una expresión");
        std::string name = next().s;
        if (acceptP("(")) {
            std::vector<Node*> args;
            if (!isP(")")) {
                while (true) {
                    args.push_back(expression());
                    if (!acceptP(",")) break;
                    if (isP(")")) break;  // GM8 accepts a trailing comma: f(a, b,)
                }
            }
            expectP(")");
            if (const BuiltinFunction* f = env_.function(name)) {
                Node* c = make(NK::CallBuiltin);
                c->fn = f;
                c->list = std::move(args);
                return c;
            }
            int sc = env_.script(name);
            Node* c = make(sc >= 0 ? NK::CallScript : NK::CallUnknown);
            c->id = sc;
            c->cv = Value(name);
            c->list = std::move(args);
            return c;
        }
        if (name == "argument" && isP("[")) {
            Node* n = make(NK::ArgIndexed);
            next();
            n->idx1 = expression();
            expectP("]");
            return n;
        }
        if (name == "argument") {  // the bare array name reads and writes argument[0]
            Node* n = make(NK::Arg);
            n->id = 0;
            return n;
        }
        if (name.size() > 8 && name.compare(0, 8, "argument") == 0) {
            bool digits = true;
            for (size_t k = 8; k < name.size(); ++k) digits = digits && std::isdigit(static_cast<unsigned char>(name[k]));
            if (digits) {
                int num = std::atoi(name.c_str() + 8);
                if (num >= 0 && num < 16) {
                    Node* n = make(NK::Arg);
                    n->id = num;
                    return n;
                }
            }
        }
        auto loc = locals_.find(name);
        if (loc != locals_.end()) {
            Node* n = make(NK::Local);
            n->id = loc->second;
            indices(n);
            return n;
        }
        int bv = env_.builtinVar(name);
        if (bv >= 0) {
            Node* n = make(NK::Builtin);
            n->id = bv;
            indices(n);
            return n;
        }
        Value cv;
        if (env_.constant(name, cv)) return makeConst(cv);
        Node* n = make(NK::Field);
        n->id = env_.symbol(name);
        indices(n);
        return n;
    }

    std::vector<Tok> toks_;
    size_t p_ = 0;
    Code& code_;
    CompileEnv& env_;
    std::unordered_map<std::string, int> locals_;
};

} // namespace

std::unique_ptr<Code> compileGML(const std::string& source, const std::string& name, CompileEnv& env) {
    auto code = std::make_unique<Code>();
    code->name = name;
    try {
        Parser p(lex(source), *code, env);
        code->root = p.program();
    } catch (const std::exception& e) {
        code->ok = false;
        code->error = e.what();
        code->arena.clear();
        code->root = nullptr;
    }
    return code;
}

} // namespace gm8
