package com.adilhanney.saber

import android.net.Uri
import android.provider.DocumentsContract
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import android.os.Bundle
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import android.content.Intent.FLAG_ACTIVITY_NEW_TASK

class MainActivity: FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        OfficeImport.register(this, MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "saber/office_import"))
        EpubImport.register(this, MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "saber/epub_import"))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "saber/export_documents")
            .setMethodCallHandler { call, result ->
                if (call.method != "writeImages") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val tree = Uri.parse(call.argument<String>("tree")!!)
                val name = call.argument<String>("folder")!!
                val source = File(call.argument<String>("source")!!)
                val files = call.argument<List<String>>("files")!!
                Thread {
                    var directory: Uri? = null
                    try {
                        val parent = DocumentsContract.buildDocumentUriUsingTree(
                            tree, DocumentsContract.getTreeDocumentId(tree)
                        )
                        val output = DocumentsContract.createDocument(
                            contentResolver, parent, DocumentsContract.Document.MIME_TYPE_DIR, name
                        ) ?: error("Could not create export folder")
                        directory = output
                        for (file in files) {
                            val target = DocumentsContract.createDocument(
                                contentResolver, output, "image/png", file
                            ) ?: error("Could not create $file")
                            File(source, file).inputStream().use { input ->
                                checkNotNull(contentResolver.openOutputStream(target)) { "Could not write $file" }
                                    .use { input.copyTo(it) }
                            }
                        }
                        runOnUiThread { result.success(null) }
                    } catch (failure: Exception) {
                        directory?.let { runCatching { DocumentsContract.deleteDocument(contentResolver, it) } }
                        runOnUiThread { result.error("export_failed", failure.message, null) }
                    }
                }.start()
            }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        if (intent.getIntExtra("org.chromium.chrome.extra.TASK_ID", -1) == this.taskId) {
            this.finish()
            intent.addFlags(FLAG_ACTIVITY_NEW_TASK);
            startActivity(intent);
        }
        super.onCreate(savedInstanceState)

        WindowCompat.setDecorFitsSystemWindows(window, false)

        val windowInsetsController = WindowCompat.getInsetsController(window, window.decorView)
        windowInsetsController.isAppearanceLightNavigationBars = true
    }
}
