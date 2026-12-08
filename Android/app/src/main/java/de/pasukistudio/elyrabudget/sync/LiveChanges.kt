package de.pasukistudio.elyrabudget.sync

import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import java.util.concurrent.TimeUnit

/** Die Nachrichten des Live-Kanals (Supabase Realtime, Phoenix-Protokoll 1.0.0). */
object RealtimeProtocol {
    enum class Event { CHANGE, CLOSED, OTHER }

    fun url(base: String, key: String): String = base.replaceFirst("http", "ws") + "/realtime/v1/websocket?apikey=$key&vsn=1.0.0"

    /** Alle Änderungen im Schema `public`; die Zeilenregeln begrenzen sie auf die eigenen Bereiche. */
    fun join(topic: String, token: String): String = message(topic, "phx_join", 1) {
        put(
            "config",
            buildJsonObject {
                put("postgres_changes", JsonArray(listOf(buildJsonObject { put("event", "*"); put("schema", "public") })))
            },
        )
        put("access_token", token)
    }

    fun heartbeat(ref: Int): String = message("phoenix", "heartbeat", ref) {}

    fun accessToken(topic: String, token: String, ref: Int): String = message(topic, "access_token", ref) { put("access_token", token) }

    fun read(text: String, topic: String): Event {
        val message = runCatching { Json.parseToJsonElement(text).jsonObject }.getOrNull() ?: return Event.OTHER
        if ((message["topic"] as? JsonPrimitive)?.content != topic) return Event.OTHER
        return when ((message["event"] as? JsonPrimitive)?.content) {
            "postgres_changes" -> Event.CHANGE
            "phx_close", "phx_error" -> Event.CLOSED
            // Abgelehnter Beitritt oder abgelehntes Token.
            "phx_reply" -> if (message["payload"]?.jsonObject?.get("status")?.jsonPrimitive?.content == "error") Event.CLOSED else Event.OTHER
            else -> Event.OTHER
        }
    }

    private fun message(topic: String, event: String, ref: Int, payload: JsonObjectBuilder.() -> Unit): String =
        JsonObject(
            mapOf(
                "topic" to JsonPrimitive(topic),
                "event" to JsonPrimitive(event),
                "payload" to buildJsonObject(payload),
                "ref" to JsonPrimitive(ref.toString()),
            ),
        ).toString()
}

/** Wie iOS `LiveSync.listenForServerChanges`: meldet, wenn der Server eine Änderung hat. */
class LiveChanges(http: OkHttpClient, private val url: String) {
    private val client = http.newBuilder().pingInterval(30, TimeUnit.SECONDS).build()

    /**
     * Eine Verbindung. Kehrt zurück, wenn sie endet oder [wanted] nicht mehr gilt;
     * Abbrechen der Coroutine schließt sie.
     */
    suspend fun listen(token: suspend () -> String, wanted: () -> Boolean, changed: () -> Unit): Unit = coroutineScope {
        val topic = "realtime:sync-${java.util.UUID.randomUUID()}"
        var sent = token()
        val incoming = Channel<RealtimeProtocol.Event>(Channel.UNLIMITED)
        val socket = client.newWebSocket(
            Request.Builder().url(url).build(),
            object : WebSocketListener() {
                override fun onMessage(webSocket: WebSocket, text: String) {
                    incoming.trySend(RealtimeProtocol.read(text, topic))
                }

                override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                    incoming.close()
                }

                override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                    incoming.close(t)
                }
            },
        )
        try {
            // Was vor dem Öffnen gesendet wird, hebt OkHttp auf.
            socket.send(RealtimeProtocol.join(topic, sent))
            val beat = launch {
                var ref = 2
                while (true) {
                    delay(HEARTBEAT_MS)
                    if (!wanted()) break
                    val current = token()
                    if (current != sent) {
                        socket.send(RealtimeProtocol.accessToken(topic, current, ref++))
                        sent = current
                    }
                    socket.send(RealtimeProtocol.heartbeat(ref++))
                }
                incoming.close()
            }
            for (event in incoming) {
                if (event == RealtimeProtocol.Event.CLOSED || !wanted()) break
                if (event == RealtimeProtocol.Event.CHANGE) changed()
            }
            beat.cancel()
        } finally {
            socket.cancel()
        }
    }

    private companion object {
        const val HEARTBEAT_MS = 25_000L
    }
}
