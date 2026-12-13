/// Serverless remote access to a CODE27 through a home PC bridge.
///
/// Bridge side: [BridgeService] (proxy + UPnP + DHT publishing).
/// Phone side: [BridgeSetupCode], [BridgeResolver], [pinnedHttpClient].
library;

export 'src/address_record.dart' show BridgeAddress, AddressRecordCodec, bridgeDhtSalt;
export 'src/bridge_client.dart';
export 'src/bridge_service.dart';
export 'src/dht.dart' show DhtClient, DhtResult, MutableItem;
export 'src/identity.dart';
export 'src/net_info.dart' show DiscoveredDevice, discoverCode27, globalIPv6, defaultGateways;
export 'src/proxy.dart' show bridgeTokenHeader, ProxyEvent;
export 'src/upnp.dart' show UpnpGateway, UpnpException, isNonPublicIPv4;
