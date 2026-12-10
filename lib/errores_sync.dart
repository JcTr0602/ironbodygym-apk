/// v1.2.9+43: clasificación y traducción completa de errores de sync.
///
/// Arquitectura de blindaje anti-fugas técnicas (Gemini R3):
/// - NINGÚN mensaje técnico llega al usuario
/// - Regla de la verdad: solo se afirma "datos guardados" si SQLite tuvo éxito
/// - Todo error tiene: mensaje simple + acción concreta + botón
library;

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Categoría del error: decide el tratamiento.
enum TipoErrorSync {
  /// Reintentable con backoff (timeout, sin red, 5xx, 429).
  transitorio,

  /// No se arregla reintentando (400, 404, payload inválido).
  permanente,

  /// Requiere re-autenticación (401, sesión vencida).
  auth,

  /// Conflicto de edición concurrente (409).
  conflicto,

  /// Error local del dispositivo (SQLite, disco).
  local,

  /// Permiso del sistema denegado (cámara, almacenamiento).
  permiso,

  /// El servidor rechazó el contenido (validación de negocio).
  validacion,

  /// P-GES-09 (1.48): lo que no se reconoce NO es transitorio:
  /// no se ofrece reintentar a ciegas un error que puede ser
  /// permanente; se pide soporte/bitácora.
  desconocido,
}

/// Acción del botón primario en la UI.
enum AccionBoton {
  reintentar,
  iniciarSesion,
  verAjustes,
  corregir,
  refrescarTodo,
  esperar,
  contactarSoporte,
  entendido,
}

/// Error clasificado con mensaje humano y acción sugerida.
class ErrorSync {
  /// Código estable, ej. 'sin_conexion', 'timeout', 'servidor_error'.
  final String codigo;
  final TipoErrorSync tipo;

  /// Mensaje en lenguaje humano (sin tecnicismos ni detalles internos).
  final String mensaje;

  /// Qué debe hacer el usuario (instrucción concreta).
  final String accionTexto;

  /// Acción del botón primario.
  final AccionBoton accionBoton;

  /// ¿Los datos del usuario quedaron guardados en el teléfono
  /// pese al error? Regla de la verdad: nunca afirmar «datos a
  /// salvo» sin base. Auditoría Definitiva (B-8): el
  /// clasificador por sí solo NO puede saberlo — lo estima por
  /// el TIPO de error (red/timeout/5xx ⇒ probablemente sí,
  /// porque el llamador típico ya encoló la op; SQLite/disco/
  /// validación ⇒ no). El llamador que SÍ lo sabe lo declara
  /// con el parámetro `persistenciaConfirmada` de
  /// [traducirErrorSync] y su palabra manda sobre la estima.
  final bool datosGuardadosLocalmente;

  /// Detalle técnico original, solo para logs/depuración. Nunca mostrar al usuario.
  final String? detalleTecnicoOculto;

  const ErrorSync({
    required this.codigo,
    required this.tipo,
    required this.mensaje,
    required this.accionTexto,
    required this.accionBoton,
    required this.datosGuardadosLocalmente,
    this.detalleTecnicoOculto,
  });
}

/// P-GES-09 (1.48, B00-P3/B-01): EL REGISTRO CANÓNICO ÚNICO
/// de errores de sync: código → tipo → mensaje → acción →
/// botón → persistencia estimada → causa corta → frase
/// completa de corrida (si el código es un desenlace).
/// De esta tabla derivan: el clasificador por código HTTP
/// ([_errorPorCodigoHttp] vía [_desdeRegistro]), la causa
/// corta ([_causaCortaErrorSync]), el set de códigos
/// conocidos ([codigosErrorSyncConocidos]) y las frases
/// completas ([_frasesCompletasErrorSync]). Antes ese
/// conocimiento vivía triplicado en tres estructuras que
/// podían divergir (un código con frase pero sin registro
/// se pintaba crudo: el caso `presupuesto_agotado` de SP-02).
typedef EntradaErrorSync = ({
  TipoErrorSync tipo,
  String mensaje,
  String accionTexto,
  AccionBoton accionBoton,
  bool datosGuardados,
  String causaCorta,
  String? fraseCompleta,
});

const Map<String, EntradaErrorSync> registroErroresSync = {
  'permiso_camara': (
    tipo: TipoErrorSync.permiso,
    mensaje: 'La app no tiene permiso para usar la cámara.',
    accionTexto: 'Activa el permiso de cámara en los ajustes del teléfono.',
    accionBoton: AccionBoton.verAjustes,
    datosGuardados: true,
    causaCorta: 'la app no tiene permiso para usar la cámara',
    fraseCompleta: null,
  ),
  'permiso_almacen': (
    tipo: TipoErrorSync.permiso,
    mensaje: 'La app necesita permiso para guardar fotos.',
    accionTexto: 'Permite el acceso a las fotos en los ajustes del teléfono.',
    accionBoton: AccionBoton.verAjustes,
    datosGuardados: true,
    causaCorta: 'la app necesita permiso para guardar fotos',
    fraseCompleta: null,
  ),
  'disco_lleno': (
    tipo: TipoErrorSync.local,
    mensaje: 'El teléfono no tiene espacio libre.',
    accionTexto: 'Libera espacio borrando fotos o archivos viejos.',
    accionBoton: AccionBoton.entendido,
    datosGuardados: false,
    causaCorta: 'el teléfono no tiene espacio libre',
    fraseCompleta: null,
  ),
  'bd_bloqueada': (
    tipo: TipoErrorSync.local,
    mensaje: 'El teléfono está ocupado con otra tarea.',
    accionTexto: 'Espera unos segundos y vuelve a intentarlo.',
    accionBoton: AccionBoton.reintentar,
    datosGuardados: false,
    causaCorta: 'el teléfono está ocupado con otra tarea',
    fraseCompleta: null,
  ),
  'bd_corrupta': (
    tipo: TipoErrorSync.local,
    mensaje: 'Hubo un problema con los datos guardados en el teléfono.',
    accionTexto: 'Contacta al soporte para reparar la aplicación.',
    accionBoton: AccionBoton.contactarSoporte,
    datosGuardados: false,
    causaCorta: 'hubo un problema con los datos guardados en el teléfono',
    fraseCompleta: null,
  ),
  'desfase_servidor': (
    tipo: TipoErrorSync.conflicto,
    mensaje: 'Hay información nueva del servidor por descargar.',
    accionTexto: 'Toca el botón para actualizar los datos.',
    accionBoton: AccionBoton.refrescarTodo,
    datosGuardados: true,
    causaCorta: 'hay información nueva del servidor por descargar',
    fraseCompleta: null,
  ),
  'foto_subida_fallida': (
    tipo: TipoErrorSync.transitorio,
    mensaje: 'No se pudo subir la foto por la conexión.',
    accionTexto: 'Se reintentará automáticamente cuando mejore la señal.',
    accionBoton: AccionBoton.reintentar,
    datosGuardados: true,
    causaCorta: 'no se pudo subir una foto por la conexión',
    fraseCompleta: null,
  ),
  'foto_muy_pesada': (
    tipo: TipoErrorSync.transitorio,
    mensaje: 'La foto es muy grande para esta conexión.',
    accionTexto: 'La app la comprimirá automáticamente.',
    accionBoton: AccionBoton.reintentar,
    datosGuardados: true,
    causaCorta: 'una foto es muy grande para esta conexión',
    fraseCompleta: null,
  ),
  'sesion_caducada': (
    tipo: TipoErrorSync.auth,
    mensaje: 'Tu sesión venció.',
    accionTexto: 'Entra de nuevo con tu usuario para continuar.',
    accionBoton: AccionBoton.iniciarSesion,
    datosGuardados: true,
    causaCorta: 'tu sesión venció',
    fraseCompleta: null,
  ),
  'sin_permiso_rol': (
    tipo: TipoErrorSync.auth,
    mensaje: 'No puedes hacer esta acción con tu cuenta.',
    accionTexto: 'Consulta al responsable de tu organización.',
    accionBoton: AccionBoton.entendido,
    datosGuardados: true,
    causaCorta: 'tu cuenta no tiene permiso para esta acción',
    fraseCompleta: null,
  ),
  'respuesta_invalida': (
    tipo: TipoErrorSync.transitorio,
    mensaje: 'El servidor respondió con datos que no se pudieron leer.',
    accionTexto:
        'Tus datos están guardados en el teléfono. Se reintentará solo.',
    accionBoton: AccionBoton.reintentar,
    datosGuardados: true,
    causaCorta: 'el servidor respondió con datos que no se pudieron leer',
    fraseCompleta: null,
  ),
  'sin_conexion': (
    tipo: TipoErrorSync.transitorio,
    mensaje: 'No hay conexión a internet.',
    accionTexto:
        'Tus datos están guardados en el teléfono. Se enviarán solos cuando vuelva la señal.',
    accionBoton: AccionBoton.reintentar,
    datosGuardados: true,
    causaCorta: 'no hay conexión a internet',
    fraseCompleta: null,
  ),
  'tiempo_agotado': (
    tipo: TipoErrorSync.transitorio,
    mensaje: 'La conexión está muy lenta.',
    accionTexto: 'Inténtalo de nuevo en un lugar con mejor señal.',
    accionBoton: AccionBoton.reintentar,
    datosGuardados: true,
    causaCorta: 'la conexión está muy lenta',
    fraseCompleta: null,
  ),
  'servidor_ocupado': (
    tipo: TipoErrorSync.transitorio,
    mensaje: 'El sistema está muy ocupado ahora mismo.',
    accionTexto: 'Espera unos minutos y vuelve a intentarlo.',
    accionBoton: AccionBoton.esperar,
    datosGuardados: true,
    causaCorta: 'el sistema está muy ocupado ahora mismo',
    fraseCompleta: null,
  ),
  'servidor_caido': (
    tipo: TipoErrorSync.transitorio,
    mensaje: 'El servidor tiene un problema temporal.',
    accionTexto: 'Tus datos están guardados. Se reintentará solo.',
    accionBoton: AccionBoton.reintentar,
    datosGuardados: true,
    causaCorta: 'el servidor tiene un problema temporal',
    fraseCompleta: null,
  ),
  'servidor_no_responde': (
    tipo: TipoErrorSync.transitorio,
    mensaje: 'No se pudo contactar el servidor.',
    accionTexto:
        'Tus datos están guardados en el teléfono. Se reintentará solo.',
    accionBoton: AccionBoton.reintentar,
    datosGuardados: true,
    causaCorta: 'no se pudo contactar el servidor',
    fraseCompleta: null,
  ),
  'validacion_negocio': (
    tipo: TipoErrorSync.validacion,
    mensaje: 'Los datos no son válidos.',
    accionTexto: 'Corrige los campos marcados e inténtalo de nuevo.',
    accionBoton: AccionBoton.corregir,
    datosGuardados: false,
    causaCorta: 'los datos no son válidos',
    fraseCompleta: null,
  ),
  'conflicto_edicion': (
    tipo: TipoErrorSync.conflicto,
    mensaje: 'Esta información se cambió desde otro teléfono.',
    accionTexto: 'Revisa los datos actuales antes de guardar de nuevo.',
    accionBoton: AccionBoton.refrescarTodo,
    datosGuardados: false,
    causaCorta: 'esta información se cambió desde otro teléfono',
    fraseCompleta: null,
  ),
  'no_encontrado': (
    tipo: TipoErrorSync.permanente,
    mensaje: 'No se encontró esta información en el servidor.',
    accionTexto: 'Toca el botón para actualizar todos los datos.',
    accionBoton: AccionBoton.refrescarTodo,
    datosGuardados: true,
    causaCorta: 'no se encontró esta información en el servidor',
    fraseCompleta: null,
  ),
  'desconocido': (
    tipo: TipoErrorSync.desconocido,
    mensaje: 'Hubo un problema al sincronizar.',
    accionTexto: 'Si el problema sigue, contacta al soporte.',
    accionBoton: AccionBoton.entendido,
    datosGuardados: false,
    causaCorta: 'hubo un problema al sincronizar',
    fraseCompleta: null,
  ),
  // Desenlaces de corrida (los fija el motor): su frase
  // completa ES su texto visible; causa corta para componer.
  'sesion_invalida': (
    tipo: TipoErrorSync.auth,
    mensaje: 'La sesión no es válida: cierra sesión y entra de nuevo.',
    accionTexto: 'Cierra sesión y entra de nuevo.',
    accionBoton: AccionBoton.iniciarSesion,
    datosGuardados: true,
    causaCorta: 'tu sesión no es válida',
    fraseCompleta: 'La sesión no es válida: cierra sesión y entra de nuevo.',
  ),
  'espejo_vacio': (
    tipo: TipoErrorSync.conflicto,
    mensaje: 'El teléfono quedó sin clientes aunque el servidor tiene datos.',
    accionTexto: 'Se forzará la re-descarga de clientes en el próximo ciclo.',
    accionBoton: AccionBoton.refrescarTodo,
    datosGuardados: true,
    causaCorta: 'el teléfono quedó sin clientes',
    fraseCompleta: 'El teléfono quedó sin clientes aunque el '
        'servidor tiene datos: se forzará la re-descarga de '
        'clientes en el próximo ciclo.',
  ),
  'tabla_caida': (
    tipo: TipoErrorSync.conflicto,
    mensaje: 'Una tabla lleva varias pasadas sin aparecer en el servidor.',
    accionTexto: 'Revisa la Salud de la sincronización.',
    accionBoton: AccionBoton.entendido,
    datosGuardados: true,
    causaCorta: 'una tabla no aparece en el servidor',
    fraseCompleta: 'Una tabla que antes bajaba bien lleva '
        'varias pasadas sin aparecer en el servidor. Revisa '
        'la Salud de la sincronización.',
  ),
  'descarga_incidencias': (
    tipo: TipoErrorSync.transitorio,
    mensaje: 'La descarga de incidencias falló.',
    accionTexto: 'Se reintentará en el próximo ciclo.',
    accionBoton: AccionBoton.reintentar,
    datosGuardados: true,
    causaCorta: 'la descarga de incidencias falló',
    fraseCompleta: 'La descarga de incidencias falló; '
        'se reintentará en el próximo ciclo.',
  ),
  'bajada_incompleta': (
    tipo: TipoErrorSync.transitorio,
    mensaje: 'La descarga quedó incompleta.',
    accionTexto: 'Se reintentará en el próximo ciclo.',
    accionBoton: AccionBoton.reintentar,
    datosGuardados: true,
    causaCorta: 'quedó incompleta',
    fraseCompleta: 'La descarga quedó incompleta; se '
        'reintentará en el próximo ciclo.',
  ),
  'subida_incompleta': (
    tipo: TipoErrorSync.transitorio,
    mensaje: 'La subida dejó operaciones sin enviar.',
    accionTexto: 'Se reintentarán en el próximo ciclo.',
    accionBoton: AccionBoton.reintentar,
    datosGuardados: true,
    causaCorta: 'quedaron operaciones sin enviar',
    fraseCompleta: 'La subida dejó operaciones sin '
        'enviar; se reintentarán en el próximo ciclo.',
  ),
  'presupuesto_agotado': (
    tipo: TipoErrorSync.transitorio,
    mensaje: 'La sincronización se detuvo al agotar su presupuesto.',
    accionTexto:
        'Lo que bajó quedó aplicado; el resto seguirá en el próximo ciclo.',
    accionBoton: AccionBoton.esperar,
    datosGuardados: true,
    causaCorta: 'se agotó el presupuesto de la corrida',
    fraseCompleta: 'La sincronización se detuvo al '
        'agotar su presupuesto de tiempo y red; lo que bajó '
        'quedó aplicado y el resto seguirá en el próximo ciclo.',
  ),
};

/// Traduce cualquier error a un ErrorSync con mensaje en lenguaje simple.
/// GARANTIZA que ningún término técnico llegue al usuario.
///
/// Auditoría Definitiva (B-8): [persistenciaConfirmada] es la
/// persistencia REAL declarada por el llamador: si se pasa,
/// manda sobre la estima por tipo de error del clasificador
/// para `datosGuardadosLocalmente`. Los llamadores del motor
/// de sync describen fallos de ops YA encoladas (persistencia
/// cierta por construcción) y pasan `true`; un flujo sin
/// escritura local previa debe pasar `false` o no prometer.
ErrorSync traducirErrorSync(Object error,
    {int? httpStatus, StackTrace? stack, bool? persistenciaConfirmada}) {
  final base =
      _clasificarErrorSync(error, httpStatus: httpStatus, stack: stack);
  if (persistenciaConfirmada == null ||
      persistenciaConfirmada == base.datosGuardadosLocalmente) {
    return base;
  }
  return ErrorSync(
    codigo: base.codigo,
    tipo: base.tipo,
    mensaje: base.mensaje,
    accionTexto: base.accionTexto,
    accionBoton: base.accionBoton,
    datosGuardadosLocalmente: persistenciaConfirmada,
    detalleTecnicoOculto: base.detalleTecnicoOculto,
  );
}

/// P-GES-09 (1.48): constructor desde el REGISTRO CANÓNICO
/// ([registroErroresSync]): mensaje, acción, botón, tipo y
/// persistencia estimada salen de la tabla única, no de
/// literales repartidos por el clasificador.
ErrorSync _desdeRegistro(String codigo, String detalle) {
  final e = registroErroresSync[codigo]!;
  return ErrorSync(
    codigo: codigo,
    tipo: e.tipo,
    mensaje: e.mensaje,
    accionTexto: e.accionTexto,
    accionBoton: e.accionBoton,
    datosGuardadosLocalmente: e.datosGuardados,
    detalleTecnicoOculto: detalle,
  );
}

/// P-GES-09 (1.48): clasificación por código HTTP (contexto
/// estructurado). Null = el código no decide (p. ej. 2xx/3xx o
/// un 4xx sin rama): manda el texto.
ErrorSync? _errorPorCodigoHttp(int httpStatus, String detalle) {
  if (httpStatus == 401) return _desdeRegistro('sesion_caducada', 'HTTP 401');
  if (httpStatus == 403) return _desdeRegistro('sin_permiso_rol', 'HTTP 403');
  if (httpStatus == 429) return _desdeRegistro('servidor_ocupado', 'HTTP 429');
  if (httpStatus >= 500) {
    return _desdeRegistro('servidor_caido', 'HTTP $httpStatus');
  }
  if (httpStatus == 409) {
    return _desdeRegistro('conflicto_edicion', 'HTTP 409');
  }
  if (httpStatus == 400 || httpStatus == 422) {
    return _desdeRegistro('validacion_negocio', 'HTTP $httpStatus');
  }
  if (httpStatus == 404) return _desdeRegistro('no_encontrado', 'HTTP 404');
  if (httpStatus == 408) return _desdeRegistro('tiempo_agotado', 'HTTP 408');
  return null;
}

ErrorSync _clasificarErrorSync(Object error,
    {int? httpStatus, StackTrace? stack}) {
  final raw = error.toString().toLowerCase();

  // P-GES-09 (1.48, B00 B-03/B-10): el CONTEXTO ESTRUCTURADO
  // manda sobre el texto. Con código HTTP conocido, la clase
  // sale del código — antes el texto se juzgaba primero y un
  // «status» (que contiene «tus») de un error de autenticación
  // caía en la rama multimedia, y un 5xx con «invalid» en el
  // cuerpo caía en validación. Sin código HTTP se sigue por
  // el texto, con la autenticación ANTES que multimedia.
  if (httpStatus != null) {
    final porCodigo = _errorPorCodigoHttp(httpStatus, error.toString());
    if (porCodigo != null) return porCodigo;
  }

  // P-GES-09 (1.48): la AUTENTICACIÓN por texto va ANTES
  // que multimedia: un fallo de sesión cuyo texto mencione
  // la subida («upload unauthorized» y similares) es de
  // sesión, no de foto.
  if (raw.contains('jwt') ||
      raw.contains('sessionexpired') ||
      raw.contains('sesión vencida') ||
      raw.contains('unauthorized')) {
    return _desdeRegistro('sesion_caducada', error.toString());
  }
  if (raw.contains('forbidden')) {
    return _desdeRegistro('sin_permiso_rol', error.toString());
  }

  // 1. Permisos del sistema operativo
  if (raw.contains('cameradenied') ||
      raw.contains('camera permission') ||
      (raw.contains('camera') && raw.contains('denied'))) {
    return ErrorSync(
      codigo: 'permiso_camara',
      tipo: TipoErrorSync.permiso,
      mensaje: 'La app no tiene permiso para usar la cámara.',
      accionTexto: 'Activa el permiso de cámara en los ajustes del teléfono.',
      accionBoton: AccionBoton.verAjustes,
      datosGuardadosLocalmente: true,
      detalleTecnicoOculto: error.toString(),
    );
  }
  if ((raw.contains('storage') || raw.contains('photos')) &&
      (raw.contains('denied') || raw.contains('permission'))) {
    return ErrorSync(
      codigo: 'permiso_almacen',
      tipo: TipoErrorSync.permiso,
      mensaje: 'La app necesita permiso para guardar fotos.',
      accionTexto: 'Permite el acceso a las fotos en los ajustes del teléfono.',
      accionBoton: AccionBoton.verAjustes,
      datosGuardadosLocalmente: true,
      detalleTecnicoOculto: error.toString(),
    );
  }

  // 2. Almacenamiento local / SQLite (Regla de la verdad: datos NO guardados)
  if (raw.contains('sqlite_full') ||
      raw.contains('no space left') ||
      raw.contains('disk full') ||
      raw.contains('enospc')) {
    return ErrorSync(
      codigo: 'disco_lleno',
      tipo: TipoErrorSync.local,
      mensaje: 'El teléfono no tiene espacio libre.',
      accionTexto: 'Libera espacio borrando fotos o archivos viejos.',
      accionBoton: AccionBoton.entendido,
      datosGuardadosLocalmente: false,
      detalleTecnicoOculto: error.toString(),
    );
  }
  if (raw.contains('sqlite_busy') ||
      raw.contains('database is locked') ||
      raw.contains('sqlite_locked')) {
    return ErrorSync(
      codigo: 'bd_bloqueada',
      tipo: TipoErrorSync.local,
      mensaje: 'El teléfono está ocupado con otra tarea.',
      accionTexto: 'Espera unos segundos y vuelve a intentarlo.',
      accionBoton: AccionBoton.reintentar,
      datosGuardadosLocalmente: false,
      detalleTecnicoOculto: error.toString(),
    );
  }
  if (raw.contains('sqlite_corrupt') || raw.contains('database disk image')) {
    return ErrorSync(
      codigo: 'bd_corrupta',
      tipo: TipoErrorSync.local,
      mensaje: 'Hubo un problema con los datos guardados en el teléfono.',
      accionTexto: 'Contacta al soporte para reparar la aplicación.',
      accionBoton: AccionBoton.contactarSoporte,
      datosGuardadosLocalmente: false,
      detalleTecnicoOculto: error.toString(),
    );
  }

  // 3. Desfase de sincronización (watermark/server_seq)
  if (raw.contains('watermark') || raw.contains('server_seq')) {
    return ErrorSync(
      codigo: 'desfase_servidor',
      tipo: TipoErrorSync.conflicto,
      mensaje: 'Hay información nueva del servidor por descargar.',
      accionTexto: 'Toca el botón para actualizar los datos.',
      accionBoton: AccionBoton.refrescarTodo,
      datosGuardadosLocalmente: true,
      detalleTecnicoOculto: error.toString(),
    );
  }

  // 4. Multimedia / fotos / TUS
  // P-GES-09 (1.48, B-10): fuera el contains('tus') a pelo —
  // 'tus' vive dentro de «status» y un error de AUTENTICACIÓN
  // con esa palabra se clasificaba multimedia. Solo casa el
  // token TUS como palabra o con su separador («tus:», «tus_»).
  if (RegExp(r'\btus\b').hasMatch(raw) ||
      raw.contains('tus_') ||
      (raw.contains('upload') && raw.contains('fail')) ||
      raw.contains('storage_error')) {
    return ErrorSync(
      codigo: 'foto_subida_fallida',
      tipo: TipoErrorSync.transitorio,
      mensaje: 'No se pudo subir la foto por la conexión.',
      accionTexto: 'Se reintentará automáticamente cuando mejore la señal.',
      accionBoton: AccionBoton.reintentar,
      datosGuardadosLocalmente: true,
      detalleTecnicoOculto: error.toString(),
    );
  }
  if (raw.contains('compress') && raw.contains('fail') ||
      raw.contains('image too large')) {
    return ErrorSync(
      codigo: 'foto_muy_pesada',
      tipo: TipoErrorSync.transitorio,
      mensaje: 'La foto es muy grande para esta conexión.',
      accionTexto: 'La app la comprimirá automáticamente.',
      accionBoton: AccionBoton.reintentar,
      datosGuardadosLocalmente: true,
      detalleTecnicoOculto: error.toString(),
    );
  }

  // 5. Autenticación
  if (httpStatus == 401 ||
      raw.contains('jwt') ||
      raw.contains('sessionexpired') ||
      raw.contains('sesion vencida') ||
      // Fase 1 (SYNC-06): el toString de SessionExpired es
      // «sesión vencida, entra de nuevo» — CON acento — y sin
      // este patrón la sesión expirada EN VUELO caía en
      // «desconocido» y ninguna superficie la nombraba.
      raw.contains('sesión vencida') ||
      raw.contains('unauthorized')) {
    return ErrorSync(
      codigo: 'sesion_caducada',
      tipo: TipoErrorSync.auth,
      mensaje: 'Tu sesión venció.',
      accionTexto: 'Entra de nuevo con tu usuario para continuar.',
      accionBoton: AccionBoton.iniciarSesion,
      datosGuardadosLocalmente: true,
      detalleTecnicoOculto: error.toString(),
    );
  }
  if (httpStatus == 403 || raw.contains('forbidden')) {
    return ErrorSync(
      codigo: 'sin_permiso_rol',
      tipo: TipoErrorSync.auth,
      mensaje: 'No puedes hacer esta acción con tu cuenta.',
      accionTexto: 'Consulta al responsable de tu organización.',
      accionBoton: AccionBoton.entendido,
      datosGuardadosLocalmente: true,
      detalleTecnicoOculto: error.toString(),
    );
  }

  // 6. Red y conexión
  // 1.23 (Push-S P-2; Argón, pasada 2 del Push — H-03): paridad
  // de patrones con los clasificadores hermanos de este mismo
  // dominio (resumenErrorDiagnostico reconoce handshake/reset/
  // certificate; errorSyncLegible reconoce clientexception).
  // Sin ellos, un corte TLS o un ClientException del push caía
  // al fallback «desconocido» con datosGuardadosLocalmente en
  // false — la app decía que los datos podían no estar
  // guardados por un simple corte de red.
  // SYNC-1 A-10: la respuesta CORRUPTA del servidor no es
  // «sin conexión»: una FormatException de jsonDecode
  // («Unexpected character», «Unexpected end of input»,
  // «Unterminated string») significa que el servidor
  // RESPONDIÓ y su cuerpo no se pudo leer — decir «No hay
  // conexión a internet» mentía y escondía un problema de
  // servidor/contrato tras el diagnóstico de red. Rama
  // propia, transitoria (un reintento puede recibir el
  // cuerpo íntegro) y con los datos a salvo. OJO: la
  // FormatException GENÉRICA sigue en el bloque de red de
  // abajo (GS-08: «invalid port» del portal cautivo es un
  // fallo de transporte al construir la petición, no un
  // cuerpo corrupto): esta rama solo caza las firmas de
  // decodificación JSON.
  if (raw.contains('formatexception') &&
      (raw.contains('unexpected character') ||
          raw.contains('unexpected end of input') ||
          raw.contains('unterminated string'))) {
    return ErrorSync(
      codigo: 'respuesta_invalida',
      tipo: TipoErrorSync.transitorio,
      mensaje: 'El servidor respondió con datos que no se '
          'pudieron leer.',
      accionTexto: 'Tus datos están guardados en el teléfono. '
          'Se reintentará solo.',
      accionBoton: AccionBoton.reintentar,
      datosGuardadosLocalmente: true,
      detalleTecnicoOculto: error.toString(),
    );
  }
  if (raw.contains('socketexception') ||
      raw.contains('socket') && raw.contains('exception') ||
      raw.contains('failed host lookup') ||
      raw.contains('network is unreachable') ||
      raw.contains('handshakeexception') ||
      raw.contains('clientexception') ||
      // 1.39 (Argón GSYNC-TOTAL GS-08, pata 1): las
      // excepciones de transporte con nombre propio —
      // sin ellas, un HttpException del portal cautivo
      // («Invalid …» sin httpStatus) caía en la rama 6b
      // de validación por texto y la op iba a revisión
      // al primer intento.
      raw.contains('httpexception') ||
      raw.contains('tlsexception') ||
      raw.contains('formatexception') ||
      raw.contains('connection closed') ||
      raw.contains('connection reset') ||
      raw.contains('certificate') ||
      raw.contains('sin internet') ||
      raw.contains('sin conexión')) {
    return ErrorSync(
      codigo: 'sin_conexion',
      tipo: TipoErrorSync.transitorio,
      mensaje: 'No hay conexión a internet.',
      accionTexto:
          'Tus datos están guardados en el teléfono. Se enviarán solos cuando vuelva la señal.',
      accionBoton: AccionBoton.reintentar,
      datosGuardadosLocalmente: true,
      detalleTecnicoOculto: error.toString(),
    );
  }
  if (raw.contains('timeout') ||
      raw.contains('timed out') ||
      httpStatus == 408) {
    return ErrorSync(
      codigo: 'tiempo_agotado',
      tipo: TipoErrorSync.transitorio,
      mensaje: 'La conexión está muy lenta.',
      accionTexto: 'Inténtalo de nuevo en un lugar con mejor señal.',
      accionBoton: AccionBoton.reintentar,
      datosGuardadosLocalmente: true,
      detalleTecnicoOculto: error.toString(),
    );
  }

  // 6b. Validación por TEXTO (1.36 H-B4 136-905): un
  // rechazo cuyo texto dice «invalid» sin código HTTP
  // también es validación. (Con código HTTP ya mandó el
  // contexto estructurado de la entrada: P-GES-09.)
  if (raw.contains('idempotencia')) {
    return _desdeRegistro('conflicto_edicion', error.toString());
  }
  if (raw.contains('validación') ||
      raw.contains('inválid') ||
      raw.contains('invalid')) {
    return _desdeRegistro('validacion_negocio', error.toString());
  }

  // 8. Fallback seguro: nunca mostrar el error crudo.
  // P-GES-09 (1.48, B-04): desconocido ≠ transitorio — un
  // error no reconocido puede ser permanente y ofrecer
  // «reintentar» a ciegas alimentaba ciclos inútiles. Sale
  // del registro: tipo desconocido, botón «entendido».
  return _desdeRegistro('desconocido', error.toString());
}

/// Clasifica un error (compatibilidad con código existente).
/// Usa traducirErrorSync internamente.
ErrorSync clasificarError(Object e, {int? httpStatus}) =>
    traducirErrorSync(e, httpStatus: httpStatus);

/// v1.8.0: frase corta y legible para un error CRUDO ya guardado
/// como texto (p.ej. el `wm_err_<tabla>` que pinta la pantalla de
/// Diagnóstico). [traducirErrorSync] trabaja sobre excepciones
/// vivas y produce mensaje + acción para diálogos; aquí el dato es
/// un String persistido (posiblemente truncado a 200 caracteres) y
/// solo hace falta una frase de estado que el dueño entienda de un
/// vistazo. Función pura: el texto crudo NUNCA se devuelve — si no
/// se reconoce la causa, cae al genérico.
String resumenErrorDiagnostico(String crudo) {
  final raw = crudo.toLowerCase();
  // 1. Sin conexión con el servidor: red caída, DNS, TLS, rechazo.
  if (raw.contains('socketexception') ||
      raw.contains('failed host lookup') ||
      raw.contains('network is unreachable') ||
      raw.contains('connection refused') ||
      raw.contains('connection reset') ||
      raw.contains('handshakeexception') ||
      raw.contains('certificate')) {
    return 'sin conexión con el servidor';
  }
  // 2. El servidor tardó demasiado en responder.
  if (raw.contains('timeoutexception') ||
      raw.contains('timed out') ||
      raw.contains('timeout')) {
    return 'el servidor tardó demasiado en responder';
  }
  // 3. El servidor rechazó el acceso (401/403).
  if (RegExp(r'\b40[13]\b').hasMatch(raw)) {
    return 'el servidor rechazó el acceso';
  }
  // 4. Error interno del servidor (500/502/503).
  if (RegExp(r'\b50[023]\b').hasMatch(raw)) {
    return 'error interno del servidor';
  }
  // 5. Genérico: sin volcar el texto técnico, pero con la
  // acción concreta (1.36 H-B4 136-900).
  return 'error no reconocido: reintenta y, si sigue, '
      'exporta la bitácora desde Salud del Sync';
}

/// 1.39 (Argón HB01R-01): ¿el motivo guardado es el DESCARTE
/// DEFINITIVO del dueño? Cuando el dueño descarta una
/// incidencia, el servidor sella la op con este texto
/// (sync.py, apply_operations: «operación descartada por el
/// dueño: el descarte es definitivo y no se puede
/// re-aplicar») y cualquier re-empuje del mismo op_uuid
/// rebota con él (HB01-02): no es un rechazo corregible ni
/// una revisión pendiente — la op está muerta por decisión
/// del dueño. Lo reconocen [explicacionOp] (su rama
/// dedicada) y la cola (que retira «Reintentar»/«Reenviar»
/// de estas filas: ofrecerlos alimentaba un ciclo inútil
/// reintentar → rechazada → reenviar contra un servidor que
/// siempre responde lo mismo).
/// P-GES-10 (1.48, B00-P4/B-08): normalización de motivos
/// para COMPARAR: minúsculas y sin acentos. Los motivos del
/// servidor llegan con capitalización y acentos variables
/// («Cobro Repetido el mismo Día», «LIQUIDACIÓN del propio
/// DUEÑO») y las comparaciones sensibles a mayúsculas
/// dejaban las ramas especiales sin disparar. El texto que
/// se MUESTRA nunca es el normalizado: solo se compara.
String normalizarMotivoSync(String s) {
  var r = s.trim().toLowerCase();
  const acentos = {
    'á': 'a',
    'é': 'e',
    'í': 'i',
    'ó': 'o',
    'ú': 'u',
    'ü': 'u',
    'ñ': 'n',
  };
  acentos.forEach((k, v) => r = r.replaceAll(k, v));
  return r;
}

bool esDescarteDefinitivoDueno(String error) {
  final e = normalizarMotivoSync(error);
  return e.contains('descartada por el dueno') ||
      e.contains('descarte es definitivo');
}

/// 1.28 (M1-C5): explicación EN LENGUAJE LLANO de por qué
/// una operación de la cola está como está y qué se puede
/// hacer con ella. Función PURA y única: la usan la fila de
/// la cola, el bloque de bloqueadas y el detalle de la op,
/// para que las tres superficies digan lo mismo (antes cada
/// una traducía por su cuenta y la fila de bloqueadas
/// enseñaba el texto técnico crudo).
///
/// El texto CRUDO nunca se devuelve como motivo salvo que
/// sea un motivo de negocio que el propio servidor escribió
/// en español (sin marcas de excepción ni códigos HTTP):
/// esos motivos SÍ son el dato que el dueño necesita.
({String motivo, String accion}) explicacionOp({
  required String estado,
  String error = '',
  String codigoError = '',
  bool? hayInternet,
  // P-GES-10 (1.48): la acción sugerida es consciente del
  // rol — al dueño se le habla en primera persona de su
  // decisión; al entrenador se le dice que la decide el
  // dueño. null = sin dato de rol (texto neutro de siempre).
  bool? esDueno,
}) {
  final err = error.trim();
  final primeraLinea = err.split('\n').first.trim();
  switch (estado) {
    case 'pendiente':
      return (
        motivo: 'Todavía no se ha enviado.',
        accion: 'Se subirá sola cuando haya conexión.',
      );
    case 'enviada':
      return (
        motivo: 'Se envió y el servidor aún no la confirma.',
        accion: 'Se confirma sola en la próxima sincronización.',
      );
    case 'aplicada':
      return (motivo: 'El servidor ya la confirmó.', accion: '');
    case 'error':
      if (err.isEmpty) {
        return (
          motivo: 'Falló el último intento de envío.',
          accion: 'Se reintenta sola; también puedes reintentarla '
              'con el botón de la fila.',
        );
      }
      final t = traducirErrorSync(err);
      // Corrección A4-D2 (auditorías 1.28): el contrafuerte
      // que el ciclo SÍ aplica desde la v1.2.5
      // (_describeErrorVisible en sync.dart): si la op
      // quedó clasificada «sin conexión» pero el teléfono
      // SÍ tiene internet, lo que no responde es el
      // SERVIDOR — decir «No hay conexión a internet» es
      // falso y es el síntoma que Jc reportó en campo el
      // 2026-11-05 («operaciones pendientes dicen que no
      // hay internet» con WhatsApp funcionando). Sin dato
      // de internet (null), se conserva la traducción.
      if (t.codigo == 'sin_conexion' && hayInternet == true) {
        return (
          motivo: 'No se pudo contactar el servidor.',
          accion: 'Tus cambios están guardados en el teléfono.',
        );
      }
      return (motivo: t.mensaje, accion: t.accionTexto);
    case 'rechazada':
    case 'necesita_revision':
      final esRevision = estado == 'necesita_revision';
      // 1.39 (Argón HB01R-01): el descarte DEFINITIVO del
      // dueño va primero que cualquier otra lectura del
      // motivo. Sin esta rama, el texto del servidor pasaba
      // por «motivo de negocio» y la acción genérica de
      // rechazada empujaba a reintentar («Puedes
      // reintentarla o descartarla…») contra la palabra del
      // propio servidor: el descarte no se revierte
      // reintentando, y la fila solo puede salir por
      // descarte local o reconocimiento.
      if (esDescarteDefinitivoDueno(err)) {
        return (
          motivo: 'El dueño descartó esta operación en su '
              'revisión: el descarte es definitivo y no se '
              'puede volver a aplicar.',
          accion: 'No es necesario reintentar: descártala.',
        );
      }
      // 1.37 (137-31, CAMPO-G3): el rechazo POR DISEÑO de
      // CAMPO-15 — el servidor no acepta la liquidación del
      // propio dueño porque su efectivo nunca entra al
      // «pendiente a entregar». No es un fallo ni se
      // corrige reintentando (rebotaría siempre con el
      // mismo motivo): se explica como lo que es y la
      // salida es reconocerla. Va antes que el paso del
      // motivo crudo, que la enseñaba como un rechazo más
      // con la acción genérica de reintentar.
      // P-GES-10: comparación sobre el motivo NORMALIZADO
      // (minúsculas, sin acentos): «LIQUIDACIÓN del propio
      // DUEÑO» dispara la misma rama que la forma canónica.
      final errNorm = normalizarMotivoSync(err);
      if (errNorm.contains('propio dueno') && errNorm.contains('liquid')) {
        return (
          motivo: 'No es un fallo: el servidor no acepta la '
              'liquidación del propio dueño, porque su '
              'efectivo no entra al «pendiente a entregar» '
              'y no se liquida.',
          accion: 'No hay nada que corregir: reconócela '
              'para quitarla del aviso.',
        );
      }
      // 1.38 (H-BANCO-01, c1+c2′): el duplicado heurístico de
      // un cobro (mismo cliente, monto, método y día) ya no se
      // traga en silencio: el servidor lo deja en revisión del
      // dueño con este motivo. No es un fallo del teléfono ni
      // se corrige reintentando desde aquí: lo decide el
      // dueño en su cola de incidencias.
      if (esRevision && errNorm.contains('cobro repetido el mismo dia')) {
        return (
          motivo: 'Cobro repetido el mismo día: lo está '
              'revisando el dueño.',
          accion: esDueno == true
              ? 'La decides tú: si fue un segundo cobro real, '
                  'la apruebas y el pago se crea; si fue un '
                  'doble toque, la descartas.'
              : 'La decide el dueño: si fue un segundo '
                  'cobro real, lo aprueba y el pago se crea; si '
                  'fue un doble toque, lo descarta.',
        );
      }
      final accion = esRevision
          ? (esDueno == true
              ? 'La decides tú: reintentarla o descartarla.'
              : 'La decide el dueño: reintentarla o descartarla.')
          : 'Puedes reintentarla o descartarla con los botones '
              'de la fila. Si el motivo es un dato incorrecto, '
              'corrígelo antes de reintentar.';
      if (errNorm.contains('cliente no existe')) {
        return (
          motivo: 'El cliente ya no existe en el servidor '
              '(fue eliminado).',
          accion: 'No es necesario reintentar: descártala.',
        );
      }
      if (errNorm.contains('http 409') ||
          codigoError.toUpperCase().contains('DUPLICAD')) {
        return (
          motivo: 'La operación ya fue registrada (duplicada).',
          accion: 'No es necesario reintentar: descártala.',
        );
      }
      if (errNorm.contains('http 400')) {
        return (
          motivo: 'El servidor rechazó la operación por datos inválidos.',
          accion: accion,
        );
      }
      // Motivo de negocio del servidor (español, sin marcas
      // técnicas): es el dato útil, se muestra tal cual.
      // Auditoría Definitiva (C-1): la comparación se hace
      // sobre el texto en MINÚSCULAS — antes era sensible a
      // mayúsculas y variantes como «http 409: duplicate key…»
      // o «clientexception:…» pasaban por «motivo de negocio».
      // Yunque 1.36 (C6-04): el filtro reutiliza el
      // detector del propio archivo (pareceTextoTecnicoCrudo)
      // más los dos marcadores históricos que aquel no trae
      // ('http' sin '://' y 'timeout' a pelo). Con la lista
      // vieja de 4, un «Bad state:…», un «Null check…» o un
      // «OS Error… errno» pasaban a la cola visible como si
      // fueran el motivo de negocio.
      final errMin = err.toLowerCase();
      final pareceTecnico = pareceTextoTecnicoCrudo(err) ||
          errMin.contains('http') ||
          errMin.contains('timeout');
      if (primeraLinea.isNotEmpty &&
          !pareceTecnico &&
          primeraLinea.length <= 200) {
        return (motivo: primeraLinea, accion: accion);
      }
      return (
        motivo: esRevision
            ? 'El servidor la dejó apartada para revisión.'
            : 'El servidor rechazó esta operación.',
        accion: accion,
      );
    default:
      return (motivo: 'Estado: $estado.', accion: '');
  }
}

/// Calcula el backoff con jitter para un reintento.
Duration backoffReintento(int intentos) {
  const baseSeg = 30;
  const topeSeg = 300;
  var seg = baseSeg * (1 << (intentos - 1).clamp(0, 4));
  if (seg > topeSeg) seg = topeSeg;
  final jitter = ((intentos * 37) % 41) - 20;
  seg = (seg * (100 + jitter) / 100).round();
  return Duration(seconds: seg.clamp(10, topeSeg));
}

const maxIntentosTransitorio = 25;

/// v1.2.9+46 (Gemini): función pura para la UI. Traduce cualquier error
/// a lenguaje natural usando traducirErrorSync. Si no se reconoce,
/// sugiere exportar la bitácora.
String describirError(Object error) {
  try {
    final e = traducirErrorSync(error);
    var msg = e.mensaje;
    if (e.accionTexto.isNotEmpty) msg += ' ${e.accionTexto}';
    return msg;
  } catch (_) {
    return 'Hubo un problema al sincronizar. Exporta la bitácora '
        'desde Ajustes y envíala para revisión.';
  }
}

/// Pieza añadida de la oleada (incidencia de campo de Jc,
/// 2026-11-09): el contrafuerte A4-D2 aplicado a la BANDA
/// de la corrida (la cabecera «Falló la última
/// sincronización» de la pantalla de Sincronización). El
/// error guardado de la corrida se clasificó al capturarse
/// — quizá en el mismo apagón de transporte que tumbó
/// también la comprobación de internet de ese instante —
/// y la banda lo re-pintaba crudo: «No hay conexión a
/// internet» con 4G activo y WhatsApp funcionando, cuando
/// lo que falló fue contactar el SERVIDOR. Si el error se
/// clasifica «sin conexión» y AHORA hay internet
/// confirmado, la banda dice la verdad de ahora. Sin dato
/// de internet (null) se conserva la traducción. Función
/// pura, el mismo patrón que el motivo de las ops (A4-D2).
String describirErrorCorrida(Object error, {bool? hayInternet}) {
  try {
    final t = traducirErrorSync(error);
    if (t.codigo == 'sin_conexion' && hayInternet == true) {
      return 'No se pudo contactar el servidor. '
          'Tus cambios están guardados en el teléfono.';
    }
  } catch (_) {}
  return describirError(error);
}

/// Fase 1 (SYNC-04): ¿este texto parece una excepción CRUDA
/// (forense) y no un mensaje ya compuesto en lenguaje llano?
/// Lo usa detalle() para decidir si el errorDetalle del
/// Diario se traduce antes de llegar a la UI: el Diario
/// guarda en la misma columna el mensaje curado del motor
/// («La descarga de incidencias falló…», que se conserva
/// verbatim) y la excepción cruda de las corridas que
/// murieron sin veredicto (que jamás se pinta tal cual).
bool pareceTextoTecnicoCrudo(String t) {
  final b = t.toLowerCase();
  return b.contains('exception') ||
      b.contains('postgrest') ||
      b.contains('socket') ||
      b.contains('errno') ||
      b.contains('os error') ||
      b.contains('stack trace') ||
      b.contains('bad state') ||
      b.contains('null check') ||
      b.contains('sqflite') ||
      b.contains('databaseexception') ||
      b.contains('://');
}

/// 1.33 (corrección de la coherencia de sync, §7.2/§7.3 de la
/// investigación de la sincronización contradictoria): el
/// error de la corrida se PERSISTE COMO CÓDIGO, no como
/// mensaje. Hasta la 1.32 el motor guardaba en
/// `last_sync_error` el `mensaje` ya traducido de
/// [traducirErrorSync] y la pantalla lo volvía a traducir con
/// [describirErrorCorrida]: los mensajes guardados más
/// comunes no casan con ningún patrón en la segunda pasada y
/// degradaban al genérico «Hubo un problema al sincronizar»,
/// sin pierna, sin tablas y sin hora. Desde la 1.33 el motor
/// guarda el código estable (meta `last_sync_error`) con su
/// pierna, sus tablas y su hora en metas compañeras, y el
/// texto visible se compone UNA sola vez al pintar, con
/// [textoErrorCorridaPersistido]. Los códigos posibles: los
/// de [traducirErrorSync] (clasificación de la excepción) y
/// los de desenlace de corrida que fija el motor
/// (`sesion_invalida`, `espejo_vacio`, `tabla_caida`,
/// `descarga_incidencias`, `bajada_incompleta`,
/// `subida_incompleta`, `servidor_no_responde`,
/// `presupuesto_agotado`).
/// 1.35 (SP-02): `presupuesto_agotado` nació en la 1.34 con
/// su frase y su persistencia pero SIN registro en este set:
/// `detalle()` lo trataba como «mensaje humano legado» y la
/// pantalla pintaba el código crudo. El test de contrato
/// `fase135_sp02_contrato_codigos_test.dart` recorre los
/// códigos persistibles (literales del motor + salidas del
/// clasificador) y exige registro y frase para cada uno.
/// P-GES-09 (1.48): el set DERIVA del registro canónico
/// ([registroErroresSync]): un código sin entrada en la
/// tabla no existe para las superficies, y ninguno puede
/// tener frase sin registro (el hueco de SP-02).
final Set<String> codigosErrorSyncConocidos = registroErroresSync.keys.toSet();

/// ¿Es [v] un código estable de error de corrida (forma
/// 1.33 de `last_sync_error`) y no un mensaje humano legado
/// de una versión anterior?
bool esCodigoErrorSync(String v) => codigosErrorSyncConocidos.contains(v);

/// 1.41 (pieza 3): ¿el desenlace de la corrida fue un CORTE
/// PARCIAL autorrecuperable y no un fallo? Son los códigos
/// en los que la corrida se detuvo a mitad — presupuesto de
/// tiempo/red agotado o bajada incompleta — con lo ya
/// bajado APLICADO y el resto siguiendo solo en el próximo
/// ciclo: nada se perdió y ninguna operación quedó en
/// error. Presentarlos como «Falló la última
/// sincronización» en rojo (la captura de campo de Jc del
/// 2026-11-30: todas sus operaciones «Confirmada» y la
/// pantalla cabeceando un fallo) es mentir sobre el estado:
/// su sitio es el ámbar de «parcial», con su frase llana.
bool esCorteParcialSync(String? codigo) =>
    codigo == 'bajada_incompleta' || codigo == 'presupuesto_agotado';

/// Frases completas por código: el desenlace ya trae su
/// sentencia entera (son los textos que el motor fijaba
/// hasta la 1.32 como mensaje de la rama; la pantalla los
/// pinta tal cual, sin marco de pierna encima).
/// ¿El código tiene frase completa propia en
/// [textoErrorCorridaPersistido]? Esos desenlaces ignoran la
/// lista de tablas al componerse (la única excepción es
/// `bajada_incompleta` CON tablas, que sí las nombra). Lo usa
/// `detalle()` del motor (Yunque 1.34, SYNC-11) para no
/// sustituir tablas ajenas en códigos que jamás las nombran.
bool codigoErrorSyncConFraseCompleta(String codigo) =>
    _frasesCompletasErrorSync.containsKey(codigo);

/// P-GES-09 (1.48): las frases completas DERIVAN del
/// registro canónico (campo `fraseCompleta`): la tabla es
/// una sola y ninguna frase vive fuera de ella.
final Map<String, String> _frasesCompletasErrorSync = {
  for (final e in registroErroresSync.entries)
    if (e.value.fraseCompleta != null) e.key: e.value.fraseCompleta!,
};

/// Causa corta y llana por código de excepción clasificada,
/// para componerla tras el marco de la pierna. El matiz
/// A4-D2 se conserva: «sin conexión» con internet confirmado
/// AHORA se dice como lo que es — no se pudo contactar el
/// servidor.
String _causaCortaErrorSync(String codigo, {bool? hayInternet}) {
  // P-GES-09 (1.48): la causa corta sale del registro
  // canónico; el único matiz vivo es A4-D2 («sin conexión»
  // con internet confirmado AHORA = no se pudo contactar
  // el servidor).
  if (codigo == 'sin_conexion' && hayInternet == true) {
    return 'no se pudo contactar el servidor';
  }
  return registroErroresSync[codigo]?.causaCorta ??
      'hubo un problema al sincronizar';
}

/// Lista de tablas en lenguaje llano: «Clientes»,
/// «Clientes y Pagos», «Clientes, Pagos y Sincronización»,
/// «Clientes, Pagos y 3 más».
String _listaTablasErrorSync(List<String> tablas) {
  if (tablas.isEmpty) return '';
  if (tablas.length == 1) return tablas.first;
  if (tablas.length == 2) return '${tablas[0]} y ${tablas[1]}';
  if (tablas.length == 3) {
    return '${tablas[0]}, ${tablas[1]} y ${tablas[2]}';
  }
  return '${tablas[0]}, ${tablas[1]} y ${tablas.length - 2} más';
}

/// «HH:MM» tal como quedó escrito en el ISO de
/// [isoHabana] (sus componentes de pared SON la hora de La
/// Habana): inmune a la zona del proceso, a diferencia de
/// parsear y reformatear.
String? _hhmmDeIsoHabana(String? iso) {
  if (iso == null || iso.length < 16) return null;
  final t = iso.substring(11, 16);
  final ok = t.length == 5 &&
      t[2] == ':' &&
      int.tryParse(t.substring(0, 2)) != null &&
      int.tryParse(t.substring(3, 5)) != null;
  return ok ? t : null;
}

/// 1.33: EL texto visible del error de corrida persistido,
/// compuesto una sola vez al pintar desde los datos que el
/// motor guardó (código + pierna + tablas + hora). Nunca
/// devuelve una excepción cruda ni re-traduce un mensaje:
/// del código sale siempre la misma frase, con su pierna
/// nombrada («La bajada de Clientes y Pagos no se pudo
/// completar: no hay conexión a internet · 17:05» — 1.41
/// pieza 3: con hora, la frase pierde su punto final para
/// que el «·» de la hora no quede suelto tras un punto).
String textoErrorCorridaPersistido({
  required String codigo,
  String pierna = '',
  List<String> tablas = const [],
  String? horaIso,
  bool? hayInternet,
}) {
  final completa = _frasesCompletasErrorSync[codigo];
  final String base;
  // Con tablas conocidas, la bajada incompleta se compone
  // con el marco de la pierna (las nombra); la frase
  // completa queda para cuando no hay tablas que nombrar.
  if (completa != null &&
      !(codigo == 'bajada_incompleta' && tablas.isNotEmpty)) {
    base = completa;
  } else {
    final causa = _causaCortaErrorSync(codigo, hayInternet: hayInternet);
    switch (pierna) {
      case 'subida':
        base = 'La subida no se pudo completar: $causa.';
      case 'bajada':
        final lista = _listaTablasErrorSync(tablas);
        base = lista.isEmpty
            ? 'La bajada no se pudo completar: $causa.'
            : 'La bajada de $lista no se pudo completar: $causa.';
      case 'incidencias':
        base = 'La descarga de incidencias no se pudo '
            'completar: $causa.';
      default:
        base = 'La sincronización no se pudo completar: $causa.';
    }
  }
  final hhmm = _hhmmDeIsoHabana(horaIso);
  if (hhmm == null) return base;
  // 1.41 (pieza 3): fuera el «·» suelto — la frase ya cierra
  // con su punto; al colgarle la hora, el punto sobra y el
  // separador queda pegado a la última palabra.
  final sinPunto =
      base.endsWith('.') ? base.substring(0, base.length - 1) : base;
  return '$sinPunto · $hhmm';
}

/// 1.33: la frase CORTA del error persistido, para la
/// píldora de la cabecera (pieza 4 del §7: la píldora
/// incorpora el error persistido y no pinta verde «Al día»
/// sobre una última corrida fallida de verdad).
String textoCortoErrorCorrida({
  required String codigo,
  String pierna = '',
}) {
  if (codigo == 'sesion_invalida' || codigo == 'sesion_caducada') {
    return 'Sesión no válida';
  }
  // 1.41 (pieza 3): el corte parcial tampoco es «falló» en
  // la forma corta de la píldora: es parcial, y se dice.
  if (esCorteParcialSync(codigo)) {
    return (pierna == 'bajada' || pierna == 'incidencias')
        ? 'Bajada parcial'
        : 'Sincronización parcial';
  }
  switch (pierna) {
    case 'subida':
      return 'La subida falló';
    case 'bajada':
    case 'incidencias':
      return 'La bajada falló';
    default:
      return 'Falló la sincronización';
  }
}

/// 1.30 Oleada 8 (ítem añadido «Errores amables» + GEN-09):
/// traduce CUALQUIER error a UN texto breve y en sencillo para
/// enseñar en un snack o un campo de error de pantalla. Es el
/// traductor genérico `Object → texto de pantalla`: NO sustituye
/// a [traducirErrorSync] (que clasifica errores DEL pipeline de
/// sync, con la regla de la verdad sobre datos guardados) ni
/// delega en `errorSyncLegible` (su fallback devuelve el texto
/// crudo recortado, y aquí la garantía es la contraria: NADA
/// técnico llega a la UI jamás). La excepción cruda la registra
/// quien llama, en la bitácora interna (AppLog), con su pantalla
/// y acción; a la UI solo llega lo que devuelve esta función.
///
/// Tabla (propuesta_130 §9.2):
/// - TimeoutException → [enTimeout] del llamador si lo pasa; si
///   no, «Sin respuesta del servidor. Inténtalo de nuevo.»
/// - Red (SocketException, ClientException, host lookup y demás
///   cortes de transporte) → «Sin conexión a internet. Revisa
///   tus datos o el Wi-Fi.»
/// - PostgrestException código P0001 (validación de negocio de
///   nuestras funciones SQL; el mensaje ya nace en español) →
///   su mensaje, tal cual.
/// - PostgrestException, cualquier otro código → «El servidor
///   no aceptó la operación. Inténtalo de nuevo.»
/// - Mensaje de negocio curado (fila GEN-09, misma filosofía que
///   P0001): un StateError o un Exception genérico cuyo texto —
///   sin el prefijo «Exception: »/«Bad state: » — ya nace en
///   español para el usuario y no trae marcadores técnicos pasa
///   tal cual (es el canal normal de los rechazos locales:
///   adelantos, caja, solicitudes). Con cualquier marcador
///   técnico, cae al genérico.
/// - Cualquier otro → «Algo salió mal. Inténtalo de nuevo.»
///
/// PostgrestException se detecta sin importar supabase en este
/// módulo (Dart puro; lo importan localdb/sync): nombre del tipo
/// en runtime y lectura dinámica de code/message — el mismo
/// espíritu con el que traducirErrorSync clasifica por contenido
/// sin importar los paquetes de origen.
String mensajeErrorAmable(Object error, {String? enTimeout}) {
  if (error is TimeoutException) {
    return enTimeout ?? 'Sin respuesta del servidor. Inténtalo de nuevo.';
  }
  if (error.runtimeType.toString() == 'PostgrestException') {
    final dyn = error as dynamic;
    final code = dyn.code?.toString() ?? '';
    final message = (dyn.message?.toString() ?? '').trim();
    if (code == 'P0001' && message.isNotEmpty) return message;
    return 'El servidor no aceptó la operación. Inténtalo de nuevo.';
  }
  final raw = error.toString().toLowerCase();
  if (error is SocketException ||
      error is http.ClientException ||
      raw.contains('failed host lookup') ||
      raw.contains('socketexception') ||
      raw.contains('clientexception') ||
      raw.contains('handshakeexception') ||
      raw.contains('network is unreachable') ||
      raw.contains('connection closed') ||
      raw.contains('connection reset')) {
    return 'Sin conexión a internet. Revisa tus datos o el Wi-Fi.';
  }
  // Mensaje de negocio curado (GEN-09): StateError trae su texto
  // en .message; un Exception genérico lo trae en el toString
  // tras el prefijo «Exception: ». Solo pasa si el texto es
  // limpio: sin marcadores técnicos, no se pinta.
  String? candidato;
  if (error is StateError) {
    candidato = error.message.trim();
  } else if (error is Exception) {
    var t = error.toString().trim();
    if (t.startsWith('Exception: ')) t = t.substring(11).trim();
    candidato = t;
  }
  if (candidato != null && _esTextoDeNegocioLimpio(candidato)) {
    return candidato;
  }
  return 'Algo salió mal. Inténtalo de nuevo.';
}

/// ¿Es [t] un texto de negocio redactado para el usuario (y no
/// un resto técnico)? Conservador a propósito: ante la duda, no
/// pasa (manda el genérico de mensajeErrorAmable).
bool _esTextoDeNegocioLimpio(String t) {
  if (t.isEmpty || t.length > 200) return false;
  final low = t.toLowerCase();
  const marcadores = [
    'exception',
    'bad state',
    'null check',
    'sqflite',
    'postgrest',
    'assertion',
    'subtype',
    'stack',
    'http',
    '://',
    'future not completed',
    'timeout',
    'errno',
    'os error',
  ];
  for (final m in marcadores) {
    if (low.contains(m)) return false;
  }
  return true;
}

/// G-A-08/09 (1.39): ¿el fallo es de RED (o timeout) con
/// certeza? Único criterio de la casa para rotular «Sin
/// conexión» en las superficies de la ficha (Marcas y
/// Progreso): solo entonces la pantalla puede afirmarlo.
///
/// - PostgrestException (el servidor RESPONDIÓ y rechazó,
///   detectada por nombre en runtime como en
///   [mensajeErrorAmable], sin importar supabase aquí) →
///   false: aviso neutro con Reintentar.
/// - StateError (respuesta malformada del servicio) →
///   false: aviso neutro.
/// - TimeoutException, SocketException y cortes de
///   transporte (host lookup, handshake, red inalcanzable,
///   conexión cerrada/reiniciada, ClientException) → true.
/// - Cualquier otro error → false: ante la duda NO se
///   afirma «sin conexión» (la lección de
///   `esFalloDeRedFotoPersonal` y de Actividad 136-319,
///   unificadas aquí; el timeout sí cuenta como red por
///   encargo expreso de G-A-08/09).
bool esErrorDeRed(Object e) {
  if (e.runtimeType.toString() == 'PostgrestException') return false;
  if (e is StateError) return false;
  if (e is TimeoutException) return true;
  if (e is SocketException) return true;
  final raw = e.toString().toLowerCase();
  return raw.contains('socketexception') ||
      raw.contains('failed host lookup') ||
      raw.contains('clientexception') ||
      raw.contains('handshakeexception') ||
      raw.contains('network is unreachable') ||
      raw.contains('connection closed') ||
      raw.contains('connection reset') ||
      raw.contains('connection refused') ||
      raw.contains('network error');
}
