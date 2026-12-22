package com.ironbodygym.ironbody_gym

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.StatFs
import androidx.core.app.NotificationCompat
import okhttp3.Call
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.net.ConnectException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLException

// 1.45 · Porte del actualizador (§6 Paso 1 + §E) desde
// la canónica de GymCuba 0.4.2: el estado vivo de la descarga
// nativa, en memoria del proceso (el mismo patrón que
// EstadoAplicacionDelta): Dart lo sondea por el puente y
// persiste los desenlaces; el servicio escribe SOLO el
// progreso (bytes del tramo) en estado.json, por
// lectura-modificación-escritura que conserva el resto
// de claves — así el progreso sobrevive también a que
// el proceso de la app muera (Recientes) y la próxima
// apertura reconcilia contra la verdad de disco.
object EstadoDescargaNativa {
    const val EN_CURSO = "en_curso"
    const val COMPLETA = "completa"
    const val PAUSADA = "pausada"
    const val ERROR = "error"
    const val INACTIVA = "inactiva"
    const val CANCELADA = "cancelada"

    @Volatile var resultado: String = INACTIVA
    @Volatile var bytes: Long = 0
    @Volatile var total: Long = 0
    @Volatile var error: String? = null
    @Volatile var motivoPausa: String? = null
    @Volatile var pausaPedida: Boolean = false
    @Volatile var cancelacionPedida: Boolean = false

    @Synchronized
    fun intentarArrancar(): Boolean {
        if (resultado == EN_CURSO) return false
        resultado = EN_CURSO
        error = null
        motivoPausa = null
        pausaPedida = false
        cancelacionPedida = false
        return true
    }

    fun terminar(res: String, err: String?, motivo: String?) {
        resultado = res
        error = err
        motivoPausa = motivo
    }
}

// La descarga de UN tramo (el APK completo o el parche)
// en la pila de red real de Android (OkHttp): respeta el
// proxy/VPN del sistema por construcción, cancelar mata
// la llamada en el acto y el servicio en primer plano la
// mantiene viva con la app cerrada desde Recientes. La
// notificación del sistema (§E) pinta EL MISMO progreso
// que va a estado.json, con Pausar y Cancelar sobre el
// motor real; al pausar queda una notificación quieta
// con Reanudar (el servicio guarda sus parámetros en
// preferencias para poder reanudar sin Dart).
class DescargadorServicio : Service() {

    companion object {
        const val ACCION_INICIAR = "com.ironbodygym.ironbody_gym.descarga.INICIAR"
        const val ACCION_PAUSAR = "com.ironbodygym.ironbody_gym.descarga.PAUSAR"
        const val ACCION_CANCELAR = "com.ironbodygym.ironbody_gym.descarga.CANCELAR"
        const val EXTRA_URL = "url"
        const val EXTRA_RUTA_PARCIAL = "rutaParcial"
        const val EXTRA_RUTA_ESTADO = "rutaEstado"
        const val EXTRA_TAMANO = "tamanoBytes"
        const val EXTRA_ETAG = "etag"
        const val EXTRA_ES_PARCHE = "esParche"
        const val EXTRA_VERSION = "versionNombre"
        private const val CANAL_ID = "descarga_actualizacion"
        private const val NOTIF_ID = 2902
        private const val WAKELOCK_MS = 30 * 60 * 1000L
        private const val PREFS = "descarga_nativa"

        // 1.54 · Cura descargador (cadena B): retira lo
        // que mantiene REANUDABLE una sesión pausada —
        // los parámetros guardados en preferencias y la
        // notificación quieta con «Reanudar». Lo llama
        // el puente cuando Dart cancela una sesión que
        // ya está pausada (el servicio se detuvo: nadie
        // consumiría la bandera de cancelación, y sin
        // este retiro la notificación podía relanzar la
        // descarga sobre una carpeta ya descartada por
        // Dart, sin estado y sin supervisión).
        fun retirarSesionPausada(context: Context) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().clear().apply()
            val nm = context.getSystemService(
                Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.cancel(NOTIF_ID)
        }

        fun intentIniciar(
            context: Context,
            url: String,
            rutaParcial: String,
            rutaEstado: String,
            tamanoBytes: Long,
            etag: String?,
            esParche: Boolean,
            versionNombre: String?
        ): Intent = Intent(context, DescargadorServicio::class.java)
            .setAction(ACCION_INICIAR)
            .putExtra(EXTRA_URL, url)
            .putExtra(EXTRA_RUTA_PARCIAL, rutaParcial)
            .putExtra(EXTRA_RUTA_ESTADO, rutaEstado)
            .putExtra(EXTRA_TAMANO, tamanoBytes)
            .putExtra(EXTRA_ETAG, etag)
            .putExtra(EXTRA_ES_PARCHE, esParche)
            .putExtra(EXTRA_VERSION, versionNombre)
    }

    private var hilo: Thread? = null
    @Volatile private var llamada: Call? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(
        intent: Intent?,
        flags: Int,
        startId: Int
    ): Int {
        when (intent?.action) {
            ACCION_PAUSAR -> {
                EstadoDescargaNativa.pausaPedida = true
                llamada?.cancel()
                return START_NOT_STICKY
            }
            ACCION_CANCELAR -> {
                EstadoDescargaNativa.cancelacionPedida = true
                llamada?.cancel()
                return START_NOT_STICKY
            }
        }
        // INICIAR (también el Reanudar de la notificación
        // pausada, que llega sin extras: los parámetros
        // salen de las preferencias guardadas al iniciar).
        val url = intent?.getStringExtra(EXTRA_URL)
            ?: prefs().getString(EXTRA_URL, null)
        val rutaParcial = intent?.getStringExtra(EXTRA_RUTA_PARCIAL)
            ?: prefs().getString(EXTRA_RUTA_PARCIAL, null)
        val rutaEstado = intent?.getStringExtra(EXTRA_RUTA_ESTADO)
            ?: prefs().getString(EXTRA_RUTA_ESTADO, null)
        val tamano = intent?.getLongExtra(EXTRA_TAMANO, -1L)
            ?.takeIf { it > 0 }
            ?: prefs().getLong(EXTRA_TAMANO, -1L)
        val etag = intent?.getStringExtra(EXTRA_ETAG)
            ?: prefs().getString(EXTRA_ETAG, null)
        val esParche = intent?.getBooleanExtra(EXTRA_ES_PARCHE, false)
            ?: prefs().getBoolean(EXTRA_ES_PARCHE, false)
        val version = intent?.getStringExtra(EXTRA_VERSION)
            ?: prefs().getString(EXTRA_VERSION, null)
        if (url == null || rutaParcial == null || rutaEstado == null ||
            tamano <= 0 || !EstadoDescargaNativa.intentarArrancar()
        ) {
            if (EstadoDescargaNativa.resultado !=
                EstadoDescargaNativa.EN_CURSO
            ) {
                stopSelf()
            }
            return START_NOT_STICKY
        }
        guardarPrefs(url, rutaParcial, rutaEstado, tamano, etag,
            esParche, version)
        val parcial = File(rutaParcial)
        EstadoDescargaNativa.total = tamano
        EstadoDescargaNativa.bytes =
            if (parcial.exists()) parcial.length() else 0L
        asegurarCanal()
        val notif = construirNotificacionDescargando()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIF_ID, notif,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIF_ID, notif)
        }
        hilo = Thread {
            ejecutar(url, parcial, File(rutaEstado), tamano, etag,
                esParche, version)
        }.apply { isDaemon = true; start() }
        return START_NOT_STICKY
    }

    private fun prefs() =
        getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun guardarPrefs(
        url: String, rutaParcial: String, rutaEstado: String,
        tamano: Long, etag: String?, esParche: Boolean,
        version: String?
    ) {
        prefs().edit()
            .putString(EXTRA_URL, url)
            .putString(EXTRA_RUTA_PARCIAL, rutaParcial)
            .putString(EXTRA_RUTA_ESTADO, rutaEstado)
            .putLong(EXTRA_TAMANO, tamano)
            .putString(EXTRA_ETAG, etag)
            .putBoolean(EXTRA_ES_PARCHE, esParche)
            .putString(EXTRA_VERSION, version)
            .apply()
    }

    private fun ejecutar(
        url: String,
        parcial: File,
        archivoEstado: File,
        tamano: Long,
        etag: String?,
        esParche: Boolean,
        version: String?
    ) {
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        val wakeLock = pm.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK, "ironbody:descargador")
        var resultadoFinal = EstadoDescargaNativa.ERROR
        var errorFinal: String? = "sinConexion"
        var motivoFinal: String? = null
        try {
            wakeLock.acquire(WAKELOCK_MS)
            parcial.parentFile?.mkdirs()
            val cliente = OkHttpClient.Builder()
                .connectTimeout(30, TimeUnit.SECONDS)
                .readTimeout(45, TimeUnit.SECONDS)
                .writeTimeout(30, TimeUnit.SECONDS)
                .build()
            val r = descargarConReintento200(
                cliente, url, parcial, tamano, etag, esParche,
                archivoEstado)
            resultadoFinal = r.first
            errorFinal = r.second
            motivoFinal = r.third
        } catch (e: Exception) {
            resultadoFinal = EstadoDescargaNativa.ERROR
            errorFinal = "sinConexion:${e.javaClass.simpleName}"
        } finally {
            EstadoDescargaNativa.terminar(
                resultadoFinal, errorFinal, motivoFinal)
            if (wakeLock.isHeld) runCatching { wakeLock.release() }
            notificarDesenlace(resultadoFinal, version)
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
    }

    // Una pasada de red: devuelve (resultado, error,
    // motivoPausa). El 200 con rango pedido reintenta una
    // vez desde cero tras validar el espacio (P-37).
    private fun descargarConReintento200(
        cliente: OkHttpClient,
        url: String,
        parcial: File,
        tamano: Long,
        etag: String?,
        esParche: Boolean,
        archivoEstado: File
    ): Triple<String, String?, String?> {
        var reintento200 = false
        while (true) {
            val r = descargarUna(
                cliente, url, parcial, tamano, etag, esParche,
                archivoEstado, reintento200)
            if (r.first != "reintentar200") return r
            reintento200 = true
        }
    }

    private fun descargarUna(
        cliente: OkHttpClient,
        url: String,
        parcial: File,
        tamano: Long,
        etag: String?,
        esParche: Boolean,
        archivoEstado: File,
        esReintento200: Boolean
    ): Triple<String, String?, String?> {
        var offset = if (parcial.exists()) parcial.length() else 0L
        if (offset > tamano) {
            // El parcial no puede ser de este objeto: fuera.
            parcial.delete()
            offset = 0L
        }
        if (offset == tamano && tamano > 0) {
            return Triple(EstadoDescargaNativa.COMPLETA, null, null)
        }
        val peticion = Request.Builder().url(url).apply {
            // P1-R1: sin compresión transparente — el
            // cuerpo que se mide y se reanuda es el
            // objeto tal cual (Content-Length y rangos
            // honestos).
            header("Accept-Encoding", "identity")
            if (offset > 0) {
                header("Range", "bytes=$offset-")
                if (etag != null) header("If-Range", etag)
            }
        }.build()
        val call = cliente.newCall(peticion)
        llamada = call
        try {
            call.execute().use { resp ->
                when {
                    resp.code == 416 -> {
                        return if (offset == tamano) {
                            Triple(EstadoDescargaNativa.COMPLETA,
                                null, null)
                        } else {
                            parcial.delete()
                            Triple(EstadoDescargaNativa.ERROR,
                                "rangoInvalido:416", null)
                        }
                    }
                    resp.code == 401 || resp.code == 403 -> {
                        return Triple(EstadoDescargaNativa.ERROR,
                            "urlCaducada:${resp.code}", null)
                    }
                    resp.code == 200 && offset > 0 -> {
                        // El servidor ignoró el rango: se
                        // empieza de cero, validando antes
                        // el espacio para el objetivo entero.
                        val libre = StatFs(parcial.parent)
                            .availableBytes
                        if (libre < tamano) {
                            return Triple(EstadoDescargaNativa.ERROR,
                                "sinEspacio:200", null)
                        }
                        if (!esReintento200) {
                            parcial.delete()
                            return Triple("reintentar200", null, null)
                        }
                        // En el reintento ya no se borra de
                        // nuevo: se escribe encima desde 0.
                        offset = 0L
                        return escribirCuerpo(resp, parcial, 0L,
                            tamano, esParche, archivoEstado)
                    }
                    resp.code == 200 -> {
                        return escribirCuerpo(resp, parcial, 0L,
                            tamano, esParche, archivoEstado)
                    }
                    resp.code == 206 -> {
                        val rango = resp.header("Content-Range")
                        val inicio = rango
                            ?.substringAfter("bytes ")
                            ?.substringBefore("-")
                            ?.toLongOrNull()
                        if (inicio != offset) {
                            return Triple(EstadoDescargaNativa.ERROR,
                                "rangoInvalido:content-range", null)
                        }
                        val etagResp = resp.header("ETag")
                        if (etag != null && etagResp != null &&
                            normalizarEtag(etagResp) !=
                                normalizarEtag(etag)
                        ) {
                            return Triple(EstadoDescargaNativa.ERROR,
                                "etagCambiado:206", null)
                        }
                        return escribirCuerpo(resp, parcial, offset,
                            tamano, esParche, archivoEstado)
                    }
                    else -> {
                        return Triple(EstadoDescargaNativa.ERROR,
                            "http:${resp.code}", null)
                    }
                }
            }
        } catch (e: IOException) {
            // 1.47 (G147-03 · A5-02): la clasificación
            // REAL del fallo, ya en la etapa de conexión/
            // cabeceras (aquí aún no hay bytes nuevos:
            // jamás es un «corte»). Hasta la 1.46 TODO
            // IOException se disfrazaba de pausa «corte»
            // legítima: la app nunca enseñaba el error en
            // llano y la escalera de reintento se agotaba
            // contra un muro invisible.
            return when {
                EstadoDescargaNativa.cancelacionPedida ->
                    Triple(EstadoDescargaNativa.PAUSADA, null, "usuario")
                EstadoDescargaNativa.pausaPedida ->
                    Triple(EstadoDescargaNativa.PAUSADA, null, "usuario")
                e is SocketTimeoutException ->
                    Triple(EstadoDescargaNativa.ERROR,
                        "timeoutInactividad:nativo", null)
                e is UnknownHostException ||
                    e is ConnectException || e is SSLException ->
                    Triple(EstadoDescargaNativa.ERROR,
                        "sinConexion:${e.javaClass.simpleName}",
                        null)
                else ->
                    Triple(EstadoDescargaNativa.ERROR,
                        "sinConexion:${e.javaClass.simpleName}",
                        null)
            }
        } finally {
            llamada = null
        }
    }

    // 1.47 (G147-03 · A5-02): el fallo DURANTE el flujo
    // del cuerpo, con los bytes nuevos de ESTA pasada
    // a la vista: «corte» SOLO si hubo bytes nuevos
    // (la red cortó a mitad de camino); con cero bytes
    // nuevos es un ERROR con su clase — timeout de
    // inactividad o flujo vacío —, nunca una pausa
    // legítima disfrazada.
    private fun clasificarFalloFlujo(
        e: IOException,
        nuevos: Long
    ): Triple<String, String?, String?> {
        return when {
            EstadoDescargaNativa.cancelacionPedida ||
                EstadoDescargaNativa.pausaPedida ->
                Triple(EstadoDescargaNativa.PAUSADA, null, "usuario")
            nuevos > 0 ->
                Triple(EstadoDescargaNativa.PAUSADA, null, "corte")
            e is SocketTimeoutException ->
                Triple(EstadoDescargaNativa.ERROR,
                    "timeoutInactividad:nativo", null)
            else ->
                Triple(EstadoDescargaNativa.ERROR,
                    "flujoVacio:nativo", null)
        }
    }

    private fun escribirCuerpo(
        resp: okhttp3.Response,
        parcial: File,
        desde: Long,
        tamano: Long,
        esParche: Boolean,
        archivoEstado: File
    ): Triple<String, String?, String?> {
        // 1.47 (G147-03 · A5-02): sin cuerpo no hay
        // flujo: es un flujo vacío (ERROR), no una
        // pausa «corte».
        val cuerpo = resp.body ?: return Triple(
            EstadoDescargaNativa.ERROR, "flujoVacio:nativo", null)
        var escritos = desde
        RandomAccessFile(parcial, "rw").use { raf ->
            raf.setLength(desde)
            raf.seek(desde)
            val bufer = ByteArray(64 * 1024)
            var ultimoVolcado = System.currentTimeMillis()
            var sinVolcar = 0L
            try {
                cuerpo.byteStream().use { entrada ->
                    while (true) {
                        if (EstadoDescargaNativa.pausaPedida ||
                            EstadoDescargaNativa.cancelacionPedida
                        ) {
                            raf.fd.sync()
                            EstadoDescargaNativa.bytes = escritos
                            persistirProgreso(archivoEstado, escritos,
                                esParche)
                            return Triple(EstadoDescargaNativa.PAUSADA,
                                null, "usuario")
                        }
                        val leidos = entrada.read(bufer)
                        if (leidos < 0) break
                        if (leidos == 0) continue
                        raf.write(bufer, 0, leidos)
                        escritos += leidos
                        sinVolcar += leidos
                        EstadoDescargaNativa.bytes = escritos
                        val ahora = System.currentTimeMillis()
                        // Regla de la casa: el progreso se
                        // vuelca por tiempo (~500 ms) o por
                        // fracción pequeña (64 KB) — también en
                        // descargas chicas, desde el primer byte.
                        if (ahora - ultimoVolcado >= 500 ||
                            sinVolcar >= 64 * 1024
                        ) {
                            raf.fd.sync()
                            persistirProgreso(archivoEstado, escritos,
                                esParche)
                            actualizarNotificacion()
                            ultimoVolcado = ahora
                            sinVolcar = 0L
                        }
                    }
                }
            } catch (e: IOException) {
                // 1.47 (G147-03 · A5-02): el fallo del
                // flujo se clasifica con los bytes
                // nuevos de esta pasada a la vista, y el
                // progreso alcanzado se persiste igual.
                runCatching { raf.fd.sync() }
                EstadoDescargaNativa.bytes = escritos
                persistirProgreso(archivoEstado, escritos, esParche)
                return clasificarFalloFlujo(e, escritos - desde)
            }
            raf.fd.sync()
        }
        EstadoDescargaNativa.bytes = escritos
        persistirProgreso(archivoEstado, escritos, esParche)
        return if (escritos >= tamano) {
            Triple(EstadoDescargaNativa.COMPLETA, null, null)
        } else if (escritos > desde) {
            // EOF limpio antes del total CON bytes
            // nuevos: corte, no error.
            Triple(EstadoDescargaNativa.PAUSADA, null, "corte")
        } else {
            // EOF limpio sin UN byte nuevo: flujo vacío.
            Triple(EstadoDescargaNativa.ERROR,
                "flujoVacio:nativo", null)
        }
    }

    // El progreso a estado.json: lectura-modificación-
    // escritura atómica (tmp + rename) tocando SOLO los
    // bytes del tramo y el sello; el resto de claves del
    // estado de Dart se conserva tal cual.
    private fun persistirProgreso(
        archivoEstado: File,
        bytes: Long,
        esParche: Boolean
    ) {
        try {
            if (!archivoEstado.exists()) return
            val json = JSONObject(archivoEstado.readText())
            if (esParche) {
                json.put("parche_downloaded_bytes", bytes)
            } else {
                json.put("downloaded_bytes", bytes)
            }
            json.put("actualizado_en",
                java.time.OffsetDateTime.now(
                    java.time.ZoneOffset.UTC).toString())
            val tmp = File(archivoEstado.parentFile,
                "estado.json.tmp")
            tmp.writeText(json.toString())
            tmp.renameTo(archivoEstado)
        } catch (_: Exception) {
            // El progreso en disco es un espejo: si un
            // volcado falla, el siguiente lo repone; jamás
            // tumba la descarga.
        }
    }

    private fun normalizarEtag(etag: String): String =
        etag.trim().removePrefix("W/").trim('"')

    private fun asegurarCanal() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE)
            as NotificationManager
        if (nm.getNotificationChannel(CANAL_ID) == null) {
            nm.createNotificationChannel(
                NotificationChannel(
                    CANAL_ID,
                    "Descarga de actualizaciones",
                    NotificationManager.IMPORTANCE_LOW))
        }
    }

    private fun pendienteServicio(
        accion: String,
        codigo: Int
    ): PendingIntent {
        val intent = Intent(this, DescargadorServicio::class.java)
            .setAction(accion)
        return PendingIntent.getService(
            this, codigo, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or
                PendingIntent.FLAG_IMMUTABLE)
    }

    private fun construirNotificacionDescargando(): Notification {
        val total = EstadoDescargaNativa.total
        val bytes = EstadoDescargaNativa.bytes
        val pct = if (total > 0) {
            (bytes * 100 / total).toInt()
        } else {
            0
        }
        val abrir = PendingIntent.getActivity(
            this, 0,
            packageManager.getLaunchIntentForPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or
                PendingIntent.FLAG_IMMUTABLE)
        return NotificationCompat.Builder(this, CANAL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle("Descargando actualización")
            .setContentText("$pct % · ${textoMb(bytes)} de " +
                textoMb(total))
            .setProgress(100, pct, total <= 0)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(abrir)
            .addAction(
                android.R.drawable.ic_media_pause, "Pausar",
                pendienteServicio(ACCION_PAUSAR, 1))
            .addAction(
                android.R.drawable.ic_menu_close_clear_cancel,
                "Cancelar",
                pendienteServicio(ACCION_CANCELAR, 2))
            .build()
    }

    private fun actualizarNotificacion() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE)
            as NotificationManager
        nm.notify(NOTIF_ID, construirNotificacionDescargando())
    }

    // §E: los desenlaces también se anuncian — pausada
    // (con Reanudar), completa y fallida quedan en la
    // barra hasta que el usuario las atiende.
    private fun notificarDesenlace(resultado: String, version: String?) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE)
            as NotificationManager
        val abrir = PendingIntent.getActivity(
            this, 0,
            packageManager.getLaunchIntentForPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or
                PendingIntent.FLAG_IMMUTABLE)
        val v = version?.let { " $it" } ?: ""
        val builder = NotificationCompat.Builder(this, CANAL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentIntent(abrir)
            .setAutoCancel(true)
        when (resultado) {
            EstadoDescargaNativa.COMPLETA -> builder
                .setContentTitle("Actualización$v descargada")
                .setContentText(
                    "Abre la app para terminar de instalarla.")
            EstadoDescargaNativa.PAUSADA -> {
                builder
                    .setContentTitle("Descarga en pausa")
                    .setContentText(
                        "Lo bajado se queda guardado en el " +
                            "teléfono.")
                    .addAction(
                        android.R.drawable.ic_media_play, "Reanudar",
                        pendienteServicio(ACCION_INICIAR, 3))
            }
            else -> builder
                .setContentTitle("La descarga se detuvo")
                .setContentText(
                    "Abre la app para ver el motivo y " +
                        "reintentar.")
        }
        nm.notify(NOTIF_ID, builder.build())
    }

    private fun textoMb(bytes: Long): String {
        val mb = bytes / 1_000_000.0
        return String.format(
            java.util.Locale.US, "%.1f MB", mb)
            .replace('.', ',')
    }

    // P1-R3: Android mata el servicio dataSync si supera
    // su ventana (~6 h en Android 14+). Al avisar, el
    // estado persistido queda `pausada`/`corte` (la
    // próxima apertura reanuda por la escalera §B) y el
    // servicio se detiene él mismo, en vez de dejar un
    // `descargando` zombi en disco.
    override fun onTimeout(startId: Int, fgsType: Int) {
        EstadoDescargaNativa.cancelacionPedida = true
        llamada?.cancel()
        try {
            val ruta = prefs().getString(EXTRA_RUTA_ESTADO, null)
            val esParche =
                prefs().getBoolean(EXTRA_ES_PARCHE, false)
            if (ruta != null) {
                val f = File(ruta)
                if (f.exists()) {
                    val json = JSONObject(f.readText())
                    json.put("estado", "pausada")
                    json.put("motivo_pausa", "corte")
                    json.put("actualizado_en",
                        java.time.OffsetDateTime.now(
                            java.time.ZoneOffset.UTC).toString())
                    val tmp = File(f.parentFile,
                        "estado.json.tmp")
                    tmp.writeText(json.toString())
                    tmp.renameTo(f)
                }
            }
        } catch (_: Exception) {
            // La reconciliación de arranque también deja
            // pausada una descarga sin proceso: doble red.
        }
        EstadoDescargaNativa.terminar(
            EstadoDescargaNativa.PAUSADA, null, "corte")
        stopSelf()
    }

    override fun onDestroy() {
        hilo?.interrupt()
        super.onDestroy()
    }
}
