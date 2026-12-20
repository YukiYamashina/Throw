package local.throwtv;

import android.app.Activity;
import android.content.Context;
import android.graphics.Color;
import android.graphics.Typeface;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.net.wifi.WifiManager;
import android.os.Build;
import android.os.Bundle;
import android.util.Log;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.util.Enumeration;

public final class MainActivity extends Activity implements SurfaceHolder.Callback, StreamServer.Listener {
    private static final String TAG = "ThrowMain";
    private static final String SERVICE_TYPE = "_throw._tcp.";

    private FrameLayout rootLayout;
    private SurfaceView surfaceView;
    private LinearLayout idleOverlay;
    private TextView statusView;
    private TextView addressView;

    private volatile Surface currentSurface;
    private volatile boolean streaming;

    private StreamServer server;
    private VideoDecoder videoDecoder;
    private AudioPlayer audioPlayer;
    private NsdManager nsdManager;
    private NsdManager.RegistrationListener nsdListener;
    private WifiManager.MulticastLock multicastLock;

    private int pendingWidth;
    private int pendingHeight;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        hideSystemUI();

        rootLayout = new FrameLayout(this);
        rootLayout.setBackgroundColor(Color.BLACK);

        surfaceView = new SurfaceView(this);
        surfaceView.getHolder().addCallback(this);
        FrameLayout.LayoutParams surfaceParams = new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
                Gravity.CENTER
        );
        rootLayout.addView(surfaceView, surfaceParams);

        idleOverlay = buildIdleOverlay();
        rootLayout.addView(idleOverlay, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
        ));

        setContentView(rootLayout);

        videoDecoder = new VideoDecoder();
        audioPlayer = new AudioPlayer();
        server = new StreamServer(this);
        server.start();

        registerNsdService();
    }

    private LinearLayout buildIdleOverlay() {
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setGravity(Gravity.CENTER);
        box.setBackgroundColor(Color.parseColor("#0D1526"));
        box.setPadding(64, 64, 64, 64);

        TextView title = new TextView(this);
        title.setText("Throw");
        title.setTextColor(Color.WHITE);
        title.setTextSize(48);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        title.setGravity(Gravity.CENTER);
        box.addView(title);

        statusView = new TextView(this);
        statusView.setText("Mac からの接続を待っています...");
        statusView.setTextColor(Color.parseColor("#A8C5E8"));
        statusView.setTextSize(22);
        statusView.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams stParams = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
        );
        stParams.topMargin = 20;
        box.addView(statusView, stParams);

        addressView = new TextView(this);
        addressView.setText(getDeviceLabel() + "   •   " + getLocalIpAddress() + ":" + StreamServer.PORT);
        addressView.setTextColor(Color.parseColor("#6B89B0"));
        addressView.setTextSize(18);
        addressView.setTypeface(Typeface.MONOSPACE);
        addressView.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams addrParams = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
        );
        addrParams.topMargin = 28;
        box.addView(addressView, addrParams);

        return box;
    }

    @Override
    protected void onResume() {
        super.onResume();
        hideSystemUI();
        if (addressView != null) {
            addressView.setText(getDeviceLabel() + "   •   " + getLocalIpAddress() + ":" + StreamServer.PORT);
        }
    }

    @Override
    protected void onDestroy() {
        unregisterNsdService();
        if (server != null) server.stop();
        if (videoDecoder != null) videoDecoder.release();
        if (audioPlayer != null) audioPlayer.release();
        super.onDestroy();
    }

    @Override
    public boolean onKeyDown(int keyCode, KeyEvent event) {
        if (keyCode == KeyEvent.KEYCODE_BACK && streaming) {
            server.disconnectClient();
            return true;
        }
        return super.onKeyDown(keyCode, event);
    }

    private void hideSystemUI() {
        View decor = getWindow().getDecorView();
        decor.setSystemUiVisibility(
                View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                        | View.SYSTEM_UI_FLAG_FULLSCREEN
                        | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                        | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                        | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
                        | View.SYSTEM_UI_FLAG_LAYOUT_STABLE
        );
    }

    // SurfaceHolder.Callback
    @Override
    public void surfaceCreated(SurfaceHolder holder) {
        currentSurface = holder.getSurface();
        if (pendingWidth > 0 && pendingHeight > 0 && streaming) {
            videoDecoder.start(currentSurface, pendingWidth, pendingHeight);
        }
    }

    @Override
    public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) {
        currentSurface = holder.getSurface();
    }

    @Override
    public void surfaceDestroyed(SurfaceHolder holder) {
        currentSurface = null;
        videoDecoder.release();
    }

    // StreamServer.Listener
    @Override
    public void onClientConnected(String remoteAddress) {
        streaming = true;
        runOnUiThread(() -> statusView.setText(remoteAddress + " から接続中..."));
    }

    @Override
    public void onStreamConfig(int width, int height, int fps, int sampleRate, int channels) {
        audioPlayer.start(sampleRate, channels);
        runOnUiThread(() -> {
            if (!streaming) return;
            pendingWidth = width;
            pendingHeight = height;
            updateSurfaceAspectRatio(width, height);
            idleOverlay.setVisibility(View.GONE);
            Surface s = currentSurface;
            if (s != null && s.isValid()) {
                videoDecoder.start(s, width, height);
            }
        });
    }

    @Override
    public void onVideoFrame(byte[] data, int offset, int length, long ptsUs, boolean isKeyframe) {
        videoDecoder.feedFrame(data, offset, length, ptsUs, isKeyframe);
    }

    @Override
    public void onAudioPCM(byte[] data, int offset, int length) {
        audioPlayer.write(data, offset, length);
    }

    @Override
    public void onClientDisconnected() {
        streaming = false;
        videoDecoder.release();
        audioPlayer.release();
        runOnUiThread(() -> {
            pendingWidth = 0;
            pendingHeight = 0;
            statusView.setText("Mac からの接続を待っています...");
            addressView.setText(getDeviceLabel() + "   •   " + getLocalIpAddress() + ":" + StreamServer.PORT);
            idleOverlay.setVisibility(View.VISIBLE);
        });
    }

    private void updateSurfaceAspectRatio(int videoW, int videoH) {
        int containerW = rootLayout.getWidth();
        int containerH = rootLayout.getHeight();
        if (containerW <= 0 || containerH <= 0 || videoW <= 0 || videoH <= 0) return;

        float videoAspect = (float) videoW / (float) videoH;
        float screenAspect = (float) containerW / (float) containerH;
        int targetW;
        int targetH;
        if (videoAspect > screenAspect) {
            targetW = containerW;
            targetH = Math.round(containerW / videoAspect);
        } else {
            targetH = containerH;
            targetW = Math.round(containerH * videoAspect);
        }

        FrameLayout.LayoutParams params = new FrameLayout.LayoutParams(targetW, targetH, Gravity.CENTER);
        surfaceView.setLayoutParams(params);
    }

    private void registerNsdService() {
        try {
            WifiManager wifi = (WifiManager) getApplicationContext().getSystemService(Context.WIFI_SERVICE);
            if (wifi != null) {
                multicastLock = wifi.createMulticastLock("ThrowNsdLock");
                multicastLock.setReferenceCounted(true);
                multicastLock.acquire();
            }

            NsdServiceInfo info = new NsdServiceInfo();
            info.setServiceName(getDeviceLabel());
            info.setServiceType(SERVICE_TYPE);
            info.setPort(StreamServer.PORT);

            nsdManager = (NsdManager) getSystemService(Context.NSD_SERVICE);
            nsdListener = new NsdManager.RegistrationListener() {
                @Override
                public void onServiceRegistered(NsdServiceInfo serviceInfo) {
                    Log.i(TAG, "NSD registered: " + serviceInfo.getServiceName());
                }

                @Override
                public void onRegistrationFailed(NsdServiceInfo serviceInfo, int errorCode) {
                    Log.w(TAG, "NSD registration failed: " + errorCode);
                }

                @Override
                public void onServiceUnregistered(NsdServiceInfo serviceInfo) {
                    Log.i(TAG, "NSD unregistered");
                }

                @Override
                public void onUnregistrationFailed(NsdServiceInfo serviceInfo, int errorCode) {
                    Log.w(TAG, "NSD unregistration failed: " + errorCode);
                }
            };
            if (nsdManager != null) {
                nsdManager.registerService(info, NsdManager.PROTOCOL_DNS_SD, nsdListener);
            }
        } catch (Exception e) {
            Log.w(TAG, "Failed to register NSD service", e);
        }
    }

    private void unregisterNsdService() {
        if (nsdManager != null && nsdListener != null) {
            try {
                nsdManager.unregisterService(nsdListener);
            } catch (Exception ignored) {
            }
            nsdListener = null;
        }
        if (multicastLock != null && multicastLock.isHeld()) {
            try {
                multicastLock.release();
            } catch (Exception ignored) {
            }
            multicastLock = null;
        }
    }

    private static String getDeviceLabel() {
        String model = Build.MODEL != null ? Build.MODEL.trim() : "Android TV";
        return model.isEmpty() ? "Android TV" : model;
    }

    private static String getLocalIpAddress() {
        try {
            Enumeration<NetworkInterface> ifaces = NetworkInterface.getNetworkInterfaces();
            while (ifaces != null && ifaces.hasMoreElements()) {
                NetworkInterface iface = ifaces.nextElement();
                if (!iface.isUp() || iface.isLoopback()) continue;
                Enumeration<InetAddress> addrs = iface.getInetAddresses();
                while (addrs.hasMoreElements()) {
                    InetAddress addr = addrs.nextElement();
                    if (addr instanceof Inet4Address && !addr.isLoopbackAddress()) {
                        return addr.getHostAddress();
                    }
                }
            }
        } catch (Exception ignored) {
        }
        return "IP不明";
    }
}
