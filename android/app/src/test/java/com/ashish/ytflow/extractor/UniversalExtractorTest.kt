package com.ashish.ytflow.extractor

import com.ashish.ytflow.download.HlsDownloader
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class UniversalExtractorTest {

    @Test
    fun `normalizePublicUrl accepts public links upgrades http and blocks SSRF hosts`() {
        assertEquals(
            "https://cdn.example.com/files/movie.mp4",
            UniversalExtractor.normalizePublicUrl("https://cdn.example.com/files/movie.mp4"),
        )
        assertEquals(
            "https://example.org/docs/manual.pdf",
            UniversalExtractor.normalizePublicUrl("http://example.org/docs/manual.pdf"),
        )
        assertEquals(
            "https://vimeo.com/123456",
            UniversalExtractor.normalizePublicUrl("vimeo.com/123456"),
        )
        assertNull(UniversalExtractor.normalizePublicUrl("http://localhost:8080/secret"))
        assertNull(UniversalExtractor.normalizePublicUrl("http://127.0.0.1/admin"))
        assertNull(UniversalExtractor.normalizePublicUrl("https://192.168.1.50/nas.mp4"))
        assertNull(UniversalExtractor.normalizePublicUrl("file:///etc/passwd"))
        assertNull(UniversalExtractor.normalizePublicUrl("best lofi songs"))
    }

    @Test
    fun `parseContentDispositionFileName extracts plain and utf8 encoded filenames`() {
        assertEquals(
            "invoice-2026.pdf",
            UniversalExtractor.parseContentDispositionFileName("attachment; filename=\"invoice-2026.pdf\""),
        )
        assertEquals(
            "summer vacation.mp4",
            UniversalExtractor.parseContentDispositionFileName("attachment; filename*=UTF-8''summer%20vacation.mp4"),
        )
    }

    @Test
    fun `parseHtmlMedia extracts video hls audio and downloadable file links`() {
        val html = """
            <!doctype html>
            <html>
              <head>
                <title>Course Lecture 01 - YT Flow</title>
                <meta property="og:site_name" content="OpenAcademy" />
                <meta property="og:image" content="https://cdn.openacademy.org/thumb.jpg" />
                <meta property="og:video" content="https://cdn.openacademy.org/streams/master.m3u8" />
              </head>
              <body>
                <video controls><source src="/media/lecture01.mp4" type="video/mp4"></video>
                <audio src="https://cdn.openacademy.org/audio/notes.mp3"></audio>
                <a href="/downloads/slides-week1.pdf">Slides PDF</a>
              </body>
            </html>
        """.trimIndent()

        val parsed = UniversalExtractor.parseHtmlMedia(html, "https://openacademy.org/course/1")
        assertEquals("Course Lecture 01 - YT Flow", parsed.title)
        assertEquals("OpenAcademy", parsed.uploader)
        assertEquals("https://cdn.openacademy.org/thumb.jpg", parsed.thumbnailUrl)
        assertTrue(parsed.videoUrls.contains("https://openacademy.org/media/lecture01.mp4"))
        assertTrue(parsed.hlsUrls.contains("https://cdn.openacademy.org/streams/master.m3u8"))
        assertTrue(parsed.audioUrls.contains("https://cdn.openacademy.org/audio/notes.mp3"))
        assertTrue(parsed.fileUrls.contains("https://openacademy.org/downloads/slides-week1.pdf"))
    }

    @Test
    fun `classifyUrl handles media docs hls and rejects trackers or ts chunks`() {
        val mp4 = WebViewSniffer.classifyUrl("https://cdn.site.com/clip.mp4?token=abc")
        assertNotNull(mp4)
        assertEquals(SniffMediaKind.VIDEO, mp4!!.first)

        val hls = WebViewSniffer.classifyUrl("https://stream.site.com/live/index.m3u8")
        assertNotNull(hls)
        assertEquals(SniffMediaKind.HLS, hls!!.first)

        val pdf = WebViewSniffer.classifyUrl("https://docs.site.com/guide.pdf")
        assertNotNull(pdf)
        assertEquals(SniffMediaKind.FILE, pdf!!.first)
        assertEquals("PDF", pdf.second)

        assertNull(WebViewSniffer.classifyUrl("https://cdn.site.com/seg_001.ts"))
        assertNull(WebViewSniffer.classifyUrl("https://google-analytics.com/collect.mp4"))
        assertNull(WebViewSniffer.classifyUrl("http://127.0.0.1/video.mp4"))
    }

    @Test
    fun `hls parser resolves master variants and aes-128 segments cleanly`() {
        val master = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
            360p/prog.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=3200000,RESOLUTION=1920x1080
            1080p/prog.m3u8
        """.trimIndent()
        val variants = HlsDownloader.parseMasterPlaylist(master, "https://vod.example.com/hls/master.m3u8")
        assertEquals(2, variants.size)
        assertEquals(1080, variants[0].height)
        assertEquals("https://vod.example.com/hls/1080p/prog.m3u8", variants[0].url)

        val media = """
            #EXTM3U
            #EXT-X-MEDIA-SEQUENCE:10
            #EXT-X-MAP:URI="init.mp4"
            #EXT-X-KEY:METHOD=AES-128,URI="https://keys.example.com/k.bin",IV=0x0000000000000000000000000000000A
            #EXTINF:4.0,
            seg_10.m4s
            #EXTINF:4.0,
            seg_11.m4s
        """.trimIndent()
        val parsedMedia = HlsDownloader.parseMediaPlaylist(media, "https://vod.example.com/hls/1080p/prog.m3u8")
        assertEquals("https://vod.example.com/hls/1080p/init.mp4", parsedMedia.initSegmentUrl)
        assertEquals("AES-128", parsedMedia.keyMethod)
        assertEquals("https://keys.example.com/k.bin", parsedMedia.keyUri)
        assertEquals(2, parsedMedia.segments.size)
        assertEquals("https://vod.example.com/hls/1080p/seg_10.m4s", parsedMedia.segments[0].url)
        assertFalse(parsedMedia.segments.isEmpty())
    }

    @Test
    fun `parseFxTwitterTweet extracts highest bitrate mp4 variant`() {
        val tweetJson = JSONObject(
            """
            {
              "id": "998877",
              "text": "Sample Space Launch",
              "author": {"name": "RocketOrg", "screen_name": "rocketorg"},
              "media": {
                "videos": [
                  {
                    "thumbnail_url": "https://pbs.twimg.com/thumb.jpg",
                    "variants": [
                      {"content_type": "video/mp4", "bitrate": 432000, "url": "https://video.twimg.com/low.mp4"},
                      {"content_type": "video/mp4", "bitrate": 2176000, "url": "https://video.twimg.com/hd.mp4"}
                    ]
                  }
                ]
              }
            }
            """.trimIndent(),
        )
        val res = UniversalExtractor.parseFxTwitterTweet(tweetJson, "https://x.com/rocketorg/status/998877")
        assertNotNull(res)
        assertEquals("x", res!!["platform"])
        assertEquals("RocketOrg", res["uploader"])
        @Suppress("UNCHECKED_CAST")
        val opts = res["videoOptions"] as List<Map<String, Any?>>
        assertEquals(2, opts.size)
        assertEquals("https://video.twimg.com/hd.mp4", opts[0]["videoUrl"])
    }
}
