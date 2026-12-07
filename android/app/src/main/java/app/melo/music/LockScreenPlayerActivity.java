package app.melo.music;

import android.app.Activity;
import android.app.KeyguardManager;
import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.os.Build;
import android.os.Bundle;
import android.text.SpannableString;
import android.text.Spanned;
import android.text.style.ForegroundColorSpan;
import android.view.MotionEvent;
import android.view.View;
import android.view.WindowManager;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.ProgressBar;
import android.widget.SeekBar;
import android.widget.TextView;
import androidx.media3.common.C;
import androidx.media3.common.MediaMetadata;
import java.lang.ref.WeakReference;
import java.util.Locale;
import org.json.JSONObject;

/** Full-screen audio-only lock-screen player layered cleanly over high-res or offline artwork. */
public final class LockScreenPlayerActivity extends Activity implements PlaybackService.StateListener {
    private static WeakReference<LockScreenPlayerActivity> current = new WeakReference<>(null);

    private View root, overlay, modeButton, podcastControlsRow;
    private ImageView artworkView, fallbackMark, modeIcon;
    private TextView brandView, timerView, titleView, artistView, albumView, elapsedView, durationView, modeLabel, back15Button, podcastSpeedButton, forward30Button;
    private ImageButton prevButton, playPauseButton, nextButton, likeButton, dislikeButton, openAppButton, closeButton;
    private ProgressBar loadingView;
    private SeekBar seekBar;

    private boolean userSeeking;
    private String loadedArtworkKey = "";
    private long currentDurationMs;
    private float swipeStartY;
    private boolean swiping;

    static void dismissIfShowing() {
        LockScreenPlayerActivity activity = current.get();
        if (activity != null && !activity.isFinishing() && !activity.isDestroyed()) {
            activity.runOnUiThread(() -> {
                if (!activity.isFinishing() && !activity.isDestroyed()) activity.finish();
            });
        }
    }

    @Override protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        current = new WeakReference<>(this);
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(true);
        } else {
            getWindow().addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED);
        }
        getWindow().setStatusBarColor(Color.TRANSPARENT);
        getWindow().setNavigationBarColor(Color.TRANSPARENT);
        if (Build.VERSION.SDK_INT >= 28) {
            WindowManager.LayoutParams lp = getWindow().getAttributes();
            lp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
            getWindow().setAttributes(lp);
        }
        getWindow().getDecorView().setSystemUiVisibility(
                View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                        | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                        | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);

        setContentView(R.layout.activity_lock_screen_player);
        root = findViewById(R.id.lock_root);
        overlay = findViewById(R.id.lock_overlay);
        artworkView = findViewById(R.id.lock_artwork);
        fallbackMark = findViewById(R.id.lock_fallback_mark);
        brandView = findViewById(R.id.lock_brand);
        timerView = findViewById(R.id.lock_timer);
        titleView = findViewById(R.id.lock_title);
        artistView = findViewById(R.id.lock_artist);
        albumView = findViewById(R.id.lock_album);
        seekBar = findViewById(R.id.lock_seek);
        elapsedView = findViewById(R.id.lock_elapsed);
        durationView = findViewById(R.id.lock_duration);
        prevButton = findViewById(R.id.lock_prev);
        playPauseButton = findViewById(R.id.lock_play_pause);
        loadingView = findViewById(R.id.lock_loading);
        nextButton = findViewById(R.id.lock_next);
        podcastControlsRow = findViewById(R.id.lock_podcast_controls);
        back15Button = findViewById(R.id.lock_back_15);
        podcastSpeedButton = findViewById(R.id.lock_podcast_speed);
        forward30Button = findViewById(R.id.lock_forward_30);
        likeButton = findViewById(R.id.lock_like);
        modeButton = findViewById(R.id.lock_mode_button);
        modeIcon = findViewById(R.id.lock_mode_icon);
        modeLabel = findViewById(R.id.lock_mode_label);
        dislikeButton = findViewById(R.id.lock_dislike);
        openAppButton = findViewById(R.id.lock_open_app);
        closeButton = findViewById(R.id.lock_close);

        final int baseLeft = overlay.getPaddingLeft();
        final int baseTop = overlay.getPaddingTop();
        final int baseRight = overlay.getPaddingRight();
        final int baseBottom = overlay.getPaddingBottom();
        overlay.setOnApplyWindowInsetsListener((view, insets) -> {
            if (Build.VERSION.SDK_INT >= 30) {
                android.graphics.Insets bars = insets.getInsets(android.view.WindowInsets.Type.systemBars()
                        | android.view.WindowInsets.Type.displayCutout());
                view.setPadding(baseLeft + bars.left, baseTop + bars.top, baseRight + bars.right, baseBottom + bars.bottom);
            } else {
                view.setPadding(
                        baseLeft + insets.getSystemWindowInsetLeft(),
                        baseTop + insets.getSystemWindowInsetTop(),
                        baseRight + insets.getSystemWindowInsetRight(),
                        baseBottom + insets.getSystemWindowInsetBottom());
            }
            return insets;
        });

        bindControls();
        bindSwipeDismiss();
        render();
    }

    private void bindControls() {
        closeButton.setOnClickListener(v -> finish());
        openAppButton.setOnClickListener(v -> openMainApp());
        playPauseButton.setOnClickListener(v -> withService(s -> s.userCommand("toggle", new JSONObject())));
        prevButton.setOnClickListener(v -> withService(s -> s.userCommand("previous", new JSONObject())));
        nextButton.setOnClickListener(v -> withService(s -> s.userCommand("next", new JSONObject())));
        back15Button.setOnClickListener(v -> withService(s -> s.userCommand("seekDelta", PlaybackService.object("seconds", -15))));
        forward30Button.setOnClickListener(v -> withService(s -> s.userCommand("seekDelta", PlaybackService.object("seconds", 30))));
        podcastSpeedButton.setOnClickListener(v -> withService(PlaybackService::cyclePodcastSpeed));
        likeButton.setOnClickListener(v -> withService(PlaybackService::toggleLikeCurrent));
        modeButton.setOnClickListener(v -> withService(PlaybackService::cyclePlaybackMode));
        dislikeButton.setOnClickListener(v -> withService(PlaybackService::dislikeAndSkipCurrent));

        seekBar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override public void onStartTrackingTouch(SeekBar bar) {
                userSeeking = true;
            }

            @Override public void onProgressChanged(SeekBar bar, int progress, boolean fromUser) {
                if (!fromUser || currentDurationMs <= 0) return;
                long previewMs = Math.round((progress / 1000.0) * currentDurationMs);
                elapsedView.setText(formatClock(previewMs));
            }

            @Override public void onStopTrackingTouch(SeekBar bar) {
                long targetMs = currentDurationMs > 0 ? Math.round((bar.getProgress() / 1000.0) * currentDurationMs) : 0;
                userSeeking = false;
                withService(s -> s.userCommand("seek", PlaybackService.object("seconds", targetMs / 1000.0)));
            }
        });
    }

    private void bindSwipeDismiss() {
        final float threshold = 96f * getResources().getDisplayMetrics().density;
        root.setOnTouchListener((v, event) -> {
            switch (event.getActionMasked()) {
                case MotionEvent.ACTION_DOWN:
                    swipeStartY = event.getRawY();
                    swiping = false;
                    return false;
                case MotionEvent.ACTION_MOVE:
                    float dy = event.getRawY() - swipeStartY;
                    if (!swiping && dy > 24f * getResources().getDisplayMetrics().density) swiping = true;
                    if (swiping) {
                        float clamped = Math.max(0f, dy);
                        root.setTranslationY(clamped);
                        root.setAlpha(Math.max(0.35f, 1f - clamped / (root.getHeight() * 0.7f)));
                        return true;
                    }
                    return false;
                case MotionEvent.ACTION_UP:
                case MotionEvent.ACTION_CANCEL:
                    if (!swiping) return false;
                    float total = event.getRawY() - swipeStartY;
                    swiping = false;
                    if (total >= threshold) {
                        finish();
                    } else {
                        root.animate().translationY(0f).alpha(1f).setDuration(180).start();
                    }
                    return true;
                default:
                    return false;
            }
        });
    }

    private void openMainApp() {
        Intent mainIntent = new Intent(this, MainActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        KeyguardManager km = (KeyguardManager) getSystemService(KEYGUARD_SERVICE);
        if (km != null && km.isKeyguardLocked()) {
            km.requestDismissKeyguard(this, new KeyguardManager.KeyguardDismissCallback() {
                @Override public void onDismissSucceeded() {
                    startActivity(mainIntent);
                    finish();
                }
            });
        } else {
            startActivity(mainIntent);
            finish();
        }
    }

    private static void withService(java.util.function.Consumer<PlaybackService> op) {
        PlaybackService service = PlaybackService.instance;
        if (service != null) op.accept(service);
    }

    @Override protected void onStart() {
        super.onStart();
        current = new WeakReference<>(this);
        PlaybackService service = PlaybackService.instance;
        if (service != null) service.addStateListener(this);
        render();
    }

    @Override protected void onStop() {
        PlaybackService service = PlaybackService.instance;
        if (service != null) service.removeStateListener(this);
        super.onStop();
    }

    @Override protected void onDestroy() {
        if (current.get() == this) current.clear();
        super.onDestroy();
    }

    @Override public void onPlaybackStateUpdated() {
        runOnUiThread(this::render);
    }

    private void render() {
        PlaybackService service = PlaybackService.instance;
        if (service == null || service.player == null) {
            finish();
            return;
        }
        // 0.6.68: while Play on controls another device this shows that device (PlaybackService.setRemoteMirror).
        boolean mirror = service.mirrorActive();
        JSONObject track = service.displayTrack();
        String id = track.optString("id");
        if (id.isEmpty()) {
            finish();
            return;
        }

        Context loc = BreezeLanguage.localized(this);
        closeButton.setContentDescription(loc.getString(R.string.lock_screen_close));
        openAppButton.setContentDescription(loc.getString(R.string.lock_screen_open_app));
        prevButton.setContentDescription(loc.getString(R.string.lock_screen_previous));
        nextButton.setContentDescription(loc.getString(R.string.lock_screen_next));
        dislikeButton.setContentDescription(loc.getString(R.string.action_dislike));
        seekBar.setContentDescription(loc.getString(R.string.lock_screen_seek));

        boolean liked = service.reactions != null && service.reactions.isLiked(id);
        MediaMetadata meta = PlaybackService.buildSessionMetadata(this, track, liked);
        titleView.setText(meta.title != null ? meta.title : "Breeze");
        String artistText = meta.artist != null ? meta.artist.toString() : "";
        artistView.setText(artistText);
        artistView.setVisibility(artistText.isEmpty() ? View.GONE : View.VISIBLE);
        String albumText = meta.albumTitle != null ? meta.albumTitle.toString() : "";
        if (mirror && !service.mirrorLabel().isEmpty()) albumText = service.mirrorLabel();
        albumView.setText(albumText);
        albumView.setVisibility(albumText.isEmpty() ? View.GONE : View.VISIBLE);

        boolean loading = mirror ? service.mirrorLoading() : service.awaitingNativeAudio() || service.player.getPlaybackState() == androidx.media3.common.Player.STATE_BUFFERING;
        boolean playing = mirror ? service.mirrorPlaying() : service.player.isPlaying();
        boolean intent = mirror ? service.mirrorIntent() : service.awaitingNativeAudio();
        renderBrandDot(playing || loading);
        playPauseButton.setImageResource(playing || intent ? R.drawable.ic_lock_pause : R.drawable.ic_lock_play);
        playPauseButton.setContentDescription(loc.getString(playing ? R.string.lock_screen_pause : R.string.lock_screen_play));
        loadingView.setVisibility(loading && !playing ? View.VISIBLE : View.GONE);
        playPauseButton.setAlpha(loading && !playing ? 0.55f : 1f);

        prevButton.setEnabled(service.sessionCanPrevious());
        prevButton.setAlpha(service.sessionCanPrevious() ? 1f : 0.4f);
        nextButton.setEnabled(service.sessionCanNext());
        nextButton.setAlpha(service.sessionCanNext() ? 1f : 0.4f);

        boolean podcast = !mirror && PlaybackService.isPodcastTrack(track);
        // Like, dislike and the play mode belong to the device that plays.
        int localOnly = mirror ? View.GONE : View.VISIBLE;
        likeButton.setVisibility(localOnly); dislikeButton.setVisibility(localOnly); modeButton.setVisibility(localOnly);
        podcastControlsRow.setVisibility(podcast ? View.VISIBLE : View.GONE);
        if (podcast) {
            String speedText = PlaybackService.formatSpeedLabel(service.getPodcastSpeed());
            podcastSpeedButton.setText(speedText);
            podcastSpeedButton.setContentDescription(loc.getString(R.string.lock_screen_speed, speedText));
            back15Button.setContentDescription(loc.getString(R.string.lock_screen_back_15));
            forward30Button.setContentDescription(loc.getString(R.string.lock_screen_forward_30));
        }

        likeButton.setImageResource(liked ? R.drawable.ic_lock_heart_filled : R.drawable.ic_lock_heart_outline);
        likeButton.setContentDescription(loc.getString(liked ? R.string.action_unlike : R.string.action_like));

        String mode = service.playbackMode();
        switch (mode) {
            case "one":
                modeIcon.setImageResource(R.drawable.ic_lock_repeat_one);
                modeLabel.setText(loc.getString(R.string.lock_screen_mode_repeat_one));
                break;
            case "all":
                modeIcon.setImageResource(R.drawable.ic_lock_repeat_all);
                modeLabel.setText(loc.getString(R.string.lock_screen_mode_repeat_all));
                break;
            case "shuffle":
                modeIcon.setImageResource(R.drawable.ic_lock_shuffle);
                modeLabel.setText(loc.getString(R.string.lock_screen_mode_shuffle));
                break;
            default:
                modeIcon.setImageResource(R.drawable.ic_lock_repeat_off);
                modeLabel.setText(loc.getString(R.string.lock_screen_mode_off));
                break;
        }
        modeButton.setContentDescription(modeLabel.getText());

        long rawDuration = mirror ? service.mirrorDurationMs() : service.player.getDuration();
        long durationMs = rawDuration == C.TIME_UNSET
                ? Math.max(0L, Math.round(track.optDouble("duration", 0) * 1000))
                : Math.max(0L, rawDuration);
        currentDurationMs = durationMs;
        long posMs = mirror ? service.mirrorPositionMs() : service.player.getCurrentMediaItem() != null ? Math.max(0L, service.player.getCurrentPosition()) : 0L;
        if (durationMs > 0) posMs = Math.min(durationMs, posMs);

        if (!userSeeking) {
            seekBar.setEnabled(durationMs > 0);
            seekBar.setProgress(durationMs > 0 ? (int) Math.min(1000L, Math.round((posMs * 1000.0) / durationMs)) : 0);
            elapsedView.setText(formatClock(posMs));
        }
        durationView.setText(loading && durationMs == 0 ? loc.getString(R.string.lock_screen_buffering) : formatClock(durationMs));

        long deadline = getSharedPreferences("playback", MODE_PRIVATE).getLong("deadline", 0);
        long remMs = deadline - System.currentTimeMillis();
        if (deadline > 0 && remMs > 0) {
            timerView.setText(loc.getString(R.string.lock_screen_timer_label, formatClock(remMs)));
            timerView.setVisibility(View.VISIBLE);
        } else {
            timerView.setVisibility(View.GONE);
        }

        String rawThumb = track.optString("thumbnail");
        String artKey = id + "|" + rawThumb;
        if (!artKey.equals(loadedArtworkKey)) {
            loadedArtworkKey = artKey;
            artworkView.setImageDrawable(null);
            artworkView.setVisibility(View.GONE);
            fallbackMark.setVisibility(View.VISIBLE);
            ArtworkStore.loadAsync(this, id, rawThumb, bitmap -> runOnUiThread(() -> {
                if (!artKey.equals(loadedArtworkKey) || isDestroyed() || isFinishing()) return;
                if (bitmap != null && !bitmap.isRecycled()) {
                    artworkView.setImageBitmap(bitmap);
                    artworkView.setVisibility(View.VISIBLE);
                    fallbackMark.setVisibility(View.GONE);
                }
            }));
        }
    }

    private static String formatClock(long ms) {
        long sec = Math.max(0L, ms / 1000L);
        long hours = sec / 3600L;
        long mins = (sec % 3600L) / 60L;
        long rem = sec % 60L;
        return hours > 0
                ? String.format(Locale.ROOT, "%d:%02d:%02d", hours, mins, rem)
                : String.format(Locale.ROOT, "%d:%02d", mins, rem);
    }

    private void renderBrandDot(boolean active) {
        if (brandView == null) return;
        SpannableString wordmark = new SpannableString("breeze.");
        int dotColor = active ? Color.parseColor("#92D3BB") : Color.parseColor("#F27480");
        wordmark.setSpan(new ForegroundColorSpan(dotColor), wordmark.length() - 1, wordmark.length(),
                Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        brandView.setText(wordmark);
    }
}
