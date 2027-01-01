// AgentPort adapter. The DSH JSONL file can hold many concatenated frames.
#include "lib/zstd.h"

void *port_zstd_open(void) {
    ZSTD_DStream *s = ZSTD_createDStream();
    if (s && (ZSTD_isError(ZSTD_initDStream(s)) ||
              ZSTD_isError(ZSTD_DCtx_setParameter(s, ZSTD_d_windowLogMax, 25)))) {
        ZSTD_freeDStream(s);
        return NULL;
    }
    return s;
}

int port_zstd_decode(void *stream, const void *src, size_t size, size_t *used,
                     void *dst, size_t capacity, size_t *written) {
    ZSTD_inBuffer in = { src, size, *used };
    ZSTD_outBuffer out = { dst, capacity, 0 };
    size_t status = ZSTD_decompressStream(stream, &out, &in);
    if (ZSTD_isError(status)) return -1;
    *used = in.pos;
    *written = out.pos;
    return status == 0 ? 0 : 1;
}

void port_zstd_close(void *stream) {
    ZSTD_freeDStream(stream);
}
