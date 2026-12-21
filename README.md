# llamaWhisper

Record a meeting, transcribe a file or dictate directly into a text field. Speech recognition runs on your Mac. Once you’ve downloaded a model, you can work offline.

**[Download llamaWhisper for Mac](https://github.com/nathanhunter15/llamaWhisper/releases/download/v0.1.2/llamaWhisper-0.1.2-macOS-arm64.zip)** · [Release notes and checksum](https://github.com/nathanhunter15/llamaWhisper/releases/tag/v0.1.2)

Requires **Apple silicon** (M1 or newer) and **macOS 15 or later**. Check **Apple menu → About This Mac** if you’re unsure. Intel Macs aren’t supported.

![llamaWhisper Home with Voice memo, Meeting, Transcribe files and Dictation](docs/home.png)

## Install

1. Download the app ZIP above. Double-click it if your browser hasn’t already unpacked it.
2. Drag **llamaWhisper** into **Applications**. Open it from there.
3. This release has an ad hoc signature and hasn’t been notarized by Apple. If macOS says it can’t verify the developer, dismiss the alert. Only if you trust this download, go to **System Settings → Privacy & Security**, find llamaWhisper under **Security** and choose **Open Anyway**. Follow [Apple’s instructions](https://support.apple.com/en-us/102445). Stop if macOS reports malware or a damaged app.

## Get your first transcript

On the setup screen, allow **Microphone** for voice memos. If you only want to transcribe files, you can skip all permissions. Click **Continue**.

On **Home**, download **Parakeet v3** (about 483 MB). Wait for the download to finish. You can choose other models under **Models**, including Whisper large-v3 Turbo.

- **Try a memo.** Click **Voice memo**, enter a title if you like, then **Start recording**. Speak a sentence and click **Finish**. Your memo and transcript appear in **Recordings**.
- **Try a file.** Drop an audio or video file onto the window.
- **Record a call.** Ask everyone before recording. Choose **Meeting → Mic + Mac audio** and allow **Mac audio** in **Settings → Permissions**. Headphones help prevent echoes.

During a longer recording, click **Checkpoint** to transcribe what you’ve said so far while the next section records. Audio saves as you speak. If the app closes unexpectedly, reopen it to recover the audio already written to disk.

## Dictate in another app

1. Open **Settings → Permissions** in llamaWhisper. Allow **Microphone** and **Dictation in other apps**. The second permission lets llamaWhisper detect the shortcut and paste into the active text field. It gives the app broad control over other apps, so only enable it if you want this feature.
2. In **Settings → Dictation**, choose **Fn (Globe)** and **Press to start and stop**. If Fn brings up emoji, set **System Settings → Keyboard → Press Globe key to → Do Nothing** and turn off conflicting Fn shortcuts. You can also choose **Right Option** or **Right Control**.
3. Keep llamaWhisper running. Click in a blank note, tap your shortcut, speak, then tap it again. If the text doesn’t appear, look in **Dictations** and recheck the permissions.

In **Dictations**, ⌘-click to pick individual entries or Shift-click for a range. **Group** creates a recording in chronological order with an editable section for each dictation. The originals stay in Dictations.

## Dictation timing

llamaWhisper starts preparing the selected model when dictation starts. With Parakeet, it also transcribes completed sections as you speak, starting just after two minutes. It uses the same audio boundaries as a full pass. Your audio continues to save to disk. The app sends the text once, after you stop. If a background pass fails, it retries from the saved audio.

Open **Settings → Dictation → Dictation timing** to see new dictations. Click a row for details. **After stop** measures time from the stop request until the app sends the paste command, copies the text or saves the result. The receiving app may take longer to display it. **Transcription** includes processing done while recording. Model preparation and recording can overlap, so the times don’t add up to the wait.

**Copy CSV** copies timing data for the listed dictations, including dates, models, dictionary entry counts and outcomes. It excludes text, audio, dictionary contents and destination apps. Timings stay with their dictations and disappear from the list when those dictations are removed. Canceled recordings that are discarded have no log.

To compare results, switch **Transcribe long dictations while I speak** or **Use Dictionary for dictation** off in Settings. Changes apply to the next dictation. They leave your saved words and meeting settings alone.

## Dictionary

Open **Settings → Dictionary**. Type the spelling you want, then press Return or click **Add**. For recurring mistakes, enter the versions you see in transcripts in the second field, separated by commas. For example, enter **ChatGPT** and **Chat GPT, Chat G P T**. Click a saved word to edit it. Select a name from **People** to review it before adding it.

The dictionary matches whole words and phrases regardless of capitalization. It works locally across models for new dictations, recordings and imports. The first 100 entries also guide Parakeet v3 during recognition. Use distinctive phrases to avoid changing ordinary words.

Select text in a passage and choose **Add to Dictionary** from the passage menu to save a correction. For existing text, choose **More (…) → Apply Dictionary**. This creates a new version for each changed section. Use **Transcript versions** to switch back.

## Speaker names and privacy

For meetings, download **Speaker recognition** under **Models**. Use **People → Add person** to record a short sample with permission. Once the model is installed, speaker matching is on by default for new recordings and imports. Switch it off under **People** or use **Separate speakers** for a single recording. Click a suggested name to confirm or correct it. If you see **Add to People**, you can save the speaker’s voice directly from the transcript with their permission. Check the suggested names before sharing a transcript.

Models download from Hugging Face. Recordings, transcripts and saved voice profiles live in `~/Library/Application Support/llamaWhisper/`. Use **Settings → Show library in Finder** to locate the recordings. Keep a backup of anything important. Pasting or exporting text shares it with the destination you choose.

If you replace the app with a newer build, finish recording and quit first. Check **Settings → Permissions** after reopening. If dictation access looks enabled in macOS but the app still asks for it, remove the old llamaWhisper entry in that permission pane and add the copy in Applications.

Third-party notices are available in **Settings → Show licences**.

## Build from source

On an Apple silicon Mac with the Swift 6 toolchain and a macOS 15 SDK or newer, run `Scripts/check.sh` from the repository root. It runs the tests, builds `dist/llamaWhisper.app` and verifies the bundle. Swift Package Manager fetches the pinned dependencies on the first build.

To create a ZIP from a clean commit, run `Scripts/release.sh`. It builds in a temporary directory and writes the app archive and `SHA256SUMS` to `dist/`. For Developer ID distribution, set `SIGN_IDENTITY` and `NOTARY_PROFILE` to your signing identity and notarytool keychain profile, then run `Scripts/release.sh --notarize`.

Some integration tests use optional local fixtures. Set `LLAMA_LATENCY_FIXTURE` to a four-minute 16 kHz mono PCM16 WAV with speech throughout for the background comparison, `LLAMA_DICTATION_FIXTURE` to a 16 kHz mono WAV containing speech, `LLAMA_AUDIO_FIXTURE` to a longer speech recording and `LLAMA_VOICE_FIXTURES` to a directory containing `first.aiff`, `second.aiff` and `long.wav` (both voices in order). See the tests for model and fixture requirements. Use test audio you have permission to process.
