# OpenCV Java classes are called from native code (JNI); do not strip or rename them.
-keep class org.opencv.** { *; }
-dontwarn org.opencv.**
-keepclasseswithmembernames class * {
    native <methods>;
}

# On-device OMR engine (called through the smartgrade/omr MethodChannel).
-keep class com.smartgrade.smartgrade.omr.** { *; }

# flutter_secure_storage v11 + Google Tink crypto
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-dontwarn com.it_nomads.fluttersecurestorage.**
-keep class com.google.crypto.tink.** { *; }
-dontwarn com.google.crypto.tink.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**
-dontwarn javax.annotation.concurrent.**
