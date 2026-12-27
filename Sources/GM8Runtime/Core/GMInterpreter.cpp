// FGplay GameMaker 8 runtime — GML tree interpreter.
#include <cmath>
#include <cstdio>

#include "GMBuiltinVars.h"
#include "GMRuntime.h"

namespace gm8 {

namespace {

constexpr double kDegToRad = 3.14159265358979323846 / 180.0;

inline uint32_t arrKey(int i, int j) { return (static_cast<uint32_t>(i) << 16) | static_cast<uint32_t>(j); }

[[noreturn]] void typeError(const char* op) {
    throw GMLError(std::string("tipos de argumento incorrectos para ") + op);
}

// Three-way comparison; kUnordered when the types differ. GM8 never raises an error
// for comparing a real with a string: every ordering test is false and != is true.
constexpr int kUnordered = 2;
int compareValues(const Value& a, const Value& b) {
    if (a.isReal() && b.isReal()) {
        double d = a.real() - b.real();
        if (d <= -kCmpEpsilon) return -1;
        if (d >= kCmpEpsilon) return 1;
        return 0;
    }
    if (a.isString() && b.isString()) {
        int c = a.str().compare(b.str());
        return c < 0 ? -1 : (c > 0 ? 1 : 0);
    }
    return kUnordered;
}

Value binaryOp(uint8_t op, const Value& a, const Value& b) {
    switch (op) {
    case OpAdd:
        if (a.isReal() && b.isReal()) return Value(a.real() + b.real());
        if (a.isString() && b.isString()) return Value(a.str() + b.str());
        typeError("+");
    case OpSub:
        if (a.isReal() && b.isReal()) return Value(a.real() - b.real());
        typeError("-");
    case OpMul:
        if (a.isReal() && b.isReal()) return Value(a.real() * b.real());
        if (a.isReal() && b.isString()) {
            int n = gmRoundInt(a.real());
            std::string out;
            for (int k = 0; k < n; ++k) out += b.str();
            return Value(out);
        }
        typeError("*");
    case OpDiv:
        if (a.isReal() && b.isReal()) {
            if (b.real() == 0) throw GMLError("división por cero");
            return Value(a.real() / b.real());
        }
        typeError("/");
    case OpIntDiv:
        if (a.isReal() && b.isReal()) {
            if (b.real() == 0) throw GMLError("división por cero");
            return Value(std::floor(a.real() / b.real()));
        }
        typeError("div");
    case OpMod:
        if (a.isReal() && b.isReal()) {
            if (b.real() == 0) throw GMLError("división por cero");
            double q = a.real() / b.real();
            q = q < 0 ? std::ceil(q) : std::floor(q);
            return Value(a.real() - q * b.real());
        }
        typeError("mod");
    case OpAnd: return Value(a.truthy() && b.truthy());
    case OpOr: return Value(a.truthy() || b.truthy());
    case OpXor: return Value(a.truthy() != b.truthy());
    case OpBitAnd:
    case OpBitOr:
    case OpBitXor:
    case OpShl:
    case OpShr: {
        if (!a.isReal() || !b.isReal()) typeError("operador de bits");
        int64_t x = gmRoundI64(a.real()), y = gmRoundI64(b.real());
        switch (op) {
        case OpBitAnd: return Value(static_cast<double>(x & y));
        case OpBitOr: return Value(static_cast<double>(x | y));
        case OpBitXor: return Value(static_cast<double>(x ^ y));
        case OpShl: return Value(static_cast<double>(y >= 0 && y < 64 ? (x << y) : 0));
        default: return Value(static_cast<double>(y >= 0 && y < 64 ? (x >> y) : 0));
        }
    }
    case OpEq: return Value(compareValues(a, b) == 0);
    case OpNe: return Value(compareValues(a, b) != 0);
    case OpLt: return Value(compareValues(a, b) == -1);
    case OpLe: { int c = compareValues(a, b); return Value(c == -1 || c == 0); }
    case OpGt: return Value(compareValues(a, b) == 1);
    case OpGe: { int c = compareValues(a, b); return Value(c == 1 || c == 0); }
    default: break;
    }
    throw GMLError("operador desconocido");
}

} // namespace

// ---------------------------------------------------------------- variables

Value Var::get(int i, int j) const {
    if (i == 0 && j == 0) return v;
    if (!arr) return Value(0.0);
    auto it = arr->find(arrKey(i, j));
    return it == arr->end() ? Value(0.0) : it->second;
}

void Var::set(int i, int j, const Value& val) {
    if (i == 0 && j == 0) {
        v = val;
        return;
    }
    if (!arr) arr = std::make_unique<std::unordered_map<uint32_t, Value>>();
    (*arr)[arrKey(i, j)] = val;
}

void Instance::setHVSpeed(double h, double v) {
    hspeed = h;
    vspeed = v;
    speed = std::sqrt(h * h + v * v);
    if (h != 0 || v != 0) {
        double d = std::atan2(-v, h) / kDegToRad;
        if (d < 0) d += 360;
        direction = d;
    }
}

void Instance::setSpeedDirection(double s, double d) {
    speed = s;
    direction = d;
    hspeed = s * std::cos(d * kDegToRad);
    vspeed = -s * std::sin(d * kDegToRad);
    if (std::abs(hspeed) < 1e-10) hspeed = 0;
    if (std::abs(vspeed) < 1e-10) vspeed = 0;
}

Value Game::getField(Instance* inst, int sym, int i, int j) {
    auto it = inst->vars.find(sym);
    if (it == inst->vars.end()) {
        warnOnce("uninit:" + symbolNames_[sym], "variable sin inicializar: " + symbolNames_[sym]);
        return Value(0.0);
    }
    return it->second.get(i, j);
}

void Game::setField(Instance* inst, int sym, int i, int j, const Value& v) { inst->vars[sym].set(i, j, v); }

Value Game::getGlobal(int sym, int i, int j) {
    auto it = globals_.find(sym);
    if (it == globals_.end()) {
        warnOnce("uninitg:" + symbolNames_[sym], "variable global sin inicializar: " + symbolNames_[sym]);
        return Value(0.0);
    }
    return it->second.get(i, j);
}

void Game::setGlobal(int sym, int i, int j, const Value& v) { globals_[sym].set(i, j, v); }

void Game::declareGlobalvar(int sym) {
    if (sym >= static_cast<int>(globalvarFlags_.size())) globalvarFlags_.resize(sym + 1, false);
    globalvarFlags_[sym] = true;
    globals_[sym];  // GM8 initializes declared globals to 0
}

// ---------------------------------------------------------------- interpreter

namespace {

struct Index {
    int i = 0, j = 0;
};

} // namespace

static inline Index evalIndex(Game& g, Node* n, Ctx& c) {
    Index ix;
    if (!n->idx1) return ix;
    int a = gmRoundInt(g.eval(n->idx1, c).real());
    if (n->idx2) {
        int b = gmRoundInt(g.eval(n->idx2, c).real());
        ix.i = a;
        ix.j = b;
    } else {
        ix.j = a;
    }
    if (ix.i < 0 || ix.j < 0 || ix.i >= 32000 || ix.j >= 32000) throw GMLError("índice de array fuera de rango");
    return ix;
}

Value Game::eval(Node* n, Ctx& c) {
    switch (n->k) {
    case NK::Const:
        return n->cv;
    case NK::Local: {
        Index ix = evalIndex(*this, n, c);
        return c.locals[n->id].get(ix.i, ix.j);
    }
    case NK::Arg:
        return n->id < 16 && c.args ? c.args[n->id] : Value(0.0);
    case NK::ArgIndexed: {
        int k = gmRoundInt(eval(n->idx1, c).real());
        return (k >= 0 && k < 16 && c.args) ? c.args[k] : Value(0.0);
    }
    case NK::Field: {
        Index ix = evalIndex(*this, n, c);
        if (isGlobalvar(n->id)) return getGlobal(n->id, ix.i, ix.j);
        return getField(c.self, n->id, ix.i, ix.j);
    }
    case NK::Global: {
        Index ix = evalIndex(*this, n, c);
        return getGlobal(n->id, ix.i, ix.j);
    }
    case NK::FieldOf: {
        double who = eval(n->owner, c).real();
        Index ix = evalIndex(*this, n, c);
        int w = gmRoundInt(who);
        if (w == kGlobal) return getGlobal(n->id, ix.i, ix.j);
        Instance* inst = firstTarget(who, c);
        if (!inst) {
            warnOnce("noinst:" + symbolNames_[n->id], "lectura de " + symbolNames_[n->id] + " en instancia inexistente");
            return Value(0.0);
        }
        return getField(inst, n->id, ix.i, ix.j);
    }
    case NK::Builtin: {
        int i = n->idx1 ? gmRoundInt(eval(n->idx2 ? n->idx2 : n->idx1, c).real()) : 0;
        return getBuiltin(n->id, c.self, i, c);
    }
    case NK::BuiltinOf: {
        double who = eval(n->owner, c).real();
        int i = n->idx1 ? gmRoundInt(eval(n->idx2 ? n->idx2 : n->idx1, c).real()) : 0;
        if (n->id >= BV_FIRST_GLOBAL) return getBuiltin(n->id, c.self, i, c);
        Instance* inst = firstTarget(who, c);
        if (!inst) {
            warnOnce("noinstb:" + std::to_string(n->id), "lectura de variable integrada en instancia inexistente");
            return Value(0.0);
        }
        return getBuiltin(n->id, inst, i, c);
    }
    case NK::Unary: {
        Value v = eval(n->a, c);
        switch (n->op) {
        case OpNot:
            if (!v.isReal()) typeError("!");
            return Value(!v.truthy());
        case OpNeg:
            if (!v.isReal()) typeError("-");
            return Value(-v.real());
        case OpComplement:
            if (!v.isReal()) typeError("~");
            return Value(static_cast<double>(~gmRoundI64(v.real())));
        default:
            return v;
        }
    }
    case NK::Binary: {
        Value a = eval(n->a, c);
        Value b = eval(n->b, c);
        return binaryOp(n->op, a, b);
    }
    case NK::CallBuiltin: {
        Value argv[16];
        int argc = static_cast<int>(n->list.size());
        if (argc > 16) argc = 16;
        for (int k = 0; k < argc; ++k) argv[k] = eval(n->list[k], c);
        if (argc < n->fn->minArgs || (n->fn->maxArgs >= 0 && argc > n->fn->maxArgs)) {
            warnOnce(std::string("argc:") + n->fn->name,
                     std::string("número de argumentos incorrecto en ") + n->fn->name);
        }
        return n->fn->fn(*this, c, argv, argc);
    }
    case NK::CallScript: {
        Value argv[16];
        int argc = static_cast<int>(n->list.size());
        if (argc > 16) argc = 16;
        for (int k = 0; k < argc; ++k) argv[k] = eval(n->list[k], c);
        return callScript(n->id, c, argv, argc);
    }
    case NK::CallUnknown:
        for (Node* a : n->list) eval(a, c);
        warnOnce("unknownfn:" + n->cv.str(), "función desconocida: " + n->cv.str());
        return Value(0.0);
    default:
        break;
    }
    throw GMLError("expresión no válida");
}

namespace {

Value applyAssign(uint8_t op, const Value& old, const Value& rhs) {
    if (op == OpAssign) return rhs;
    if (op == OpAdd) {
        if (old.isReal() && rhs.isReal()) return Value(old.real() + rhs.real());
        if (old.isString() && rhs.isString()) return Value(old.str() + rhs.str());
        return old;  // GM8 ignores type errors in the + of +=
    }
    try {
        return binaryOp(op, old, rhs);
    } catch (const GMLError&) {
        if (op == OpDiv) throw;
        return old;
    }
}

} // namespace

// Returns the value written (the new value for compound assignments): GM8 hands it back as the
// result of a script that ends without `return`.
static Value assignTo(Game& g, Node* lhs, uint8_t op, const Value& rhs, Ctx& c) {
    switch (lhs->k) {
    case NK::Local: {
        Index ix = evalIndex(g, lhs, c);
        Var& v = c.locals[lhs->id];
        Value nv = applyAssign(op, op == OpAssign ? Value() : v.get(ix.i, ix.j), rhs);
        v.set(ix.i, ix.j, nv);
        return nv;
    }
    case NK::Arg:
        if (c.args && lhs->id < 16) return c.args[lhs->id] = applyAssign(op, c.args[lhs->id], rhs);
        return rhs;
    case NK::ArgIndexed: {
        int k = gmRoundInt(g.eval(lhs->idx1, c).real());
        if (c.args && k >= 0 && k < 16) return c.args[k] = applyAssign(op, c.args[k], rhs);
        return rhs;
    }
    case NK::Field: {
        Index ix = evalIndex(g, lhs, c);
        if (g.isGlobalvar(lhs->id)) {
            Value old = op == OpAssign ? Value() : g.getGlobal(lhs->id, ix.i, ix.j);
            Value nv = applyAssign(op, old, rhs);
            g.setGlobal(lhs->id, ix.i, ix.j, nv);
            return nv;
        }
        Value old = op == OpAssign ? Value() : g.getField(c.self, lhs->id, ix.i, ix.j);
        Value nv = applyAssign(op, old, rhs);
        g.setField(c.self, lhs->id, ix.i, ix.j, nv);
        return nv;
    }
    case NK::Global: {
        Index ix = evalIndex(g, lhs, c);
        Value old = op == OpAssign ? Value() : g.getGlobal(lhs->id, ix.i, ix.j);
        Value nv = applyAssign(op, old, rhs);
        g.setGlobal(lhs->id, ix.i, ix.j, nv);
        return nv;
    }
    case NK::FieldOf: {
        double who = g.eval(lhs->owner, c).real();
        Index ix = evalIndex(g, lhs, c);
        if (gmRoundInt(who) == kGlobal) {
            Value old = op == OpAssign ? Value() : g.getGlobal(lhs->id, ix.i, ix.j);
            Value nv = applyAssign(op, old, rhs);
            g.setGlobal(lhs->id, ix.i, ix.j, nv);
            return nv;
        }
        std::vector<Instance*> ts;
        g.targets(who, c, ts);
        Value nv = rhs;
        for (Instance* t : ts) {
            Value old = op == OpAssign ? Value() : g.getField(t, lhs->id, ix.i, ix.j);
            nv = applyAssign(op, old, rhs);
            g.setField(t, lhs->id, ix.i, ix.j, nv);
        }
        return nv;
    }
    case NK::Builtin: {
        int i = lhs->idx1 ? gmRoundInt(g.eval(lhs->idx2 ? lhs->idx2 : lhs->idx1, c).real()) : 0;
        Value old = op == OpAssign ? Value() : g.getBuiltin(lhs->id, c.self, i, c);
        Value nv = applyAssign(op, old, rhs);
        g.setBuiltin(lhs->id, c.self, i, nv, c);
        return nv;
    }
    case NK::BuiltinOf: {
        double who = g.eval(lhs->owner, c).real();
        int i = lhs->idx1 ? gmRoundInt(g.eval(lhs->idx2 ? lhs->idx2 : lhs->idx1, c).real()) : 0;
        if (lhs->id >= BV_FIRST_GLOBAL) {
            Value old = op == OpAssign ? Value() : g.getBuiltin(lhs->id, c.self, i, c);
            Value nv = applyAssign(op, old, rhs);
            g.setBuiltin(lhs->id, c.self, i, nv, c);
            return nv;
        }
        std::vector<Instance*> ts;
        g.targets(who, c, ts);
        Value nv = rhs;
        for (Instance* t : ts) {
            Value old = op == OpAssign ? Value() : g.getBuiltin(lhs->id, t, i, c);
            nv = applyAssign(op, old, rhs);
            g.setBuiltin(lhs->id, t, i, nv, c);
        }
        return nv;
    }
    default:
        throw GMLError("asignación no válida");
    }
}

Flow Game::exec(Node* n, Ctx& c) {
    switch (n->k) {
    case NK::Block:
        for (Node* s : n->list) {
            Flow f = exec(s, c);
            if (f != Flow::Normal) return f;
        }
        return Flow::Normal;
    // Assignments and call statements leave their value as the script result: GM8 returns it
    // when the script ends without `return` (`sprite_index = scr()` relies on it).
    case NK::Assign: {
        Value rhs = eval(n->b, c);
        c.ret = assignTo(*this, n->a, n->op, rhs, c);
        return Flow::Normal;
    }
    case NK::ExprStmt:
        c.ret = eval(n->a, c);
        return Flow::Normal;
    case NK::If:
        if (eval(n->a, c).truthy()) return exec(n->b, c);
        if (n->c) return exec(n->c, c);
        return Flow::Normal;
    case NK::While:
        while (eval(n->a, c).truthy()) {
            checkStop();
            Flow f = exec(n->b, c);
            if (f == Flow::Break) break;
            if (f == Flow::Exit) return f;
        }
        return Flow::Normal;
    case NK::DoUntil:
        while (true) {
            checkStop();
            Flow f = exec(n->b, c);
            if (f == Flow::Break) break;
            if (f == Flow::Exit) return f;
            if (eval(n->a, c).truthy()) break;
        }
        return Flow::Normal;
    case NK::For: {
        Flow f0 = exec(n->c, c);
        if (f0 == Flow::Exit) return f0;
        while (eval(n->a, c).truthy()) {
            checkStop();
            Flow f = exec(n->b, c);
            if (f == Flow::Break) break;
            if (f == Flow::Exit) return f;
            exec(n->d, c);
        }
        return Flow::Normal;
    }
    case NK::Repeat: {
        int count = gmRoundInt(eval(n->a, c).real());
        for (int k = 0; k < count; ++k) {
            checkStop();
            Flow f = exec(n->b, c);
            if (f == Flow::Break) break;
            if (f == Flow::Exit) return f;
        }
        return Flow::Normal;
    }
    case NK::With: {
        double who = eval(n->a, c).real();
        std::vector<Instance*> ts;
        targets(who, c, ts);
        Instance* oldSelf = c.self;
        Instance* oldOther = c.other;
        Flow result = Flow::Normal;
        for (Instance* t : ts) {
            if (t->destroyed && t != oldSelf) continue;
            c.other = oldSelf;
            c.self = t;
            Flow f = exec(n->b, c);
            if (f == Flow::Break) break;
            if (f == Flow::Exit) {
                result = Flow::Exit;
                break;
            }
        }
        c.self = oldSelf;
        c.other = oldOther;
        return result;
    }
    case NK::Switch: {
        Value v = eval(n->a, c);
        size_t start = n->list.size();
        size_t def = n->list.size();
        for (size_t k = 0; k < n->list.size(); ++k) {
            Node* s = n->list[k];
            if (s->k == NK::Case) {
                Value cv = eval(s->a, c);
                bool eq = (cv.isReal() && v.isReal()) ? cv.real() == v.real()
                          : (cv.isString() && v.isString()) ? cv.str() == v.str() : false;
                if (eq) {
                    start = k;
                    break;
                }
            } else if (s->k == NK::Default && def == n->list.size()) {
                def = k;
            }
        }
        if (start == n->list.size()) start = def;
        for (size_t k = start; k < n->list.size(); ++k) {
            Node* s = n->list[k];
            if (s->k == NK::Case || s->k == NK::Default) continue;
            Flow f = exec(s, c);
            if (f == Flow::Break) return Flow::Normal;
            if (f != Flow::Normal) return f;
        }
        return Flow::Normal;
    }
    case NK::Break:
        return Flow::Break;
    case NK::Continue:
        return Flow::Continue;
    case NK::Exit:
        return Flow::Exit;
    case NK::Return:
        c.ret = eval(n->a, c);
        return Flow::Exit;
    case NK::GlobalvarDecl:
        for (Node* s : n->list) declareGlobalvar(s->id);
        return Flow::Normal;
    case NK::Nop:
    case NK::Case:
    case NK::Default:
        return Flow::Normal;
    default:
        c.ret = eval(n, c);
        return Flow::Normal;
    }
}

Value Game::callScript(int index, Ctx& caller, const Value* args, int argc) {
    if (index < 0 || index >= static_cast<int>(data_->scripts.size()) || !data_->scripts[index].exists) {
        warnOnce("noscript:" + std::to_string(index), "script inexistente: " + std::to_string(index));
        return Value(0.0);
    }
    if (static_cast<int>(scriptCode_.size()) <= index) scriptCode_.resize(data_->scripts.size());
    if (!scriptCode_[index]) {
        scriptCode_[index] = compileGML(data_->scripts[index].source, data_->scripts[index].name, *this);
        if (!scriptCode_[index]->ok)
            error("error de compilación en " + data_->scripts[index].name + ": " + scriptCode_[index]->error);
    }
    Code* code = scriptCode_[index].get();
    if (!code->ok || !code->root) return Value(0.0);
    if (callDepth > 512) throw GMLError("demasiada recursión en " + code->name);
    Value argv[16];
    for (int k = 0; k < argc && k < 16; ++k) argv[k] = args[k];
    std::unique_ptr<Var[]> locals(code->localCount > 0 ? new Var[code->localCount] : nullptr);
    Ctx c;
    c.self = caller.self;
    c.other = caller.other;
    c.locals = locals.get();
    c.args = argv;
    c.argc = argc;
    c.eventType = caller.eventType;
    c.eventSub = caller.eventSub;
    c.eventObject = caller.eventObject;
    ++callDepth;
    codeStack.push_back(&code->name);
    try {
        exec(code->root, c);
    } catch (...) {
        --callDepth;
        codeStack.pop_back();
        throw;
    }
    --callDepth;
    codeStack.pop_back();
    return c.ret;
}

Code* Game::compileCached(const std::string& source, const std::string& name) {
    auto it = codeCache_.find(source);
    if (it != codeCache_.end()) return it->second.get();
    auto code = compileGML(source, name, *this);
    if (!code->ok) error("error de compilación en " + name + ": " + code->error);
    Code* raw = code.get();
    codeCache_[source] = std::move(code);
    return raw;
}

Value Game::runCode(Code* code, Instance* self, Instance* other, int evType, int evSub, int evObject,
                    const Value* args, int argc) {
    if (!code || !code->ok || !code->root) return Value(0.0);
    Value argv[16];
    for (int k = 0; k < argc && k < 16; ++k) argv[k] = args[k];
    std::unique_ptr<Var[]> locals(code->localCount > 0 ? new Var[code->localCount] : nullptr);
    Ctx c;
    c.self = self ? self : &dummy_;
    c.other = other ? other : c.self;
    c.locals = locals.get();
    c.args = argv;
    c.argc = argc;
    c.eventType = evType;
    c.eventSub = evSub;
    c.eventObject = evObject;
    codeStack.push_back(&code->name);
    try {
        exec(code->root, c);
    } catch (const GMLError& e) {
        error(code->name + ": " + e.what());
    } catch (...) {
        codeStack.pop_back();
        throw;
    }
    codeStack.pop_back();
    return c.ret;
}

} // namespace gm8
