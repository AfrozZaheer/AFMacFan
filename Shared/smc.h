#ifndef SMC_H
#define SMC_H
#include <stdint.h>

// Minimal AppleSMC access. All functions return 0 on success.
int smc_open(void);
void smc_close(void);
uint32_t smc_key_count(void);
int smc_key_at(uint32_t index, char out_key[5]);
// Reads key; fills type (4 chars + NUL), size and up to 32 bytes.
int smc_read(const char *key, char out_type[5], uint32_t *out_size, uint8_t out_bytes[32]);
// Fast read when size is already known (skips the key-info call).
int smc_read_sized(const char *key, uint32_t size, uint8_t out_bytes[32]);
// Reads a 'flt ' key as float; returns 0 on success.
int smc_read_float(const char *key, float *out);
int smc_write(const char *key, const uint8_t *bytes, uint32_t size);

#endif
