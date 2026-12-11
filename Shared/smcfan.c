// smcfan: tiny privileged helper for fan control. Installed setuid-root.
// Only accepts:  smcfan set <fan> <rpm>   |   smcfan auto <fan>   |   smcfan auto-all
#include "smc.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int fan_count(void) {
    char t[5]; uint32_t s; uint8_t b[32];
    if (smc_read("FNum", t, &s, b)) return 0;
    return b[0];
}

static void fkey(char *out, int fan, const char *suffix) { snprintf(out, 5, "F%d%s", fan, suffix); }

// Newer Apple Silicon uses "F0md", older/Intel "F0Md".
static int write_mode(int fan, uint8_t mode) {
    char k[5]; uint8_t b[32]; char t[5]; uint32_t s;
    fkey(k, fan, "md");
    if (smc_read(k, t, &s, b) != 0) fkey(k, fan, "Md");
    return smc_write(k, &mode, 1);
}

static int set_ftst(uint8_t v) {  // unlock key used on some M1–M3 machines; absent on others
    char t[5]; uint32_t s; uint8_t b[32];
    if (smc_read("Ftst", t, &s, b) != 0) return 0;
    return smc_write("Ftst", &v, 1);
}

static int set_fan(int fan, float rpm) {
    char k[5]; float mn = 0, mx = 0;
    fkey(k, fan, "Mn"); smc_read_float(k, &mn);
    fkey(k, fan, "Mx"); smc_read_float(k, &mx);
    if (mx > 0) { if (rpm > mx) rpm = mx; if (rpm < mn) rpm = mn; }
    set_ftst(1);
    int r = write_mode(fan, 1);
    if (r) { fprintf(stderr, "mode write failed (%d)\n", r); return r; }
    fkey(k, fan, "Tg");
    r = smc_write(k, (uint8_t *)&rpm, 4);
    if (r) fprintf(stderr, "target write failed (%d)\n", r);
    return r;
}

static int auto_fan(int fan) {
    int r = write_mode(fan, 0);
    if (r) fprintf(stderr, "mode write failed (%d)\n", r);
    return r;
}

int main(int argc, char **argv) {
    if (setuid(0) != 0) { fprintf(stderr, "smcfan must be installed setuid root\n"); return 10; }
    if (smc_open()) { fprintf(stderr, "cannot open AppleSMC\n"); return 11; }
    int n = fan_count(), rc = 2;
    if (argc == 4 && !strcmp(argv[1], "set")) {
        int fan = atoi(argv[2]); float rpm = (float)atof(argv[3]);
        rc = (fan >= 0 && fan < n && rpm > 0) ? (set_fan(fan, rpm) ? 1 : 0) : 2;
    } else if (argc == 3 && !strcmp(argv[1], "auto")) {
        int fan = atoi(argv[2]);
        rc = (fan >= 0 && fan < n) ? (auto_fan(fan) ? 1 : 0) : 2;
    } else if (argc == 2 && !strcmp(argv[1], "auto-all")) {
        rc = 0;
        for (int i = 0; i < n; i++) if (auto_fan(i)) rc = 1;
        set_ftst(0);
    }
    if (rc == 2) fprintf(stderr, "usage: smcfan set <fan> <rpm> | auto <fan> | auto-all\n");
    smc_close();
    return rc;
}
