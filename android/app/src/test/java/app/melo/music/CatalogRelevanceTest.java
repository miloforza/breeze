package app.melo.music;

import static org.junit.Assert.*;
import android.app.Application;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk=33,application=Application.class)
public final class CatalogRelevanceTest {
    private JSONObject song(String id,String title,String artist) { return PlaybackService.object("id",id,"title",title,"artist",artist,"catalog",PlaybackService.object("provider","youtube-music","recordingType","audio","evidence","art-track","version",MusicCatalog.version(title),"artists",new JSONArray().put(PlaybackService.object("name",artist)))); }
    private String first(List<JSONObject> values,String query,String versions) { List<JSONObject> ranked=new ArrayList<>(values);MusicCatalog.rank(ranked,query,versions);return ranked.get(0).optString("id"); }
    @Test public void titleAndArtistBeatUnrelatedMatchesInBothVersionModes() {
        JSONObject wanted=song("aaaaaaaaaaa","Kill This Love","BLACKPINK"),wrong=song("bbbbbbbbbbb","Kill This Love","Someone else"),compilation=song("ccccccccccc","BLACKPINK greatest hits compilation including Kill This Love","BLACKPINK");List<JSONObject> input=Arrays.asList(compilation,wrong,wanted);
        for(String query:new String[]{"BLACKPINK Kill This Love","Kill This Love - BLACKPINK","\"Kill This Love\" BLACKPINK"}){assertEquals("aaaaaaaaaaa",first(input,query,"standard"));assertEquals("aaaaaaaaaaa",first(input,query,"all"));}
    }
    @Test public void explicitlyRequestedVersionsRemainAccessibleAndRelevant() {
        JSONObject original=song("aaaaaaaaaaa","Song","Example artist"),live=song("bbbbbbbbbbb","Song (Live)","Example artist"),remix=song("ccccccccccc","Song remix","Example artist");List<JSONObject> input=Arrays.asList(original,live,remix);
        assertEquals("bbbbbbbbbbb",first(input,"Example artist Song live","standard"));assertEquals("aaaaaaaaaaa",first(Arrays.asList(live,original,remix),"Song Example artist","standard"));assertEquals("ccccccccccc",first(input,"Song remix","all"));
    }
    @Test public void accentsApostrophesAndArabicVariantsNormalizeWithoutDroppingIntent() {
        JSONObject unrelated=song("aaaaaaaaaaa","Another song","Someone"),french=song("bbbbbbbbbbb","L’été","Beyoncé"),arabic=song("ccccccccccc","إلى اللقاء","أحمد");
        assertEquals("bbbbbbbbbbb",first(Arrays.asList(unrelated,french),"Beyonce Lete","standard"));assertEquals("ccccccccccc",first(Arrays.asList(unrelated,arabic),"احمد الى اللقاء","standard"));
    }
    @Test public void declaredCoversDoNotWinForeignArtistQueriesButExplicitRequestsRemain() {
        JSONObject original=song("aaaaaaaaaaa","First Love - From THE FIRST TAKE","Hikaru Utada"),musicBox=song("bbbbbbbbbbb","First Love (Originally Performed By 宇多田ヒカル) オルゴール Music Box","Music Box Collection"),karaoke=song("ccccccccccc","First Love 原曲歌手 宇多田ヒカル カラオケ","Karaoke");
        assertEquals("aaaaaaaaaaa",first(Arrays.asList(musicBox,karaoke,original),"宇多田ヒカル First Love","standard"));assertEquals("bbbbbbbbbbb",first(Arrays.asList(original,musicBox),"First Love music box","standard"));assertEquals("ccccccccccc",first(Arrays.asList(original,karaoke),"First Love カラオケ","standard"));
    }
}
