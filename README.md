# Codie Reader

An Android ebook reader (EPUB + PDF) where the **Codie** AI companion on your
**CODE27** reads with you:

- **Avatar card**: Codie's portrait plus a live idle / thinking / talking badge (the animated character is on CODE27's own screen). Drag it anywhere; double-tap to collapse it.
- **Ask about a selection**: select text, then tap **Ask Codie**.
- **Codie's real voice**: replies and interjections are spoken in Codie's own TTS voice, streamed from CODE27 to the phone. Tap a reply to replay it.
- **Read aloud**: the phone's text-to-speech reads the book, turning pages automatically.
- **Casual interjections**: short reactions while you read, at a frequency you choose in Settings.
- **Memories**: notable moments per book are summarized and stored locally, so Codie can call back to them later.

## Connecting to CODE27 (Tailscale)
The app is for reading and talking with Codie **while away from the physical CODE27**. It reaches the device remotely over Tailscale and the CODE27 Local Network API (`/v1/api`, spec v1). Nothing is ever played or spoken on the device; all audio, including Codie's real voice, plays on the phone.

**Note:** CODE27's own admission rules still apply. If the device is locked, or its screen-off policy blocks conversation, turns fail with `DEVICE_BLOCKED`. Test connection reports this.

1. Connect Tailscale on the phone so the CODE27's IP is reachable.
2. In **Settings**, enter the address, e.g. `http://100.x.y.z:8081` (Tailscale IP) or `http://192.168.1.242:8081` (LAN).
3. Tap **Pair with CODE27**. CODIE shows a six-digit code; enter it in the app. The app receives a permanent `local_secret`, which is kept in Android secure storage.
4. Tap **Test connection** to check reachability, then whether the device can talk right now (locked, screen off and so on).

How the app uses the API:

| Feature | Endpoint |
|---|---|
| Chat, Ask Codie, interjections, memory summaries | `POST /data/user/chat/turns` (text input), polled with `GET /chat/turns/{id}` |
| Codie's real voice on the phone | `output.speech = "client"` + `/v1/ws/chat/turns/{id}/audio` |
| Text-only turns (summaries; voice off) | `output.speech = "none"` |
| Avatar card portrait | `GET /data/user/slot`, then the outfit thumbnail or the original-portrait manifest |
| Avatar state badge | `GET /data/user/conversation/state`, every 2 s |
| Current character slot | `GET /data/user/slot` (cached 30 s, refetched on `SLOT_MISMATCH`) |

What each kind of turn saves on the device (`retention`):
- Chat and Ask Codie use `full`, so they feed Codie's own long-term memory and diary.
- Interjections use `chat`.
- Internal memory-summary prompts use `none`.

Every request is signed with the LocalHMAC contract: `METHOD|PATH|TIMESTAMP|NONCE|PAYLOAD_MODE|BODY_HASH|USER_ID`, HMAC-SHA256 with the `local_secret` as key. The code is in `lib/integrations/codie/code27/`.

> **Verified live against a CODE27 (firmware 261125204) on 2026-12-11.** These details aren't spelled out in the spec:
> - **Port:** the API is on port `8081` (e.g. `http://192.168.1.242:8081`).
> - **Payload mode values:** `X-Local-Payload-Mode` is `json` for JSON bodies and `empty` for empty ones.
> - **User ID:** `/auth/pair/confirm` doesn't return `user_id`. Use the one from `/auth/bootstrap`.
> - **WebSocket auth:** the signature goes in snake_case query parameters (`timestamp`, `nonce`, `payload_mode`, `body_hash`, `user_id`, `session_id`, `sig`), signed over the WebSocket path with an empty-body hash. Other names get `401 Missing websocket auth query`.
> - **Voice acknowledgement:** send exactly one `audio.ack`, after `audio.end`, with the final sequence. Acking earlier (e.g. at `audio.segment.end`) fails the turn with `INVALID_TURN_STATE`.
> - **Voice format:** MP3, 44.1 kHz mono, about one segment per sentence. The text reply arrives in roughly 2 s.

Plain HTTP is allowed (`android/app/src/main/res/xml/network_security_config.xml`) because tailnet traffic is already WireGuard-encrypted.

## Architecture
Flutter + Riverpod + go_router + drift (SQLite). The code is organized by feature, so new features plug in without touching existing ones.

```
lib/
  app/                  app shell, theme (AppTheme, built from the accent colour), route table
  core/                 settings, base-URL helper, database (versioned migrations)
  integrations/codie/   CodieApi interface, mock, prompt builder
    code27/             signed client, HMAC signer, pairing, credentials, CodieApi impl
  features/
    library/            import / shelf / covers & metadata (epub_metadata.dart is pure Dart)
    reader/             BookReaderHandle contract + epub/ and pdf/ adapters + reader shell
    companion/          per-book CompanionSession orchestrator, avatar overlay, chat sheet
    interjection/       ReadingContextTracker, InterjectionEngine, memories
    narration/          VoicePlayer (Codie's streamed voice), SpeechService (phone TTS), sentence splitter
    settings/           settings screen (appearance, CODE27, companion, read-aloud, developer)
    dev/                developer tools sheet (shown in the reader when Developer mode is on)
```

Extension points:
- **New AI backend or endpoint change.** Features depend only on the `CodieApi` interface. The CODE27 specifics live in `integrations/codie/code27/` (client, signer, pairing, API mapping). The API also exposes alarms, memos, music, lights, diary and memory cards; each would be a new feature folder calling `Code27Client`.
- **New book format.** Implement `BookReaderHandle` and report pages through `ReaderCallbacks`, then add a case in `reader_screen.dart`.
- **New feature.** Add a folder under `lib/features/` and a route in `lib/app/router.dart`.
- **Database changes.** Edit `core/db/app_database.dart`, bump `schemaVersion`, add a migration step, then run `dart run build_runner build`.

## Appearance and developer mode
- **Theme.** Settings → Appearance picks light, dark or system, one of seven accent colours, and an optional pure-black dark mode. The whole UI is generated from the accent's Material 3 colour scheme in `app/theme.dart`.
- **Covers.** Imported EPUBs use their embedded cover, title and author; PDFs use page 1 as the cover. Books without a cover get a generated one. Books imported before covers existed get theirs on the next app start (`coverPath`: null means not tried yet, '' means the book has none).
- **Developer mode** (Settings → Developer) adds a developer-tools button to the reader. It can force an interjection or a memory summary and shows the counters behind automatic interjections, plus the saved memories (which can be deleted).

## Building
Toolchain on this machine: Flutter at `C:\dev\flutter`, JDK at `C:\dev\jdk`, and the Android SDK at `%LOCALAPPDATA%\Android\Sdk`.

```sh
flutter pub get
dart run build_runner build         # after DB schema changes
flutter build apk --release         # → build/app/outputs/flutter-apk/app-release.apk
adb install build/app/outputs/flutter-apk/app-release.apk
```

Release signing: create `android/key.properties` (git-ignored) with `storeFile`, `storePassword`, `keyAlias` and `keyPassword`. Without it, release builds are signed with the debug key, which is fine for sideloading.

### Tests
`flutter test` needs a host C compiler, because pdfrx compiles a small native helper for the test host. On Windows, install Visual Studio Build Tools with the "Desktop development with C++" workload. Android builds don't need this, since they use the NDK.
