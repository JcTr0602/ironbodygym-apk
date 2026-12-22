package com.ironbodygym.ironbody_gym

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.StatFs
import android.provider.Settings
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

// ACTUALIZADOR R6 (diseño §5.7): el puente nativo
// estrecho del actualizador — canal
// `ironbody_gym/actualizador`. Solo hace lo que Dart no
// puede: leer la identidad de un APK (paquete, versión,
// certificado), consultar el permiso por app de
// instalar, medir el espacio libre, saber el tipo de
// red grueso y abrir el instalador del sistema sobre
// la URI del FileProvider propio. La verificación la
// decide Dart (R5); aquí solo se leen hechos.
class ActualizadorNativo(private val activity: Activity) {

    companion object {
        private const val CANAL = "ironbody_gym/actualizador"
    }

    fun registrar(messenger: BinaryMessenger) {
        MethodChannel(messenger, CANAL).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "puedeInstalarPaquetes" ->
                        result.success(puedeInstalarPaquetes())
                    "abrirAjustesInstalacion" ->
                        result.success(abrirAjustesInstalacion())
                    "infoInstalada" ->
                        result.success(infoDePaqueteInstalado())
                    "infoApk" -> {
                        val ruta = call.argument<String>("ruta")
                        result.success(
                            if (ruta == null) null else infoDeArchivo(ruta))
                    }
                    "espacioLibreBytes" -> {
                        val ruta = call.argument<String>("ruta")
                        result.success(
                            if (ruta == null) null else espacioLibre(ruta))
                    }
                    "instalarApk" -> {
                        val ruta = call.argument<String>("ruta")
                        if (ruta == null) {
                            result.error("sin_ruta", "Falta la ruta del APK", null)
                        } else {
                            instalar(ruta, result)
                        }
                    }
                    "tipoRed" -> result.success(tipoRed())
                    // 0.3.3 · T2 (porte de la canónica): el
                    // proxy del sistema en formato PAC, para
                    // el findProxy del cliente de descarga
                    // (dart:io conecta siempre DIRECTO si
                    // nadie se lo dice).
                    "proxySistema" -> {
                        val url = call.argument<String>("url")
                        result.success(
                            if (url == null) "DIRECT" else proxySistema(url))
                    }
                    // 1.45 · §6 Paso 1 (porte de la
                    // canónica): la descarga nativa
                    // (DescargadorServicio + OkHttp).
                    "descargaNativaIniciar" -> {
                        val url = call.argument<String>("url")
                        val rutaParcial =
                            call.argument<String>("rutaParcial")
                        val rutaEstado =
                            call.argument<String>("rutaEstado")
                        val tamano = call.argument<Number>(
                            "tamanoBytes")?.toLong()
                        if (url == null || rutaParcial == null ||
                            rutaEstado == null || tamano == null
                        ) {
                            result.success(false)
                        } else {
                            result.success(iniciarDescargaNativa(
                                url, rutaParcial, rutaEstado,
                                tamano,
                                call.argument<String>("etag"),
                                call.argument<Boolean>("esParche")
                                    ?: false,
                                call.argument<String>(
                                    "versionNombre")))
                        }
                    }
                    "descargaNativaEstado" ->
                        result.success(estadoDescargaNativa())
                    "descargaNativaPausar" -> {
                        EstadoDescargaNativa.pausaPedida = true
                        result.success(true)
                    }
                    "descargaNativaCancelar" -> {
                        EstadoDescargaNativa.cancelacionPedida =
                            true
                        // 1.54 · Cura descargador (cadena
                        // B): con la sesión PAUSADA el
                        // servicio ya se detuvo y nadie
                        // consumiría la bandera — lo vivo
                        // es la notificación con
                        // «Reanudar» y los parámetros en
                        // preferencias. Cancelar la retira
                        // de verdad y cierra la sesión,
                        // para que el descarte que Dart
                        // haga a continuación no deje una
                        // descarga capaz de resucitar
                        // sola sobre la carpeta borrada.
                        if (EstadoDescargaNativa.resultado ==
                            EstadoDescargaNativa.PAUSADA
                        ) {
                            DescargadorServicio
                                .retirarSesionPausada(activity)
                            EstadoDescargaNativa.resultado =
                                EstadoDescargaNativa.CANCELADA
                        }
                        result.success(true)
                    }
                    // DELTA (1.3): la vía ligera.
                    "rutaApkInstalada" ->
                        result.success(rutaApkInstalada())
                    "aplicarParche" -> {
                        val rutaOrigen = call.argument<String>("rutaOrigen")
                        val rutaParche = call.argument<String>("rutaParche")
                        val rutaDestino = call.argument<String>("rutaDestino")
                        val tamano = call.argument<Number>(
                            "tamanoDestinoBytes")?.toLong()
                        if (rutaOrigen == null || rutaParche == null ||
                            rutaDestino == null || tamano == null
                        ) {
                            result.error("sin_argumentos",
                                "Faltan datos para aplicar el parche", null)
                        } else {
                            result.success(aplicarParche(
                                rutaOrigen, rutaParche, rutaDestino, tamano))
                        }
                    }
                    "progresoAplicacion" ->
                        result.success(progresoAplicacion())
                    "cancelarAplicacion" -> {
                        EstadoAplicacionDelta.cancelacionPedida = true
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("actualizador", e.message, null)
            }
        }
    }

    // El permiso «instalar apps desconocidas» es POR APP
    // desde Android 8 (API 26). Antes manda el ajuste
    // global y no hay nada que consultar por app: true.
    private fun puedeInstalarPaquetes(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        return activity.packageManager.canRequestPackageInstalls()
    }

    private fun abrirAjustesInstalacion(): Boolean {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:" + activity.packageName)
            )
        } else {
            Intent(Settings.ACTION_SECURITY_SETTINGS)
        }
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        activity.startActivity(intent)
        return true
    }

    private fun banderasFirma(): Int {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            @Suppress("DEPRECATION")
            PackageManager.GET_SIGNATURES
        }
    }

    private fun infoDePaqueteInstalado(): Map<String, Any?>? {
        val info = try {
            activity.packageManager.getPackageInfo(
                activity.packageName, banderasFirma())
        } catch (e: Exception) {
            null
        }
        return mapaDe(info)
    }

    private fun infoDeArchivo(ruta: String): Map<String, Any?>? {
        val info = try {
            activity.packageManager.getPackageArchiveInfo(ruta, banderasFirma())
        } catch (e: Exception) {
            null
        } ?: return null
        return mapaDe(info, certificadoDeArchivo(ruta, info))
    }

    private fun mapaDe(
        info: PackageInfo?,
        certificado: String? = info?.let { certificadoSha256(it) },
    ): Map<String, Any?>? {
        if (info == null) return null
        val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            info.versionCode.toLong()
        }
        return mapOf(
            "paquete" to info.packageName,
            "versionCode" to versionCode,
            "certificadoSha256" to certificado
        )
    }

    // SHA-256 de los bytes DER del certificado firmante:
    // la misma huella que imprime apksigner/keytool y
    // que el pipeline guarda en la release (§5.6).
    private fun certificadoSha256(info: PackageInfo): String? {
        val firmas: Array<Signature>? =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                info.signingInfo?.apkContentsSigners
            } else {
                @Suppress("DEPRECATION")
                info.signatures
            }
        val firma = firmas?.firstOrNull() ?: return null
        return sha256DeFirma(firma)
    }

    private fun sha256DeFirma(firma: Signature): String {
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(firma.toByteArray())
        return digest.joinToString("") { "%02x".format(it) }
    }

    // CURA · incidente del parche 113 (2026-12-16/17): en
    // campo, `getPackageArchiveInfo` devolvió el paquete y
    // la versión del APK 113 pero NINGÚN firmante legible
    // por la vía de arriba (`signingInfo.apkContentsSigners`
    // vacío), y el verificador rechazó por `certificado`
    // un APK válido que el propio instalador de Android
    // aceptaba. La lectura del certificado de un ARCHIVO
    // ya no depende de un único camino del sistema: se
    // intenta en capas y manda la primera que lee — todas
    // leen el certificado DEL PROPIO ARCHIVO, así que la
    // exigencia no baja: un APK firmado con otra llave
    // sigue dando SU huella y el verificador lo rechaza
    // igual que antes.
    //
    // Capa 1 · la de siempre (firmantes actuales).
    // Capa 2 · el historial de firmantes del mismo
    //   `signingInfo`: con rotación de llave el firmante
    //   vigente es el ÚLTIMO del historial; sin rotación
    //   (nuestro caso: una sola llave) el historial, si
    //   viene, trae ese mismo certificado.
    // Capa 3 · segunda lectura del sistema con la bandera
    //   deprecada GET_SIGNATURES, que el sistema rellena
    //   por otro camino del parseo.
    // Capa 4 · el bloque de firma se lee directamente del
    //   archivo (CertificadoBloqueFirma): sin pasar por el
    //   PackageManager. Lee los mismos bytes cuyo SHA-256
    //   completo el verificador ya contrastó contra el
    //   manifiesto, así que el certificado extraído es el
    //   de la release, no una opinión del sistema.
    private fun certificadoDeArchivo(ruta: String, info: PackageInfo): String? {
        certificadoSha256(info)?.let { return it }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val historia = try {
                info.signingInfo?.signingCertificateHistory
            } catch (e: Exception) {
                null
            }
            historia?.lastOrNull()?.let { return sha256DeFirma(it) }
        }
        try {
            @Suppress("DEPRECATION")
            val info2 = activity.packageManager.getPackageArchiveInfo(
                ruta, PackageManager.GET_SIGNATURES)
            @Suppress("DEPRECATION")
            val firmas2 = info2?.signatures
            firmas2?.firstOrNull()?.let { return sha256DeFirma(it) }
        } catch (e: Exception) {
            // Sin segunda lectura: queda la capa del archivo.
        }
        return CertificadoBloqueFirma.sha256PrimerFirmante(File(ruta))
    }

    // Espacio libre real del volumen donde vive la ruta
    // (la ruta puede aún no existir: manda su carpeta).
    private fun espacioLibre(ruta: String): Long {
        var f = File(ruta)
        while (!f.exists() && f.parentFile != null) {
            f = f.parentFile!!
        }
        return StatFs(f.path).availableBytes
    }

    // El instalador del sistema sobre content:// del
    // FileProvider propio (autoridad
    // ${applicationId}.actualizador.fileprovider, no
    // exportado, limitado en res/xml/actualizador_paths).
    // El usuario toca «Instalar»: es el suelo de Android
    // fuera de Play Store y el diseño no promete más.
    private fun instalar(ruta: String, result: MethodChannel.Result) {
        val archivo = File(ruta)
        if (!archivo.exists()) {
            result.error("sin_archivo", "El APK verificado no está en disco", null)
            return
        }
        try {
            val uri = FileProvider.getUriForFile(
                activity,
                activity.packageName + ".actualizador.fileprovider",
                archivo
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            activity.startActivity(intent)
            result.success(true)
        } catch (e: Exception) {
            result.error("no_instalador", e.message, null)
        }
    }

    // ── DELTA (1.3) ────────────────────────────────────

    // La ruta del APK base instalado y si la instalación
    // usa splits (con splits la vía ligera no se ofrece:
    // el parche reconstruye UN archivo). sourceDir
    // manda; publicSourceDir solo si difiere y el
    // primero no se puede abrir.
    private fun rutaApkInstalada(): Map<String, Any?>? {
        val info = activity.applicationInfo ?: return null
        val splits = info.splitSourceDirs
        val fuente = info.sourceDir
        val publica = info.publicSourceDir
        val ruta = when {
            fuente != null && File(fuente).canRead() -> fuente
            publica != null -> publica
            else -> fuente
        } ?: return null
        return mapOf(
            "ruta" to ruta,
            "haySplits" to (!splits.isNullOrEmpty())
        )
    }

    // Arranca la aplicación en el ForegroundService:
    // devuelve si el arranque se aceptó (si ya hay una
    // en curso, el estado manda y no se duplica).
    // 1.44 (H-05): la corrida se RESERVA y el estado se
    // resetea AQUÍ, síncronamente, antes de arrancar el
    // servicio — el sondeo de Dart jamás lee el
    // desenlace de la corrida anterior.
    private fun aplicarParche(
        rutaOrigen: String,
        rutaParche: String,
        rutaDestino: String,
        tamanoDestinoBytes: Long
    ): Boolean {
        val corrida = EstadoAplicacionDelta.reservarCorrida()
        if (corrida < 0) {
            return true
        }
        return try {
            val intent = AplicadorDeltaServicio.intent(
                activity, rutaOrigen, rutaParche, rutaDestino,
                tamanoDestinoBytes, corrida)
            androidx.core.content.ContextCompat
                .startForegroundService(activity, intent)
            true
        } catch (e: Exception) {
            // El servicio no arrancó: la reserva no debe
            // dejar un APLICANDO fantasma.
            EstadoAplicacionDelta.terminar(
                EstadoAplicacionDelta.INACTIVA, null)
            false
        }
    }

    private fun progresoAplicacion(): Map<String, Any?> = mapOf(
        "estado" to EstadoAplicacionDelta.estado,
        "porcentaje" to EstadoAplicacionDelta.porcentaje,
        "error" to EstadoAplicacionDelta.error
    )

    // 1.45 · §6 Paso 1: arranca el servicio de descarga
    // en primer plano. False si el estado nativo dice que
    // ya hay una en curso o el arranque mismo falla: el
    // adaptador de Dart cae entonces a su motor de
    // siempre (contención, nunca un callejón).
    private fun iniciarDescargaNativa(
        url: String,
        rutaParcial: String,
        rutaEstado: String,
        tamanoBytes: Long,
        etag: String?,
        esParche: Boolean,
        versionNombre: String?
    ): Boolean {
        if (EstadoDescargaNativa.resultado ==
            EstadoDescargaNativa.EN_CURSO
        ) {
            return false
        }
        return try {
            val intent = DescargadorServicio.intentIniciar(
                activity, url, rutaParcial, rutaEstado,
                tamanoBytes, etag, esParche, versionNombre)
            ContextCompat.startForegroundService(activity, intent)
            true
        } catch (e: Exception) {
            false
        }
    }

    private fun estadoDescargaNativa(): Map<String, Any?> = mapOf(
        "resultado" to EstadoDescargaNativa.resultado,
        "bytes" to EstadoDescargaNativa.bytes,
        "total" to EstadoDescargaNativa.total,
        "error" to EstadoDescargaNativa.error,
        "motivoPausa" to EstadoDescargaNativa.motivoPausa
    )

    // 0.3.3 · T2: el proxy del sistema en cadena PAC
    // ("PROXY host:puerto" o "DIRECT"). Primero el proxy
    // por defecto de la red activa (ConnectivityManager);
    // respaldo: el ProxySelector de la plataforma. El
    // puente NUNCA rompe la descarga por esto: cualquier
    // excepción degrada a "DIRECT" (el comportamiento de
    // siempre). Límite honesto: un proxy impuesto por
    // una VPN puede no verse por ninguna de las dos vías.
    private fun proxySistema(url: String): String {
        try {
            val cm = activity.getSystemService(Activity.CONNECTIVITY_SERVICE)
                as? ConnectivityManager
            val porDefecto = cm?.defaultProxy
            if (porDefecto != null) {
                val cadena = cadenaProxyPac(porDefecto.host, porDefecto.port)
                if (cadena != "DIRECT") return cadena
            }
            val seleccion = java.net.ProxySelector.getDefault()
                ?.select(java.net.URI(url))
            val elegido = seleccion?.firstOrNull {
                it.type() == java.net.Proxy.Type.HTTP
            }
            val dir = elegido?.address() as? java.net.InetSocketAddress
            if (dir != null) {
                return cadenaProxyPac(dir.hostString, dir.port)
            }
        } catch (e: Exception) {
            // Degrada abajo: sin proxy conocido se va directo.
        }
        return "DIRECT"
    }

    // Tipo de red grueso para «solo Wi-Fi» y telemetría:
    // sin operador, sin señal, sin identificadores.
    private fun tipoRed(): String {
        val cm = activity.getSystemService(Activity.CONNECTIVITY_SERVICE)
            as? ConnectivityManager ?: return "desconocida"
        val red = cm.activeNetwork ?: return "ninguna"
        val caps = cm.getNetworkCapabilities(red) ?: return "desconocida"
        return when {
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "datos"
            else -> "otra"
        }
    }
}

// 0.3.3 · T2: el mapeo ProxyInfo→cadena PAC como función
// pura (sin Android de por medio): host y puerto válidos
// → "PROXY host:puerto"; cualquier otra cosa → "DIRECT".
fun cadenaProxyPac(host: String?, port: Int): String =
    if (!host.isNullOrEmpty() && port > 0) "PROXY $host:$port" else "DIRECT"
