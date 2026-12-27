// FGplay GameMaker 8 runtime — helpers shared by the builtin function tables.
#pragma once

#include <string>
#include <vector>

#include "GMCompiler.h"
#include "GMValue.h"

#define FN(name) static Value fn_##name(Game& g, Ctx& c, const Value* a, int n)
#define R(i) ((i) < n ? a[i].real() : 0.0)
#define I(i) gmRoundInt(R(i))
#define S(i) ((i) < n ? a[i].str() : std::string())
#define REG(name, mn, mx) BuiltinFunction{#name, fn_##name, mn, mx}

namespace gm8 {
void addCoreFunctions(std::vector<BuiltinFunction>& out);
void addDrawFunctions(std::vector<BuiltinFunction>& out);
void addIOFunctions(std::vector<BuiltinFunction>& out);
void addDialogFunctions(std::vector<BuiltinFunction>& out);
} // namespace gm8
