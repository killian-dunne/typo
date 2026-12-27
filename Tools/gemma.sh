#!/bin/bash
# Sourced by build.sh. Fetches and builds llama.cpp and the model.
g=.build/gemma
src="$g/llama.cpp-b13584"
# Sources/Model.swift holds the model's address and fingerprint.
address=$(sed -n 's/.*source: URL(string: "\(.*\)")!.*/\1/p' Sources/Model.swift)
digest=$(sed -n 's/.*digest: "\([0-9a-f]*\)".*/\1/p' Sources/Model.swift)
model="$g/$(basename "$address")"
mkdir -p "$g"

fetch_verified() {
    local url="$1" target="$2" digest="$3"
    # Hashing 3.3 GB on every build is slow. Check once, then trust the mark.
    [[ -f "$target.ok" && "$target.ok" -nt "$target" && "$(cat "$target.ok")" == "$digest" ]] && return
    if [[ -f "$target" ]]; then
        echo "$digest  $target" | shasum -a 256 -c -
    else
        curl -fsSL "$url" -o "$target.part"
        echo "$digest  $target.part" | shasum -a 256 -c -
        mv "$target.part" "$target"
    fi
    echo "$digest" > "$target.ok"
}

# 3.3 GB. The download happens once.
fetch_verified "$address" "$model" "$digest"
fetch_verified "https://codeload.github.com/ggml-org/llama.cpp/tar.gz/refs/tags/b13584" \
    "$g/llama.tar.gz" 0aaaef1698fda4956c97ab734d4d9419a65f10d683cfee9fb563f367474e9085
if [[ ! -d "$src" ]]; then tar -C "$g" -xzf "$g/llama.tar.gz"; fi
cmake="$g/tools/cmake/data/bin/cmake"
if [[ ! -x "$cmake" ]]; then uv pip install --target "$g/tools" 'cmake==3.31.6'; fi
# Keep this Mac's folder names out of the app.
map="-ffile-prefix-map=$PWD/$g/="
private=(-DCMAKE_C_FLAGS="$map" -DCMAKE_CXX_FLAGS="$map" -DCMAKE_OBJC_FLAGS="$map" -DCMAKE_ASM_FLAGS="$map")
# The same build runs on every Apple chip from the M1 up.
"$cmake" -S "$src" -B "$g/portable" -DCMAKE_BUILD_TYPE=Release "${private[@]}" -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 \
    -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON \
    -DGGML_OPENMP=OFF -DGGML_BLAS=OFF -DGGML_ACCELERATE=ON -DLLAMA_BUILD_COMMON=OFF \
    -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_TOOLS=OFF -DLLAMA_BUILD_SERVER=OFF
"$cmake" --build "$g/portable" --target llama -j 6
clang++ -O3 -std=c++17 -I"$src/include" -I"$src/ggml/include" -c Sources/GemmaBridge.cpp -o "$g/bridge.o"
lib="$g/portable/ggml/src"
header=Sources/GemmaBridge.h
flags+=(Sources/Gemma.swift "$g/bridge.o"
        "$g/portable/src/libllama.a" "$lib/libggml.a" "$lib/libggml-base.a" "$lib/libggml-cpu.a"
        "$lib/ggml-metal/libggml-metal.a" -lc++ -framework Metal -framework MetalKit -framework Accelerate)
