#include <stdint.h>
#include <stddef.h>
typedef struct HexASR HexASR;
HexASR *hex_asr_load(const uint8_t *, size_t, const uint8_t *, size_t);
void hex_asr_free(HexASR *);
// Dominant language 1 = Khmer, 2 = English.
char *hex_asr_decode(const HexASR *, const float *, size_t, uint8_t *detected);
void hex_asr_text_free(char *);

typedef struct HexASRStream HexASRStream;
// A stream borrows its model. Free it before freeing the model.
HexASRStream *hex_asr_stream_new(const HexASR *);
char *hex_asr_stream_push(HexASRStream *, const float *, size_t);
void hex_asr_stream_free(HexASRStream *);
