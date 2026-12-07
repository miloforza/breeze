package app.melo.music;

import android.app.KeyguardManager;
import android.app.PendingIntent;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.ServiceInfo;
import android.content.res.Configuration;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.util.Log;
import androidx.annotation.Nullable;
import androidx.core.app.NotificationCompat;
import androidx.core.app.ServiceCompat;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.C;
import androidx.media3.common.HeartRating;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MediaMetadata;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.Player;
import androidx.media3.common.audio.AudioProcessor;
import androidx.media3.datasource.HttpDataSource;
import androidx.media3.datasource.cache.CacheWriter;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.DefaultRenderersFactory;
import androidx.media3.exoplayer.analytics.AnalyticsListener;
import androidx.media3.exoplayer.audio.AudioSink;
import androidx.media3.exoplayer.audio.DefaultAudioSink;
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory;
import androidx.media3.session.CommandButton;
import androidx.media3.session.MediaSession;
import androidx.media3.session.MediaSessionService;
import androidx.media3.session.DefaultMediaNotificationProvider;
import androidx.media3.session.MediaStyleNotificationHelper;
import androidx.media3.session.SessionCommand;
import androidx.media3.session.SessionCommands;
import androidx.media3.session.SessionResult;
import com.google.common.util.concurrent.ListenableFuture;
import java.io.File;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CopyOnWriteArraySet;
import java.util.concurrent.Executor;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.atomic.AtomicBoolean;
import org.json.JSONArray;
import org.json.JSONObject;

/** Audio and its deadline live outside the WebView, including while the display is off. */
public final class PlaybackService extends MediaSessionService {
    interface StateListener { void onPlaybackStateUpdated(); }

    static final String ACTION_TOGGLE_LIKE = "app.melo.music.ACTION_TOGGLE_LIKE";
    static final String ACTION_CYCLE_MODE = "app.melo.music.ACTION_CYCLE_MODE";
    static final String ACTION_DISLIKE_SKIP = "app.melo.music.ACTION_DISLIKE_SKIP";
    static final String ACTION_SEEK_BACK_15 = "app.melo.music.ACTION_SEEK_BACK_15";
    static final String ACTION_SEEK_FORWARD_30 = "app.melo.music.ACTION_SEEK_FORWARD_30";
    static final String ACTION_CYCLE_PODCAST_SPEED = "app.melo.music.ACTION_CYCLE_PODCAST_SPEED";
    static final float[] PODCAST_SPEEDS = { 0.75f, 1.0f, 1.25f, 1.5f, 1.75f, 2.0f };
    private static final SessionCommand COMMAND_TOGGLE_LIKE = new SessionCommand(ACTION_TOGGLE_LIKE, Bundle.EMPTY);
    private static final SessionCommand COMMAND_CYCLE_MODE = new SessionCommand(ACTION_CYCLE_MODE, Bundle.EMPTY);
    private static final SessionCommand COMMAND_DISLIKE_SKIP = new SessionCommand(ACTION_DISLIKE_SKIP, Bundle.EMPTY);
    private static final SessionCommand COMMAND_SEEK_BACK_15 = new SessionCommand(ACTION_SEEK_BACK_15, Bundle.EMPTY);
    private static final SessionCommand COMMAND_SEEK_FORWARD_30 = new SessionCommand(ACTION_SEEK_FORWARD_30, Bundle.EMPTY);
    private static final SessionCommand COMMAND_CYCLE_PODCAST_SPEED = new SessionCommand(ACTION_CYCLE_PODCAST_SPEED, Bundle.EMPTY);

    static PlaybackService instance;
    private MediaSession session;
    NativeSessionPlayer sessionPlayer;
    ExoPlayer player;
    PlaybackReactions reactions;
    VolumeNormalizer volumeNormalizer = new VolumeNormalizer();
    AudioEqualizer equalizer;
    private float masterVolume = 1.0f;
    private int crossfadeSeconds;
    private ExoPlayer crossfadePlayer;
    private VolumeNormalizer crossfadeNormalizer;
    private PreparedNext crossfadeTarget;
    private boolean crossfadeArmed;
    private boolean crossfading;
    private long crossfadeStartMs;
    private long crossfadeDurationMs;
    private Player.Listener crossfadeErrorListener;
    private final Runnable crossfadeMonitor = this::pollCrossfade;
    private final CopyOnWriteArraySet<StateListener> stateListeners = new CopyOnWriteArraySet<>();
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final ExecutorService preparation = Executors.newSingleThreadExecutor();
    private final ExecutorService profileWrites = Executors.newSingleThreadExecutor();
    private final ExecutorService autoplayWorker = Executors.newSingleThreadExecutor();
    private final ExecutorService stateWrites = Executors.newSingleThreadExecutor();
    private String lastSavedStateJson = "";
    NativeAutoplay.Provider autoplayProvider = (seed,context) -> NativeAutoplay.load(this,seed,context);
    private PlaybackStateStore stateStore;
    private JSONObject autoplayContext = new JSONObject();
    private Future<?> autoplayTask;
    private volatile long autoplayThread;
    private long autoplayGeneration,queueRevision,stateSavedAt,restoredPosition;
    private boolean autoplayLoading,advanceAfterAutoplay,playRequested;
    private boolean destroying;
    final InterruptionResume interruption = new InterruptionResume();
    private final Runnable interruptionCheck = this::checkInterruption;
    private boolean recoverPlaying;
    private boolean recoveryForeground;
    private String autoplaySeed="",autoplayError="";
    // 0.6.66: a waiting re-steer. steerChain is the radio the shown suggestions came from; while it is set they stay,
    // even though the listener added a song that the next suggestions will follow. resteerDue is when it runs (0: run
    // when the queue reaches the suggestions or needs more).
    private String steerChain="";private long resteerDue;
    private final Runnable resteerTask=()->{if(!steerChain.isEmpty()){resteerDue=0;ensureAutoplay(false,true);}};
    private void clearResteer(){steerChain="";resteerDue=0;main.removeCallbacks(resteerTask);}
    private PowerManager.WakeLock transitionWake;
    private long progressSavedAt;
    private Future<?> preparationTask;
    private volatile CacheWriter preparationWriter;
    private volatile long preparationThread;
    private long preparationGeneration;
    private String preparedQueueId = "";
    private PreparedNext attachedNext;
    private PlaybackCache playbackCache;
    private YouTubeRepository.Resolved currentSource;
    private String currentCacheKey;
    private String currentSourceQuality = "high";
    private long requestedAt, resolvedMs = -1, readyMs = -1, firstAudioMs = -1, cachedBytesAtStart;
    private String playbackSource = "";
    private volatile String loadedDownloadId = "";
    private boolean refreshedSource;
    private final NativeQueue queueState = new NativeQueue();
    private final List<JSONObject> queue = queueState.entries;
    private int queueIndex = -1;
    private volatile long generation;
    private volatile long resolutionThread;
    private Future<?> currentResolution;
    private java.util.function.Consumer<String> pendingFailure;
    private long deadline;
    private String quality = "high", repeat = "off";
    private boolean shuffle;
    private float podcastSpeed = 1.0f;
    private boolean autoplay = true;
    private boolean autoplayConfigured;
    private JSONObject track = new JSONObject();
    private String qualityLabel = "";
    private String lastSessionButtonsKey = "";
    private boolean loading;
    private boolean roomFollower;
    private String personalPlayback;

    // The regular recovery file belongs to the personal player, including after process death.
    void enterRoomQueue(boolean follower) {
        if (personalPlayback == null) {
            pause();
            personalPlayback = currentPlaybackStateJson();
            stopPlayback();
            repeat = "off";
            shuffle = false;
            emit();
        }
        setRoomFollower(follower);
    }

    void leaveRoomQueue() {
        if (personalPlayback == null) return;
        stopPlayback();
        roomFollower = false;
        long nextRevision = queueRevision + 1;
        restorePlaybackState(newJson(personalPlayback));
        queueRevision = nextRevision;
        personalPlayback = null;
        savePlaybackState();
        emit();
    }

    void setRoomFollower(boolean follower) {
        if (roomFollower == follower) return;
        roomFollower = follower;
        if (follower) { cancelAutoplay(); cancelPreparation(); }
        else if (player != null && player.isPlaying()) { ensureAutoplay(false); schedulePreparation(); }
    }
    private BroadcastReceiver screenReceiver;
    static volatile String latestSnapshot = "{}";
    static volatile long latestSnapshotAt;
    /** 0.6.59: the queue the page last received; cleared when the page loads again. */
    static volatile String pageQueueText;
    private String cachedQueueText = "[]";
    private long cachedQueueVersion = -1;
    private int cachedQueueSize = -1;

    @Override public void onCreate() {
        super.onCreate();
        instance = this;
        setListener(new MediaSessionService.Listener(){@Override public void onForegroundServiceStartNotAllowedException(){main.post(()->{if(destroying||player==null)return;if(mirror!=null){Log.w("BreezePlayback","Android denied foreground for the Play on mirror; notification stays");return;}Log.w("BreezePlayback","Android denied foreground playback; retained queue paused");pause();MainActivity.emitEvent(object("type","error","message","Android blocked background playback. Open Breeze to resume."));});}});
        transitionWake=((PowerManager)getSystemService(POWER_SERVICE)).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK,"Breeze:AudioTransition");transitionWake.setReferenceCounted(false);
        DefaultMediaNotificationProvider notifications = new DefaultMediaNotificationProvider.Builder(this).build();
        notifications.setSmallIcon(R.drawable.ic_breeze_notification);
        setMediaNotificationProvider(notifications);
        playbackCache = PlaybackCache.get(this);
        DownloadStore.get(this).refreshCacheBudget();
        volumeNormalizer.enabled = getSharedPreferences("playback", MODE_PRIVATE).getBoolean("normalization", true);
        crossfadeSeconds = CrossfadePolicy.sanitizeSeconds(getSharedPreferences("playback", MODE_PRIVATE).getInt("crossfadeSeconds", 0));
        equalizer = new AudioEqualizer(this);
        podcastSpeed = sanitizePodcastSpeed(getSharedPreferences("playback", MODE_PRIVATE).getFloat("podcastSpeed", 1.0f));
        player = buildPlayer(volumeNormalizer, true);
        player.setWakeMode(C.WAKE_MODE_NETWORK);
        PendingIntent activity = PendingIntent.getActivity(this, 0, new Intent(this, MainActivity.class),
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        reactions = PlaybackReactions.get(this);
        stateStore=new PlaybackStateStore(this);restorePlaybackState();
        applyEffectivePlaybackSpeed();
        int initialAudioSessionId = player.getAudioSessionId();
        if (initialAudioSessionId > 0) equalizer.attach(initialAudioSessionId);
        sessionPlayer=new NativeSessionPlayer(player,this);
        session = new MediaSession.Builder(this, sessionPlayer)
                .setSessionActivity(activity)
                .setBitmapLoader(ArtworkStore.bitmapLoader(this))
                .setCallback(new MediaSession.Callback() {
                    @Override public MediaSession.ConnectionResult onConnect(MediaSession s, MediaSession.ControllerInfo controller) {
                        SessionCommands sessionCommands = MediaSession.ConnectionResult.DEFAULT_SESSION_COMMANDS.buildUpon()
                                .add(COMMAND_TOGGLE_LIKE)
                                .add(COMMAND_CYCLE_MODE)
                                .add(COMMAND_DISLIKE_SKIP)
                                .add(COMMAND_SEEK_BACK_15)
                                .add(COMMAND_SEEK_FORWARD_30)
                                .add(COMMAND_CYCLE_PODCAST_SPEED)
                                .build();
                        return new MediaSession.ConnectionResult.AcceptedResultBuilder(s)
                                .setAvailableSessionCommands(sessionCommands)
                                .setMediaButtonPreferences(buildMediaButtons())
                                .build();
                    }

                    @Override public ListenableFuture<SessionResult> onCustomCommand(MediaSession s,
                            MediaSession.ControllerInfo controller, SessionCommand command, Bundle args) {
                        if (ACTION_TOGGLE_LIKE.equals(command.customAction)) {
                            toggleLikeCurrent();
                            return completedSessionResult(SessionResult.RESULT_SUCCESS);
                        }
                        if (ACTION_CYCLE_MODE.equals(command.customAction)) {
                            cyclePlaybackMode();
                            return completedSessionResult(SessionResult.RESULT_SUCCESS);
                        }
                        if (ACTION_DISLIKE_SKIP.equals(command.customAction)) {
                            dislikeAndSkipCurrent();
                            return completedSessionResult(SessionResult.RESULT_SUCCESS);
                        }
                        if (ACTION_SEEK_BACK_15.equals(command.customAction)) {
                            seekByDeltaMs(-15_000L);
                            return completedSessionResult(SessionResult.RESULT_SUCCESS);
                        }
                        if (ACTION_SEEK_FORWARD_30.equals(command.customAction)) {
                            seekByDeltaMs(30_000L);
                            return completedSessionResult(SessionResult.RESULT_SUCCESS);
                        }
                        if (ACTION_CYCLE_PODCAST_SPEED.equals(command.customAction)) {
                            cyclePodcastSpeed();
                            return completedSessionResult(SessionResult.RESULT_SUCCESS);
                        }
                        return MediaSession.Callback.super.onCustomCommand(s, controller, command, args);
                    }
                })
                .setMediaButtonPreferences(buildMediaButtons())
                .build();
        registerScreenReceiver();
        // Direct bridge controls do not connect a MediaController. Register the session
        // explicitly so MediaSessionService owns notifications and foreground lifetime.
        addSession(session);
        deadline = getSharedPreferences("playback", MODE_PRIVATE).getLong("deadline", 0);
        player.addListener(mainPlayerListener);
        player.addAnalyticsListener(mainAnalyticsListener);
        main.post(tick);
    }

    private ExoPlayer buildPlayer(VolumeNormalizer normalizer, boolean handleAudioFocus) {
        DefaultRenderersFactory renderers = new DefaultRenderersFactory(this) {
            @Override protected AudioSink buildAudioSink(android.content.Context context,
                    boolean enableFloatOutput, boolean enableAudioOutputPlaybackParams) {
                // Match Media3's stock sink setup, adding only an optional PCM effect.
                // setAudioProcessors retains its default conversion/timing/speed chain.
                return new DefaultAudioSink.Builder(context)
                        .setEnableFloatOutput(enableFloatOutput)
                        .setEnableAudioOutputPlaybackParameters(enableAudioOutputPlaybackParams)
                        .setAudioProcessors(new AudioProcessor[] { normalizer }).build();
            }
        };
        ExoPlayer built = new ExoPlayer.Builder(this, renderers).setMediaSourceFactory(new DefaultMediaSourceFactory(this)
                .setDataSourceFactory(playbackCache.playbackFactory())).build();
        built.setAudioAttributes(new AudioAttributes.Builder().setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build(), handleAudioFocus);
        built.setHandleAudioBecomingNoisy(handleAudioFocus);
        return built;
    }

    private final Player.Listener mainPlayerListener = new Player.Listener() {
        @Override public void onAudioSessionIdChanged(int audioSessionId) {
            if (!destroying && audioSessionId > 0 && equalizer != null) equalizer.attach(audioSessionId);
        }
        @Override public void onMediaItemTransition(@Nullable MediaItem mediaItem, int reason) {
            handleMediaItemTransition(mediaItem, reason);
        }
        @Override public void onPlaybackStateChanged(int state) {
            if (state == Player.STATE_READY && readyMs < 0) readyMs = SystemClock.elapsedRealtime() - requestedAt;
            emit();
            if (state == Player.STATE_ENDED && !loading && playRequested) {
                if (crossfading && crossfadeTarget != null && crossfadePlayer != null) {
                    completeCrossfade();
                    return;
                }
                persistProfileProgress(true); exportCurrent(); advance();
            }
        }
        @Override public void onPlayWhenReadyChanged(boolean playWhenReady, int reason) {
            if (!playWhenReady && reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS && playRequested && !destroying) {
                interruption.focusLost(SystemClock.elapsedRealtime());
                Log.i("BreezePlayback", "Paused by another app's audio; waiting to resume");
                checkInterruption();
            }
        }
        @Override public void onPlaybackSuppressionReasonChanged(int reason) {
            if (reason == Player.PLAYBACK_SUPPRESSION_REASON_TRANSIENT_AUDIO_FOCUS_LOSS) {
                interruption.suppressionStarted(SystemClock.elapsedRealtime());
                checkInterruption();
            } else interruption.suppressionEnded();
        }
        @Override public void onIsPlayingChanged(boolean playing) {
            emit();
            if (playing) {schedulePreparation();ensureAutoplay(false);} else {cancelPreparation();if(player.getPlaybackState()!=Player.STATE_ENDED)persistProfileProgress(false);}
        }
        @Override public void onPlayerError(PlaybackException error) {
            Log.e("BreezePlayback", "Playback error " + error.getErrorCodeName(), error);
            cancelCrossfade();
            clearPreparedMediaItems();
            Throwable cause = error;
            while (cause != null && !(cause instanceof HttpDataSource.InvalidResponseCodeException)) cause = cause.getCause();
            if (!refreshedSource && currentSource != null && cause instanceof HttpDataSource.InvalidResponseCodeException
                    && (((HttpDataSource.InvalidResponseCodeException) cause).responseCode == 403
                    || ((HttpDataSource.InvalidResponseCodeException) cause).responseCode == 410)) {
                YouTubeRepository.forget(track.optString("id"), currentSourceQuality);
                play(object("id", track.optString("id"), "track", track, "quality", currentSourceQuality,
                        "refreshRetry", true, "resumeAtMs", player.getCurrentPosition()), () -> { }, PlaybackService.this::reportError);
                return;
            }
            clearRecoveryForeground();
            MainActivity.emitEvent(object("type", "error", "message", "Playback failed. Try another upload or retry this track."));
        }
    };

    private final AnalyticsListener mainAnalyticsListener = new AnalyticsListener() {
        @Override public void onAudioPositionAdvancing(EventTime eventTime, long playoutStartSystemTimeMs) {
            if (firstAudioMs >= 0 || requestedAt == 0) return;
            firstAudioMs = SystemClock.elapsedRealtime() - requestedAt;
            Log.i("BreezePlaybackTiming", object("trackId", track.optString("id"), "source", playbackSource,
                    "resolvedMs", resolvedMs, "readyMs", readyMs, "firstAudioMs", firstAudioMs,
                    "cachedBytesAtStart", cachedBytesAtStart, "quality", currentSourceQuality).toString());
            emit();
        }
    };

    private final Runnable tick = new Runnable() {
        @Override public void run() {
            if (deadline > 0 && System.currentTimeMillis() >= deadline) {
                expireTimer();
            }
            emitTick();
            if(player.isPlaying()&&SystemClock.elapsedRealtime()-progressSavedAt>=15_000)persistProfileProgress(false);
            if(player.isPlaying()&&SystemClock.elapsedRealtime()-stateSavedAt>=15_000)savePlaybackState();
            if((player.isPlaying()||mirrorPlaying())&&System.currentTimeMillis()-listeningMarkedAt>=15_000)markListening();
            main.postDelayed(this, 1000);
        }
    };

    static JSONObject object(Object... entries) {
        JSONObject value = new JSONObject();
        try { for (int i = 0; i < entries.length; i += 2) value.put((String) entries[i], entries[i + 1]); }
        catch (Exception ignored) { }
        return value;
    }

    public JSONObject setQueue(JSONObject payload) {
        if(payload.optBoolean("sync")&&(!payload.has("baseQueueRevision")||payload.optLong("baseQueueRevision",-1)!=queueRevision)) {
            Log.i("BreezePlayback","Ignored stale WebView queue sync");emit();return object("accepted",false,"snapshot",NativeQueue.copy(newJson(latestSnapshot)));
        }
        boolean requestedAdvance=advanceAfterAutoplay;
        applyQueue(payload, false);
        pruneAutoplayPolicy();
        queueRevision++;savePlaybackState();
        int nextIdx = pickUpcomingIndex(false);
        String nextSlot = nextIdx >= 0 && nextIdx < queue.size()
                ? queue.get(nextIdx).optString("queueId") + ":" + quality + ":" + repeat : "";
        if (nextSlot.isEmpty() || !nextSlot.equals(preparedQueueId)) {
            cancelPreparation();
        }
        applyEffectivePlaybackSpeed();
        schedulePreparation();
        ensureAutoplay(requestedAdvance);emit();return object("accepted",true,"snapshot",newJson(latestSnapshot));
    }
    private static JSONObject newJson(String text) { try{return new JSONObject(text);}catch(Exception invalid){return new JSONObject();} }

    private void applyQueue(JSONObject payload, boolean selecting) {
        queueState.index = queueIndex;
        JSONArray items = payload.optJSONArray("tracks");
        if (items == null) items = payload.optJSONArray("queue");
        if (items != null) {
            queueState.replace(items, payload.optInt("index", queueIndex), !selecting);
            queueIndex = queueState.index;
        }
        updateAutoplayContext(payload);
        quality = payload.optString("quality", quality);
        repeat = payload.optString("repeat", repeat);
        shuffle = payload.optBoolean("shuffle", shuffle);
        autoplay = payload.optBoolean("autoplay", autoplay);
        if (payload.has("autoplay")) autoplayConfigured = true;
        if(!autoplay)cancelAutoplay();
    }

    public JSONObject queueEdit(JSONObject payload) {
        cancelPreparation();
        if (payload.has("repeat") && !payload.optString("repeat").matches("off|all|one")) {
            throw new IllegalArgumentException("Choose repeat off, all, or one.");
        }
        queueState.index = queueIndex;
        String anchorBefore = track != null && queueIndex >= 0 ? autoplayAnchor().optString("queueId") : "";
        JSONObject selected = queueState.edit(payload);
        queueIndex = queueState.index;
        queueRevision++;
        // 0.6.46: songs the listener adds move the suggestions on to follow the last of them.
        // 0.6.66: not straight away. The shown suggestions stay for a minute (each new addition restarts it), then
        // re-steer once, blending everything added; sooner if the queue reaches them first.
        String action = payload.optString("action");
        if ((action.equals("enqueue") || action.equals("playNext")) && autoplay && track != null && queueIndex >= 0
                && !autoplayAnchor().optString("queueId").equals(anchorBefore)) {
            String held = steerChain.isEmpty() ? NativeAutoplay.suggestionChain(queue, queueIndex) : steerChain;
            if (!held.isEmpty()) {
                steerChain = held; resteerDue = SystemClock.elapsedRealtime() + NativeAutoplay.RESTEER_DELAY_MS;
                main.removeCallbacks(resteerTask); main.postDelayed(resteerTask, NativeAutoplay.RESTEER_DELAY_MS);
                Log.i("BreezePlayback", "Suggestions re-steer in " + NativeAutoplay.RESTEER_DELAY_MS / 1000 + " s");
            }
        }
        if (action.equals("clear")) clearResteer();
        pruneAutoplayPolicy();
        if (payload.has("autoplay")) { autoplay = payload.optBoolean("autoplay", autoplay); autoplayConfigured = true; }
        if (payload.has("repeat")) repeat = payload.optString("repeat");
        if(!autoplay)cancelAutoplay();
        if (selected != null) {
            if (selected.optString("queueId").equals(track.optString("queueId"))) {
                if (!player.isPlaying() && !loading) resume();
            } else play(object("id", selected.optString("id"), "track", selected, "quality", quality), () -> { }, this::reportError);
        }
        emit();
        savePlaybackState();ensureAutoplay(false);
        schedulePreparation();
        try { return new JSONObject(latestSnapshot); }
        catch (Exception impossible) { throw new IllegalStateException(impossible); }
    }

    public void play(JSONObject payload, Runnable success, java.util.function.Consumer<String> failure) {
        JSONObject suppliedTrack = payload.optJSONObject("track");
        if (!BuildConfig.DEBUG && "local-demo".equals(suppliedTrack == null
                ? payload.optString("source") : suppliedTrack.optString("source"))) {
            failure.accept("This recording is no longer available.");
            return;
        }
        persistProfileProgress(false);
        long recoveredPosition=track.optString("queueId").equals(payload.optJSONObject("track")==null?"":payload.optJSONObject("track").optString("queueId"))?restoredPosition:0;
        clearInterruption();
        cancelAutoplay();playRequested=true;
        applyQueue(payload, true);
        JSONObject requested = payload.optJSONObject("track");
        String requestedId = payload.optString("id", requested == null ? "" : requested.optString("id"));
        if (requested == null) requested = object("id", requestedId, "title", payload.optString("title", "Breeze"),
                "artist", payload.optString("artist", "YouTube"), "source", payload.optString("source", "youtube"),
                "kind", payload.optString("kind", "music"));
        boolean suppliedQueue = payload.optJSONArray("tracks") != null || payload.optJSONArray("queue") != null;
        if (suppliedQueue && payload.has("index") && queueIndex >= 0 && queueIndex < queue.size()
                && queue.get(queueIndex).optString("id").equals(requestedId)) {
            // Normalizing legacy duplicate IDs can repair the chosen slot's queueId.
            requested = NativeQueue.copy(requested);
            try { requested.put("queueId", queue.get(queueIndex).optString("queueId")); } catch (Exception ignored) { }
        }
        queueState.index = queueIndex;
        final JSONObject requestedTrack = queueState.selectForPlay(requested, requestedId, suppliedQueue);
        final long resumeAt=payload.has("resumeAtMs")?Math.max(0,payload.optLong("resumeAtMs")):Math.max(recoveredPosition,PodcastProgress.get(this).resumeAtMs(requestedTrack));
        queueIndex = queueState.index;
        queueRevision++;
        cancelResolution("Playback request was replaced.");
        cancelCrossfade();
        cancelPreparation();
        AtomicBoolean answered = new AtomicBoolean();
        java.util.function.Consumer<String> fail = error -> { if (answered.compareAndSet(false, true)) failure.accept(error); };
        Runnable done = () -> { if (answered.compareAndSet(false, true)) success.run(); };
        pendingFailure = fail;
        final String id = requestedId;
        final String selectedQuality = payload.optString("quality", quality);
        final long thisGeneration = ++generation;
        loading = true;
        holdTransition();restoredPosition=resumeAt;
        refreshedSource = payload.optBoolean("refreshRetry", false);
        requestedAt = SystemClock.elapsedRealtime(); resolvedMs = readyMs = firstAudioMs = -1;
        cachedBytesAtStart = 0; playbackSource = "resolving";
        track = requestedTrack;
        // 0.6.46: a song the listener picks starts its own suggestions; leftovers of another radio go.
        pruneAutoplayPolicy();
        qualityLabel = "";
        ArtworkStore.prefetchAsync(this, requestedTrack, false);
        player.pause();
        // Keep the previous timeline during resolution. Clearing it temporarily
        // makes the session idle and can drop foreground ownership mid-transition.
        if (player.getCurrentMediaItem() == null) {
            android.net.Uri placeholder = BuildConfig.DEBUG
                    ? android.net.Uri.parse("asset:///audio/first-light.wav") : android.net.Uri.EMPTY;
            player.setMediaItem(new MediaItem.Builder().setMediaId(id).setUri(placeholder)
                    .setMediaMetadata(sessionMetadata()).build());
        }
        exportCurrent();
        emit();savePlaybackState();
        currentResolution = worker.submit(() -> {
            if (thisGeneration != generation) { main.post(() -> fail.accept("Playback request was replaced.")); return; }
            resolutionThread = Thread.currentThread().getId();
            try {
                YouTubeRepository.Resolved resolved = null;
                JSONObject offline = null;
                String uri;
                if (requestedTrack.optString("source").equals("local-demo") && id.matches("first-light|slow-orbit|afterglow")) {
                    uri = "asset:///audio/" + id + ".wav";
                } else {
                    offline = DownloadStore.get(this).local(id);
                    if (offline != null) uri = offline.getString("file");
                    else {
                        resolved = MediaTracks.resolve(requestedTrack, selectedQuality); uri = resolved.url;
                        long expected = 0;
                        try { expected = Long.parseLong(android.net.Uri.parse(uri).getQueryParameter("clen")); } catch (Exception ignored) { }
                        DownloadStore.get(this).reservePlaybackWindow(expected > 0 && expected < Long.MAX_VALUE - PlaybackCache.PREPARE_BYTES
                                ? expected + PlaybackCache.PREPARE_BYTES : 8L * 1024 * 1024);
                    }
                }
                final YouTubeRepository.Resolved source = resolved;
                final JSONObject localSource = offline;
                final String sourceUri = uri;
                final long resolutionMs = SystemClock.elapsedRealtime() - requestedAt;
                main.post(() -> {
                    if (thisGeneration != generation) { fail.accept("Playback request was replaced."); return; }
                    if (deadline > 0 && System.currentTimeMillis() >= deadline) {
                        loading = false; pendingFailure = null; expireTimer();fail.accept("The sleep timer has expired."); return;
                    }
                    track = mergeResolvedTrack(requestedTrack, localSource != null ? localSource.optJSONObject("track") : source == null ? requestedTrack : source.track);
                    if (queueIndex >= 0 && queueIndex < queue.size()
                            && queue.get(queueIndex).optString("queueId").equals(track.optString("queueId"))) {
                        queue.set(queueIndex, NativeQueue.copy(track));
                        queueState.contentVersion++;
                    }
                    qualityLabel = localSource != null ? "Offline · " + localSource.optString("qualityLabel", "Saved audio")
                            : source == null ? "Local demo · WAV" : source.qualityLabel;
                    resolvedMs = resolutionMs;
                    currentSource = source == null ? null : new YouTubeRepository.Resolved(source.url, source.duration,
                            source.bitrate, source.qualityLabel, source.fallback, NativeQueue.copy(track), source.created, source.expires);
                    currentSourceQuality = selectedQuality;
                    currentCacheKey = source == null ? null : source.cacheKey(id, selectedQuality);
                    cachedBytesAtStart = currentCacheKey == null ? 0 : playbackCache.cache.getCachedBytes(currentCacheKey, 0, C.LENGTH_UNSET);
                    playbackSource = localSource != null ? "offline-file" : source == null ? "local-demo"
                            : cachedBytesAtStart > 0 ? "cached-stream" : "network-stream";
                    ArtworkStore.prefetchAsync(this, track, localSource != null);
                    clearPreparedMediaItems();
                    MediaMetadata metadata = sessionMetadata();
                    player.setMediaItem(new MediaItem.Builder().setMediaId(id).setUri(sourceUri)
                            .setCustomCacheKey(currentCacheKey).setMediaMetadata(metadata).build());
                    loadedDownloadId=localSource==null?"":id;
                    applyEffectivePlaybackSpeed();
                    if (restoredPosition > 0) player.seekTo(restoredPosition);
                    restoredPosition=0;player.prepare(); player.play(); loading = false;releaseTransition(); pendingFailure = null; emit();savePlaybackState();ensureAutoplay(false);done.run();
                });
            } catch (Exception error) {
                main.post(() -> {
                    if (thisGeneration == generation) { loading = false;releaseTransition();clearRecoveryForeground(); pendingFailure = null;emit();savePlaybackState(); }
                    fail.accept(error.getMessage() == null ? "Audio could not be loaded." : error.getMessage());
                });
            } finally { resolutionThread = 0; }
        });
    }

    private void cancelResolution(String message) {
        if (currentResolution != null) currentResolution.cancel(true);
        if (resolutionThread != 0) ExtractorDownloader.cancelThread(resolutionThread);
        if (pendingFailure != null) pendingFailure.accept(message);
        pendingFailure = null;
    }

    private static final class PreparedNext {
        final long prepGeneration;
        final long queueGeneration;
        final String slotKey;
        final String queueId;
        final int targetIndex;
        final String trackId;
        final String quality;
        final JSONObject resolvedTrack;
        final String sourceUri;
        final String cacheKey;
        final YouTubeRepository.Resolved source;
        final String qualityLabel;
        final boolean isLocal;
        final long resolutionMs;
        final long resolvedAtMs;

        PreparedNext(long prepGeneration, long queueGeneration, String slotKey, String queueId, int targetIndex,
                String trackId, String quality, JSONObject resolvedTrack, String sourceUri, String cacheKey,
                YouTubeRepository.Resolved source, String qualityLabel, boolean isLocal, long resolutionMs,
                long resolvedAtMs) {
            this.prepGeneration = prepGeneration;
            this.queueGeneration = queueGeneration;
            this.slotKey = slotKey;
            this.queueId = queueId;
            this.targetIndex = targetIndex;
            this.trackId = trackId;
            this.quality = quality;
            this.resolvedTrack = resolvedTrack;
            this.sourceUri = sourceUri;
            this.cacheKey = cacheKey;
            this.source = source;
            this.qualityLabel = qualityLabel;
            this.isLocal = isLocal;
            this.resolutionMs = resolutionMs;
            this.resolvedAtMs = resolvedAtMs;
        }
    }

    static JSONObject mergeResolvedTrack(JSONObject requestedTrack, JSONObject rawResolved) {
        JSONObject merged = rawResolved == null ? requestedTrack : rawResolved;
        merged = NativeQueue.copy(merged);
        try {
            merged.put("id", requestedTrack.optString("id"))
                    .put("queueId", requestedTrack.optString("queueId"))
                    .put("queueOrigin", requestedTrack.optString("queueOrigin", "context"));
            // Attribution belongs to this queue occurrence, not to the catalog or download.
            for (String key : new String[]{"addedBy", "addedById"}) {
                if (requestedTrack.has(key)) merged.put(key, requestedTrack.get(key));
                else merged.remove(key);
            }
            if (requestedTrack.has("kind")) merged.put("kind", requestedTrack.optString("kind", "music"));
            JSONObject catalog = MusicCatalog.safeMetadata(requestedTrack.optJSONObject("catalog"));
            if (catalog != null) merged.put("catalog", catalog);
            JSONObject podcast = MusicCatalog.safePodcastMetadata(requestedTrack.optJSONObject("podcast"));
            if (podcast != null) {
                merged.put("podcast", podcast);
                if (!requestedTrack.optString("artist").isEmpty()) merged.put("artist", requestedTrack.optString("artist"));
            }
        } catch (Exception ignored) { }
        return merged;
    }

    private void exportCurrent() {
        playbackCache.exportComplete(currentCacheKey, currentSource, currentSourceQuality);
        currentCacheKey = null; currentSource = null;
    }

    private void clearPreparedMediaItems() {
        attachedNext = null;
        if (player == null || Looper.myLooper() != main.getLooper()) return;
        int cur = player.getCurrentMediaItemIndex();
        int count = player.getMediaItemCount();
        if (cur >= 0 && cur + 1 < count) {
            player.removeMediaItems(cur + 1, count);
        }
    }

    private void cancelPreparation() {
        cancelCrossfade();
        preparationGeneration++;
        main.removeCallbacks(prepareNext);
        if (preparationWriter != null) preparationWriter.cancel();
        if (preparationTask != null) preparationTask.cancel(true);
        if (preparationThread != 0) ExtractorDownloader.cancelThread(preparationThread);
        preparedQueueId = "";
        clearPreparedMediaItems();
    }

    private final ExecutorService lookAhead = Executors.newSingleThreadExecutor(r -> { Thread t = new Thread(r, "breeze-look-ahead"); t.setPriority(Thread.MIN_PRIORITY); return t; });
    private java.util.concurrent.Future<?> lookAheadTask;
    private String lookAheadKey = "";
    /**
     * 0.6.59: find the stream links of the next few songs as soon as one starts, so a quick Next does not wait
     * for the lookup (about 1.4 s of the ~3 s start in the 0.6.55 log). Links only, no audio; downloaded songs,
     * shuffle, Together and a network the user disallowed are skipped. Links are kept by YouTubeRepository.
     */
    private void resolveAhead() {
        if (roomFollower || player == null || destroying || shuffle || queueIndex < 0 || queue.isEmpty()) return;
        DownloadStore store = DownloadStore.get(this);
        if (!store.networkAllowed()) return;
        List<JSONObject> upcoming = new ArrayList<>();
        StringBuilder key = new StringBuilder(quality);
        for (int i = queueIndex + 1; i < queue.size() && upcoming.size() < 3; i++) {
            JSONObject entry = queue.get(i);
            if (!autoplay && "autoplay".equals(entry.optString("queueOrigin"))) break;
            String id = entry.optString("id");
            if (!"youtube".equals(entry.optString("source")) || id.isEmpty() || store.local(id) != null) continue;
            upcoming.add(NativeQueue.copy(entry));
            key.append('|').append(id);
        }
        if (upcoming.isEmpty() || key.toString().equals(lookAheadKey)) return;
        lookAheadKey = key.toString();
        if (lookAheadTask != null) lookAheadTask.cancel(true);
        final String selectedQuality = quality;
        lookAheadTask = lookAhead.submit(() -> {
            for (JSONObject entry : upcoming) {
                if (Thread.currentThread().isInterrupted()) return;
                try { MediaTracks.resolve(entry, selectedQuality); } catch (Exception ignored) { }
            }
        });
    }

    private void schedulePreparation() {
        resolveAhead();
        main.removeCallbacks(prepareNext);
        if (!roomFollower && player != null && player.isPlaying()) {
            main.postDelayed(prepareNext, 1500);
            if (attachedNext != null && !crossfading && CrossfadePolicy.isEligible(crossfadeSeconds, track,
                    attachedNext.resolvedTrack, repeat, roomFollower, personalPlayback != null, currentTrackDurationMs())) {
                main.removeCallbacks(crossfadeMonitor);
                main.post(crossfadeMonitor);
            }
        }
    }

    private int pickUpcomingIndex(boolean manual) {
        if (queue.isEmpty() || queueIndex < 0) return -1;
        if ("one".equals(repeat) && !manual) return queueIndex;
        if (shuffle && queue.size() > 1) {
            ArrayList<Integer> candidates = new ArrayList<>();
            for (int i = 0; i < queue.size(); i++) {
                if (i != queueIndex && (manual || autoplay || !"autoplay".equals(queue.get(i).optString("queueOrigin")))) {
                    candidates.add(i);
                }
            }
            return candidates.isEmpty() ? -1 : candidates.get((int) (Math.random() * candidates.size()));
        }
        int next = queueIndex + 1;
        if (next >= queue.size() && "all".equals(repeat)) next = 0;
        if (next >= queue.size() || (!autoplay && next != queueIndex && "autoplay".equals(queue.get(next).optString("queueOrigin")))) {
            return -1;
        }
        return next;
    }

    private final Runnable prepareNext = () -> {
        if (player == null || destroying || loading || !player.isPlaying() || queueIndex < 0 || queue.isEmpty()) return;
        int nextIdx = pickUpcomingIndex(false);
        if (nextIdx < 0 || nextIdx >= queue.size()) return;
        JSONObject upcoming = NativeQueue.copy(queue.get(nextIdx));
        String upcomingId = upcoming.optString("id");
        if (upcomingId.isEmpty()) return;
        if (!BuildConfig.DEBUG && "local-demo".equals(upcoming.optString("source"))) return;
        if (!autoplay && "autoplay".equals(upcoming.optString("queueOrigin"))) return;
        String slot = upcoming.optString("queueId") + ":" + quality + ":" + repeat;
        if (slot.equals(preparedQueueId) && attachedNext != null) return;

        DownloadStore initialStore = DownloadStore.get(this);
        boolean isDemo = "local-demo".equals(upcoming.optString("source")) && upcomingId.matches("first-light|slow-orbit|afterglow");
        boolean hasLocal = !isDemo && initialStore.local(upcomingId) != null;
        boolean fullPrep = initialStore.preparationAllowed();
        boolean tvResolveOnly = !fullPrep && isTelevision() && initialStore.networkAllowed();
        if (!isDemo && !hasLocal && !fullPrep && !tvResolveOnly) return;

        cancelPreparation();
        preparedQueueId = slot;
        final long expectedPrepGen = preparationGeneration;
        final long expectedQueueGen = generation;
        final int targetIdx = nextIdx;
        final String selectedQuality = quality;
        final YouTubeRepository.Resolved repeatSource = ("one".equals(repeat) && targetIdx == queueIndex
                && currentSource != null && currentSource.fresh() && selectedQuality.equals(currentSourceQuality))
                ? currentSource : null;

        preparationTask = preparation.submit(() -> {
            try {
                preparationThread = Thread.currentThread().getId();
                long prepStartAt = SystemClock.elapsedRealtime();
                DownloadStore store = DownloadStore.get(this);
                long resumeAtMs = PodcastProgress.get(this).resumeAtMs(upcoming);
                YouTubeRepository.Resolved source = null;
                JSONObject offline = null;
                String uri;
                String label;
                boolean isLocal = false;
                String cacheKey = null;

                if (isDemo) {
                    uri = "asset:///audio/" + upcomingId + ".wav";
                    label = "Local demo · WAV";
                } else {
                    offline = store.local(upcomingId);
                    if (offline != null) {
                        uri = offline.getString("file");
                        label = "Offline · " + offline.optString("qualityLabel", "Saved audio");
                        isLocal = true;
                    } else {
                        boolean writeAudio = store.preparationAllowed();
                        if (!writeAudio && !(isTelevision() && store.networkAllowed())) return;
                        source = repeatSource != null ? repeatSource : MediaTracks.resolve(upcoming, selectedQuality);
                        uri = source.url;
                        label = source.qualityLabel;
                        cacheKey = writeAudio ? source.cacheKey(upcomingId, selectedQuality) : null;
                        if (writeAudio && repeatSource == null && !Thread.currentThread().isInterrupted()
                                && source.fresh() && store.preparationAllowed()) {
                            CacheWriter writer = playbackCache.prepare(source, upcomingId, selectedQuality);
                            preparationWriter = writer;
                            if (Thread.currentThread().isInterrupted()) writer.cancel();
                            writer.cache();
                        }
                    }
                }
                if (Thread.currentThread().isInterrupted() || resumeAtMs > 0) return;

                JSONObject resolvedTrack = mergeResolvedTrack(upcoming,
                        offline != null ? offline.optJSONObject("track") : source == null ? upcoming : source.track);
                long resolutionMs = Math.max(0L, SystemClock.elapsedRealtime() - prepStartAt);
                PreparedNext prepared = new PreparedNext(
                        expectedPrepGen, expectedQueueGen, slot, upcoming.optString("queueId"), targetIdx,
                        upcomingId, selectedQuality, resolvedTrack, uri, cacheKey,
                        source, label, isLocal, resolutionMs, SystemClock.elapsedRealtime());
                main.post(() -> attachPreparedNext(prepared));
            } catch (Exception error) {
                Throwable cause = error;
                while (cause != null && !(cause instanceof HttpDataSource.InvalidResponseCodeException)) cause = cause.getCause();
                if (cause instanceof HttpDataSource.InvalidResponseCodeException
                        && (((HttpDataSource.InvalidResponseCodeException) cause).responseCode == 403
                        || ((HttpDataSource.InvalidResponseCodeException) cause).responseCode == 410)) {
                    YouTubeRepository.forget(upcomingId, selectedQuality);
                }
                // Preparation is optional and never changes queue/quality.
            } finally {
                preparationWriter = null;
                preparationThread = 0;
            }
        });
    };

    private MediaItem buildPreparedMediaItem(PreparedNext prepared) {
        boolean liked = reactions != null && reactions.isLiked(prepared.trackId);
        MediaMetadata meta = buildSessionMetadata(this, prepared.resolvedTrack, liked);
        return new MediaItem.Builder()
                .setMediaId(prepared.trackId)
                .setUri(prepared.sourceUri)
                .setCustomCacheKey(prepared.cacheKey)
                .setMediaMetadata(meta)
                .setTag(prepared)
                .build();
    }

    private void attachPreparedNext(PreparedNext prepared) {
        if (destroying || player == null || loading || !playRequested || !player.isPlaying()) return;
        if (prepared.prepGeneration != preparationGeneration || prepared.queueGeneration != generation
                || !prepared.slotKey.equals(preparedQueueId)) return;
        if (prepared.targetIndex < 0 || prepared.targetIndex >= queue.size()) return;
        JSONObject currentSlot = queue.get(prepared.targetIndex);
        if (!prepared.queueId.equals(currentSlot.optString("queueId"))
                || !prepared.trackId.equals(currentSlot.optString("id"))) return;
        if (player.getCurrentMediaItem() == null) return;

        clearPreparedMediaItems();
        attachedNext = prepared;
        if (CrossfadePolicy.isEligible(crossfadeSeconds, track, prepared.resolvedTrack, repeat,
                roomFollower, personalPlayback != null, currentTrackDurationMs())) {
            main.removeCallbacks(crossfadeMonitor);
            main.post(crossfadeMonitor);
            return;
        }
        player.addMediaItem(buildPreparedMediaItem(prepared));
    }

    private void armCrossfadePlayer(PreparedNext next) {
        if (destroying || player == null || crossfadeArmed || next == null) return;
        crossfadeArmed = true;
        crossfadeTarget = next;
        try {
            VolumeNormalizer nextNormalizer = new VolumeNormalizer();
            nextNormalizer.enabled = volumeNormalizer.enabled;
            ExoPlayer nextPlayer = buildPlayer(nextNormalizer, false);
            nextPlayer.setVolume(0f);
            Player.Listener errorListener = new Player.Listener() {
                @Override public void onPlayerError(PlaybackException error) {
                    Log.w("BreezePlayback", "Crossfade player failed; falling back to normal transition", error);
                    fallbackFromCrossfade();
                }
            };
            nextPlayer.addListener(errorListener);
            crossfadeNormalizer = nextNormalizer;
            crossfadeErrorListener = errorListener;
            crossfadePlayer = nextPlayer;
            nextPlayer.setMediaItem(buildPreparedMediaItem(next));
            nextPlayer.prepare();
        } catch (Throwable unavailable) {
            Log.w("BreezePlayback", "Could not initialize crossfade player; falling back to normal transition", unavailable);
            fallbackFromCrossfade();
        }
    }

    private void pollCrossfade() {
        main.removeCallbacks(crossfadeMonitor);
        if (destroying || player == null || loading || !playRequested || attachedNext == null) {
            cancelCrossfade();
            return;
        }
        if (!player.isPlaying()) {
            if (player.getPlaybackState() == Player.STATE_BUFFERING && player.getPlayWhenReady()) {
                main.postDelayed(crossfadeMonitor, 150L);
                return;
            }
            cancelCrossfade();
            return;
        }
        long durationMs = currentTrackDurationMs();
        if (!CrossfadePolicy.isEligible(crossfadeSeconds, track, attachedNext.resolvedTrack, repeat,
                roomFollower, personalPlayback != null, durationMs)) {
            fallbackFromCrossfade();
            return;
        }
        long crossfadeMs = crossfadeSeconds * 1000L;
        long posMs = Math.max(0L, player.getCurrentPosition());
        long remainingMs = Math.max(0L, durationMs - posMs);

        if (!crossfading && player != null) {
            masterVolume = CrossfadePolicy.clampVolume(player.getVolume());
        }
        if (!crossfading) {
            if (!crossfadeArmed && remainingMs <= crossfadeMs + 2500L) {
                Log.i("BreezePlayback", "Crossfade arming next=" + attachedNext.trackId + " remainingMs=" + remainingMs);
                armCrossfadePlayer(attachedNext);
            }
            if (remainingMs <= crossfadeMs) {
                if (crossfadePlayer != null && crossfadePlayer.getPlaybackState() == Player.STATE_READY) {
                    crossfading = true;
                    crossfadeStartMs = SystemClock.elapsedRealtime();
                    crossfadeDurationMs = Math.min(crossfadeMs, Math.max(500L, remainingMs));
                    Log.i("BreezePlayback", "Crossfade started durationMs=" + crossfadeDurationMs + " next=" + attachedNext.trackId);
                    crossfadePlayer.setVolume(0f);
                    crossfadePlayer.play();
                    main.postDelayed(crossfadeMonitor, 50L);
                    return;
                }
                if (remainingMs <= 350L) {
                    Log.i("BreezePlayback", "Crossfade fallback -> normal transition (next not ready)");
                    fallbackFromCrossfade();
                    return;
                }
                main.postDelayed(crossfadeMonitor, 100L);
                return;
            }
            long waitMs = Math.max(150L, Math.min(1000L, remainingMs - crossfadeMs - 2000L));
            main.postDelayed(crossfadeMonitor, waitMs);
            return;
        }

        float p = Math.min(1f, (SystemClock.elapsedRealtime() - crossfadeStartMs) / (float) Math.max(1L, crossfadeDurationMs));
        player.setVolume(CrossfadePolicy.outgoingGain(p, masterVolume));
        if (crossfadePlayer != null) {
            crossfadePlayer.setVolume(CrossfadePolicy.incomingGain(p, masterVolume));
        }
        if (p >= 1f || player.getPlaybackState() == Player.STATE_ENDED) {
            completeCrossfade();
        } else {
            main.postDelayed(crossfadeMonitor, 50L);
        }
    }

    private void fallbackFromCrossfade() {
        PreparedNext next = attachedNext;
        cancelCrossfade();
        if (destroying || player == null || loading || !playRequested || next == null) return;
        if (player.getCurrentMediaItem() != null && player.getMediaItemCount() == 1) {
            player.addMediaItem(buildPreparedMediaItem(next));
        }
    }

    private void completeCrossfade() {
        main.removeCallbacks(crossfadeMonitor);
        ExoPlayer outgoing = player;
        ExoPlayer incoming = crossfadePlayer;
        VolumeNormalizer nextNormalizer = crossfadeNormalizer;
        PreparedNext next = crossfadeTarget != null ? crossfadeTarget : attachedNext;
        Player.Listener errListener = crossfadeErrorListener;

        crossfadePlayer = null;
        crossfadeNormalizer = null;
        crossfadeTarget = null;
        crossfadeErrorListener = null;
        crossfadeArmed = false;
        crossfading = false;

        if (destroying || incoming == null || next == null) {
            if (incoming != null) {
                try { incoming.release(); } catch (Throwable ignored) { }
            }
            if (outgoing != null) outgoing.setVolume(masterVolume);
            return;
        }

        if (outgoing != null) {
            try { outgoing.removeListener(mainPlayerListener); } catch (Throwable ignored) { }
            try { outgoing.removeAnalyticsListener(mainAnalyticsListener); } catch (Throwable ignored) { }
        }
        if (errListener != null) {
            try { incoming.removeListener(errListener); } catch (Throwable ignored) { }
        }
        incoming.setAudioAttributes(new AudioAttributes.Builder().setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build(), true);
        incoming.setHandleAudioBecomingNoisy(true);
        incoming.setWakeMode(C.WAKE_MODE_NETWORK);
        incoming.setVolume(masterVolume);
        incoming.addListener(mainPlayerListener);
        incoming.addAnalyticsListener(mainAnalyticsListener);

        player = incoming;
        if (nextNormalizer != null) volumeNormalizer = nextNormalizer;
        if (equalizer != null) {
            int sid = incoming.getAudioSessionId();
            if (sid > 0) equalizer.attach(sid);
        }
        sessionPlayer = new NativeSessionPlayer(player, this);
        if (session != null) session.setPlayer(sessionPlayer);

        if (outgoing != null) {
            try { outgoing.stop(); outgoing.release(); } catch (Throwable ignored) { }
        }
        Log.i("BreezePlayback", "Crossfade completed -> " + next.trackId);
        commitTransitionToPreparedNext(next, false);
    }

    void cancelCrossfade() {
        main.removeCallbacks(crossfadeMonitor);
        boolean wasActive = crossfading || crossfadeArmed || crossfadePlayer != null;
        if (crossfadePlayer != null) {
            if (crossfadeErrorListener != null) {
                try { crossfadePlayer.removeListener(crossfadeErrorListener); } catch (Throwable ignored) { }
            }
            try { crossfadePlayer.stop(); crossfadePlayer.release(); } catch (Throwable ignored) { }
            crossfadePlayer = null;
        }
        crossfadeErrorListener = null;
        crossfadeNormalizer = null;
        crossfadeTarget = null;
        crossfadeArmed = false;
        crossfading = false;
        if (wasActive && player != null) {
            try { player.setVolume(masterVolume); } catch (Throwable ignored) { }
        }
    }

    int getCrossfadeSeconds() {
        return crossfadeSeconds;
    }

    int setCrossfadeSeconds(int seconds) {
        int clean = CrossfadePolicy.sanitizeSeconds(seconds);
        if (clean != crossfadeSeconds) {
            crossfadeSeconds = clean;
            getSharedPreferences("playback", MODE_PRIVATE).edit().putInt("crossfadeSeconds", clean).apply();
            cancelCrossfade();
            clearPreparedMediaItems();
            preparedQueueId = "";
            schedulePreparation();
        }
        emit();
        return crossfadeSeconds;
    }

    void setMasterVolume(float value) {
        masterVolume = CrossfadePolicy.clampVolume(value);
        if (!crossfading && player != null) {
            player.setVolume(masterVolume);
        }
    }

    private void handleMediaItemTransition(@Nullable MediaItem mediaItem, int reason) {
        if (destroying || player == null || loading || !playRequested) return;
        if (reason != Player.MEDIA_ITEM_TRANSITION_REASON_AUTO
                && reason != Player.MEDIA_ITEM_TRANSITION_REASON_REPEAT) return;
        Object tag = mediaItem != null && mediaItem.localConfiguration != null ? mediaItem.localConfiguration.tag : null;
        if (!(tag instanceof PreparedNext)) {
            clearPreparedMediaItems();
            return;
        }
        commitTransitionToPreparedNext((PreparedNext) tag, true);
    }

    private void commitTransitionToPreparedNext(PreparedNext next, boolean removePriorMediaItems) {
        if (deadline > 0 && System.currentTimeMillis() >= deadline) {
            clearPreparedMediaItems();
            expireTimer();
            return;
        }
        if (next.queueGeneration != generation || next.targetIndex < 0 || next.targetIndex >= queue.size()
                || !next.queueId.equals(queue.get(next.targetIndex).optString("queueId"))
                || !next.trackId.equals(queue.get(next.targetIndex).optString("id"))) {
            clearPreparedMediaItems();
            advance();
            return;
        }
        if (removePriorMediaItems) {
            int currentIdx = player.getCurrentMediaItemIndex();
            if (currentIdx > 0) player.removeMediaItems(0, currentIdx);
        }
        persistCompletedTrackProgress(track);
        if (next.cacheKey == null || !next.cacheKey.equals(currentCacheKey)) {
            exportCurrent();
        } else {
            currentCacheKey = null;
            currentSource = null;
        }
        queueIndex = next.targetIndex;
        queueState.index = queueIndex;
        track = NativeQueue.copy(next.resolvedTrack);
        queue.set(queueIndex, NativeQueue.copy(track));
        queueState.contentVersion++;
        qualityLabel = next.qualityLabel;
        currentSource = next.source == null ? null : new YouTubeRepository.Resolved(
                next.source.url, next.source.duration, next.source.bitrate,
                next.source.qualityLabel, next.source.fallback, NativeQueue.copy(track),
                next.source.created, next.source.expires);
        currentSourceQuality = next.quality;
        currentCacheKey = next.cacheKey;
        loadedDownloadId = next.isLocal ? next.trackId : "";
        cachedBytesAtStart = currentCacheKey == null ? 0 : playbackCache.cache.getCachedBytes(currentCacheKey, 0, C.LENGTH_UNSET);
        playbackSource = next.isLocal ? "offline-file" : next.source == null ? "local-demo"
                : cachedBytesAtStart > 0 ? "cached-stream" : "network-stream";
        requestedAt = next.resolvedAtMs > 0 ? next.resolvedAtMs : SystemClock.elapsedRealtime();
        resolvedMs = next.resolutionMs;
        readyMs = 0;
        firstAudioMs = 0;
        refreshedSource = false;
        attachedNext = null;
        preparedQueueId = "";
        queueRevision++;
        ArtworkStore.prefetchAsync(this, track, next.isLocal);
        applyEffectivePlaybackSpeed();
        emit();
        savePlaybackState();
        schedulePreparation();
        ensureAutoplay(false);
    }
    static void refreshPreparation() {
        PlaybackService service = instance;
        if (service != null) service.main.post(() -> { service.cancelPreparation(); service.schedulePreparation(); });
    }

    private void reportError(String error) {
        if (error.equals("Playback request was replaced.") || error.equals("Playback was paused.")
                || error.equals("Playback was stopped.") || error.equals("The sleep timer has expired.")
                || error.equals("The audio service stopped.")) return;
        MainActivity.emitEvent(object("type", "error", "message", error));
    }

    private void holdTransition() { if(transitionWake!=null&&!transitionWake.isHeld())transitionWake.acquire(60000); }
    private void releaseTransition() { if(transitionWake!=null&&transitionWake.isHeld())transitionWake.release(); }
    private boolean startRecoveryForeground(){
        try{
            NotificationManager manager=(NotificationManager)getSystemService(NOTIFICATION_SERVICE);
            manager.createNotificationChannel(new NotificationChannel(DefaultMediaNotificationProvider.DEFAULT_CHANNEL_ID,getString(DefaultMediaNotificationProvider.DEFAULT_CHANNEL_NAME_RESOURCE_ID),NotificationManager.IMPORTANCE_LOW));
            android.app.Notification notification=new NotificationCompat.Builder(this,DefaultMediaNotificationProvider.DEFAULT_CHANNEL_ID).setSmallIcon(R.drawable.ic_breeze_notification).setContentTitle(track.optString("title","Breeze")).setContentText(BreezeLanguage.localized(this).getString(R.string.resuming_audio)).setContentIntent(session.getSessionActivity()).setOnlyAlertOnce(true).setShowWhen(false).setOngoing(true).setVisibility(NotificationCompat.VISIBILITY_PUBLIC).setCategory(NotificationCompat.CATEGORY_TRANSPORT).setGroup(DefaultMediaNotificationProvider.GROUP_KEY).setStyle(new MediaStyleNotificationHelper.MediaStyle(session)).build();
            // A genuine system sticky restart may promote this existing service. Avoid
            // Media3's new startForegroundService(self) request while still backgrounded.
            ServiceCompat.startForeground(this,DefaultMediaNotificationProvider.DEFAULT_NOTIFICATION_ID,notification,ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK);recoveryForeground=true;return true;
        }catch(RuntimeException denied){Log.w("BreezePlayback","Could not restore foreground ownership; retained queue paused",denied);return false;}
    }
    private void clearRecoveryForeground(){if(!recoveryForeground)return;recoveryForeground=false;ServiceCompat.stopForeground(this,ServiceCompat.STOP_FOREGROUND_REMOVE);}
    boolean awaitingNativeAudio() { return playRequested&&(loading||autoplayLoading&&advanceAfterAutoplay); }
    boolean isLoadedMediaCurrent() {
        MediaItem item = player == null ? null : player.getCurrentMediaItem();
        String id = track == null ? "" : track.optString("id");
        return !id.isEmpty() && item != null && id.equals(item.mediaId) && !loading;
    }
    String currentTrackId() { return track == null ? "" : track.optString("id"); }
    long currentTrackPositionMs() {
        return Math.max(0, isLoadedMediaCurrent() ? player.getCurrentPosition() : restoredPosition);
    }
    long currentTrackBufferedPositionMs() {
        return Math.max(0, isLoadedMediaCurrent() ? player.getBufferedPosition() : currentTrackPositionMs());
    }
    long currentTrackDurationMs() {
        if (currentTrackId().isEmpty()) return C.TIME_UNSET;
        if (isLoadedMediaCurrent()) {
            long d = player.getDuration();
            if (d != C.TIME_UNSET && d >= 0) return d;
        }
        double sec = track.optDouble("duration", 0);
        return sec > 0 ? Math.round(sec * 1000.0) : C.TIME_UNSET;
    }
    void seekSessionTo(long positionMs) {
        if (player == null || destroying) return;
        cancelCrossfade();
        long target = Math.max(0, positionMs);
        if (isLoadedMediaCurrent()) {
            player.seekTo(target);
        } else {
            long durationMs = currentTrackDurationMs();
            if (durationMs > 0) target = Math.min(target, durationMs);
            restoredPosition = target;
            savePlaybackState();
        }
        if (!destroying && player != null && !loading && player.isPlaying()) {
            if (attachedNext != null && CrossfadePolicy.isEligible(crossfadeSeconds, track, attachedNext.resolvedTrack,
                    repeat, roomFollower, personalPlayback != null, currentTrackDurationMs())) {
                main.removeCallbacks(crossfadeMonitor);
                main.post(crossfadeMonitor);
            } else if (attachedNext == null) {
                schedulePreparation();
            }
        }
        emit();
    }
    static boolean usesDownload(String id) { PlaybackService service=instance;return service!=null&&!id.isEmpty()&&id.equals(service.loadedDownloadId); }
    boolean canNext() { return queueIndex>=0&&(queueIndex+1<queue.size()&&(autoplay||!queue.get(queueIndex+1).optString("queueOrigin").equals("autoplay"))||repeat.equals("all")&&queue.size()>1||autoplay&&NativeAutoplay.supported(track)); }
    boolean canPrevious() { return queueIndex>0||currentTrackPositionMs()>3000; }
    // 0.6.68 (Gus): "make the new session after 6h, i think thats a nice way to make the player look fresh everyday".
    // The page asks when it opens or returns; headphones, the notification and the widget never clear anything.
    static final long FRESH_START_AFTER_MS=6L*60*60*1000;
    private long listeningMarkedAt;
    /** Wall-clock time this device last played (or showed another device playing through Play on). */
    void markListening() {
        long now=System.currentTimeMillis();listeningMarkedAt=now;
        getSharedPreferences("playback",MODE_PRIVATE).edit().putLong("lastListeningAt",now).apply();
    }
    long lastListeningAt() { return getSharedPreferences("playback",MODE_PRIVATE).getLong("lastListeningAt",0); }
    /** Clears the player and queue when nothing has played for 6 hours. True when it cleared. */
    boolean freshStartIfIdle() { return freshStartIfIdle(System.currentTimeMillis()); }
    boolean freshStartIfIdle(long now) {
        if(destroying||player==null)return false;
        if(player.isPlaying()||loading||playRequested||awaitingNativeAudio()||mirror!=null||personalPlayback!=null)return false;
        if(queue.isEmpty()&&track.optString("id").isEmpty())return false;
        long last=lastListeningAt();
        if(last<=0){markListening();return false;} // first start after updating: count from now
        if(now-last<FRESH_START_AFTER_MS)return false;
        Log.i("BreezePlayback","Fresh start after "+((now-last)/3_600_000)+" h without listening; queue entries cleared="+queue.size());
        stopPlayback();return true;
    }
    // 0.6.68 (Gus): "Play on doesn't update the lock-screen player … or even the notification player". While the page
    // controls another device, the media session, its notification and the lock-screen player show that device's song,
    // play state and progress, and their buttons go back to the page, which sends them to that device. Local playback
    // stays paused meanwhile. The page clears this when control ends; so does closing the page.
    static final String MIRROR_PLACEHOLDER_ID="breeze-remote-session";
    private JSONObject mirror;
    private long mirrorBaseMs,mirrorAt;
    private boolean mirrorPlaceholder;
    boolean mirrorActive() { return mirror!=null; }
    void setRemoteMirror(JSONObject p) {
        if(destroying||player==null)return;
        JSONObject next=p==null||!p.optBoolean("active")?null:p.optJSONObject("track");
        if(next==null||next.optString("id").isEmpty()){
            if(mirror==null)return;
            mirror=null;
            if(mirrorPlaceholder){mirrorPlaceholder=false;MediaItem held=player.getCurrentMediaItem();if(!loading&&held!=null&&MIRROR_PLACEHOLDER_ID.equals(held.mediaId))player.clearMediaItems();}
            Log.i("BreezePlayback","Play on mirror ended");emit();if(sessionPlayer!=null)sessionPlayer.positionJumped();return;
        }
        boolean started=mirror==null;String oldId=started?"":mirror.optJSONObject("track").optString("id");long oldPosition=mirrorPositionMs();
        mirror=NativeQueue.copy(p);mirrorBaseMs=Math.max(0,Math.round(p.optDouble("position",0)*1000));mirrorAt=SystemClock.elapsedRealtime();
        if(player.getMediaItemCount()==0&&!loading){
            // Media3 shows the session notification only while its player holds an item; this one is never prepared.
            player.setMediaItem(new MediaItem.Builder().setMediaId(MIRROR_PLACEHOLDER_ID).setUri(android.net.Uri.EMPTY).build());mirrorPlaceholder=true;
        }
        if(started)Log.i("BreezePlayback","Play on mirror started");
        emit();
        if(sessionPlayer!=null&&(started||!oldId.equals(next.optString("id"))||Math.abs(oldPosition-mirrorBaseMs)>2000))sessionPlayer.positionJumped();
    }
    boolean mirrorPlaying() { return mirror!=null&&mirror.optBoolean("playing")&&!mirror.optBoolean("loading"); }
    boolean mirrorIntent() { return mirror!=null&&mirror.optBoolean("playing"); }
    boolean mirrorLoading() { return mirror!=null&&mirror.optBoolean("loading"); }
    long mirrorDurationMs() {
        if(mirror==null)return C.TIME_UNSET;double seconds=mirror.optDouble("duration",0);
        if(!(seconds>0))seconds=mirror.optJSONObject("track").optDouble("duration",0);return seconds>0?Math.round(seconds*1000):C.TIME_UNSET;
    }
    long mirrorPositionMs() {
        if(mirror==null)return 0;long position=mirrorBaseMs+(mirrorPlaying()?SystemClock.elapsedRealtime()-mirrorAt:0),duration=mirrorDurationMs();
        return Math.max(0,duration>0?Math.min(duration,position):position);
    }
    String mirrorLabel() {
        String name=mirror==null?"":mirror.optString("deviceName").trim();if(name.isEmpty())return "";
        return BreezeLanguage.localized(this).getString(R.string.remote_playing_on,name);
    }
    /** The song the session shows: the other device's while Play on controls it, otherwise this phone's. */
    JSONObject displayTrack() { return mirror!=null?NativeQueue.copy(mirror.optJSONObject("track")):NativeQueue.copy(track); }
    boolean sessionCanNext() { return mirror!=null?mirror.optBoolean("canNext",true):canNext(); }
    boolean sessionCanPrevious() { return mirror!=null?mirror.optBoolean("canPrevious",true):canPrevious(); }
    /** Sends a session button to the controlled device. False when no mirror is shown. */
    private boolean routeMirror(String type,JSONObject payload) {
        if(mirror==null)return false;
        JSONObject args=payload==null?new JSONObject():NativeQueue.copy(payload);String command=type;long now=mirrorPositionMs();
        try{
            switch(type){
                case "toggle":command=mirror.optBoolean("playing")?"pause":"resume";break;
                case "pause":case "resume":case "next":case "previous":break;
                case "seek":break;
                case "seekDelta":command="seek";args=object("seconds",Math.max(0,now/1000.0+args.optDouble("seconds",0)));break;
                default:return true; // like, dislike and modes belong to the device that plays; nothing changes here
            }
            if(command.equals("pause")||command.equals("resume")){mirrorBaseMs=now;mirrorAt=SystemClock.elapsedRealtime();mirror.put("playing",command.equals("resume"));}
            else if(command.equals("seek")){mirrorBaseMs=Math.max(0,Math.round(args.optDouble("seconds",0)*1000));mirrorAt=SystemClock.elapsedRealtime();}
        }catch(Exception ignored){}
        if(!MainActivity.routeRemoteSession(command,args)){Log.w("BreezePlayback","Play on mirror had no page to send "+command);setRemoteMirror(null);return true;}
        emit();if(sessionPlayer!=null&&command.equals("seek"))sessionPlayer.positionJumped();
        return true;
    }
    static boolean lockScreenPlayerEnabled(Context context) {
        return context.getSharedPreferences("playback", MODE_PRIVATE).getBoolean("lockScreenPlayer", true);
    }

    void setLockScreenPlayerEnabled(boolean enabled) {
        getSharedPreferences("playback", MODE_PRIVATE).edit().putBoolean("lockScreenPlayer", enabled).apply();
        if (!enabled) LockScreenPlayerActivity.dismissIfShowing();
        emit();
    }

    void addStateListener(StateListener listener) {
        if (listener != null) stateListeners.add(listener);
    }

    void removeStateListener(StateListener listener) {
        if (listener != null) stateListeners.remove(listener);
    }

    JSONObject currentTrackCopy() {
        return NativeQueue.copy(track);
    }

    String playbackMode() {
        if (shuffle) return "shuffle";
        if ("one".equals(repeat)) return "one";
        if ("all".equals(repeat)) return "all";
        return "off";
    }

    String cyclePlaybackMode() {
        cancelPreparation();
        String currentMode = playbackMode();
        switch (currentMode) {
            case "off":
                shuffle = false;
                repeat = "one";
                break;
            case "one":
                shuffle = false;
                repeat = "all";
                break;
            case "all":
                shuffle = true;
                repeat = "off";
                break;
            default:
                shuffle = false;
                repeat = "off";
                break;
        }
        queueRevision++;
        savePlaybackState();
        emit();
        schedulePreparation();
        return playbackMode();
    }

    void toggleLikeCurrent() {
        String id = track.optString("id");
        if (id.isEmpty() || reactions == null) return;
        reactions.toggleLike(id);
        savePlaybackState();
        emit();
    }

    void dislikeAndSkipCurrent() {
        String id = track.optString("id");
        if (id.isEmpty() || reactions == null) return;
        reactions.markDislike(id);
        appendDislikedToAutoplayContext(id);
        pruneAutoplayPolicy();
        if (canNext()) {
            advance(true);
        } else {
            pause();
        }
    }

    private void appendDislikedToAutoplayContext(String id) {
        try {
            JSONArray existing = autoplayContext.optJSONArray("dislikedIds");
            if (existing == null) existing = new JSONArray();
            for (int i = 0; i < existing.length(); i++) {
                if (id.equals(existing.optString(i))) return;
            }
            existing.put(id);
            autoplayContext.put("dislikedIds", existing);
        } catch (Exception ignored) { }
    }

    static boolean isPodcastTrack(JSONObject item) {
        return item != null && ("podcasts".equals(item.optString("kind")) || MediaTracks.isPodcastEpisode(item));
    }

    boolean isPodcastActive() {
        return isPodcastTrack(track);
    }

    float getPodcastSpeed() {
        return podcastSpeed;
    }

    static float sanitizePodcastSpeed(double raw) {
        if (!Double.isFinite(raw) || raw <= 0) return 1.0f;
        float best = 1.0f;
        double minDiff = Double.MAX_VALUE;
        for (float candidate : PODCAST_SPEEDS) {
            double diff = Math.abs(raw - candidate);
            if (diff < minDiff) {
                minDiff = diff;
                best = candidate;
            }
        }
        return best;
    }

    static String formatSpeedLabel(float speed) {
        float rounded = Math.round(speed * 10f) / 10f;
        if (Math.abs(speed - rounded) < 0.005f) {
            return String.format(java.util.Locale.ROOT, "%.1fx", speed);
        }
        return String.format(java.util.Locale.ROOT, "%.2fx", speed);
    }

    void applyEffectivePlaybackSpeed() {
        if (player == null) return;
        float target = isPodcastActive() ? podcastSpeed : 1.0f;
        if (Math.abs(player.getPlaybackParameters().speed - target) > 0.001f) {
            player.setPlaybackSpeed(target);
        }
    }

    float setPodcastSpeed(double speed) {
        podcastSpeed = sanitizePodcastSpeed(speed);
        getSharedPreferences("playback", MODE_PRIVATE).edit().putFloat("podcastSpeed", podcastSpeed).apply();
        applyEffectivePlaybackSpeed();
        emit();
        return podcastSpeed;
    }

    float cyclePodcastSpeed() {
        int nextIdx = 0;
        for (int i = 0; i < PODCAST_SPEEDS.length; i++) {
            if (Math.abs(PODCAST_SPEEDS[i] - podcastSpeed) < 0.01f) {
                nextIdx = (i + 1) % PODCAST_SPEEDS.length;
                break;
            }
        }
        return setPodcastSpeed(PODCAST_SPEEDS[nextIdx]);
    }

    void seekByDeltaMs(long deltaMs) {
        long target = Math.max(0L, currentTrackPositionMs() + deltaMs);
        long durationMs = currentTrackDurationMs();
        if (durationMs != C.TIME_UNSET && durationMs > 0) {
            target = Math.min(target, durationMs);
        }
        seekSessionTo(target);
    }

    private List<CommandButton> buildMediaButtons() {
        if (mirror != null) return new ArrayList<>(); // 0.6.68: like, dislike and modes stay with the device that plays
        Context loc = BreezeLanguage.localized(this);
        String id = track.optString("id");
        boolean hasTrack = !id.isEmpty();
        boolean liked = hasTrack && reactions != null && reactions.isLiked(id);
        boolean podcast = isPodcastActive();

        if (podcast) {
            CommandButton back15Btn = new CommandButton.Builder(CommandButton.ICON_SKIP_BACK_15)
                    .setSessionCommand(COMMAND_SEEK_BACK_15)
                    .setDisplayName(loc.getString(R.string.action_seek_back_15))
                    .setSlots(CommandButton.SLOT_BACK_SECONDARY, CommandButton.SLOT_BACK, CommandButton.SLOT_OVERFLOW)
                    .setEnabled(hasTrack)
                    .build();

            CommandButton fwd30Btn = new CommandButton.Builder(CommandButton.ICON_SKIP_FORWARD_30)
                    .setSessionCommand(COMMAND_SEEK_FORWARD_30)
                    .setDisplayName(loc.getString(R.string.action_seek_forward_30))
                    .setSlots(CommandButton.SLOT_FORWARD_SECONDARY, CommandButton.SLOT_FORWARD, CommandButton.SLOT_OVERFLOW)
                    .setEnabled(hasTrack)
                    .build();

            int speedIcon = CommandButton.ICON_PLAYBACK_SPEED;
            if (podcastSpeed < 0.9f) speedIcon = CommandButton.ICON_PLAYBACK_SPEED_0_8;
            else if (podcastSpeed < 1.12f) speedIcon = CommandButton.ICON_PLAYBACK_SPEED_1_0;
            else if (podcastSpeed < 1.38f) speedIcon = CommandButton.ICON_PLAYBACK_SPEED_1_2;
            else if (podcastSpeed < 1.63f) speedIcon = CommandButton.ICON_PLAYBACK_SPEED_1_5;
            else if (podcastSpeed < 1.88f) speedIcon = CommandButton.ICON_PLAYBACK_SPEED_1_8;
            else speedIcon = CommandButton.ICON_PLAYBACK_SPEED_2_0;

            CommandButton speedBtn = new CommandButton.Builder(speedIcon)
                    .setSessionCommand(COMMAND_CYCLE_PODCAST_SPEED)
                    .setDisplayName(loc.getString(R.string.action_podcast_speed, formatSpeedLabel(podcastSpeed)))
                    .setSlots(CommandButton.SLOT_OVERFLOW)
                    .setEnabled(hasTrack)
                    .build();

            CommandButton likeBtn = new CommandButton.Builder(
                    liked ? CommandButton.ICON_HEART_FILLED : CommandButton.ICON_HEART_UNFILLED)
                    .setSessionCommand(COMMAND_TOGGLE_LIKE)
                    .setDisplayName(loc.getString(liked ? R.string.action_unlike : R.string.action_like))
                    .setSlots(CommandButton.SLOT_OVERFLOW)
                    .setEnabled(hasTrack)
                    .build();

            CommandButton dislikeBtn = new CommandButton.Builder(CommandButton.ICON_THUMB_DOWN_UNFILLED)
                    .setSessionCommand(COMMAND_DISLIKE_SKIP)
                    .setDisplayName(loc.getString(R.string.action_dislike))
                    .setSlots(CommandButton.SLOT_OVERFLOW)
                    .setEnabled(hasTrack)
                    .build();

            List<CommandButton> podcastList = new ArrayList<>(5);
            podcastList.add(back15Btn);
            podcastList.add(fwd30Btn);
            podcastList.add(speedBtn);
            podcastList.add(likeBtn);
            podcastList.add(dislikeBtn);
            return podcastList;
        }

        CommandButton likeBtn = new CommandButton.Builder(
                liked ? CommandButton.ICON_HEART_FILLED : CommandButton.ICON_HEART_UNFILLED)
                .setSessionCommand(COMMAND_TOGGLE_LIKE)
                .setDisplayName(loc.getString(liked ? R.string.action_unlike : R.string.action_like))
                .setSlots(CommandButton.SLOT_BACK_SECONDARY, CommandButton.SLOT_OVERFLOW)
                .setEnabled(hasTrack)
                .build();

        String mode = playbackMode();
        int modeIcon;
        int modeLabel;
        switch (mode) {
            case "one":
                modeIcon = CommandButton.ICON_REPEAT_ONE;
                modeLabel = R.string.action_mode_repeat_one;
                break;
            case "all":
                modeIcon = CommandButton.ICON_REPEAT_ALL;
                modeLabel = R.string.action_mode_repeat_all;
                break;
            case "shuffle":
                modeIcon = CommandButton.ICON_SHUFFLE_ON;
                modeLabel = R.string.action_mode_shuffle;
                break;
            default:
                modeIcon = CommandButton.ICON_REPEAT_OFF;
                modeLabel = R.string.action_mode_off;
                break;
        }
        CommandButton modeBtn = new CommandButton.Builder(modeIcon)
                .setSessionCommand(COMMAND_CYCLE_MODE)
                .setDisplayName(loc.getString(modeLabel))
                .setSlots(CommandButton.SLOT_FORWARD_SECONDARY, CommandButton.SLOT_OVERFLOW)
                .setEnabled(true)
                .build();

        CommandButton dislikeBtn = new CommandButton.Builder(CommandButton.ICON_THUMB_DOWN_UNFILLED)
                .setSessionCommand(COMMAND_DISLIKE_SKIP)
                .setDisplayName(loc.getString(R.string.action_dislike))
                .setSlots(CommandButton.SLOT_OVERFLOW)
                .setEnabled(hasTrack)
                .build();

        List<CommandButton> list = new ArrayList<>(3);
        list.add(likeBtn);
        list.add(modeBtn);
        list.add(dislikeBtn);
        return list;
    }

    private void refreshSessionButtons() {
        if (session == null) return;
        String id = track.optString("id");
        String reaction = reactions == null ? "" : reactions.get(id);
        String lang = BreezeLanguage.localized(this).getResources().getConfiguration().getLocales().toLanguageTags();
        String key = (mirror != null) + "|" + (!id.isEmpty()) + "|" + isPodcastActive() + "|" + podcastSpeed + "|" + reaction + "|" + playbackMode() + "|" + lang;
        if (key.equals(lastSessionButtonsKey)) return;
        lastSessionButtonsKey = key;
        session.setMediaButtonPreferences(buildMediaButtons());
    }

    private static ListenableFuture<SessionResult> completedSessionResult(int code) {
        SessionResult result = new SessionResult(code);
        return new ListenableFuture<SessionResult>() {
            @Override public void addListener(Runnable listener, Executor executor) { executor.execute(listener); }
            @Override public boolean cancel(boolean mayInterruptIfRunning) { return false; }
            @Override public boolean isCancelled() { return false; }
            @Override public boolean isDone() { return true; }
            @Override public SessionResult get() { return result; }
            @Override public SessionResult get(long timeout, java.util.concurrent.TimeUnit unit) { return result; }
        };
    }

    private boolean isTelevision() {
        return (getResources().getConfiguration().uiMode & Configuration.UI_MODE_TYPE_MASK)
                == Configuration.UI_MODE_TYPE_TELEVISION;
    }

    private void registerScreenReceiver() {
        if (screenReceiver != null) return;
        screenReceiver = new BroadcastReceiver() {
            @Override public void onReceive(Context context, Intent intent) {
                if (intent == null || destroying || player == null) return;
                String action = intent.getAction();
                if (Intent.ACTION_USER_PRESENT.equals(action)) {
                    LockScreenPlayerActivity.dismissIfShowing();
                } else if (Intent.ACTION_SCREEN_ON.equals(action)) {
                    maybeOpenLockScreenPlayer();
                }
            }
        };
        IntentFilter filter = new IntentFilter();
        filter.addAction(Intent.ACTION_SCREEN_ON);
        filter.addAction(Intent.ACTION_USER_PRESENT);
        try {
            if (Build.VERSION.SDK_INT >= 33) registerReceiver(screenReceiver, filter, RECEIVER_NOT_EXPORTED);
            else registerReceiver(screenReceiver, filter);
        } catch (Exception ignored) { }
    }

    void maybeOpenLockScreenPlayer() {
        if (destroying || player == null || isTelevision() || !lockScreenPlayerEnabled(this)) return;
        if (!(player.isPlaying() || awaitingNativeAudio() || mirrorIntent()) || displayTrack().optString("id").isEmpty()) return;
        KeyguardManager km = (KeyguardManager) getSystemService(KEYGUARD_SERVICE);
        if (km == null || !km.isKeyguardLocked()) return;
        try {
            Intent intent = new Intent(this, LockScreenPlayerActivity.class);
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK
                    | Intent.FLAG_ACTIVITY_SINGLE_TOP
                    | Intent.FLAG_ACTIVITY_NO_USER_ACTION);
            startActivity(intent);
        } catch (RuntimeException blocked) {
            Log.w("BreezePlayback", "Lock-screen overlay blocked by OS permissions: " + blocked.getClass().getSimpleName());
        }
    }

    static MediaMetadata buildSessionMetadata(Context context, JSONObject track, boolean liked) {
        String id = track == null ? "" : track.optString("id");
        String rawTitle = track == null ? "" : track.optString("title").trim();
        String title = rawTitle.isEmpty() ? "Breeze" : rawTitle;
        String artist = track == null ? "" : track.optString("artist").trim();
        String kind = track == null ? "music" : track.optString("kind", "music");
        String album = "";
        if (track != null) {
            JSONObject catalog = track.optJSONObject("catalog");
            if (catalog != null) {
                JSONObject albumObj = catalog.optJSONObject("album");
                if (albumObj != null) album = albumObj.optString("title").trim();
                if (album.isEmpty()) {
                    JSONObject showObj = catalog.optJSONObject("show");
                    if (showObj != null) album = showObj.optString("title").trim();
                }
            }
            if (album.isEmpty()) {
                JSONObject podcast = track.optJSONObject("podcast");
                if (podcast != null) album = podcast.optString("feedTitle").trim();
            }
        }
        if (album.isEmpty()) {
            album = "quran".equals(kind) ? "Quran" : "podcasts".equals(kind) ? "Podcasts" : "Breeze";
        }
        String rawThumb = track == null ? "" : track.optString("thumbnail").trim();
        File cachedArt = context == null ? null : ArtworkStore.cachedFile(context, id);
        android.net.Uri artUri = cachedArt != null
                ? android.net.Uri.fromFile(cachedArt)
                : (rawThumb.isEmpty() ? null : android.net.Uri.parse(rawThumb));
        Bundle extras = new Bundle();
        extras.putString(ArtworkStore.EXTRA_TRACK_ID, id);
        extras.putString(ArtworkStore.EXTRA_THUMBNAIL, rawThumb);
        return new MediaMetadata.Builder()
                .setTitle(title)
                .setArtist(artist)
                .setAlbumTitle(album)
                .setDisplayTitle(title)
                .setSubtitle(artist.isEmpty() ? album : artist)
                .setArtworkUri(artUri)
                .setUserRating(new HeartRating(liked))
                .setMediaType("podcasts".equals(kind) ? MediaMetadata.MEDIA_TYPE_PODCAST_EPISODE : MediaMetadata.MEDIA_TYPE_MUSIC)
                .setExtras(extras)
                .build();
    }

    MediaMetadata sessionMetadata() {
        if (mirror != null) {
            // 0.6.68: the other device's song, with "Playing on <device>" beside the artist on the notification and lock screen.
            JSONObject shown = mirror.optJSONObject("track");
            MediaMetadata base = buildSessionMetadata(this, shown, reactions != null && reactions.isLiked(shown.optString("id")));
            String label = mirrorLabel(), artist = base.artist == null ? "" : base.artist.toString().trim();
            if (label.isEmpty()) return base;
            return base.buildUpon().setArtist(artist.isEmpty() ? label : artist + " · " + label).setSubtitle(label).build();
        }
        String id = track == null ? "" : track.optString("id");
        boolean liked = reactions != null && reactions.isLiked(id);
        return buildSessionMetadata(this, track, liked);
    }
    private void restorePlaybackState() {
        restorePlaybackState(stateStore.read());
    }
    private void restorePlaybackState(JSONObject saved) {
        JSONArray items=saved.optJSONArray("queue");if(items==null)return;
        int index = saved.optInt("index", -1);
        boolean removedCurrent = false;
        if (!BuildConfig.DEBUG) {
            JSONArray retained = new JSONArray();
            int retainedIndex = -1;
            for (int i = 0; i < items.length(); i++) {
                JSONObject entry = items.optJSONObject(i);
                if (entry != null && "local-demo".equals(entry.optString("source"))) {
                    if (i == index) removedCurrent = true;
                    continue;
                }
                if (i == index) retainedIndex = retained.length();
                retained.put(items.opt(i));
            }
            items = retained;
            index = retainedIndex;
        }
        try { queueState.replace(items,index,false);queueIndex=queueState.index;JSONObject restored=queueState.current();track=restored==null?new JSONObject():NativeQueue.copy(restored);
            quality=saved.optString("quality","high");repeat=saved.optString("repeat","off");shuffle=saved.optBoolean("shuffle");autoplay=saved.optBoolean("autoplay",true);autoplayConfigured=saved.optBoolean("autoplayConfigured");
            autoplayContext=NativeAutoplay.context(saved.optJSONObject("autoplayContext"));queueRevision=Math.max(0,saved.optLong("queueRevision"));restoredPosition=removedCurrent?0:Math.max(0,saved.optLong("positionMs"));recoverPlaying=!removedCurrent&&saved.optBoolean("active");
            double savedVolume=saved.optDouble("volume",1);setMasterVolume((float)(Double.isFinite(savedVolume)?Math.max(0,Math.min(1,savedVolume)):1));
            Log.i("BreezePlayback","Restored paused local queue entries="+queue.size()+" revision="+queueRevision);
        }catch(Exception invalid){queue.clear();queueIndex=queueState.index=-1;queueState.contentVersion++;track=new JSONObject();Log.w("BreezePlayback","Saved queue could not be restored");}
    }
    String cachedQueueJson() {
        if (cachedQueueVersion != queueState.contentVersion || cachedQueueSize != queue.size() || cachedQueueText == null) {
            cachedQueueText = new JSONArray(queue).toString();
            cachedQueueVersion = queueState.contentVersion;
            cachedQueueSize = queue.size();
        }
        return cachedQueueText;
    }
    private String currentPlaybackStateJson() {
        if (personalPlayback != null) return personalPlayback;
        if (stateStore == null || player == null) return null;
        MediaItem item = player.getCurrentMediaItem();
        long position = item != null && item.mediaId.equals(track.optString("id")) ? player.getCurrentPosition() : restoredPosition;
        float reportedVolume = crossfading ? masterVolume : player.getVolume();
        String core = object("version", 1, "index", queueIndex,
                "positionMs", Math.max(0, position), "active", playRequested && (player.getPlayWhenReady() || awaitingNativeAudio()),
                "queueRevision", queueRevision, "quality", quality, "repeat", repeat, "shuffle", shuffle,
                "autoplay", autoplay, "autoplayConfigured", autoplayConfigured,
                "autoplayContext", autoplayContext, "volume", reportedVolume).toString();
        return core.substring(0, core.length() - 1) + ",\"queue\":" + cachedQueueJson() + "}";
    }
    private void savePlaybackState() {
        String encoded = currentPlaybackStateJson();
        if (encoded == null || encoded.equals(lastSavedStateJson)) return;
        lastSavedStateJson = encoded;
        stateSavedAt = SystemClock.elapsedRealtime();
        stateWrites.execute(() -> stateStore.writeJson(encoded));
    }
    private void flushPlaybackState() {
        String encoded = currentPlaybackStateJson();
        if (encoded == null || encoded.equals(lastSavedStateJson)) return;
        lastSavedStateJson = encoded;
        stateSavedAt = SystemClock.elapsedRealtime();
        stateStore.writeJson(encoded);
    }
    private void cancelAutoplay() {
        boolean waiting=autoplayLoading&&advanceAfterAutoplay;
        autoplayGeneration++;if(autoplayTask!=null)autoplayTask.cancel(true);if(autoplayThread!=0)ExtractorDownloader.cancelThread(autoplayThread);
        autoplayTask=null;autoplayLoading=false;advanceAfterAutoplay=false;autoplaySeed="";
        if(waiting&&!loading)releaseTransition();
    }
    private void updateAutoplayContext(JSONObject payload) {
        if(payload.optJSONObject("autoplayContext")==null)return;JSONObject next=NativeAutoplay.context(payload.optJSONObject("autoplayContext"));
        // Taste weights shift with every listen; only negative feedback or category changes restart a lookup.
        JSONObject a=NativeQueue.copy(next),b=NativeQueue.copy(autoplayContext);a.remove("tasteArtists");b.remove("tasteArtists");
        if(!a.toString().equals(b.toString()))cancelAutoplay();autoplayContext=next;
    }
    /** 0.6.46: suggestions follow the last song the listener queued themself, or the playing song if none is queued. */
    // 0.6.65: a suggestion moved into Up next does not count, so taking one keeps the rest (NativeAutoplay.anchorIndex).
    JSONObject autoplayAnchor(){int at=NativeAutoplay.anchorIndex(queue,queueIndex);JSONObject anchor=at>queueIndex?queue.get(at):track;
        // 0.6.59: a fan upload or video has no usable radio; suggestions keep following the last official song.
        return NativeAutoplay.officialAnchor(queue,anchor,at);}
    private void pruneAutoplayPolicy() {
        if (roomFollower) return;
        if(!NativeAutoplay.supported(track)||queueIndex<0)return;JSONArray suggestions=new JSONArray();java.util.Set<String> excluded=new java.util.HashSet<>();
        for(int i=0;i<queue.size();i++){JSONObject entry=queue.get(i);if(i>queueIndex&&entry.optString("queueOrigin").equals("autoplay"))suggestions.put(entry);else excluded.add(entry.optString("id"));}
        // 0.6.66: while a re-steer waits, the shown suggestions are judged against the radio they came from.
        JSONObject seed=autoplayAnchor();
        if(!steerChain.isEmpty()){if(NativeAutoplay.chain(seed).equals(steerChain))clearResteer();else{seed=NativeQueue.copy(seed);try{seed.put("autoplayChain",steerChain);}catch(Exception impossible){throw new IllegalStateException(impossible);}}}
        JSONArray keep=NativeAutoplay.select(suggestions,seed,autoplayContext,excluded);java.util.Set<String> ids=new java.util.HashSet<>();for(int i=0;i<keep.length();i++)ids.add(keep.optJSONObject(i).optString("id"));
        for(int i=queue.size()-1;i>queueIndex;i--)if(queue.get(i).optString("queueOrigin").equals("autoplay")&&!ids.contains(queue.get(i).optString("id"))){queue.remove(i);queueState.contentVersion++;}
    }
    void ensureAutoplay(boolean advanceWhenReady) { ensureAutoplay(advanceWhenReady, false); }
    private void ensureAutoplay(boolean advanceWhenReady,boolean resteerNow) {
        if (roomFollower) return;
        if(!autoplay||!NativeAutoplay.supported(track)||queueIndex<0||deadline>0&&System.currentTimeMillis()>=deadline){if(!autoplay)clearResteer();return;}
        // 0.6.66: a waiting re-steer runs when its minute is up, or as soon as nothing the listener chose is left before
        // the suggestions (the queue has reached them).
        final boolean steering=!steerChain.isEmpty();
        boolean steerDue=steering&&(resteerNow||!NativeAutoplay.listenerEntriesAhead(queue,queueIndex));
        if(!advanceWhenReady&&!steerDue&&(!playRequested||queue.size()-queueIndex>3))return;
        final JSONObject anchor=autoplayAnchor();if(!NativeAutoplay.supported(anchor))return;
        if(autoplayLoading&&autoplaySeed.equals(anchor.optString("queueId"))){advanceAfterAutoplay|=advanceWhenReady;if(advanceWhenReady){playRequested=true;holdTransition();emit();}return;}
        cancelAutoplay();autoplayLoading=true;advanceAfterAutoplay=advanceWhenReady;autoplaySeed=anchor.optString("queueId");if(advanceWhenReady){playRequested=true;holdTransition();}
        if(steering){resteerDue=0;main.removeCallbacks(resteerTask);Log.i("BreezePlayback","Suggestions re-steer now");}
        final long token=autoplayGeneration;final String slot=autoplaySeed;final JSONObject seed=NativeQueue.copy(anchor),context=NativeQueue.copy(autoplayContext);JSONArray queuedIds=new JSONArray();for(JSONObject entry:queue)queuedIds.put(entry.optString("id"));try{context.put("_queuedIds",queuedIds).put("_mixSeeds",NativeAutoplay.mixSeeds(queue,anchor,NativeAutoplay.MIX_SEEDS-1,queueIndex));}catch(Exception ignored){}autoplayError="";emit();
        autoplayTask=autoplayWorker.submit(()->{autoplayThread=Thread.currentThread().getId();try{JSONArray candidates=autoplayProvider.load(seed,context);
            // 0.6.59: choose here, off the main thread (the 0.6.55 trace: 65-93 ms on the main thread per fill).
            java.util.Set<String> queuedAtRequest=new java.util.HashSet<>();JSONArray queuedNow=context.optJSONArray("_queuedIds");if(queuedNow!=null)for(int i=0;i<queuedNow.length();i++)queuedAtRequest.add(queuedNow.optString(i));
            final JSONArray picked=NativeAutoplay.select(candidates==null?new JSONArray():candidates,seed,context,queuedAtRequest);main.post(()->{
            if(token!=autoplayGeneration||!autoplay||!slot.equals(autoplayAnchor().optString("queueId")))return;
            boolean advance=advanceAfterAutoplay;autoplayLoading=false;advanceAfterAutoplay=false;autoplayTask=null;
            java.util.Set<String> excluded=new java.util.HashSet<>();for(JSONObject entry:queue)excluded.add(entry.optString("id"));JSONArray selected=NativeAutoplay.keepAvailable(picked,excluded,autoplayContext);
            String chain=NativeAutoplay.chain(seed);
            // 0.6.66 re-steer: the next few suggestions stay; later ones make room for the new mix. With nothing new
            // found, all of them stay and follow the new radio.
            if(steering&&!steerChain.isEmpty()){int kept=NativeAutoplay.steerSuggestions(queue,queueIndex,selected.length()>0?NativeAutoplay.RESTEER_KEEP:Integer.MAX_VALUE,chain);
                if(selected.length()>8-Math.min(kept,3)){JSONArray trimmed=new JSONArray();for(int i=0;i<8-Math.min(kept,3);i++)trimmed.put(selected.opt(i));selected=trimmed;}
                clearResteer();queueState.contentVersion++;queueRevision++;Log.i("BreezePlayback","Suggestions re-steered kept="+kept+" new="+selected.length());}
            java.util.Set<String> used=new java.util.HashSet<>();for(JSONObject entry:queue)used.add(entry.optString("queueId"));for(int i=0;i<selected.length()&&queue.size()<1000;i++){JSONObject entry=NativeQueue.normalize(selected.optJSONObject(i),used,"autoplay");try{entry.put("autoplayChain",chain);}catch(Exception ignored){}queue.add(entry);}
            if(selected.length()>0){queueState.contentVersion++;queueRevision++;savePlaybackState();}Log.i("BreezePlayback","Native related fill entries="+selected.length()+" advance="+advance);
            if(advance&&selected.length()>0&&playRequested)advance(true);else {
                releaseTransition();
                if(advance&&selected.length()==0){
                    autoplayError="No next track found. Add a song to the queue or choose another track.";
                    if(reactions!=null&&reactions.isDisliked(track.optString("id")))pause();
                }
                emit();if(advance&&selected.length()==0)MainActivity.emitEvent(object("type","nextUnavailable","message",autoplayError));
            }
        });}catch(Exception error){main.post(()->{if(token!=autoplayGeneration)return;boolean requestedNext=advanceAfterAutoplay;autoplayLoading=false;advanceAfterAutoplay=false;autoplayTask=null;releaseTransition();autoplayError="Related tracks are unavailable. Try Next again.";Log.w("BreezePlayback","Native related lookup failed: "+error.getClass().getSimpleName());if(requestedNext&&reactions!=null&&reactions.isDisliked(track.optString("id")))pause();emit();if(requestedNext)MainActivity.emitEvent(object("type","nextUnavailable","message",autoplayError));});}finally{autoplayThread=0;}});
    }

    private void advance() { advance(false); }
    private void advance(boolean manual) {
        if (roomFollower && !manual) return;
        if (deadline > 0 && System.currentTimeMillis() >= deadline) { expireTimer();return; }
        pruneAutoplayPolicy();
        if (queue.isEmpty() || queueIndex < 0) {
            MainActivity.emitEvent(object("type", "ended", "nativeQueue", false,"nativeAutoplay",true)); return;
        }
        queueState.index = queueIndex; queueState.pruneAutoplay();
        int next = queueIndex + 1;
        if (repeat.equals("one") && !manual) next = queueIndex;
        else if (shuffle && queue.size() > 1) {
            java.util.ArrayList<Integer> candidates = new java.util.ArrayList<>();
            for (int i = 0; i < queue.size(); i++) if (i != queueIndex
                    && (manual || autoplay || !queue.get(i).optString("queueOrigin").equals("autoplay"))) candidates.add(i);
            if (candidates.isEmpty()) { MainActivity.emitEvent(object("type", "ended", "nativeQueue", true)); return; }
            next = candidates.get((int) (Math.random() * candidates.size()));
        }
        else if (next >= queue.size() && repeat.equals("all")) next = 0;
        if (next >= queue.size() || !autoplay && next != queueIndex && queue.get(next).optString("queueOrigin").equals("autoplay")) {
            if(autoplay&&NativeAutoplay.supported(track))ensureAutoplay(true);
            else if(manual)MainActivity.emitEvent(object("type","nextUnavailable","message","No next song. Add one to the queue or enable autoplay."));
            else MainActivity.emitEvent(object("type", "ended", "nativeQueue", true,"nativeAutoplay",true)); return;
        }
        queueIndex = next;
        JSONObject t = queue.get(next);
        play(object("id", t.optString("id"), "track", t, "quality", quality), () -> { }, this::reportError);
    }

    public void setTimer(long value) {
        long requested = Math.max(0, value);
        SleepTimer.schedule(this, requested);
        deadline = requested;
        emit();
    }

    public void expireTimer() {
        if (deadline <= 0) return;
        cancelCrossfade();
        clearInterruption();
        setTimer(0);
        generation++;
        playRequested=false;cancelAutoplay();releaseTransition();
        cancelResolution("The sleep timer has expired.");
        cancelPreparation();
        loading = false;
        player.pause();
        clearRecoveryForeground();
        savePlaybackState();emit();
        MainActivity.emitEvent(object("type", "timerExpired", "expired", true));
    }

    /** Polls once a second, only while an interruption is pending (at most InterruptionResume.LIMIT_MS). */
    void checkInterruption() {
        main.removeCallbacks(interruptionCheck);
        if (destroying || player == null) return;
        long now = SystemClock.elapsedRealtime();
        if (interruption.suppressed()) {
            if (player.getPlaybackSuppressionReason() != Player.PLAYBACK_SUPPRESSION_REASON_TRANSIENT_AUDIO_FOCUS_LOSS) interruption.suppressionEnded();
            else if (interruption.suppressionTooLong(now)) {
                Log.i("BreezePlayback", "Interruption lasted too long; staying paused");
                pause();
                return;
            }
        }
        if (interruption.waitingToResume()) {
            if (!playRequested || player.getPlayWhenReady()) interruption.clear();
            else {
                android.media.AudioManager audio = (android.media.AudioManager) getSystemService(AUDIO_SERVICE);
                boolean otherAudio = audio != null && audio.isMusicActive();
                boolean inCall = audio != null && audio.getMode() != android.media.AudioManager.MODE_NORMAL;
                InterruptionResume.Action action = interruption.check(now, otherAudio, inCall);
                if (action == InterruptionResume.Action.RESUME) {
                    Log.i("BreezePlayback", "Other audio stopped; resuming");
                    resume();
                    return;
                }
                if (action == InterruptionResume.Action.GIVE_UP) {
                    Log.i("BreezePlayback", "Interruption lasted too long; staying paused");
                    pause();
                    return;
                }
            }
        }
        if (interruption.suppressed() || interruption.waitingToResume()) main.postDelayed(interruptionCheck, 1000);
    }

    private void clearInterruption() { interruption.clear(); main.removeCallbacks(interruptionCheck); }

    public void pause() { if(player.isPlaying()||playRequested)markListening();clearInterruption();playRequested=false;generation++;cancelAutoplay();releaseTransition(); cancelResolution("Playback was paused."); cancelPreparation(); if (loading) {player.clearMediaItems();loadedDownloadId="";} loading = false; player.pause();clearRecoveryForeground();savePlaybackState(); emit(); }
    public void resume() {
        clearInterruption();
        playRequested=true;
        if(loading||autoplayLoading&&advanceAfterAutoplay){holdTransition();emit();return;}
        if (deadline > 0 && System.currentTimeMillis() >= deadline) setTimer(0);
        MediaItem item = player.getCurrentMediaItem();
        if (!track.optString("id").isEmpty() && (item == null || !item.mediaId.equals(track.optString("id")))) {
            play(object("id", track.optString("id"), "track", track, "quality", quality), () -> { }, this::reportError);
        } else { applyEffectivePlaybackSpeed(); player.play();savePlaybackState();ensureAutoplay(false); emit(); }
    }
    public void stopPlayback() {
        clearInterruption();
        persistProfileProgress(false);
        playRequested=false;cancelAutoplay();releaseTransition();
        generation++;
        cancelResolution("Playback was stopped.");
        cancelPreparation();
        loading = false;
        queue.clear(); queueIndex = -1; queueState.index = -1; queueState.contentVersion++;
        track = new JSONObject(); qualityLabel = "";
        player.stop(); player.clearMediaItems();loadedDownloadId="";clearRecoveryForeground(); exportCurrent();queueRevision++;restoredPosition=0;savePlaybackState();emit();
    }
    void userCommand(String type, JSONObject payload) {
        if (routeMirror(type, payload)) return;
        if ("seekDelta".equals(type)) {
            double seconds = Math.max(0, currentTrackPositionMs() / 1000.0 + payload.optDouble("seconds"));
            if (MainActivity.routeRoomControl("seek", object("seconds", seconds))) return;
        } else if (MainActivity.routeRoomControl(type, payload)) return;
        remoteCommand(type, payload);
    }

    public void remoteCommand(String type, JSONObject p) {
        updateAutoplayContext(p);
        pruneAutoplayPolicy();
        switch (type) {
            case "play": play(p, () -> { }, this::reportError); break;
            case "toggle": if (player.isPlaying() || loading) pause(); else resume(); break;
            case "pause": pause(); break;
            case "resume": resume(); break;
            case "stop": stopPlayback(); break;
            case "next": advance(true); break;
            case "previous":
                if (currentTrackPositionMs() > 3000) seekSessionTo(0);
                else if (queueIndex > 0) {
                    JSONObject previous = queue.get(--queueIndex);
                    play(object("id", previous.optString("id"), "track", previous, "quality", quality), () -> { }, this::reportError);
                }
                break;
            case "seek": seekSessionTo((long) (Math.max(0, p.optDouble("seconds", 0)) * 1000)); break;
            case "seekDelta": seekByDeltaMs(Math.round(p.optDouble("seconds", 0) * 1000.0)); break;
            case "podcastSpeed":
                if (p.optBoolean("cycle", false)) cyclePodcastSpeed();
                else setPodcastSpeed(p.optDouble("value", 1.0));
                return;
            case "equalizer":
                if (equalizer != null) equalizer.applyPayload(p);
                emit();
                return;
            case "crossfade":
                setCrossfadeSeconds(p.optInt("seconds", 0));
                return;
            case "normalization":
                volumeNormalizer.enabled=p.optBoolean("enabled",true);
                if (crossfadeNormalizer != null) crossfadeNormalizer.enabled = volumeNormalizer.enabled;
                getSharedPreferences("playback",MODE_PRIVATE).edit().putBoolean("normalization",volumeNormalizer.enabled).apply();break;
            case "volume":
                double requestedVolume=p.optDouble("value",1);setMasterVolume((float)(Double.isFinite(requestedVolume)?Math.max(0,Math.min(1,requestedVolume)):1));savePlaybackState();break;
            case "timer":
                long d = p.optLong("deadline", 0);
                setTimer(d > System.currentTimeMillis() && d < System.currentTimeMillis() + 86_400_001 ? d : 0);
                break;
            case "quality": cancelPreparation(); if (p.optString("value").matches("low|medium|high|ultra")) quality = p.optString("value"); break;
            case "shuffle": cancelPreparation(); shuffle = p.optBoolean("value", false); queueRevision++; savePlaybackState(); break;
            case "repeat": cancelPreparation(); if (p.optString("value").matches("off|all|one")) repeat = p.optString("value"); queueRevision++; savePlaybackState(); break;
            case "autoplay": cancelPreparation(); autoplay = p.optBoolean("value", !autoplay); autoplayConfigured = true;if(!autoplay)cancelAutoplay();else ensureAutoplay(false);queueRevision++;savePlaybackState(); break;
            case "queueEdit": queueEdit(p); break;
            case "enqueue":
                JSONObject edit = NativeQueue.copy(p);
                try { edit.put("action", "enqueue"); } catch (Exception ignored) { }
                queueEdit(edit);
                break;
            case "toggleLike": toggleLikeCurrent(); return;
            case "dislikeSkip": dislikeAndSkipCurrent(); return;
            case "cycleMode": cyclePlaybackMode(); return;
            case "lockScreenPlayer": setLockScreenPlayerEnabled(p.optBoolean("enabled", true)); return;
            default: throw new IllegalArgumentException("This remote command is not supported.");
        }
        emit();
        schedulePreparation();
    }

    void emitTick() {
        if (player == null || destroying) return;
        if (!player.isPlaying() && !loading && player.getPlaybackState() != Player.STATE_BUFFERING && deadline == 0 && !mirrorPlaying()) return;
        emit(true);
    }

    public void emit() {
        emit(false);
    }

    private void emit(boolean tickOnly) {
        if (player == null || destroying) return;
        long duration = currentTrackDurationMs();
        String trackId = currentTrackId();
        String reaction = reactions == null ? "" : reactions.get(trackId);
        JSONObject event = object("type", "playback", "playing", player.isPlaying(),
                "buffering", player.getPlaybackState() == Player.STATE_BUFFERING,
                "playIntent", loading ? playRequested : player.getPlayWhenReady(),
                "loading", loading || player.getPlaybackState() == Player.STATE_BUFFERING,
                "currentTime", currentTrackPositionMs() / 1000.0,
                "duration", duration == C.TIME_UNSET ? track.optDouble("duration", 0) : duration / 1000.0,
                "trackId", trackId, "track", track, "queueIndex", queueIndex,
                "qualityLabel", qualityLabel, "deadline", deadline, "timerDeadline", deadline,
                "volume", crossfading ? masterVolume : player.getVolume(), "quality", quality,
                "normalization",volumeNormalizer.enabled,"normalizationActive",volumeNormalizer.enabled&&volumeNormalizer.processingPcm,
                "normalizationFrames",volumeNormalizer.processedFrames,"normalizationGain",volumeNormalizer.appliedGain,
                "shuffle", shuffle, "repeat", repeat, "playbackMode", playbackMode(),
                "trackReaction", reaction, "pendingReactions", reactions == null ? new JSONObject() : reactions.pendingSnapshot(),
                "lockScreenPlayer", lockScreenPlayerEnabled(this),
                "podcastSpeed", podcastSpeed,
                "crossfadeSeconds", crossfadeSeconds,
                "equalizer", equalizer == null ? new JSONObject() : equalizer.toJson(),
                "autoplay", autoplay, "autoplayConfigured", autoplayConfigured, "serviceAvailable", true,"queueRevision",queueRevision,"autoplayLoading",autoplayLoading,"autoplayError",autoplayError,"canNext",canNext(),"canPrevious",canPrevious());
        try { event.put("startup", object("resolvedMs", resolvedMs, "readyMs", readyMs, "firstAudioMs", firstAudioMs,
                "source", playbackSource, "cachedBytesAtStart", cachedBytesAtStart)); } catch (Exception ignored) { }
        // 0.6.59: the snapshot keeps the whole queue, but the page receives it only when it changed. The 0.6.55
        // trace showed the page rebuilding a full queue every second (77 ms per update, some over 1 s).
        String queueText = cachedQueueJson(), core = event.toString();
        boolean sameQueue = queueText.equals(pageQueueText);
        if (!tickOnly || !sameQueue || latestSnapshot.length() <= 2) {
            latestSnapshot = core.substring(0, core.length() - 1) + ",\"queue\":" + queueText + "}";
            latestSnapshotAt = System.currentTimeMillis();
        }
        if (MainActivity.emitPlayback(sameQueue ? core.substring(0, core.length() - 1) + ",\"queueUnchanged\":true}" : latestSnapshot)) {
            pageQueueText = queueText;
        }
        refreshSessionButtons();
        MainActivity.keepTelevisionAwake(player.isPlaying() || awaitingNativeAudio());
        if(sessionPlayer!=null)sessionPlayer.refresh();
        for (StateListener listener : stateListeners) {
            try { listener.onPlaybackStateUpdated(); } catch (Exception ignored) { }
        }
        try {
            HomeWidgets.onPlaybackState(this, new HomeWidgets.State(trackId, track.optString("title"), track.optString("artist"),
                    track.optString("thumbnail"), player.isPlaying(), loading || player.getPlaybackState() == Player.STATE_BUFFERING, canNext(), true));
        } catch (Exception ignored) { }
    }
    private void persistProfileProgress(boolean completed) {
        if(player==null||destroying||loading||!MediaTracks.isPodcastEpisode(track))return;
        MediaItem media=player.getCurrentMediaItem();if(media==null||!media.mediaId.equals(track.optString("id")))return;
        if(!completed&&player.getPlaybackState()==Player.STATE_ENDED)return;
        JSONObject saved=NativeQueue.copy(track);double position=player.getCurrentPosition()/1000.0;
        double duration=player.getDuration()==C.TIME_UNSET?track.optDouble("duration"):player.getDuration()/1000.0;
        progressSavedAt=SystemClock.elapsedRealtime();
        profileWrites.execute(()->{try{PodcastProgress.get(this).playbackProgress(saved,position,duration,completed);}catch(Exception failure){Log.w("BreezeProfile","Could not persist podcast progress",failure);}});
    }
    private void persistCompletedTrackProgress(JSONObject completedTrack) {
        if(destroying||!MediaTracks.isPodcastEpisode(completedTrack))return;
        JSONObject saved=NativeQueue.copy(completedTrack);
        double duration=completedTrack.optDouble("duration",0);
        progressSavedAt=SystemClock.elapsedRealtime();
        profileWrites.execute(()->{try{PodcastProgress.get(this).playbackProgress(saved,duration,duration,true);}catch(Exception failure){Log.w("BreezeProfile","Could not persist podcast progress",failure);}});
    }

    @Nullable @Override public MediaSession onGetSession(MediaSession.ControllerInfo controllerInfo) { return session; }
    @Override public int onStartCommand(Intent intent,int flags,int startId) {
        super.onStartCommand(intent,flags,startId);
        if(intent==null&&recoverPlaying&&!track.optString("id").isEmpty()){
            recoverPlaying=false;
            if(deadline<=0||deadline>System.currentTimeMillis()){
                if(startRecoveryForeground()){Log.i("BreezePlayback","Resuming active playback after system service restart");resume();}
                else {playRequested=false;loading=false;player.pause();savePlaybackState();emit();MainActivity.emitEvent(object("type","error","message","Android blocked background playback. Open Breeze to resume."));}
            }
            else {playRequested=false;savePlaybackState();Log.i("BreezePlayback","Expired timer prevented system restart playback");}
        }
        return START_STICKY;
    }
    /**
     * 0.6.30 (user decision): swiping Breeze away from Recents stops the audio. The queue and position are
     * kept so the next launch opens paused where it was. Home and screen-off never remove the task, so
     * background listening there is unchanged.
     */
    @Override public void onTaskRemoved(Intent rootIntent) {
        try { if (playRequested || loading || autoplayLoading || player.isPlaying()) pause(); } catch (Exception ignored) { }
        try { savePlaybackState(); flushPlaybackState(); } catch (Exception ignored) { }
        clearRecoveryForeground();
        stopSelf();
        super.onTaskRemoved(rootIntent);
    }

    @Override public void onDestroy() {
        if (screenReceiver != null) {
            try { unregisterReceiver(screenReceiver); } catch (Exception ignored) { }
            screenReceiver = null;
        }
        stateListeners.clear();
        try { HomeWidgets.onServiceStopped(this); } catch (Exception ignored) { }
        LockScreenPlayerActivity.dismissIfShowing();
        cancelAutoplay();releaseTransition();clearRecoveryForeground();autoplayWorker.shutdownNow();
        cancelCrossfade();
        persistProfileProgress(false);profileWrites.shutdown();
        stateWrites.shutdown();
        try { stateWrites.awaitTermination(1500, java.util.concurrent.TimeUnit.MILLISECONDS); } catch (InterruptedException ignored) { }
        flushPlaybackState();
        destroying=true;
        instance = null; generation++; main.removeCallbacks(tick); clearInterruption(); cancelResolution("The audio service stopped."); cancelPreparation();
        worker.shutdownNow(); preparation.shutdownNow(); lookAhead.shutdownNow();
        if (equalizer != null) equalizer.release();
        player.release();loadedDownloadId=""; session.release(); exportCurrent();
        try {
            JSONObject stopped = new JSONObject(latestSnapshot);
            stopped.put("playing", false).put("loading", false).put("serviceAvailable", false);
            latestSnapshot = stopped.toString();
            latestSnapshotAt = System.currentTimeMillis();
            MainActivity.emitEvent(stopped);
        } catch (Exception ignored) { }
        super.onDestroy();
    }
}
