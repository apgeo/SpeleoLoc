package ro.speosilex.speleoloc

import android.app.Activity
import android.os.StatFs
import android.view.WindowManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The folder Android leaves out of backups and phone-to-phone transfers,
 * the room left in it, and keeping the screen on while a download runs.
 */
class StorageBridge(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "speleoloc/storage"
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "noBackupDirectory" -> result.success(activity.noBackupFilesDir.absolutePath)
            "freeBytes" ->
                try {
                    result.success(StatFs(activity.noBackupFilesDir.path).availableBytes)
                } catch (e: IllegalArgumentException) {
                    result.success(null)
                }
            "keepScreenOn" -> {
                val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                if (call.arguments == true) {
                    activity.window.addFlags(flag)
                } else {
                    activity.window.clearFlags(flag)
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }
}
