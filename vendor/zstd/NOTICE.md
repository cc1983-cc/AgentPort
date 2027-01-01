# Zstandard decoder

AgentPort uses the unmodified decoder and common C code from [Zstandard v1.6.0](https://github.com/facebook/zstd/releases/tag/v1.6.0), under the BSD terms in LICENSE. Upstream archive: https://github.com/facebook/zstd/releases/download/v1.6.0/zstd-1.6.0.tar.gz. Verified archive SHA-256: `2ba599ae2a257976278e7e71e998433a387bfd18aa7b78678229fd5d84f5e9b8` (GitHub release metadata). Only LICENSE, lib/zstd{,_errors}.h, and the lib/common and lib/decompress C/H sources except pool and threading are retained. No downloaded build scripts, CLI, legacy codecs, encoders or assembly are used.

The small adapter `port_decoder.c` and `tests/zstd.sh` are written for AgentPort. The adapter limits the decoder window to 32 MiB. Transcript.swift separately caps decoded input and displayed content. Redistribute the BSD license notice with the binary, including portable copies.
