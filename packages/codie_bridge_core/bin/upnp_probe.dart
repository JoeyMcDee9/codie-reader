import 'package:codie_bridge_core/src/upnp.dart';

Future<void> main() async {
  final gw = await UpnpGateway.discover();
  if (gw == null) { print('No UPnP gateway found'); return; }
  print('gateway: ${gw.friendlyName} ${gw.serviceType} ${gw.controlUrl} local=${gw.localAddress.address}');
  final ext = await gw.externalAddress();
  print('external: ${ext?.address} nonPublic=${ext == null ? null : isNonPublicIPv4(ext)}');
  try {
    await gw.addTcpMapping(externalPort: 47827, internalPort: 47827, description: 'Codie bridge probe', leaseSeconds: 120);
    print('mapping added');
    await gw.deleteTcpMapping(47827);
    print('mapping deleted');
  } catch (e) { print(e); }
}
