package com.ashish.ytflow.update

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class UpdateHelperTest {
    @Test
    fun `detects update on split arm64-v8a build even when raw versionCode is lower than ABI code`() {
        // Real installed split-per-abi v1.5.0+8 arm64-v8a APK has versionCode = 2008.
        // version.json publishes raw pubspec versionCode = 9 for v1.5.1+9.
        assertTrue(
            UpdateHelper.isUpdateAvailable(
                currentVersion = "1.5.0",
                currentCode = 2008L,
                latestVersion = "1.5.1",
                remoteCode = 9L,
                validApk = true,
            )
        )
    }

    @Test
    fun `does not falsely prompt when same split ABI release is already installed`() {
        assertFalse(
            UpdateHelper.isUpdateAvailable(
                currentVersion = "1.5.1",
                currentCode = 2009L,
                latestVersion = "1.5.1",
                remoteCode = 9L,
                validApk = true,
            )
        )
        assertFalse(
            UpdateHelper.isUpdateAvailable(
                currentVersion = "1.5.1",
                currentCode = 1009L,
                latestVersion = "1.5.1",
                remoteCode = 9L,
                validApk = true,
            )
        )
    }

    @Test
    fun `detects hotfix build bump on same SemVer and rejects older remote versions`() {
        assertTrue(
            UpdateHelper.isUpdateAvailable(
                currentVersion = "1.5.1",
                currentCode = 2009L,
                latestVersion = "1.5.1",
                remoteCode = 10L,
                validApk = true,
            )
        )
        assertFalse(
            UpdateHelper.isUpdateAvailable(
                currentVersion = "1.6.0",
                currentCode = 2012L,
                latestVersion = "1.5.1",
                remoteCode = 9L,
                validApk = true,
            )
        )
    }

    @Test
    fun `handles upgraded split base codes like 5009 cleanly`() {
        // v1.5.1+5009 arm64-v8a has manifest versionCode = 7009; version.json has 5009
        assertFalse(
            UpdateHelper.isUpdateAvailable(
                currentVersion = "1.5.1",
                currentCode = 7009L,
                latestVersion = "1.5.1",
                remoteCode = 5009L,
                validApk = true,
            )
        )
        assertTrue(
            UpdateHelper.isUpdateAvailable(
                currentVersion = "1.5.1",
                currentCode = 7009L,
                latestVersion = "1.5.2",
                remoteCode = 5010L,
                validApk = true,
            )
        )
    }

    @Test
    fun `compares semantic versions with prefixes or suffixes cleanly`() {
        assertEquals(1, UpdateHelper.compareSemVer("v1.5.1", "1.5.0"))
        assertEquals(1, UpdateHelper.compareSemVer("1.10.0", "1.9.9"))
        assertEquals(0, UpdateHelper.compareSemVer("1.5.1+9", "1.5.1"))
        assertEquals(-1, UpdateHelper.compareSemVer("1.4.9", "1.5.0"))
    }
}
