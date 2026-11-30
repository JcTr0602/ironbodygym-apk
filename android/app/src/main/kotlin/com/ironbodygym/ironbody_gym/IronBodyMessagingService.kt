package com.ironbodygym.ironbody_gym

import android.app.NotificationManager
import android.content.Context
import androidx.core.app.NotificationCompat
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

// Receptor push del staff (frente push/Firebase): el
// servicio de mensajería FCM NATIVO. El servidor envía
// mensajes SOLO-DATOS {tipo, id, ruta, titulo, cuerpo,
// revision, urgente} (el mismo contrato de payload de
// la oleada) y el pintado lo hace el MOTOR PROPIO de la
// casa — nunca el pintado automático de Google:
//  - deduplicación (F3): la entrega se anota en el
//    RegistroPushVistos ANTES de pintar; la misma
//    revisión no se pinta dos veces y la entidad ya
//    vista en la app no se repinta (una revisión NUEVA
//    sí: es contenido nuevo).
//  - gobierno (F1 adaptado): si la familia «staff» está
//    callada en el espejo nativo, fuera no suena.
//  - la prioridad la fijó el servidor (android.priority
//    HIGH solo si urgente); aquí se refleja en el canal
//    (G-INT-03: dos canales, DEFAULT y HIGH — en Android
//    8+ manda el canal, no el setPriority del constructor,
//    que se conserva como espejo para Android < 8).
//  - sin franja de silencio: a diferencia de Clientes,
//    el push del staff no se difiere — Telegram sigue
//    siendo el canal principal del equipo y esto es un
//    complemento que pinta cuando llega.
// F4 vive también aquí: onNewToken deja el token
// pendiente en las prefs nativas y el installation_id
// se acuña y persiste en el mismo almacén.
class IronBodyMessagingService : FirebaseMessagingService() {

    override fun onMessageReceived(message: RemoteMessage) {
        try {
            val datos = message.data
            val tipo = datos["tipo"] ?: return
            val id = datos["id"] ?: return
            val revision = datos["revision"] ?: ""
            val titulo = datos["titulo"] ?: "Iron Body Gym"
            val cuerpo = datos["cuerpo"] ?: ""
            val ruta = datos["ruta"] ?: "$tipo:$id"
            val urgente = datos["urgente"] == "true"

            // F3 + F1 + canal: las cuatro guardas se leen
            // del estado y la decisión es la función pura
            // DecisionPush.debePintar (C-18: su tabla de
            // verdad se prueba en JVM) — la misma revisión
            // ya entregada no se repinta, la entidad ya
            // VISTA en la app tampoco, la familia callada
            // en el gobierno no suena y sin permiso/canal
            // no se publica.
            val claveExacta = RegistroPushVistos.claveExacta(
                tipo, id, revision)
            if (!DecisionPush.debePintar(
                    yaEntregado = RegistroPushVistos
                        .yaEntregado(this, claveExacta),
                    entidadVista = RegistroPushVistos
                        .entidadVista(this, tipo, id, revision),
                    suenaFamilia = GobiernoNativo.suenaFamilia(
                        this, GobiernoNativo.FAMILIA_STAFF),
                    puedePublicar = CanalesStaff.puedePublicar(
                        this, CanalesStaff.canalPara(urgente)),
                )
            ) {
                return
            }
            // F3: la entrega se anota ANTES de pintar —
            // si el proceso muere a mitad, el registro
            // manda y no hay doble pintado si FCM
            // reintenta el mismo mensaje.
            RegistroPushVistos.marcar(this, claveExacta)
            pintar(titulo, cuerpo, ruta, idBandejaPush(tipo, id),
                urgente)
        } catch (e: Exception) {
            // El servicio nunca tumba el proceso de FCM.
        }
    }

    /// Pinta con el motor propio: canal del staff,
    /// color de marca y BigText; el icono es el de la
    /// app (el mismo que usa RecordatorioReceiver en
    /// esta casa) y la apertura es la segura (sin
    /// CLEAR_TASK) con la ruta del payload.
    private fun pintar(
        titulo: String,
        cuerpo: String,
        ruta: String,
        idBandeja: Int,
        urgente: Boolean,
    ) {
        CanalesStaff.crear(this)
        val pi = AperturaPush.pendingIntent(this, idBandeja, ruta)
        val notif = NotificationCompat
            .Builder(this, CanalesStaff.canalPara(urgente))
            // G-INT-17: silueta monocroma de notificación
            // (el mipmap a color no vale como small icon).
            .setSmallIcon(R.drawable.ic_notificacion)
            .setColor(CanalesStaff.COLOR_MARCA)
            .setContentTitle(titulo)
            .setContentText(cuerpo)
            .setStyle(NotificationCompat.BigTextStyle()
                .bigText(cuerpo))
            .setPriority(
                if (urgente) NotificationCompat.PRIORITY_HIGH
                else NotificationCompat.PRIORITY_DEFAULT)
            .setAutoCancel(true)
            .setContentIntent(pi)
            .build()
        val nm = getSystemService(Context.NOTIFICATION_SERVICE)
            as NotificationManager
        nm.notify(idBandeja, notif)
    }

    override fun onNewToken(token: String) {
        // F4: el token se deja PENDIENTE en las prefs
        // nativas; Dart lo recoge y lo registra con la
        // sesión del staff (RPC preparada). Nunca se
        // borra al salir: al logout se DESVINCULA en el
        // servidor.
        PushIdentidad.guardarTokenPendiente(this, token)
    }

    companion object {
        /// El id de bandeja del push del staff: franja
        /// propia 45000–49999 derivada de la entidad
        /// (tipo + id; estable: un segundo push de la
        /// misma entidad reemplaza en vez de duplicar).
        /// Los recordatorios usan ids por hashCode en
        /// otra franja de hecho (valores dispersos), y el
        /// resumen de sync usa los suyos.
        fun idBandejaPush(tipo: String, id: String): Int {
            val h = ("$tipo:$id".hashCode() and Int.MAX_VALUE) % 5000
            return 45000 + h
        }
    }
}
