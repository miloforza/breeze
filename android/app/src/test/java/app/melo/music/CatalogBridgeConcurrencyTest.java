package app.melo.music;

import static org.junit.Assert.*;
import android.app.Application;
import java.lang.reflect.Field;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.TimeUnit;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk=33,application=Application.class)
public final class CatalogBridgeConcurrencyTest {
    @Test public void aPendingGenreLookupDoesNotBlockTheJavascriptBridge() throws Exception {
        MainActivity activity=Robolectric.buildActivity(MainActivity.class).get();
        Field trust=MainActivity.class.getDeclaredField("trustedPage");trust.setAccessible(true);trust.setBoolean(activity,true);
        Field flightsField=MusicCatalog.class.getDeclaredField("flights");flightsField.setAccessible(true);
        @SuppressWarnings("unchecked") Map<String,CompletableFuture<JSONObject>> flights=(Map<String,CompletableFuture<JSONObject>>)flightsField.get(null);
        CompletableFuture<JSONObject> held=new CompletableFuture<>();flights.put("genre:jazz",held);
        CountDownLatch bridgeReturned=new CountDownLatch(1);
        Thread javascript=new Thread(()->{activity.new NativeBridge().request("{\"id\":\"held-genre\",\"action\":\"catalogGenre\",\"payload\":{\"id\":\"jazz\"}}");bridgeReturned.countDown();});
        try {
            javascript.start();
            assertTrue("A slow genre lookup blocked the JavaScript bridge and later search requests",bridgeReturned.await(2,TimeUnit.SECONDS));
            assertFalse("Fixture must remain unresolved while bridge is free",held.isDone());
        } finally {
            held.complete(PlaybackService.object("tracks",new org.json.JSONArray(),"entities",new org.json.JSONArray()));
            flights.remove("genre:jazz");javascript.join(2000);
            for(String field:new String[]{"requests","discoveryRequests","offlineRequests","syncRequests"}){Field f=MainActivity.class.getDeclaredField(field);f.setAccessible(true);((ExecutorService)f.get(activity)).shutdownNow();}
        }
    }
}
