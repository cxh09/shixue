# Flutter / 插件通用 keep 规则
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class com.cxh09.shixue.** { *; }

# 忽略非致命警告
-dontwarn io.flutter.embedding.**

# ML Kit 条码识别（mobile_scanner / 扫一扫从相册识别）
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.** { *; }
-dontwarn com.google.mlkit.**
-dontwarn com.google.android.gms.**

# Kotlin 协程与元数据
-keepattributes *Annotation*, InnerClasses, Signature, EnclosingMethod
-dontwarn kotlinx.coroutines.**
-dontwarn org.jetbrains.annotations.**

# 文档预览（flutter_preview_file -> pdfbox / poi）引用的可选桌面端类
-dontwarn com.gemalto.jp2.**
-dontwarn java.awt.**
-dontwarn javax.xml.bind.**
-dontwarn org.apache.poi.**
-dontwarn com.tom_roush.**
