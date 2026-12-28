package uk.retrojar.e72_app

import android.content.Intent
import android.provider.DocumentsContract
import android.view.MotionEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import uk.retrojar.card.E72Folder
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private val camera by lazy { uk.retrojar.camera.E72Camera(this) }
    private var fingers: MethodChannel? = null
    private var picking: MethodChannel.Result? = null
    override fun onResume() { super.onResume(); camera.resume() }
    override fun onPause() { camera.pause(); super.onPause() }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        fingers = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "e72/fingers")
        // The camera: told to lib/main.dart when it opens (1 back, 2 front) and closes (0); "flip" changes it at once.
        val cam = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "e72/camera")
        cam.setMethodCallHandler { call, result -> if (call.method == "flip") { camera.flip(); result.success(null) } else result.notImplemented() }
        camera.setListener { side -> runOnUiThread { cam.invokeMethod("side", side) } }
        // The memory card's folder: "pick" gives its uri with the right to use it (null: none picked), "problem" what
        // keeps the app from one (null: nothing), "only" gives back the rights to the others.
        E72Folder.init(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "e72/folder").setMethodCallHandler { call, result ->
            when (call.method) {
                "pick" -> pick(result)
                "problem" -> thread { val p = E72Folder.problem(applicationContext, call.arguments as String); runOnUiThread { result.success(p) } }
                "only" -> { E72Folder.only(this, call.arguments as String?); result.success(null) }
                else -> result.notImplemented()
            }
        }
    }

    private fun pick(result: MethodChannel.Result) {
        picking?.success(null)
        picking = result
        // (the picker opens on the phone's own storage: some phones hide that and start on the downloads)
        val i = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).putExtra(Intent.EXTRA_LOCAL_ONLY, true)
            .putExtra("android.content.extra.SHOW_ADVANCED", true)
            .putExtra(DocumentsContract.EXTRA_INITIAL_URI, DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", "primary:"))
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        try { startActivityForResult(i, PICK) } catch (e: Exception) { picking = null; result.error("pick", "This device has no folder picker.", null) }
    }

    override fun onActivityResult(code: Int, how: Int, data: Intent?) {
        super.onActivityResult(code, how, data)
        if (code != PICK) return
        val r = picking
        picking = null
        val u = if (how == RESULT_OK) data?.data else null
        if (u == null) { r?.success(null); return }
        val id = DocumentsContract.getTreeDocumentId(u)
        // (the app's own folder holds the card's image: a card cannot be in itself)
        if (id == "primary:" || id == "primary:Android" || id.startsWith("primary:Android/data")) { r?.error("pick", "This folder cannot be used: choose or make another one.", null); return }
        try { E72Folder.keep(this, u); r?.success(u.toString()) } catch (e: Exception) { r?.error("pick", "Android does not let the app use this folder: ${e.message}", null) }
    }

    private companion object { const val PICK = 0xe72 }

    // Before the first finger and after the last one no key is down: the app lets go what it still holds
    // (lib/fingers.dart).
    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        if (ev.actionMasked == MotionEvent.ACTION_DOWN) fingers?.invokeMethod("none", null)
        val r = super.dispatchTouchEvent(ev)
        if (ev.actionMasked == MotionEvent.ACTION_UP || ev.actionMasked == MotionEvent.ACTION_CANCEL) fingers?.invokeMethod("none", null)
        return r
    }
}
