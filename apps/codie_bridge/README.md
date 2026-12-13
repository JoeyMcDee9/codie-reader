# Codie Bridge

A small Windows app that lets **Codie Reader** reach your CODE27 from anywhere, without Tailscale or any third-party server.

Run it on a PC on the same network as CODE27 and leave it running. Setup steps are in the [main README](../../README.md#getting-started).

## What the window shows
- **CODE27**: the device it forwards to. **Change** searches your network, or lets you type an address.
- **Bridge server**: the encrypted server on port 47827.
- **Router port**: whether the port is open to the internet (UPnP, or a manual forward the bridge confirmed).
- **Address published**: whether the encrypted address record is on the DHT, so the phone can find the PC when your home IP changes.
- **Setup code**: the QR code to scan in Codie Reader. It contains the bridge's access token, so only show it to your own phone.

## Files
- `%APPDATA%\CodieBridge\bridge.json`: the bridge's identity (certificate, signing key and access token). Deleting it makes a new identity, and every phone has to scan the new setup code.
- `%APPDATA%\CodieBridge\bridge.log`: the activity log.

## Firewall
Windows asks to allow the bridge the first time it runs. Allow it on private and public networks, or add an inbound rule for TCP 47827.

## Building
```sh
flutter build windows --release
```
Distribute the whole `build/windows/x64/runner/Release/` folder.
