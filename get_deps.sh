#!/bin/bash
# One-time: downloads and builds the helper tools MemoScribe bundles
# (whisper.cpp, sherpa-onnx and the Sparkle 2 updater framework).
set -e
DEPS="${MEMOSCRIBE_DEPS:-$HOME/Library/Caches/memoscribe-build}"; mkdir -p "$DEPS" && cd "$DEPS"
SPARKLE_VERSION=2.11.0
if [ ! -d "$DEPS/sparkle/Sparkle.framework" ]; then
  mkdir -p "$DEPS/sparkle"
  curl -sL -o sparkle.tar.xz "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz"
  tar xJf sparkle.tar.xz -C "$DEPS/sparkle"
fi
if [ ! -d sherpa-onnx-v2.0.3-osx-arm64-shared-no-tts ]; then
  curl -sL -o sherpa.tar.bz2 https://github.com/k2-fsa/sherpa-onnx/releases/download/v2.0.3/sherpa-onnx-v2.0.3-osx-arm64-shared-no-tts.tar.bz2
  tar xjf sherpa.tar.bz2
fi
if [ ! -f whisper.cpp/build/bin/whisper-cli ]; then
  [ -d whisper.cpp ] || git clone -q --depth 1 --branch v1.9.6 https://github.com/ggml-org/whisper.cpp
  cd whisper.cpp && cmake -B build -DBUILD_SHARED_LIBS=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DWHISPER_BUILD_TESTS=OFF -DGGML_NATIVE=OFF -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 -DCMAKE_BUILD_TYPE=Release
  cmake --build build -j 8 --target whisper-cli
fi
echo "deps ready"
