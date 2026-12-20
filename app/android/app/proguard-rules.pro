# ass-media legge per riflessione questi campi privati di MatroskaExtractor
# (AssMatroskaExtractor): senza regola R8 li rinomina e i video MKV vanno in crash.
-keepclassmembers class androidx.media3.extractor.mkv.MatroskaExtractor {
    androidx.media3.extractor.ExtractorOutput extractorOutput;
    androidx.media3.common.util.ParsableByteArray subtitleSample;
}

# flutter_secure_storage v11 e Google Tink (cifratura/KeyStore): senza queste regole R8
# può rinominare o rimuovere classi e membri usati per riflessione o serializzazione.
-keepattributes *Annotation*,Signature
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-keepclassmembers class com.it_nomads.fluttersecurestorage.ciphers.** { *; }
-keepclassmembers enum com.it_nomads.fluttersecurestorage.ciphers.* {
    public static **[] values();
    public static ** valueOf(java.lang.String);
}
-keep class com.google.crypto.tink.** { *; }
