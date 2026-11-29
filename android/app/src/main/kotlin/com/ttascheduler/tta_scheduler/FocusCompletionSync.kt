package com.ttascheduler.tta_scheduler

import android.content.Context
import android.content.SharedPreferences
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import com.google.firebase.FirebaseApp
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.SetOptions
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.ZoneId
import java.util.UUID

/** Same date document and per-device fields as the Windows client. */
internal object FocusCompletionSync {
    private const val PREFIX = "state_"
    private val field = Regex("^p(\\d+)_([a-f0-9]{32})$")
    private val legacyField = Regex("^l(\\d+)$")
    private val handler = Handler(Looper.getMainLooper())
    private var app: Context? = null
    private var day: String? = null
    private var listener: ListenerRegistration? = null
    private var inFlight = false
    private var retryAfter = 0L
    private val tick = Runnable { app?.let { start(it) } }
    internal var allowNetwork = true

    private data class Operation(val stamp: Long, val done: Boolean, val writer: String)
    private data class State(val fields: MutableMap<String, Any>, val pending: MutableSet<String>)
    private val states = mutableMapOf<String, State>()

    fun prefs(context: Context) = context.getSharedPreferences("tta_completion_sync", Context.MODE_PRIVATE)
    fun today(time: Long) = Instant.ofEpochMilli(time).atZone(ZoneId.systemDefault()).toLocalDate().toString()

    private fun database(context: Context): FirebaseFirestore? {
        if (!allowNetwork || FirebaseApp.getApps(context).isEmpty()) return null
        return FirebaseFirestore.getInstance()
    }

    private fun document(db: FirebaseFirestore, date: String) = db.collection("schedules")
        .document("user_default").collection("entries").document("completion-$date")

    private fun operation(encoded: Any?, writer: String = ""): Operation? {
        val parts = (encoded as? String)?.split(':') ?: return null
        if (parts.size != 2 || (parts[1] != "0" && parts[1] != "1")) return null
        val stamp = parts[0].toLongOrNull()?.takeIf { it >= 0 } ?: return null
        return Operation(stamp, parts[1] == "1", writer)
    }

    private fun merge(fields: MutableMap<String, Any>, incoming: Map<String, Any?>) {
        for ((key, value) in incoming) {
            if (legacyField.matches(key) && value == true) fields[key] = true
            else if (field.matches(key) && value is String) {
                val next = operation(value) ?: continue
                if (next.stamp > (operation(fields[key])?.stamp ?: -1L)) fields[key] = value
            }
        }
    }

    private fun load(context: Context, date: String): State = states.getOrPut(date) {
        val state = State(mutableMapOf(), mutableSetOf())
        val raw = prefs(context).getString("$PREFIX$date", null) ?: return@getOrPut state
        try {
            val parsed = JSONObject(raw)
            val fields = parsed.getJSONObject("fields")
            merge(state.fields, fields.keys().asSequence().associateWith { fields.opt(it) })
            val pending = parsed.getJSONArray("pending")
            for (index in 0 until pending.length()) {
                val key = pending.optString(index)
                if (state.fields.containsKey(key)) state.pending.add(key)
            }
        } catch (_: org.json.JSONException) {
            // A malformed cache can be recovered from the cloud.
        }
        state
    }

    private fun persist(context: Context, date: String, state: State): Boolean = prefs(context).edit()
        .putString("$PREFIX$date", JSONObject().put("fields", JSONObject(state.fields))
            .put("pending", JSONArray(state.pending)).toString()).commit()

    private fun latest(fields: Map<String, Any>): Map<Int, Operation> {
        val result = mutableMapOf<Int, Operation>()
        for ((key, value) in fields) {
            val match = field.matchEntire(key) ?: continue
            val id = match.groupValues[1].toIntOrNull() ?: continue
            val candidate = operation(value, match.groupValues[2]) ?: continue
            val previous = result[id]
            if (previous == null || candidate.stamp > previous.stamp ||
                (candidate.stamp == previous.stamp && candidate.writer > previous.writer)) result[id] = candidate
        }
        return result
    }

    @Synchronized fun completed(context: Context, date: String): Set<Int> {
        if (date != day) start(context)
        val fields = load(context, date).fields
        val explicit = latest(fields)
        val migrated = fields.keys.mapNotNull { legacyField.matchEntire(it)?.groupValues?.get(1)?.toIntOrNull() }
        return explicit.filterValues { it.done }.keys + migrated.filterNot(explicit::containsKey)
    }

    @Synchronized fun set(context: Context, date: String, id: Int, done: Boolean) {
        start(context)
        val state = load(context, date)
        val store = prefs(context)
        val writer = store.getString("writer", null) ?: UUID.randomUUID().toString().replace("-", "").also {
            check(store.edit().putString("writer", it).commit())
        }
        val key = "p${id}_$writer"
        val stamp = maxOf(System.currentTimeMillis(), (latest(state.fields)[id]?.stamp ?: 0L) + 1L)
        val old = state.fields.put(key, "$stamp:${if (done) 1 else 0}")
        val wasPending = !state.pending.add(key)
        if (!persist(context, date, state)) {
            if (old == null) state.fields.remove(key) else state.fields[key] = old
            if (!wasPending) state.pending.remove(key)
            error("Cannot save checklist change")
        }
        database(context)?.let { flush(context, it) }
    }

    @Synchronized fun start(context: Context) {
        val owner = context.applicationContext
        val date = FocusRuntime.activeSection(owner, ScheduleRuntime.clock())
        app = owner
        if (day != date) {
            listener?.remove()
            listener = null
            day = date
            prefs(owner).all.keys.filter { it.startsWith(PREFIX) }.forEach { load(owner, it.removePrefix(PREFIX)) }
            val old = states.filter { (key, value) -> key < date && value.pending.isEmpty() }.keys
            for (key in old) {
                prefs(owner).edit().remove("$PREFIX$key").apply()
                states.remove(key)
            }
        }
        val legacy = owner.getSharedPreferences("tta_focus", Context.MODE_PRIVATE)
        val state = load(owner, date)
        val additions = if (legacy.getString("day", null) == date) {
            legacy.getStringSet("completed", emptySet()).orEmpty().mapNotNull(String::toIntOrNull)
                .map { "l$it" }.filterNot(state.fields::containsKey)
        } else emptyList()
        for (key in additions) {
            state.fields[key] = true
            state.pending.add(key)
        }
        if (additions.isNotEmpty() && !persist(owner, date, state)) {
            for (key in additions) {
                state.fields.remove(key)
                state.pending.remove(key)
            }
        }
        val db = database(owner) ?: return
        if (listener == null) {
            listener = document(db, date).addSnapshotListener { snapshot, error ->
                synchronized(this) {
                    if (day != date) return@addSnapshotListener
                    if (error != null) {
                        listener?.remove()
                        listener = null
                        return@addSnapshotListener
                    }
                    val incoming = snapshot?.data ?: return@addSnapshotListener
                    applySnapshot(owner, date, incoming)
                }
            }
        }
        flush(owner, db)
        handler.removeCallbacks(tick)
        handler.postDelayed(tick, 15_000L)
    }

    @Synchronized internal fun applySnapshot(context: Context, date: String, incoming: Map<String, Any?>) {
        val state = load(context, date)
        val before = state.fields.toMap()
        merge(state.fields, incoming)
        if (before != state.fields) {
            persist(context, date, state)
            if (day == date) FocusRuntime.cancelBlockNoticeIfDone(context)
        }
    }

    private fun flush(context: Context, db: FirebaseFirestore) {
        if (inFlight || retryAfter > SystemClock.elapsedRealtime()) return
        val (date, state) = states.entries.firstOrNull { it.value.pending.isNotEmpty() } ?: return
        val outgoing = state.pending.associateWith { state.fields.getValue(it) }
        inFlight = true
        document(db, date).set(outgoing, SetOptions.merge()).addOnCompleteListener { task ->
            synchronized(this) {
                inFlight = false
                if (task.isSuccessful) {
                    for ((key, value) in outgoing) {
                        if (state.fields[key] == value) state.pending.remove(key)
                    }
                    persist(context, date, state)
                } else retryAfter = SystemClock.elapsedRealtime() + 15_000L
                flush(context, db)
            }
        }
    }

    @Synchronized internal fun clearForTests() {
        listener?.remove()
        listener = null
        handler.removeCallbacks(tick)
        states.clear()
        app = null
        day = null
        inFlight = false
        retryAfter = 0L
    }
}
