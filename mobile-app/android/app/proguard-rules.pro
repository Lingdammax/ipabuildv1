# ChuniMate R8 / ProGuard keep rules

# Keep Flutter embedding & engine bridge classes
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }

# Keep ChuniMate Android entrypoints
-keep class com.chuniport.chuniport_mobile.** { *; }

# Keep JNI / dart:ffi native entrypoints & callbacks
-keepclasseswithmembernames,includedescriptorclasses class * {
    native <methods>;
}

# Keep audioplayers plugin & Android media backend classes
-keep class xyz.luan.audioplayers.** { *; }
-keep class androidx.media.** { *; }
-keep class androidx.media3.** { *; }
-keep class android.media.** { *; }

# Keep path_provider plugin classes
-keep class io.flutter.plugins.pathprovider.** { *; }

# Avoid false-positive R8 warnings on optional platform APIs
-dontwarn io.flutter.**
-dontwarn xyz.luan.audioplayers.**
-dontwarn androidx.media3.**
-dontwarn java.lang.invoke.**
