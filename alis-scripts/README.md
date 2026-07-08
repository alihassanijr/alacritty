# alis-scripts

Rootless cargo + alacritty build. Run all from repo root (tot).

```sh
./alis-scripts/setup-cargo.sh [dir]      # install cargo into dir (default build/cargo)
source build/cargo/activate              # cargo on PATH
./alis-scripts/build-alacritty.sh [dir]  # build → target/release/alacritty
```

- No root. Everything in `dir`.
- Needs Xcode CLT: `xcode-select --install`.
- Cleanup: `rm -rf build/cargo target`

## Build .app bundle

`build-alacritty.sh` makes a raw binary (runs, but not a real macOS app). For a
double-clickable `Alacritty.app`:

```sh
source build/cargo/activate
make app             # → target/release/osx/Alacritty.app  (native)
make app-universal   # x86_64 + arm64
```

Needs `scdoc` for manpages: `brew install scdoc`. No scdoc → bundle by hand:

```sh
cargo build --release
APP=target/release/osx/Alacritty.app
rm -rf target/release/osx && mkdir -p target/release/osx
cp -R extra/osx/Alacritty.app "$APP"
mkdir -p "$APP/Contents/MacOS"
cp target/release/alacritty "$APP/Contents/MacOS/"
codesign --force --deep --sign - "$APP"
```
