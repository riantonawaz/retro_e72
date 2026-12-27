package uk.retrojar.e72_app

import android.view.MotionEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val camera by lazy { uk.retrojar.camera.E72Camera(this) }
    private var fingers: MethodChannel? = null
    override fun onResume() { super.onResume(); camera.resume() }
    override fun onPause() { camera.pause(); super.onPause() }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        fingers = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "e72/fingers")
        // The camera: told to lib/main.dart when it opens (1 back, 2 front) and closes (0); "flip" changes it at once.
        val cam = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "e72/camera")
        cam.setMethodCallHandler { call, result -> if (call.method == "flip") { camera.flip(); result.success(null) } else result.notImplemented() }
        camera.setListener { side -> runOnUiThread { cam.invokeMethod("side", side) } }
    }

    // Before the first finger and after the last one no key is down: the app lets go what it still holds
    // (lib/fingers.dart).
    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        if (ev.actionMasked == MotionEvent.ACTION_DOWN) fingers?.invokeMethod("none", null)
        val r = super.dispatchTouchEvent(ev)
        if (ev.actionMasked == MotionEvent.ACTION_UP || ev.actionMasked == MotionEvent.ACTION_CANCEL) fingers?.invokeMethod("none", null)
        return r
    }
}
