package com.example.bdr_wbts

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.MediaStore
import android.media.MediaPlayer
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val cameraRequest = 7801
    private var photoResult: MethodChannel.Result? = null
    private var photoFile: File? = null
    private var speechPlayer: MediaPlayer? = null
    private var speechFile: File? = null
    private var speechCompleted = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bisayaon/camera")
            .setMethodCallHandler { call, result ->
                if (call.method != "capture") {
                    result.notImplemented()
                } else if (photoResult != null) {
                    result.error("camera_busy", "Camera is already open.", null)
                } else {
                    openCamera(result)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bisayaon/audio")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "play" -> {
                            if (speechPlayer == null) {
                                val bytes = call.arguments as? ByteArray
                                    ?: throw IllegalArgumentException("Missing audio")
                                speechFile = File.createTempFile("bisayaon_speech_", ".wav", cacheDir)
                                speechFile!!.writeBytes(bytes)
                                speechPlayer = MediaPlayer().apply {
                                    setDataSource(speechFile!!.absolutePath)
                                    prepare()
                                    setOnCompletionListener { speechCompleted = true }
                                }
                            }
                            if (speechCompleted) speechPlayer?.seekTo(0)
                            speechCompleted = false
                            speechPlayer?.start()
                            result.success(null)
                        }
                        "pause" -> {
                            if (speechPlayer?.isPlaying == true) speechPlayer?.pause()
                            result.success(null)
                        }
                        "seek" -> {
                            speechPlayer?.seekTo((call.arguments as? Int ?: 0).coerceAtLeast(0))
                            speechCompleted = false
                            result.success(null)
                        }
                        "status" -> result.success(mapOf(
                            "playing" to (speechPlayer?.isPlaying == true),
                            "completed" to speechCompleted,
                            "position" to (if (speechCompleted) speechPlayer?.duration ?: 0
                                else speechPlayer?.currentPosition ?: 0),
                            "duration" to (speechPlayer?.duration ?: 0)
                        ))
                        "stop" -> {
                            clearSpeech()
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    clearSpeech()
                    result.error("playback_failed", "Audio could not be played.", null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bisayaon/scan_settings")
            .setMethodCallHandler { call, result ->
                val prefs = getSharedPreferences("bisayaon.scan_settings", MODE_PRIVATE)
                when (call.method) {
                    "read" -> result.success((call.arguments as? String)?.let { prefs.getString(it, null) })
                    "write" -> {
                        val fields = call.arguments as? Map<*, *>
                        val key = fields?.get("key") as? String
                        val value = fields?.get("value") as? String
                        if (key == null || value == null) {
                            result.error("invalid_setting", "Invalid preference.", null)
                        } else {
                            prefs.edit().putString(key, value).apply()
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun openCamera(result: MethodChannel.Result) {
        try {
            val file = File.createTempFile("bisayaon_photo_", ".jpg", cacheDir)
            val uri: Uri = FileProvider.getUriForFile(
                this, "${applicationContext.packageName}.scanfiles", file
            )
            val intent = Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
                putExtra(MediaStore.EXTRA_OUTPUT, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                clipData = android.content.ClipData.newUri(contentResolver, "Scan photo", uri)
            }
            photoFile = file
            photoResult = result
            startActivityForResult(intent, cameraRequest)
        } catch (_: ActivityNotFoundException) {
            finishPhoto("camera_unavailable", result)
        } catch (_: SecurityException) {
            finishPhoto("camera_denied", result)
        } catch (_: Exception) {
            finishPhoto("camera_unavailable", result)
        }
    }

    private fun finishPhoto(code: String?, fallback: MethodChannel.Result? = null) {
        val result = photoResult ?: fallback
        if (code != null) result?.error(code, "Camera could not be opened.", null)
        photoResult = null
        photoFile?.delete()
        photoFile = null
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != cameraRequest) return
        val result = photoResult ?: return
        try {
            if (resultCode == Activity.RESULT_CANCELED) {
                result.success(null)
            } else if (resultCode == Activity.RESULT_OK && (photoFile?.length() ?: 0L) > 0L) {
                if (photoFile!!.length() > 10L * 1024 * 1024) {
                    result.error("image_too_large", "Photo is too large.", null)
                } else {
                    result.success(photoFile!!.readBytes())
                }
            } else {
                result.error("camera_unavailable", "No photo was returned.", null)
            }
        } catch (_: SecurityException) {
            result.error("camera_denied", "Camera access was denied.", null)
        } catch (_: Exception) {
            result.error("camera_unavailable", "Photo could not be read.", null)
        } finally {
            finishPhoto(null)
        }
    }

    private fun clearSpeech() {
        speechPlayer?.release()
        speechPlayer = null
        speechCompleted = false
        speechFile?.delete()
        speechFile = null
    }

    override fun onDestroy() {
        clearSpeech()
        super.onDestroy()
    }
}
