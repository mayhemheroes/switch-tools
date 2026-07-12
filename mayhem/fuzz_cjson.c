#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "cJSON.h"

/* Fuzz the vendored cJSON parser that switch-tools uses to read the attacker-controlled
 * descriptor JSON in npdmtool/elf2kip. Parse a NUL-terminated copy of the input, then, if it
 * parsed, round-trip it through cJSON_Print and free everything — no harness-owned leaks. */
extern int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size);

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
    char *buf = (char *)malloc(size + 1);
    if (buf == NULL) {
        return 0;
    }
    memcpy(buf, data, size);
    buf[size] = '\0';

    cJSON *root = cJSON_Parse(buf);
    if (root != NULL) {
        char *printed = cJSON_Print(root);
        free(printed);
        cJSON_Delete(root);
    }

    free(buf);
    return 0;
}
