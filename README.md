<div align="center">

<img src="assets/icon.png" alt="MemoScribe app icon" width="160">

# MemoScribe

### 100% free, local macOS voice memo transcription, speaker diarization, and AI summaries — no cloud, no subscriptions, no API keys.

[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-M1%2B-333333?logo=apple&logoColor=white)](#requirements)
[![Swift](https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white)](https://www.swift.org/)
[![Latest Release](https://img.shields.io/github/v/release/dwightrockwood-source/memoscribe?label=release&color=ff3b30)](https://github.com/dwightrockwood-source/memoscribe/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/dwightrockwood-source/memoscribe/total?color=blue)](https://github.com/dwightrockwood-source/memoscribe/releases)
[![100% Local](https://img.shields.io/badge/privacy-100%25%20local-2ea44f)](#-privacy--permissions)
[![License: MIT](https://img.shields.io/badge/license-MIT-yellow.svg)](LICENSE)
[![GitHub stars](https://img.shields.io/github/stars/dwightrockwood-source/memoscribe?style=social)](https://github.com/dwightrockwood-source/memoscribe/stargazers)

<br>

<a href="https://github.com/dwightrockwood-source/memoscribe/releases/latest"><img src="https://img.shields.io/badge/⬇%20Download%20Latest%20Release-MemoScribe%20for%20Mac-ff3b30?style=for-the-badge" alt="Download Latest Release"></a>

<br><br>

<img src="assets/preview.png" alt="MemoScribe showing a transcript with speaker labels, word-by-word playback highlighting, AI notes, and the Voice Memos picker" width="100%">

</div>

---

## ✨ Why MemoScribe?

Apple's Voice Memos app is great for recording, but turning those recordings into text usually means uploading them to a cloud service or paying for a subscription. **MemoScribe does it all on your Mac.**

| | |
|---|---|
| 🔒 **Private by design** | Audio, transcripts, and notes never leave your Mac. No accounts, no uploads, no telemetry. |
| 💸 **Free forever** | No subscriptions, no API keys, no usage limits. The AI models are free and open source. |
| ⚡ **Native and fast** | Built in Swift and SwiftUI, using Apple Silicon's GPU (Metal) for fast transcription. |
| 🧠 **Knows who said what** | Speaker diarization labels each part of the conversation, and you can rename speakers. |
| 📝 **Notes, not just text** | A local AI writes a summary, key points, and to-dos for every recording. |
| 🧩 **Open source** | Read the code, build it yourself, or contribute. |

---

## 🚀 Feature Highlights

| Feature | Details |
|---|---|
| 🎙️ **Fast local speech-to-text** | Powered by [whisper.cpp](https://github.com/ggml-org/whisper.cpp) with Metal acceleration. Pick the model size that fits your Mac. |
| 👥 **Multi-speaker diarization** | Powered by [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx). Detects speakers automatically (or set the number yourself) and lets you rename them. |
| 🧠 **Local AI summaries** | [Ollama](https://ollama.com) writes a **Summary**, **Key Points**, and **To-Dos** for each memo, all on-device. |
| 🔴 **Word-by-word synced playback** | Play the recording and the word being spoken lights up. Click any word to jump there. Waveform, skip ±15 s, and speed controls included. |
| 📥 **Apple Voice Memos picker** | Choose exactly which Voice Memos to transcribe, reorder them, and skip ones already done. Or drag and drop audio and video files (m4a, mp3, wav, aiff, and more). |
| 🔎 **Smart search** | Search what was said, the notes, and speaker names. It understands meaning, so "meeting about budget" can find the right memo. |
| 🤖 **Connect to AI (optional)** | Let an AI app like Claude Desktop or Cursor read and search your memos through a built-in MCP server or a local-only web API. |
| 📄 **Markdown output** | Every transcript is saved as a Markdown file in `Documents/MemoScribe`, easy to copy or share. |
| 🔄 **Automatic updates** | [Sparkle 2](https://sparkle-project.org) checks for new versions and installs them in one click, keeping your models, transcripts, and permissions. |

---

## 📦 Installation

### Option 1: Download (recommended)

1. Download **MemoScribe-x.y.z.dmg** from the [**latest release**](https://github.com/dwightrockwood-source/memoscribe/releases/latest).
2. Open the DMG and drag **MemoScribe** into **Applications**.
3. Open MemoScribe. Because the app is self-signed (not notarized by Apple), macOS may say it can't verify the developer. Click **Done**, then open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to MemoScribe. You only do this once.
4. Click **Set Up**. MemoScribe downloads its free AI models one time (about 2.7 GB with notes, or about 610 MB without). After that it works offline.

### Option 2: Build from source

```bash
git clone https://github.com/dwightrockwood-source/memoscribe.git
cd memoscribe
./get_deps.sh     # downloads Sparkle, sherpa-onnx, and builds whisper.cpp (one time)
./build.sh        # builds and signs MemoScribe.app
./make_dmg.sh     # optional: makes a drag-to-install MemoScribe.dmg
```

The built app is at `~/Library/Caches/memoscribe-build/memoscribe-build/MemoScribe.app`.
If you have a code-signing certificate named `MemoScribe Signing`, the build uses it; otherwise it signs ad-hoc automatically.

### Requirements

- A Mac with **Apple Silicon** (M1, M2, M3, M4, or newer)
- **macOS 13 Ventura** or newer
- About **3.5 GB** of free space for the models
- To build: Xcode Command Line Tools (`xcode-select --install`) and CMake (`brew install cmake`)

### Optional: AI notes with Ollama

Notes are optional. Transcripts and speaker labels work without them. If you checked **"Also write notes"** during setup, MemoScribe installs the free [Ollama](https://ollama.com) note writer and its model for you. You can also install Ollama yourself, or turn notes on later in **Settings**.

---

## 🔒 Privacy & Permissions

- **Everything stays on your Mac.** Recordings are transcribed locally, and notes are written by a local model. MemoScribe has no analytics and sends no telemetry.
- The only network use is the one-time model download and checking for app updates.
- **Full Disk Access** is only needed if you want MemoScribe to read your Voice Memos library directly, because macOS keeps Voice Memos private. If you'd rather not grant it, drag a recording out of Voice Memos onto MemoScribe instead.
- The optional local web API is **off by default**, only listens on your own Mac (`127.0.0.1`), and requires a key.
- **Gatekeeper note:** release builds are signed with a free self-signed certificate, so the first launch needs the one-time **Open Anyway** step above. Builds you compile yourself are signed the same way or ad-hoc.

---

## 🛠️ Usage Tips

- **Transcribe:** drag audio files onto the window, click **Choose Files…**, or click **Scan Voice Memos** and pick from the list.
- **Find things:** press **⌘F** to search all recordings.
- **Name speakers:** click a speaker label (with the pencil) above the transcript.
- **Settings:** **MemoScribe → Settings…** (or **⌘,**) for model size, language, number of speakers, and notes.
- **Updates:** **MemoScribe → Check for Updates…**

---

## 🤝 Contributing

Contributions are welcome! Bug reports, ideas, and pull requests all help. See [CONTRIBUTING.md](CONTRIBUTING.md).

If MemoScribe is useful to you, please consider giving it a ⭐. It helps other people find it.

## 🙏 Built With

[whisper.cpp](https://github.com/ggml-org/whisper.cpp) · [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) · [Ollama](https://ollama.com) · [Sparkle](https://sparkle-project.org) · SwiftUI

## 📄 License

[MIT](LICENSE) © 2026 Dwight Rockwood
