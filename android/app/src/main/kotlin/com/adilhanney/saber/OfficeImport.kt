package com.adilhanney.saber

import android.app.Activity
import android.content.res.AssetManager
import android.net.Uri
import android.os.Build
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.Executors

/** Loads the optional, pinned LibreOfficeKit runtime on the conversion thread. */
internal object OfficeImport {
    private val worker = Executors.newSingleThreadExecutor()
    private var office: Any? = null

    fun register(activity: Activity, channel: MethodChannel) {
        channel.setMethodCallHandler { call, result ->
            val bundled = BuildConfig.BUNDLED_OFFICE && Build.SUPPORTED_ABIS.contains("arm64-v8a")
            when (call.method) {
                "available" -> result.success(bundled)
                "convert" -> {
                    if (!bundled) {
                        result.error("office_unavailable", "LibreOfficeKit is not bundled", null)
                        return@setMethodCallHandler
                    }
                    val input = call.argument<String>("input")
                    val output = call.argument<String>("output")
                    if (input == null || output == null) {
                        result.error("office_conversion", "Missing conversion path", null)
                        return@setMethodCallHandler
                    }
                    worker.execute {
                        try {
                            val cache = activity.cacheDir.canonicalFile
                            val source = File(input).canonicalFile
                            val destination = File(output).canonicalFile
                            require(source.parentFile == destination.parentFile &&
                                source.path.startsWith(cache.path + File.separator) &&
                                destination.name == "document.pdf")
                            convert(activity, source, destination)
                            activity.runOnUiThread { result.success(null) }
                        } catch (failure: Exception) {
                            android.util.Log.e("OfficeImport", "Conversion failed", failure)
                            activity.runOnUiThread {
                                result.error("office_conversion", failure.cause?.message ?: failure.message, null)
                            }
                        } catch (failure: LinkageError) {
                            android.util.Log.e("OfficeImport", "Could not load LibreOfficeKit", failure)
                            activity.runOnUiThread { result.error("office_unavailable", failure.message, null) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun start(activity: Activity): Any {
        val root = File(activity.applicationInfo.dataDir)
        // The upstream bootstrap reads these files from disk, not through AssetManager.
        val stamp = File(root, "saber-office-${BuildConfig.OFFICE_RUNTIME_VERSION}")
        if (!stamp.isFile) {
            unpack(activity.assets, "unpack/program", File(root, "program"))
            unpack(activity.assets, "unpack/user", File(root, "user"))
            val fonts = File(root, "etc/fonts/fonts.conf")
            check(fonts.parentFile!!.isDirectory || fonts.parentFile!!.mkdirs())
            val definition = activity.assets.open("unpack/etc/fonts/fonts.conf")
                .bufferedReader().use { it.readText() }
            fonts.writeText(definition.replace("/data/data/org.example.libreoffice", root.path))
            stamp.createNewFile()
        }
        // These classes are provided by the matching LibreOffice source revision.
        val kit = Class.forName("org.libreoffice.kit.LibreOfficeKit")
        val putenv = kit.getMethod("putenv", String::class.java)
        putenv.invoke(null, "SAL_LOK_OPTIONS=compact_fonts")
        // LOK still initializes package registries in a conversion-only build.
        // Android's short fundamentalrc omits the desktop lounorc defaults.
        val profile = File(root, "user")
        for ((key, relativePath) in mapOf(
            "SHARED_EXTENSIONS_USER" to "extensions/shared",
            "BUNDLED_EXTENSIONS_USER" to "extensions/bundled",
            "BUNDLED_EXTENSIONS" to "extensions/bundled-packages",
            "UNO_SHARED_PACKAGES_CACHE" to "extensions/shared-packages",
            "UNO_USER_PACKAGES_CACHE" to "uno_packages/cache",
            "TMP_EXTENSIONS" to "extensions/tmp",
            "BAK_EXTENSIONS" to "extensions/bak",
        )) {
            putenv.invoke(null, "$key=${Uri.fromFile(File(profile, relativePath))}")
        }
        kit.getMethod("init", Activity::class.java).invoke(null, activity)
        val handle = checkNotNull(kit.getMethod("getLibreOfficeKitHandle").invoke(null)) {
            "Could not initialize LibreOfficeKit"
        }
        return Class.forName("org.libreoffice.kit.Office")
            .getConstructor(ByteBuffer::class.java).newInstance(handle)
    }

    private fun unpack(assets: AssetManager, path: String, target: File) {
        val children = assets.list(path).orEmpty()
        if (children.isEmpty()) {
            assets.open(path).use { input -> target.outputStream().use { input.copyTo(it) } }
        } else {
            check(target.isDirectory || target.mkdirs())
            for (name in children) unpack(assets, "$path/$name", File(target, name))
        }
    }

    private fun convert(activity: Activity, source: File, destination: File) {
        val engine = office ?: start(activity).also { office = it }
        val type = engine.javaClass
        val document = type.getMethod("documentLoad", String::class.java)
            .invoke(engine, Uri.fromFile(source).toString())
            ?: error(type.getMethod("getError").invoke(engine)?.toString() ?: "Cannot load Office document")
        val documentType = document.javaClass
        try {
            documentType.getMethod("initializeForRendering").invoke(document)
            documentType.getMethod("saveAs", String::class.java, String::class.java, String::class.java)
                .invoke(document, Uri.fromFile(destination).toString(), "pdf", "")
            check(destination.isFile && destination.length() > 0) {
                type.getMethod("getError").invoke(engine)?.toString() ?: "No PDF was generated"
            }
        } finally {
            documentType.getMethod("destroy").invoke(document)
        }
    }
}
