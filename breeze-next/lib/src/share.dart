import 'models.dart';

/// The one place that knows how a link to a track looks. A future Breeze
/// address only has to change here. Empty when there is nothing to link to.
String shareUrlFor(Track track) => track.source == 'youtube'
    ? 'https://music.youtube.com/watch?v=${track.id}'
    : track.url;
