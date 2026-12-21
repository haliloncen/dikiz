// Dikiz (lane media): hand-written replacement for OpenEXR's CMake-generated OpenEXRConfig.h
// (template cmake/OpenEXRConfig.h.in of OpenEXR 3.3.17, BSD-3-Clause). Static, no visibility tricks.
#ifndef INCLUDED_OPENEXR_CONFIG_H
#define INCLUDED_OPENEXR_CONFIG_H 1
#pragma once

#ifndef INCLUDED_OPENEXR_VERSION_H
#define OPENEXR_VERSION_MAJOR 3
#define OPENEXR_VERSION_MINOR 3
#define OPENEXR_VERSION_PATCH 17
#endif

#define OPENEXR_VERSION_STRING "3.3.17"
#define OPENEXR_PACKAGE_STRING "OpenEXR 3.3.17 (OpenEXRCore only, vendored by Dikiz)"
#define OPENEXR_VERSION_RELEASE_TYPE ""
#define OPENEXR_VERSION_EXTRA ""
#define OPENEXR_LIB_VERSION_STRING "33.3.3.17"
#define OPENEXR_VERSION_HEX                                           \
    (((OPENEXR_VERSION_MAJOR) << 24) |                                \
     ((OPENEXR_VERSION_MINOR) << 16) |                                \
     ((OPENEXR_VERSION_PATCH) << 8))

#define OPENEXR_EXPORT
#define OPENEXR_HIDDEN
#define OPENEXR_EXPORT_TYPE
#define OPENEXR_EXPORT_EXTERN_TEMPLATE
#define OPENEXR_EXPORT_ENUM
#define OPENEXR_EXPORT_TEMPLATE_TYPE
#define OPENEXR_EXPORT_TEMPLATE_INSTANCE

#ifndef OPENEXR_DEPRECATED
#    define OPENEXR_DEPRECATED(msg) __attribute__ ((deprecated (msg)))
#endif

#endif // INCLUDED_OPENEXR_CONFIG_H
