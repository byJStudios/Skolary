// Coarse allowlisted values only. Raw user agent never persisted/transmitted.
// Desktop-style iPad UAs require the MacIntel + multitouch heuristic.
// Neither hardware model nor OS version is inferred from screen dimensions.
String classifyProductBrowser(
  String agent, {
  String navigatorPlatform = '',
  int maxTouchPoints = 0,
  bool? standalone,
}) {
  final ua = agent.toLowerCase();
  final mac = ua.contains('macintosh') || ua.contains('mac os');
  final ipad =
      ua.contains('ipad') ||
      (mac &&
          navigatorPlatform.toLowerCase() == 'macintel' &&
          maxTouchPoints > 1);
  final iphone = ua.contains('iphone') && !ipad;
  final ipod = ua.contains('ipod') && !ipad;
  final android = ua.contains('android');
  final appleMobile = !android && (ipad || iphone || ipod);
  final browser =
      ua.contains('edg/') || ua.contains('edga/') || ua.contains('edgios/')
      ? 'Edge'
      : ua.contains('samsungbrowser/')
      ? 'Samsung Internet'
      : ua.contains('firefox/') || ua.contains('fxios/')
      ? 'Firefox'
      : ua.contains('chrome/') || ua.contains('crios/')
      ? 'Chrome'
      : ua.contains('safari/')
      ? 'Safari'
      : appleMobile && ua.contains('applewebkit')
      ? 'WebKit'
      : 'Browser';
  final os = android
      ? 'Android'
      : ipad
      ? 'iPadOS'
      : iphone
      ? 'iPhone / iOS'
      : ipod
      ? 'iPod / iOS'
      : ua.contains('windows')
      ? 'Windows'
      : mac
      ? 'macOS'
      : ua.contains('linux')
      ? 'Linux'
      : 'Other';
  final mode = standalone == null
      ? ''
      : standalone
      ? ' / Installed'
      : ' / Tab';
  return '$browser / $os$mode';
}
