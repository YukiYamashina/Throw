package local.throwtv;

import android.util.Log;

import java.io.BufferedInputStream;
import java.io.DataInputStream;
import java.io.EOFException;
import java.io.IOException;
import java.net.ServerSocket;
import java.net.Socket;

public final class StreamServer {
    public static final int PORT = 53210;
    private static final String TAG = "ThrowStreamServer";

    private static final int TYPE_HELLO = 0x01;
    private static final int TYPE_VIDEO_FRAME = 0x02;
    private static final int TYPE_AUDIO_PCM = 0x03;
    private static final int TYPE_PING = 0x04;
    private static final int MAX_PACKET_SIZE = 8 * 1024 * 1024;

    public interface Listener {
        void onClientConnected(String remoteAddress);
        void onStreamConfig(int width, int height, int fps, int sampleRate, int channels);
        void onVideoFrame(byte[] data, int offset, int length, long ptsUs, boolean isKeyframe);
        void onAudioPCM(byte[] data, int offset, int length);
        void onClientDisconnected();
    }

    private final Listener listener;
    private volatile boolean running;
    private ServerSocket serverSocket;
    private volatile Socket activeClient;
    private Thread acceptThread;

    public StreamServer(Listener listener) {
        this.listener = listener;
    }

    public void start() {
        stop();
        running = true;
        acceptThread = new Thread(this::acceptLoop, "ThrowAccept");
        acceptThread.start();
    }

    public void disconnectClient() {
        Socket s = activeClient;
        activeClient = null;
        if (s != null) {
            try {
                s.close();
            } catch (IOException ignored) {
            }
        }
    }

    public void stop() {
        running = false;
        disconnectClient();
        ServerSocket ss = serverSocket;
        serverSocket = null;
        if (ss != null) {
            try {
                ss.close();
            } catch (IOException ignored) {
            }
        }
        if (acceptThread != null) {
            acceptThread.interrupt();
            acceptThread = null;
        }
    }

    private void acceptLoop() {
        try {
            ServerSocket ss = new ServerSocket(PORT);
            ss.setReuseAddress(true);
            this.serverSocket = ss;
            Log.i(TAG, "Listening on port " + PORT);

            while (running) {
                Socket client = ss.accept();
                disconnectClient();
                activeClient = client;
                Thread clientThread = new Thread(() -> handleClient(client), "ThrowClient");
                clientThread.start();
            }
        } catch (IOException e) {
            if (running) {
                Log.e(TAG, "ServerSocket error", e);
            }
        }
    }

    private void handleClient(Socket client) {
        String remote = client.getInetAddress() != null ? client.getInetAddress().getHostAddress() : "unknown";
        Log.i(TAG, "Client connected: " + remote);
        listener.onClientConnected(remote);

        byte[] buffer = new byte[256 * 1024];
        try {
            client.setTcpNoDelay(true);
            client.setReceiveBufferSize(256 * 1024);
            DataInputStream in = new DataInputStream(new BufferedInputStream(client.getInputStream(), 64 * 1024));

            while (running && client == activeClient && !client.isClosed()) {
                int type = in.readUnsignedByte();
                int length = in.readInt();
                if (length < 0 || length > MAX_PACKET_SIZE) {
                    Log.w(TAG, "Invalid packet length: " + length);
                    break;
                }
                if (length > buffer.length) {
                    buffer = new byte[length];
                }
                if (length > 0) {
                    in.readFully(buffer, 0, length);
                }

                switch (type) {
                    case TYPE_HELLO:
                        if (length >= 11) {
                            int width = ((buffer[0] & 0xFF) << 8) | (buffer[1] & 0xFF);
                            int height = ((buffer[2] & 0xFF) << 8) | (buffer[3] & 0xFF);
                            int fps = ((buffer[4] & 0xFF) << 8) | (buffer[5] & 0xFF);
                            int sampleRate = ((buffer[6] & 0xFF) << 24)
                                    | ((buffer[7] & 0xFF) << 16)
                                    | ((buffer[8] & 0xFF) << 8)
                                    | (buffer[9] & 0xFF);
                            int channels = buffer[10] & 0xFF;
                            if (width <= 0 || height <= 0 || width > 7680 || height > 4320
                                    || fps <= 0 || fps > 240
                                    || sampleRate <= 0 || sampleRate > 192000
                                    || (channels != 1 && channels != 2)) {
                                Log.w(TAG, "Invalid HELLO config: " + width + "x" + height
                                        + " @" + fps + " " + sampleRate + "Hz ch=" + channels);
                                break;
                            }
                            listener.onStreamConfig(width, height, fps, sampleRate, channels);
                        }
                        break;

                    case TYPE_VIDEO_FRAME:
                        if (length > 9) {
                            boolean isKeyframe = (buffer[0] & 0x01) != 0;
                            long ptsUs = readLongBE(buffer, 1);
                            listener.onVideoFrame(buffer, 9, length - 9, ptsUs, isKeyframe);
                        }
                        break;

                    case TYPE_AUDIO_PCM:
                        if (length > 8) {
                            listener.onAudioPCM(buffer, 8, length - 8);
                        }
                        break;

                    case TYPE_PING:
                    default:
                        break;
                }
            }
        } catch (EOFException e) {
            Log.i(TAG, "Client disconnected cleanly: " + remote);
        } catch (IOException e) {
            if (running && client == activeClient) {
                Log.i(TAG, "Client connection closed: " + e.getMessage());
            }
        } finally {
            try {
                client.close();
            } catch (IOException ignored) {
            }
            if (client == activeClient) {
                activeClient = null;
                listener.onClientDisconnected();
            }
        }
    }

    private static long readLongBE(byte[] b, int off) {
        return ((long) (b[off] & 0xFF) << 56)
                | ((long) (b[off + 1] & 0xFF) << 48)
                | ((long) (b[off + 2] & 0xFF) << 40)
                | ((long) (b[off + 3] & 0xFF) << 32)
                | ((long) (b[off + 4] & 0xFF) << 24)
                | ((long) (b[off + 5] & 0xFF) << 16)
                | ((long) (b[off + 6] & 0xFF) << 8)
                | ((long) (b[off + 7] & 0xFF));
    }
}
