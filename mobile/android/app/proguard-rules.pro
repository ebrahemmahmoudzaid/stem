# OpenCV Java classes are called from native code (JNI); do not strip or rename them.
-keep class org.opencv.** { *; }
-dontwarn org.opencv.**
# On-device OMR engine (called through the smartgrade/omr MethodChannel).
-keep class com.smartgrade.smartgrade.omr.** { *; }
