package app.melo.music;

import android.app.Application;
import org.schabi.newpipe.extractor.NewPipe;
import org.schabi.newpipe.extractor.localization.Localization;
import androidx.work.Configuration;
import java.util.concurrent.Executors;

public final class MeloApplication extends Application implements Configuration.Provider {
    private final java.util.concurrent.ExecutorService transfers = Executors.newSingleThreadExecutor();
    @Override public Configuration getWorkManagerConfiguration() {
        return new Configuration.Builder().setExecutor(transfers).build();
    }
    @Override public void onCreate() {
        super.onCreate();
        YouTubeRepository.initialize(this);
        NewPipe.init(new ExtractorDownloader(this), new Localization("en", "US"));
        Executors.newSingleThreadExecutor().execute(() -> DownloadStore.get(this).restorePending());
        PodcastProgress.retireDeviceSync(this);
    }
}
