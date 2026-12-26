import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:http_parser/http_parser.dart';
import 'package:xml/xml.dart';
import 'catalog.dart';
import 'json.dart';
import 'models.dart';
import 'song_details.dart';

class Feed {
  final Json metadata;
  final List<Track> episodes;

  /// Chapters by episode: written in the feed, or [url], a file that has them.
  final Map<String, ({List<Chapter> list, String url})> chapters;
  Feed(this.metadata, this.episodes, [this.chapters = const {}]);
}

/// The address a show on YouTube Music is kept under. Subscriptions go by an
/// address in every version of Breeze, and this one opens in a browser too.
String youtubeShowUrl(String id) =>
    'https://music.youtube.com/playlist?list=${id.substring(4)}';

/// The address of a suggested show: on YouTube Music, or its own feed.
String? showAddress(CatalogEntity show) => show.id.startsWith('MPSP')
    ? youtubeShowUrl(show.id)
    : show.id.startsWith('https://')
    ? show.id
    : null;

/// The show such an address, or a link to a YouTube playlist, stands for.
String? youtubeShowOf(String url) {
  final u = Uri.tryParse(url.trim()), list = u?.queryParameters['list'] ?? '';
  return u != null &&
          RegExp(r'^(www\.|m\.|music\.)?youtube\.com$').hasMatch(u.host) &&
          RegExp(r'^PL[\w-]{1,150}$').hasMatch(list)
      ? 'MPSP$list'
      : null;
}

Future<Feed> youtubeShow(Catalog catalog, String id) async {
  final show = await catalog.podcastShow(id), url = youtubeShowUrl(id);
  return Feed({
    'id': 'feed-${mediaHash(url)}',
    'url': url,
    'title': clip(show.title, 300),
    'author': clip(show.author, 200),
    'image': show.image,
    'description': clip(show.description, 1000),
    'episodeCount': show.episodes.length,
    'etag': '',
    'lastModified': '',
    'metadataCached': false,
    'updatedAt': DateTime.now().millisecondsSinceEpoch,
  }, show.episodes);
}

String _text(XmlElement e, String name, [int length = 1000]) => clip(
  e.childElements
          .where((x) => x.name.local.toLowerCase() == name)
          .firstOrNull
          ?.innerText
          .trim()
          .replaceAll(RegExp('<[^>]+>'), '') ??
      '',
  length,
);
String _art(XmlElement e) {
  final image = e.childElements
      .where((x) => ['image', 'thumbnail'].contains(x.name.local))
      .firstOrNull;
  final value = image == null
      ? _text(e, 'logo')
      : image.getAttribute('href') ??
            image.getAttribute('url') ??
            _text(image, 'url');
  try {
    return publicUrl(value);
  } on FormatException {
    return '';
  }
}

String _date(String value) {
  try {
    return (DateTime.tryParse(value) ?? parseHttpDate(value))
        .toUtc()
        .toIso8601String();
  } on FormatException {
    return '';
  }
}

({List<Chapter> list, String url})? _chapters(XmlElement item, int duration) {
  final inside = parsePodlove(item);
  if (inside.isNotEmpty) return (list: inside, url: '');
  final file = item.childElements
      .where((e) => e.name.local == 'chapters')
      .map((e) => e.getAttribute('url') ?? '')
      .where((s) => s.isNotEmpty)
      .firstOrNull;
  if (file != null) {
    try {
      return (list: const [], url: publicUrl(file));
    } on FormatException {
      // Then the times in the description may still do.
    }
  }
  for (final name in ['description', 'encoded', 'summary']) {
    final html = item.childElements
        .where((e) => e.name.local.toLowerCase() == name)
        .firstOrNull
        ?.innerText;
    if (html == null || html.length > 60000) continue;
    final list = parseChapterLines(
      html
          .replaceAll(RegExp(r'<(br|/p|/li|/div)[^>]*>', caseSensitive: false), '\n')
          .replaceAll(RegExp('<[^>]+>'), '')
          .replaceAll('&amp;', '&')
          .replaceAll('&nbsp;', ' '),
      total: Duration(seconds: duration),
    );
    if (list.isNotEmpty) return (list: list, url: '');
  }
  return null;
}

Feed parseFeed(
  String input,
  String xml, {
  int? now,
  int maxBytes = 4000000,
}) {
  final url = publicUrl(input);
  if (utf8.encode(xml).length > maxBytes ||
      RegExp(r'<!\s*(DOCTYPE|ENTITY)', caseSensitive: false).hasMatch(xml))
    throw const FormatException('Unsafe feed');
  final root = XmlDocument.parse(xml).rootElement;
  var count = 0;
  for (final node in root.descendants.whereType<XmlElement>()) {
    if (++count >= 30000 || node.ancestors.length > 32)
      throw const FormatException('Feed too complex');
  }
  final atom = root.name.local == 'feed';
  final channel = atom
      ? root
      : root.name.local == 'rss'
      ? root.getElement('channel')
      : null;
  if (channel == null) throw const FormatException('Expected RSS or Atom');
  final id = 'feed-${mediaHash(url)}', art = _art(channel);
  final name = _text(channel, 'title', 300),
      title = name.isEmpty ? 'Podcast' : name;
  final by = _text(channel, 'author', 200),
      author = by.isEmpty ? _text(channel, 'managingeditor', 200) : by;
  final episodes = <String, Track>{};
  final chapters = <String, ({List<Chapter> list, String url})>{};
  for (final item in channel.childElements.where(
    (n) => n.name.local == (atom ? 'entry' : 'item'),
  )) {
    final link = item.childElements
        .where(
          (n) =>
              n.name.local == 'enclosure' ||
              n.name.local == 'link' && n.getAttribute('rel') == 'enclosure',
        )
        .firstOrNull;
    if (link == null) continue;
    try {
      final media = publicUrl(link.getAttribute(atom ? 'href' : 'url') ?? ''),
          mime = link.getAttribute('type') ?? '';
      if (!supportedAudio(media, mime)) continue;
      final guid = _text(item, atom ? 'id' : 'guid'),
          episode = 'pod-${mediaHash('$url\n${guid.isEmpty ? media : guid}')}';
      final duration = seconds(_text(item, 'duration')),
          image = _art(item),
          artist = _text(item, 'author', 200);
      final published = _text(item, atom ? 'published' : 'pubdate');
      final heading = _text(item, 'title');
      episodes.putIfAbsent(
        episode,
        () => Track.fromJson({
          'id': episode,
          'source': 'podcast',
          'title': heading.isEmpty ? 'Podcast episode' : heading,
          'artist': artist.isNotEmpty
              ? artist
              : author.isEmpty
              ? title
              : author,
          'duration': duration <= 604800 ? duration : 0,
          'thumbnail': image.isEmpty ? art : image,
          'mediaUrl': media,
          'podcast': {
            'feedId': id,
            'feedUrl': url,
            'feedTitle': title,
            'guid': guid,
            'publishedAt': _date(
              published.isEmpty ? _text(item, 'updated') : published,
            ),
            'description':
                ['description', 'summary', 'content']
                    .map((k) => _text(item, k))
                    .where((s) => s.isNotEmpty)
                    .firstOrNull ??
                '',
            'mimeType': mime,
            'byteLength': (int.tryParse(link.getAttribute('length') ?? '') ?? 0)
                .clamp(0, 2147483648),
          },
        }),
      );
      if (_chapters(item, duration) case final found?) {
        chapters.putIfAbsent(episode, () => found);
      }
      if (episodes.length >= 200) break;
    } on FormatException {
      continue;
    }
  }
  if (episodes.isEmpty) throw const FormatException('No supported episodes');
  return Feed({
    'id': id,
    'url': url,
    'title': title,
    'author': author,
    'image': art,
    'description': _text(channel, atom ? 'subtitle' : 'description'),
    'episodeCount': episodes.length,
    'etag': '',
    'lastModified': '',
    'metadataCached': false,
    'updatedAt': now ?? DateTime.now().millisecondsSinceEpoch,
  }, episodes.values.toList(), chapters);
}

/// Cuts an oversized RSS/Atom document after its last complete item (or
/// after [maxItems] items) so the newest episodes still parse within the
/// element budget. Returns null when no complete item is present.
String? truncateFeed(String xml, {int? maxItems}) {
  if (RegExp(r'<!\s*(DOCTYPE|ENTITY)', caseSensitive: false).hasMatch(xml))
    throw const FormatException('Unsafe feed');
  final feed = xml.indexOf(RegExp(r'<(\w+:)?feed[\s>]'));
  final rss = xml.indexOf(RegExp(r'<rss[\s>]'));
  final atom = feed >= 0 && (rss < 0 || feed < rss);
  final close = atom
      ? RegExp(r'</(\w+:)?entry\s*>')
      : RegExp(r'</item\s*>');
  final ends = close.allMatches(xml);
  final last = maxItems != null && ends.length > maxItems
      ? ends.elementAt(maxItems - 1)
      : ends.lastOrNull;
  if (last == null) return null;
  return xml.substring(0, last.end) + (atom ? '</feed>' : '</channel></rss>');
}

/// Rejects hosts that resolve to loopback, private, link-local or otherwise
/// non-public addresses (the Android PodcastHttp rule).
Future<void> publicHostCheck(String host) async {
  final addresses = await InternetAddress.lookup(host);
  if (addresses.isEmpty) throw const FormatException('Unresolvable feed host');
  for (final a in addresses) {
    final b = a.rawAddress;
    final private = a.isLoopback ||
        a.isLinkLocal ||
        a.isMulticast ||
        (a.type == InternetAddressType.IPv4 &&
            (b[0] == 10 ||
                b[0] == 0 ||
                b[0] == 127 ||
                (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
                (b[0] == 192 && b[1] == 168) ||
                (b[0] == 100 && b[1] >= 64 && b[1] <= 127) ||
                (b[0] == 169 && b[1] == 254))) ||
        (a.type == InternetAddressType.IPv6 &&
            ((b[0] & 0xfe) == 0xfc || b.every((x) => x == 0)));
    if (private) throw const FormatException('Feed host is not public');
  }
}

class PodcastRepository {
  final Dio http;

  /// Bytes handed to the XML parser.
  final int parseBudget;

  /// When true, a feed larger than [parseBudget] stops downloading at the
  /// budget and is cut after its last complete episode instead of failing.
  final bool truncate;
  final int maxRedirects;
  final Future<void> Function(String host)? hostCheck;
  PodcastRepository(
    this.http, {
    this.parseBudget = 4000000,
    this.truncate = false,
    this.maxRedirects = 0,
    this.hostCheck,
  });

  /// Desktop limits: 8 MB parse budget with truncation (newest episodes
  /// first in RSS order), 5 validated redirects and resolved-address checks.
  factory PodcastRepository.desktop(Dio http) => PodcastRepository(
    http,
    parseBudget: 8000000,
    truncate: true,
    maxRedirects: 5,
    hostCheck: publicHostCheck,
  );

  Future<Feed> fetch(String url, {CancelToken? token}) async {
    var target = publicUrl(url);
    late Response<ResponseBody> r;
    for (var hop = 0; ; hop++) {
      await hostCheck?.call(Uri.parse(target).host);
      r = await http.get<ResponseBody>(
        target,
        cancelToken: token,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: false,
          validateStatus: (s) => s != null && s >= 200 && s < 400,
          headers: {'User-Agent': 'Breeze Next'},
        ),
      );
      final status = r.statusCode ?? 200;
      if (status < 300) break;
      final location = r.headers.value('location');
      await r.data?.stream.drain<void>();
      if (location == null || hop >= maxRedirects)
        throw const FormatException('Feed redirect not allowed');
      target = publicUrl(Uri.parse(target).resolve(location).toString());
    }
    final bytes = BytesBuilder(copy: false);
    var truncated = false;
    final stream = r.data!.stream;
    await for (final chunk in stream) {
      if (bytes.length + chunk.length > parseBudget) {
        if (!truncate) throw const FormatException('Feed too large');
        bytes.add(chunk.sublist(0, parseBudget - bytes.length));
        truncated = true;
        break;
      }
      bytes.add(chunk);
    }
    var xml = utf8.decode(bytes.takeBytes(), allowMalformed: truncated);
    if (truncate) {
      final cut = truncateFeed(xml, maxItems: 400);
      if (cut == null && truncated) throw const FormatException('Feed too large');
      if (cut != null && cut.length < xml.length) {
        xml = cut;
        truncated = true;
      }
    }
    final feed = parseFeed(url, xml, maxBytes: parseBudget + 32);
    feed.metadata['etag'] = r.headers.value('etag') ?? '';
    feed.metadata['lastModified'] = r.headers.value('last-modified') ?? '';
    feed.metadata['truncated'] = truncated;
    return feed;
  }
}
