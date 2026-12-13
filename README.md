# Codie Reader

An Android ebook reader (EPUB + PDF) where **Codie**, the AI companion on your
**CODE27**, reads along with you, even when you're away from home.

- **Companion dock**: a strip under the book with Codie's portrait and her latest words. Interjections, chat replies and answers stream into it as she speaks; tap it to open the full chat.
- **Ask about a selection**: select text, then tap **Ask Codie**.
- **Codie's real voice**: replies and interjections are spoken in Codie's own voice, streamed from CODE27 to the phone. Replay any reply from the dock or the chat.
- **Read aloud**: the phone's text-to-speech reads the book, turning pages automatically.
- **Casual interjections**: short reactions while you read, at a frequency you choose in Settings.
- **Memories**: notable moments per book are summarized and stored locally, so Codie can call back to them later.
- **Easy page turns**: swipe, or tap the left or right edge of the page.

The repository has two apps and a shared package:

| Folder | What it is |
|---|---|
| `lib/` | **Codie Reader**, the Android app |
| `apps/codie_bridge/` | **Codie Bridge**, a small Windows app that lets the phone reach CODE27 from anywhere |
| `packages/codie_bridge_core/` | Pure-Dart networking shared by both (see its README) |

Downloads are on the [Releases](../../releases) page.

## Getting started

1. **On your home PC** (same network as CODE27): run **Codie Bridge**. It finds your CODE27, starts an encrypted server on port 47827 and publishes its address.
2. **Open port 47827 on your router.** The bridge tries UPnP first; if your router doesn't support it, forward TCP 47827 to the PC manually. The bridge's window tells you whether it worked.
3. **On your phone**: install the APK, open **Settings → CODE27 connection → Home bridge**, and tap **Scan setup code**. Scan the QR code from the bridge's **Show setup code** button.
4. **Pair**: tap **Pair with CODE27**. CODIE shows a six-digit code on its screen; enter it in the app. The pairing is permanent, and Settings shows its type.
5. Tap **Test connection**. It says whether it reached CODE27 through the bridge on home Wi-Fi or over the internet.

The PC must stay on, with the bridge running, for the phone to reach Codie when you're out.

**Direct address mode** (Settings → CODE27 connection → Direct address) skips the bridge: enter CODE27's address, e.g. `http://192.168.1.242:8081` on home Wi-Fi or a Tailscale/VPN address.

## How the bridge works

There is no server in the middle and no account to make. Everything runs on your own PC:

- **Encrypted, pinned connection.** The bridge makes its own TLS certificate. The setup code carries the certificate's fingerprint, so the phone talks only to your bridge.
- **Access token.** The setup code also carries a random secret; the bridge rejects any request without it. Keep the setup code private: show it only to your own phone.
- **Finding the PC from anywhere.** The bridge publishes its current address, encrypted with the token, as a signed record on the public BitTorrent DHT (BEP 44). The phone looks it up when the home IP changes. On home Wi-Fi the phone connects to the PC directly.
- **Transparent proxy.** Requests are still signed by the phone with CODE27's own pairing secret, so the bridge can't change them, and CODE27 checks every one as usual.

## Using CODE27
The app is for reading and talking with Codie **while away from the physical CODE27**. Nothing is ever played or spoken on the device; all audio, including Codie's real voice, plays on the phone. It uses the CODE27 Local Network API (`/v1/api`, spec v1).

**Note:** CODE27's own admission rules still apply. If the device is locked, or its screen-off policy blocks conversation, turns fail with `DEVICE_BLOCKED`. Test connection reports this.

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

Plain HTTP to CODE27 is allowed (`android/app/src/main/res/xml/network_security_config.xml`) for direct mode on home Wi-Fi or a VPN. Bridge mode always uses the bridge's pinned TLS.

## Architecture
Flutter + Riverpod + go_router + drift (SQLite). The code is organized by feature, so new features plug in without touching existing ones.

```
lib/
  app/                  app shell, theme (AppTheme, built from the accent colour), route table
  core/                 settings, base-URL helper, database (versioned migrations)
  integrations/codie/   CodieApi interface, mock, prompt builder
    code27/             signed client, HMAC signer, pairing, credentials, CodieApi impl, bridge link
  features/
    library/            import / shelf / covers & metadata (epub_metadata.dart is pure Dart)
    reader/             BookReaderHandle contract + epub/ and pdf/ adapters + reader shell
    companion/          per-book CompanionSession orchestrator, companion dock, chat sheet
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

Release signing: create `android/key.properties` (git-ignored) with `storeFile`, `storePassword`, `keyAlias` and `keyPassword`. Without it, release builds are signed with the debug key, which is fine for local testing. Published releases must always use the same key, or phones can't install updates over the old version.

### Codie Bridge (Windows)
Needs Visual Studio Build Tools ("Desktop development with C++").

```sh
cd apps/codie_bridge
flutter build windows --release     # → build/windows/x64/runner/Release/
```

Ship the whole `Release` folder (the exe needs its DLLs and `data/`). The bridge keeps its identity in `%APPDATA%\CodieBridge\bridge.json` and logs to `bridge.log` next to it.

### Tests
`flutter test` needs a host C compiler, because pdfrx compiles a small native helper for the test host. On Windows, install Visual Studio Build Tools with the "Desktop development with C++" workload. Android builds don't need this, since they use the NDK.

## License

[MIT](LICENSE)
