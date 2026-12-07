package app.melo.music;

import androidx.media3.common.C;
import androidx.media3.common.FlagSet;
import androidx.media3.common.ForwardingPlayer;
import androidx.media3.common.MediaMetadata;
import androidx.media3.common.PlaybackParameters;
import androidx.media3.common.Player;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Proxy;
import java.util.IdentityHashMap;
import java.util.LinkedHashSet;
import java.util.Map;
import java.util.Set;

/** The system controls the service's queue, rather than ExoPlayer's one resolved URI. */
final class NativeSessionPlayer extends ForwardingPlayer {
    private final PlaybackService owner;
    private final Set<Player.Listener> listeners=new LinkedHashSet<>();
    private final Map<Player.Listener,Player.Listener> forwardingListeners=new IdentityHashMap<>();
    private Player.Commands lastCommands;
    private int lastPlaybackState=-1;
    private boolean lastPlayWhenReady,lastIsPlaying;
    private MediaMetadata lastMetadata;
    private PlaybackParameters lastPlaybackParameters;
    NativeSessionPlayer(Player player,PlaybackService owner) { super(player);this.owner=owner; }
    @Override public void addListener(Player.Listener listener) {
        if(forwardingListeners.containsKey(listener))return;
        // ForwardingPlayer otherwise passes ExoPlayer's one-item commands unchanged.
        // A late source/timeline callback can then erase our native queue's Next command.
        Player.Listener forwarding=(Player.Listener)Proxy.newProxyInstance(Player.Listener.class.getClassLoader(),new Class<?>[]{Player.Listener.class},(proxy,method,args)->{
            if(method.getDeclaringClass()==Object.class){
                if(method.getName().equals("equals"))return proxy==args[0];
                if(method.getName().equals("hashCode"))return System.identityHashCode(proxy);
                if(method.getName().equals("toString"))return "NativeSessionListener("+listener+")";
            }
            Object[] forwarded=args;
            switch(method.getName()){
                case "onAvailableCommandsChanged":forwarded=new Object[]{getAvailableCommands()};break;
                case "onPlaybackStateChanged":forwarded=new Object[]{getPlaybackState()};break;
                case "onPlayWhenReadyChanged":forwarded=new Object[]{getPlayWhenReady(),args[1]};break;
                case "onPlayerStateChanged":forwarded=new Object[]{getPlayWhenReady(),getPlaybackState()};break;
                case "onMediaMetadataChanged":forwarded=new Object[]{getMediaMetadata()};break;
                case "onIsPlayingChanged":forwarded=new Object[]{isPlaying()};break;
                default:break;
            }
            try{return method.invoke(listener,forwarded);}catch(InvocationTargetException failure){throw failure.getCause();}
        });
        listeners.add(listener);forwardingListeners.put(listener,forwarding);super.addListener(forwarding);
    }
    @Override public void removeListener(Player.Listener listener) {
        listeners.remove(listener);Player.Listener forwarding=forwardingListeners.remove(listener);if(forwarding!=null)super.removeListener(forwarding);
    }
    @Override public Player.Commands getAvailableCommands() {
        Player.Commands.Builder commands=super.getAvailableCommands().buildUpon().remove(COMMAND_CHANGE_MEDIA_ITEMS).remove(COMMAND_SET_MEDIA_ITEM).remove(COMMAND_SEEK_TO_NEXT).remove(COMMAND_SEEK_TO_NEXT_MEDIA_ITEM).remove(COMMAND_SEEK_TO_PREVIOUS).remove(COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM).remove(COMMAND_SEEK_BACK).remove(COMMAND_SEEK_FORWARD);
        if(owner.mirrorActive())commands.add(COMMAND_PLAY_PAUSE).add(COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM).add(COMMAND_GET_METADATA).add(COMMAND_GET_CURRENT_MEDIA_ITEM);
        if(owner.sessionCanNext())commands.add(COMMAND_SEEK_TO_NEXT).add(COMMAND_SEEK_TO_NEXT_MEDIA_ITEM);
        if(owner.sessionCanPrevious())commands.add(COMMAND_SEEK_TO_PREVIOUS).add(COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM);
        if(!owner.mirrorActive()&&owner.isPodcastActive()) {
            commands.add(COMMAND_SEEK_BACK).add(COMMAND_SEEK_FORWARD).add(COMMAND_SET_SPEED_AND_PITCH);
        }
        return commands.build();
    }
    @Override public boolean isCommandAvailable(int command) { return getAvailableCommands().contains(command); }
    @Override public void seekToNext() { owner.userCommand("next",new org.json.JSONObject()); }
    @Override public void seekToNextMediaItem() { seekToNext(); }
    @Override public void seekToPrevious() { owner.userCommand("previous",new org.json.JSONObject()); }
    @Override public void seekToPreviousMediaItem() { seekToPrevious(); }
    @Override public void play() { owner.userCommand("resume", new org.json.JSONObject()); }
    @Override public void pause() { owner.userCommand("pause", new org.json.JSONObject()); }
    @Override public void setPlayWhenReady(boolean value) { if(value)owner.userCommand("resume", new org.json.JSONObject());else owner.userCommand("pause", new org.json.JSONObject()); }
    @Override public void stop() { owner.userCommand("pause", new org.json.JSONObject()); }
    // 0.6.68: while Play on controls another device, the session reports that device (see PlaybackService.setRemoteMirror).
    @Override public int getPlaybackState() { if(owner.mirrorActive())return owner.mirrorLoading()?STATE_BUFFERING:STATE_READY;return owner.awaitingNativeAudio()?STATE_BUFFERING:super.getPlaybackState(); }
    @Override public boolean getPlayWhenReady() { if(owner.mirrorActive())return owner.mirrorIntent();return owner.awaitingNativeAudio()||super.getPlayWhenReady(); }
    @Override public boolean isPlaying() { return owner.mirrorActive()?owner.mirrorPlaying():super.isPlaying(); }
    @Override public MediaMetadata getMediaMetadata() { return owner.sessionMetadata(); }
    @Override public long getDuration() { return owner.mirrorActive()?owner.mirrorDurationMs():owner.currentTrackDurationMs(); }
    @Override public long getContentDuration() { return getDuration(); }
    @Override public long getCurrentPosition() { return owner.mirrorActive()?owner.mirrorPositionMs():owner.currentTrackPositionMs(); }
    @Override public long getContentPosition() { return getCurrentPosition(); }
    @Override public long getBufferedPosition() { return owner.mirrorActive()?owner.mirrorPositionMs():owner.currentTrackBufferedPositionMs(); }
    @Override public boolean isCurrentMediaItemSeekable() { if(owner.mirrorActive())return owner.mirrorDurationMs()>0;return owner.isLoadedMediaCurrent()?super.isCurrentMediaItemSeekable():owner.currentTrackDurationMs()>0; }
    @Override public void seekTo(long positionMs) { owner.userCommand("seek", PlaybackService.object("seconds", positionMs / 1000.0)); }
    @Override public void seekTo(int mediaItemIndex,long positionMs) { if(mediaItemIndex==getCurrentMediaItemIndex())owner.userCommand("seek", PlaybackService.object("seconds", positionMs / 1000.0));else super.seekTo(mediaItemIndex,positionMs); }
    @Override public long getSeekBackIncrement() { return !owner.mirrorActive()&&owner.isPodcastActive() ? 15_000L : super.getSeekBackIncrement(); }
    @Override public long getSeekForwardIncrement() { return !owner.mirrorActive()&&owner.isPodcastActive() ? 30_000L : super.getSeekForwardIncrement(); }
    @Override public void seekBack() { owner.userCommand("seekDelta", PlaybackService.object("seconds", -getSeekBackIncrement() / 1000.0)); }
    @Override public void seekForward() { owner.userCommand("seekDelta", PlaybackService.object("seconds", getSeekForwardIncrement() / 1000.0)); }
    @Override public void setPlaybackSpeed(float speed) {
        if (owner.isPodcastActive()) owner.setPodcastSpeed(speed);
        else super.setPlaybackSpeed(1.0f);
    }
    @Override public void setPlaybackParameters(PlaybackParameters playbackParameters) {
        if (owner.isPodcastActive() && playbackParameters != null) {
            owner.setPodcastSpeed(playbackParameters.speed);
        } else {
            super.setPlaybackParameters(PlaybackParameters.DEFAULT);
        }
    }
    @Override public PlaybackParameters getPlaybackParameters() {
        return !owner.mirrorActive()&&owner.isPodcastActive() ? new PlaybackParameters(owner.getPodcastSpeed()) : PlaybackParameters.DEFAULT;
    }
    void refresh() {
        Player.Commands commands=getAvailableCommands();int state=getPlaybackState();boolean playWhenReady=getPlayWhenReady(),playing=isPlaying();MediaMetadata metadata=getMediaMetadata();PlaybackParameters params=getPlaybackParameters();
        boolean commandsChanged=!commands.equals(lastCommands),stateChanged=state!=lastPlaybackState,intentChanged=playWhenReady!=lastPlayWhenReady,playingChanged=playing!=lastIsPlaying,metadataChanged=!metadata.equals(lastMetadata),paramsChanged=!params.equals(lastPlaybackParameters);
        if(!commandsChanged&&!stateChanged&&!intentChanged&&!playingChanged&&!metadataChanged&&!paramsChanged)return;
        lastCommands=commands;lastPlaybackState=state;lastPlayWhenReady=playWhenReady;lastIsPlaying=playing;lastMetadata=metadata;lastPlaybackParameters=params;
        FlagSet.Builder flags=new FlagSet.Builder();if(commandsChanged)flags.add(Player.EVENT_AVAILABLE_COMMANDS_CHANGED);if(stateChanged)flags.add(Player.EVENT_PLAYBACK_STATE_CHANGED);if(intentChanged)flags.add(Player.EVENT_PLAY_WHEN_READY_CHANGED);if(playingChanged)flags.add(Player.EVENT_IS_PLAYING_CHANGED);if(metadataChanged)flags.add(Player.EVENT_MEDIA_METADATA_CHANGED);if(paramsChanged)flags.add(Player.EVENT_PLAYBACK_PARAMETERS_CHANGED);Player.Events events=new Player.Events(flags.build());
        for(Player.Listener listener:new LinkedHashSet<>(listeners)){
            if(commandsChanged)listener.onAvailableCommandsChanged(commands);
            if(stateChanged)listener.onPlaybackStateChanged(state);
            if(intentChanged)listener.onPlayWhenReadyChanged(playWhenReady,Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST);
            if(playingChanged)listener.onIsPlayingChanged(playing);
            if(metadataChanged)listener.onMediaMetadataChanged(metadata);
            if(paramsChanged)listener.onPlaybackParametersChanged(params);
            listener.onEvents(this,events);
        }
    }
    /** 0.6.68: the shown position moved by more than playback would (another song, a seek on the other device). */
    void positionJumped() {
        long position=getCurrentPosition();
        Player.PositionInfo info=new Player.PositionInfo(null,0,getCurrentMediaItem(),null,0,position,position,C.INDEX_UNSET,C.INDEX_UNSET);
        Player.Events events=new Player.Events(new FlagSet.Builder().add(Player.EVENT_POSITION_DISCONTINUITY).build());
        for(Player.Listener listener:new LinkedHashSet<>(listeners)){
            listener.onPositionDiscontinuity(info,info,Player.DISCONTINUITY_REASON_SEEK);
            listener.onEvents(this,events);
        }
    }
}
