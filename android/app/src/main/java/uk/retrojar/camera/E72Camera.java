package uk.retrojar.camera;

import android.Manifest;
import android.app.Activity;
import android.content.pm.PackageManager;
import android.graphics.ImageFormat;
import android.graphics.SurfaceTexture;
import android.hardware.Camera;
import android.media.AudioFormat;
import android.media.AudioRecord;
import android.media.MediaRecorder;
import android.os.Build;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.SystemClock;
import android.util.Log;

// The guest's sensors control the host's camera: when the E72 streams from its main camera this opens the back one,
// from its front camera the front one. Frames go to the machine upright and at most 640 x 480 (larger while it takes a
// picture); the machine cuts them to the shape the E72 asks for. No Android preview is drawn. While the E72 records,
// the microphone's sound goes to it too.
// Everything here runs on a thread of its own: opening a camera takes a few hundred ms, which the keys must not wait
// for. The E72 needs 1.4 s to change cameras; the host's change starts as soon as the new sensor gets its power, and a
// camera no longer asked for stays open for LINGER, so both changes go on at the same time.
@SuppressWarnings("deprecation")
public final class E72Camera {
    static { System.loadLibrary("e72hw"); }
    private static native int wanted();                  // the camera asked for, and the microphone
    private static native void submit(byte[] nv21, int width, int height, int rotation, boolean full);
    private static native void discard();
    private static native void sound(short[] pcm, int n);

    /** Told (on the camera's thread) which host camera the E72 sees: 0 none, 1 back, 2 front. */
    public interface Listener { void camera(int side); }

    private static final int LINGER = 2500;             // ms
    private final Activity activity;
    private final HandlerThread thread = new HandlerThread("e72-camera");
    private final Handler handler;
    private Camera camera;
    private SurfaceTexture surface;
    private int side;                                   // of the one open: 1 back, 2 front, 0 none
    private int asked = -1, told, guest;                // permissions asked for; the listener's last; the guest's camera
    private boolean flip;                               // the other host camera than the guest's sensor asks for
    private long retryAfter, lastWanted;
    private volatile boolean full, mic;
    private Thread micThread;
    private volatile Listener listener;

    public E72Camera(Activity activity) {
        this.activity = activity;
        thread.start();
        handler = new Handler(thread.getLooper());
    }
    public void setListener(Listener l) { listener = l; handler.post(() -> { told = -1; }); }
    public void resume() { handler.removeCallbacks(poll); handler.post(poll); }
    public void pause() { handler.removeCallbacks(poll); handler.post(this::close); mic = false; }
    /** The other host camera at once, whichever sensor the E72 uses (until the E72 changes its own). */
    public void flip() { handler.post(() -> { if (side != 0) { flip = !flip; retryAfter = 0; run(); } }); }

    private boolean granted(String p) { return activity.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED; }

    private final Runnable poll = new Runnable() {
        public void run() {
            E72Camera.this.run();
            handler.postDelayed(this, camera != null ? 30 : 100);
        }
    };

    private void run() {
        int w = wanted(), want = w & 3;
        long now = SystemClock.uptimeMillis();
        full = (w & 8) != 0;
        sound((w & 16) != 0);
        if (want != 0 && (w & 4) == 0) lastWanted = now;
        // A sensor with only its power on counts when a camera is open already: the phone also tries both at its start.
        if ((w & 4) != 0 && camera == null) want = 0;
        if (want == 0) {
            if (camera != null && now - lastWanted > LINGER) close();
            if (camera == null) { flip = false; guest = 0; if (!granted(Manifest.permission.CAMERA)) asked = -1; }
        } else {
            if (guest != 0 && want != guest) flip = false;      // the E72 changed cameras itself
            guest = want;
            int s = flip ? 3 - want : want;
            if (camera != null && side != s) close();
            boolean may = granted(Manifest.permission.CAMERA);
            // Both at once: a question in the middle of a video would stop it. The sound alone is asked for only once.
            if (camera == null && asked < 0 && (!may || !granted(Manifest.permission.RECORD_AUDIO))) {
                asked = 1;
                activity.runOnUiThread(() -> activity.requestPermissions(
                        new String[]{Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO}, 720));
            } else if (camera == null && may && now >= retryAfter) {
                try { open(s); }
                catch (Exception ex) {
                    Log.w("E72Camera", "Camera preview unavailable", ex);
                    close();
                    retryAfter = now + 1500;
                }
            }
        }
        Listener l = listener;
        if (l != null && told != side) { told = side; l.camera(side); }
    }

    private void open(int s) throws java.io.IOException {
        long t0 = SystemClock.uptimeMillis();
        int face = s == 2 ? Camera.CameraInfo.CAMERA_FACING_FRONT : Camera.CameraInfo.CAMERA_FACING_BACK;
        Camera.CameraInfo info = new Camera.CameraInfo();
        int id = -1;
        for (int k = 0; k < Camera.getNumberOfCameras() && id < 0; k++) {
            Camera.getCameraInfo(k, info);
            if (info.facing == face) id = k;
        }
        if (id < 0) {                                           // a host with one camera: that one for both
            if (Camera.getNumberOfCameras() == 0) throw new IllegalStateException("No camera");
            id = 0;
            Camera.getCameraInfo(0, info);
        }
        // How far the frames turn clockwise to stand upright on the screen as it is held (the front camera's frames
        // are not mirrored: the E72 gets what its own front camera would see).
        int degrees = 90 * activity.getWindowManager().getDefaultDisplay().getRotation();
        final int rotation = info.facing == Camera.CameraInfo.CAMERA_FACING_FRONT
                ? (info.orientation + degrees) % 360 : (info.orientation - degrees + 360) % 360;
        camera = Camera.open(id);
        side = s;
        Camera.Parameters p = camera.getParameters();
        Camera.Size best = null;
        long cost = Long.MAX_VALUE;
        for (Camera.Size z : p.getSupportedPreviewSizes()) {   // the largest up to 1600 x 1200, 4:3 first (the E72's shape)
            if (((z.width | z.height) & 1) != 0) continue;
            long area = (long) z.width * z.height, score = area <= 1600 * 1200 ? 1600 * 1200 - area : area;
            if (z.width * 3 != z.height * 4) score += 100000000;
            if (score < cost) { cost = score; best = z; }
        }
        if (best == null) throw new IllegalStateException("No even preview size");
        p.setPreviewFormat(ImageFormat.NV21);
        p.setPreviewSize(best.width, best.height);
        java.util.List<String> focus = p.getSupportedFocusModes();
        for (String m : new String[]{Camera.Parameters.FOCUS_MODE_CONTINUOUS_VIDEO, Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE})
            if (focus != null && focus.contains(m)) { p.setFocusMode(m); break; }
        camera.setParameters(p);
        final Camera.Size size = camera.getParameters().getPreviewSize();
        final Camera mine = camera;
        final boolean[] first = {true};
        surface = Build.VERSION.SDK_INT >= 26 ? new SurfaceTexture(false) : new SurfaceTexture(0);
        camera.setPreviewTexture(surface);
        camera.setErrorCallback((error, dev) -> {
            if (dev == camera) { close(); retryAfter = SystemClock.uptimeMillis() + 1500; }
        });
        camera.setPreviewCallbackWithBuffer((data, dev) -> {
            if (mine == camera && data != null) {
                submit(data, size.width, size.height, rotation, full);
                if (first[0]) { first[0] = false; Log.i("E72Camera", "camera " + s + ": first frame " + (SystemClock.uptimeMillis() - t0) + " ms after opening, " + size.width + "x" + size.height); }
                dev.addCallbackBuffer(data);
            }
        });
        for (int k = 0; k < 2; k++) camera.addCallbackBuffer(new byte[size.width * size.height * 3 / 2]);
        camera.startPreview();
    }

    private void close() {
        if (camera != null) {
            camera.setPreviewCallbackWithBuffer(null);
            camera.release();
            camera = null;
        }
        side = 0;
        if (surface != null) { surface.release(); surface = null; }
        discard();
    }

    private void sound(boolean on) {
        if (!on) { mic = false; return; }
        if (micThread != null && micThread.isAlive()) { mic = true; return; }
        if (!granted(Manifest.permission.RECORD_AUDIO)) return;
        mic = true;
        micThread = new Thread(() -> {
            AudioRecord r = null;
            try {
                int size = Math.max(AudioRecord.getMinBufferSize(48000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT), 9600);
                r = new AudioRecord(MediaRecorder.AudioSource.CAMCORDER, 48000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, size);
                r.startRecording();
                short[] b = new short[480];
                long off = 0;
                while (off == 0 || SystemClock.uptimeMillis() - off < 1000) {    // (the E72 stops between two answers for a moment)
                    int n = r.read(b, 0, b.length);
                    if (n <= 0) break;
                    sound(b, n);
                    if (mic) off = 0; else if (off == 0) off = SystemClock.uptimeMillis();
                }
            } catch (Exception ex) { Log.w("E72Camera", "Microphone unavailable", ex); }
            finally { if (r != null) r.release(); }
        }, "e72-mic");
        micThread.start();
    }
}
