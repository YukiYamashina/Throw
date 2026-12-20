package local.throwtv;

import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioTrack;
import android.os.Build;
import android.util.Log;

public final class AudioPlayer {
    private static final String TAG = "ThrowAudioPlayer";
    private AudioTrack track;

    public synchronized void start(int sampleRate, int channels) {
        release();
        try {
            int channelMask = (channels == 1)
                    ? AudioFormat.CHANNEL_OUT_MONO
                    : AudioFormat.CHANNEL_OUT_STEREO;
            int minBuf = AudioTrack.getMinBufferSize(
                    sampleRate,
                    channelMask,
                    AudioFormat.ENCODING_PCM_16BIT
            );
            int bufSize = Math.max(minBuf, 4096);

            AudioAttributes attrs = new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_GAME)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build();

            AudioFormat format = new AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(sampleRate)
                    .setChannelMask(channelMask)
                    .build();

            AudioTrack.Builder builder = new AudioTrack.Builder()
                    .setAudioAttributes(attrs)
                    .setAudioFormat(format)
                    .setBufferSizeInBytes(bufSize)
                    .setTransferMode(AudioTrack.MODE_STREAM);

            if (Build.VERSION.SDK_INT >= 26) {
                builder.setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY);
            }

            AudioTrack newTrack = builder.build();
            newTrack.play();
            this.track = newTrack;
            Log.i(TAG, "Started AudioTrack: " + sampleRate + "Hz ch=" + channels + " buf=" + bufSize);
        } catch (Exception e) {
            Log.e(TAG, "Failed to start AudioTrack", e);
            release();
        }
    }

    public synchronized void write(byte[] pcm, int offset, int length) {
        if (track == null || length <= 0) return;
        try {
            track.write(pcm, offset, length, AudioTrack.WRITE_NON_BLOCKING);
        } catch (Exception e) {
            Log.w(TAG, "Audio write error: " + e.getMessage());
        }
    }

    public synchronized void release() {
        AudioTrack t = this.track;
        this.track = null;
        if (t != null) {
            try {
                t.stop();
            } catch (Exception ignored) {
            }
            try {
                t.release();
            } catch (Exception ignored) {
            }
        }
    }
}
