package com.ironbodygym.ironbody_gym

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat

// 23/25: receptor de alarmas de recordatorios. La alarma la programa
// MainActivity (canal ironbody/recordatorios) con AlarmManager; al
// disparar, este receptor muestra la notificación del sistema. Sin
// plugins nuevos: solo APIs del SDK de Android.
// El requestCode/id de la notificación derivan de id.hashCode()
// (String.hashCode de Java: determinista entre ejecuciones), así
// que programar y cancelar usan siempre el mismo código.
class RecordatorioReceiver : BroadcastReceiver() {
    companion object {
        const val CANAL_ID = "recordatorios"
        // 1.23 (sync en 2º plano): canal de importancia BAJA para
        // el aviso de sincronización pendiente (sello de Argón:
        // silencioso, sin competir con los recordatorios).
        const val CANAL_BAJA_ID = "avisos_baja"
        // 1.45 (Avisos entre apps, E-3): canal DEDICADO de la
        // actividad de otros autores, separado de los
        // recordatorios (que el usuario puede silenciar sin
        // perder estos) y del silencioso de sync.
        const val CANAL_ACTIVIDAD_ID = "avisos_actividad"
        const val EXTRA_TITULO = "titulo"
        const val EXTRA_TEXTO = "texto"
        const val EXTRA_ID = "id"
        const val EXTRA_BAJA = "baja"

        fun codigoDe(id: String): Int = id.hashCode()

        // 1.45 (Avisos entre apps, E-2): pintura INMEDIATA sin
        // AlarmManager ni +1 min — el hecho ya ocurrió (llegó
        // en la bajada); programar una alarma futura mentiría
        // la hora y podría perderse. Lo invoca MainActivity
        // (método «mostrarAhora» del canal ironbody/
        // recordatorios) desde el cierre de la corrida.
        // onlyAlertOnce: re-pintar el mismo autor con el
        // acumulado nuevo actualiza en silencio.
        fun mostrarAhora(
            context: Context,
            id: String,
            titulo: String,
            texto: String,
            ruta: String?,
        ) {
            val manager = context.getSystemService(
                Context.NOTIFICATION_SERVICE
            ) as NotificationManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val canal = NotificationChannel(
                    CANAL_ACTIVIDAD_ID,
                    "Actividad del equipo",
                    NotificationManager.IMPORTANCE_DEFAULT
                ).apply {
                    description =
                        "Pagos e inscripciones de otros entrenadores"
                }
                manager.createNotificationChannel(canal)
            }
            val noti = NotificationCompat.Builder(
                context, CANAL_ACTIVIDAD_ID
            )
                .setSmallIcon(R.drawable.ic_notificacion)
                .setContentTitle(titulo)
                .setContentText(texto)
                .setStyle(
                    NotificationCompat.BigTextStyle().bigText(texto)
                )
                .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                .setOnlyAlertOnce(true)
                .setAutoCancel(true)
                .setContentIntent(
                    AperturaPush.pendingIntent(
                        context, codigoDe(id), ruta
                    )
                )
                .build()
            manager.notify(codigoDe(id), noti)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        val titulo = intent.getStringExtra(EXTRA_TITULO) ?: "Recordatorio"
        val texto = intent.getStringExtra(EXTRA_TEXTO) ?: "Toca para ver tus avisos"
        val id = intent.getStringExtra(EXTRA_ID) ?: return
        val baja = intent.getBooleanExtra(EXTRA_BAJA, false)
        val canalId = if (baja) CANAL_BAJA_ID else CANAL_ID
        val manager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val canal = if (baja) {
                NotificationChannel(
                    CANAL_BAJA_ID,
                    "Avisos del sistema",
                    NotificationManager.IMPORTANCE_LOW
                ).apply { description = "Avisos silenciosos (sincronización pendiente)" }
            } else {
                NotificationChannel(
                    CANAL_ID,
                    "Recordatorios",
                    NotificationManager.IMPORTANCE_DEFAULT
                ).apply { description = "Avisos de cumpleaños, vencimientos y recordatorios" }
            }
            manager.createNotificationChannel(canal)
        }
        val abrir = context.packageManager
            .getLaunchIntentForPackage(context.packageName)
            ?.apply { flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK }
        val pendiente = if (abrir != null) {
            PendingIntent.getActivity(
                context, codigoDe(id), abrir,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        } else {
            null
        }
        val noti = NotificationCompat.Builder(context, canalId)
            // G-INT-17: silueta monocroma de notificación
            // (el mipmap a color no vale como small icon).
            .setSmallIcon(R.drawable.ic_notificacion)
            .setContentTitle(titulo)
            .setContentText(texto)
            .setPriority(
                if (baja) NotificationCompat.PRIORITY_LOW
                else NotificationCompat.PRIORITY_DEFAULT
            )
            // Sello de Argón: el aviso de pendientes no vuelve a
            // sonar si se reprograma con el mismo id.
            .setOnlyAlertOnce(baja)
            .setAutoCancel(true)
            .setContentIntent(pendiente)
            .build()
        manager.notify(codigoDe(id), noti)
    }
}
