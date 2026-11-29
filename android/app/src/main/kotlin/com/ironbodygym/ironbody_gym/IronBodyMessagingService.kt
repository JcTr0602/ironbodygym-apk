package com.ironbodygym.ironbody_gym

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

// F0 (frente push del staff): servicio de mensajería FCM
// NATIVO — nace mínimo para el spike de Fase 0 (probar
// que firebase-messaging compila y se declara con el
// AGP 9.1 del proyecto). La pieza del receptor le da el
// cuerpo: mensaje SOLO-DATOS pintado por el motor propio
// de la casa (GobiernoNativo y RegistroPushVistos de
// PushNativo), nunca por el pintado automático de
// Google. Telegram sigue siendo el canal principal del
// staff; el push es un complemento.
class IronBodyMessagingService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        // Receptor: aquí se pinta con el motor propio.
    }

    override fun onNewToken(token: String) {
        // F4: el token queda pendiente de registro por
        // instalación; Dart lo registra tras el login.
    }
}
