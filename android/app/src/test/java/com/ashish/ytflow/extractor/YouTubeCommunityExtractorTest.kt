package com.ashish.ytflow.extractor

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class YouTubeCommunityExtractorTest {

    @Test
    fun `extracts community post IDs from share post URLs and channel lb URLs`() {
        assertEquals(
            "Ugkx8sAbCdEf1234567890",
            YouTubeCommunityExtractor.extractPostId("https://youtube.com/post/Ugkx8sAbCdEf1234567890?si=xyz"),
        )
        assertEquals(
            "Ugkx999888777",
            YouTubeCommunityExtractor.extractPostId("https://www.youtube.com/channel/UC123/community?lb=Ugkx999888777"),
        )
        assertNull(
            YouTubeCommunityExtractor.extractPostId("https://www.youtube.com/watch?v=dQw4w9WgXcQ"),
        )
        assertTrue(YouTubeCommunityExtractor.isYouTubeHost("https://youtube.com/post/Ugkx12345678"))
        assertTrue(YouTubeCommunityExtractor.isYouTubeHost("https://youtu.be/dQw4w9WgXcQ"))
        assertFalse(YouTubeCommunityExtractor.isYouTubeHost("https://example.com/post/Ugkx12345678"))
    }

    @Test
    fun `parses multi-image community carousel post cleanly`() {
        val fakeJson = """
            {
              "contents": {
                "twoColumnBrowseResultsRenderer": {
                  "tabs": [
                    {
                      "tabRenderer": {
                        "content": {
                          "sectionListRenderer": {
                            "contents": [
                              {
                                "itemSectionRenderer": {
                                  "contents": [
                                    {
                                      "backstagePostThreadRenderer": {
                                        "post": {
                                          "backstagePostRenderer": {
                                            "postId": "UgkxMulti123",
                                            "authorText": {"runs": [{"text": "@AmitXYZ"}]},
                                            "contentText": {"runs": [{"text": "Behind the scenes photos!"}]},
                                            "backstageAttachment": {
                                              "postMultiImageRenderer": {
                                                "images": [
                                                  {
                                                    "backstageImageRenderer": {
                                                      "image": {
                                                        "thumbnails": [
                                                          {"url": "https://yt3.ggpht.com/slide1-s400", "width": 400, "height": 400},
                                                          {"url": "https://yt3.ggpht.com/slide1-s1080", "width": 1080, "height": 1080}
                                                        ]
                                                      }
                                                    }
                                                  },
                                                  {
                                                    "backstageImageRenderer": {
                                                      "image": {
                                                        "thumbnails": [
                                                          {"url": "https://yt3.ggpht.com/slide2-s1080", "width": 1080, "height": 1350}
                                                        ]
                                                      }
                                                    }
                                                  }
                                                ]
                                              }
                                            }
                                          }
                                        }
                                      }
                                    }
                                  ]
                                }
                              }
                            ]
                          }
                        }
                      }
                    }
                  ]
                }
              }
            }
        """.trimIndent()
        val html = "<html><script>var ytInitialData = $fakeJson;</script></html>"

        val parsed = YouTubeCommunityExtractor.parseCommunityPostHtml(
            html = html,
            canonicalUrl = "https://www.youtube.com/post/UgkxMulti123",
            postId = "UgkxMulti123",
        )
        assertNotNull(parsed)
        assertEquals("@AmitXYZ", parsed!!.uploader)
        assertEquals("Behind the scenes photos!", parsed.title)
        assertEquals(2, parsed.imageUrls.size)
        assertEquals("https://yt3.ggpht.com/slide1-s1080", parsed.imageUrls[0].url)
        assertEquals("https://yt3.ggpht.com/slide2-s1080", parsed.imageUrls[1].url)
    }
}
