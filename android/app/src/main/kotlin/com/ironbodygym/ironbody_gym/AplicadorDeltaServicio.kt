package com.ironbodygym.ironbody_gym

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import java.io.File

// ACTUALIZADOR DELTA (1.3, diseño final §2.5, hallazgo
// N-10): la aplicación del parche corre en un
// ForegroundService tipo dataSync — con la pantalla
// apagada o la app en segundo plano, Android no mata
// el proceso a mitad de la reconstrucción (el banco B1
// lo prueba con la pantalla bloqueada 60 s). El estado
// vive en un objeto del proceso que el puente lee por
// sondeo: si el proceso muere entero, el estado vuelve
// a «inactiva» y Dart reconcilia por la fase
// persistida (intentosAplicacion), como manda el
// diseño.
object EstadoAplicacionDelta {
    const val INACTIVA = "inactiva"
    const val APLICANDO = "aplicando"
    const val TERMINADA = "terminada"
    const val ERROR = "error"
    const val CANCELADA = "cancelada"

    @Volatile
    var estado: String = INACTIVA

    @Volatile
    var porcentaje: Double = 0.0

    @Volatile
    var error: String? = null

    @Volatile
    var cancelacionPedida: Boolean = false

    @Synchronized
    fun intentarArrancar(): Boolean {
        if (estado == APLICANDO) return false
        estado = APLICANDO
        porcentaje = 0.0
        error = null
        cancelacionPedida = false
        return true
    }

    fun terminar(estadoFinal: String, errorFinal: String?) {
        estado = estadoFinal
        error = errorFinal
        if (estadoFinal == TERMINADA) porcentaje = 1.0
    }
}

class AplicadorDeltaServicio : Service() {

    companion object {
        const val EXTRA_ORIGEN = "rutaOrigen"
        const val EXTRA_PARCHE = "rutaParche"
        const val EXTRA_DESTINO = "rutaDestino"
        const val EXTRA_TAMANO = "tamanoDestinoBytes"
        private const val CANAL_ID = "actualizacion_app"
        private const val NOTIF_ID = 2901
        private const val WAKELOCK_MS = 10 * 60 * 1000L

        fun intent(
            context: Context,
            rutaOrigen: String,
            rutaParche: String,
            rutaDestino: String,
            tamanoDestinoBytes: Long
        ): Intent = Intent(context, AplicadorDeltaServicio::class.java)
            .putExtra(EXTRA_ORIGEN, rutaOrigen)
            .putExtra(EXTRA_PARCHE, rutaParche)
            .putExtra(EXTRA_DESTINO, rutaDestino)
            .putExtra(EXTRA_TAMANO, tamanoDestinoBytes)
    }

    private var hilo: Thread? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(
        intent: Intent?,
        flags: Int,
        startId: Int
    ): Int {
        val origen = intent?.getStringExtra(EXTRA_ORIGEN)
        val parche = intent?.getStringExtra(EXTRA_PARCHE)
        val destino = intent?.getStringExtra(EXTRA_DESTINO)
        val tamano = intent?.getLongExtra(EXTRA_TAMANO, -1L) ?: -1L
        if (origen == null || parche == null || destino == null ||
            tamano <= 0 || !EstadoAplicacionDelta.intentarArrancar()
        ) {
            // Sin extras o ya aplicando: no hay trabajo
            // nuevo; el sondeo de Dart lee el estado real.
            // Ojo: si YA se está aplicando, stopSelf
            // mataría la aplicación en curso — solo se
            // para el servicio cuando no hay ninguna.
            if (EstadoAplicacionDelta.estado !=
                EstadoAplicacionDelta.APLICANDO
            ) {
                stopSelf()
            }
            return START_NOT_STICKY
        }
        asegurarCanal()
        val notif = construirNotificacion(0.0)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIF_ID, notif,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIF_ID, notif)
        }
        hilo = Thread {
            ejecutar(origen, parche, destino, tamano)
        }.apply { isDaemon = true; start() }
        return START_NOT_STICKY
    }

    private fun ejecutar(
        rutaOrigen: String,
        rutaParche: String,
        rutaDestino: String,
        tamano: Long
    ) {
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        val wakeLock = pm.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "ironbody_gym:aplicador_delta")
        var ultimoAviso = -1
        try {
            // Timeout duro de 10 min: el wakelock jamás
            // se queda colgado aunque el hilo muera mal.
            wakeLock.acquire(WAKELOCK_MS)
            AplicadorParche.aplicar(
                File(rutaOrigen), File(rutaParche), File(rutaDestino),
                tamano,
                alProgreso = { fraccion ->
                    EstadoAplicacionDelta.porcentaje = fraccion
                    val pct = (fraccion * 100).toInt()
                    if (pct != ultimoAviso) {
                        ultimoAviso = pct
                        val nm = getSystemService(
                            Context.NOTIFICATION_SERVICE)
                            as NotificationManager
                        nm.notify(NOTIF_ID, construirNotificacion(fraccion))
                    }
                },
                cancelada = { EstadoAplicacionDelta.cancelacionPedida }
            )
            EstadoAplicacionDelta.terminar(
                EstadoAplicacionDelta.TERMINADA, null)
        } catch (e: AplicadorParche.Cancelada) {
            // Destino parcial fuera: jamás se promueve.
            runCatching { File(rutaDestino).delete() }
            EstadoAplicacionDelta.terminar(
                EstadoAplicacionDelta.CANCELADA, null)
        } catch (e: AplicadorParche.ErrorParche) {
            runCatching { File(rutaDestino).delete() }
            EstadoAplicacionDelta.terminar(
                EstadoAplicacionDelta.ERROR, e.message)
        } catch (e: Exception) {
            runCatching { File(rutaDestino).delete() }
            EstadoAplicacionDelta.terminar(
                EstadoAplicacionDelta.ERROR, "error_aplicador")
        } finally {
            if (wakeLock.isHeld) runCatching { wakeLock.release() }
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
    }

    private fun asegurarCanal() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE)
            as NotificationManager
        if (nm.getNotificationChannel(CANAL_ID) == null) {
            nm.createNotificationChannel(
                NotificationChannel(
                    CANAL_ID,
                    "Actualización de la app",
                    NotificationManager.IMPORTANCE_LOW))
        }
    }

    private fun construirNotificacion(fraccion: Double): Notification {
        val pct = (fraccion * 100).toInt()
        return NotificationCompat.Builder(this, CANAL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle("Preparando actualización…")
            .setContentText("$pct % · no consume datos")
            .setProgress(100, pct, false)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build()
    }

    override fun onDestroy() {
        hilo?.interrupt()
        super.onDestroy()
    }
}
