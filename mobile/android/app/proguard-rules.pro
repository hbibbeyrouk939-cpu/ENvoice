# ==============================================================================
# ENvoice — R8 / ProGuard Keep Rules (2026)
# Preserves Flutter engine bridges, Foreground Services, and native Kotlin
# AudioSession / VideoRemux / MediaPicker MethodChannel entry points.
# ==============================================================================

-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class com.ateliervoice.studio.** { *; }
-keep class com.pravera.flutter_foreground_task.** { *; }
-keep class com.ryanheise.audio_session.** { *; }
-dontwarn com.google.android.play.core.**
-keepattributes RuntimeVisibleAnnotations,AnnotationDefault,Signature,InnerClasses,EnclosingMethod
-keep class androidx.core.content.FileProvider { *; }
