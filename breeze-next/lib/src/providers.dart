import 'dart:async';
import 'package:dio/dio.dart';
import 'package:riverpod/riverpod.dart';
import 'catalog.dart';
import 'models.dart';
import 'playback.dart';
import 'queue.dart';
import 'storage.dart';
import 'lyrics.dart';
import 'podcasts.dart';

final engineProvider = Provider<AudioEngine>(
  (_) => throw StateError('Supply AudioEngine'),
);
final dbProvider = Provider<BreezeDb>(
  (_) => throw StateError('Supply a profile database'),
);
final clientVersionProvider = Provider<String>(
  (_) => throw StateError('Supply WEB_REMIX version'),
);
final httpProvider = Provider<Dio>((ref) {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 15),
    ),
  );
  ref.onDispose(dio.close);
  return dio;
});
final catalogProvider = Provider(
  (ref) => Catalog(ref.watch(httpProvider), ref.watch(clientVersionProvider)),
);
final lyricsProvider = Provider((ref) => LyricsClient(ref.watch(httpProvider)));
final podcastsProvider = Provider(
  (ref) => PodcastRepository(ref.watch(httpProvider)),
);
final resolverProvider = Provider<SourceResolver>(
  (ref) => StreamResolver(ref.watch(catalogProvider).streams),
);
final playerProvider = Provider((ref) {
  final player = Player(ref.watch(engineProvider), ref.watch(resolverProvider));
  ref.onDispose(() => unawaited(player.dispose()));
  return player;
});
final playbackProvider = StreamProvider((ref) {
  final player = ref.watch(playerProvider);
  return Stream<PlaybackState>.multi((controller) {
    final subscription = player.states.listen(
      controller.add,
      onDone: controller.close,
    );
    controller.onCancel = subscription.cancel;
    controller.add(player.state);
  });
});

class SearchController extends Notifier<SearchState> {
  @override
  SearchState build() => const SearchState();
  void preserve(SearchState value) => state = value;
}

final searchProvider = NotifierProvider<SearchController, SearchState>(
  SearchController.new,
);

enum Repeat { off, all, one }

class QueueController extends Notifier<Timeline> {
  /// What happens when a track ends: replay it, wrap around, or stop at the end.
  Repeat repeat = Repeat.off;
  @override
  Timeline build() {
    ref.listen(playbackProvider, (_, value) {
      if (value.value?.phase != Phase.ended ||
          !identical(value.value, ref.read(playerProvider).state))
        return;
      final current = state.current;
      if (repeat == Repeat.one && current != null) {
        unawaited(ref.read(playerProvider).load(current.track));
      } else if (state.upcoming.isNotEmpty) {
        unawaited(next());
      } else if (repeat == Repeat.all && state.entries.isNotEmpty) {
        unawaited(select(state.entries.first.queueId));
      }
    });
    return Timeline([]);
  }

  void replace(Timeline value) => state = value.update(loading: false);
  Future<void> select(String id, {bool picked = false}) async {
    state = state.select(id).update(loading: false);
    await ref.read(playerProvider).load(state.current!.track, picked: picked);
  }

  Future<void> next() async {
    if (state.upcoming.isEmpty) return;
    state = state.update(loading: false, index: state.index + 1);
    await ref.read(playerProvider).load(state.current!.track);
  }

  Future<void> previous() async {
    if (state.index <= 0) return;
    state = state.update(loading: false, index: state.index - 1);
    // Going back to a skipped song must not skip it again.
    await ref.read(playerProvider).load(state.current!.track, picked: true);
  }

  /// Fills the end of the queue with suggestions. Returns false when the queue
  /// changed meanwhile and the answer no longer fits. See [Autoplay.load].
  Future<bool> suggest(
    Autoplay picker,
    Library library, {
    bool steer = false,
  }) async {
    final request = state = state.update(loading: true);
    try {
      final result = await picker.load(request, library, steer: steer);
      if (!identical(state, request)) return false;
      state = result;
      return true;
    } finally {
      if (identical(state, request)) state = state.update(loading: false);
    }
  }
}

final queueProvider = NotifierProvider<QueueController, Timeline>(
  QueueController.new,
);
