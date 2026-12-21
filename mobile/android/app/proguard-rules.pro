# Proguard rules for ML Kit Text Recognition
# These classes are referenced by google_mlkit_text_recognition but may not be present
# if only specific language packages are used.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

# General ML Kit keep rules
-keep class com.google.mlkit.** { *; }
-keep interface com.google.mlkit.** { *; }

# Google Play Integrity keep rules
-keep class com.google.android.play.core.integrity.** { *; }
-keep interface com.google.android.play.core.integrity.** { *; }

# NFC / eID MRTD (dmrtd / jmrtd / scuba) keep rules
-keep class org.jmrtd.** { *; }
-keep class net.sf.scuba.** { *; }
-dontwarn org.bouncycastle.**

# Firebase Cloud Messaging keep rules
-keep class com.google.firebase.messaging.** { *; }
