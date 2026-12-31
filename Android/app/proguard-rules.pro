# R8-Regeln für die Release-Variante (isMinifyEnabled = true).
# Eigene Bibliotheken liefern ihre Regeln meist selbst mit (OkHttp, Billing, Compose, kotlinx-coroutines).

# kotlinx.serialization: Die @Serializable-Modelle (sync/SyncTypes.kt, data/*) werden über generierte
# Serializer-Klassen angesprochen. Die Companion-Objekte und serializer()-Methoden müssen erhalten bleiben,
# sonst scheitert die (De-)Serialisierung zur Laufzeit.
-keepattributes *Annotation*, InnerClasses, Signature, EnclosingMethod
-dontnote kotlinx.serialization.**
-keepclassmembers class **$$serializer { *; }
-keepclassmembers @kotlinx.serialization.Serializable class ** {
    *** Companion;
    kotlinx.serialization.KSerializer serializer(...);
}
-if @kotlinx.serialization.Serializable class **
-keepclassmembers class <1> {
    static <1>$Companion Companion;
}

# OkHttp nutzt optional Conscrypt, BouncyCastle und OpenJSSE; sie sind nicht eingebunden.
-dontwarn org.conscrypt.**
-dontwarn org.bouncycastle.**
-dontwarn org.openjsse.**

# ML Kit erzeugt seine Bausteine über den Klassennamen aus dem Manifest. Die mitgelieferte Regel behält nur die Klassen,
# nicht ihre Konstruktoren; ohne sie liest die Release-Fassung keinen Beleg.
-keep class * implements com.google.firebase.components.ComponentRegistrar { <init>(); }

# Für lesbare Stacktraces in der Play Console (zusammen mit mapping.txt).
-keepattributes SourceFile, LineNumberTable
-renamesourcefileattribute SourceFile
