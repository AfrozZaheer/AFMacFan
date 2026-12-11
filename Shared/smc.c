#include "smc.h"
#include <IOKit/IOKitLib.h>
#include <string.h>

typedef struct { char major, minor, build, reserved; uint16_t release; } SMCVers;
typedef struct { uint16_t version, length; uint32_t cpuPLimit, gpuPLimit, memPLimit; } SMCPLimit;
typedef struct { uint32_t dataSize, dataType; uint8_t dataAttributes; } SMCKeyInfo;
typedef struct {
    uint32_t key; SMCVers vers; SMCPLimit pLimit; SMCKeyInfo keyInfo;
    uint8_t result, status, data8; uint32_t data32; uint8_t bytes[32];
} SMCParam;

enum { CMD_READ_BYTES = 5, CMD_WRITE_BYTES = 6, CMD_READ_INDEX = 8, CMD_READ_KEYINFO = 9 };

static io_connect_t conn = 0;

static uint32_t k2u(const char *s) {
    return ((uint32_t)(uint8_t)s[0] << 24) | ((uint32_t)(uint8_t)s[1] << 16) |
           ((uint32_t)(uint8_t)s[2] << 8) | (uint32_t)(uint8_t)s[3];
}
static void u2k(uint32_t v, char *o) { o[0] = v >> 24; o[1] = v >> 16; o[2] = v >> 8; o[3] = v; o[4] = 0; }

static int call(SMCParam *in, SMCParam *out) {
    size_t sz = sizeof(SMCParam);
    kern_return_t kr = IOConnectCallStructMethod(conn, 2, in, sizeof(SMCParam), out, &sz);
    if (kr != KERN_SUCCESS) return (int)kr;
    return out->result;
}

int smc_open(void) {
    if (conn) return 0;
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!svc) return -1;
    kern_return_t kr = IOServiceOpen(svc, mach_task_self(), 0, &conn);
    IOObjectRelease(svc);
    return kr == KERN_SUCCESS ? 0 : (int)kr;
}

void smc_close(void) { if (conn) { IOServiceClose(conn); conn = 0; } }

static int key_info(const char *key, SMCKeyInfo *ki) {
    SMCParam in = {0}, out = {0};
    in.key = k2u(key); in.data8 = CMD_READ_KEYINFO;
    int r = call(&in, &out);
    if (r == 0) *ki = out.keyInfo;
    return r;
}

int smc_read_sized(const char *key, uint32_t size, uint8_t out_bytes[32]) {
    SMCParam in = {0}, out = {0};
    in.key = k2u(key); in.keyInfo.dataSize = size; in.data8 = CMD_READ_BYTES;
    int r = call(&in, &out);
    if (r == 0) memcpy(out_bytes, out.bytes, 32);
    return r;
}

int smc_read(const char *key, char out_type[5], uint32_t *out_size, uint8_t out_bytes[32]) {
    SMCKeyInfo ki;
    int r = key_info(key, &ki);
    if (r) return r;
    if (out_type) u2k(ki.dataType, out_type);
    if (out_size) *out_size = ki.dataSize;
    return smc_read_sized(key, ki.dataSize, out_bytes);
}

int smc_read_float(const char *key, float *out) {
    char type[5]; uint32_t size; uint8_t b[32];
    int r = smc_read(key, type, &size, b);
    if (r) return r;
    if (strcmp(type, "flt ") != 0 || size != 4) return -2;
    memcpy(out, b, 4);
    return 0;
}

int smc_write(const char *key, const uint8_t *bytes, uint32_t size) {
    SMCKeyInfo ki;
    int r = key_info(key, &ki);
    if (r) return r;
    if (ki.dataSize != size || size > 32) return -3;
    SMCParam in = {0}, out = {0};
    in.key = k2u(key); in.data8 = CMD_WRITE_BYTES; in.keyInfo.dataSize = size;
    memcpy(in.bytes, bytes, size);
    return call(&in, &out);
}

uint32_t smc_key_count(void) {
    uint8_t b[32];
    if (smc_read("#KEY", NULL, NULL, b)) return 0;
    return ((uint32_t)b[0] << 24) | ((uint32_t)b[1] << 16) | ((uint32_t)b[2] << 8) | b[3];
}

int smc_key_at(uint32_t index, char out_key[5]) {
    SMCParam in = {0}, out = {0};
    in.data8 = CMD_READ_INDEX; in.data32 = index;
    int r = call(&in, &out);
    if (r == 0) u2k(out.key, out_key);
    return r;
}
