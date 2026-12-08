package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.sync.RealtimeProtocol
import de.pasukistudio.elyrabudget.sync.RealtimeProtocol.Event
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Test

class RealtimeProtocolTest {
    private val topic = "realtime:sync-1"

    @Test fun usesTheWebSocketAddress() = assertEquals(
        "wss://x.supabase.co/realtime/v1/websocket?apikey=k&vsn=1.0.0",
        RealtimeProtocol.url("https://x.supabase.co", "k"),
    )

    @Test fun joinAsksForAllChangesWithTheAccountsToken() {
        val message = Json.parseToJsonElement(RealtimeProtocol.join(topic, "jwt")).jsonObject
        assertEquals("phx_join", message.getValue("event").jsonPrimitive.content)
        val payload = message.getValue("payload").jsonObject
        assertEquals("jwt", payload.getValue("access_token").jsonPrimitive.content)
        val change = payload.getValue("config").jsonObject.getValue("postgres_changes").jsonArray.single().jsonObject
        assertEquals("*", change.getValue("event").jsonPrimitive.content)
        assertEquals("public", change.getValue("schema").jsonPrimitive.content)
    }

    @Test fun readsChangesAndRefusals() {
        fun event(name: String, payload: String = "{}", of: String = topic) =
            RealtimeProtocol.read("""{"topic":"$of","event":"$name","payload":$payload,"ref":null}""", topic)
        assertEquals(Event.CHANGE, event("postgres_changes"))
        assertEquals(Event.CLOSED, event("phx_error"))
        assertEquals(Event.CLOSED, event("phx_reply", """{"status":"error"}"""))
        assertEquals(Event.OTHER, event("phx_reply", """{"status":"ok"}"""))
        assertEquals(Event.OTHER, event("postgres_changes", of = "phoenix"))
        assertEquals(Event.OTHER, RealtimeProtocol.read("kein JSON", topic))
    }
}
