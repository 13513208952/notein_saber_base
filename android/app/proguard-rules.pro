-dontwarn javax.lang.model.element.Modifier

# LibreOfficeKit looks up private handle fields and callbacks through JNI.
-keep class org.libreoffice.kit.** { *; }
