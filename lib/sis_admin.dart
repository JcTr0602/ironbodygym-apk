/// Gestión 1.48 · Familia F-SIS «Administración del sistema,
/// usuarios y pilares» (P-GES-73…85).
///
/// Contratos PUROS y testeables de la familia. Las pantallas
/// (Usuarios, Panel Admin, Ajustes, Comunidad, Versiones,
/// Pilares, Actividad, fotos, espejo, candados) consumen estas
/// funciones en vez de reimplementar cada regla: una sola fuente
/// por contrato, como manda la regla de despacho con fuente
/// citada de la casa.
///
/// Sub-aspectos NO decididos por Jc que aquí quedan INTACTOS y
/// solo anotados (no se construye nada sobre ellos):
/// - nº 4: rol al crear la cuenta de usuario APK (P-GES-73).
/// - nº 13: recuperación del PIN de bloqueo olvidado bien
///   formado (P-GES-77).
/// - nº 20: Control de Acceso en modo consulta para no-dueños
///   (P-GES-85).
/// - nº 22: fila propia para ops rechazadas en Actividad y
///   significado del badge (P-GES-81). El badge conserva UN
///   solo significado (pendientes de revisión) y no se crea
///   fila nueva.
library;

import 'dart:convert';

import 'marcadores_error.dart';

// ------------------------------------------------------------------
// Roles del sistema (P-GES-73, P-GES-75, P-GES-80)
// ------------------------------------------------------------------

/// Rol de sistema. SIN valor por defecto en ningún guardián:
/// quien decide exige un rol explícito y un rol desconocido
/// resuelve a [RolSistema.desconocido], que no acciona nada.
enum RolSistema { dueno, admin, entrenador, soloLectura, desconocido }

/// Resuelve el rol crudo (servidor/sesión) a [RolSistema].
/// Cualquier valor no reconocido —incluido null y ''— es
/// [RolSistema.desconocido]: fail-closed (P-GES-75).
RolSistema rolSistemaDe(Object? crudo) {
  switch ('${crudo ?? ''}'.trim().toLowerCase()) {
    case 'dueno':
    case 'dueño':
    case 'owner':
      return RolSistema.dueno;
    case 'admin':
    case 'administrador':
      return RolSistema.admin;
    case 'entrenador':
    case 'trainer':
      return RolSistema.entrenador;
    case 'solo_lectura':
    case 'solo lectura':
    case 'lectura':
    case 'readonly':
    case 'read_only':
      return RolSistema.soloLectura;
    default:
      return RolSistema.desconocido;
  }
}

/// P-GES-73: etiqueta con palabra de TODOS los roles. El rol
/// desconocido se dice «Sin clasificar», nunca se pinta con el
/// id crudo ni se disfraza de entrenador.
String etiquetaRolSistema(RolSistema rol) => switch (rol) {
      RolSistema.dueno => 'Dueño',
      RolSistema.admin => 'Administrador',
      RolSistema.entrenador => 'Entrenador',
      RolSistema.soloLectura => 'Solo lectura',
      RolSistema.desconocido => 'Sin clasificar',
    };

/// Etiqueta desde el rol crudo de una fila de usuarios.
String etiquetaRolCrudo(Object? crudo) =>
    etiquetaRolSistema(rolSistemaDe(crudo));

// ------------------------------------------------------------------
// P-GES-75 · Guardián de Ajustes fail-closed + catálogo único
// ------------------------------------------------------------------

/// Riesgo de una fila de Ajustes (decide su confirmación).
enum RiesgoAjuste { normal, sensible, destructivo }

/// Una fila del catálogo ÚNICO de Ajustes: título, sección,
/// audiencia (roles que la ven/accionan), riesgo y si exige
/// confirmación. Fuera los dos mapas de textos duplicados con
/// títulos fantasma: esta lista es la única fuente.
class FilaAjuste {
  final String id;
  final String seccion;
  final String titulo;
  final String subtitulo;
  final Set<RolSistema> audiencia;
  final RiesgoAjuste riesgo;
  final bool exigeConfirmacion;
  final bool requiereSesion;
  const FilaAjuste({
    required this.id,
    required this.seccion,
    required this.titulo,
    required this.subtitulo,
    required this.audiencia,
    this.riesgo = RiesgoAjuste.normal,
    this.exigeConfirmacion = false,
    this.requiereSesion = false,
  });
}

const _staff = {RolSistema.dueno, RolSistema.admin, RolSistema.entrenador};
const _staffConSesion = _staff; // importar respaldo: staff CON sesión (nº 1)
const _soloDueno = {RolSistema.dueno};
const _todosConocidos = {
  RolSistema.dueno,
  RolSistema.admin,
  RolSistema.entrenador,
  RolSistema.soloLectura,
};

/// Catálogo único tipado de Ajustes (P-GES-75).
const catalogoAjustes = <FilaAjuste>[
  FilaAjuste(
      id: 'cambiar_contrasena',
      seccion: 'Seguridad',
      titulo: 'Cambiar contraseña',
      subtitulo: 'La de tu cuenta del gym',
      audiencia: _todosConocidos,
      riesgo: RiesgoAjuste.sensible,
      exigeConfirmacion: true),
  FilaAjuste(
      id: 'pin_rapido',
      seccion: 'Seguridad',
      titulo: 'PIN rápido',
      subtitulo: 'Bloqueo rápido de la app',
      audiencia: _todosConocidos,
      riesgo: RiesgoAjuste.sensible,
      exigeConfirmacion: true),
  FilaAjuste(
      id: 'bloqueo_automatico',
      seccion: 'Seguridad',
      titulo: 'Bloqueo automático',
      subtitulo: 'Bloquear tras unos minutos sin uso',
      audiencia: _todosConocidos,
      riesgo: RiesgoAjuste.sensible),
  FilaAjuste(
      id: 'vincular_dispositivo',
      seccion: 'Seguridad',
      titulo: 'Vincular a este dispositivo',
      subtitulo: 'Avisa si entras desde otro teléfono',
      audiencia: _todosConocidos,
      riesgo: RiesgoAjuste.sensible,
      exigeConfirmacion: true),
  FilaAjuste(
      id: 'exportar_respaldo',
      seccion: 'Datos',
      titulo: 'Exportar respaldo',
      subtitulo: 'Guarda la base de datos para compartirla',
      audiencia: _soloDueno),
  // Titular nº 1 (decisión de Jc 2026-11-04, MANTENIDA):
  // importar respaldo = staff CON sesión, con su salvaguarda.
  FilaAjuste(
      id: 'importar_respaldo',
      seccion: 'Datos',
      titulo: 'Importar respaldo',
      subtitulo: 'Restaura una copia guardada',
      audiencia: _staffConSesion,
      riesgo: RiesgoAjuste.destructivo,
      requiereSesion: true,
      exigeConfirmacion: true),
  FilaAjuste(
      id: 'limpiar_cache',
      seccion: 'Datos',
      titulo: 'Limpiar caché',
      subtitulo: 'Libera espacio de fotos y datos temporales',
      audiencia: _staff,
      riesgo: RiesgoAjuste.destructivo,
      exigeConfirmacion: true),
  FilaAjuste(
      id: 'resincronizar_fotos',
      seccion: 'Datos',
      titulo: 'Resincronizar fotos',
      subtitulo: 'Vuelve a subir TODAS las fotos',
      audiencia: _staff,
      riesgo: RiesgoAjuste.destructivo,
      exigeConfirmacion: true),
];

FilaAjuste? filaAjustePorId(String id) {
  for (final f in catalogoAjustes) {
    if (f.id == id) return f;
  }
  return null;
}

/// EL GUARDIÁN (P-GES-75). El rol es OBLIGATORIO y sin valor
/// por defecto: hay que pasarlo siempre. Rol desconocido →
/// NADA accionable (ni visible como acción, ni ejecutable).
/// [conSesion] solo importa para las filas cuya audiencia es
/// «staff con sesión» (importar respaldo, titular nº 1).
bool ajusteAccionable({
  required RolSistema rol,
  required String idFila,
  bool conSesion = false,
}) {
  if (rol == RolSistema.desconocido) return false;
  final fila = filaAjustePorId(idFila);
  if (fila == null) return false;
  if (!fila.audiencia.contains(rol)) return false;
  if (fila.requiereSesion && !conSesion) return false;
  return true;
}

// ------------------------------------------------------------------
// P-GES-76 · Búsqueda de Ajustes por intención + perfil seguro
// ------------------------------------------------------------------

/// Sinónimos de intención por id de fila/sección: buscar
/// «seguridad» encuentra la sección Seguridad; «clave» el PIN
/// y la contraseña; «copia» el respaldo.
const _sinonimosAjustes = <String, List<String>>{
  'seguridad': ['seguridad', 'clave', 'contraseña', 'pin', 'bloqueo'],
  'cambiar_contrasena': ['clave', 'contraseña', 'password', 'seguridad'],
  'pin_rapido': ['pin', 'clave', 'bloqueo', 'seguridad', 'rapido'],
  'bloqueo_automatico': ['bloqueo', 'automatico', 'seguridad', 'pin'],
  'vincular_dispositivo': ['dispositivo', 'telefono', 'vincular', 'seguridad'],
  'exportar_respaldo': ['copia', 'respaldo', 'backup', 'exportar', 'guardar'],
  'importar_respaldo': ['copia', 'respaldo', 'backup', 'importar', 'restaurar'],
  'limpiar_cache': ['espacio', 'cache', 'limpiar', 'borrar'],
  'resincronizar_fotos': ['fotos', 'resincronizar', 'subir'],
};

String _normBusq(String s) => s
    .toLowerCase()
    .replaceAll('á', 'a')
    .replaceAll('é', 'e')
    .replaceAll('í', 'i')
    .replaceAll('ó', 'o')
    .replaceAll('ú', 'u')
    .replaceAll('ñ', 'n')
    .trim();

/// ¿La [fila] coincide con la [consulta]? Busca en sección +
/// título + subtítulo + sinónimos + valor visible opcional.
/// Una sección sin filas coincidentes NO se pinta (sin
/// cabeceras vacías ni botones huérfanos: la vista filtra por
/// esta misma función).
bool filaAjusteCoincide(FilaAjuste fila, String consulta,
    {String valorVisible = ''}) {
  final q = _normBusq(consulta);
  if (q.isEmpty) return true;
  final bolsa = _normBusq(
      '${fila.seccion} ${fila.titulo} ${fila.subtitulo} $valorVisible '
      '${(_sinonimosAjustes[fila.id] ?? const []).join(' ')} '
      '${(_sinonimosAjustes[_normBusq(fila.seccion)] ?? const []).join(' ')}');
  return q.split(RegExp(r'\s+')).every((t) => bolsa.contains(t));
}

/// P-GES-76 (GES-027 A-02, ALTA): si el perfil NO cargó, ningún
/// control editable se habilita sobre valores por defecto —
/// guardar podría sobrescribir el valor real. La vista pinta
/// error con «Reintentar» en el sitio.
bool controlesAjustesHabilitados({required bool perfilCargado}) =>
    perfilCargado;

// ------------------------------------------------------------------
// P-GES-77 · Seguridad y PIN: interlocks
// ------------------------------------------------------------------

/// Estado del PIN guardado.
enum EstadoPin { sinPin, sano, danado }

/// INTERLOCK DURO (P-GES-77): el bloqueo automático NO se
/// puede activar sin PIN, NI con el PIN dañado. Hoy el selector
/// solo exigía «tiene PIN».
bool bloqueoAutomaticoActivable({required EstadoPin pin}) =>
    pin == EstadoPin.sano;

/// La reparación del PIN dañado va por CONTRASEÑA DE LA
/// CUENTA (nunca por el PIN dañado mismo, que es
/// inverificable). (La recuperación de un PIN bien formado
/// olvidado es el titular nº 13, NO decidido: intacto.)
bool reparacionPinRequiereContrasena({required EstadoPin pin}) =>
    pin == EstadoPin.danado;

/// Quitar el PIN exige un SEGUNDO diálogo que nombre la
/// consecuencia (sin PIN no hay bloqueo rápido ni automático).
const consecuenciaQuitarPin =
    'Sin PIN rápido la app no podrá bloquearse con PIN ni '
    'automáticamente hasta que configures uno nuevo.';

/// Texto de alcance REAL de los diálogos destructivos de
/// Datos: limpiar caché nombra también la cola huérfana que
/// purga; resincronizar fotos dice que re-sube TODAS.
String alcanceLimpiarCache({required int huerfanas}) =>
    'Se borra la caché de fotos y datos temporales. También '
    'se purgan $huerfanas operaciones huérfanas de la cola '
    'que ya no tienen pantalla que las reclame.';
const alcanceResincronizarFotos =
    'Se vuelven a subir TODAS las fotos, no solo las que '
    'fallaron. Puede tardar y consumir datos.';

// ------------------------------------------------------------------
// P-GES-73 · Usuarios APK: verdad de estado
// ------------------------------------------------------------------

/// Caché local ESTRICTA de usuarios (P-GES-73): todo o error
/// declarado. Un JSON corrupto o una fila que no es mapa NO se
/// traga en silencio devolviendo una lista parcial/vacía sana:
/// lanza [FormatException] y la pantalla pinta el error.
List<Map<String, dynamic>> parsearUsuariosCacheEstricto(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  final decodificado = jsonDecode(raw);
  if (decodificado is! List) {
    throw const FormatException('usuarios_apk: no es una lista');
  }
  final out = <Map<String, dynamic>>[];
  for (final fila in decodificado) {
    if (fila is! Map) {
      throw const FormatException('usuarios_apk: fila no es un mapa');
    }
    out.add(Map<String, dynamic>.from(fila));
  }
  return out;
}

/// Usernames con una op `admin_usuario` aún en la cola: su fila
/// se marca «pendiente de sincronizar» hasta verse aplicada
/// (P-GES-73). [ops] son las filas vivas de ops_queue.
Set<String> usuariosPendientesDeAplicar(
    List<Map<String, dynamic>> ops) {
  final out = <String>{};
  for (final op in ops) {
    if ('${op['tipo'] ?? ''}' != 'admin_usuario') continue;
    final estado = '${op['estado'] ?? 'pendiente'}';
    if (estado == 'aplicada' || estado == 'descartada') continue;
    try {
      final p = op['payload'];
      final mapa = p is String
          ? (jsonDecode(p) as Map)
          : (p is Map ? p : const {});
      final u = '${mapa['username'] ?? ''}'.trim();
      if (u.isNotEmpty) out.add(u.toLowerCase());
    } catch (_) {
      // Payload ilegible: no inventa un username.
    }
  }
  return out;
}

/// Credencial ENMASCARADA para pintar: nunca la contraseña en
/// claro en una lista. La copia para compartir va por la vía
/// verificada de la pantalla (diálogo de credenciales).
String contrasenaEnmascarada(String password) =>
    password.isEmpty ? '' : '••••••••';

// ------------------------------------------------------------------
// P-GES-74 · Panel Admin / Diagnóstico / Bajada / Invitados
// ------------------------------------------------------------------

/// Conteo de pendientes NO fiable (la lectura falló): se dice
/// «No se pudo contar», nunca 0 (P-GES-74).
String textoConteoPendientes(int? conteo) =>
    conteo == null ? 'No se pudo contar' : '$conteo';

/// «Bajar todo» deshabilitado si el conteo de pendientes no es
/// fiable (P-GES-74): no se baja a ciegas.
bool bajarTodoHabilitado({required int? pendientes}) => pendientes != null;

/// Invitados frecuentes: sin ser dueño NO se cargan candidatos
/// (P-GES-74) y un umbral que falla no falla en silencio: la
/// carga devuelve error declarado, no lista vacía.
bool cargarCandidatosInvitadosFrecuentes({required bool esDueno}) => esDueno;

// ------------------------------------------------------------------
// P-GES-78 · Comunidad: badge derivado y confirmación
// ------------------------------------------------------------------

/// Badge de reportes DERIVADO de la lista cargada (P-GES-78):
/// sin lista cargada no hay badge (null), nunca un número
/// guardado aparte que pueda desincronizarse.
int? badgeReportesComunidad(List<dynamic>? reportesCargados) =>
    reportesCargados?.length;

/// Toda acción destructiva de moderación exige DialogoApp que
/// nombre cliente y consecuencia ANTES de ejecutarse.
bool moderacionDestructivaConfirmada({required bool confirmo}) => confirmo;

// ------------------------------------------------------------------
// P-GES-79 · Versiones: flota honesta y oleadas
// ------------------------------------------------------------------

/// Estado tipado de la flota: un fallo NUNCA es «flota vacía».
enum EstadoFlota { cargando, datos, error }

/// Sin flota usable (cargando o error), «Activar fase» queda
/// deshabilitado con su salida (P-GES-79).
bool activarFaseHabilitado({required EstadoFlota flota}) =>
    flota == EstadoFlota.datos;

/// El éxito de una acción sobre una release solo se anuncia
/// si la RECARGA lo confirma en la lista (P-GES-79).
bool exitoReleaseConfirmado({
  required String releaseId,
  required String faseEsperada,
  required List<Map<String, dynamic>> listaRecargada,
}) =>
    listaRecargada.any((r) =>
        '${r['id']}' == releaseId && '${r['fase']}' == faseEsperada);

// ------------------------------------------------------------------
// P-GES-80 · Pilares y puertas
// ------------------------------------------------------------------

/// Pestañas del pilar Negocio por rol (P-GES-80). La pestaña
/// activa SIEMPRE es válida para el rol: si el rol cambia, la
/// vista cae a la primera de su lista, nunca pantalla en blanco.
///
/// Titular nº 6 DECIDIDO: solo lectura entra al pilar Negocio
/// SOLO con la pestaña «Referencia» (Horario, Info pública y
/// Novedades; sin Caja ni nómina).
List<String> pestanasNegocioPorRol(RolSistema rol) => switch (rol) {
      RolSistema.dueno => const ['caja', 'nomina', 'equipo', 'reglas'],
      RolSistema.admin => const ['caja', 'nomina', 'equipo', 'reglas'],
      RolSistema.entrenador => const ['entregar', 'minomina', 'misturnos'],
      RolSistema.soloLectura => const ['referencia'],
      RolSistema.desconocido => const <String>[],
    };

/// Destinos de la pestaña «Referencia» de solo lectura.
const destinosReferenciaSoloLectura = <String>[
  'Horario',
  'Info pública',
  'Novedades',
];

/// Pestaña válida: la pedida si el rol la tiene; si no, la
/// primera del rol (o null si el rol no tiene ninguna).
String? pestanaNegocioValida(RolSistema rol, String pedida) {
  final lista = pestanasNegocioPorRol(rol);
  if (lista.isEmpty) return null;
  return lista.contains(pedida) ? pedida : lista.first;
}

/// Compuerta de permisos con TRES desenlaces (P-GES-80):
/// permitido / denegado / sin-comprobar (con reintento propio
/// en el diálogo). «Sin comprobar» NUNCA vale como permitido.
enum DesenlacePuerta { permitido, denegado, sinComprobar }

DesenlacePuerta desenlacePuerta({required bool? permisoComprobado}) =>
    permisoComprobado == null
        ? DesenlacePuerta.sinComprobar
        : (permisoComprobado
            ? DesenlacePuerta.permitido
            : DesenlacePuerta.denegado);

bool puertaAbre(DesenlacePuerta d) => d == DesenlacePuerta.permitido;

// ------------------------------------------------------------------
// P-GES-81 · Actividad: foto única, badge y parser único
// ------------------------------------------------------------------

/// Parser ÚNICO de importes de Actividad (P-GES-81): acepta
/// num, «1.500», «1500.50» y «1 500»; lo ilegible es null
/// (sin inventar 0).
double? parsearImporteActividad(Object? crudo) {
  if (crudo is num) return crudo.toDouble();
  if (crudo == null) return null;
  var s = '$crudo'.trim().replaceAll(' ', '');
  if (s.isEmpty) return null;
  // Miles con punto y decimales con coma/punto: «1.500,50».
  if (s.contains(',') && s.contains('.')) {
    s = s.replaceAll('.', '').replaceAll(',', '.');
  } else if (s.contains(',')) {
    s = s.replaceAll(',', '.');
  } else if (RegExp(r'^\d{1,3}(\.\d{3})+$').hasMatch(s)) {
    s = s.replaceAll('.', '');
  }
  return double.tryParse(s);
}

/// Huella de caso de auditoría (P-GES-81): `tipo|id`. Una
/// huella con id VACÍO jamás suprime casos ajenos: la clave de
/// supresión solo existe con id no vacío.
String? claveCasoAuditoria({required String tipo, required String id}) {
  final i = id.trim();
  if (i.isEmpty) return null;
  return '${tipo.trim()}|$i';
}

/// Significado ÚNICO del badge de Actividad (titular nº 22 NO
/// decidido: se conserva este único significado, sin fila
/// nueva para rechazadas): operaciones que necesitan revisión
/// del dueño. La línea base se resta siempre igual.
int badgeActividad({required int necesitanRevision, int lineaBase = 0}) {
  final n = necesitanRevision - lineaBase;
  return n < 0 ? 0 : n;
}

// ------------------------------------------------------------------
// P-GES-82 · Arranque, sesión y login
// ------------------------------------------------------------------

/// Clasificador ÚNICO de errores de login (P-GES-82): cada
/// clase lleva su palabra; lo desconocido se registra en
/// AppLog por el llamador y se dice en llano, nunca «error».
String palabraErrorLogin(Object error) {
  // A10-12·a: detección común por unión de marcadores
  // (marcadores_error.dart); el TEXTO sigue siendo el del
  // login. El timeout conserva su frase propia, como antes.
  final s = '$error'.toLowerCase();
  if (s.contains('timeout') || s.contains('timed out')) {
    return 'La conexión tardó demasiado. Revisa la señal e inténtalo otra vez.';
  }
  if (esErrorDeCredenciales(error)) {
    return 'Usuario o contraseña incorrectos.';
  }
  if (esErrorDeRed(error)) {
    return 'Sin conexión con el servidor. Revisa la señal e inténtalo otra vez.';
  }
  return 'No se pudo entrar. Inténtalo otra vez.';
}

/// Trabajo pendiente (para no cerrar sesión a ciegas): hay
/// ops vivas en la cola o fotos sin subir.
bool hayTrabajoPendiente({required int opsVivas, required int fotosSinSubir}) =>
    opsVivas > 0 || fotosSinSubir > 0;

// ------------------------------------------------------------------
// P-GES-83 · Fotos: copia gestionada segura
// ------------------------------------------------------------------

/// Nombre ÚNICO de copia gestionada (P-GES-83): incluye el id
/// de la fila y un sufijo de intento — nada de sobrescribir la
/// foto de otra fila reutilizando el nombre destino.
String nombreCopiaGestionada({
  required String filaId,
  required String extension,
  required String sufijoUnico,
}) {
  final ext = extension.startsWith('.') ? extension : '.$extension';
  final idLimpio = filaId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  return 'foto_${idLimpio}_$sufijoUnico$ext';
}

/// La foto recuperada se acepta SOLO si su validación pasa
/// (fail-closed): ante la duda se descarta en diálogo, nunca
/// sobrescribe la vigente (P-GES-83).
bool fotoRecuperadaAceptable({required bool validacionOk}) => validacionOk;

// ------------------------------------------------------------------
// P-GES-84 · Espejo: rescate comprobado contra lo que había
// ------------------------------------------------------------------

/// Resultado del rescate del espejo comparado con
/// `clientesPrevios` (P-GES-84): completo / parcial / vacío /
/// indeterminado. Queda pintado en la tarjeta, no solo en un
/// snack.
enum ResultadoRescate { completo, parcial, vacio, indeterminado }

ResultadoRescate resultadoRescateEspejo({
  required int clientesPrevios,
  required int? clientesTrasRescate,
}) {
  if (clientesTrasRescate == null) return ResultadoRescate.indeterminado;
  if (clientesTrasRescate == 0) return ResultadoRescate.vacio;
  if (clientesPrevios > 0 && clientesTrasRescate < clientesPrevios) {
    return ResultadoRescate.parcial;
  }
  return ResultadoRescate.completo;
}

String palabraRescate(ResultadoRescate r, {required int previos}) =>
    switch (r) {
      ResultadoRescate.completo => 'Rescate completo',
      ResultadoRescate.parcial =>
        'Rescate parcial: faltan clientes de los $previos que había',
      ResultadoRescate.vacio =>
        'Rescate vacío: había $previos clientes y ahora no hay ninguno',
      ResultadoRescate.indeterminado =>
        'No se pudo comprobar el resultado del rescate',
    };

// ------------------------------------------------------------------
// P-GES-85 · Candados de acceso y recogida: contratos cerrados
// ------------------------------------------------------------------

/// Resultado EXPLÍCITO de enviar un candado (P-GES-85):
/// encolada / descartada / error. El estado «encolado» se dice
/// honesto: «encendido en este teléfono · por subir».
enum ResultadoCandado { encolada, descartada, error }

String palabraCandado(ResultadoCandado r) => switch (r) {
      ResultadoCandado.encolada => 'Encendido en este teléfono · por subir',
      ResultadoCandado.descartada => 'Candado descartado',
      ResultadoCandado.error => 'No se pudo guardar el candado',
    };

/// Guarda contra candado DUPLICADO: ya existe uno vigente o
/// encolado para la misma identidad de dominio → no se crea
/// otro (P-GES-85). La identidad es por dominio (telegram_id),
/// nunca claves crudas visibles.
bool candadoDuplicado({
  required String identidadDominio,
  required List<Map<String, dynamic>> candadosExistentes,
}) {
  final id = identidadDominio.trim();
  if (id.isEmpty) return false;
  return candadosExistentes.any((c) =>
      '${c['identidad'] ?? ''}'.trim() == id &&
      (c['vigente'] == true || c['encolado'] == true));
}

/// Recogida (P-GES-85): autor > 0 y uuid REAL obligatorios —
/// nunca el literal «null» como uuid ni autor 0. Devuelve el
/// mensaje de error o null si el payload vale.
String? validarPayloadRecogida({
  required int autorId,
  required String opUuid,
}) {
  if (autorId <= 0) return 'La recogida necesita un autor válido.';
  final u = opUuid.trim();
  if (u.isEmpty || u.toLowerCase() == 'null') {
    return 'La recogida necesita un identificador real.';
  }
  return null;
}

/// Consecuencia calculada de la recogida sobre el pendiente,
/// para el CampoMoneda del flujo: cubre / queda anticipada /
/// queda pendiente.
/// A10-32·a (SOL): un monto como se LEE en un texto —
/// redondeado a centavos SOLO para pintarlo (30.0 → «30»,
/// 0.30000000000000004 → «0.3»); el valor calculado y el
/// guardado no se tocan.
String _montoTextoRecogida(double v) {
  final r = (v * 100).round() / 100;
  return r == r.roundToDouble() ? '${r.round()}' : '$r';
}

String consecuenciaRecogida({
  required double pendiente,
  required double recogido,
}) {
  if (recogido >= pendiente && pendiente > 0) {
    final sobra = recogido - pendiente;
    return sobra > 0
        ? 'Cubre el pendiente y quedan '
            '${_montoTextoRecogida(sobra)} anticipados'
        : 'Cubre el pendiente';
  }
  if (pendiente <= 0 && recogido > 0) {
    return 'Queda anticipada: no había pendiente';
  }
  final falta = pendiente - recogido;
  return 'Queda pendiente ${_montoTextoRecogida(falta)} por entregar';
}
