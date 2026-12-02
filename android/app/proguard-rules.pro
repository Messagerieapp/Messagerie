
# « Ok Claude » : Vosk passe par JNA (réflexion), à ne pas renommer
-keep class com.sun.jna.** { *; }
-keep class * implements com.sun.jna.** { *; }
-keep class org.vosk.** { *; }
-dontwarn java.awt.**
