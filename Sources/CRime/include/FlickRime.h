#pragma once
#include <stdbool.h>
// One process-wide librime instance. All calls serialized by RimePinyin.
bool fh_open(const char *library, const char *data, const char *user);
void fh_close(void);
bool fh_type(int code);
bool fh_select(unsigned int index);
void fh_clear(void);
const char *fh_input(void);
typedef void (*FHString)(void *context, int kind, const char *string);
void fh_read(void *context, FHString output, int limit);
