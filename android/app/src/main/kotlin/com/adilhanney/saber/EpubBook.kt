package com.adilhanney.saber

import android.net.Uri
import android.util.Xml
import java.io.File
import java.io.InputStream
import java.net.URI
import java.security.MessageDigest
import java.util.zip.ZipFile
import org.xmlpull.v1.XmlPullParser

internal class EpubBook(file: File) : AutoCloseable {
    data class Viewport(val width: Double, val height: Double)
    data class Chapter(val path: String, val viewport: Viewport?)
    private data class Resource(val path: String, val mime: String)
    private val zip = ZipFile(file)
    val chapters: List<Chapter>
    private val media = mutableMapOf<String, String>()
    private val fontKeys = mutableMapOf<String, Pair<ByteArray, Int>>()

    init {
        try {
            chapters = parse()
        } catch (error: Exception) {
            close()
            throw error
        }
    }
    fun mediaType(path: String): String? = media[path]

    fun open(path: String): InputStream? {
        val entry = zip.getEntry(path) ?: return null
        if (entry.isDirectory) return null
        val stream = zip.getInputStream(entry)
        val (key, limit) = fontKeys[path] ?: return stream
        // EPUB obfuscation changes only the beginning of the embedded font.
        val bytes = ByteArray(limit)
        var count = 0
        try {
            while (count < limit) {
                val read = stream.read(bytes, count, limit - count)
                if (read < 0) break
                count += read
            }
        } catch (error: Exception) {
            stream.close()
            throw error
        }
        val prefix = if (count == limit) bytes else bytes.copyOf(count)
        for (i in prefix.indices) prefix[i] = (prefix[i].toInt() xor key[i % key.size].toInt()).toByte()
        return java.io.SequenceInputStream(prefix.inputStream(), stream)
    }

    private fun parse(): List<Chapter> {
        var packagePath: String? = null
        parseXml("META-INF/container.xml") {
            if (name == "rootfile" && packagePath == null) packagePath = attr("full-path")
        }
        val opf = requireNotNull(packagePath) { "EPUB has no package document" }
        val resources = mutableMapOf<String, Resource>()
        val spine = mutableListOf<Pair<String, String>>()
        var fixed = false
        var identifierId: String? = null
        var identifier: String? = null
        parseXml(opf) {
            when (name) {
                "package" -> identifierId = attr("unique-identifier")
                "identifier" -> if (identifierId != null && attr("id") == identifierId) identifier = nextText()
                "meta" -> if (attr("property") == "rendition:layout") fixed = nextText().trim() == "pre-paginated"
                "item" -> {
                    val id = requireNotNull(attr("id"))
                    val href = requireNotNull(attr("href"))
                    val mime = requireNotNull(attr("media-type"))
                    resolve(opf, href)?.let { path ->
                        resources[id] = Resource(path, mime)
                        media[path] = mime
                    }
                }
                "itemref" -> if (attr("linear") != "no") {
                    spine.add(requireNotNull(attr("idref")) to (attr("properties") ?: ""))
                }
            }
        }
        if (zip.getEntry("META-INF/encryption.xml") != null) readEncryption(identifier)
        require(spine.isNotEmpty()) { "EPUB has no readable chapters" }
        return spine.map { (id, properties) ->
            val item = requireNotNull(resources[id]) { "Missing EPUB spine resource: $id" }
            val layout = properties.split(Regex("\\s+"))
            val isFixed = when {
                "rendition:layout-pre-paginated" in layout -> true
                "rendition:layout-reflowable" in layout -> false
                else -> fixed
            }
            require(item.mime == "application/xhtml+xml" || item.mime == "text/html" ||
                item.mime == "image/svg+xml") { "Unsupported EPUB chapter: ${item.mime}" }
            Chapter(item.path, if (isFixed) viewport(item.path) else null)
        }
    }

    private fun readEncryption(identifier: String?) {
        var algorithm: String? = null
        parseXml("META-INF/encryption.xml") {
            when (name) {
                "EncryptedData" -> algorithm = null
                "EncryptionMethod" -> algorithm = attr("Algorithm")
                "CipherReference" -> {
                    val path = requireNotNull(resolve("", requireNotNull(attr("URI"))))
                    val id = requireNotNull(identifier) { "Missing obfuscated font identifier" }
                    fontKeys[path] = when (algorithm) {
                        "http://www.idpf.org/2008/embedding" -> {
                            val compact = id.replace(Regex("[ \\t\\r\\n]"), "")
                            MessageDigest.getInstance("SHA-1").digest(compact.toByteArray(Charsets.UTF_8)) to 1040
                        }
                        "http://ns.adobe.com/pdf/enc#RC" -> {
                            val hex = id.trim().removePrefix("urn:uuid:").replace("-", "")
                            require(hex.length == 32) { "Invalid Adobe font identifier" }
                            ByteArray(16) { hex.substring(it * 2, it * 2 + 2).toInt(16).toByte() } to 1024
                        }
                        else -> error("This EPUB contains DRM or unsupported encryption")
                    }
                }
            }
        }
    }

    private fun viewport(path: String): Viewport {
        var size: Viewport? = null
        parseXml(path) {
            if (size == null && name == "meta" && attr("name").equals("viewport", true)) {
                val values = Regex("(width|height)\\s*=\\s*([0-9.]+)", RegexOption.IGNORE_CASE)
                    .findAll(attr("content").orEmpty())
                    .associate { it.groupValues[1].lowercase() to it.groupValues[2].toDoubleOrNull() }
                val width = values["width"]
                val height = values["height"]
                if (width != null && height != null) size = Viewport(width, height)
            } else if (size == null && depth == 1 && name == "svg") {
                val viewBox = attr("viewBox")?.trim()?.split(Regex("[ ,]+"))
                val width = attr("width")?.removeSuffix("px")?.toDoubleOrNull() ?: viewBox?.getOrNull(2)?.toDoubleOrNull()
                val height = attr("height")?.removeSuffix("px")?.toDoubleOrNull() ?: viewBox?.getOrNull(3)?.toDoubleOrNull()
                if (width != null && height != null) size = Viewport(width, height)
            }
        }
        return requireNotNull(size).also {
            require(it.width in 1.0..20000.0 && it.height in 1.0..20000.0) { "Invalid EPUB viewport" }
        }
    }

    private fun parseXml(path: String, handle: XmlPullParser.() -> Unit) {
        requireNotNull(open(path)) { "Missing EPUB resource: $path" }.use { stream ->
            val parser = Xml.newPullParser()
            parser.setFeature(XmlPullParser.FEATURE_PROCESS_NAMESPACES, true)
            parser.setInput(stream, null)
            while (parser.next() != XmlPullParser.END_DOCUMENT) {
                if (parser.eventType == XmlPullParser.START_TAG) parser.handle()
            }
        }
    }

    private fun XmlPullParser.attr(name: String): String? = getAttributeValue(null, name)

    private fun resolve(base: String, href: String): String? {
        val uri = URI(href)
        if (uri.isAbsolute || uri.rawAuthority != null) return null
        val path = Uri.decode(uri.rawPath)
        val segments = mutableListOf<String>()
        for (segment in ((if (path.startsWith('/')) "" else base.substringBeforeLast('/', "")) + "/" + path).split('/')) {
            when (segment) {
                "", "." -> Unit
                ".." -> if (segments.isEmpty()) return null else segments.removeAt(segments.lastIndex)
                else -> segments.add(segment)
            }
        }
        return segments.joinToString("/")
    }

    override fun close() = zip.close()
}
