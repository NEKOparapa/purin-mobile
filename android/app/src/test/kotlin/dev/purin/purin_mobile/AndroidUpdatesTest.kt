package dev.purin.purin_mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class AndroidUpdatesTest {
    @get:Rule val temporary = TemporaryFolder()

    @Test fun onlyTheCompletedDownloadCanReachTheInstaller() {
        val cache = temporary.newFolder("cache")
        val downloads = File(cache, "updates").apply { mkdir() }
        val apk = File(downloads, "Purin-android.apk")
        val partial = File(downloads, "Purin-android.apk.part").apply { writeText("partial") }
        val outside = File(cache, "outside.apk").apply { writeText("other") }
        for (path in listOf(null, "updates/Purin-android.apk", apk.path, partial.path, File(downloads, "../" + outside.name).path)) {
            assertThrows(IllegalArgumentException::class.java) { cachedUpdateApk(cache, path) }
        }
        apk.writeText("completed")
        assertEquals(apk.canonicalFile, cachedUpdateApk(cache, apk.path))
    }
}
