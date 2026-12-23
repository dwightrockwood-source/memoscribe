# Contributing to MemoScribe

Thanks for your interest in MemoScribe! Contributions of all kinds are welcome.

## Ways to help

- 🐞 **Report a bug:** open an [issue](https://github.com/dwightrockwood-source/memoscribe/issues) with your macOS version, Mac model, and steps to reproduce.
- 💡 **Suggest a feature:** open an issue and describe what you'd like and why.
- 🔧 **Send a pull request:** fixes, improvements, and docs are all appreciated.

## Building locally

You need an Apple Silicon Mac with macOS 13+, the Xcode Command Line Tools, and CMake.

```bash
./get_deps.sh
./build.sh
```

The app is built to `~/Library/Caches/memoscribe-build/memoscribe-build/MemoScribe.app`.

## Pull request guidelines

1. Fork the repo and create a branch for your change.
2. Keep the style of the existing Swift code.
3. Make sure `./build.sh` succeeds.
4. **Never commit** signing certificates, keychains, private keys, AI model files, recordings, or transcripts.
5. Describe what changed and how you tested it.

## Code of conduct

Be kind and respectful. Everyone is welcome here.
