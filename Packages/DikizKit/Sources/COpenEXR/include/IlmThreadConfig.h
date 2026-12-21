// Dikiz (lane media): replacement for OpenEXR's generated IlmThreadConfig.h. Only the macro
// OpenEXRCore reads: threading on (pthread mutex around the shared context state).
#ifndef INCLUDED_ILMTHREAD_CONFIG_H
#define INCLUDED_ILMTHREAD_CONFIG_H 1
#pragma once
#define ILMTHREAD_THREADING_ENABLED 1
#define ILMTHREAD_HAVE_POSIX_SEMAPHORES 0
#endif
