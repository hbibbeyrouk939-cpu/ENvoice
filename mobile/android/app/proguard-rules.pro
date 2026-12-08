# ==============================================================================
# ENvoice — R8 / ProGuard Keep Rules (2026)
# Preserves Flutter engine bridges, Jetpack Media3 Muxer, Foreground Services,
# and native Kotlin AudioSession / VideoRemux MethodChannel entry points.
# ==============================================================================

-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class com.ateliervoice.studio.** { *; }
-keep class androidx.media3.muxer.** { *; }
-keep class androidx.media3.transformer.** { *; }
-keep class androidx.media3.common.** { *; }
-keep class com.pravera.flutter_foreground_task.** { *; }
-keep class com.ryanheise.audio_session.** { *; }
-keepattributes RuntimeVisibleAnnotations,AnnotationDefault,Signature,InnerClasses,EnclosingMethod
