package com.kuberai.mobile.dev

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.text.PDFTextStripper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

class SummaryProvider : FileProvider()

class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null
    private val pickRequest = 6231
    private val exportRequest = 6232
    private var exportCsv: String? = null
    private var backupFile: File? = null
    private val backupPickRequest = 6233
    private val installRequest = 6234

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "kuberai/reminders")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "sync" -> {
                            Reminders.sync(this, call.arguments as Map<*, *>)
                            result.success(null)
                        }
                        "reset" -> {
                            Reminders.reset(this)
                            result.success(null)
                        }
                        "status", "enable", "disable", "settings" ->
                            result.success(Reminders.configure(this, call.method))
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("reminder", "Unable to update reminders", null)
                }
            }
        MethodChannel(engine.dartExecutor.binaryMessenger, "kuberai/documents")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "shareSummary" -> shareSummary(call.arguments, result)
                    "clearBackup" -> background(result) {
                        File(cacheDir, "backup-import.kuber").delete()
                    }
                    "pickBackup", "saveBackup" -> {
                        if (pending != null) {
                            result.error("busy", "Picker already open", null)
                        } else {
                            try {
                                val save = call.method == "saveBackup"
                                if (save) {
                                    val file = File(call.arguments as String).canonicalFile
                                    require(file.path.startsWith(cacheDir.canonicalPath + File.separator))
                                    require(file.length() <= 100L * 1024 * 1024)
                                    backupFile = file
                                }
                                val intent = Intent(if (save) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = if (save) "application/octet-stream" else "*/*"
                                    putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                                    if (save) putExtra(Intent.EXTRA_TITLE, "Kuber-backup.kuber")
                                }
                                pending = result
                                startActivityForResult(intent, if (save) exportRequest else backupPickRequest)
                            } catch (_: Exception) {
                                pending = null
                                backupFile = null
                                result.error("backup", "Cannot open backup picker", null)
                            }
                        }
                    }
                    "viewCsv" -> {
                        val uri = android.net.Uri.parse(call.arguments as String)
                        if (uri.scheme != "content") {
                            result.error("invalid", "Invalid document", null)
                            return@setMethodCallHandler
                        }
                        val view = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "text/csv")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        try {
                            startActivity(view)
                            result.success(null)
                        } catch (_: android.content.ActivityNotFoundException) {
                            result.error("no_viewer", "No CSV viewer", null)
                        } catch (_: SecurityException) {
                            result.error("access", "Cannot open this document", null)
                        }
                    }
                    "saveCsv" -> {
                        if (pending != null) {
                            result.error("busy", "Picker already open", null)
                        } else {
                            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "text/csv"
                                putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                                putExtra(Intent.EXTRA_TITLE, "Kuber-ledger.csv")
                            }
                            try {
                                exportCsv = call.arguments as String
                                pending = result
                                startActivityForResult(intent, exportRequest)
                            } catch (_: Exception) {
                                pending = null
                                exportCsv = null
                                result.error("export", "Cannot choose a file", null)
                            }
                        }
                    }
                    "pick" -> {
                        if (pending != null) {
                            result.error("busy", "Picker already open", null)
                        } else {
                            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = if (call.arguments == "pdf") "application/pdf" else "image/*"
                                putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                            }
                            try {
                                pending = result
                                startActivityForResult(intent, pickRequest)
                            } catch (e: Exception) {
                                pending = null
                                result.error("picker", "No local picker available", null)
                            }
                        }
                    }
                    "pages" -> background(result) {
                        PDFBoxResourceLoader.init(applicationContext)
                        val file = File(call.arguments as String)
                        // Keep page order even if extraction fails on one page.
                        val count = renderer(file) { it.pageCount }
                        require(count in 1..100)
                        try {
                            PDDocument.load(file).use { doc ->
                                val stripper = PDFTextStripper()
                                (1..count).map { index ->
                                    stripper.startPage = index
                                    stripper.endPage = index
                                    try { stripper.getText(doc) } catch (_: Exception) { "" }
                                }
                            }
                        } catch (_: Exception) {
                            List(count) { "" }
                        }
                    }
                    "render" -> background(result) {
                        val file = File(call.argument<String>("path")!!)
                        val index = call.argument<Int>("page")!!
                        renderer(file) { pdf ->
                            pdf.openPage(index).use { page ->
                                val scale = 2200.0 / max(page.width, page.height)
                                val bitmap = Bitmap.createBitmap(
                                    max(1, (page.width * scale).roundToInt()),
                                    max(1, (page.height * scale).roundToInt()),
                                    Bitmap.Config.ARGB_8888
                                )
                                try {
                                    bitmap.eraseColor(Color.WHITE)
                                    page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                    val out = File(importDir(), "page.png")
                                    out.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
                                    out.path
                                } finally {
                                    bitmap.recycle()
                                }
                            }
                        }
                    }
                    "clear" -> background(result) { importDir().deleteRecursively() }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(engine.dartExecutor.binaryMessenger, "kuberai/apkInstaller")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasInstallPermission" -> {
                        val hasPermission = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            packageManager.canRequestPackageInstalls()
                        } else {
                            true
                        }
                        result.success(hasPermission)
                    }
                    "requestInstallPermission" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            if (!packageManager.canRequestPackageInstalls()) {
                                val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
                                    data = Uri.parse("package:$packageName")
                                }
                                startActivityForResult(intent, installRequest)
                                pending = result
                            } else {
                                result.success(true)
                            }
                        } else {
                            result.success(true)
                        }
                    }
                    "installApk" -> {
                        val apkPath = call.argument<String>("apkPath")
                        if (apkPath == null) {
                            result.error("invalid", "APK path is required", null)
                            return@setMethodCallHandler
                        }
                        val apkFile = File(apkPath)
                        if (!apkFile.exists()) {
                            result.error("not_found", "APK file not found", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val apkUri = FileProvider.getUriForFile(
                                this,
                                "$packageName.fileprovider",
                                apkFile
                            )
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(apkUri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("install_failed", "Failed to install APK: ${e.message}", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun importDir() = File(cacheDir, "receipt-import").apply { mkdirs() }

    private fun <T> renderer(file: File, read: (PdfRenderer) -> T): T {
        val fd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        val pdf = try { PdfRenderer(fd) } catch (e: Exception) {
            fd.close()
            throw e
        }
        return pdf.use(read)
    }

    private fun shareSummary(payload: Any?, result: MethodChannel.Result) {
        worker.execute {
            val send = Intent(Intent.ACTION_SEND)
            try {
                when (payload) {
                    is String -> {
                        send.type = "text/plain"
                        send.putExtra(Intent.EXTRA_TEXT, payload)
                    }
                    is ByteArray -> {
                        val dir = File(cacheDir, "summaries")
                        dir.mkdirs()
                        val cutoff = System.currentTimeMillis() - 86_400_000L
                        dir.listFiles()?.filter { it.lastModified() < cutoff }?.forEach { it.delete() }
                        val file = File.createTempFile("Kuber-", ".png", dir)
                        file.writeBytes(payload)
                        val uri = FileProvider.getUriForFile(this, "$packageName.summaries", file)
                        send.type = "image/png"
                        send.putExtra(Intent.EXTRA_STREAM, uri)
                        send.clipData = ClipData.newUri(contentResolver, "Spending summary", uri)
                        send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    else -> error("Invalid summary")
                }
            } catch (e: Exception) {
                runOnUiThread { result.error("share", "Cannot prepare summary", null) }
                return@execute
            }
            runOnUiThread {
                try {
                    startActivity(Intent.createChooser(send, "Share spending summary"))
                    result.success(null)
                } catch (e: Exception) {
                    result.error("share", "Cannot open share sheet", null)
                }
            }
        }
    }

    private fun background(result: MethodChannel.Result, work: () -> Any) {
        worker.execute {
            try {
                val value = work()
                runOnUiThread { result.success(value) }
            } catch (e: Exception) {
                runOnUiThread { result.error("document", "Cannot read this document", null) }
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == installRequest) {
            val result = pending ?: return
            pending = null
            val hasPermission = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                packageManager.canRequestPackageInstalls()
            } else {
                true
            }
            result.success(hasPermission)
            return
        }
        if (requestCode == exportRequest) {
            val result = pending ?: return
            val csv = exportCsv
            val backup = backupFile
            backupFile = null
            pending = null
            exportCsv = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null || (csv == null && backup == null)) {
                result.success(null)
                return
            }
            background(result) {
                requireNotNull(contentResolver.openOutputStream(uri, "wt")).use {
                    if (backup != null) backup.inputStream().use { input -> input.copyTo(it) }
                    else it.write(csv!!.toByteArray(Charsets.UTF_8))
                }
                uri.toString()
            }
            return
        }
        if (requestCode == backupPickRequest) {
            val result = pending ?: return
            pending = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                result.success(null)
                return
            }
            background(result) {
                val file = File(cacheDir, "backup-import.kuber")
                try {
                    requireNotNull(contentResolver.openInputStream(uri)).use { input ->
                        file.outputStream().use { output ->
                            val buffer = ByteArray(65536)
                            var total = 0L
                            while (true) {
                                val size = input.read(buffer)
                                if (size < 0) break
                                total += size
                                require(total <= 100L * 1024 * 1024)
                                output.write(buffer, 0, size)
                            }
                        }
                    }
                    file.path
                } catch (e: Exception) {
                    file.delete()
                    throw e
                }
            }
            return
        }
        if (requestCode != pickRequest) return
        val result = pending ?: return
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        background(result) {
            val file = File(importDir(), "picked")
            requireNotNull(contentResolver.openInputStream(uri)).use { input ->
                file.outputStream().use { output ->
                    val buffer = ByteArray(65536)
                    var total = 0
                    while (true) {
                        val size = input.read(buffer)
                        if (size < 0) break
                        total += size
                        require(total <= 50 * 1024 * 1024)
                        output.write(buffer, 0, size)
                    }
                }
            }
            file.path
        }
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }
}
