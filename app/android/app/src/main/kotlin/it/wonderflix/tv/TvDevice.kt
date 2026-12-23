package it.wonderflix.tv

import android.os.Build

/** TV non Amazon: le correzioni per i loro difetti non toccano i Fire TV, su cui l'app è provata. */
object TvDevice {
    // Chiamato anche dalla correzione della tastiera in build.gradle.kts (FlutterTextEditorFix).
    @JvmStatic
    fun isNonAmazonTv(): Boolean =
        BuildConfig.IS_TV && !Build.MANUFACTURER.equals("Amazon", ignoreCase = true)
}
