package com.ironbodygym.ironbody_gym

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import org.json.JSONObject

// Frente push del staff: la infraestructura nativa del
// receptor, espejo de la de Clientes (NotifNativaComun)
// ADAPTADA al staff:
//  · GobiernoNativo con UNA sola familia («staff»): en
//    Gestión no hay centro de preferencias por familias
//    como en Clientes; el espejo conserva el mecanismo
//    (Dart lo vuelca; sin volcado manda el defecto:
//    suena = sí) y el canal de Android es el control
//    fino que el staff ya gobierna desde los ajustes.
//  · Sin franja de silencio: el push del staff NO se
//    difiere (Telegram sigue siendo el canal serio; el
//    push pinta cuando llega, con la prioridad que el
//    servidor fijó — HIGH solo si urgente).
//  · RegistroPushVistos y PushIdentidad: espejo exacto
//    (TTL 14 días, claves <tipo>_<id>_rev_<revision>).

object CanalesStaff {
    const val CANAL_STAFF = "avisos_staff"
    const val CANAL_STAFF_URGENTE = "avisos_staff_urgentes"

    /// El naranja de marca que tiñe el smallIcon en la
    /// bandeja (el mismo de Clientes).
    val COLOR_MARCA: Int = android.graphics.Color.rgb(0xFF, 0x6B, 0x00)

    /// G-INT-03: el canal manda sobre la prioridad del
    /// constructor en Android 8+ — con UN solo canal HIGH,
    /// todo aviso irrumpía con heads-up, sonido y
    /// vibración aunque el payload no fuera urgente. Hay
    /// DOS canales: el normal (IMPORTANCE_DEFAULT) y el
    /// urgente (IMPORTANCE_HIGH), y pintar elige según el
    /// payload. Función pura: testeable en JVM.
    fun canalPara(urgente: Boolean): String =
        if (urgente) CANAL_STAFF_URGENTE else CANAL_STAFF

    /// Crea AMBOS canales del push del staff. Se llama al
    /// arrancar la app (MainActivity) y, como red, antes
    /// de publicar: así los dos existen en los ajustes de
    /// Android antes del primer push. Android congela los
    /// atributos al crear el canal; ambos son nuevos en
    /// todo el parque (el frente push aún no se despliega).
    fun crear(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as NotificationManager
        val normal = NotificationChannel(
            CANAL_STAFF,
            "Avisos del equipo",
            NotificationManager.IMPORTANCE_DEFAULT
        ).apply {
            description = "Avisos del sistema para el equipo del gym"
        }
        nm.createNotificationChannel(normal)
        val urgente = NotificationChannel(
            CANAL_STAFF_URGENTE,
            "Avisos urgentes del equipo",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Avisos urgentes del sistema para el equipo del gym"
            val sonido = android.media.RingtoneManager
                .getDefaultUri(
                    android.media.RingtoneManager.TYPE_NOTIFICATION)
            val attrs = android.media.AudioAttributes.Builder()
                .setUsage(
                    android.media.AudioAttributes.USAGE_NOTIFICATION)
                .setContentType(
                    android.media.AudioAttributes
                        .CONTENT_TYPE_SONIFICATION)
                .build()
            setSound(sonido, attrs)
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 250, 120, 250)
        }
        nm.createNotificationChannel(urgente)
    }

    /// ¿Se puede publicar en el canal del staff? Espejo
    /// de puedePublicar de Clientes: permiso de Android
    /// 13+, notificaciones activas y canal no apagado.
    fun puedePublicar(context: Context, canalId: String): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (ContextCompat.checkSelfPermission(
                    context,
                    android.Manifest.permission.POST_NOTIFICATIONS
                ) != PackageManager.PERMISSION_GRANTED
            ) {
                return false
            }
        }
        if (!NotificationManagerCompat.from(context)
                .areNotificationsEnabled()
        ) {
            return false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = context.getSystemService(
                Context.NOTIFICATION_SERVICE
            ) as NotificationManager
            val canal = nm.getNotificationChannel(canalId)
            if (canal != null &&
                canal.importance ==
                    NotificationManager.IMPORTANCE_NONE
            ) {
                return false
            }
        }
        return true
    }
}

/// La apertura al tocar un push: PendingIntent a la
/// actividad principal con las banderas seguras (fuera
/// FLAG_ACTIVITY_CLEAR_TASK, lección N-06: con él, tocar
/// una notificación destruía la actividad viva). La ruta
/// del payload viaja como extra y MainActivity la deja
/// guardada para que Dart la consuma al reanudar.
object AperturaPush {
    const val EXTRA_RUTA = "ruta_notif"

    fun pendingIntent(
        context: Context,
        requestCode: Int,
        ruta: String?,
    ): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            if (!ruta.isNullOrEmpty()) putExtra(EXTRA_RUTA, ruta)
        }
        return PendingIntent.getActivity(
            context, requestCode, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or
                PendingIntent.FLAG_IMMUTABLE
        )
    }
}

/// F3 (espejo de Clientes): el registro persistente de
/// push ENTREGADOS — la deduplicación entre el push (que
/// pinta el servicio de FCM sin Dart) y lo que la app ya
/// enseñó por su bandeja interna. TTL de 14 días con
/// purga en la misma escritura; claves
/// <tipo>_<id>_rev_<revision> (la misma forma que la
/// idempotency_key del servidor) y marca de vista por
/// entidad con la REVISIÓN vista (G-INT-08: una revisión
/// más nueva que la vista sí se pinta).
object RegistroPushVistos {
    private const val PREFS = "ironbody_push_vistos"
    private const val CLAVE_MAPA = "mapa"
    private const val CLAVE_VISTAS = "vistas"
    private const val TTL_MS = 14L * 24 * 60 * 60 * 1000

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun leerMapa(context: Context): JSONObject {
        val crudo = prefs(context).getString(CLAVE_MAPA, null)
            ?: return JSONObject()
        return try {
            JSONObject(crudo)
        } catch (e: Exception) {
            JSONObject()
        }
    }

    /// Anota la entrega de [clave] (con purga de lo
    /// caducado en la misma escritura).
    @Synchronized
    fun marcar(context: Context, clave: String) {
        val ahora = System.currentTimeMillis()
        val mapa = leerMapa(context)
        val viejas = mutableListOf<String>()
        val claves = mapa.keys()
        while (claves.hasNext()) {
            val k = claves.next()
            if (ahora - mapa.optLong(k, 0L) > TTL_MS) {
                viejas.add(k)
            }
        }
        for (k in viejas) mapa.remove(k)
        mapa.put(clave, ahora)
        prefs(context).edit().putString(CLAVE_MAPA, mapa.toString())
            .apply()
    }

    /// ¿Ya se entregó ESTA revisión exacta?
    @Synchronized
    fun yaEntregado(context: Context, clave: String): Boolean {
        val mapa = leerMapa(context)
        if (!mapa.has(clave)) return false
        val cuando = mapa.optLong(clave, 0L)
        return vigente(cuando, System.currentTimeMillis())
    }

    /// C-18 (G-INT-14): la vigencia por TTL como decisión
    /// pura — una marca vive mientras su edad no supere
    /// los 14 días del registro. Testeable en JVM.
    fun vigente(ts: Long, ahora: Long): Boolean =
        ahora - ts <= TTL_MS

    /// ¿Hay ALGUNA entrega registrada de la entidad
    /// (cualquier revisión, o su marca de vista)?
    @Synchronized
    fun entregadoDeEntidad(
        context: Context,
        tipo: String,
        id: String,
    ): Boolean {
        val prefijo = "${tipo}_${id}_rev_"
        val mapa = leerMapa(context)
        val ahora = System.currentTimeMillis()
        val claves = mapa.keys()
        while (claves.hasNext()) {
            val k = claves.next()
            if (k.startsWith(prefijo) &&
                vigente(mapa.optLong(k, 0L), ahora)
            ) {
                return true
            }
        }
        return false
    }

    /// ¿La entidad tiene su marca de VISTA (la app ya la
    /// enseñó en su bandeja) y la revisión entrante NO es
    /// más nueva que la vista? Una revisión NUEVA de una
    /// entidad ya vista SÍ se pinta (contenido nuevo); la
    /// ya vista o una más vieja, no.
    /// G-INT-08: la marca guarda la REVISIÓN vista — antes
    /// era un sello sin revisión y bloqueaba cualquier
    /// revisión posterior durante todo el TTL, contra el
    /// diseño declarado de este mismo registro.
    @Synchronized
    fun entidadVista(
        context: Context,
        tipo: String,
        id: String,
        revisionEntrante: String,
    ): Boolean {
        val vistas = leerVistas(context)
        val entrada = vistas.optJSONObject("$tipo|$id")
            ?: return false
        val ts = entrada.optLong("ts", 0L)
        if (!vigente(ts, System.currentTimeMillis())) return false
        return revisionBloqueada(
            entrada.optString("rev", ""), revisionEntrante)
    }

    /// La decisión pura de la marca de vista: la entrante
    /// queda bloqueada si no es demostrablemente más
    /// nueva que la vista (numéricamente menor o igual, la
    /// misma sin números, o sin revisión que la acredite
    /// como nueva). Testeable en JVM, sin Context.
    fun revisionBloqueada(vista: String, entrante: String): Boolean {
        if (entrante.isEmpty()) return true
        val v = vista.toLongOrNull()
        val e = entrante.toLongOrNull()
        if (v != null && e != null) return e <= v
        return entrante == vista
    }

    /// Escribe la marca de vista de una entidad con la
    /// revisión que la app enseñó (la purga por TTL va en
    /// la misma escritura, como en marcar).
    @Synchronized
    fun marcarVista(
        context: Context,
        tipo: String,
        id: String,
        revision: String,
    ) {
        val ahora = System.currentTimeMillis()
        val vistas = leerVistas(context)
        val claves = vistas.keys()
        val viejas = mutableListOf<String>()
        while (claves.hasNext()) {
            val k = claves.next()
            val ts = vistas.optJSONObject(k)?.optLong("ts", 0L) ?: 0L
            if (ahora - ts > TTL_MS) viejas.add(k)
        }
        for (k in viejas) vistas.remove(k)
        vistas.put("$tipo|$id", JSONObject()
            .put("rev", revision)
            .put("ts", ahora))
        prefs(context).edit()
            .putString(CLAVE_VISTAS, vistas.toString()).apply()
    }

    private fun leerVistas(context: Context): JSONObject {
        val crudo = prefs(context).getString(CLAVE_VISTAS, null)
            ?: return JSONObject()
        return try {
            JSONObject(crudo)
        } catch (e: Exception) {
            JSONObject()
        }
    }

    /// La marca de «esta entidad ya se vio en la app»:
    /// la escribe Dart y la lee el servicio de FCM.
    fun claveVistaDeEntidad(tipo: String, id: String): String =
        "${tipo}_${id}_rev_visto"

    fun claveExacta(tipo: String, id: String, revision: String): String =
        "${tipo}_${id}_rev_${revision}"
}

/// F1 adaptado al staff: el GOBIERNO nativo de los avisos
/// que llegan SIN la app abierta. El espejo guarda el
/// «suena» por familia; en Gestión hay UNA familia
/// («staff»). Dart lo vuelca cuando exista un ajuste que
/// lo gobierne; sin volcado manda el defecto (suena =
/// sí). El logout lo resetea.
object GobiernoNativo {
    private const val PREFS = "ironbody_gobierno_nativo"
    private const val PREFIJO_SUENA = "suena_"

    /// La única familia del push en Gestión.
    const val FAMILIA_STAFF = "staff"

    /// C-18 (G-INT-14): la clave de preferencia de cada
    /// familia, como función pura — es el contrato de
    /// almacén entre el volcado de Dart y la lectura del
    /// servicio de FCM. Testeable en JVM.
    fun claveSuena(familia: String): String =
        "$PREFIJO_SUENA$familia"

    fun guardarSuena(context: Context, familia: String, suena: Boolean) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putBoolean(claveSuena(familia), suena).apply()
    }

    /// ¿La familia puede SONAR fuera de la app? Sin
    /// volcado previo, el defecto es SÍ.
    fun suenaFamilia(context: Context, familia: String): Boolean {
        val p = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        return p.getBoolean(claveSuena(familia), true)
    }

    /// Reset del logout: fuera el gobierno de la cuenta
    /// que sale (la siguiente vuelca el suyo al montar).
    fun resetear(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().clear().apply()
    }
}

/// C-18 (G-INT-14): la decisión de pintado de
/// onMessageReceived como función PURA sobre sus cuatro
/// guardas — el servicio lee el estado (registro,
/// gobierno, canales) y esta función decide; así la
/// tabla de verdad se prueba en JVM sin Context ni
/// Firebase. El orden de las guardas no cambia la
/// decisión (son lecturas sin efectos); la anotación de
/// la entrega sigue haciéndola el servicio DESPUÉS de
/// decidir y ANTES de pintar.
object DecisionPush {
    fun debePintar(
        yaEntregado: Boolean,
        entidadVista: Boolean,
        suenaFamilia: Boolean,
        puedePublicar: Boolean,
    ): Boolean =
        !yaEntregado && !entidadVista && suenaFamilia &&
            puedePublicar
}

/// F4 (espejo de Clientes): la identidad push del
/// APARATO — installation_id propio y persistente (UUID
/// v4 en prefs nativas) y el token vigente/pendiente de
/// registro. MainActivity lo expone a Dart por el canal;
/// el registro contra el servidor lo hace Dart con la
/// sesión del staff (RPC preparada, sin desplegar).
object PushIdentidad {
    private const val PREFS = "ironbody_push"
    private const val CLAVE_INSTALACION = "installation_id"
    private const val CLAVE_TOKEN = "token_pendiente"
    private const val CLAVE_RUTA = "ruta_pendiente"

    fun installationId(context: Context): String {
        val p = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val existente = p.getString(CLAVE_INSTALACION, null)
        if (!existente.isNullOrEmpty()) return existente
        val nuevo = java.util.UUID.randomUUID().toString()
        p.edit().putString(CLAVE_INSTALACION, nuevo).apply()
        return nuevo
    }

    fun guardarTokenPendiente(context: Context, token: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putString(CLAVE_TOKEN, token).apply()
    }

    fun tokenPendiente(context: Context): String? =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(CLAVE_TOKEN, null)

    /// La ruta del último push tocado (la deja
    /// MainActivity al abrir por la notificación).
    fun guardarRutaPendiente(context: Context, ruta: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putString(CLAVE_RUTA, ruta).apply()
    }

    /// Lee Y BORRA la ruta pendiente: se consume una vez.
    fun consumirRutaPendiente(context: Context): String? {
        val p = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val ruta = p.getString(CLAVE_RUTA, null)
        if (ruta != null) {
            p.edit().remove(CLAVE_RUTA).apply()
        }
        return ruta
    }
}
