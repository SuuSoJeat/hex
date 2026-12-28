#include <stdint.h>
#include <stddef.h>
typedef struct HexASR HexASR;
HexASR *hex_asr_load(const uint8_t *, size_t, const uint8_t *, size_t);
void hex_asr_free(HexASR *);
// Language 0 = automatic, 1 = Khmer, 2 = English.
char *hex_asr_decode(const HexASR *, const float *, size_t, uint8_t language, uint8_t *detected);
void hex_asr_text_free(char *);
