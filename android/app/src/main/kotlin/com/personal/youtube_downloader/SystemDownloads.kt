package com.personal.youtube_downloader

import android.app.DownloadManager
import android.content.Context
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Environment
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Bridges Android's system DownloadManager to Dart: downloads run in the
 * background with a system notification and keep going if the app is closed.
 */
class SystemDownloads(private val context: Context) : MethodChannel.MethodCallHandler {
    private val manager = context.getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "downloadsDir" -> result.success(
                    Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS).absolutePath
                )
                "enqueue" -> result.success(enqueue(call))
                "query" -> result.success(query(call.argument<List<Number>>("ids")!!.map { it.toLong() }))
                "remove" -> {
                    val ids = call.argument<List<Number>>("ids")!!.map { it.toLong() }.toLongArray()
                    if (ids.isNotEmpty()) manager.remove(*ids)
                    result.success(null)
                }
                "scanFile" -> {
                    MediaScannerConnection.scanFile(context, arrayOf(call.argument<String>("path")), null, null)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("download_error", e.message, null)
        }
    }

    private fun enqueue(call: MethodCall): Long {
        val request = DownloadManager.Request(Uri.parse(call.argument<String>("url")))
            .setTitle(call.argument<String>("title"))
            .setDescription(call.argument<String>("description"))
            .setMimeType(call.argument<String>("mimeType"))
            .setAllowedOverMetered(true)
            .setAllowedOverRoaming(true)
        call.argument<Map<String, String>>("headers")?.forEach { (k, v) -> request.addRequestHeader(k, v) }
        val fileName = call.argument<String>("fileName")!!
        if (call.argument<Boolean>("public") == true) {
            // Final file: straight into the phone's Download folder.
            request.setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, fileName)
            request.setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
        } else {
            // Intermediate part (HD video/audio before merging): app-private folder.
            request.setDestinationInExternalFilesDir(context, Environment.DIRECTORY_DOWNLOADS, fileName)
            request.setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE)
        }
        return manager.enqueue(request)
    }

    private fun query(ids: List<Long>): List<Map<String, Any?>> {
        if (ids.isEmpty()) return emptyList()
        val out = mutableListOf<Map<String, Any?>>()
        val found = mutableSetOf<Long>()
        manager.query(DownloadManager.Query().setFilterById(*ids.toLongArray())).use { c ->
            while (c.moveToNext()) {
                val id = c.getLong(c.getColumnIndexOrThrow(DownloadManager.COLUMN_ID))
                found.add(id)
                val status = when (c.getInt(c.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS))) {
                    DownloadManager.STATUS_PENDING -> "pending"
                    DownloadManager.STATUS_RUNNING -> "running"
                    DownloadManager.STATUS_PAUSED -> "paused"
                    DownloadManager.STATUS_SUCCESSFUL -> "successful"
                    else -> "failed"
                }
                val localUri = c.getString(c.getColumnIndexOrThrow(DownloadManager.COLUMN_LOCAL_URI))
                out.add(
                    mapOf(
                        "id" to id,
                        "status" to status,
                        "downloaded" to c.getLong(c.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)),
                        "total" to c.getLong(c.getColumnIndexOrThrow(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)),
                        "reason" to c.getInt(c.getColumnIndexOrThrow(DownloadManager.COLUMN_REASON)),
                        "path" to localUri?.let { Uri.parse(it).path },
                    )
                )
            }
        }
        // Downloads removed from the system list (e.g. cancelled from the notification).
        ids.filterNot { it in found }.forEach { out.add(mapOf("id" to it, "status" to "missing")) }
        return out
    }
}
