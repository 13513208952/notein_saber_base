package com.adilhanney.saber

import android.app.Activity
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.print.PdfConvert
import android.print.PrintAttributes
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import kotlin.math.roundToInt

internal object EpubImport {
    private const val host = "epub.saber.invalid"
    private val worker = Executors.newSingleThreadExecutor()

    fun register(activity: Activity, channel: MethodChannel) {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "convert") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val path = call.argument<String>("input")
            if (path == null) {
                result.error("epub_import", "Missing EPUB input", null)
                return@setMethodCallHandler
            }
            worker.execute {
                try {
                    val input = File(path).canonicalFile
                    val cache = activity.cacheDir.canonicalFile
                    require(input.name == "document.epub" && input.parentFile?.parentFile == cache)
                    val book = EpubBook(input)
                    activity.runOnUiThread {
                        try {
                            Render(activity, input.parentFile!!, book, result).next()
                        } catch (error: Exception) {
                            book.close()
                            result.error("epub_import", error.message, null)
                        }
                    }
                } catch (error: Exception) {
                    activity.runOnUiThread { result.error("epub_import", error.message, null) }
                }
            }
        }
    }

    private class Render(
        private val activity: Activity,
        private val directory: File,
        private val book: EpubBook,
        private val result: MethodChannel.Result,
    ) {
        private val view = WebView(activity)
        private val output = mutableListOf<String>()
        private var index = 0
        private var finished = false
        private var printing = false
        private var expectedUrl = ""
        private val timeout = Runnable { finish("EPUB page rendering timed out") }
        private val handler = android.os.Handler(android.os.Looper.getMainLooper())

        init {
            view.settings.apply {
                javaScriptEnabled = false
                allowFileAccess = false
                allowContentAccess = false
                domStorageEnabled = false
                textZoom = 100
            }
            view.webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true

                override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse {
                    val uri = request.url
                    val path = uri.path?.removePrefix("/")
                    if (uri.scheme != "https" || uri.host != host || path == null || request.method != "GET") {
                        return missing()
                    }
                    val stream = try { book.open(path) } catch (_: Exception) { null } ?: return missing()
                    val mime = book.mediaType(path) ?: when (path.substringAfterLast('.').lowercase()) {
                        "css" -> "text/css"
                        "woff" -> "font/woff"
                        "woff2" -> "font/woff2"
                        "ttf" -> "font/ttf"
                        "otf" -> "font/otf"
                        else -> "application/octet-stream"
                    }
                    return WebResourceResponse(mime, null, 200, "OK", mapOf(
                        "Content-Security-Policy" to "default-src 'none'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; font-src 'self' data:; media-src 'self' data:",
                        "Cache-Control" to "no-store",
                    ), stream)
                }

                override fun onPageFinished(view: WebView, url: String) {
                    if (finished || printing || url != expectedUrl) return
                    printing = true
                    printChapter(book.chapters[index])
                }

                override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) {
                    if (request.isForMainFrame) finish("Cannot open EPUB chapter")
                }

                override fun onReceivedError(view: WebView, request: WebResourceRequest, error: android.webkit.WebResourceError) {
                    if (request.isForMainFrame) finish(error.description.toString())
                }

                override fun onRenderProcessGone(view: WebView, detail: android.webkit.RenderProcessGoneDetail): Boolean {
                    finish("EPUB renderer stopped")
                    return true
                }
            }
        }

        fun next() {
            if (finished) return
            if (index == book.chapters.size) {
                finish(null)
                return
            }
            val chapter = book.chapters[index]
            printing = false
            expectedUrl = "https://$host/${Uri.encode(chapter.path, "/")}"
            handler.postDelayed(timeout, 90_000)
            view.loadUrl(expectedUrl)
        }

        private fun printChapter(chapter: EpubBook.Chapter) {
            try {
                val viewport = chapter.viewport
                val size = if (viewport == null) PrintAttributes.MediaSize.ISO_A4 else
                    PrintAttributes.MediaSize("epub", "EPUB page",
                        (viewport.width * 1000 / 96).roundToInt(), (viewport.height * 1000 / 96).roundToInt())
                val margins = if (viewport == null) PrintAttributes.Margins(300, 300, 300, 300)
                    else PrintAttributes.Margins.NO_MARGINS
                val attributes = PrintAttributes.Builder().setMediaSize(size).setMinMargins(margins)
                    .setResolution(PrintAttributes.Resolution("epub", "EPUB", 72, 72))
                    .setColorMode(PrintAttributes.COLOR_MODE_COLOR).build()
                val adapter = view.createPrintDocumentAdapter("EPUB")
                adapter.onStart()
                PdfConvert.print(activity, adapter, attributes, object : PdfConvert.Result {
                    override fun onSuccess(file: File) {
                        if (finished) return
                        try {
                            if (viewport != null) {
                                val descriptor = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
                                PdfRenderer(descriptor).use { renderer ->
                                    check(renderer.pageCount == 1) { "Fixed-layout EPUB page did not fit its viewport" }
                                }
                            }
                            val target = File(directory, "chapter-$index.pdf")
                            check(file.renameTo(target)) { "Cannot save rendered EPUB page" }
                            output.add(target.path)
                            handler.removeCallbacks(timeout)
                            index++
                            handler.post { next() }
                        } catch (error: Exception) {
                            finish(error.message ?: "Cannot write EPUB PDF")
                        } finally {
                            adapter.onFinish()
                        }
                    }

                    override fun onError(message: String?) {
                        if (!finished) {
                            adapter.onFinish()
                            finish(message ?: "Cannot render EPUB page")
                        }
                    }
                })
            } catch (error: Exception) {
                finish(error.message ?: "Cannot render EPUB page")
            }
        }

        private fun finish(error: String?) {
            if (finished) return
            finished = true
            handler.removeCallbacks(timeout)
            view.destroy()
            book.close()
            if (error == null) result.success(output) else result.error("epub_import", error, null)
        }
    }

    private fun missing() = WebResourceResponse("text/plain", "UTF-8", 404, "Not Found", emptyMap(), null)
}
