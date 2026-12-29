#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
revision=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
asr="$root/.build/tinyasr"
assets="$root/.build/Resources"
export TINYVOICE_BUNDLE_ID=${TINYVOICE_BUNDLE_ID:-org.example.tinyvoice}
export TINYVOICE_TEAM=${TINYVOICE_TEAM:-}

for tool in git rustup cargo xcodegen ffmpeg say; do
    command -v "$tool" >/dev/null || { echo "Missing tool: $tool (see README.md)" >&2; exit 1; }
done
mkdir -p "$assets" "$asr"
if [[ ! -d "$asr/.git" ]]; then
    git -C "$asr" init -q
    git -C "$asr" remote add origin https://github.com/dkaraush/tinyasr.git
    git -C "$asr" config remote.origin.promisor true
    git -C "$asr" config remote.origin.partialclonefilter blob:none
fi
# A full checkout downloads every language model.
if ! git -C "$asr" cat-file -e "$revision^{commit}" 2>/dev/null; then
    git -C "$asr" fetch --filter=blob:none --depth=1 origin "$revision"
fi
git -C "$asr" checkout -q "$revision" -- Cargo.toml src include LICENSE models/en-ru-uk.tzf.gz models/silero_vad.onnx.gz
git -C "$asr" apply "$root/Scripts/phrases.patch"
(
    cd "$asr/models"
    shasum -a 256 -c "$root/Scripts/models.sha256"
    gzip -dc en-ru-uk.tzf.gz > "$assets/en-ru-uk.tzf"
    gzip -dc silero_vad.onnx.gz > "$assets/silero_vad.onnx"
)
for arch in aarch64-apple-ios aarch64-apple-ios-sim; do
    rustup target add "$arch"
    cargo build --manifest-path "$asr/Cargo.toml" --release --features c-api --lib --target "$arch" --target-dir "$asr/target"
done

# Generate the demo locally, so the repository contains no recordings.
say -v "${TINYVOICE_VOICE:-Milena}" -o .build/example.aiff 'Проверь пайплайн в гитлаб и сделай мердж реквест'
ffmpeg -v error -y -i .build/example.aiff -ar 16000 -ac 1 -f f32le "$assets/00.pcm"
xcodegen generate
