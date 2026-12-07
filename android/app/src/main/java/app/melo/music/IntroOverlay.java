package app.melo.music;

import android.app.Activity;
import android.content.res.AssetFileDescriptor;
import android.graphics.Color;
import android.graphics.Matrix;
import android.graphics.SurfaceTexture;
import android.media.MediaPlayer;
import android.os.Handler;
import android.os.Looper;
import android.view.Surface;
import android.view.TextureView;
import android.view.View;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.os.Build;
import android.widget.FrameLayout;

/** Local, muted branding animation. No audio focus or media-session interaction. */
final class IntroOverlay {
    private final FrameLayout host;
    private final Window window;
    private final Runnable onDismiss;
    private int previousUi, previousBarBehavior, previousVisibleBars;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Runnable timeout = this::dismiss;
    private FrameLayout overlay;
    private MediaPlayer player;
    private Surface surface;

    IntroOverlay(Activity activity, Runnable onDismiss) {
        window = activity.getWindow();
        host = (FrameLayout) window.getDecorView();
        this.onDismiss = onDismiss;
    }

    boolean isShowing() { return overlay != null; }

    void show() {
        dismiss();
        FrameLayout layer = new FrameLayout(host.getContext());
        overlay = layer;
        previousUi = host.getSystemUiVisibility();
        if (Build.VERSION.SDK_INT >= 30 && window.getInsetsController() != null) {
            WindowInsets insets = host.getRootWindowInsets();
            previousVisibleBars = 0;
            if (insets == null || insets.isVisible(WindowInsets.Type.statusBars())) previousVisibleBars |= WindowInsets.Type.statusBars();
            if (insets == null || insets.isVisible(WindowInsets.Type.navigationBars())) previousVisibleBars |= WindowInsets.Type.navigationBars();
            previousBarBehavior = window.getInsetsController().getSystemBarsBehavior();
            window.getInsetsController().setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
            window.getInsetsController().hide(WindowInsets.Type.systemBars());
        } else host.setSystemUiVisibility(previousUi | View.SYSTEM_UI_FLAG_FULLSCREEN
                | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);
        layer.setTag("breeze-intro");
        layer.setBackgroundColor(Color.BLACK);
        layer.setClickable(true);
        layer.setOnClickListener(view -> dismiss());
        TextureView video = new TextureView(host.getContext());
        video.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        layer.addView(video, new FrameLayout.LayoutParams(-1, -1));
        video.setSurfaceTextureListener(new TextureView.SurfaceTextureListener() {
            @Override public void onSurfaceTextureAvailable(SurfaceTexture texture, int width, int height) {
                if (overlay != layer) return;
                try (AssetFileDescriptor clip = host.getResources().openRawResourceFd(R.raw.breeze_intro)) {
                    MediaPlayer media = new MediaPlayer();
                    player = media;
                    surface = new Surface(texture);
                    media.setSurface(surface);
                    media.setVolume(0f, 0f);
                    media.setLooping(false);
                    media.setDataSource(clip.getFileDescriptor(), clip.getStartOffset(), clip.getLength());
                    media.setOnVideoSizeChangedListener((mp, w, h) -> fit(video, w, h));
                    media.setOnPreparedListener(mp -> {
                        if (overlay != layer || player != mp) return;
                        fit(video, mp.getVideoWidth(), mp.getVideoHeight());
                        mp.start();
                    });
                    media.setOnCompletionListener(mp -> { if (player == mp) dismiss(); });
                    media.setOnErrorListener((mp, what, extra) -> {
                        if (player == mp) dismiss();
                        return true;
                    });
                    media.prepareAsync();
                } catch (Exception unavailable) { dismiss(); }
            }
            @Override public void onSurfaceTextureSizeChanged(SurfaceTexture texture, int width, int height) {
                if (player != null) fit(video, player.getVideoWidth(), player.getVideoHeight());
            }
            @Override public boolean onSurfaceTextureDestroyed(SurfaceTexture texture) { dismiss(); return true; }
            @Override public void onSurfaceTextureUpdated(SurfaceTexture texture) { }
        });
        host.addView(layer, new FrameLayout.LayoutParams(-1, -1));
        // A decoder error or missing callback must never trap the user at launch.
        main.postDelayed(timeout, 4000);
    }

    private void fit(TextureView video, int width, int height) {
        if (width <= 0 || height <= 0 || video.getWidth() <= 0 || video.getHeight() <= 0) return;
        // Cover portraits cleanly without letterboxing; on landscape TVs, fit the 1080x1920
        // artwork height instead of cropping two-thirds of the centered mark.
        int artworkHeight = width == 1080 && height == 2400 ? 1920 : height;
        boolean landscapeScreen = video.getWidth() > video.getHeight() && artworkHeight > width;
        float scale = landscapeScreen
                ? Math.min((float) video.getWidth() / width, (float) video.getHeight() / artworkHeight)
                : Math.max((float) video.getWidth() / width, (float) video.getHeight() / artworkHeight);
        Matrix transform = new Matrix();
        transform.setScale(width * scale / video.getWidth(), height * scale / video.getHeight(),
                video.getWidth() / 2f, video.getHeight() / 2f);
        video.setTransform(transform);
    }

    void dismiss() {
        main.removeCallbacks(timeout);
        FrameLayout previous = overlay;
        overlay = null;
        if (player != null) {
            MediaPlayer previousPlayer = player;
            player = null;
            previousPlayer.setOnPreparedListener(null);
            previousPlayer.setOnCompletionListener(null);
            previousPlayer.setOnErrorListener(null);
            previousPlayer.setOnVideoSizeChangedListener(null);
            previousPlayer.release();
        }
        if (surface != null) { surface.release(); surface = null; }
        if (previous != null) {
            host.removeView(previous);
            if (Build.VERSION.SDK_INT >= 30 && window.getInsetsController() != null) {
                window.getInsetsController().setSystemBarsBehavior(previousBarBehavior);
                if (previousVisibleBars != 0) window.getInsetsController().show(previousVisibleBars);
            } else host.setSystemUiVisibility(previousUi);
            onDismiss.run();
        }
    }
}
