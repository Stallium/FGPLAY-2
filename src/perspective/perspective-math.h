/*
** perspective-math.h
**
** Integer helpers shared by the perspective core. The game script expects
** 32-bit two's-complement arithmetic: products and sums wrap instead of
** being undefined, divisions truncate toward zero and shifts floor. These
** helpers spell that out without relying on signed overflow.
*/

#ifndef PERSPECTIVE_MATH_H
#define PERSPECTIVE_MATH_H

#include <cstdint>

namespace perspective
{
namespace wrap
{

inline int32_t fromBits(uint32_t bits)
{
	/* Two's-complement reinterpretation without implementation-defined
	 * narrowing. */
	return bits <= 0x7FFFFFFFu ? static_cast<int32_t>(bits)
	                           : -static_cast<int32_t>(~bits) - 1;
}

inline int32_t add(int32_t a, int32_t b)
{
	return fromBits(static_cast<uint32_t>(a) + static_cast<uint32_t>(b));
}

inline int32_t sub(int32_t a, int32_t b)
{
	return fromBits(static_cast<uint32_t>(a) - static_cast<uint32_t>(b));
}

inline int32_t mul(int32_t a, int32_t b)
{
	return fromBits(static_cast<uint32_t>(a) * static_cast<uint32_t>(b));
}

inline int32_t neg(int32_t a)
{
	return fromBits(0u - static_cast<uint32_t>(a));
}

/* Division rounding toward zero (C semantics). A zero divisor yields 0, the
 * only overflowing case (INT32_MIN / -1) wraps. */
inline int32_t quot(int32_t n, int32_t d)
{
	if (d == 0)
		return 0;
	if (d == -1)
		return neg(n);
	return n / d;
}

/* floor(v / 2^bits) for any sign, i.e. an arithmetic right shift. */
inline int32_t floorShift(int32_t v, int bits)
{
	return v >= 0 ? (v >> bits) : ~((~v) >> bits);
}

/* floor(n / d) for d > 0. */
inline int32_t floorDiv(int32_t n, int32_t d)
{
	int32_t q = n / d;
	if ((n % d) != 0 && n < 0)
		--q;
	return q;
}

/* Mathematical modulo into [0, m) for m > 0, also for negative v. */
inline int32_t floorMod(int32_t v, int32_t m)
{
	int32_t r = v % m;
	return r < 0 ? r + m : r;
}

/* The game passes some integers still tagged the way Ruby stores fixnums,
 * so the value that enters the arithmetic is 2n + 1. */
inline int32_t tagged(int32_t n)
{
	return add(mul(n, 2), 1);
}

} // namespace wrap

inline int32_t clampByte(int32_t v)
{
	return v < 0 ? 0 : (v > 255 ? 255 : v);
}

inline uint8_t toByte(int32_t v)
{
	return static_cast<uint8_t>(clampByte(v));
}

} // namespace perspective

#endif // PERSPECTIVE_MATH_H
