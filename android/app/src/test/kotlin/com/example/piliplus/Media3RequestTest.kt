package com.example.piliplus

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

class Media3RequestTest {
    private fun arguments(
        video: Any? = "https://video.example/video.m4s",
        sessionId: Any? = 1L,
    ) = mapOf(
        "sessionId" to sessionId,
        "video" to video,
        "audio" to "https://audio.example/audio.m4s",
        "positionMs" to 12345L,
        "speed" to 1.5,
        "headers" to mapOf("Referer" to "https://www.bilibili.com", "User-Agent" to "PiliPlus"),
        "title" to "Video title",
        "speeds" to listOf(0.75, 1.0, 1.5, 2.5),
        "seekStepMs" to 15000,
        "controlsTimeoutMs" to 30000,
        "quickDoubleTap" to false,
        "longPressSpeed" to 0.0,
        "accentColor" to 0xFFABCDEF,
    )

    @Test
    fun preservesSeparateStreamsAndResumeParameters() {
        val request = Media3Request.parse(arguments(sessionId = 42))
        assertEquals(42L, request.sessionId)
        assertEquals("https://video.example/video.m4s", request.video)
        assertEquals("https://audio.example/audio.m4s", request.audio)
        assertEquals(12345L, request.positionMs)
        assertEquals(1.5f, request.speed)
        assertEquals("https://www.bilibili.com", request.headers["Referer"])
        assertEquals("Video title", request.title)
        assertArrayEquals(floatArrayOf(0.75f, 1f, 1.5f, 2.5f), request.speeds, 0f)
        assertEquals(15000L, request.seekStepMs)
        assertEquals(30000, request.controlsTimeoutMs)
        assertEquals(false, request.quickDoubleTap)
        assertEquals(0f, request.longPressSpeed)
        assertEquals(0xFFABCDEF.toInt(), request.accentColor)
    }

    @Test
    fun supportsMuxedAndSplitLocalDownloads() {
        val request = Media3Request.parse(
            arguments("/downloads/a b/video.m4s") + ("audio" to "/downloads/a b/audio.m4s")
        )
        assertEquals("/downloads/a b/audio.m4s", request.audio)
        assertNull(Media3Request.parse(arguments("/downloads/video.mp4") - "audio").audio)
    }

    @Test
    fun rejectsMissingOrInvalidSessionId() {
        val missing = arguments() - "sessionId"
        assertEquals(
            Media3Protocol.ERROR_INVALID_SESSION,
            assertThrows(Media3ProtocolException::class.java) { Media3Request.parse(missing) }.code,
        )
        for (badId in listOf(null, 0, 0L, -1, -5L, 1.5, "1", true)) {
            val error = assertThrows(Media3ProtocolException::class.java) {
                Media3Request.parse(arguments(sessionId = badId))
            }
            assertEquals(Media3Protocol.ERROR_INVALID_SESSION, error.code)
        }
    }

    @Test
    fun rejectsInvalidOrMpvOnlySources() {
        for (video in listOf(null, "", "edl://video;audio", "content://video", "relative/file", "https:///file")) {
            assertThrows(IllegalArgumentException::class.java) { Media3Request.parse(arguments(video)) }
        }
    }

    @Test
    fun rejectsInvalidPlaybackParametersAndHeaders() {
        assertEquals(
            Media3Protocol.ERROR_INVALID_POSITION,
            assertThrows(Media3ProtocolException::class.java) {
                Media3Request.parse(arguments() - "positionMs")
            }.code,
        )
        for (badPosition in listOf(null, -1, -1L, 1.5, Double.NaN, "10")) {
            val error = assertThrows(Media3ProtocolException::class.java) {
                Media3Request.parse(arguments() + ("positionMs" to badPosition))
            }
            assertEquals(Media3Protocol.ERROR_INVALID_POSITION, error.code)
        }

        assertEquals(
            Media3Protocol.ERROR_INVALID_SPEED,
            assertThrows(Media3ProtocolException::class.java) {
                Media3Request.parse(arguments() - "speed")
            }.code,
        )
        for (badSpeed in listOf(null, 0, -1.0, Double.NaN, Double.POSITIVE_INFINITY, "1.5")) {
            val error = assertThrows(Media3ProtocolException::class.java) {
                Media3Request.parse(arguments() + ("speed" to badSpeed))
            }
            assertEquals(Media3Protocol.ERROR_INVALID_SPEED, error.code)
        }

        for (override in listOf(
            mapOf("headers" to mapOf("Referer" to "a\r\nInjected: true")),
            mapOf("headers" to mapOf("Referer" to 42)),
        )) {
            assertThrows(IllegalArgumentException::class.java) {
                Media3Request.parse(arguments() + override)
            }
        }
    }

    @Test
    fun acceptsLongControlsTimeoutWithinIntRange() {
        assertEquals(
            30000,
            Media3Request.parse(arguments() + ("controlsTimeoutMs" to 30000L)).controlsTimeoutMs,
        )
        assertEquals(
            Int.MAX_VALUE,
            Media3Request.parse(arguments() + ("controlsTimeoutMs" to Int.MAX_VALUE.toLong())).controlsTimeoutMs,
        )
    }

    @Test
    fun acceptsEmptySpeedMenuAndDeduplicatesOptions() {
        assertEquals(0, Media3Request.parse(arguments() + ("speeds" to emptyList<Double>())).speeds.size)
        assertArrayEquals(
            floatArrayOf(1f, 2f),
            Media3Request.parse(arguments() + ("speeds" to listOf(1, 2.0, 1.0))).speeds,
            0f,
        )
    }

    @Test
    fun rejectsInvalidControlPreferences() {
        for (override in listOf(
            mapOf("title" to 42),
            mapOf("speeds" to null),
            mapOf("speeds" to listOf(0.0)),
            mapOf("speeds" to listOf(Double.POSITIVE_INFINITY)),
            mapOf("speeds" to listOf("1")),
            mapOf("seekStepMs" to 0),
            mapOf("seekStepMs" to -1000),
            mapOf("seekStepMs" to 1.5),
            mapOf("controlsTimeoutMs" to 0),
            mapOf("controlsTimeoutMs" to 0L),
            mapOf("controlsTimeoutMs" to -1),
            mapOf("controlsTimeoutMs" to -1L),
            mapOf("controlsTimeoutMs" to Int.MAX_VALUE.toLong() + 1L),
            mapOf("controlsTimeoutMs" to Long.MAX_VALUE),
            mapOf("controlsTimeoutMs" to 1.5),
            mapOf("controlsTimeoutMs" to null),
            mapOf("quickDoubleTap" to "false"),
            mapOf("longPressSpeed" to -1),
            mapOf("longPressSpeed" to Double.NaN),
            mapOf("accentColor" to "white"),
        )) {
            assertThrows(IllegalArgumentException::class.java) {
                Media3Request.parse(arguments() + override)
            }
        }
    }

    @Test
    fun parsesTypedProtocolCommandsAndRejectsInvalidArguments() {
        assertEquals(7L, Media3Protocol.parseSessionId(mapOf("sessionId" to 7)))
        assertEquals(7L to 0L, Media3Protocol.parseSeekCommand(mapOf("sessionId" to 7L, "positionMs" to 0)))
        assertEquals(7L to 1.5f, Media3Protocol.parseSpeedCommand(mapOf("sessionId" to 7, "speed" to 1.5)))
        assertEquals(7L to true, Media3Protocol.parseLockCommand(mapOf("sessionId" to 7L, "locked" to true)))

        for (badArgs in listOf(null, "bad", emptyMap<String, Any?>(), mapOf("sessionId" to 0))) {
            assertEquals(
                Media3Protocol.ERROR_INVALID_SESSION,
                assertThrows(Media3ProtocolException::class.java) { Media3Protocol.parseSessionId(badArgs) }.code,
            )
        }
        for (badPosition in listOf(null, -1, 1.5, "10")) {
            assertEquals(
                Media3Protocol.ERROR_INVALID_POSITION,
                assertThrows(Media3ProtocolException::class.java) {
                    Media3Protocol.parseSeekCommand(mapOf("sessionId" to 1L, "positionMs" to badPosition))
                }.code,
            )
        }
        for (badSpeed in listOf(null, 0, -1.0, Double.NaN, Double.POSITIVE_INFINITY, "1.5")) {
            assertEquals(
                Media3Protocol.ERROR_INVALID_SPEED,
                assertThrows(Media3ProtocolException::class.java) {
                    Media3Protocol.parseSpeedCommand(mapOf("sessionId" to 1L, "speed" to badSpeed))
                }.code,
            )
        }
        for (badLock in listOf(null, "true", 1)) {
            assertEquals(
                Media3Protocol.ERROR_INVALID_LOCK,
                assertThrows(Media3ProtocolException::class.java) {
                    Media3Protocol.parseLockCommand(mapOf("sessionId" to 1L, "locked" to badLock))
                }.code,
            )
        }
    }

    @Test
    fun serializesCommandResultsAndTypedEvents() {
        assertEquals(mapOf("status" to "executed"), Media3CommandResult.executed().toMap())
        assertEquals(
            mapOf("status" to "rejectedForeground", "message" to "bg"),
            Media3CommandResult.rejectedForeground("bg").toMap(),
        )
        assertEquals(
            mapOf("status" to "unsupported", "message" to "nope"),
            Media3CommandResult.unsupported("nope").toMap(),
        )
        assertEquals(
            mapOf("status" to "staleSession", "message" to "stale"),
            Media3CommandResult.staleSession("stale").toMap(),
        )

        assertEquals(mapOf("sessionId" to 9L), Media3Event.Ready(9L).toMap())
        val snapshot = Media3Event.Snapshot(
            sessionId = 9L,
            positionMs = 1000L,
            durationMs = null,
            speed = 1.25,
            effectiveSpeed = 2.5,
            temporarySpeedBoost = true,
            playing = true,
            buffering = false,
        )
        assertEquals(
            mapOf(
                "sessionId" to 9L,
                "positionMs" to 1000L,
                "durationMs" to null,
                "speed" to 1.25,
                "effectiveSpeed" to 2.5,
                "temporarySpeedBoost" to true,
                "playing" to true,
                "buffering" to false,
            ),
            snapshot.toMap(),
        )
        assertFalse(snapshot.toMap().containsKey("seeked"))
        assertEquals(
            mapOf("sessionId" to 9L, "positionMs" to 5000L, "reason" to "seekAdjustment"),
            Media3Event.Seek(9L, 5000L, Media3SeekReason.SEEK_ADJUSTMENT).toMap(),
        )
        assertEquals(mapOf("sessionId" to 9L, "locked" to true), Media3Event.Lock(9L, true).toMap())
        assertEquals(mapOf("sessionId" to 9L), Media3Event.Fullscreen(9L).toMap())
        assertEquals(mapOf("sessionId" to 9L), Media3Event.Back(9L).toMap())

        val closedNoError = Media3Event.Closed(
            sessionId = 9L,
            reason = Media3CloseReason.COMPLETED,
            positionMs = 60000L,
            durationMs = 60000L,
            speed = 1.0,
        ).toMap()
        assertFalse(closedNoError.containsKey("error"))
        assertEquals("completed", closedNoError["reason"])

        val closedError = Media3Event.Closed(
            sessionId = 9L,
            reason = Media3CloseReason.FAILED,
            positionMs = 123L,
            durationMs = null,
            speed = 1.5,
            error = "boom",
        ).toMap()
        assertEquals("failed", closedError["reason"])
        assertEquals("boom", closedError["error"])
        assertNull(closedError["durationMs"])
    }
}
