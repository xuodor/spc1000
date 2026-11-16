#pragma once

#include "common.h"

#ifdef __cplusplus
extern "C" {
#endif

void disk_init();
void disk_write(int port, byte value);
byte disk_read(int port);

#ifdef __cplusplus
}
#endif
