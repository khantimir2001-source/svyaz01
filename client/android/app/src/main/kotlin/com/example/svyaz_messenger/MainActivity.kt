package com.example.svyaz_messenger

import android.content.ClipboardManager
import android.content.Context
import android.net.Uri
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    private val channelName = "com.svyaz/clipboard"
    private val deviceChannelName = "com.svyaz/device"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            deviceChannelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getTimeZone" -> result.success(java.util.TimeZone.getDefault().id)
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "readImage" -> {
                    try {
                        result.success(readClipboardImage())
                    } catch (e: Exception) {
                        result.error("CLIPBOARD_ERROR", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun readClipboardImage(): String? {
        val clipboard =
            getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager

        if (!clipboard.hasPrimaryClip()) return null

        val clip = clipboard.primaryClip ?: return null

        for (index in 0 until clip.itemCount) {
            val uri: Uri = clip.getItemAt(index).uri ?: continue
            val mime = contentResolver.getType(uri) ?: continue

            if (!mime.startsWith("image/")) continue

            val extension = MimeTypeMap.getSingleton()
                .getExtensionFromMimeType(mime) ?: "jpg"

            val output = File(
                cacheDir,
                "svyaz_clipboard_${System.currentTimeMillis()}.$extension"
            )

            val inputStream = contentResolver.openInputStream(uri) ?: continue

            inputStream.use { input ->
                FileOutputStream(output).use { target ->
                    val buffer = ByteArray(8192)
                    var total = 0L

                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break

                        total += count
                        if (total > 40L * 1024L * 1024L) {
                            output.delete()
                            throw IllegalArgumentException(
                                "Изображение превышает 40 МБ"
                            )
                        }

                        target.write(buffer, 0, count)
                    }
                }
            }

            return output.absolutePath
        }

        return null
    }
}
