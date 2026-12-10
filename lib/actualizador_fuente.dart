// lib/actualizador_fuente.dart (Gestion)
// ACTUALIZADOR D5 (espec de adaptacion, adaptacion 1):
// de donde sale la oferta vigente de Gestion y como se
// renueva. En Clientes estas clases viven dentro del
// controlador y la remota habla con la EF de sync del
// cliente; en Gestion la espec manda separarlas a este
// archivo y hablar SOLO por las RPC staff:
//
// - `gestion_release_manifiesto` con `p_version_code`
//   (el instalado): devuelve el mismo JSON de manifiesto
//   de Clientes (oferta + bloque `parche`).
// - `gestion_release_renovacion` con `p_release_id` y
//   `p_desde_version_code`: renueva AMBAS URLs (APK y
//   parche) en la misma operacion.
//
// Sin sesion staff vigente NO hay oferta: silencio, como
// un 204 — la app sigue con el aviso VER de siempre y
// el respaldo del ZIP de siempre. La EF de clientes y la RPC
// de invitado NO se referencian aqui (adaptacion 2: sin
// modo invitado; la `FuenteActualizacionMixta` de
// Clientes queda REDUCIDA a contenedor + remota staff).
//
// Las dos RPC se encapsulan tras un puerto inyectable
// ([PuertoRpcGestion]): la produccion llama a Supabase
// con la sesion staff vigente (el patron de la casa,
// `Supabase.instance.client.rpc(...)` como en
// lib/ui/versiones_apps.dart); los tests inyectan un
// doble sin Supabase, igual que Clientes inyecta su
// transporte HTTP. Ningun metodo lanza: un fallo de
// transporte devuelve null/desconocido.
import 'package:supabase_flutter/supabase_flutter.dart';

import 'actualizacion_app.dart';
import 'version_app.dart';

/// El puerto de las RPC staff: nombre + parametros ->
/// cuerpo decodificado de la respuesta (un mapa) o null
/// si la llamada no produjo un mapa util.
typedef PuertoRpcGestion = Future<Map<String, dynamic>?> Function(
    String nombre, Map<String, dynamic> params);

/// De dónde sale la oferta vigente y cómo se renueva
/// (la interfaz de Clientes, identica).
abstract interface class FuenteActualizacion {
  /// La oferta más fresca conocida, o null si el
  /// servidor no ofrece ninguna release ahora.
  Future<OfertaActualizacion?> ofertaVigente();

  /// Pide una URL fresca para la MISMA release; null si
  /// el servidor no renueva (la pasada falla como
  /// urlCaducada y el parcial se conserva).
  Future<OfertaActualizacion?> renovarUrl(OfertaActualizacion oferta);

  /// El estado remoto declarado AHORA de la release.
  Future<EstadoReleaseRemoto> estadoRemoto(String releaseId);
}

/// Fuente contenedor: la cáscara la alimenta con la
/// oferta del último manifiesto conocido. Su renovación
/// sin red es el RESPALDO de [FuenteActualizacionMixta]
/// cuando la RPC remota no responde: devuelve la oferta
/// conocida SOLO si su URL sigue viva, y el estado
/// remoto es el que la propia oferta declara. (Espejo
/// del de Clientes.)
class FuenteActualizacionSimple implements FuenteActualizacion {
  OfertaActualizacion? oferta;

  FuenteActualizacionSimple([this.oferta]);

  @override
  Future<OfertaActualizacion?> ofertaVigente() async => oferta;

  @override
  Future<OfertaActualizacion?> renovarUrl(
      OfertaActualizacion pedida) async {
    final o = oferta;
    if (o == null || o.releaseId != pedida.releaseId) return null;
    return o.urlVivaEn(DateTime.now()) ? o : null;
  }

  @override
  Future<EstadoReleaseRemoto> estadoRemoto(String releaseId) async {
    final o = oferta;
    if (o == null || o.releaseId != releaseId) {
      return EstadoReleaseRemoto.desconocido;
    }
    return o.estadoRelease;
  }
}

/// La fuente remota staff REAL (adaptación 1): pide el
/// manifiesto y la renovación por las RPC de Supabase
/// con la sesión staff vigente. Sin sesión no pide
/// nada: devuelve null/desconocido en silencio.
class FuenteActualizacionRemota implements FuenteActualizacion {
  FuenteActualizacionRemota({
    PuertoRpcGestion? rpc,
    Future<bool> Function()? haySesion,
    Future<int> Function()? proveedorVersionCodeInstalado,
  })  : _rpc = rpc ?? _rpcSupabase,
        _haySesion = haySesion ?? _haySesionSupabase,
        _proveedorVersionCodeInstalado =
            proveedorVersionCodeInstalado ?? _versionCodeInstalado;

  final PuertoRpcGestion _rpc;
  final Future<bool> Function() _haySesion;
  final Future<int> Function() _proveedorVersionCodeInstalado;

  /// Puerto de producción: la RPC por el cliente de
  /// Supabase con la sesión staff vigente. Una respuesta
  /// que no es un mapa (o una excepción de red/RPC) se
  /// traduce a null: la fuente jamás lanza.
  static Future<Map<String, dynamic>?> _rpcSupabase(
      String nombre, Map<String, dynamic> params) async {
    try {
      final res = await Supabase.instance.client
          .rpc(nombre, params: params)
          .timeout(const Duration(seconds: 30));
      if (res is Map) return Map<String, dynamic>.from(res);
      return null;
    } catch (_) {
      return null;
    }
  }

  /// ¿Hay sesión staff vigente? Sin Supabase inicializado
  /// o sin sesión, false (silencio, como un 204).
  static Future<bool> _haySesionSupabase() async {
    try {
      return Supabase.instance.client.auth.currentSession != null;
    } catch (_) {
      return false;
    }
  }

  /// El versionCode instalado según el paquete (la
  /// lectura de la casa, `VersionApp`).
  static Future<int> _versionCodeInstalado() async {
    final texto = await VersionApp.leer();
    final mas = texto.lastIndexOf('+');
    if (mas >= 0) return int.tryParse(texto.substring(mas + 1)) ?? 0;
    return 0;
  }

  /// Parsea el cuerpo de una RPC de manifiesto/renovación:
  /// el JSON de la oferta puede venir directo o envuelto
  /// en la clave `actualizacion`; un `ok: false` expreso
  /// anula la respuesta.
  static OfertaActualizacion? _ofertaDe(Map<String, dynamic>? data) {
    if (data == null || data['ok'] == false) return null;
    final bloque = data['actualizacion'] ?? data;
    return OfertaActualizacion.fromJson(bloque);
  }

  /// 1.45 (ACT-GEST-APERTURA): el descubrimiento con su
  /// desenlace distinguido — `respondio` dice si el
  /// servidor CONTESTÓ (aunque conteste «sin oferta»).
  /// [ofertaVigente] aplana ambos casos a null, y con
  /// eso la pantalla no podía distinguir «comprobado,
  /// estás al día» de «la comprobación falló»: el
  /// «Estás al día» podía ser mentira tras un timeout
  /// tragado. La comprobación de fondo de la pantalla
  /// usa este desenlace para decir la verdad en su
  /// línea de estado.
  Future<({OfertaActualizacion? oferta, bool respondio})>
      descubrir() async {
    try {
      if (!await _haySesion()) return (oferta: null, respondio: false);
      final instalado = await _proveedorVersionCodeInstalado();
      if (instalado <= 0) return (oferta: null, respondio: false);
      final data = await _rpc('gestion_release_manifiesto', {
        'p_version_code': instalado,
      });
      if (data == null) return (oferta: null, respondio: false);
      // F1F-11: un `ok: false` EXPRESO del servidor es un
      // fallo declarado, no «comprobado, sin oferta»:
      // respondio queda false y ninguna superficie puede
      // afirmar «al día» tras él (triestado de la casa).
      if (data['ok'] == false) return (oferta: null, respondio: false);
      return (oferta: _ofertaDe(data), respondio: true);
    } catch (_) {
      return (oferta: null, respondio: false);
    }
  }

  @override
  Future<OfertaActualizacion?> ofertaVigente() async =>
      (await descubrir()).oferta;

  @override
  Future<OfertaActualizacion?> renovarUrl(
      OfertaActualizacion oferta) async {
    try {
      if (!await _haySesion()) return null;
      final data = await _rpc('gestion_release_renovacion', {
        'p_release_id': oferta.releaseId,
        'p_desde_version_code': oferta.parche?.desdeVersionCode,
      });
      final fresca = _ofertaDe(data);
      if (fresca == null || fresca.releaseId != oferta.releaseId) {
        return null;
      }
      return fresca;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<EstadoReleaseRemoto> estadoRemoto(String releaseId) async {
    // 1.44 (H-20): el estado vivo de ESTA release se pide
    // a SU renovación, no al manifiesto. El manifiesto
    // devuelve la oferta vigente para el versionCode
    // instalado — que puede ser OTRA release (o ninguna)
    // — y con eso una release retirada seguía «activa»
    // en la foto vieja o el estado salía desconocido
    // mintiendo al instalar. La renovación responde por
    // ESTA release: con el arreglo H-22 del servidor,
    // borrador/pausada/revocada vuelven ok:true con su
    // estado y sin bloque de descarga.
    try {
      if (!await _haySesion()) return EstadoReleaseRemoto.desconocido;
      final data = await _rpc('gestion_release_renovacion', {
        'p_release_id': releaseId,
        'p_desde_version_code': null,
      });
      final fresca = _ofertaDe(data);
      if (fresca == null || fresca.releaseId != releaseId) {
        return EstadoReleaseRemoto.desconocido;
      }
      return fresca.estadoRelease;
    } catch (_) {
      return EstadoReleaseRemoto.desconocido;
    }
  }
}

/// La fuente de producción del receptor de Gestión:
/// descubrimiento por el contenedor (la cáscara lo
/// alimenta con el manifiesto conocido) y renovación +
/// estado remoto por la remota staff, con el contenedor
/// como respaldo cuando la remota no responde.
///
/// ADAPTACIÓN 2 (documentada): es la `FuenteActualizacionMixta`
/// de Clientes REDUCIDA — fuera el camino de invitado
/// (su RPC de versión y su bootstrap); quedan remota
/// staff + simple, que es todo lo que Gestión tiene.
class FuenteActualizacionMixta implements FuenteActualizacion {
  FuenteActualizacionMixta({required this.simple, this.remota});

  final FuenteActualizacionSimple simple;
  final FuenteActualizacionRemota? remota;

  @override
  Future<OfertaActualizacion?> ofertaVigente() => simple.ofertaVigente();

  @override
  Future<OfertaActualizacion?> renovarUrl(
      OfertaActualizacion oferta) async {
    final r = remota;
    if (r != null) {
      final fresca = await r.renovarUrl(oferta);
      if (fresca != null) return fresca;
    }
    return simple.renovarUrl(oferta);
  }

  @override
  Future<EstadoReleaseRemoto> estadoRemoto(String releaseId) async {
    final r = remota;
    // Yunque 1.43 (A-01): habiendo remota, su veredicto
    // manda TAMBIÉN cuando es `desconocido`. El respaldo
    // al contenedor devolvía la foto VIEJA de la oferta
    // tal como se descubrió («activa»), y con eso una
    // release retirada dejando de ofrecerse se instalaba
    // igual: la revocación no era fail-closed. El
    // contenedor solo decide cuando no hay remota. El
    // único consumidor de este método es la puerta de
    // `instalar()` del controlador.
    if (r != null) return r.estadoRemoto(releaseId);
    return simple.estadoRemoto(releaseId);
  }
}
