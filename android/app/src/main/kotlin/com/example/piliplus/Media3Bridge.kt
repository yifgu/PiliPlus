package com.example.piliplus

import android.app.Activity
import android.content.Context
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

internal class Media3Bridge(
    private val createSession: (
        Activity, Media3Request, (Media3Event) -> Unit, (Media3Event.Closed) -> Unit,
    ) -> Media3Session = ::Media3Session,
) : FlutterPlugin, ActivityAware {
    private lateinit var channel: MethodChannel
    private var activity: Activity? = null
    private var activityForeground = false
    private var session: Media3Session? = null
    private var container: FrameLayout? = null

    private val viewFactory = object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
        override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
            val host = FrameLayout(context)
            container = host
            attach()
            return object : PlatformView {
                override fun getView(): View = host

                override fun dispose() {
                    host.removeAllViews()
                    if (container === host) container = null
                }
            }
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, Media3Protocol.CHANNEL)
        check(binding.platformViewRegistry.registerViewFactory(
            Media3Protocol.VIEW_TYPE, viewFactory,
        )) { "Media3 platform view factory is already registered" }
        channel.setMethodCallHandler(::handle)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        detachActivity()
        channel.setMethodCallHandler(null)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        detachActivity()
    }

    override fun onDetachedFromActivity() {
        detachActivity()
    }

    private fun detachActivity() {
        activityForeground = false
        session?.close()
        container = null
        activity = null
    }

    fun setActivityForeground(owner: Activity, foreground: Boolean) {
        if (activity !== owner) return
        activityForeground = foreground
        session?.setForeground(foreground)
    }

    private fun attach() {
        val host = container ?: return
        val view = session?.view ?: return
        (view.parent as? ViewGroup)?.removeView(view)
        host.addView(view, FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT,
        ))
    }

    private fun activeSession(sessionId: Long, result: MethodChannel.Result): Media3Session? {
        val active = session
        if (active == null || active.sessionId != sessionId) {
            result.success(Media3CommandResult.staleSession("Media3 session is not active").toMap())
            return null
        }
        return active
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            Media3Protocol.METHOD_OPEN -> {
                val activity = activity
                if (activity == null) {
                    result.error(Media3Protocol.ERROR_DETACHED, "Flutter activity is not attached", null)
                    return
                }
                if (!activityForeground) {
                    result.success(
                        Media3CommandResult.rejectedForeground("Media3 requires a foreground activity").toMap(),
                    )
                    return
                }
                if (session != null) {
                    result.error(Media3Protocol.ERROR_BUSY, "Media3 is already open", null)
                    return
                }
                val request = try {
                    Media3Request.parse(call.arguments)
                } catch (error: Media3ProtocolException) {
                    result.error(error.code, error.message, null)
                    return
                } catch (error: IllegalArgumentException) {
                    result.error(Media3Protocol.ERROR_INVALID_SOURCE, error.message, null)
                    return
                } catch (error: java.net.URISyntaxException) {
                    result.error(Media3Protocol.ERROR_INVALID_SOURCE, error.message, null)
                    return
                }
                lateinit var playback: Media3Session
                playback = createSession(
                    activity,
                    request,
                    { event -> channel.invokeMethod(event.method, event.toMap()) },
                    { closedEvent ->
                        if (session === playback) session = null
                        channel.invokeMethod(closedEvent.method, closedEvent.toMap())
                    },
                )
                session = playback
                attach()
                playback.setForeground(activityForeground)
                result.success(Media3CommandResult.executed().toMap())
                playback.start()
            }
            Media3Protocol.METHOD_CLOSE -> {
                val sessionId = try {
                    Media3Protocol.parseSessionId(call.arguments)
                } catch (error: Media3ProtocolException) {
                    result.error(error.code, error.message, null)
                    return
                }
                val active = activeSession(sessionId, result) ?: return
                active.close()
                result.success(Media3CommandResult.executed().toMap())
            }
            Media3Protocol.METHOD_PAUSE -> {
                val sessionId = try {
                    Media3Protocol.parseSessionId(call.arguments)
                } catch (error: Media3ProtocolException) {
                    result.error(error.code, error.message, null)
                    return
                }
                val active = activeSession(sessionId, result) ?: return
                active.pause()
                result.success(Media3CommandResult.executed().toMap())
            }
            Media3Protocol.METHOD_PLAY -> {
                val sessionId = try {
                    Media3Protocol.parseSessionId(call.arguments)
                } catch (error: Media3ProtocolException) {
                    result.error(error.code, error.message, null)
                    return
                }
                val active = activeSession(sessionId, result) ?: return
                result.success(active.play().toMap())
            }
            Media3Protocol.METHOD_LOCK -> {
                val (sessionId, locked) = try {
                    Media3Protocol.parseLockCommand(call.arguments)
                } catch (error: Media3ProtocolException) {
                    result.error(error.code, error.message, null)
                    return
                }
                val active = activeSession(sessionId, result) ?: return
                active.setLocked(locked)
                result.success(Media3CommandResult.executed().toMap())
            }
            Media3Protocol.METHOD_SEEK -> {
                val (sessionId, positionMs) = try {
                    Media3Protocol.parseSeekCommand(call.arguments)
                } catch (error: Media3ProtocolException) {
                    result.error(error.code, error.message, null)
                    return
                }
                val active = activeSession(sessionId, result) ?: return
                active.seek(positionMs)
                result.success(Media3CommandResult.executed().toMap())
            }
            Media3Protocol.METHOD_SPEED -> {
                val (sessionId, speed) = try {
                    Media3Protocol.parseSpeedCommand(call.arguments)
                } catch (error: Media3ProtocolException) {
                    result.error(error.code, error.message, null)
                    return
                }
                val active = activeSession(sessionId, result) ?: return
                active.setSpeed(speed)
                result.success(Media3CommandResult.executed().toMap())
            }
            else -> result.notImplemented()
        }
    }

    companion object {
        fun forEngine(engine: FlutterEngine): Media3Bridge {
            if (!engine.plugins.has(Media3Bridge::class.java)) {
                engine.plugins.add(Media3Bridge())
            }
            return engine.plugins.get(Media3Bridge::class.java) as Media3Bridge
        }
    }
}
