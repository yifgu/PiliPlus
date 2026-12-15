package com.example.piliplus

import android.app.Activity
import android.app.Application
import android.content.pm.ActivityInfo
import android.view.View
import android.widget.FrameLayout
import androidx.media3.common.C
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.FlutterException
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.StandardMethodCodec
import io.flutter.plugin.platform.PlatformViewFactory
import io.flutter.plugin.platform.PlatformViewRegistry
import java.nio.ByteBuffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.AdditionalAnswers
import org.mockito.ArgumentCaptor
import org.mockito.Mockito
import org.mockito.Mockito.`when`
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.util.ReflectionHelpers

@androidx.annotation.OptIn(UnstableApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [29], application = Application::class)
class Media3LifecycleTest {
    private val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
    private val host = FrameLayout(activity).also { activity.setContentView(it) }
    private val messenger = Mockito.mock(BinaryMessenger::class.java)
    private val registry = Mockito.mock(PlatformViewRegistry::class.java)
    private val binding = Mockito.mock(FlutterPlugin.FlutterPluginBinding::class.java)
    private val events = mutableListOf<MethodCall>()
    private lateinit var playback: Media3Session
    private lateinit var playbackDelegate: Media3Session
    private val bridge = Media3Bridge { owner, request, onEvent, onClosed ->
        // Exercise real session/control lifecycle without requiring a Dolby Vision decoder.
        val session = Media3Session(owner, request, onEvent, onClosed)
        val controls = Media3Controls(
            owner, session.view, session.view.findViewById(R.id.media3_player), request, onEvent,
        )
        ReflectionHelpers.setField(session, "controls", controls)
        playback = session
        // The progress listener captures this session, so delegate rather than copy it.
        Mockito.mock(Media3Session::class.java, AdditionalAnswers.delegatesTo<Any>(session)).also {
            Mockito.doNothing().`when`(it).start()
            playbackDelegate = it
        }
    }
    private lateinit var handler: BinaryMessenger.BinaryMessageHandler
    private lateinit var factory: PlatformViewFactory

    private class Reply {
        var buffer: ByteBuffer? = null
        var count = 0

        fun value(): Any? = StandardMethodCodec.INSTANCE.decodeEnvelope(
            requireNotNull(buffer).duplicate().apply { flip() },
        )
    }

    private fun attachEngine(target: Media3Bridge = bridge) {
        `when`(binding.binaryMessenger).thenReturn(messenger)
        `when`(binding.platformViewRegistry).thenReturn(registry)
        `when`(registry.registerViewFactory(matching(String::class.java), matching(PlatformViewFactory::class.java)))
            .thenReturn(true)
        Mockito.doAnswer { invocation ->
            val message = invocation.getArgument<ByteBuffer>(1).duplicate().apply { flip() }
            events += StandardMethodCodec.INSTANCE.decodeMethodCall(message)
            null
        }.`when`(messenger).send(
            matching(String::class.java), matching(ByteBuffer::class.java), Mockito.isNull(),
        )
        target.onAttachedToEngine(binding)

        val handlers = ArgumentCaptor.forClass(BinaryMessenger.BinaryMessageHandler::class.java)
        Mockito.verify(messenger).setMessageHandler(equalTo(Media3Protocol.CHANNEL), capture(handlers))
        handler = handlers.value
        val factories = ArgumentCaptor.forClass(PlatformViewFactory::class.java)
        Mockito.verify(registry).registerViewFactory(equalTo(Media3Protocol.VIEW_TYPE), capture(factories))
        factory = factories.value
    }

    private fun attachActivity(
        owner: Activity = activity,
        reattach: Boolean = false,
        foreground: Boolean = true,
        target: Media3Bridge = bridge,
    ) {
        val binding = Mockito.mock(ActivityPluginBinding::class.java)
        `when`(binding.activity).thenReturn(owner)
        if (reattach) target.onReattachedToActivityForConfigChanges(binding)
        else target.onAttachedToActivity(binding)
        if (foreground) target.setActivityForeground(owner, true)
    }

    private fun startMainActivity(): MainActivity {
        // FlutterActivity constructs its LifecycleRegistry, but normally installs the
        // delegate in onCreate. Supply a no-op delegate instead of starting the engine.
        val owner = Robolectric.buildActivity(MainActivity::class.java).get()
        val delegateField = FlutterActivity::class.java.getDeclaredField("delegate").apply {
            isAccessible = true
        }
        val delegate = Mockito.mock(delegateField.type)
        `when`(ReflectionHelpers.callInstanceMethod<Boolean>(delegate, "isAttached")).thenReturn(true)
        delegateField.set(owner, delegate)
        attachActivity(owner, foreground = false)
        ReflectionHelpers.setField(owner, "media3Bridge", bridge)
        ReflectionHelpers.callInstanceMethod<Void>(owner, "onStart")
        return owner
    }

    private fun mockPlayer(): ExoPlayer = Mockito.mock(ExoPlayer::class.java).also {
        `when`(it.playbackParameters).thenReturn(PlaybackParameters.DEFAULT)
        `when`(it.duration).thenReturn(C.TIME_UNSET)
        ReflectionHelpers.setField(playback, "player", it)
    }

    private fun command(method: String, arguments: Any? = null): Reply {
        val reply = Reply()
        handler.onMessage(
            StandardMethodCodec.INSTANCE.encodeMethodCall(MethodCall(method, arguments)).apply { flip() },
        ) { buffer ->
            reply.buffer = buffer
            reply.count++
        }
        return reply
    }

    private fun open(sessionId: Long = 1L): Reply = command(
        Media3Protocol.METHOD_OPEN,
        mapOf(
            "sessionId" to sessionId,
            "video" to "https://video.example/video.m4s",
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
        ),
    )

    private fun sessionArgs(sessionId: Long) = mapOf("sessionId" to sessionId)

    @Test
    fun cachedEngineReusesItsPluginInsteadOfRegisteringTheFactoryAgain() {
        val engine = Mockito.mock(FlutterEngine::class.java, Mockito.RETURNS_DEEP_STUBS)
        val plugins = engine.plugins
        var installed: FlutterPlugin? = null
        `when`(plugins.has(Media3Bridge::class.java)).thenAnswer { installed != null }
        `when`(plugins.get(Media3Bridge::class.java)).thenAnswer { installed }
        Mockito.doAnswer {
            installed = it.getArgument(0)
            null
        }.`when`(plugins).add(matching(FlutterPlugin::class.java))

        assertSame(Media3Bridge.forEngine(engine), Media3Bridge.forEngine(engine))
        Mockito.verify(plugins, Mockito.times(1)).add(matching(FlutterPlugin::class.java))
    }

    @Test
    fun stoppedActivityRejectsDelayedOpenUntilAForegroundRequest() {
        attachEngine()
        val owner = startMainActivity()
        ReflectionHelpers.callInstanceMethod<Void>(owner, "onStop")

        val rejected = open(1L).value() as Map<*, *>
        assertEquals("rejectedForeground", rejected["status"])
        assertFalse(::playback.isInitialized)

        ReflectionHelpers.callInstanceMethod<Void>(owner, "onStart")
        assertFalse(::playback.isInitialized)
        val result = open(1L)
        assertEquals(1, result.count)
        assertEquals(mapOf("status" to "executed"), result.value())
        Mockito.verify(playbackDelegate).start()
        assertEquals(mapOf("status" to "executed"), command(Media3Protocol.METHOD_CLOSE, sessionArgs(1L)).value())
    }

    @Test
    fun stopPausesAndPlayCommandsOnlyWorkAfterReturningToTheForeground() {
        attachEngine()
        val owner = startMainActivity()
        assertEquals(mapOf("status" to "executed"), open(1L).value())
        val player = mockPlayer()

        ReflectionHelpers.callInstanceMethod<Void>(owner, "onStop")
        Mockito.verify(player).pause()
        val rejected = command(Media3Protocol.METHOD_PLAY, sessionArgs(1L)).value() as Map<*, *>
        assertEquals("rejectedForeground", rejected["status"])
        Mockito.verify(player, Mockito.never()).play()

        ReflectionHelpers.callInstanceMethod<Void>(owner, "onStart")
        Mockito.verify(player, Mockito.never()).play()
        assertEquals(mapOf("status" to "executed"), command(Media3Protocol.METHOD_PLAY, sessionArgs(1L)).value())
        Mockito.verify(player).play()
        command(Media3Protocol.METHOD_CLOSE, sessionArgs(1L))
    }

    @Test
    fun staleSessionCommandsAreRejectedWithoutTouchingActiveSession() {
        attachEngine()
        attachActivity()
        assertEquals(mapOf("status" to "executed"), open(2L).value())
        val player = mockPlayer()

        val staleCommands = listOf(
            command(Media3Protocol.METHOD_PLAY, sessionArgs(1L)),
            command(Media3Protocol.METHOD_PAUSE, sessionArgs(1L)),
            command(Media3Protocol.METHOD_SEEK, mapOf("sessionId" to 1L, "positionMs" to 5000L)),
            command(Media3Protocol.METHOD_SPEED, mapOf("sessionId" to 1L, "speed" to 2.0)),
            command(Media3Protocol.METHOD_LOCK, mapOf("sessionId" to 1L, "locked" to true)),
            command(Media3Protocol.METHOD_CLOSE, sessionArgs(1L)),
        )
        for (reply in staleCommands) {
            assertEquals("staleSession", (reply.value() as Map<*, *>)["status"])
        }
        Mockito.verify(player, Mockito.never()).play()
        Mockito.verify(player, Mockito.never()).pause()
        Mockito.verify(player, Mockito.never()).seekTo(Mockito.anyLong())
        Mockito.verify(player, Mockito.never()).setPlaybackSpeed(Mockito.anyFloat())
        assertEquals(mapOf("status" to "executed"), command(Media3Protocol.METHOD_CLOSE, sessionArgs(2L)).value())
        assertEquals(1, events.count { it.method == Media3Protocol.EVENT_CLOSED })
    }

    @Test
    fun seekDiscontinuitiesEmitDiscreteSeekEventsAndSnapshotsOmitSeeked() {
        attachEngine()
        attachActivity()
        open(7L)
        val player = mockPlayer()
        val listener = ReflectionHelpers.getField<Player.Listener>(playback, "progressListener")
        val internalPos = Player.PositionInfo(null, 0, null, null, 0, 300000L, 300000L, C.INDEX_UNSET, C.INDEX_UNSET)
        val seekPos = Player.PositionInfo(null, 0, null, null, 0, 60000L, 60000L, C.INDEX_UNSET, C.INDEX_UNSET)
        val adjustPos = Player.PositionInfo(null, 0, null, null, 0, 59000L, 59000L, C.INDEX_UNSET, C.INDEX_UNSET)
        val playerEvents = Mockito.mock(Player.Events::class.java)
        `when`(player.currentPosition).thenReturn(300000L, 60000L, 59000L, 61000L)
        `when`(player.duration).thenReturn(C.TIME_UNSET, 120000L, 120000L, 120000L)

        listener.onPositionDiscontinuity(internalPos, internalPos, Player.DISCONTINUITY_REASON_INTERNAL)
        listener.onEvents(player, playerEvents)
        listener.onPositionDiscontinuity(internalPos, seekPos, Player.DISCONTINUITY_REASON_SEEK)
        listener.onEvents(player, playerEvents)
        listener.onPositionDiscontinuity(seekPos, adjustPos, Player.DISCONTINUITY_REASON_SEEK_ADJUSTMENT)
        listener.onEvents(player, playerEvents)
        listener.onEvents(player, playerEvents)

        val seekEvents = events.filter { it.method == Media3Protocol.EVENT_SEEK }.map { it.arguments as Map<*, *> }
        assertEquals(
            listOf(
                mapOf("sessionId" to 7L, "positionMs" to 60000L, "reason" to "seek"),
                mapOf("sessionId" to 7L, "positionMs" to 59000L, "reason" to "seekAdjustment"),
            ),
            seekEvents,
        )

        val snapshots = events.filter { it.method == Media3Protocol.EVENT_SNAPSHOT }.map { it.arguments as Map<*, *> }
        assertEquals(listOf(300000L, 60000L, 59000L, 61000L), snapshots.map { it["positionMs"] })
        assertEquals(listOf(null, 120000L, 120000L, 120000L), snapshots.map { it["durationMs"] })
        assertTrue(snapshots.all { it["sessionId"] == 7L && !it.containsKey("seeked") })
        command(Media3Protocol.METHOD_CLOSE, sessionArgs(7L))
    }

    @Test
    fun temporarySpeedBoostPreservesPersistentSpeedInSnapshots() {
        attachEngine()
        attachActivity()
        open(3L)
        val player = mockPlayer()
        val controls = ReflectionHelpers.getField<Media3Controls>(playback, "controls")
        val gestures = ReflectionHelpers.getField<Media3GestureState>(controls, "gestures")
        val listener = ReflectionHelpers.getField<Player.Listener>(playback, "progressListener")
        val playerEvents = Mockito.mock(Player.Events::class.java)

        assertEquals(3.0f, gestures.startSpeedBoost(1.5f, true))
        `when`(player.playbackParameters).thenReturn(PlaybackParameters(3.0f))
        listener.onEvents(player, playerEvents)

        val boosted = events.last { it.method == Media3Protocol.EVENT_SNAPSHOT }.arguments as Map<*, *>
        assertEquals(true, boosted["temporarySpeedBoost"])
        assertEquals(3.0, boosted["effectiveSpeed"])
        assertEquals(1.5, boosted["speed"])

        command(Media3Protocol.METHOD_PAUSE, sessionArgs(3L))
        `when`(player.playbackParameters).thenReturn(PlaybackParameters(1.5f))
        listener.onEvents(player, playerEvents)

        val restored = events.last { it.method == Media3Protocol.EVENT_SNAPSHOT }.arguments as Map<*, *>
        assertEquals(false, restored["temporarySpeedBoost"])
        assertEquals(1.5, restored["effectiveSpeed"])
        assertEquals(1.5, restored["speed"])
        command(Media3Protocol.METHOD_CLOSE, sessionArgs(3L))
    }

    @Test
    fun platformViewReparentingKeepsTheSessionAndFlutterOwnsBackAndFullscreen() {
        attachEngine()
        attachActivity()
        val first = factory.create(activity, 1, null)
        host.addView(first.view)
        @Suppress("DEPRECATION")
        val systemUi = activity.window.decorView.systemUiVisibility
        val result = open(4L)
        val view = playback.view
        assertSame(first.view, view.parent)
        assertEquals(1, result.count)
        assertEquals(mapOf("status" to "executed"), result.value())

        val replacement = factory.create(activity, 2, null)
        host.addView(replacement.view)
        assertSame(replacement.view, view.parent)
        first.dispose()
        assertSame(replacement.view, view.parent)
        view.findViewById<View>(R.id.media3_fullscreen).performClick()
        view.findViewById<View>(R.id.media3_back).performClick()
        val uiEvents = events.takeLast(2)
        assertEquals(listOf(Media3Protocol.EVENT_FULLSCREEN, Media3Protocol.EVENT_BACK), uiEvents.map { it.method })
        assertTrue(uiEvents.all { it.arguments == mapOf("sessionId" to 4L) })
        assertFalse(activity.isFinishing)
        assertNull(shadowOf(activity).nextStartedActivity)
        @Suppress("DEPRECATION")
        assertEquals(systemUi, activity.window.decorView.systemUiVisibility)
        assertSame(replacement.view, view.parent)

        command(Media3Protocol.METHOD_CLOSE, sessionArgs(4L))
        val closed = events.last { it.method == Media3Protocol.EVENT_CLOSED }.arguments as Map<*, *>
        assertEquals(4L, closed["sessionId"])
        assertEquals("closed", closed["reason"])
        assertNull(view.parent)
    }

    @Test
    fun flutterUnlockAndTheNativeButtonShareOrientationAndControlState() {
        attachEngine()
        attachActivity()
        host.addView(factory.create(activity, 1, null).view)
        activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        open(5L)
        val player = playback.view.findViewById<PlayerView>(R.id.media3_player)
        val lock = playback.view.findViewById<View>(R.id.media3_lock)
        val fullscreen = playback.view.findViewById<View>(R.id.media3_fullscreen)
        lock.performClick()
        assertFalse(player.useController)
        assertFalse(fullscreen.isEnabled)
        assertEquals(ActivityInfo.SCREEN_ORIENTATION_LOCKED, activity.requestedOrientation)

        var orientationAtReply = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        var lockEventsAtReply: List<Map<*, *>> = emptyList()
        var replyCount = 0
        var replyValue: Any? = null
        handler.onMessage(
            StandardMethodCodec.INSTANCE.encodeMethodCall(
                MethodCall(Media3Protocol.METHOD_LOCK, mapOf("sessionId" to 5L, "locked" to false)),
            ).apply { flip() },
        ) { buffer ->
            replyCount++
            orientationAtReply = activity.requestedOrientation
            lockEventsAtReply = events
                .filter { it.method == Media3Protocol.EVENT_LOCK }
                .map { it.arguments as Map<*, *> }
            replyValue = StandardMethodCodec.INSTANCE.decodeEnvelope(
                requireNotNull(buffer).duplicate().apply { flip() },
            )
        }
        assertEquals(1, replyCount)
        assertEquals(mapOf("status" to "executed"), replyValue)
        assertEquals(ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE, orientationAtReply)
        assertTrue(player.useController)
        assertTrue(player.isControllerFullyVisible)
        assertTrue(fullscreen.isEnabled)
        assertEquals(
            listOf(
                mapOf("sessionId" to 5L, "locked" to true),
                mapOf("sessionId" to 5L, "locked" to false),
            ),
            lockEventsAtReply.takeLast(2),
        )

        val invalid = command(Media3Protocol.METHOD_LOCK, mapOf("sessionId" to 5L, "locked" to "false"))
        assertEquals(
            Media3Protocol.ERROR_INVALID_LOCK,
            assertThrows(FlutterException::class.java) { invalid.value() }.code,
        )
        assertEquals(ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE, activity.requestedOrientation)
        command(Media3Protocol.METHOD_CLOSE, sessionArgs(5L))
    }

    @Test
    fun completedAndFailedSessionsEmitDistinctClosedReasons() {
        attachEngine()
        attachActivity()

        open(10L)
        mockPlayer()
        val playerListener = ReflectionHelpers.getField<Player.Listener>(playback, "playerListener")
        playerListener.onPlaybackStateChanged(Player.STATE_ENDED)
        val completed = events.last { it.method == Media3Protocol.EVENT_CLOSED }.arguments as Map<*, *>
        assertEquals(10L, completed["sessionId"])
        assertEquals("completed", completed["reason"])
        assertFalse(completed.containsKey("error"))

        open(11L)
        mockPlayer()
        val failedListener = ReflectionHelpers.getField<Player.Listener>(playback, "playerListener")
        failedListener.onPlayerError(
            PlaybackException("decoder failed", null, PlaybackException.ERROR_CODE_DECODING_FAILED),
        )
        val failed = events.last { it.method == Media3Protocol.EVENT_CLOSED }.arguments as Map<*, *>
        assertEquals(11L, failed["sessionId"])
        assertEquals("failed", failed["reason"])
        assertNotNull(failed["error"])
    }

    @Test
    fun synchronousStartFailureStillRepliesExecutedThenEmitsClosedFailed() {
        val realBridge = Media3Bridge()
        attachEngine(realBridge)
        attachActivity(target = realBridge)

        val openReply = open(12L)
        assertEquals(1, openReply.count)
        assertEquals(mapOf("status" to "executed"), openReply.value())
        val closed = events.last { it.method == Media3Protocol.EVENT_CLOSED }.arguments as Map<*, *>
        assertEquals(12L, closed["sessionId"])
        assertEquals("failed", closed["reason"])
        assertNotNull(closed["error"])

        // Session is cleared after synchronous failure so subsequent open is not busy.
        val nextReply = open(13L)
        assertEquals(mapOf("status" to "executed"), nextReply.value())
    }

    @Test
    fun activityDetachClosesOnceRestoresOrientationAndKeepsEngineChannelForReattachment() {
        attachEngine()
        attachActivity()
        host.addView(factory.create(activity, 1, null).view)
        activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR
        val result = open(6L)
        assertEquals(1, result.count)
        assertEquals(mapOf("status" to "executed"), result.value())
        val view = playback.view
        val observer = view.viewTreeObserver
        val listenerCount = globalLayoutListenerCount(observer)
        command(Media3Protocol.METHOD_LOCK, mapOf("sessionId" to 6L, "locked" to true))
        bridge.onDetachedFromActivityForConfigChanges()

        val closedEvents = events.filter { it.method == Media3Protocol.EVENT_CLOSED }.map { it.arguments as Map<*, *> }
        assertEquals(1, closedEvents.size)
        val closed = closedEvents.single()
        assertEquals(6L, closed["sessionId"])
        assertEquals("closed", closed["reason"])
        assertEquals(12345L, closed["positionMs"])
        assertEquals(1.5, closed["speed"])
        assertEquals(ActivityInfo.SCREEN_ORIENTATION_SENSOR, activity.requestedOrientation)
        assertNull(view.parent)
        assertEquals(listenerCount - 1, globalLayoutListenerCount(observer))
        playback.close()
        playback.setLocked(true)
        assertEquals(1, events.count { it.method == Media3Protocol.EVENT_CLOSED })
        assertEquals(ActivityInfo.SCREEN_ORIENTATION_SENSOR, activity.requestedOrientation)

        val detached = open(7L)
        assertEquals(
            Media3Protocol.ERROR_DETACHED,
            assertThrows(FlutterException::class.java) { detached.value() }.code,
        )
        val replacement = Robolectric.buildActivity(Activity::class.java).setup().get()
        attachActivity(replacement, reattach = true, foreground = false)
        bridge.setActivityForeground(activity, true)
        assertEquals("rejectedForeground", (open(8L).value() as Map<*, *>)["status"])
        bridge.setActivityForeground(replacement, true)
        bridge.setActivityForeground(activity, false)
        val next = open(9L)
        assertEquals(mapOf("status" to "executed"), next.value())
        assertNull(playback.view.parent)
        replacement.setContentView(factory.create(replacement, 2, null).view)
        assertTrue(playback.view.isAttachedToWindow)
        bridge.onDetachedFromActivity()
        assertEquals(2, events.count { it.method == Media3Protocol.EVENT_CLOSED })
        Mockito.verify(registry, Mockito.times(1))
            .registerViewFactory(matching(String::class.java), matching(PlatformViewFactory::class.java))
        bridge.onDetachedFromEngine(binding)
        Mockito.verify(messenger).setMessageHandler(Media3Protocol.CHANNEL, null)
    }

    companion object {
        private fun <T> matching(type: Class<T>): T = Mockito.any(type)
        private fun <T> equalTo(value: T): T = Mockito.eq(value)
        private fun <T> capture(captor: ArgumentCaptor<T>): T = captor.capture()
    }
}
