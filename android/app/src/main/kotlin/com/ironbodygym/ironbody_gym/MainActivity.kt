package com.ironbodygym.ironbody_gym

import android.app.AlarmManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Frente push del staff: si la app se abre tocando
    // un push, la ruta del payload se deja guardada en
    // las prefs nativas para que Dart la consuma una vez
    // (canal ironbody_gym/push, «rutaNotificacionPendiente»).
    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        // G-INT-03: los canales del push del staff nacen
        // con la app, no con el primer push — así existen
        // en los ajustes de Android desde el primer día.
        CanalesStaff.crear(this)
        guardarRutaDelIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        guardarRutaDelIntent(intent)
    }

    private fun guardarRutaDelIntent(intent: Intent?) {
        val ruta = intent?.getStringExtra(AperturaPush.EXTRA_RUTA)
        if (!ruta.isNullOrEmpty()) {
            PushIdentidad.guardarRutaPendiente(this, ruta)
        }
    }

    // v1.2.5-rev6: reloj monotónico para el bloqueo del PIN.
    // SystemClock.elapsedRealtime() no lo afecta cambiar la hora del
    // teléfono (solo se resetea al reiniciar; ese caso lo maneja Dart
    // con fallback al wall clock).
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Actualizador propio (1.43): el puente nativo
        // de actualizaciones (canal
        // ironbody_gym/actualizador) — vive en su propia
        // clase para no engordar esta actividad.
        ActualizadorNativo(this)
            .registrar(flutterEngine.dartExecutor.binaryMessenger)
        // Crashlytics (debate Firebase): el canal del
        // puente de errores Dart→Kotlin. Dart envía el
        // error YA saneado (crash_report.dart); aquí solo
        // se reconstruye la traza y se entrega.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ironbody_gym/crash"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "registrarError" -> {
                    CrashNativa.registrarError(
                        call.argument<String>("origen") ?: "dart",
                        call.argument<String>("mensaje") ?: "",
                        call.argument<String>("pila") ?: "",
                    )
                    result.success(true)
                }
                "fijarUsuario" -> {
                    CrashNativa.fijarUsuario(
                        call.argument<String>("id") ?: ""
                    )
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        // Frente push del staff: el canal de la identidad
        // push y del registro de entregados (espejo del de
        // Clientes). El registro contra el servidor lo
        // hace Dart con la sesión del staff (push_staff.dart).
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ironbody_gym/push"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                // F4: la identidad push del aparato —
                // installation_id persistente y el token
                // vigente (el pendiente que dejó
                // onNewToken o el que se pide a FCM si
                // aún no hay).
                "identidadPush" -> {
                    val instalacion =
                        PushIdentidad.installationId(this)
                    val pendiente =
                        PushIdentidad.tokenPendiente(this)
                    if (pendiente != null) {
                        result.success(mapOf(
                            "installationId" to instalacion,
                            "token" to pendiente,
                        ))
                    } else {
                        try {
                            com.google.firebase.messaging
                                .FirebaseMessaging
                                .getInstance().token
                                .addOnCompleteListener { task ->
                                    val tok = if (task.isSuccessful) {
                                        task.result
                                    } else {
                                        null
                                    }
                                    if (tok != null) {
                                        PushIdentidad
                                            .guardarTokenPendiente(
                                                this, tok)
                                    }
                                    result.success(mapOf(
                                        "installationId" to
                                            instalacion,
                                        "token" to tok,
                                    ))
                                }
                        } catch (e: Exception) {
                            result.success(mapOf(
                                "installationId" to instalacion,
                                "token" to null,
                            ))
                        }
                    }
                }
                // G-INT-06: SOLO el installation_id, sin
                // tocar FCM — es lo único que el logout
                // necesita para desvincular. El método
                // identidadPush, si no hay token pendiente,
                // pide el token a FCM: sin GMS esa llamada
                // puede no completar nunca y el cierre
                // pagaba el timeout entero para nada.
                "instalacionId" -> {
                    result.success(
                        PushIdentidad.installationId(this))
                }
                // F4 (N-08 adaptado): el permiso EFECTIVO
                // del canal del staff (el que el push
                // usa), no un booleano global.
                "permisoCanalStaff" -> {
                    result.success(
                        CanalesStaff.puedePublicar(
                            this, CanalesStaff.CANAL_STAFF)
                    )
                }
                // F4: el censo de Play Services (sin GMS
                // no hay FCM y el servidor debe saberlo).
                "gmsDisponible" -> {
                    val code = com.google.android.gms
                        .common.GoogleApiAvailability
                        .getInstance()
                        .isGooglePlayServicesAvailable(this)
                    result.success(
                        code == com.google.android.gms
                            .common.ConnectionResult.SUCCESS
                    )
                }
                // F1: el gobierno nativo — «suena» por
                // familia que el servicio de FCM consulta
                // al pintar (en Gestión, la familia
                // «staff»).
                "fijarSuenaFamilia" -> {
                    val familia = call.argument<String>("familia")
                    val suena = call.argument<Boolean>("suena")
                        ?: true
                    if (familia != null) {
                        GobiernoNativo.guardarSuena(
                            this, familia, suena)
                    }
                    result.success(true)
                }
                "resetearGobierno" -> {
                    GobiernoNativo.resetear(this)
                    result.success(true)
                }
                // F3: el registro de push entregados —
                // Dart consulta y marca para no enseñar
                // dos veces el mismo aviso.
                "pushYaEntregado" -> {
                    val clave = call.argument<String>("clave")
                    result.success(
                        clave != null &&
                            RegistroPushVistos.yaEntregado(
                                this, clave)
                    )
                }
                "pushEntregadoDeEntidad" -> {
                    val tipo = call.argument<String>("tipo")
                    val id = call.argument<String>("id")
                    result.success(
                        tipo != null && id != null &&
                            RegistroPushVistos
                                .entregadoDeEntidad(this, tipo, id)
                    )
                }
                "marcarPushVista" -> {
                    val tipo = call.argument<String>("tipo")
                    val id = call.argument<String>("id")
                    // G-INT-08: la marca guarda la revisión
                    // vista; sin ella el servicio no puede
                    // distinguir una revisión nueva de la
                    // ya enseñada.
                    val revision =
                        call.argument<String>("revision") ?: ""
                    if (tipo != null && id != null) {
                        RegistroPushVistos.marcarVista(
                            this, tipo, id, revision)
                    }
                    result.success(true)
                }
                // La ruta del push que abrió la app (se
                // consume una vez: leerla la borra).
                "rutaNotificacionPendiente" -> {
                    result.success(
                        PushIdentidad.consumirRutaPendiente(this))
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ironbody/seguridad"
        ).setMethodCallHandler { call, result ->
            if (call.method == "elapsedRealtime") {
                result.success(SystemClock.elapsedRealtime())
            } else if (call.method == "activarSeguro") {
                // 1.37 (137-04): FLAG_SECURE mientras la
                // pantalla de bloqueo del PIN está visible:
                // ni capturas ni la vista de recientes la
                // muestran.
                window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                result.success(null)
            } else if (call.method == "desactivarSeguro") {
                window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        // 23/25: alarmas de recordatorios (sin plugins nuevos).
        // programar: agenda una alarma exacta si el sistema lo
        // permite (SCHEDULE_EXACT_ALARM), si no una inexacta.
        // cancelar: anula la alarma con el mismo id. El código del
        // PendingIntent deriva de id.hashCode() (igual que el
        // receptor), así programar/cancelar siempre coinciden.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ironbody/recordatorios"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "programar" -> {
                    val id = call.argument<String>("id") ?: ""
                    val titulo = call.argument<String>("titulo") ?: "Recordatorio"
                    val texto = call.argument<String>("texto") ?: ""
                    val epoch = call.argument<Number>("epochMillis")?.toLong()
                        ?: System.currentTimeMillis()
                    val baja = call.argument<Boolean>("baja") ?: false
                    val intento = Intent(this, RecordatorioReceiver::class.java).apply {
                        // Panel Terra A3: identidad única por clave.
                        // Sin data, dos claves con el mismo hashCode
                        // colisionarían en el mismo PendingIntent.
                        data = Uri.parse("ironbody://recordatorios/${Uri.encode(id)}")
                        putExtra(RecordatorioReceiver.EXTRA_ID, id)
                        putExtra(RecordatorioReceiver.EXTRA_TITULO, titulo)
                        putExtra(RecordatorioReceiver.EXTRA_TEXTO, texto)
                        putExtra(RecordatorioReceiver.EXTRA_BAJA, baja)
                    }
                    val pendiente = PendingIntent.getBroadcast(
                        this, RecordatorioReceiver.codigoDe(id), intento,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                    )
                    val alarmas =
                        getSystemService(Context.ALARM_SERVICE) as AlarmManager
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                        alarmas.canScheduleExactAlarms()
                    ) {
                        alarmas.setExactAndAllowWhileIdle(
                            AlarmManager.RTC_WAKEUP, epoch, pendiente
                        )
                    } else {
                        alarmas.setAndAllowWhileIdle(
                            AlarmManager.RTC_WAKEUP, epoch, pendiente
                        )
                    }
                    result.success(null)
                }
                "cancelar" -> {
                    val id = call.argument<String>("id") ?: ""
                    // La misma data que en "programar": sin ella el
                    // FLAG_NO_CREATE no encuentra el PendingIntent.
                    val intento = Intent(this, RecordatorioReceiver::class.java).apply {
                        data = Uri.parse("ironbody://recordatorios/${Uri.encode(id)}")
                    }
                    val pendiente = PendingIntent.getBroadcast(
                        this, RecordatorioReceiver.codigoDe(id), intento,
                        PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
                    )
                    if (pendiente != null) {
                        val alarmas =
                            getSystemService(Context.ALARM_SERVICE) as AlarmManager
                        alarmas.cancel(pendiente)
                    }
                    // Panel Terra A4: cancelar también borra la
                    // notificación ya mostrada, no solo la alarma.
                    val manager =
                        getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    manager.cancel(RecordatorioReceiver.codigoDe(id))
                    result.success(null)
                }
                // 1.45 (Avisos entre apps, E-2): pintura
                // inmediata de una notificación ya decidida
                // por Dart (sin alarma): el aviso de actividad
                // de otros autores sobre el canal dedicado.
                "mostrarAhora" -> {
                    val id = call.argument<String>("id") ?: ""
                    val titulo = call.argument<String>("titulo") ?: ""
                    val texto = call.argument<String>("texto") ?: ""
                    val ruta = call.argument<String>("ruta")
                    if (id.isNotEmpty()) {
                        RecordatorioReceiver.mostrarAhora(
                            this, id, titulo, texto, ruta
                        )
                    }
                    result.success(null)
                }
                "tienePermisoNotificacion" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                        result.success(true)
                    } else {
                        result.success(
                            checkSelfPermission(
                                android.Manifest.permission.POST_NOTIFICATIONS
                            ) == PackageManager.PERMISSION_GRANTED
                        )
                    }
                }
                "pedirPermisoNotificacion" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        requestPermissions(
                            arrayOf(android.Manifest.permission.POST_NOTIFICATIONS),
                            9101
                        )
                    }
                    result.success(null)
                }
                // 1.22 R-9: banner de la pantalla de
                // recordatorios cuando el permiso está
                // denegado: llevar al usuario a los Ajustes
                // de notificaciones de ESTA app.
                "abrirAjustesNotificaciones" -> {
                    try {
                        val intento = Intent(
                            android.provider.Settings
                                .ACTION_APP_NOTIFICATION_SETTINGS
                        ).apply {
                            putExtra(
                                android.provider.Settings
                                    .EXTRA_APP_PACKAGE, packageName)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intento)
                        result.success(true)
                    } catch (e: Exception) {
                        try {
                            val respaldo = Intent(
                                android.provider.Settings
                                    .ACTION_APPLICATION_DETAILS_SETTINGS
                            ).apply {
                                data = Uri.fromParts(
                                    "package", packageName, null)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(respaldo)
                            result.success(true)
                        } catch (e2: Exception) {
                            result.success(false)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
