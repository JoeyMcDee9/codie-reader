# codie_bridge_core

Pure-Dart networking shared by Codie Reader and Codie Bridge:

- `BridgeProxy`: HTTPS/WebSocket proxy in front of CODE27, gated by the bridge token.
- `BridgeIdentity` / `BridgeSetupCode`: the bridge's keys and self-signed certificate, and the `codiebridge:` setup code.
- `DhtClient` / `AddressRecordCodec`: BEP 44 mutable items on the BitTorrent DHT, holding the bridge's address encrypted with a key derived from the token.
- `UpnpGateway`: router port mapping.
- `BridgeService`: everything the bridge app runs.
- `BridgeResolver`: how the phone finds the bridge (home network, then the cached address, then the DHT).

`dart test` runs the unit tests, including the official BEP 44 test vectors. `bin/` has developer probes for the DHT, UPnP and end-to-end connections.
