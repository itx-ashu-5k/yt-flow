package com.ashish.ytflow.extractor

import com.ashish.ytflow.media.MediaStorageHelper
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class SocialMediaExtractorTest {
    @Test
    fun `detects instagram and facebook platforms across supported url shapes`() {
        assertEquals(
            "instagram",
            SocialMediaExtractor.detectPlatform("https://www.instagram.com/reel/C8xYzAbCdEf/"),
        )
        assertEquals(
            "instagram",
            SocialMediaExtractor.detectPlatform("https://instagr.am/p/C8xYzAbCdEf"),
        )
        assertEquals(
            "facebook",
            SocialMediaExtractor.detectPlatform("https://fb.watch/xYz123AbC/"),
        )
        assertEquals(
            "facebook",
            SocialMediaExtractor.detectPlatform("https://www.facebook.com/share/r/12345abc/"),
        )
        assertNull(SocialMediaExtractor.detectPlatform("https://www.youtube.com/watch?v=dQw4w9WgXcQ"))
    }

    @Test
    fun `blocks private ip and cleartext redirects`() {
        assertTrue(SocialMediaExtractor.isPrivateOrLocalHost("127.0.0.1"))
        assertTrue(SocialMediaExtractor.isPrivateOrLocalHost("192.168.1.5"))
        assertTrue(SocialMediaExtractor.isPrivateOrLocalHost("10.0.0.1"))
        assertTrue(SocialMediaExtractor.isPrivateOrLocalHost("169.254.169.254"))
        assertFalse(SocialMediaExtractor.isSafePublicHttpsUrl("http://instagram.com/reel/abc"))
        assertFalse(SocialMediaExtractor.isSafePublicHttpsUrl("https://127.0.0.1/test"))

        val evilRedirect = "https://l.facebook.com/l.php?u=http%3A%2F%2F127.0.0.1%2Fadmin"
        assertEquals(evilRedirect, SocialMediaExtractor.unwrapSocialRedirectUrl(evilRedirect))

        val safeRedirect = "https://l.facebook.com/l.php?u=https%3A%2F%2Fwww.facebook.com%2Freel%2F99887766"
        assertEquals(
            "https://www.facebook.com/reel/99887766",
            SocialMediaExtractor.unwrapSocialRedirectUrl(safeRedirect),
        )
    }

    @Test
    fun `extracts instagram shortcodes and recognizes stories`() {
        assertEquals(
            "D12345_abc",
            SocialMediaExtractor.extractInstagramShortcode("https://www.instagram.com/reel/D12345_abc/?igsh=xyz"),
        )
        assertEquals(
            "P98765_xyz",
            SocialMediaExtractor.extractInstagramShortcode("https://www.instagram.com/creator_name/p/P98765_xyz/"),
        )
        assertEquals(
            "M112233",
            SocialMediaExtractor.extractInstagramShortcode("https://instagr.am/p/M112233"),
        )
        assertTrue(SocialMediaExtractor.isInstagramStoryUrl("https://www.instagram.com/stories/user/123456/"))
    }

    @Test
    fun `parses instagram graphql reel and mixed carousel cleanly`() {
        val reelJson = """
        {
          "data": {
            "xdt_shortcode_media": {
              "shortcode": "ReelABC1",
              "is_video": true,
              "product_type": "clips",
              "video_duration": 22.4,
              "dimensions": {"width": 1080, "height": 1920},
              "video_url": "https:\/\/scontent.cdninstagram.com\/v\/reel.mp4?oh=1",
              "display_resources": [
                {"src": "https:\/\/scontent.cdninstagram.com\/v\/thumb_640.jpg", "config_width": 640, "config_height": 640},
                {"src": "https:\/\/scontent.cdninstagram.com\/v\/thumb_1080.jpg", "config_width": 1080, "config_height": 1920}
              ],
              "owner": {"username": "techcreator"},
              "edge_media_to_caption": {"edges": [{"node": {"text": "Cool Android Tips"}}]}
            }
          }
        }
        """.trimIndent()

        val parsedReel = SocialMediaExtractor.parseInstagramGraphQlJson(
            reelJson,
            "ReelABC1",
            "https://www.instagram.com/reel/ReelABC1/",
        )
        assertNotNull(parsedReel)
        assertEquals("instagram", parsedReel!!.platform)
        assertEquals("reel", parsedReel.subType)
        assertEquals("@techcreator", parsedReel.uploader)
        assertEquals("Cool Android Tips", parsedReel.title)
        assertEquals("https://scontent.cdninstagram.com/v/reel.mp4?oh=1", parsedReel.hdVideoUrl)
        assertEquals("https://scontent.cdninstagram.com/v/thumb_1080.jpg", parsedReel.thumbnailUrl)

        val carouselJson = """
        {
          "data": {
            "xdt_shortcode_media": {
              "shortcode": "Car999",
              "owner": {"username": "photoguy"},
              "edge_sidecar_to_children": {
                "edges": [
                  {
                    "node": {
                      "is_video": false,
                      "dimensions": {"width": 1080, "height": 1350},
                      "display_url": "https://scontent.cdninstagram.com/v/slide1.jpg"
                    }
                  },
                  {
                    "node": {
                      "is_video": true,
                      "dimensions": {"width": 1080, "height": 1350},
                      "display_url": "https://scontent.cdninstagram.com/v/slide2_thumb.jpg",
                      "video_url": "https://scontent.cdninstagram.com/v/slide2.mp4"
                    }
                  }
                ]
              }
            }
          }
        }
        """.trimIndent()

        val parsedCarousel = SocialMediaExtractor.parseInstagramGraphQlJson(
            carouselJson,
            "Car999",
            "https://www.instagram.com/p/Car999/",
        )
        assertNotNull(parsedCarousel)
        assertEquals("carousel", parsedCarousel!!.subType)
        assertEquals(2, parsedCarousel.carouselItems.size)
        assertEquals("image", parsedCarousel.carouselItems[0].mediaKind)
        assertEquals("video", parsedCarousel.carouselItems[1].mediaKind)
    }

    @Test
    fun `parses facebook progressive hd sd urls and inline dash manifest`() {
        val fbHtml = """
        <html>
          <head><meta property="og:title" content="Amazing Waterfall Reel | Facebook" /></head>
          <script>
            {"owning_profile":{"name":"Nature Explorer"},"playable_duration_in_ms":18000,
             "browser_native_hd_url":"https:\/\/video.fdel1-1.fna.fbcdn.net\/hd.mp4?_nc_ht=video&amp;oh=abc\u002520xyz",
             "browser_native_sd_url":"https:\/\/video.fdel1-1.fna.fbcdn.net\/sd.mp4?oh=def"}
          </script>
        </html>
        """.trimIndent()

        val parsed = SocialMediaExtractor.parseFacebookHtml(fbHtml, "https://www.facebook.com/reel/55667788/")
        assertNotNull(parsed)
        assertEquals("facebook", parsed!!.platform)
        assertEquals("reel", parsed.subType)
        assertEquals("Nature Explorer", parsed.uploader)
        assertEquals(18L, parsed.durationSeconds)
        assertEquals("https://video.fdel1-1.fna.fbcdn.net/hd.mp4?_nc_ht=video&oh=abc%20xyz", parsed.hdVideoUrl)
        assertEquals("https://video.fdel1-1.fna.fbcdn.net/sd.mp4?oh=def", parsed.sdVideoUrl)

        val dashXml = """
        <MPD>
          <Period>
            <AdaptationSet mimeType="video/mp4">
              <Representation bandwidth="1200000" width="720" height="1280" mimeType="video/mp4">
                <BaseURL>https://video.fbcdn.net/v_720.mp4</BaseURL>
              </Representation>
              <Representation bandwidth="2800000" width="1080" height="1920" mimeType="video/mp4">
                <BaseURL>https://video.fbcdn.net/v_1080.mp4</BaseURL>
              </Representation>
            </AdaptationSet>
            <AdaptationSet mimeType="audio/mp4">
              <Representation bandwidth="128000" mimeType="audio/mp4">
                <BaseURL>https://video.fbcdn.net/a_128.m4a</BaseURL>
              </Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """.trimIndent()
        val dash = SocialMediaExtractor.parseFacebookDashManifest(dashXml)
        assertNotNull(dash)
        assertEquals("https://video.fbcdn.net/v_1080.mp4", dash!!.videoUrl)
        assertEquals(1920, dash.videoHeight)
        assertEquals("https://video.fbcdn.net/a_128.m4a", dash.audioUrl)
    }

    @Test
    fun `detects jpeg png webp image magic headers safely`() {
        val tmpPng = File.createTempFile("ytf_test_", ".dat")
        try {
            tmpPng.writeBytes(byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A))
            assertEquals(Pair("png", "image/png"), MediaStorageHelper.detectImageFormat(tmpPng))

            tmpPng.writeBytes(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xE0.toByte()))
            assertEquals(Pair("jpg", "image/jpeg"), MediaStorageHelper.detectImageFormat(tmpPng))

            tmpPng.writeBytes("RIFF1234WEBP".toByteArray())
            assertEquals(Pair("webp", "image/webp"), MediaStorageHelper.detectImageFormat(tmpPng))
        } finally {
            tmpPng.delete()
        }
    }
}
