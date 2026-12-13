/// Normalizes a user-entered CODE27 address: adds http:// if missing and
/// strips trailing slashes. CODE27 is usually reached at its Tailscale /
/// LAN IP over plain HTTP (tailnet traffic is already WireGuard-encrypted).
String normalizeBaseUrl(String input) {
  var url = input.trim();
  if (url.isEmpty) return url;
  if (!url.startsWith(RegExp(r'https?://'))) url = 'http://$url';
  while (url.endsWith('/')) {
    url = url.substring(0, url.length - 1);
  }
  // Users may paste the API root; the client adds /v1/api itself.
  if (url.endsWith('/v1/api')) url = url.substring(0, url.length - '/v1/api'.length);
  return url;
}
