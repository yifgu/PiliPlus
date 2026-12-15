package com.example.piliplus

internal class Media3ProtocolException(
    val code: String,
    override val message: String,
) : IllegalArgumentException(message)

internal enum class Media3CommandStatus(val wireName: String) {
    EXECUTED("executed"),
    REJECTED_FOREGROUND("rejectedForeground"),
    UNSUPPORTED("unsupported"),
    STALE_SESSION("staleSession"),
}

internal data class Media3CommandResult(
    val status: Media3CommandStatus,
    val message: String? = null,
) {
    fun toMap(): Map<String, Any?> = if (message != null) {
        mapOf("status" to status.wireName, "message" to message)
    } else {
        mapOf("status" to status.wireName)
    }

    companion object {
        fun executed() = Media3CommandResult(Media3CommandStatus.EXECUTED)

        fun rejectedForeground(message: String) =
            Media3CommandResult(Media3CommandStatus.REJECTED_FOREGROUND, message)

        fun unsupported(message: String) =
            Media3CommandResult(Media3CommandStatus.UNSUPPORTED, message)

        fun staleSession(message: String) =
            Media3CommandResult(Media3CommandStatus.STALE_SESSION, message)
    }
}

internal enum class Media3SeekReason(val wireName: String) {
    SEEK("seek"),
    SEEK_ADJUSTMENT("seekAdjustment"),
}

internal enum class Media3CloseReason(val wireName: String) {
    COMPLETED("completed"),
    CLOSED("closed"),
    FAILED("failed"),
}

internal sealed class Media3Event(val method: String) {
    abstract val sessionId: Long
    abstract fun toMap(): Map<String, Any?>

    data class Ready(
        override val sessionId: Long,
    ) : Media3Event(Media3Protocol.EVENT_READY) {
        override fun toMap(): Map<String, Any?> = mapOf(
            "sessionId" to sessionId,
        )
    }

    data class Snapshot(
        override val sessionId: Long,
        val positionMs: Long,
        val durationMs: Long?,
        val speed: Double,
        val effectiveSpeed: Double,
        val temporarySpeedBoost: Boolean,
        val playing: Boolean,
        val buffering: Boolean,
    ) : Media3Event(Media3Protocol.EVENT_SNAPSHOT) {
        override fun toMap(): Map<String, Any?> = mapOf(
            "sessionId" to sessionId,
            "positionMs" to positionMs,
            "durationMs" to durationMs,
            "speed" to speed,
            "effectiveSpeed" to effectiveSpeed,
            "temporarySpeedBoost" to temporarySpeedBoost,
            "playing" to playing,
            "buffering" to buffering,
        )
    }

    data class Seek(
        override val sessionId: Long,
        val positionMs: Long,
        val reason: Media3SeekReason,
    ) : Media3Event(Media3Protocol.EVENT_SEEK) {
        override fun toMap(): Map<String, Any?> = mapOf(
            "sessionId" to sessionId,
            "positionMs" to positionMs,
            "reason" to reason.wireName,
        )
    }

    data class Lock(
        override val sessionId: Long,
        val locked: Boolean,
    ) : Media3Event(Media3Protocol.EVENT_LOCK) {
        override fun toMap(): Map<String, Any?> = mapOf(
            "sessionId" to sessionId,
            "locked" to locked,
        )
    }

    data class Fullscreen(
        override val sessionId: Long,
    ) : Media3Event(Media3Protocol.EVENT_FULLSCREEN) {
        override fun toMap(): Map<String, Any?> = mapOf(
            "sessionId" to sessionId,
        )
    }

    data class Back(
        override val sessionId: Long,
    ) : Media3Event(Media3Protocol.EVENT_BACK) {
        override fun toMap(): Map<String, Any?> = mapOf(
            "sessionId" to sessionId,
        )
    }

    data class Closed(
        override val sessionId: Long,
        val reason: Media3CloseReason,
        val positionMs: Long,
        val durationMs: Long?,
        val speed: Double,
        val error: String? = null,
    ) : Media3Event(Media3Protocol.EVENT_CLOSED) {
        override fun toMap(): Map<String, Any?> = buildMap {
            put("sessionId", sessionId)
            put("reason", reason.wireName)
            put("positionMs", positionMs)
            put("durationMs", durationMs)
            put("speed", speed)
            if (error != null) put("error", error)
        }
    }
}

internal object Media3Protocol {
    const val CHANNEL = "com.example.piliplus/media3"
    const val VIEW_TYPE = "com.example.piliplus/media3_view"

    const val METHOD_OPEN = "open"
    const val METHOD_PLAY = "play"
    const val METHOD_PAUSE = "pause"
    const val METHOD_SEEK = "seek"
    const val METHOD_SPEED = "speed"
    const val METHOD_LOCK = "lock"
    const val METHOD_CLOSE = "close"

    const val EVENT_READY = "ready"
    const val EVENT_SNAPSHOT = "snapshot"
    const val EVENT_SEEK = "seek"
    const val EVENT_LOCK = "lock"
    const val EVENT_FULLSCREEN = "fullscreen"
    const val EVENT_BACK = "back"
    const val EVENT_CLOSED = "closed"

    const val ERROR_DETACHED = "detached"
    const val ERROR_BUSY = "busy"
    const val ERROR_INVALID_SESSION = "invalid_session"
    const val ERROR_INVALID_SOURCE = "invalid_source"
    const val ERROR_INVALID_POSITION = "invalid_position"
    const val ERROR_INVALID_SPEED = "invalid_speed"
    const val ERROR_INVALID_LOCK = "invalid_lock"

    fun parseSessionIdValue(value: Any?): Long {
        if (value !is Int && value !is Long) {
            throw Media3ProtocolException(ERROR_INVALID_SESSION, "Invalid Media3 session ID")
        }
        val sessionId = (value as Number).toLong()
        if (sessionId <= 0) {
            throw Media3ProtocolException(ERROR_INVALID_SESSION, "Invalid Media3 session ID")
        }
        return sessionId
    }

    fun parseSessionId(arguments: Any?): Long {
        val map = arguments as? Map<*, *>
            ?: throw Media3ProtocolException(ERROR_INVALID_SESSION, "Missing Media3 command arguments")
        return parseSessionIdValue(map["sessionId"])
    }

    fun parseSeekCommand(arguments: Any?): Pair<Long, Long> {
        val sessionId = parseSessionId(arguments)
        val map = arguments as Map<*, *>
        val rawPosition = map["positionMs"]
        if (rawPosition !is Int && rawPosition !is Long) {
            throw Media3ProtocolException(ERROR_INVALID_POSITION, "Invalid playback position")
        }
        val positionMs = (rawPosition as Number).toLong()
        if (positionMs < 0) {
            throw Media3ProtocolException(ERROR_INVALID_POSITION, "Invalid playback position")
        }
        return sessionId to positionMs
    }

    fun parseSpeedCommand(arguments: Any?): Pair<Long, Float> {
        val sessionId = parseSessionId(arguments)
        val map = arguments as Map<*, *>
        val speed = (map["speed"] as? Number)?.toFloat()
        if (speed == null || !speed.isFinite() || speed <= 0f) {
            throw Media3ProtocolException(ERROR_INVALID_SPEED, "Invalid playback speed")
        }
        return sessionId to speed
    }

    fun parseLockCommand(arguments: Any?): Pair<Long, Boolean> {
        val sessionId = parseSessionId(arguments)
        val map = arguments as Map<*, *>
        val locked = map["locked"] as? Boolean
            ?: throw Media3ProtocolException(ERROR_INVALID_LOCK, "Invalid controls lock state")
        return sessionId to locked
    }
}
