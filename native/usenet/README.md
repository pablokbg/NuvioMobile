# Nuvio Usenet engine dependency

The Go engine is maintained in https://github.com/NuvioMedia/nuvio-usenet-engine,
the same engine that NuvioTV uses. This directory contains only the pinned source
revision and the license notices. No Go engine source is embedded.

iOS links the engine as a static library. `scripts/prepare-ios-dependencies.sh`
downloads the pinned release and verifies its SHA-256 checksum.
