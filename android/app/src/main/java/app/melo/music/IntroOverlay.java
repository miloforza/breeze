package app.melo.music;

import android.animation.Animator;
import android.animation.AnimatorListenerAdapter;
import android.animation.ValueAnimator;
import android.app.Activity;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapShader;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.LinearGradient;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RadialGradient;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Log;
import android.view.HapticFeedbackConstants;
import android.view.View;
import android.view.ViewPropertyAnimator;
import android.view.animation.DecelerateInterpolator;
import android.view.animation.LinearInterpolator;
import android.widget.FrameLayout;
import java.util.Random;
import java.util.function.BooleanSupplier;

/** Native hardware-accelerated vector launch opening. Never touches audio focus. */
final class IntroOverlay {
    private static final long EXIT_MS = 260L;
    private static final long CONTENT_WAIT_MAX_MS = 1000L;
    private static final long SAFETY_TIMEOUT_MS = 4000L;

    static final float TV_MAX_FRAME_DT_SEC = 0.045f;
    private static final long TV_CONTENT_WAIT_MAX_MS = 2000L;
    private static final long TV_SAFETY_TIMEOUT_MS = 7000L;

    private final FrameLayout host;
    private final boolean televisionMode;
    private final BooleanSupplier contentReady;
    private final Runnable onDismiss;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Runnable safetyTimeout = this::dismiss;

    private FrameLayout overlay;
    private ValueAnimator playAnimator;
    private ViewPropertyAnimator exitAnimator;
    private Runnable waitPoll;
    private Runnable tvFrameTick;
    private Runnable tvExitTick;
    private boolean currentIsPreview;
    private boolean dismissingExit;
    private boolean hapticFired;

    private String tvStyle;
    private float tvDurationSec;
    private float tvElapsedSec;
    private float tvExitElapsedSec;
    private long tvLastFrameNanos;
    private long tvStartUptimeMs;
    private int tvFrames;

    IntroOverlay(Activity activity, boolean televisionMode, BooleanSupplier contentReady, Runnable onDismiss) {
        this.host = (FrameLayout) activity.getWindow().getDecorView();
        this.televisionMode = televisionMode;
        this.contentReady = contentReady;
        this.onDismiss = onDismiss;
    }

    static float advanceClampedTime(float currentSec, long deltaNanos, float durationSec) {
        if (durationSec <= 0f) return 0f;
        float clampedCurrent = Math.min(durationSec, Math.max(0f, currentSec));
        if (deltaNanos <= 0L) return clampedCurrent;
        float rawDt = deltaNanos / 1_000_000_000f;
        float dt = Math.min(rawDt, TV_MAX_FRAME_DT_SEC);
        return Math.min(durationSec, Math.max(0f, clampedCurrent + dt));
    }

    boolean isShowing() {
        return overlay != null;
    }

    void show(String resolvedStyle, IntroStyle.Palette palette, boolean isPreview) {
        dismiss();
        if (resolvedStyle == null || IntroStyle.OFF.equals(resolvedStyle)) {
            if (!isPreview) onDismiss.run();
            return;
        }
        if (!isPreview && !ValueAnimator.areAnimatorsEnabled()) {
            onDismiss.run();
            return;
        }

        currentIsPreview = isPreview;
        dismissingExit = false;
        hapticFired = false;

        FrameLayout layer = new FrameLayout(host.getContext());
        overlay = layer;
        layer.setTag("breeze-intro");
        layer.setClickable(true);
        layer.setFocusable(false);
        layer.setOnClickListener(v -> beginExit(layer));

        long durationMs = IntroStyle.durationMs(resolvedStyle);
        long hapticMs = IntroStyle.hapticAtMs(resolvedStyle);

        IntroCanvasView canvasView = new IntroCanvasView(
                host.getContext(), resolvedStyle, palette, durationMs, televisionMode);
        canvasView.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        layer.addView(canvasView, new FrameLayout.LayoutParams(-1, -1));
        host.addView(layer, new FrameLayout.LayoutParams(-1, -1));

        if (televisionMode) {
            startTelevisionPlayback(layer, canvasView, resolvedStyle, durationMs);
            main.postDelayed(safetyTimeout, TV_SAFETY_TIMEOUT_MS);
            return;
        }

        ValueAnimator anim = ValueAnimator.ofFloat(0f, durationMs / 1000f);
        playAnimator = anim;
        anim.setDuration(durationMs);
        anim.setInterpolator(new LinearInterpolator());
        anim.addUpdateListener(a -> {
            if (overlay != layer) return;
            float tSec = (float) a.getAnimatedValue();
            canvasView.setTimeSec(tSec);
            if (!hapticFired && tSec * 1000f >= hapticMs) {
                hapticFired = true;
                int flag = Build.VERSION.SDK_INT >= 30
                        ? HapticFeedbackConstants.CONFIRM
                        : HapticFeedbackConstants.CLOCK_TICK;
                layer.performHapticFeedback(flag);
            }
        });
        anim.addListener(new AnimatorListenerAdapter() {
            private boolean cancelled;
            @Override public void onAnimationCancel(Animator animation) { cancelled = true; }
            @Override public void onAnimationEnd(Animator animation) {
                if (cancelled || overlay != layer) return;
                waitForContentThenExit(layer, System.currentTimeMillis());
            }
        });
        anim.start();

        main.postDelayed(safetyTimeout, SAFETY_TIMEOUT_MS);
    }

    private void startTelevisionPlayback(FrameLayout layer, IntroCanvasView canvasView,
                                         String resolvedStyle, long durationMs) {
        tvStyle = resolvedStyle;
        tvDurationSec = durationMs / 1000f;
        tvElapsedSec = 0f;
        tvExitElapsedSec = 0f;
        tvLastFrameNanos = 0L;
        tvStartUptimeMs = SystemClock.uptimeMillis();
        tvFrames = 0;

        tvFrameTick = new Runnable() {
            @Override public void run() {
                if (overlay != layer || dismissingExit) return;
                long now = System.nanoTime();
                long delta = tvLastFrameNanos == 0L ? 0L : (now - tvLastFrameNanos);
                tvLastFrameNanos = now;
                tvElapsedSec = advanceClampedTime(tvElapsedSec, delta, tvDurationSec);
                tvFrames++;
                canvasView.setTimeSec(tvElapsedSec);
                if (tvElapsedSec >= tvDurationSec) {
                    tvFrameTick = null;
                    waitForContentThenExit(layer, System.currentTimeMillis());
                    return;
                }
                layer.postOnAnimation(this);
            }
        };

        canvasView.setOnFirstDraw(() -> {
            if (overlay != layer || dismissingExit || tvFrameTick == null) return;
            tvLastFrameNanos = System.nanoTime();
            tvFrames = 1;
            layer.postOnAnimation(tvFrameTick);
        });
    }

    private void waitForContentThenExit(FrameLayout layer, long waitStartMs) {
        if (overlay != layer || dismissingExit) return;
        long maxWait = televisionMode ? TV_CONTENT_WAIT_MAX_MS : CONTENT_WAIT_MAX_MS;
        if (currentIsPreview || contentReady.getAsBoolean()
                || System.currentTimeMillis() - waitStartMs >= maxWait) {
            beginExit(layer);
            return;
        }
        waitPoll = () -> waitForContentThenExit(layer, waitStartMs);
        main.postDelayed(waitPoll, 40L);
    }

    private void beginExit(FrameLayout layer) {
        if (overlay != layer || dismissingExit) return;
        dismissingExit = true;
        if (waitPoll != null) {
            main.removeCallbacks(waitPoll);
            waitPoll = null;
        }
        if (tvFrameTick != null) {
            layer.removeCallbacks(tvFrameTick);
            tvFrameTick = null;
        }
        if (playAnimator != null) {
            playAnimator.cancel();
            playAnimator = null;
        }
        if (televisionMode) {
            startTelevisionExit(layer);
            return;
        }
        if (!ValueAnimator.areAnimatorsEnabled()) {
            finishRemoval(layer, "animators-disabled");
            return;
        }
        layer.setPivotX(layer.getWidth() * 0.5f);
        layer.setPivotY(layer.getHeight() * 0.5f);
        exitAnimator = layer.animate()
                .alpha(0f)
                .scaleX(1.045f)
                .scaleY(1.045f)
                .setDuration(EXIT_MS)
                .setInterpolator(new DecelerateInterpolator(2f))
                .withEndAction(() -> finishRemoval(layer, "complete"));
        exitAnimator.start();
    }

    private void startTelevisionExit(FrameLayout layer) {
        final float exitDurSec = EXIT_MS / 1000f;
        tvExitElapsedSec = 0f;
        tvLastFrameNanos = System.nanoTime();
        layer.setPivotX(layer.getWidth() * 0.5f);
        layer.setPivotY(layer.getHeight() * 0.5f);

        tvExitTick = new Runnable() {
            @Override public void run() {
                if (overlay != layer) return;
                long now = System.nanoTime();
                long delta = now - tvLastFrameNanos;
                tvLastFrameNanos = now;
                tvExitElapsedSec = advanceClampedTime(tvExitElapsedSec, delta, exitDurSec);
                float p = exitDurSec > 0f ? Math.min(1f, tvExitElapsedSec / exitDurSec) : 1f;
                float u = 1f - p;
                float eased = 1f - u * u * u;
                layer.setAlpha(1f - eased);
                float scale = 1f + 0.045f * eased;
                layer.setScaleX(scale);
                layer.setScaleY(scale);
                if (p >= 1f) {
                    tvExitTick = null;
                    finishRemoval(layer, "complete");
                    return;
                }
                layer.postOnAnimation(this);
            }
        };
        layer.postOnAnimation(tvExitTick);
    }

    private void finishRemoval(FrameLayout layer, String reason) {
        main.removeCallbacks(safetyTimeout);
        if (overlay != layer) return;
        overlay = null;
        exitAnimator = null;
        if (tvExitTick != null) {
            layer.removeCallbacks(tvExitTick);
            tvExitTick = null;
        }
        if (televisionMode && tvStyle != null) {
            long elapsedMs = SystemClock.uptimeMillis() - tvStartUptimeMs;
            Log.i("BreezeIntro", "TV intro style=" + tvStyle + " preview=" + currentIsPreview
                    + " frames=" + tvFrames + " elapsedMs=" + elapsedMs + " reason=" + reason);
            tvStyle = null;
        }
        boolean wasPreview = currentIsPreview;
        currentIsPreview = false;
        dismissingExit = false;
        host.removeView(layer);
        if (!wasPreview) onDismiss.run();
    }

    void dismiss() {
        main.removeCallbacks(safetyTimeout);
        if (waitPoll != null) {
            main.removeCallbacks(waitPoll);
            waitPoll = null;
        }
        if (playAnimator != null) {
            playAnimator.cancel();
            playAnimator = null;
        }
        if (exitAnimator != null) {
            exitAnimator.cancel();
            exitAnimator = null;
        }
        FrameLayout previous = overlay;
        overlay = null;
        if (previous != null) {
            if (tvFrameTick != null) {
                previous.removeCallbacks(tvFrameTick);
                tvFrameTick = null;
            }
            if (tvExitTick != null) {
                previous.removeCallbacks(tvExitTick);
                tvExitTick = null;
            }
            if (televisionMode && tvStyle != null) {
                long elapsedMs = SystemClock.uptimeMillis() - tvStartUptimeMs;
                Log.i("BreezeIntro", "TV intro style=" + tvStyle + " preview=" + currentIsPreview
                        + " frames=" + tvFrames + " elapsedMs=" + elapsedMs + " reason=dismissed");
                tvStyle = null;
            }
        }
        boolean wasPreview = currentIsPreview;
        currentIsPreview = false;
        dismissingExit = false;
        if (previous != null) {
            host.removeView(previous);
            if (!wasPreview) onDismiss.run();
        }
    }

    private static final class IntroCanvasView extends View {
        private static final int P1_SAMPLES = 80;
        private static final int P2_SAMPLES = 90;
        private static final float[] P1_X = new float[P1_SAMPLES + 1];
        private static final float[] P1_Y = new float[P1_SAMPLES + 1];
        private static final float[] P2_X = new float[P2_SAMPLES + 1];
        private static final float[] P2_Y = new float[P2_SAMPLES + 1];

        private static final float[][] MOTES = {
                {-0.85f, -0.42f, 1.8f}, {0.78f, -0.58f, 2.2f}, {-0.62f, 0.65f, 1.5f},
                {0.92f, 0.32f, 1.9f}, {0.18f, -0.88f, 1.6f}, {-0.28f, 0.85f, 2.0f},
                {0.52f, 0.74f, 1.4f}, {-0.95f, 0.12f, 1.6f}
        };

        static {
            int half = P1_SAMPLES / 2;
            for (int i = 0; i <= half; i++) {
                float t = i / (float) half;
                P1_X[i] = cubic(10f, 17f, 17f, 25f, t);
                P1_Y[i] = cubic(18f, 18f, 12f, 12f, t);
            }
            for (int i = 1; i <= P1_SAMPLES - half; i++) {
                float t = i / (float) (P1_SAMPLES - half);
                P1_X[half + i] = cubic(25f, 34f, 35f, 29f, t);
                P1_Y[half + i] = cubic(12f, 12f, 21f, 23f, t);
            }

            int s1 = Math.round(P2_SAMPLES * 0.48f);
            int s2 = Math.round(P2_SAMPLES * 0.32f);
            int s3 = P2_SAMPLES - s1 - s2;
            for (int i = 0; i <= s1; i++) {
                float t = i / (float) s1;
                P2_X[i] = 8f + (34f - 8f) * t;
                P2_Y[i] = 27f;
            }
            for (int i = 1; i <= s2; i++) {
                float t = i / (float) s2;
                P2_X[s1 + i] = cubic(34f, 42f, 41f, 34f, t);
                P2_Y[s1 + i] = cubic(27f, 27f, 36f, 36f, t);
            }
            for (int i = 1; i <= s3; i++) {
                float t = i / (float) s3;
                P2_X[s1 + s2 + i] = cubic(34f, 31f, 29f, 29f, t);
                P2_Y[s1 + s2 + i] = cubic(36f, 36f, 34f, 32f, t);
            }
        }

        private final String style;
        private final IntroStyle.Palette palette;
        private final float durationSec;
        private final float density;
        private final boolean lightweightTv;
        private final int vertexStride;

        private final Paint bgPaint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.DITHER_FLAG);
        private final Paint glowPaint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.DITHER_FLAG);
        private final Paint discPaint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.DITHER_FLAG);
        private final Paint rimPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint strokePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint trailPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint textPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint dotPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint grainPaint = new Paint(Paint.DITHER_FLAG);
        private final Path workPath = new Path();
        private final Path clipPath = new Path();
        private final Matrix shaderMatrix = new Matrix();

        private RadialGradient tvAccentGlowShader;
        private RadialGradient tvDotGlowShader;
        private RadialGradient tvMintGlowShader;
        private LinearGradient tvBadgeShader;
        private LinearGradient tvCollarShader;

        private Bitmap grainBitmap;
        private Runnable onFirstDraw;
        private boolean firstDrawFired;
        private float tSec;

        IntroCanvasView(Context context, String style, IntroStyle.Palette palette,
                        long durationMs, boolean lightweightTv) {
            super(context);
            this.style = style;
            this.palette = palette;
            this.durationSec = durationMs / 1000f;
            this.density = Math.max(1f, context.getResources().getDisplayMetrics().density);
            this.lightweightTv = lightweightTv;
            this.vertexStride = lightweightTv ? 2 : 1;

            rimPaint.setStyle(Paint.Style.STROKE);
            strokePaint.setStyle(Paint.Style.STROKE);
            strokePaint.setStrokeCap(Paint.Cap.ROUND);
            strokePaint.setStrokeJoin(Paint.Join.ROUND);

            trailPaint.setStyle(Paint.Style.STROKE);
            trailPaint.setStrokeCap(Paint.Cap.ROUND);

            textPaint.setColor(palette.inkColor);
            textPaint.setTextAlign(Paint.Align.LEFT);
            textPaint.setLetterSpacing(-0.045f);
            if (Build.VERSION.SDK_INT >= 28) {
                textPaint.setTypeface(Typeface.create(Typeface.SANS_SERIF, 600, false));
            } else {
                textPaint.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            }

            if (lightweightTv) {
                initTvCachedShaders();
            }
        }

        private void initTvCachedShaders() {
            tvAccentGlowShader = makeUnitGlow(palette.accentR, palette.accentG, palette.accentB);
            tvDotGlowShader = makeUnitGlow(
                    Color.red(palette.dotColor), Color.green(palette.dotColor), Color.blue(palette.dotColor));
            int mR = palette.isDark ? 146 : 67;
            int mG = palette.isDark ? 211 : 141;
            int mB = palette.isDark ? 187 : 114;
            tvMintGlowShader = makeUnitGlow(mR, mG, mB);
            tvBadgeShader = new LinearGradient(
                    -1f, -1f, 1f, 1f,
                    new int[] {Color.rgb(0xCA, 0xDB, 0xFA), palette.circleBg, Color.rgb(0x9F, 0xB9, 0xE3)},
                    new float[] {0f, 0.55f, 1f},
                    Shader.TileMode.CLAMP);
            tvCollarShader = new LinearGradient(
                    -1f, -1f, 1f, 1f,
                    rgba(255, 255, 255, palette.isDark ? 0.16f : 0.82f),
                    rgba(255, 255, 255, palette.isDark ? 0.03f : 0.32f),
                    Shader.TileMode.CLAMP);
        }

        private static RadialGradient makeUnitGlow(int r, int g, int b) {
            return new RadialGradient(
                    0f, 0f, 1f,
                    new int[] {Color.argb(255, r, g, b), Color.argb(90, r, g, b), Color.argb(0, r, g, b)},
                    new float[] {0f, 0.55f, 1f},
                    Shader.TileMode.CLAMP);
        }

        void setOnFirstDraw(Runnable callback) {
            this.onFirstDraw = callback;
        }

        void setTimeSec(float timeSec) {
            this.tSec = Math.max(0f, Math.min(durationSec, timeSec));
            invalidate();
        }

        @Override protected void onDetachedFromWindow() {
            super.onDetachedFromWindow();
            if (grainBitmap != null) {
                grainBitmap.recycle();
                grainBitmap = null;
            }
        }

        @Override protected void onDraw(Canvas canvas) {
            int w = getWidth();
            int h = getHeight();
            if (w <= 0 || h <= 0) return;

            bgPaint.setColor(palette.bgColor);
            canvas.drawRect(0f, 0f, w, h, bgPaint);

            float minDim = Math.min(w, h);
            float badgeR = Math.max(34f * density, Math.min(62f * density, minDim * 0.125f));
            float iconScale = badgeR / 23.5f;
            float cx = w * 0.5f;
            float cy = h * 0.455f;
            float wordSize = Math.max(23f * density, Math.min(34f * density, badgeR * 0.72f));

            switch (style) {
                case IntroStyle.MORPH:
                    drawMorph(canvas, w, h, cx, cy, badgeR, iconScale, wordSize);
                    break;
                case IntroStyle.BLOOM:
                    drawBloom(canvas, w, h, cx, h * 0.47f, badgeR, iconScale, wordSize);
                    break;
                case IntroStyle.CINEMA:
                    drawCinema(canvas, w, h, cx, cy, badgeR, iconScale, wordSize);
                    break;
                case IntroStyle.WAVE:
                default:
                    drawWave(canvas, w, h, cx, cy, badgeR, iconScale, wordSize);
                    break;
            }

            if (!firstDrawFired && onFirstDraw != null) {
                firstDrawFired = true;
                Runnable cb = onFirstDraw;
                onFirstDraw = null;
                cb.run();
            }
        }

        private void drawWave(Canvas canvas, int w, int h, float cx, float cy,
                              float badgeR, float iconScale, float wordSize) {
            float t = tSec;
            float waveEnergy = (float) Math.sin(seg(t, 0.02f, 0.58f) * Math.PI);
            float settledGlow = easeOutCubic(seg(t, 0.55f, 1.05f));
            float glowA = (palette.isOled ? 0.16f : palette.isDark ? 0.24f : 0.14f)
                    * (0.4f + 0.6f * Math.max(waveEnergy, settledGlow));
            drawRadialGlow(canvas, cx, cy, badgeR * 4.9f, palette.accentR, palette.accentG, palette.accentB, glowA, tvAccentGlowShader);

            float splitP = easeInOutCubic(seg(t, 0.28f, 0.78f));
            float waveIn = easeOutCubic(seg(t, 0.0f, 0.24f));
            float liftY = lerp(0f, -badgeR * 0.34f, easeOutCubic(seg(t, 0.62f, 1.0f)));

            float motePhase = seg(t, 0.30f, 1.15f);
            if (motePhase > 0f && motePhase < 1f) {
                float moteA = (float) Math.sin(motePhase * Math.PI) * (palette.isDark ? 0.55f : 0.40f);
                dotPaint.setColor(rgba(palette.accentR, palette.accentG, palette.accentB, moteA));
                float maxDist = badgeR * 2.45f;
                float minDist = badgeR * 0.62f;
                float dist = lerp(minDist, maxDist, easeOutCubic(motePhase));
                for (float[] m : MOTES) {
                    float mr = m[2] * density * (1f - motePhase * 0.4f);
                    canvas.drawCircle(cx + m[0] * dist, cy + liftY + m[1] * dist, mr, dotPaint);
                }
            }

            float badgeBloom = easeOutBack(seg(t, 0.52f, 0.90f));
            float sheen = seg(t, 0.76f, 1.16f);
            if (badgeBloom > 0.01f) {
                drawBadgeCircle(canvas, cx, cy + liftY, badgeR * clamp(badgeBloom, 0f, 1.05f), sheen, 1f);
            }

            float colorMix = easeInOutCubic(seg(t, 0.52f, 0.82f));
            int strokeCol = mixStrokeColor(colorMix);
            float drawEnd = easeOutCubic(seg(t, 0.0f, 0.35f));
            float maxSpan = Math.min(w * 0.76f, Math.max(w * 0.52f, badgeR * 7.4f));
            float span = lerp(18f * density, maxSpan, waveIn);
            float ampBase = (1f - splitP) * badgeR * 0.46f;

            if (colorMix < 0.85f) {
                strokePaint.setColor(rgba(palette.accentR, palette.accentG, palette.accentB, (1f - colorMix) * 0.28f));
                strokePaint.setStrokeWidth(lerp(2.4f * density, 2.55f * iconScale, splitP) + 4.5f * density);
                drawWaveStroke(canvas, P1_X, P1_Y, drawEnd, cx, cy, liftY, iconScale, span, ampBase, splitP, 1f, t);
                drawWaveStroke(canvas, P2_X, P2_Y, drawEnd, cx, cy, liftY, iconScale, span, ampBase, splitP, -0.7f, t);
            }

            strokePaint.setColor(strokeCol);
            strokePaint.setStrokeWidth(lerp(2.2f * density, 2.55f * iconScale, splitP));
            drawWaveStroke(canvas, P1_X, P1_Y, drawEnd, cx, cy, liftY, iconScale, span, ampBase, splitP, 1f, t);
            drawWaveStroke(canvas, P2_X, P2_Y, drawEnd, cx, cy, liftY, iconScale, span, ampBase, splitP, -0.7f, t);

            float textAlpha = easeOutCubic(seg(t, 0.68f, 1.02f));
            float textSlide = lerp(12f * density, 0f, easeOutCubic(seg(t, 0.68f, 1.06f)));
            float dotScale = easeOutBack(seg(t, 0.88f, 1.18f));
            float dotGlow = (float) Math.sin(seg(t, 0.90f, 1.42f) * Math.PI);
            drawWordmark(canvas, cx, cy + badgeR + wordSize * 0.88f, wordSize, textAlpha, textSlide, dotScale, dotGlow);
        }

        private void drawMorph(Canvas canvas, int w, int h, float cx, float cy,
                               float badgeR, float iconScale, float wordSize) {
            float t = tSec;
            float bloomT = easeOutCubic(seg(t, 0.0f, 0.65f));
            float glowA = (palette.isOled ? 0.16f : palette.isDark ? 0.22f : 0.13f) * bloomT;
            drawRadialGlow(canvas, cx, cy, lerp(badgeR * 2.0f, badgeR * 5.2f, bloomT),
                    palette.accentR, palette.accentG, palette.accentB, glowA, tvAccentGlowShader);

            float morphP = easeInOutCubic(seg(t, 0.18f, 0.72f));
            float badgeBloom = easeOutBack(seg(t, 0.44f, 0.84f));

            float trailA = (float) Math.sin(seg(t, 0.02f, 0.68f) * Math.PI) * (palette.isDark ? 0.32f : 0.25f);
            if (trailA > 0.01f) {
                trailPaint.setColor(rgba(palette.accentR, palette.accentG, palette.accentB, trailA));
                trailPaint.setStrokeWidth(1.25f * density);
                int steps = lightweightTv ? 24 : 40;
                for (int k = -1; k <= 1; k += 2) {
                    float head = easeOutCubic(seg(t, k > 0 ? 0.05f : 0f, 0.52f));
                    float tail = easeInOutCubic(seg(t, 0.18f + (k > 0 ? 0.05f : 0f), 0.70f));
                    if (head <= tail) continue;
                    workPath.reset();
                    for (int i = 0; i <= steps; i++) {
                        float u = lerp(tail, head, i / (float) steps);
                        float px = lerp(-30f * density, cx + badgeR * 1.25f, u);
                        float py = cy + k * badgeR * 0.62f
                                + (float) Math.sin(u * Math.PI * 2.1 + k) * (badgeR * 0.42f * (1f - morphP * 0.6f));
                        if (i == 0) workPath.moveTo(px, py);
                        else workPath.lineTo(px, py);
                    }
                    canvas.drawPath(workPath, trailPaint);
                }
            }

            float liftY = lerp(0f, -badgeR * 0.34f, easeOutCubic(seg(t, 0.56f, 0.96f)));
            float sheen = seg(t, 0.66f, 1.08f);
            if (badgeBloom > 0.01f) {
                drawBadgeCircle(canvas, cx, cy + liftY, badgeR * clamp(badgeBloom, 0f, 1.06f), sheen, 1f);
            }

            float draw1End = easeOutQuart(seg(t, 0.04f, 0.62f));
            float draw2End = easeOutQuart(seg(t, 0.10f, 0.68f));
            float colorMix = easeInOutCubic(seg(t, 0.44f, 0.76f));

            if (colorMix < 0.85f) {
                strokePaint.setColor(rgba(palette.accentR, palette.accentG, palette.accentB, (1f - colorMix) * 0.28f));
                strokePaint.setStrokeWidth(lerp(3.2f * density, 2.55f * iconScale, morphP) + 4.5f * density);
                drawMorphStroke(canvas, P1_X, P1_Y, draw1End, cx, cy, liftY, iconScale, -badgeR * 0.42f, morphP);
                drawMorphStroke(canvas, P2_X, P2_Y, draw2End, cx, cy, liftY, iconScale, badgeR * 0.42f, morphP);
            }

            strokePaint.setColor(mixStrokeColor(colorMix));
            strokePaint.setStrokeWidth(lerp(3.2f * density, 2.55f * iconScale, morphP));
            drawMorphStroke(canvas, P1_X, P1_Y, draw1End, cx, cy, liftY, iconScale, -badgeR * 0.42f, morphP);
            drawMorphStroke(canvas, P2_X, P2_Y, draw2End, cx, cy, liftY, iconScale, badgeR * 0.42f, morphP);

            float textAlpha = easeOutCubic(seg(t, 0.62f, 0.96f));
            float textSlide = lerp(12f * density, 0f, easeOutCubic(seg(t, 0.62f, 1.00f)));
            float dotScale = easeOutBack(seg(t, 0.80f, 1.08f));
            float dotGlow = (float) Math.sin(seg(t, 0.82f, 1.32f) * Math.PI);
            drawWordmark(canvas, cx, cy + badgeR + wordSize * 0.88f, wordSize, textAlpha, textSlide, dotScale, dotGlow);
        }

        private void drawBloom(Canvas canvas, int w, int h, float cx, float baseCy,
                               float badgeR, float iconScale, float wordSize) {
            float t = tSec;
            float wake = easeOutCubic(seg(t, 0.0f, 0.45f));
            float glowA = (palette.isOled ? 0.14f : palette.isDark ? 0.22f : 0.13f) * wake;
            drawRadialGlow(canvas, cx, baseCy - badgeR * 0.3f, badgeR * 5.0f,
                    palette.accentR, palette.accentG, palette.accentB, glowA, tvAccentGlowShader);

            float rippleP = easeOutQuart(seg(t, 0.06f, 0.72f));
            if (rippleP > 0f && rippleP < 1f) {
                trailPaint.setColor(rgba(palette.accentR, palette.accentG, palette.accentB, (1f - rippleP) * 0.48f));
                trailPaint.setStrokeWidth(lerp(2.2f * density, 0.6f * density, rippleP));
                canvas.drawCircle(cx, baseCy, badgeR + rippleP * badgeR * 1.75f, trailPaint);
            }

            float breathe = 1f + (float) Math.sin(seg(t, 0.04f, 0.48f) * Math.PI) * 0.06f;
            float liftY = lerp(0f, -badgeR * 0.44f, easeInOutCubic(seg(t, 0.20f, 0.62f)));
            float cy = baseCy + liftY;
            float sheen = seg(t, 0.18f, 0.72f);

            drawBadgeCircle(canvas, cx, cy, badgeR * breathe, sheen, 1f);

            float ghostA = lerp(0.28f, 0f, seg(t, 0.12f, 0.45f));
            strokePaint.setStrokeWidth(2.55f * iconScale * breathe);
            if (ghostA > 0.01f) {
                strokePaint.setColor(applyAlpha(palette.strokeInk, ghostA));
                drawLogoStroke(canvas, P1_X, P1_Y, 1f, cx, cy, iconScale * breathe);
                drawLogoStroke(canvas, P2_X, P2_Y, 1f, cx, cy, iconScale * breathe);
            }

            float s1 = easeOutQuart(seg(t, 0.08f, 0.56f));
            float s2 = easeOutQuart(seg(t, 0.14f, 0.62f));
            strokePaint.setColor(palette.strokeInk);
            drawLogoStroke(canvas, P1_X, P1_Y, s1, cx, cy, iconScale * breathe);
            drawLogoStroke(canvas, P2_X, P2_Y, s2, cx, cy, iconScale * breathe);

            float textAlpha = easeOutCubic(seg(t, 0.34f, 0.68f));
            float textSlide = lerp(10f * density, 0f, easeOutCubic(seg(t, 0.34f, 0.72f)));
            float dotScale = easeOutBack(seg(t, 0.52f, 0.80f));
            float dotGlow = (float) Math.sin(seg(t, 0.54f, 1.02f) * Math.PI);
            drawWordmark(canvas, cx, cy + badgeR + wordSize * 0.96f, wordSize, textAlpha, textSlide, dotScale, dotGlow);
        }

        private void drawCinema(Canvas canvas, int w, int h, float cx, float cy,
                                float badgeR, float iconScale, float wordSize) {
            float t = tSec;
            float p = easeInOutCubic(seg(t, 0.0f, 1.1f));
            float l1x = lerp(w * 0.18f, w * 0.62f, p);
            float l1y = lerp(h * 0.34f, h * 0.44f, p);
            float a1 = palette.isDark ? 0.28f : 0.17f;
            drawRadialGlow(canvas, l1x, l1y, badgeR * 5.1f, palette.accentR, palette.accentG, palette.accentB, a1, tvAccentGlowShader);

            float l2x = lerp(w * 0.82f, w * 0.38f, p);
            float l2y = lerp(h * 0.56f, h * 0.47f, p);
            int mR = palette.isDark ? 146 : 67;
            int mG = palette.isDark ? 211 : 141;
            int mB = palette.isDark ? 187 : 114;
            drawRadialGlow(canvas, l2x, l2y, badgeR * 4.6f, mR, mG, mB, palette.isDark ? 0.18f : 0.12f, tvMintGlowShader);

            float curtainA = (float) Math.sin(seg(t, 0.0f, 0.86f) * Math.PI);
            if (curtainA > 0.01f) {
                int steps = lightweightTv ? 26 : 48;
                for (int k = 0; k < 5; k++) {
                    float head = easeOutCubic(seg(t, k * 0.03f, 0.62f + k * 0.03f));
                    float tail = easeInOutCubic(seg(t, 0.24f + k * 0.03f, 0.86f + k * 0.02f));
                    if (head <= tail) continue;
                    trailPaint.setColor(rgba(palette.accentR, palette.accentG, palette.accentB, curtainA * (0.48f - k * 0.07f)));
                    trailPaint.setStrokeWidth((2.4f - k * 0.28f) * density);
                    workPath.reset();
                    for (int i = 0; i <= steps; i++) {
                        float u = lerp(tail, head, i / (float) steps);
                        float x = lerp(-30f * density, w + 30f * density, u);
                        float y = cy + (k - 2) * 11f * density
                                + (float) Math.sin(u * Math.PI * 2.3 + k * 0.25) * 28f * density;
                        if (i == 0) workPath.moveTo(x, y);
                        else workPath.lineTo(x, y);
                    }
                    canvas.drawPath(workPath, trailPaint);
                }
            }

            float badgeP = easeOutQuart(seg(t, 0.46f, 0.94f));
            float liftY = lerp(6f * density, -badgeR * 0.30f, easeOutCubic(seg(t, 0.56f, 1.05f)));
            if (badgeP > 0.01f) {
                float glassR = badgeR * 1.24f * lerp(0.82f, 1f, badgeP);
                if (lightweightTv && tvCollarShader != null) {
                    shaderMatrix.reset();
                    shaderMatrix.setScale(glassR, glassR);
                    shaderMatrix.postTranslate(cx, cy + liftY);
                    tvCollarShader.setLocalMatrix(shaderMatrix);
                    discPaint.setShader(tvCollarShader);
                    discPaint.setAlpha(Math.round(clamp(badgeP, 0f, 1f) * 255f));
                } else {
                    discPaint.setAlpha(255);
                    discPaint.setShader(new LinearGradient(
                            cx - glassR, cy + liftY - glassR, cx + glassR, cy + liftY + glassR,
                            rgba(255, 255, 255, (palette.isDark ? 0.16f : 0.82f) * badgeP),
                            rgba(255, 255, 255, (palette.isDark ? 0.03f : 0.32f) * badgeP),
                            Shader.TileMode.CLAMP));
                }
                canvas.drawCircle(cx, cy + liftY, glassR, discPaint);
                discPaint.setShader(null);
                discPaint.setAlpha(255);

                rimPaint.setColor(palette.isDark
                        ? rgba(255, 255, 255, 0.22f * badgeP)
                        : rgba(25, 43, 80, 0.12f * badgeP));
                rimPaint.setStrokeWidth(1f * density);
                canvas.drawCircle(cx, cy + liftY, glassR, rimPaint);

                float medScale = lerp(0.84f, 1f, badgeP);
                float sheen = seg(t, 0.68f, 1.24f);
                drawBadgeCircle(canvas, cx, cy + liftY, badgeR * medScale, sheen, badgeP);

                float s1 = easeOutQuart(seg(t, 0.58f, 1.02f));
                float s2 = easeOutQuart(seg(t, 0.64f, 1.08f));
                strokePaint.setColor(applyAlpha(palette.strokeInk, badgeP));
                strokePaint.setStrokeWidth(2.55f * iconScale * medScale);
                drawLogoStroke(canvas, P1_X, P1_Y, s1, cx, cy + liftY, iconScale * medScale);
                drawLogoStroke(canvas, P2_X, P2_Y, s2, cx, cy + liftY, iconScale * medScale);
            }

            float textAlpha = easeOutCubic(seg(t, 0.78f, 1.16f));
            float textSlide = lerp(10f * density, 0f, easeOutCubic(seg(t, 0.78f, 1.18f)));
            float dotScale = easeOutBack(seg(t, 0.98f, 1.28f));
            float dotGlow = (float) Math.sin(seg(t, 1.0f, 1.52f) * Math.PI);
            drawWordmark(canvas, cx, cy + badgeR * 1.24f + wordSize * 0.92f, wordSize, textAlpha, textSlide, dotScale, dotGlow);

            if (!lightweightTv) {
                ensureGrainPaint();
                grainPaint.setAlpha(palette.isDark ? 115 : 56);
                canvas.drawRect(0f, 0f, w, h, grainPaint);
            }
        }

        private void ensureGrainPaint() {
            if (grainBitmap != null) return;
            int size = 96;
            int[] pixels = new int[size * size];
            Random rng = new Random(0xB4EE2E);
            for (int i = 0; i < pixels.length; i++) {
                int v = rng.nextInt(256);
                pixels[i] = Color.argb(14, v, v, v);
            }
            grainBitmap = Bitmap.createBitmap(pixels, size, size, Bitmap.Config.ARGB_8888);
            grainPaint.setShader(new BitmapShader(grainBitmap, Shader.TileMode.REPEAT, Shader.TileMode.REPEAT));
        }

        private void drawRadialGlow(Canvas canvas, float cx, float cy, float r,
                                    int rr, int gg, int bb, float alpha, RadialGradient cached) {
            if (alpha <= 0.004f || r <= 1f) return;
            if (lightweightTv && cached != null) {
                shaderMatrix.reset();
                shaderMatrix.setScale(r, r);
                shaderMatrix.postTranslate(cx, cy);
                cached.setLocalMatrix(shaderMatrix);
                glowPaint.setShader(cached);
                glowPaint.setAlpha(Math.round(clamp(alpha, 0f, 1f) * 255f));
                canvas.drawCircle(cx, cy, r, glowPaint);
                glowPaint.setShader(null);
                glowPaint.setAlpha(255);
                return;
            }
            glowPaint.setAlpha(255);
            glowPaint.setShader(new RadialGradient(
                    cx, cy, r,
                    new int[] {
                            rgba(rr, gg, bb, alpha),
                            rgba(rr, gg, bb, alpha * 0.35f),
                            rgba(rr, gg, bb, 0f)
                    },
                    new float[] {0f, 0.55f, 1f},
                    Shader.TileMode.CLAMP));
            canvas.drawCircle(cx, cy, r, glowPaint);
            glowPaint.setShader(null);
        }

        private void drawBadgeCircle(Canvas canvas, float cx, float cy, float radius, float sheen, float alpha) {
            if (radius <= 0.5f || alpha <= 0.01f) return;

            drawRadialGlow(canvas, cx, cy + 5f * density, radius * 1.48f,
                    palette.accentR, palette.accentG, palette.accentB, (palette.isDark ? 0.24f : 0.18f) * alpha, tvAccentGlowShader);

            if (lightweightTv && tvBadgeShader != null) {
                shaderMatrix.reset();
                shaderMatrix.setScale(radius, radius);
                shaderMatrix.postTranslate(cx, cy);
                tvBadgeShader.setLocalMatrix(shaderMatrix);
                discPaint.setShader(tvBadgeShader);
                discPaint.setAlpha(Math.round(clamp(alpha, 0f, 1f) * 255f));
            } else {
                discPaint.setAlpha(255);
                int c0 = applyAlpha(Color.rgb(0xCA, 0xDB, 0xFA), alpha);
                int c1 = applyAlpha(palette.circleBg, alpha);
                int c2 = applyAlpha(Color.rgb(0x9F, 0xB9, 0xE3), alpha);
                discPaint.setShader(new LinearGradient(
                        cx - radius, cy - radius, cx + radius, cy + radius,
                        new int[] {c0, c1, c2},
                        new float[] {0f, 0.55f, 1f},
                        Shader.TileMode.CLAMP));
            }
            canvas.drawCircle(cx, cy, radius, discPaint);
            discPaint.setShader(null);
            discPaint.setAlpha(255);

            rimPaint.setColor(rgba(255, 255, 255, (palette.isDark ? 0.42f : 0.85f) * alpha));
            rimPaint.setStrokeWidth(1.25f * density);
            canvas.drawCircle(cx, cy, radius - 0.6f * density, rimPaint);

            if (!lightweightTv && sheen > 0f && sheen < 1f) {
                canvas.save();
                clipPath.reset();
                clipPath.addCircle(cx, cy, radius, Path.Direction.CW);
                canvas.clipPath(clipPath);
                float sx = lerp(cx - radius * 2.2f, cx + radius * 2.2f, sheen);
                discPaint.setShader(new LinearGradient(
                        sx - radius * 0.7f, cy - radius, sx + radius * 0.7f, cy + radius,
                        new int[] {0x00FFFFFF, rgba(255, 255, 255, 0.42f * alpha), 0x00FFFFFF},
                        new float[] {0f, 0.5f, 1f},
                        Shader.TileMode.CLAMP));
                canvas.drawRect(cx - radius, cy - radius, cx + radius, cy + radius, discPaint);
                discPaint.setShader(null);
                canvas.restore();
            }
        }

        private void drawWordmark(Canvas canvas, float cx, float cy, float fontSize,
                                  float alpha, float slideY, float dotScale, float dotGlow) {
            if (alpha <= 0.005f) return;
            textPaint.setTextSize(fontSize);
            textPaint.setAlpha(Math.round(alpha * 255f));

            String word = "breeze";
            float textW = textPaint.measureText(word);
            float dotR = fontSize * 0.095f;
            float dotGap = fontSize * 0.14f;
            float fullW = textW + dotGap + dotR * 2f;

            float x = cx - fullW * 0.5f;
            Paint.FontMetrics fm = textPaint.getFontMetrics();
            float baselineY = cy + slideY - (fm.ascent + fm.descent) * 0.5f;
            canvas.drawText(word, x, baselineY, textPaint);

            if (dotScale > 0.01f) {
                float dotX = x + textW + dotGap + dotR * 0.5f;
                float dotY = cy + slideY + fontSize * 0.24f;
                if (dotGlow > 0.01f) {
                    drawRadialGlow(canvas, dotX, dotY, dotR * 5.2f,
                            Color.red(palette.dotColor), Color.green(palette.dotColor), Color.blue(palette.dotColor),
                            alpha * dotGlow * 0.65f, tvDotGlowShader);
                }
                dotPaint.setColor(applyAlpha(palette.dotColor, alpha));
                canvas.drawCircle(dotX, dotY, dotR * dotScale, dotPaint);
            }
        }

        private void drawWaveStroke(Canvas canvas, float[] px, float[] py, float endFrac,
                                    float cx, float cy, float liftY, float iconScale,
                                    float span, float ampBase, float splitP, float dir, float t) {
            if (endFrac <= 0.001f) return;
            int n = px.length - 1;
            float maxIdx = clamp(endFrac, 0f, 1f) * n;
            int i1 = Math.min(n, (int) Math.ceil(maxIdx));
            workPath.reset();
            for (int i = 0; i <= i1; i += vertexStride) {
                int idx = i;
                boolean isLast = (i + vertexStride > i1);
                if (isLast) idx = i1;
                float sx, sy, u;
                if (idx == i1 && maxIdx < i1 && idx > 0) {
                    float f = maxIdx - (i1 - 1);
                    sx = lerp(px[i1 - 1], px[i1], f);
                    sy = lerp(py[i1 - 1], py[i1], f);
                    u = maxIdx / n;
                } else {
                    sx = px[idx];
                    sy = py[idx];
                    u = idx / (float) n;
                }
                float targetX = cx + (sx - 24f) * iconScale;
                float targetY = cy + liftY + (sy - 24f) * iconScale;
                float wx = cx - span * 0.5f + u * span;
                float env = (float) Math.sin(u * Math.PI);
                float wy = cy + ampBase * env * (float) Math.sin(t * 14f + u * 8.5f) * dir;
                float x = lerp(wx, targetX, splitP);
                float y = lerp(wy, targetY, splitP);
                if (i == 0) workPath.moveTo(x, y);
                else workPath.lineTo(x, y);
                if (isLast) break;
            }
            canvas.drawPath(workPath, strokePaint);
        }

        private void drawMorphStroke(Canvas canvas, float[] px, float[] py, float endFrac,
                                     float cx, float cy, float liftY, float iconScale,
                                     float laneOffset, float morphP) {
            if (endFrac <= 0.001f) return;
            int n = px.length - 1;
            float maxIdx = clamp(endFrac, 0f, 1f) * n;
            int i1 = Math.min(n, (int) Math.ceil(maxIdx));
            workPath.reset();
            for (int i = 0; i <= i1; i += vertexStride) {
                int idx = i;
                boolean isLast = (i + vertexStride > i1);
                if (isLast) idx = i1;
                float sx, sy, u;
                if (idx == i1 && maxIdx < i1 && idx > 0) {
                    float f = maxIdx - (i1 - 1);
                    sx = lerp(px[i1 - 1], px[i1], f);
                    sy = lerp(py[i1 - 1], py[i1], f);
                    u = maxIdx / n;
                } else {
                    sx = px[idx];
                    sy = py[idx];
                    u = idx / (float) n;
                }
                float targetX = cx + (sx - 24f) * iconScale;
                float targetY = cy + liftY + (sy - 24f) * iconScale;
                float startX = lerp(-46f * density, cx + 18f * density, u);
                float startY = cy + laneOffset + (float) Math.sin(u * Math.PI * 1.9) * 18f * density;
                float x = lerp(startX, targetX, morphP);
                float y = lerp(startY, targetY, morphP);
                if (i == 0) workPath.moveTo(x, y);
                else workPath.lineTo(x, y);
                if (isLast) break;
            }
            canvas.drawPath(workPath, strokePaint);
        }

        private void drawLogoStroke(Canvas canvas, float[] px, float[] py, float endFrac,
                                    float cx, float cy, float iconScale) {
            if (endFrac <= 0.001f) return;
            int n = px.length - 1;
            float maxIdx = clamp(endFrac, 0f, 1f) * n;
            int i1 = Math.min(n, (int) Math.ceil(maxIdx));
            workPath.reset();
            for (int i = 0; i <= i1; i += vertexStride) {
                int idx = i;
                boolean isLast = (i + vertexStride > i1);
                if (isLast) idx = i1;
                float sx, sy;
                if (idx == i1 && maxIdx < i1 && idx > 0) {
                    float f = maxIdx - (i1 - 1);
                    sx = lerp(px[i1 - 1], px[i1], f);
                    sy = lerp(py[i1 - 1], py[i1], f);
                } else {
                    sx = px[idx];
                    sy = py[idx];
                }
                float x = cx + (sx - 24f) * iconScale;
                float y = cy + (sy - 24f) * iconScale;
                if (i == 0) workPath.moveTo(x, y);
                else workPath.lineTo(x, y);
                if (isLast) break;
            }
            canvas.drawPath(workPath, strokePaint);
        }

        private int mixStrokeColor(float mix) {
            int sR = Color.red(palette.strokeInk);
            int sG = Color.green(palette.strokeInk);
            int sB = Color.blue(palette.strokeInk);
            return Color.rgb(
                    Math.round(lerp(palette.accentR, sR, mix)),
                    Math.round(lerp(palette.accentG, sG, mix)),
                    Math.round(lerp(palette.accentB, sB, mix)));
        }

        private static float cubic(float p0, float p1, float p2, float p3, float t) {
            float u = 1f - t;
            return u * u * u * p0 + 3f * u * u * t * p1 + 3f * u * t * t * p2 + t * t * t * p3;
        }

        private static float clamp(float v, float a, float b) {
            return Math.max(a, Math.min(b, v));
        }

        private static float lerp(float a, float b, float t) {
            return a + (b - a) * t;
        }

        private static float seg(float t, float a, float b) {
            return clamp((t - a) / (b - a), 0f, 1f);
        }

        private static float easeOutCubic(float t) {
            float u = 1f - clamp(t, 0f, 1f);
            return 1f - u * u * u;
        }

        private static float easeOutQuart(float t) {
            float u = 1f - clamp(t, 0f, 1f);
            return 1f - u * u * u * u;
        }

        private static float easeInOutCubic(float t) {
            t = clamp(t, 0f, 1f);
            return t < 0.5f ? 4f * t * t * t : 1f - (float) Math.pow(-2f * t + 2f, 3) * 0.5f;
        }

        private static float easeOutBack(float t) {
            t = clamp(t, 0f, 1f);
            float c1 = 1.70158f;
            float c3 = c1 + 1f;
            float u = t - 1f;
            return 1f + c3 * u * u * u + c1 * u * u;
        }

        private static int rgba(int r, int g, int b, float a) {
            return Color.argb(Math.round(clamp(a, 0f, 1f) * 255f), r, g, b);
        }

        private static int applyAlpha(int color, float a) {
            int baseA = Color.alpha(color);
            return Color.argb(Math.round(baseA * clamp(a, 0f, 1f)),
                    Color.red(color), Color.green(color), Color.blue(color));
        }
    }
}
