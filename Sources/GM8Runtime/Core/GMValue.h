// FGplay GameMaker 8 runtime — dynamic GML values.
// GML 8 has exactly two types: real (double) and string (byte string, ANSI/cp1252).
#pragma once

#include <cmath>
#include <cstdint>
#include <cstring>
#include <string>
#include <utility>

namespace gm8 {

// Immutable, reference-counted byte string. Only the game thread touches values,
// so the count is not atomic.
struct GMStr {
    int refs;
    std::string s;
};

class Value {
public:
    Value() : type_(Real), r_(0.0) {}
    Value(double r) : type_(Real), r_(r) {}
    Value(int r) : type_(Real), r_(static_cast<double>(r)) {}
    Value(bool b) : type_(Real), r_(b ? 1.0 : 0.0) {}
    Value(const char* s) : type_(Str), s_(new GMStr{1, s}) {}
    Value(std::string s) : type_(Str), s_(new GMStr{1, std::move(s)}) {}
    Value(const Value& o) : type_(o.type_) {
        if (type_ == Str) { s_ = o.s_; ++s_->refs; } else { r_ = o.r_; }
    }
    Value(Value&& o) noexcept : type_(o.type_) {
        if (type_ == Str) { s_ = o.s_; o.type_ = Real; o.r_ = 0; } else { r_ = o.r_; }
    }
    Value& operator=(const Value& o) {
        if (this == &o) return *this;
        if (o.type_ == Str) ++o.s_->refs;
        release();
        type_ = o.type_;
        if (type_ == Str) s_ = o.s_; else r_ = o.r_;
        return *this;
    }
    Value& operator=(Value&& o) noexcept {
        if (this == &o) return *this;
        release();
        type_ = o.type_;
        if (type_ == Str) { s_ = o.s_; o.type_ = Real; o.r_ = 0; } else { r_ = o.r_; }
        return *this;
    }
    ~Value() { release(); }

    bool isReal() const { return type_ == Real; }
    bool isString() const { return type_ == Str; }
    double real() const { return type_ == Real ? r_ : 0.0; }
    const std::string& str() const { static const std::string empty; return type_ == Str ? s_->s : empty; }

    // GM8 truthiness: reals >= 0.5 are true, strings are false.
    bool truthy() const { return type_ == Real && r_ >= 0.5; }

private:
    void release() {
        if (type_ == Str && --s_->refs == 0) delete s_;
    }
    enum Type : uint8_t { Real, Str } type_;
    union {
        double r_;
        GMStr* s_;
    };
};

// Delphi's Round(): banker's rounding (ties to even).
inline double gmRound(double v) {
    return std::nearbyint(v);
}
inline int gmRoundInt(double v) {
    double r = std::nearbyint(v);
    if (!(r == r)) return 0;
    if (r > 2147483647.0) return 2147483647;
    if (r < -2147483648.0) return -2147483647 - 1;
    return static_cast<int>(r);
}
inline int64_t gmRoundI64(double v) {
    double r = std::nearbyint(v);
    if (!(r == r)) return 0;
    if (r > 9.2e18) return INT64_MAX;
    if (r < -9.2e18) return INT64_MIN;
    return static_cast<int64_t>(r);
}

constexpr double kCmpEpsilon = 1e-13;

// GM8 string(real): integers print without decimals, others with 2 decimals.
std::string realToString(double v);

} // namespace gm8
