/// Perfil del entrenador en el teléfono (Ajustes): avatar, móvil, carnet
/// y preferencias. Se guarda localmente con SharedPreferences; el avatar
/// como archivo en el almacenamiento de la app.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'localdb.dart';
import 'tiempo.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_log.dart';
import 'auth.dart';

class PerfilService {
  PerfilService._();
  static final PerfilService instance = PerfilService._();

  Future<SharedPreferences> get _p async =>
      SharedPreferences.getInstance();

  /// Usuario limpio y único para claves locales, avatar y Supabase
  /// (auditoría perfil: _key usaba el username crudo y el sync el
  /// prefijo limpio; una variante con mayúsculas, espacios o correo
  /// completo generaba claves distintas). usernameToEmail recorta,
  /// pasa a minúsculas, quita tildes y caracteres raros; para los
  /// usuarios reales (gabriel, duany, jc...) el resultado es
  /// idéntico al username actual, así que ninguna clave existente
  /// cambia. Vacío se devuelve vacío (usernameToEmail lanzaría).
  String _cleanUsername(String username) {
    if (username.trim().isEmpty) return '';
    return usernameToEmail(username).split('@').first;
  }

  String _key(String base) {
    // v1.2.2: guardar por usuario, no por teléfono (Hark #4).
    // Si otro entrenador inicia sesión en el mismo móvil, no ve los datos del anterior.
    final username = _cleanUsername(AuthService().username);
    return _keyPara(base, username);
  }

  /// A10-18·a: clave con el usuario CAPTURADO al inicio de
  /// una operación con awaits — si la cuenta cambia en el
  /// teléfono compartido durante el vuelo, la operación
  /// sigue hablando de la cuenta que la arrancó.
  String _keyPara(String base, String username) =>
      username.isEmpty ? base : '${base}_$username';

  Future<String?> getMovil() async =>
      (await _p).getString(_key('perfil_movil'));
  Future<void> setMovil(String v) async {
    await (await _p).setString(_key('perfil_movil'), v);
    // v1.2.2: sincronizar a Supabase (sobrevive reinstalación)
    _syncPerfilToSupabase();
  }

  Future<String?> getCarnet() async =>
      (await _p).getString(_key('perfil_carnet'));
  Future<void> setCarnet(String v) async {
    await (await _p).setString(_key('perfil_carnet'), v);
    // v1.2.2: sincronizar a Supabase (sobrevive reinstalación)
    _syncPerfilToSupabase();
  }

  /// F1F-18: cadena de serialización de las subidas de
  /// perfil — dos guardados seguidos no corren en paralelo.
  Future<void> _cadenaSyncPerfil = Future<void>.value();

  /// v1.2.2: sube móvil/carnet a Supabase (tabla sync_usuarios_perfil).
  /// No bloquea si no hay conexión; se reintenta en el próximo cambio.
  Future<bool> _syncPerfilToSupabase() {
    final resultado =
        _cadenaSyncPerfil.then((_) => _syncPerfilToSupabaseInterno());
    _cadenaSyncPerfil = resultado.then((_) {}, onError: (_) {});
    return resultado;
  }

  Future<bool> _syncPerfilToSupabaseInterno() async {
    // A10-18·a: el usuario se captura ANTES del primer
    // await; todas las claves de esta subida son las suyas.
    final username = _cleanUsername(AuthService().username);
    final p0 = await _p;
    // v1.2.4 (Hark): marca pendiente; se borra solo si la subida funciona.
    // SyncEngine.run() reintenta con [sincronizarSiPendiente].
    await p0.setBool(_keyPara('perfil_sucio', username), true);
    try {
      if (username.isEmpty) return false;
      final p = await _p;
      final movil = p.getString(_keyPara('perfil_movil', username));
      final carnet = p.getString(_keyPara('perfil_carnet', username));
      // A10-19·a: timeout de 12 s (la norma de la casa, como
      // la descarga): un cuelgue no puede bloquear para
      // siempre la cadena serializada de subidas de perfil.
      await Supabase.instance.client
          .from('sync_usuarios_perfil')
          .upsert({
            'username': username,
            'movil': movil,
            'carnet': carnet,
            // NOTA: updated_at lo pone el trigger en Supabase, no el teléfono
          }, onConflict: 'username')
          .timeout(const Duration(seconds: 12));
      // F1F-18: la bandera solo se limpia si lo subido sigue
      // siendo la foto MÁS RECIENTE; si otro guardado llegó
      // durante el vuelo, queda sucia y su propia subida
      // (serializada tras esta) la asentará.
      final p2 = await _p;
      if (p2.getString(_keyPara('perfil_movil', username)) == movil &&
          p2.getString(_keyPara('perfil_carnet', username)) == carnet) {
        await p.setBool(_keyPara('perfil_sucio', username), false);
      }
      return true;
    } catch (e) {
      // Sin conexión o error: se reintenta en la próxima sincronización.
      // Yunque exhaustivo 1.37 (X1-02): el fallo ya NO se traga en
      // silencio — queda en la bitácora (AppLog) para que Salud lo
      // vea; con red hostil persistente, el móvil/carnet del staff
      // podía no llegar nunca al servidor sin rastro en ninguna
      // superficie. La pierna no entra en el Diario de sync: ese
      // registro es de corridas del motor (sync_corridas) y esta
      // subida directa no es una corrida; registrarla ahí sería
      // cirugía mayor sobre el Diario, fuera del alcance de X1-02.
      AppLog.error('perfil', 'perfil_sync_fallo', d: '$e');
      return false;
    }
  }

  /// v1.2.4: reintenta subir el perfil si quedó pendiente (sin conexión).
  Future<void> sincronizarSiPendiente() async {
    final p = await _p;
    if (p.getBool(_key('perfil_sucio')) ?? false) {
      await _syncPerfilToSupabase();
    }
  }

  /// v1.2.2: descarga el perfil desde Supabase si lo local está vacío.
  /// Llamar al iniciar sesión.
  Future<void> descargarPerfilSiVacio() async {
    // A10-18·a: usuario capturado antes de los awaits; las
    // escrituras de la descarga caen en SU cuenta aunque la
    // sesión cambie durante la lectura de red.
    final usernameCapturado = _cleanUsername(AuthService().username);
    try {
      final p = await _p;
      final movilLocal =
          p.getString(_keyPara('perfil_movil', usernameCapturado));
      final carnetLocal =
          p.getString(_keyPara('perfil_carnet', usernameCapturado));
      // v1.2.4: se rellena campo por campo; nunca se pisa un dato local.
      final faltaMovil = movilLocal == null || movilLocal.isEmpty;
      final faltaCarnet = carnetLocal == null || carnetLocal.isEmpty;
      if (!faltaMovil && !faltaCarnet) return;
      final username = usernameCapturado;
      if (username.isEmpty) return;
      final emailPrefix = username;
      // Autoauditoría 1.22 #2: con timeout (12 s desde la
      // 1.32, la norma de lectura de Gestión). El login
      // ESPERA esta lectura en _entrar antes de verificar el
      // dispositivo y arrancar la sync: con la conexión colgada
      // no devolvía nunca (un cuelgue no es un error y el catch
      // no lo resolvía) y la entrada quedaba a mitad de camino.
      // Con el corte se cae al catch y se entra con lo local.
      final res = await Supabase.instance.client
          .from('sync_usuarios_perfil')
          .select('movil, carnet')
          .eq('username', emailPrefix)
          .maybeSingle()
          .timeout(const Duration(seconds: 12));
      if (res != null) {
        // A10-26·a: solo se escribe si el valor ES un
        // String — un tipo inesperado del servidor ya no
        // revienta el cast ni sobrescribe lo local.
        final movilSrv = res['movil'];
        if (faltaMovil && movilSrv is String) {
          await p.setString(
              _keyPara('perfil_movil', usernameCapturado), movilSrv);
        }
        final carnetSrv = res['carnet'];
        if (faltaCarnet && carnetSrv is String) {
          await p.setString(
              _keyPara('perfil_carnet', usernameCapturado), carnetSrv);
        }
      }
    } catch (_) {
      // Sin conexión: se queda con lo local (vacío)
    }
  }

  /// ¿Avisar si lleva +8h sin subir cambios? (punto 10)
  Future<bool> getRecordatorioSync() async =>
      (await _p).getBool('pref_recordatorio_sync') ?? true;
  Future<void> setRecordatorioSync(bool v) async =>
      (await _p).setBool('pref_recordatorio_sync', v);

  // -- seguridad del perfil (v1.0.12) ------------------------------------

  /// ¿Vincular este usuario a este dispositivo?
  Future<bool> getVincularDispositivo() async =>
      (await _p).getBool('seg_vincular_dispositivo') ?? false;
  Future<void> setVincularDispositivo(bool v) async =>
      (await _p).setBool('seg_vincular_dispositivo', v);

  /// ID único de este dispositivo (se genera una vez).
  /// Auditoría perfil: antes se armaba con la hora en microsegundos
  /// (predecible y con riesgo de colisión); ahora UUID v4. El id ya
  /// guardado se conserva tal cual.
  Future<String> getDeviceId() async {
    final p = await _p;
    var id = p.getString('seg_device_id');
    if (id == null || id.isEmpty) {
      id = const Uuid().v4();
      await p.setString('seg_device_id', id);
    }
    return id;
  }

  /// Dispositivo vinculado al usuario actual (username -> device_id).
  Future<String?> getDispositivoVinculado(String username) async =>
      (await _p).getString('seg_vinculado_$username');
  Future<void> setDispositivoVinculado(
          String username, String deviceId) async =>
      (await _p).setString('seg_vinculado_$username', deviceId);
  Future<void> clearDispositivoVinculado(String username) async =>
      (await _p).remove('seg_vinculado_$username');


  /// Clave histórica (pre-_cleanUsername): username crudo, sin limpiar.
  /// Solo para lectura de compatibilidad: si una clave vieja se guardó
  /// con mayúsculas/espacios/tildes, la nueva _key no la encontraría.
  /// En la práctica los usernames reales ya salen limpios (el getter
  /// de AuthService pasa a minúsculas y las cuentas se crean con
  /// usernameToEmail), así que esto es un seguro, no el camino normal.
  String _keyLegado(String base) {
    final username = AuthService().username;
    return username.isEmpty ? base : '${base}_$username';
  }

  /// Hash del PIN rápido (4 dígitos). Null = sin PIN.
  ///
  /// v1.0.16: esquema endurecido. Formato `v2$<salt_hex>$<hash_hex>` donde
  /// hash = 10000 iteraciones de SHA-256(salt + pin + anterior).
  /// El esquema viejo (`v1`, sha256('ironbody-pin-$pin') sin salt) se
  /// reconoce por no tener el prefijo `v2$`; al configurar un PIN nuevo
  /// siempre se usa el esquema nuevo.
  ///
  /// Compat (Terra panel perfil): si la clave nueva no existe, se
  /// intenta la clave histórica y, si se encuentra, se migra a la
  /// nueva. Sin esto, un PIN guardado bajo un username crudo
  /// parecería inexistente tras la actualización. Los fallos/ciclos/
  /// bloqueo NO llevan fallback: son estado transitorio y perderlos
  /// al actualizar solo acorta un bloqueo, nunca deja a nadie fuera.
  Future<String?> getPinHash() async {
    final p = await _p;
    var h = p.getString(_key('seg_pin_hash'));
    if (h == null) {
      h = p.getString(_keyLegado('seg_pin_hash'));
      if (h != null) {
        // ARGON-138 P2-M1: migrar es MOVER, no copiar —
        // la copia dejaba la legada viva y un borrado
        // posterior (setPinHash(null), la autocuración)
        // la resucitaba en la siguiente lectura.
        await p.setString(_key('seg_pin_hash'), h);
        await p.remove(_keyLegado('seg_pin_hash'));
      }
    }
    return h;
  }
  Future<void> setPinHash(String? h) async {
    final p = await _p;
    if (h == null) {
      // ARGON-138 P2-M1: «sin PIN» tiene que ser sin PIN
      // en las DOS claves: si el guardado vivía solo en
      // la legada (username con mayúsculas/espacios/
      // tildes, _key != _keyLegado), borrar solo la nueva
      // dejaba la legada intacta y getPinHash resucitaba
      // el hash — con el malformado, la autocuración
      // dejaba de ser idempotente y el usuario quedaba
      // atrapado otra vez.
      await p.remove(_key('seg_pin_hash'));
      await p.remove(_keyLegado('seg_pin_hash'));
    } else {
      await p.setString(_key('seg_pin_hash'), h);
      // H-13b (Argón 1.38): migrar es mover también al
      // FIJAR — si la legada conservaba un hash viejo,
      // este sobrevivía al PIN nuevo y podía resucitar
      // si la clave nueva desaparecía por otra vía
      // (p. ej. un cambio de username que mueva _key):
      // la misma resurrección que P2-M1 cerró para el
      // borrado y para la migración por lectura.
      // 1.39 (integración, caza de la fusión): la legada
      // solo se borra si es OTRA clave — para un username
      // ya limpio ('jc', 'duany'…), _key y _keyLegado
      // COINCIDEN, y el remove incondicional borraba el
      // hash recién escrito: fijar el PIN lo destruía en
      // el acto (lo cazó H04-1 sobre el árbol integrado:
      // el candado nunca aparecía porque ya no había PIN).
      final legada = _keyLegado('seg_pin_hash');
      if (legada != _key('seg_pin_hash')) {
        await p.remove(legada);
      }
    }
  }

  /// Salt aleatorio de 16 bytes (hex) para el PIN. Se genera una vez
  /// por instalación y se reutiliza. Compat igual que getPinHash: el
  /// salt debe viajar con su hash, o un hash migrado con un salt
  /// recién generado no verificaría nunca.
  Future<String> getPinSalt() async {
    final p = await _p;
    var salt = p.getString(_key('seg_pin_salt'));
    if (salt == null || salt.isEmpty) {
      salt = p.getString(_keyLegado('seg_pin_salt'));
      if (salt != null && salt.isNotEmpty) {
        // ARGON-138 P2-M1: la misma mudanza que el hash —
        // migrar es mover, la legada no queda viva.
        await p.setString(_key('seg_pin_salt'), salt);
        await p.remove(_keyLegado('seg_pin_salt'));
      }
    }
    if (salt == null || salt.isEmpty) {
      final rnd = Random.secure();
      final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
      salt = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      await p.setString(_key('seg_pin_salt'), salt);
    }
    return salt;
  }

  /// Intentos fallidos consecutivos del PIN.
  Future<int> getPinFallos() async =>
      (await _p).getInt(_key('seg_pin_fallos')) ?? 0;
  Future<void> _setPinFallos(int n) async =>
      (await _p).setInt(_key('seg_pin_fallos'), n);

  /// Timestamp (ms) hasta el que el PIN está bloqueado. 0 = no bloqueado.
  Future<int> getPinBloqueadoHasta() async =>
      (await _p).getInt(_key('seg_pin_bloqueado_hasta')) ?? 0;

  /// Verifica un PIN contra el hash guardado.
  ///
  /// v1.2.5 (4.1): límite persistente con esperas CRECIENTES que sobreviven
  /// reinicios. 5 fallos → bloqueo de 1 min; si vuelve a fallar 5 veces,
  /// 5 min; luego 15, 30, 60. El contador de "ciclos de bloqueo" persiste.
  /// v1.2.5-rev6 (Gemini #4): el bloqueo usa reloj monotónico PERSISTENTE
  /// (elapsedRealtime de Android vía canal nativo: no lo afecta cambiar la
  /// hora del teléfono y sobrevive reinicios de la app). Si el reloj se
  /// adelanta para eludir el bloqueo, el tiempo real transcurrido manda y
  /// se reancla el deadline. Riesgo residual documentado: reiniciar el
  /// teléfono resetea elapsedRealtime; en ese caso se usa el wall clock
  /// como fallback (un atacante tendría que reiniciar Y adelantar el reloj).
  static const _canalSeg = MethodChannel('ironbody/seguridad');
  static final Stopwatch _monoFallback = Stopwatch()..start();

  /// Milisegundos monotónicos (inmunes a cambios del reloj del sistema).
  /// En Android: SystemClock.elapsedRealtime(); fallback: Stopwatch.
  static Future<int> _monoAhora() async {
    try {
      final v = await _canalSeg.invokeMethod<int>('elapsedRealtime');
      if (v != null && v >= 0) return v;
    } catch (_) {}
    return _monoFallback.elapsedMilliseconds;
  }

  /// 1.37 (137-04 · G06-31): ventana segura (FLAG_SECURE en
  /// Android) mientras la pantalla de bloqueo está visible:
  /// el PIN no aparece en capturas de pantalla ni en la
  /// vista de apps recientes. Sin esto, el teclado del PIN
  /// quedaba fotografiable como cualquier pantalla. En
  /// plataformas sin el canal nativo se ignora en silencio.
  static Future<void> ventanaSegura(bool activa) async {
    // 1.38 (ARGON-137 B8): contador de referencias. Dos
    // superficies pueden pedir la ventana segura a la vez
    // (PinLockScreen y el modal que enseña el PIN de un
    // cliente en claro); con un interruptor pelado, el
    // dispose de la primera apagaba FLAG_SECURE con la
    // otra aún visible y su PIN quedaba fotografiable.
    // El canal nativo solo se toca en las transiciones
    // 0→1 (activar) y 1→0 (desactivar).
    if (activa) {
      _ventanaSeguraRefs++;
      if (_ventanaSeguraRefs > 1) return;
    } else {
      if (_ventanaSeguraRefs <= 0) return;
      _ventanaSeguraRefs--;
      if (_ventanaSeguraRefs > 0) return;
    }
    try {
      await _canalSeg.invokeMethod<void>(
          activa ? 'activarSeguro' : 'desactivarSeguro');
    } catch (_) {}
  }

  /// 1.38 (ARGON-137 B8): referencias vivas de ventana
  /// segura — ver ventanaSegura. Visible para los tests.
  static int _ventanaSeguraRefs = 0;

  /// Solo tests: referencias actuales de ventana segura.
  static int get ventanaSeguraRefsParaTest => _ventanaSeguraRefs;

  /// Solo tests: reinicia el contador de ventana segura.
  static void reiniciarVentanaSeguraParaTest() =>
      _ventanaSeguraRefs = 0;

  /// Limpia todo el estado de bloqueo (expiró o se reinició).
  Future<void> _limpiarBloqueoPin(SharedPreferences p) async {
    // v1.3.2 (Argón #19): claves por usuario.
    await p.setInt(_key('seg_pin_bloqueado_hasta'), 0);
    await p.setInt(_key('seg_pin_duracion_ms'), 0);
    await p.setInt(_key('seg_pin_mono_ancla'), 0);
  }

  Future<bool> verificarPin(String pin) async {
    final p = await _p;
    final ahora = DateTime.now().millisecondsSinceEpoch;
    var hasta = p.getInt(_key('seg_pin_bloqueado_hasta')) ?? 0;
    final ultimaVez = p.getInt(_key('seg_pin_ultima_vez')) ?? 0;
    // Argón Acceso #6: PRIMERO se resuelve el bloqueo con el
    // reloj monotónico (el bloque de abajo): si expiró en tiempo
    // real, se limpia y `hasta` queda en 0. Antes el chequeo
    // anti-retroceso corría primero y, con el reloj adelantado
    // una vez (ultimaVez en el futuro), devolvía false para
    // siempre sin llegar jamás a la expiración monotónica: el
    // usuario quedaba bloqueado hasta que el reloj de pared
    // alcanzara la marca futura (horas).
    if (hasta > 0) {
      // Hay bloqueo activo: decidir con el reloj monotónico.
      final durMs = p.getInt(_key('seg_pin_duracion_ms')) ?? 0;
      final ancla = p.getInt(_key('seg_pin_mono_ancla')) ?? 0;
      final mono = await _monoAhora();
      if (durMs > 0 && ancla > 0) {
        final transcurrido = mono - ancla;
        if (transcurrido >= durMs) {
          await _limpiarBloqueoPin(p); // expiró en tiempo real
        } else if (transcurrido < 0) {
          // elapsedRealtime se reseteó (reinicio del teléfono):
          // fallback al wall clock.
          if (ahora < hasta) return false;
          await _limpiarBloqueoPin(p);
        } else {
          // Aún no expira en tiempo real aunque el wall clock diga lo
          // contrario (adelanto detectado): reanclar el deadline.
          final restante = durMs - transcurrido;
          await p.setInt(
              _key('seg_pin_bloqueado_hasta'), ahora + restante);
          return false;
        }
      } else {
        // Sin ancla monotónica (bloqueo viejo): wall clock + retroceso.
        if (ahora < hasta) return false;
        await _limpiarBloqueoPin(p);
      }
      hasta = p.getInt(_key('seg_pin_bloqueado_hasta')) ?? 0;
    }
    // v1.2.5 (4.1): si el reloj retrocedió (ahora < última vez
    // visto) y el bloqueo SIGUE activo tras la evaluación
    // monotónica, mantenerlo por seguridad (no acortar).
    if (ahora < ultimaVez - 60000 && hasta > 0) {
      return false;
    }
    // Auditoría perfil: antes se sobrescribía incondicionalmente y
    // atrasar el reloj en saltos de <60 s iba erosionando la línea
    // base sin ser detectado. Solo avanza, nunca retrocede.
    await p.setInt(
        _key('seg_pin_ultima_vez'), ahora > ultimaVez ? ahora : ultimaVez);
    final guardado = await getPinHash();
    if (guardado == null || guardado.isEmpty) return false;
    // Y2 (D-01): el guardado v2 MALFORMADO de la 1.35/1.36
    // (el literal sin interpolar) no puede verificar NUNCA:
    // no es un fallo del usuario. Se devuelve false sin
    // contar el intento ni alimentar la escala de esperas;
    // la pantalla de bloqueo detecta el daño con
    // [pinGuardadoDanado] y guía a «Olvidé mi PIN».
    if (esPinGuardadoV2Malformado(guardado)) return false;
    final ok = _pinCoincide(pin, guardado, await getPinSalt());
    if (ok) {
      // 1.37 (137-03 · G06-30): quien aún guarda el hash
      // viejo (v1: SHA-256 con la sal por defecto, sin sal
      // propia) se migra al acertar — único momento en que
      // el PIN en claro está a mano — al formato v2 con
      // sal aleatoria y 10 000 vueltas. Sin esto, los PIN
      // creados antes de la v2 quedaban con el hash débil
      // para siempre.
      if (!guardado.startsWith('v2\$')) {
        await setPinHash(await hashPinNuevo(pin));
      }
      // Argón Acceso #6: acertar demuestra propiedad; la marca
      // de última vez se re-basa al ahora real para que un
      // adelanto de reloj pasado no contamine chequeos futuros.
      await p.setInt(_key('seg_pin_ultima_vez'), ahora);
      await _setPinFallos(0);
      // Auditoría perfil: antes no se limpiaban los ciclos y un
      // entrenador que acertaba seguía acumulando castigos de por
      // vida (a los meses, el mismo 5.º fallo caía con 5 min, luego
      // 15...). Acertar demuestra propiedad: se reinicia la escala.
      await p.setInt(_key('seg_pin_ciclos_bloqueo'), 0);
      return true;
    }
    final fallos = await getPinFallos() + 1;
    await _setPinFallos(fallos);
    if (fallos >= 5) {
      // Esperas crecientes: 1, 5, 15, 30, 60 min según ciclos previos.
      final ciclos = p.getInt(_key('seg_pin_ciclos_bloqueo')) ?? 0;
      const minutos = [1, 5, 15, 30, 60];
      final minBloqueo = minutos[ciclos.clamp(0, minutos.length - 1)];
      final durMs = minBloqueo * 60 * 1000;
      await p.setInt(_key('seg_pin_bloqueado_hasta'), ahora + durMs);
      // v1.2.5-rev6: ancla monotónica persistente (sobrevive reinicios).
      await p.setInt(_key('seg_pin_duracion_ms'), durMs);
      await p.setInt(_key('seg_pin_mono_ancla'), await _monoAhora());
      await p.setInt(_key('seg_pin_ciclos_bloqueo'), ciclos + 1);
      await _setPinFallos(0);
    }
    return false;
  }

  /// Reinicia los ciclos de bloqueo (al cambiar el PIN o "Olvidé mi PIN").
  Future<void> reiniciarBloqueoPin() async {
    final p = await _p;
    // Argón Acceso #6: también se re-basa la marca de última
    // vez (un adelanto de reloj pasado no debe sobrevivir a un
    // reinicio legítimo del bloqueo).
    await p.setInt(_key('seg_pin_ultima_vez'),
        DateTime.now().millisecondsSinceEpoch);
    await p.setInt(_key('seg_pin_fallos'), 0);
    await p.setInt(_key('seg_pin_ciclos_bloqueo'), 0);
    await _limpiarBloqueoPin(p); // v1.2.5-rev6: también el ancla monotónica
  }

  /// Minutos restantes de bloqueo del PIN (0 si no está bloqueado).
  /// v1.2.5-rev6: usa el reloj monotónico si hay ancla (inmune a adelantos).
  Future<int> pinBloqueoMinutosRestantes() async {
    final restante = await pinBloqueoRestante();
    if (restante <= Duration.zero) return 0;
    return (restante.inMilliseconds / 60000).ceil();
  }

  /// 1.28 (M5-C6): el tiempo restante de bloqueo con
  /// precisión de milisegundos, para la cuenta atrás
  /// VIVA de la pantalla de bloqueo (la de minutos
  /// redondeaba a «espera 5 min» durante un minuto
  /// entero). Misma lógica monotónica/wall que
  /// [pinBloqueoMinutosRestantes], que ahora deriva de
  /// esta con el mismo redondeo de siempre.
  Future<Duration> pinBloqueoRestante() async {
    final p = await _p;
    final hasta = p.getInt(_key('seg_pin_bloqueado_hasta')) ?? 0;
    if (hasta <= 0) return Duration.zero;
    final durMs = p.getInt(_key('seg_pin_duracion_ms')) ?? 0;
    final ancla = p.getInt(_key('seg_pin_mono_ancla')) ?? 0;
    if (durMs > 0 && ancla > 0) {
      final transcurrido = await _monoAhora() - ancla;
      if (transcurrido < 0) {
        // Reinicio: fallback al wall clock.
        final ahora = DateTime.now().millisecondsSinceEpoch;
        if (ahora >= hasta) return Duration.zero;
        return Duration(milliseconds: hasta - ahora);
      }
      final restante = durMs - transcurrido;
      if (restante <= 0) return Duration.zero;
      return Duration(milliseconds: restante);
    }
    final ahora = DateTime.now().millisecondsSinceEpoch;
    if (ahora >= hasta) return Duration.zero;
    return Duration(milliseconds: hasta - ahora);
  }

  /// Y2 (D-01): mensaje único del PIN dañado, en lenguaje
  /// sencillo: nombra el daño y guía a la salida que sí
  /// funciona («Olvidé mi PIN» → contraseña de la cuenta).
  /// Lo pintan la pantalla de bloqueo y Ajustes.
  static const String mensajePinDanado =
      'El PIN guardado en este teléfono está dañado por un '
      'error de una versión anterior y ya no se puede '
      'comprobar. Toca «Olvidé mi PIN» y entra con la '
      'contraseña de tu cuenta; después podrás crear un '
      'PIN nuevo en Ajustes.';

  /// Y2 (D-01): ¿el guardado es un v2 MALFORMADO? La
  /// 1.35/1.36 guardaron el literal `{_hashPinV2(pin, salt)}`
  /// sin interpolar como tercera parte: ese valor parte en
  /// 3 pero su resumen no es el hex de 64 de un SHA-256, y
  /// ningún PIN puede coincidir jamás con él. PURO.
  ///
  /// Solo es malformado lo que lleva el prefijo `v2$` y no
  /// cumple la forma sana (`v2$<sal>$<hex de 64>`): un v1
  /// sano (hex de 64 sin prefijo) y un v2 sano quedan fuera
  /// SIEMPRE, y sin PIN (null/vacío) no hay daño.
  static bool esPinGuardadoV2Malformado(String? guardado) {
    if (guardado == null || !guardado.startsWith('v2\$')) {
      return false;
    }
    final partes = guardado.split('\$');
    if (partes.length != 3) return true;
    return !RegExp(r'^[0-9a-f]{64}$').hasMatch(partes[2]);
  }

  /// Y2 (D-01): ¿el PIN guardado en este teléfono está
  /// dañado (v2 malformado)? Lo leen la pantalla de bloqueo
  /// y Ajustes para ofrecer la salida de reparación.
  Future<bool> pinGuardadoDanado() async =>
      esPinGuardadoV2Malformado(await getPinHash());

  /// Y2 (D-01): ¿se puede exigir verificar el PIN actual
  /// para cambiarlo o quitarlo? Solo si hay un guardado que
  /// pueda verificar: con el dañado, exigirlo es exigir lo
  /// imposible y el usuario quedaría sin reparación desde
  /// Ajustes. PURO.
  static bool verificacionActualExigible(String? guardado) =>
      guardado != null &&
      guardado.isNotEmpty &&
      !esPinGuardadoV2Malformado(guardado);

  /// 1.38: AUTOCURACIÓN del guardado v2 malformado de la
  /// 1.35/1.36 (el literal `{_hashPinV2(pin, salt)}` sin
  /// interpolar que dejó `hashPinNuevo` roto hasta la
  /// 1.37). La 1.37 lo detectaba (Y2 D-01) pero no lo
  /// curaba: el entrenador quedaba atrapado en la pantalla
  /// de bloqueo y su única salida era «Olvidé mi PIN»
  /// (cerrar la sesión, purgar y volver a entrar con la
  /// contraseña de la cuenta).
  ///
  /// Aquí el guardado dañado se descarta como «sin PIN
  /// válido» ANTES de que la revisión de bloqueo lo lea
  /// (Home la invoca al abrir y en cada revisión): sin
  /// hash no hay bloqueo, la sesión de trabajo sigue viva
  /// y no se pierde ningún dato. Queda una marca local
  /// discreta ([pinCuracionPendiente]) para que Home le
  /// presente crear un PIN nuevo en el acto, con el
  /// diálogo de crear PIN de primera vez.
  ///
  /// Un guardado sano (v1 o v2) NO se toca; sin PIN no hay
  /// nada que curar. Devuelve true solo si curó. Es
  /// idempotente: tras curar, el guardado ya no existe y
  /// una segunda pasada no cura ni vuelve a marcar.
  Future<bool> autocurarPinDanado() async {
    final guardado = await getPinHash();
    if (!esPinGuardadoV2Malformado(guardado)) return false;
    await setPinHash(null);
    // La escala de esperas que el daño hubiera alimentado
    // en versiones viejas tampoco es culpa del usuario:
    // se reinicia como al cambiar el PIN.
    await reiniciarBloqueoPin();
    await _setPinCuracionPendiente(true);
    return true;
  }

  /// 1.38: ¿quedó una autocuración por presentar? La deja
  /// [autocurarPinDanado] y la consume Home al mostrar el
  /// flujo de crear el PIN nuevo: se ofrece una sola vez.
  Future<bool> pinCuracionPendiente() async =>
      (await _p).getBool(_key('seg_pin_curacion_pendiente')) ??
      false;

  Future<void> _setPinCuracionPendiente(bool v) async {
    final p = await _p;
    if (v) {
      await p.setBool(_key('seg_pin_curacion_pendiente'), true);
    } else {
      await p.remove(_key('seg_pin_curacion_pendiente'));
    }
  }

  /// 1.38: Home consume la marca al presentar el flujo de
  /// creación tras la autocuración (se ofrezca el PIN
  /// nuevo una sola vez; crearlo o no es ya su elección, y
  /// Ajustes lo sigue ofreciendo como siempre).
  Future<void> consumirPinCuracionPendiente() =>
      _setPinCuracionPendiente(false);

  /// Compara un PIN en claro contra un hash guardado (v1 o v2).
  bool _pinCoincide(String pin, String guardado, String salt) {
    if (guardado.startsWith('v2\$')) {
      final partes = guardado.split('\$');
      if (partes.length != 3) return false;
      final s = partes[1];
      final esperado = partes[2];
      return _hashPinV2(pin, s) == esperado;
    }
    // v1 (legado): sha256('ironbody-pin-$pin')
    final bytes = utf8.encode('ironbody-pin-$pin');
    return sha256.convert(bytes).toString() == guardado;
  }

  /// Hash v2: 10000 iteraciones de SHA-256(salt + pin + anterior).
  /// Auditoría perfil: antes cada iteración armaba 2 listas nuevas
  /// ([...actual, ...pinBytes] + List.from) en el hilo principal.
  /// Ahora un único buffer reutilizable: la primera iteración usa
  /// salt+pin+pin (longitud variable) y las 9999 restantes siempre
  /// 32 bytes + pin. El digest resultante es IDÉNTICO al anterior
  /// (cubierto por test con un hash precalculado con el algoritmo
  /// viejo): ningún PIN guardado deja de funcionar.
  static String _hashPinV2(String pin, String saltHex) {
    final pinBytes = utf8.encode(pin);
    var actual = sha256
        .convert([...utf8.encode(saltHex + pin), ...pinBytes]).bytes;
    final buf = Uint8List(32 + pinBytes.length);
    for (var i = 1; i < 10000; i++) {
      buf.setRange(0, 32, actual);
      buf.setRange(32, buf.length, pinBytes);
      actual = sha256.convert(buf).bytes;
    }
    return actual.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Yunque 3 (K7-4): un PIN válido son EXACTAMENTE 4
  /// dígitos. La validación anterior (`int.tryParse`)
  /// aceptaba «+123», «-123» y «0x12» (= 18): se hasheaban
  /// tal cual y quedaban indesbloqueables, porque el
  /// teclado de la pantalla de bloqueo solo teclea dígitos.
  /// PURO.
  static bool esPinValido(String pin) =>
      RegExp(r'^\d{4}$').hasMatch(pin);

  /// Genera el valor a guardar con `setPinHash` para un PIN nuevo
  /// (siempre esquema v2).
  Future<String> hashPinNuevo(String pin) async {
    final salt = await getPinSalt();
    return 'v2\$$salt\$${_hashPinV2(pin, salt)}';
  }

  /// Última versión de la app de la que ya se mostró "Lo Nuevo".
  Future<String?> getUltimaVersionVista() async =>
      (await _p).getString('ultima_version_vista');
  Future<void> setUltimaVersionVista(String v) async =>
      (await _p).setString('ultima_version_vista', v);

  /// 1.44 (§D): las notas que el servidor publicó con
  /// la release de [version] (`app_releases.notes`), tal
  /// como las guardó el actualizador al dejarla lista.
  /// Son la fuente del «Qué hay de nuevo» cuando la
  /// lista compilada no trae la versión instalada.
  Future<String?> getNotasRelease(String version) async =>
      (await _p).getString('notas_release_$version');

  /// VER-5: la última versión objetivo de Gestión cuya
  /// ventana de aviso ya se enseñó en este teléfono (la
  /// ventana sale una vez por objetivo; la banda de la
  /// principal queda de recordatorio).
  Future<String?> getVentanaVersionGestion() async =>
      (await _p).getString('ver_g_ventana_objetivo');
  Future<void> setVentanaVersionGestion(String v) async =>
      (await _p).setString('ver_g_ventana_objetivo', v);

  /// Nombre visible (item 5): override local del displayName.
  /// Auditoría perfil: antes era clave global y un entrenador
  /// heredaba el alias del anterior en el mismo teléfono. Ahora
  /// por cuenta; el valor viejo bajo la clave global queda huérfano
  /// a propósito (migrarlo reintroduciría la fuga): cada cuenta
  /// escribe su nombre una vez.
  Future<String?> getNombreVisible() async =>
      (await _p).getString(_key('nombre_visible'));
  Future<void> setNombreVisible(String? v) async {
    final p = await _p;
    if (v == null || v.trim().isEmpty) {
      await p.remove(_key('nombre_visible'));
    } else {
      await p.setString(_key('nombre_visible'), v.trim());
    }
  }

  /// Horas sin sincronizar antes de avisar (item 10). Por defecto 8.
  Future<int> getHorasAviso() async =>
      (await _p).getInt('horas_aviso_sync') ?? 8;
  Future<void> setHorasAviso(int h) async =>
      (await _p).setInt('horas_aviso_sync', h);

  /// v1.3.0 (Jc): pago por cliente al entrenador. Por defecto 150 CUP.
  /// Fix #20 (Sol): usa tabla config_negocio (preparada para sync;
  /// el push/pull completo viene en próxima iteración).
  /// SharedPreferences queda como caché offline.
  ///
  /// 1.42 (tarifa FUENTE ÚNICA): el orden de lectura se invierte —
  /// primero mandan los AJUSTES sincronizados (la clave
  /// `pago_entrenador_por_cliente` de la tabla meta del servidor,
  /// la misma que lee el bot en _tarifa_nomina). Hasta 1.41 se
  /// leía primero config_negocio, cuya fila nace SEMBRADA a '150'
  /// al crear la BD local (localdb.dart) y jamás se actualiza por
  /// sync: esa semilla tapaba la vía buena y la tarifa fijada en
  /// el servidor (250 desde el 2026-12-01) nunca llegaba a la
  /// foto del mes — diciembre se proyectaba a 150 en la app
  /// mientras el bot ya calculaba a 250. Al acertar, la lectura
  /// REESCRIBE la config local y la caché con el valor del
  /// servidor: las copias locales quedan alineadas y dejan de
  /// taparlo. config_negocio queda como respaldo para el teléfono
  /// que aún no sincronizó (o cuya edición local aún no viajó).
  Future<int> getPagoEntrenador() async {
    // 1. Ajustes sincronizados: la fuente única (meta del servidor).
    // 1.43 (YUNQUE 1.42 · D-03): lectura FRESCA, sin la caché
    // de ajustes de 60 s — tras una sync con tarifa nueva, la
    // foto de nómina no puede salir con la vieja por una copia
    // en memoria que el isolate de sync no invalida. La guarda
    // Y-3 de abajo no cambia: la edición local pendiente del
    // dueño sigue mandando sobre el ajuste fresco.
    try {
      final aj = await LocalDb.instance.getAjustes(fresco: true);
      final v = aj['pago_entrenador_por_cliente'];
      final n = v is num ? v.toInt() : int.tryParse('$v');
      if (n != null && n > 0) {
        // YUNQUE 1.42 (D-01): una edición LOCAL del dueño
        // aún no viajada (config pendiente de autoría
        // local) es MÁS NUEVA que los ajustes: ni se pisa
        // con el write-through ni se devuelve el valor
        // viejo — si en esta ventana se liquida un mes, la
        // foto congelaría la tarifa vieja. Cuando la op
        // complete la vuelta, los ajustes traerán el mismo
        // valor y manda el camino normal.
        try {
          final fila = await LocalDb.instance
              .getConfigNegocioFila('pago_entrenador_por_cliente');
          if (fila != null &&
              fila.syncEstado == 'pending' &&
              fila.actualizadoPor == 'dueno' &&
              fila.valor != '$n') {
            final ln = int.tryParse(fila.valor);
            if (ln != null && ln > 0) {
              (await _p).setInt('pago_entrenador', ln);
              return ln;
            }
          }
        } catch (_) {}
        final p = await _p;
        await p.setInt('pago_entrenador', n);
        await p.setBool('pago_entrenador_confirmado', true);
        // Write-through: la config local se alinea con el
        // servidor (solo si difiere, para no mover su sello en
        // cada lectura).
        try {
          final actual = await LocalDb.instance
              .getConfigNegocio('pago_entrenador_por_cliente');
          if (actual != '$n') {
            await LocalDb.instance.setConfigNegocio(
              'pago_entrenador_por_cliente',
              '$n',
              'sync',
            );
          }
        } catch (_) {}
        return n;
      }
    } catch (_) {}
    // 2. Respaldo: la tabla local SOLO si la fila es una
    // escritura real (edición local o eco del servidor):
    // la SEMILLA de creación (sin autoría, '150' de
    // onCreate) NO es una tarifa confirmada.
    // F1F-16 (1.48): antes esta rama y el «?? 150» final
    // devolvían el 150 sembrado en un teléfono que nunca
    // sincronizó ajustes tras el cambio de tarifa a 250,
    // y la nómina se liquidaba con la tarifa vieja.
    try {
      final fila = await LocalDb.instance
          .getConfigNegocioFila('pago_entrenador_por_cliente');
      if (fila != null && fila.actualizadoPor != null) {
        final n = int.tryParse(fila.valor);
        if (n != null && n > 0) {
          final p = await _p;
          await p.setInt('pago_entrenador', n);
          await p.setBool('pago_entrenador_confirmado', true);
          return n;
        }
      }
    } catch (_) {}
    // 3. Caché SOLO si alguna lectura confirmada la sembró.
    // INTEGRACIÓN 1.48: F1B-12 subió la semilla a 250, pero
    // F1F-16 manda aquí: sin tarifa CONFIRMADA se devuelve 0
    // («sin confirmar»), nunca una semilla/cache sin confirmar.
    final p = await _p;
    if ((p.getBool('pago_entrenador_confirmado') ?? false)) {
      final c = p.getInt('pago_entrenador');
      if (c != null && c > 0) return c;
    }
    // Sin tarifa confirmada: 0 = «tarifa sin confirmar»
    // (los consumidores de nómina bloquean/marcan con 0;
    // jamás se liquida con el 150 sembrado).
    return 0;
  }

  /// F1F-16: ¿hay tarifa de nómina CONFIRMADA (sincronizada
  /// o edición local)? Enlaza con E-F1D: la foto de nómina
  /// consume esta señal para bloquearse en vez de liquidar
  /// con una tarifa inventada.
  Future<bool> tarifaNominaConfirmada() async =>
      (await getPagoEntrenador()) > 0;

  /// A10-31·a (1.50): claves del pendiente de distribución
  /// de la tarifa — si la op de distribución no entra en
  /// cola, la tarifa queda guardada SOLO aquí y el pendiente
  /// se muestra y se reintenta hasta que entre.
  static const kTarifaPendienteDistribuir =
      'pago_entrenador_pendiente_distribuir';
  static const kTarifaPendienteMonto = 'pago_entrenador_pendiente_monto';

  /// ¿Quedó una tarifa guardada aquí sin distribuir?
  Future<bool> tarifaPendienteDeDistribuir() async =>
      (await _p).getBool(kTarifaPendienteDistribuir) ?? false;

  Future<bool> _encolarDistribucionTarifa(int monto) async {
    await LocalDb.instance.queueOp(
      opUuid: const Uuid().v4(),
      tipo: 'actualizar_config_gym', // == kTipoOpActualizarConfigGym
      payload: {
        'config': {'pago_entrenador_por_cliente': '$monto'},
        'fecha_hora_havana': isoHabana(ahoraHabana()),
        'autor_dueno_id': AuthService().telegramId,
      },
    );
    final p = await _p;
    await p.setBool(kTarifaPendienteDistribuir, false);
    return true;
  }

  /// A10-31·a: reintenta la distribución pendiente (al
  /// arrancar la pantalla de ajustes / al sincronizar).
  /// Devuelve true si ya no queda pendiente.
  Future<bool> reintentarDistribucionTarifa() async {
    final p = await _p;
    if (!(p.getBool(kTarifaPendienteDistribuir) ?? false)) return true;
    final monto = p.getInt(kTarifaPendienteMonto);
    if (monto == null) {
      await p.setBool(kTarifaPendienteDistribuir, false);
      return true;
    }
    try {
      return await _encolarDistribucionTarifa(monto);
    } catch (_) {
      return false;
    }
  }

  /// Guarda la tarifa y devuelve el desenlace HONESTO:
  /// guardadaLocal (tabla+prefs de este teléfono) y
  /// distribucionEncolada (la op que la reparte entró en
  /// cola). Antes ambos catch se tragaban y la tarifa se
  /// anunciaba «guardada» aunque nunca entrara en cola.
  Future<({bool guardadaLocal, bool distribucionEncolada})>
      setPagoEntrenador(int monto) async {
    // Guardar en ambos: tabla (para sync) y prefs (caché).
    var guardadaLocal = true;
    try {
      await LocalDb.instance.setConfigNegocio(
        'pago_entrenador_por_cliente',
        '$monto',
        'dueno',
      );
    } catch (_) {
      guardadaLocal = false;
    }
    await (await _p).setInt('pago_entrenador', monto);
    await (await _p).setBool('pago_entrenador_confirmado', true);
    // 1.15 (Panel A4): que VIAJE al servidor para que los
    // entrenadores lo reciban por ajustes (antes solo quedaba local
    // y seguían con 150). El servidor lo acepta en _CONFIG_PRECIOS
    // y lo publica en sync_estado.ajustes.
    var encolada = false;
    try {
      encolada = await _encolarDistribucionTarifa(monto);
    } catch (_) {
      // A10-31·a: queda marcada PENDIENTE de distribuir (con
      // su monto) para reintentarla y mostrarla.
      final p = await _p;
      await p.setBool(kTarifaPendienteDistribuir, true);
      await p.setInt(kTarifaPendienteMonto, monto);
    }
    return (guardadaLocal: guardadaLocal, distribucionEncolada: encolada);
  }

  /// Avisar cuando una sincronización falla (item 11).
  Future<bool> getAvisoFalloSync() async =>
      (await _p).getBool('aviso_fallo_sync') ?? true;
  Future<void> setAvisoFalloSync(bool v) async =>
      (await _p).setBool('aviso_fallo_sync', v);

  /// Sincronizar automáticamente al abrir la app (item 12).
  Future<bool> getAutoSync() async =>
      (await _p).getBool('auto_sync_abrir') ?? true;
  Future<void> setAutoSync(bool v) async =>
      (await _p).setBool('auto_sync_abrir', v);

  /// v1.2.5 (3.2): vibración háptica tras confirmaciones. Opcional,
  /// respeta los ajustes del sistema. Por defecto activada.
  Future<bool> getVibracion() async =>
      (await _p).getBool('vibracion_haptica') ?? true;
  Future<void> setVibracion(bool v) async =>
      (await _p).setBool('vibracion_haptica', v);

  /// Tema: 'sistema' | 'claro' | 'oscuro' (item 7).
  /// 1.50 (B5b-16): sin preferencia guardada el defecto
  /// que Ajustes muestra es «oscuro», el mismo con el
  /// que la app arranca (antes decía «sistema» mientras
  /// el controlador podía decir otra cosa).
  Future<String> getTema() async =>
      (await _p).getString('tema') ?? 'oscuro';
  Future<void> setTema(String v) async =>
      (await _p).setString('tema', v);

  /// v1.2.5 (3.4): alto contraste (objetivo WCAG AA).
  Future<bool> getAltoContraste() async =>
      (await _p).getBool('alto_contraste') ?? false;
  Future<void> setAltoContraste(bool v) async =>
      (await _p).setBool('alto_contraste', v);

  /// Bloque 1: acción al deslizar una fila en Buscar cliente.
  /// Lista CERRADA: 'ninguna' | 'cobrar' | 'diario' | 'venta' |
  /// 'editar'. Local por teléfono, sin sincronizar (aprobado).
  Future<String> getSwipeBuscarDer() async =>
      (await _p).getString('buscar_swipe_der') ?? 'cobrar';
  Future<void> setSwipeBuscarDer(String v) async =>
      (await _p).setString('buscar_swipe_der', v);
  Future<String> getSwipeBuscarIzq() async =>
      (await _p).getString('buscar_swipe_izq') ?? 'ninguna';
  Future<void> setSwipeBuscarIzq(String v) async =>
      (await _p).setString('buscar_swipe_izq', v);

  /// Escala de letra 0.85–1.30 (item 8).
  // 1.50 (A7f-12): la lectura también acota — la escritura
  // ya clampaba (0.85–1.3), pero un valor legado/externo
  // fuera de rango llegaba crudo al Slider de Ajustes y lo
  // rompía; leer acotado lo hace imposible.
  Future<double> getTamanoLetra() async =>
      ((await _p).getDouble('tamano_letra') ?? 1.0).clamp(0.85, 1.3);
  Future<void> setTamanoLetra(double v) async =>
      (await _p).setDouble('tamano_letra', v.clamp(0.85, 1.3));

  /// Bloqueo automático con PIN tras X minutos inactiva (item 14).
  /// 0 = nunca.
  // Argón Acceso #7: la clave pasa a ser por usuario (antes
  // global: un entrenador cambiaba el bloqueo por inactividad
  // del dueño en un teléfono compartido). La lectura cae UNA
  // vez a la clave global vieja para no perder el ajuste ya
  // configurado tras actualizar.
  Future<int> getBloqueoMinutos() async {
    final p = await _p;
    return p.getInt(_key('bloqueo_minutos')) ??
        p.getInt('bloqueo_minutos') ??
        0;
  }

  Future<void> setBloqueoMinutos(int m) async =>
      (await _p).setInt(_key('bloqueo_minutos'), m);
  Future<int> getUltimaActividad() async =>
      (await _p).getInt(_key('ultima_actividad')) ?? 0;
  Future<void> setUltimaActividad(int ts) async =>
      (await _p).setInt(_key('ultima_actividad'), ts);

  /// Restablece todos los ajustes a sus valores por defecto (item 24).
  /// No toca el avatar, el PIN ni la vinculación de dispositivo.
  /// Auditoría perfil: antes borraba _key('perfil_movil') y
  /// _key('perfil_carnet') sin limpiar _key('perfil_sucio'): con un
  /// cambio pendiente sin conexión, el siguiente sync subía nulls
  /// y borraba el perfil en la nube — y el diálogo promete "no se
  /// borran tus datos". Móvil y carnet son identidad, no ajustes:
  /// ya no se tocan (y perfil_sucio sigue guardando su cambio
  /// pendiente, que es lo correcto). Se añaden las claves de
  /// deslizamiento que faltaban y las dos claves que ahora son por
  /// cuenta.
  Future<void> resetAjustes() async {
    final p = await _p;
    for (final k in [
      _key('nombre_visible'),
      'horas_aviso_sync',
      'aviso_fallo_sync',
      'auto_sync_abrir',
      'tema',
      'tamano_letra',
      'bloqueo_minutos',
      // Yunque 3 (K7-3): la escritura del bloqueo vive en
      // la clave POR USUARIO desde Argón Acceso #7; la
      // lista de borrado se quedó con la global legada y el
      // ajuste sobrevivía a «Restablecer ajustes».
      _key('bloqueo_minutos'),
      // Yunque 3 (K7-3): el Modo Sol (theme.dart) también
      // se restablece; _restablecer lo apaga además por su
      // vía propia (ThemeController.setModoSol) para que el
      // notificador en memoria quede coherente.
      'modo_sol_v1',
      _key('ultima_actividad'),
      'pref_recordatorio_sync',
      'metricas_home',
      'vibracion_haptica',
      'alto_contraste',
      // ARG136-10: Reducir movimiento también se
      // restablece (su clave sobrevivía al reset y el
      // ajuste «restablecido» volvía al arrancar).
      'reducir_movimiento_v1',
      'buscar_swipe_der',
      'buscar_swipe_izq',
    ]) {
      await p.remove(k);
    }
  }

  /// Métricas visibles en la tarjeta de resumen del Home (item 8).
  /// Claves: clientes, pagaron, cobrado, vencen, atrasados, aldia.
  Future<List<String>> getMetricasHome() async {
    final p = await _p;
    final raw = p.getStringList('metricas_home');
    if (raw == null || raw.isEmpty) {
      return [
        'clientes',
        'pagaron',
        'cobrado',
        'vencen',
        'atrasados',
        'aldia'
      ];
    }
    return raw;
  }

  Future<void> setMetricasHome(List<String> v) async =>
      (await _p).setStringList('metricas_home', v);

  /// 1.15: el avatar es POR CUENTA, no por teléfono. Completa el
  /// fix v1.2.2 de _key, que dejó fuera este archivo: con la ruta
  /// fija, un entrenador veía la foto del anterior en el mismo
  /// móvil (reporte Jc 2026-10-26, cuenta Duany mostrando la foto
  /// del dueño). Sin migración del avatar.jpg viejo a propósito:
  /// su dueño es desconocido y heredarlo pegaría una foto ajena;
  /// cada cuenta pone su foto una vez.
  Future<File> avatarFile() async {
    final dir = await getApplicationDocumentsDirectory();
    final username = _cleanUsername(AuthService().username);
    final nombre =
        username.isEmpty ? 'avatar.jpg' : 'avatar_$username.jpg';
    return File('${dir.path}/$nombre');
  }

  Future<bool> tieneAvatar() async => await (await avatarFile()).exists();
}
