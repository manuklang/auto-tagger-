#ifndef CTAGLIB_H
#define CTAGLIB_H

#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ctl_handle ctl_handle;

/// Opens an audio file for reading/writing. Returns NULL if unreadable or unsupported.
ctl_handle *ctl_open(const char *path);
void ctl_close(ctl_handle *handle);

/// Returns the first value of a property (e.g. "TITLE") as a malloc'd UTF-8 string, or NULL.
/// The caller must free() the result.
char *ctl_get(ctl_handle *handle, const char *key);

/// Sets a property; a NULL value removes it. Other properties are left untouched.
void ctl_set(ctl_handle *handle, const char *key, const char *value);

/// Returns the first embedded picture as a malloc'd buffer (caller frees), or NULL.
unsigned char *ctl_get_cover(ctl_handle *handle, size_t *len);

/// Replaces embedded pictures with a single front cover; data == NULL or len == 0 removes them.
void ctl_set_cover(ctl_handle *handle, const unsigned char *data, size_t len, const char *mime);

/// Audio length in milliseconds, or -1 when the file has no audio properties.
int ctl_audio_length_ms(ctl_handle *handle);

/// Writes pending changes to disk. Returns false on failure.
bool ctl_save(ctl_handle *handle);

#ifdef __cplusplus
}
#endif

#endif
