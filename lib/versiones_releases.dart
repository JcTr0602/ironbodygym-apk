/// G41-VERSIONES (pieza P2 del actualizador, diseño §6.2):
/// lógica PURA de las releases de Clientes que gobierna el
/// panel «Versiones de las apps» — parseo de la RPC
/// admin_releases_listar, transiciones ofrecidas por
/// estado, estimación de afectados por fase sobre la flota
/// conocida y traducción de los códigos de error del
/// servidor. Sin Flutter ni red: la pantalla solo pinta lo
/// que aquí se calcula.
///
/// La fuente de verdad del estado es el servidor (tabla
/// app_releases, solo service_role): el panel lee y ordena
/// cambios por admin_release_accion, que valida puerta de
/// dueño, transición y cohorte. Aquí no se decide nada que
/// el servidor no vuelva a juzgar.
library;

import 'acceso_app_cache.dart';
import 'tiempo.dart';
import 'version_aviso.dart';
import 'versiones_flota.dart';

/// Una release del actualizador tal como la devuelve
/// admin_releases_listar. Parseo tolerante: un campo
/// ausente o de tipo inesperado degrada a su valor vacío,
/// nunca tumba la lista entera (misma pauta que
/// AccesoCliente.intentarDesdeJson).
class ReleaseActualizacion {
  final String id;
  final String app;
  final String versionName;
  final int versionCode;
  final String packageName;
  final String estado; // borrador | activa | pausada | revocada
  final int cohortPercent;
  final int sizeBytes;
  final String? notes;
  final DateTime? createdAt;
  final DateTime? activatedAt;
  final DateTime? pausedAt;
  final DateTime? revokedAt;
  final String? createdBy;
  final String? activatedBy;

  const ReleaseActualizacion({
    required this.id,
    required this.app,
    required this.versionName,
    required this.versionCode,
    required this.packageName,
    required this.estado,
    required this.cohortPercent,
    required this.sizeBytes,
    this.notes,
    this.createdAt,
    this.activatedAt,
    this.pausedAt,
    this.revokedAt,
    this.createdBy,
    this.activatedBy,
  });

  static String _txt(dynamic v) => v == null ? '' : '$v'.trim();

  static int _entero(dynamic v) =>
      v is num ? v.toInt() : (v is String ? int.tryParse(v.trim()) ?? 0 : 0);

  static DateTime? _fecha(dynamic v) =>
      v == null ? null : DateTime.tryParse('$v');

  static String? _txtOpcional(dynamic v) {
    final t = _txt(v);
    return t.isEmpty ? null : t;
  }

  factory ReleaseActualizacion.fromJson(Map<String, dynamic> j) =>
      ReleaseActualizacion(
        id: _txt(j['id']),
        app: _txt(j['app']),
        versionName: _txt(j['version_name']),
        versionCode: _entero(j['version_code']),
        packageName: _txt(j['package_name']),
        estado: _txt(j['estado']),
        cohortPercent: _entero(j['cohort_percent']),
        sizeBytes: _entero(j['size_bytes']),
        notes: _txtOpcional(j['notes']),
        createdAt: _fecha(j['created_at']),
        activatedAt: _fecha(j['activated_at']),
        pausedAt: _fecha(j['paused_at']),
        revokedAt: _fecha(j['revoked_at']),
        createdBy: _txtOpcional(j['created_by']),
        activatedBy: _txtOpcional(j['activated_by']),
      );

  bool get esBorrador => estado == 'borrador';
  bool get esActiva => estado == 'activa';
  bool get esPausada => estado == 'pausada';
  bool get esRevocada => estado == 'revocada';
}

/// Las acciones que el panel puede ordenar sobre una
/// release. El servidor vuelve a juzgar cada una.
enum AccionRelease { activar, pausar, revocar }

/// Nombre de la acción en el cable (p_accion de la RPC).
String nombreCableAccionRelease(AccionRelease a) => switch (a) {
      AccionRelease.activar => 'activar',
      AccionRelease.pausar => 'pausar',
      AccionRelease.revocar => 'revocar',
    };

/// Acciones ofrecidas según el estado (gemelo de la
/// máquina de estados de admin_release_accion):
/// borrador → activar; activa → subir fase, pausar,
/// revocar; pausada → reanudar, revocar; revocada →
/// ninguna (es terminal). Un estado desconocido no
/// ofrece nada: no se actúa sobre lo que no se entiende.
List<AccionRelease> accionesDeRelease(String estado) => switch (estado) {
      'borrador' => const [AccionRelease.activar],
      'activa' => const [
          AccionRelease.activar,
          AccionRelease.pausar,
          AccionRelease.revocar,
        ],
      'pausada' => const [AccionRelease.activar, AccionRelease.revocar],
      _ => const [],
    };

/// Rótulo del botón de activar según el estado de partida:
/// nacer (borrador), reanudar (pausada) o subir la fase
/// de la que ya está activa.
String rotuloActivarRelease(String estado) => switch (estado) {
      'pausada' => 'Reanudar fase…',
      'activa' => 'Subir fase…',
      _ => 'Activar fase…',
    };

/// Etiqueta del estado para la tarjeta de la release.
String etiquetaEstadoRelease(ReleaseActualizacion r) => switch (r.estado) {
      'borrador' => 'En borrador',
      'activa' => 'Activa · fase ${r.cohortPercent} %',
      'pausada' => 'Pausada · fase ${r.cohortPercent} %',
      'revocada' => 'Revocada',
      _ => r.estado,
    };

/// El código de error de una respuesta de las RPC de
/// releases, o null si la respuesta es ok. Una respuesta
/// sin 'ok' explícito se trata como error sin código
/// (SERVIDOR_SIN_SOPORTE lo pone la costura cuando la RPC
/// ni siquiera existe en el servidor).
String? errorDeRespuestaReleases(Map<String, dynamic> res) {
  if (res['ok'] == true) return null;
  final e = res['error'];
  return e == null ? 'DESCONOCIDO' : '$e';
}

/// La lista de releases de una respuesta ok de
/// admin_releases_listar. Con error o sin lista: vacía.
List<ReleaseActualizacion> releasesDeRespuesta(Map<String, dynamic> res) {
  if (errorDeRespuestaReleases(res) != null) return const [];
  final crudas = res['releases'];
  if (crudas is! List) return const [];
  return [
    for (final c in crudas)
      if (c is Map)
        ReleaseActualizacion.fromJson(Map<String, dynamic>.from(c)),
  ];
}

/// La release que devuelve admin_release_accion en
/// 'release', o null si no viene utilizable.
ReleaseActualizacion? releaseDeRespuestaAccion(Map<String, dynamic> res) {
  final c = res['release'];
  if (c is! Map) return null;
  final r = ReleaseActualizacion.fromJson(Map<String, dynamic>.from(c));
  return r.id.isEmpty ? null : r;
}

/// La versión que una activación dejó pausada sola
/// (diseño §5.2), para que el panel lo diga en voz alta.
String? versionPausadaPrevia(Map<String, dynamic> res) {
  final p = res['pausada_previa'];
  if (p is! Map) return null;
  final v = '${p['version_name'] ?? ''}'.trim();
  return v.isEmpty ? null : v;
}

/// Payload EXACTO de admin_release_accion (fijado por
/// test, pauta C-17 de anuncios): la cohorte solo viaja
/// al activar; pausar y revocar la mandan en null.
Map<String, dynamic> payloadAccionRelease({
  required String id,
  required AccionRelease accion,
  int? porcentaje,
}) =>
    {
      'p_id': id,
      'p_accion': nombreCableAccionRelease(accion),
      'p_cohort_percent':
          accion == AccionRelease.activar ? porcentaje : null,
    };

/// Traducción de los códigos del servidor a lenguaje
/// llano. Un código desconocido NUNCA se muestra crudo
/// (pauta de mensajeErrorAnuncio): cae al genérico.
String mensajeErrorRelease(String? codigo) => switch (codigo) {
      'SOLO_DUENO' =>
        'Solo la cuenta del dueño puede gobernar las actualizaciones.',
      'NO_EXISTE' =>
        'Esa actualización ya no está en el servidor. Recarga la lista.',
      'TRANSICION_INVALIDA' =>
        'Ese cambio no se puede hacer desde el estado actual. '
            'Recarga la lista.',
      'COHORTE_INVALIDA' =>
        'El porcentaje de la fase no es válido (tiene que ir de 0 a 100).',
      'SERVIDOR_SIN_SOPORTE' =>
        'Este servidor aún no soporta gobernar las actualizaciones '
            'desde la app.',
      _ => 'El servidor no aceptó el cambio. Inténtalo de nuevo.',
    };

/// Fases que el diálogo de activación ofrece (diseño
/// §5.4); el servidor admite cualquier entero 0–100.
const fasesReleaseSugeridas = [5, 25, 50, 100];

/// Estimación de una fase sobre la flota conocida
/// (diseño §5.4: el panel muestra cuántas instalaciones
/// registradas caen en la fase ANTES de confirmarla).
/// La cubeta real la calcula el servidor por instalación;
/// esto es una estimación proporcional sobre los clientes
/// con versión registrada por debajo de la release, y el
/// panel la presenta como estimación, no como promesa.
typedef EstimacionFase = ({
  int conVersion,
  int elegibles,
  int yaEnNueva,
  int sinRegistrar,
  int estimados,
});

EstimacionFase estimacionFaseRelease({
  required List<AccesoCliente> flota,
  required ReleaseActualizacion release,
  required int porcentaje,
}) {
  var conVersion = 0;
  var elegibles = 0;
  var yaEnNueva = 0;
  for (final a in flota) {
    final v = versionFlotaDe(a);
    if (v == null) continue;
    conVersion++;
    final cmp = compararVersionesEstricto(v, release.versionName);
    if (cmp == null) continue;
    if (cmp < 0) {
      elegibles++;
    } else {
      yaEnNueva++;
    }
  }
  return (
    conVersion: conVersion,
    elegibles: elegibles,
    yaEnNueva: yaEnNueva,
    sinRegistrar: flota.length - conVersion,
    estimados: (elegibles * porcentaje / 100).round(),
  );
}

/// Tamaño legible de la APK: MB con un decimal y coma
/// decimal (es-419), p. ej. 129863987 → «123,8 MB».
String formatoTamanoRelease(int bytes) {
  if (bytes <= 0) return '—';
  final mb = bytes / 1048576;
  return '${mb.toStringAsFixed(1).replaceAll('.', ',')} MB';
}

/// Fecha corta dd/mm/aaaa de un instante, o '' si no hay.
/// N141-05-03: las fechas del servidor vienen en UTC y se
/// pintaban crudas — una activación de las 8 pm en La
/// Habana salía con la fecha del día siguiente. Se
/// formatea sobre la pared habanera ([aHabana], que es
/// solo para mostrar: este es exactamente su uso).
String formatoFechaRelease(DateTime? f) {
  if (f == null) return '';
  final h = aHabana(f);
  String dos(int n) => n.toString().padLeft(2, '0');
  return '${dos(h.day)}/${dos(h.month)}/${h.year}';
}
