// Dikiz (lane media): Imath is not vendored. Reporting Imath 3.0 makes OpenEXRCore use its own
// built-in half<->float conversion (internal_coding.h) instead of <half.h>.
#ifndef INCLUDED_IMATH_CONFIG_H
#define INCLUDED_IMATH_CONFIG_H 1
#pragma once
#define IMATH_VERSION_MAJOR 3
#define IMATH_VERSION_MINOR 0
#endif
