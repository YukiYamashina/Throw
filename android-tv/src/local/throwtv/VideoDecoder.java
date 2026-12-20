package local.throwtv;

import android.media.MediaCodec;
import android.media.MediaFormat;
import android.os.Build;
import android.util.Log;
import android.view.Surface;

import java.nio.ByteBuffer;

public final class VideoDecoder {
    private static final String TAG = "ThrowVideoDecoder";

    private MediaCodec codec;
    private Thread outputThread;
    private volatile boolean running;
    private boolean receivedKeyframe;

    public synchronized void start(Surface surface, int width, int height) {
        release();
        try {
            MediaCodec decoder = MediaCodec.createDecoderByType("video/avc");
            MediaFormat format = MediaFormat.createVideoFormat("video/avc", width, height);
            format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, Math.max(width * height, 1024 * 1024));
            if (Build.VERSION.SDK_INT >= 30) {
                format.setInteger(MediaFormat.KEY_LOW_LATENCY, 1);
            }
            decoder.configure(format, surface, null, 0);
            decoder.start();

            this.codec = decoder;
            this.running = true;
            this.receivedKeyframe = false;

            outputThread = new Thread(this::drainLoop, "ThrowVideoDrain");
            outputThread.start();
            Log.i(TAG, "Started H.264 decoder: " + width + "x" + height);
        } catch (Exception e) {
            Log.e(TAG, "Failed to start decoder", e);
            release();
        }
    }

    public synchronized void feedFrame(byte[] data, int offset, int length, long ptsUs, boolean isKeyframe) {
        if (!running || codec == null) return;
        if (!receivedKeyframe && !isKeyframe) return;
        try {
            int inputIndex = codec.dequeueInputBuffer(10_000);
            if (inputIndex >= 0) {
                ByteBuffer inputBuf = codec.getInputBuffer(inputIndex);
                if (inputBuf != null) {
                    inputBuf.clear();
                    if (length > inputBuf.remaining()) {
                        Log.w(TAG, "Frame exceeds input buffer: " + length + " > " + inputBuf.remaining());
                        codec.queueInputBuffer(inputIndex, 0, 0, ptsUs, 0);
                        receivedKeyframe = false;
                        return;
                    }
                    inputBuf.put(data, offset, length);
                    int flags = isKeyframe ? MediaCodec.BUFFER_FLAG_KEY_FRAME : 0;
                    codec.queueInputBuffer(inputIndex, 0, length, ptsUs, flags);
                    if (isKeyframe) {
                        receivedKeyframe = true;
                    }
                } else {
                    codec.queueInputBuffer(inputIndex, 0, 0, ptsUs, 0);
                }
            }
        } catch (Exception e) {
            Log.w(TAG, "feedFrame error: " + e.getMessage());
        }
    }

    private void drainLoop() {
        MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
        while (running) {
            MediaCodec c = this.codec;
            if (c == null) break;
            try {
                int outIndex = c.dequeueOutputBuffer(info, 10_000);
                if (outIndex >= 0) {
                    c.releaseOutputBuffer(outIndex, true);
                }
            } catch (IllegalStateException e) {
                break;
            } catch (Exception e) {
                Log.w(TAG, "drainLoop error: " + e.getMessage());
            }
        }
    }

    public synchronized void release() {
        running = false;
        MediaCodec c = this.codec;
        this.codec = null;
        if (outputThread != null) {
            outputThread.interrupt();
            try {
                outputThread.join(200);
            } catch (InterruptedException ignored) {
            }
            outputThread = null;
        }
        if (c != null) {
            try {
                c.stop();
            } catch (Exception ignored) {
            }
            try {
                c.release();
            } catch (Exception ignored) {
            }
        }
    }
}
