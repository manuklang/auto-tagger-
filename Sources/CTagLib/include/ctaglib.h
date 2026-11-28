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

/// Returns every value of a property as a malloc'd array of malloc'd UTF-8 strings, or NULL (count 0) if absent.
/// The caller must free() each string and then the array.
char **ctl_get_list(ctl_handle *handle, const char *key, size_t *count);

/// Replaces all values of a property with the given list; count == 0 removes it. Other properties are untouched.
void ctl_set_list(ctl_handle *handle, const char *key, const char *const *values, size_t count);

/// Returns the front-cover picture if present, else the first embedded picture, as a malloc'd buffer (caller frees), or NULL.
unsigned char *ctl_get_cover(ctl_handle *handle, size_t *len);

/// Returns only the front-cover picture (in MP4: an untyped picture), or NULL if there is none. Caller frees.
unsigned char *ctl_get_front_cover(ctl_handle *handle, size_t *len);

/// Adds a picture of the given type name (e.g. "Back Cover") without touching other pictures.
void ctl_add_picture(ctl_handle *handle, const unsigned char *data, size_t len, const char *mime, const char *type);

/// Number of embedded pictures with the given type name.
int ctl_picture_count(ctl_handle *handle, const char *type);

/// Replaces only the front-cover picture (other pictures are kept); data == NULL or len == 0 removes
/// just the front cover.
void ctl_set_cover(ctl_handle *handle, const unsigned char *data, size_t len, const char *mime);

/// Audio length in milliseconds, or -1 when the file has no audio properties.
int ctl_audio_length_ms(ctl_handle *handle);

/// Writes pending changes to disk. Returns false on failure.
bool ctl_save(ctl_handle *handle);

#ifdef __cplusplus
}
#endif

#endif
