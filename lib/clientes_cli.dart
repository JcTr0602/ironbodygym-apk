/// Familia F-CLI (Gestión 1.48, P-GES-34…47): lógica pura y
/// compartida de Clientes, ficha, inscribir y buscar.
///
/// Cada pieza vive aquí como función/clase testeable sin
/// pantalla, y las pantallas la consumen. Reglas duras que este
/// módulo hace cumplir en un solo sitio:
/// - Triestado por fuente (contrato de `carga_honesta.dart`):
///   campo ausente ≠ hecho, vacío falso prohibido.
/// - Teléfono canónico único: 8 dígitos limpios al guardar; el
///   prefijo 53 solo arma el enlace wa.me.
/// - El carnet con formato imposible NO bloquea la inscripción.
/// - Cuenta a la Casa exime solo la mensualidad: las ventas a
///   Casa SÍ se cobran (ver [esCobrableCli] / [esAvisableCli]).
/// - CAMPO-15 se nombra donde P-GES-45 lo manda
///   ([consecuenciaMetodoCobro]).
library;

import 'app_log.dart';
import 'carga_honesta.dart';
import 'localdb.dart';
import 'negocio.dart';
import 'tiempo.dart';

// ---------------------------------------------------------------------
// P-GES-34 · Guardián único de acciones sensibles de la ficha
// ---------------------------------------------------------------------

/// Desenlace de una acción sensible: el «sin confirmar» se
/// NOMBRA, nunca se funde con éxito ni con fallo.
enum DesenlaceAccion { confirmado, fallo, sinConfirmar }

/// Guarda de reentrada ÚNICA para las acciones sensibles de la
/// ficha (vender, corregir pago, regalar, cortesía, congelar):
/// una segunda pulsación mientras una acción corre se ignora, y
/// la bandera se libera SIEMPRE en `finally`.
class GuardiaAccionSensible {
  bool _enCurso = false;
  bool get enCurso => _enCurso;

  /// Ejecuta [accion] si no hay otra en curso. Devuelve `null`
  /// si la pulsación fue rechazada por reentrada.
  Future<DesenlaceAccion?> ejecutar(
    Future<DesenlaceAccion> Function() accion,
  ) async {
    if (_enCurso) return null;
    _enCurso = true;
    try {
      return await accion();
    } catch (e) {
      // 20×20 T3 · CLI-01: una excepción NO controlada a
      // mitad de la acción no es un «fallo» declarado —
      // la acción pudo haber quedado aplicada: el
      // desenlace honesto es SIN CONFIRMAR (el que la
      // propia doc de la clase manda nombrar), con su
      // bitácora. El fallo declarado lo devuelve la
      // propia acción cuando sabe que no se hizo.
      AppLog.error('ficha', 'accion_sensible_sin_confirmar',
          d: '$e');
      return DesenlaceAccion.sinConfirmar;
    } finally {
      _enCurso = false;
    }
  }
}

/// Texto en llano del desenlace, con el «sin confirmar» nombrado.
String textoDesenlaceAccion(DesenlaceAccion d) => switch (d) {
      DesenlaceAccion.confirmado => 'Hecho y confirmado',
      DesenlaceAccion.fallo => 'No se pudo hacer',
      DesenlaceAccion.sinConfirmar =>
        'Quedó sin confirmar: revisa la conexión antes de repetir',
    };

// ---------------------------------------------------------------------
// P-GES-35 · Teléfono canónico único + registro tipado de secciones
// ---------------------------------------------------------------------

/// ÚNICO punto que normaliza un teléfono tecleado a su forma de
/// almacenamiento: 8 dígitos limpios para el cubano (sin el 53);
/// el internacional va completo. `null` si no es válido.
/// Delega en [sanitizarTelefono] para no duplicar la regla.
String? telefonoCanonico(String crudo) => sanitizarTelefono(crudo);

/// Al BORRAR el campo, el valor canónico es vacío limpio: nunca
/// queda un resto (ni el prefijo) guardado.
String telefonoAlBorrar(String crudo) => crudo.trim().isEmpty ? '' : crudo;

/// Arma el enlace wa.me SOLO desde el canónico (53 + 8 dígitos).
/// `null` si el canónico no normaliza a un móvil válido.
String? enlaceWaMe(String? canonico, {String? texto}) {
  if (canonico == null || canonico.isEmpty) return null;
  final wa = normalizarTelefonoWaMe(canonico);
  if (wa.isEmpty) return null;
  final base = 'https://wa.me/$wa';
  return texto == null ? base : '$base?text=${Uri.encodeComponent(texto)}';
}

/// Secciones de la ficha por IDENTIDAD tipada, nunca por el
/// texto visible de la tarjeta (P-GES-35: fuera clasificar
/// tarjetas por texto).
enum SeccionFicha {
  tarifaEspecial,
  fiado,
  congelacion,
  reserva,
  suplementos,
  historial,
  medidas,
  marcas,
  accesoApp,
}

/// Alcance declarado del historial de la ficha: muestra lo
/// reciente; el pie cambia según el filtro aplicado.
String pieHistorialFicha({required bool conFiltro}) =>
    conFiltro ? 'Muestra reciente con el filtro aplicado' : 'Muestra reciente';

// ---------------------------------------------------------------------
// P-GES-36 · Inscribir: validación pura del formulario
// ---------------------------------------------------------------------

/// Resultado de validar el formulario de inscripción: errores
/// POR CAMPO (la UI los pinta bajo el campo y le da el foco al
/// primero). El carnet NUNCA aparece como error bloqueante.
class ValidacionInscripcion {
  final Map<String, String> erroresPorCampo;
  const ValidacionInscripcion(this.erroresPorCampo);
  bool get esValida => erroresPorCampo.isEmpty;
  String? get primerCampoConError =>
      erroresPorCampo.isEmpty ? null : erroresPorCampo.keys.first;
}

/// Valida lo bloqueante de Inscribir. Reglas de oro (tests de
/// regresión en `test/g148_cli_test.dart`):
/// - El carnet con formato imposible NO bloquea: no es error.
/// - Una foto inexistente NO rompe: la foto es opcional aquí.
/// El tipo inicial (menor ⇒ su mensualidad de 3000, sin oferta
/// preseleccionada) lo fija `tipoInicialPago`, intacto: esta
/// validación no elige tipo ni oferta.
ValidacionInscripcion validarInscripcion({
  required String nombre,
  required String telefono,
  required String carnet,
  String? rutaFoto,
}) {
  final errores = <String, String>{};
  if (nombre.trim().isEmpty) errores['nombre'] = 'Escribe el nombre';
  final tel = telefono.trim();
  if (tel.isNotEmpty && telefonoCanonico(tel) == null) {
    errores['telefono'] = 'Teléfono inválido: 8 dígitos empezando con 5 o 6';
  }
  // carnet: cualquier valor (incluso formato imposible) pasa.
  // rutaFoto: su ausencia o inexistencia no es error de guardado.
  return ValidacionInscripcion(errores);
}

// ---------------------------------------------------------------------
// P-GES-37 · Buscar: estado único de fila visible
// ---------------------------------------------------------------------

/// Estado ÚNICO de una fila de Buscar, consumido igual por el
/// chip, la acción y los conteos.
enum EstadoFilaVisible { sinVerificar, cargando, conDatos, vacioVerificado }

/// «Sin verificar» precede a cualquier vacío: antes de cargar
/// jamás se afirma «0 clientes».
EstadoFilaVisible estadoFilaBuscar({
  required bool verificado,
  required bool cargando,
  required int visibles,
}) {
  if (!verificado) return EstadoFilaVisible.sinVerificar;
  if (cargando && visibles == 0) return EstadoFilaVisible.cargando;
  return visibles == 0
      ? EstadoFilaVisible.vacioVerificado
      : EstadoFilaVisible.conDatos;
}

/// Filtro de edad: «50+» INCLUYE los 50.
bool edadEnBanda(int edad, String banda) {
  if (banda == '50+') return edad >= 50;
  final partes = banda.split('-');
  if (partes.length == 2) {
    final desde = int.tryParse(partes[0]);
    final hasta = int.tryParse(partes[1]);
    if (desde != null && hasta != null) return edad >= desde && edad <= hasta;
  }
  return true;
}

/// Con «Sin carnet» activo, el filtro de edad se DESHABILITA
/// con explicación (sin carnet no hay edad que calcular).
({bool habilitada, String? explicacion}) edadHabilitada({
  required bool filtroSinCarnet,
}) =>
    filtroSinCarnet
        ? (
            habilitada: false,
            explicacion: 'Sin carnet no se puede calcular la edad'
          )
        : (habilitada: true, explicacion: null);

/// Resuelve el cliente POR ID antes de cobrar/avisar/ficha.
/// Nunca devuelve un «cliente 0»: id ≤ 0 o ausente ⇒ `null`.
Map<String, dynamic>? clientePorId(
  List<Map<String, dynamic>> clientes,
  int id,
) {
  if (id <= 0) return null;
  for (final c in clientes) {
    if ((c['id'] as num?)?.toInt() == id) return c;
  }
  return null;
}

/// Cadena de avisos reanudable: interrumpir NO borra los
/// pendientes ni anuncia «completados» los que no salieron.
class ProgresoAvisos {
  final List<int> pendientes;
  final List<int> enviados;
  const ProgresoAvisos({required this.pendientes, required this.enviados});
  bool get completado => pendientes.isEmpty && enviados.isNotEmpty;
  String get texto => completado
      ? 'Avisos completados'
      : 'Quedan ${pendientes.length} por avisar';
}

// ---------------------------------------------------------------------
// P-GES-38 · Listas de cobro: clasificación única cobrable/avisable
// ---------------------------------------------------------------------

/// Motivo por el que un cliente NO es avisable (uno por
/// exclusión, en orden de precedencia).
enum MotivoNoAvisable { casa, enPausa, sinTelefono, esCobrable }

/// Clasificación ÚNICA cobrable de las listas: fuera Casa
/// (su mensualidad está exenta; ojo: las VENTAS a Casa sí se
/// cobran, eso es otra vía), fuera pausados.
/// 1.50 (A3b-26): pausa con la tolerancia única de la casa
/// (LocalDb.flagTol: 1/true/'1'/'true') — el `== true`
/// estricto clasificaba al pausado con marca 1/'true' como
/// cobrable y avisable.
bool _pausadoCli(Map<String, dynamic> c) =>
    LocalDb.flagTol(c['en_pausa']) || LocalDb.flagTol(c['pausado']);

bool esCobrableCli(Map<String, dynamic> c, {required Set<int> idsCasa}) {
  final id = (c['id'] as num?)?.toInt() ?? 0;
  if (id <= 0 || idsCasa.contains(id)) return false;
  if (_pausadoCli(c)) return false;
  return true;
}

/// Una sola puerta de avisabilidad, alimentada por la misma
/// clasificación que la pasada, el estimado y el progreso.
MotivoNoAvisable motivoNoAvisableCli(
  Map<String, dynamic> c, {
  required Set<int> idsCasa,
}) {
  final id = (c['id'] as num?)?.toInt() ?? 0;
  if (idsCasa.contains(id)) return MotivoNoAvisable.casa;
  if (_pausadoCli(c)) {
    return MotivoNoAvisable.enPausa;
  }
  if (telefonoEfectivoWa(c).isEmpty) return MotivoNoAvisable.sinTelefono;
  return MotivoNoAvisable.esCobrable;
}

bool esAvisableCli(Map<String, dynamic> c, {required Set<int> idsCasa}) =>
    esCobrableCli(c, idsCasa: idsCasa) &&
    motivoNoAvisableCli(c, idsCasa: idsCasa) == MotivoNoAvisable.esCobrable;

/// Bandas tipadas de atraso con UNA tabla de fronteras:
/// al día (<0), vence hoy (0), 1–7, 8–30, +30.
enum BandaAtraso { alDia, venceHoy, semana, mes, masDeMes }

BandaAtraso bandaAtraso(int diasAtraso) {
  if (diasAtraso < 0) return BandaAtraso.alDia;
  if (diasAtraso == 0) return BandaAtraso.venceHoy;
  if (diasAtraso <= 7) return BandaAtraso.semana;
  if (diasAtraso <= 30) return BandaAtraso.mes;
  return BandaAtraso.masDeMes;
}

// ---------------------------------------------------------------------
// P-GES-39 · Snapshot triestado (estado de cuenta / ficha de acceso)
// ---------------------------------------------------------------------

/// Lee un campo de un snapshot triestado SIN inventar: campo
/// ausente o fuente no verificada ⇒ `null` («sin verificar»),
/// nunca un cero ni un «Inactivo» fabricado.
/// 20×20 T3 · S-01: la promesa se CUMPLE en el código —
/// antes no se comprobaba `verificada` y un valor de una
/// fuente sin verificar se presentaba como real
/// (lineaPlusSnapshot sí lo comprobaba).
T? campoSnapshot<T>(EstadoFuente<Map<String, dynamic>> fuente, String campo) {
  if (!fuente.verificada) return null;
  final datos = fuente.valor;
  if (datos == null || !datos.containsKey(campo)) return null;
  final v = datos[campo];
  return v is T ? v : null;
}

/// 1.50 (A3b-25): lectura TOLERANTE de un flag del snapshot:
/// bool, numérico (1/0) o texto ('1'/'true'/'0'/'false');
/// otra cosa o campo ausente ⇒ null («sin verificar»).
bool? _flagSnapshotTolerante(
    EstadoFuente<Map<String, dynamic>> fuente, String campo) {
  final datos = fuente.valor;
  if (datos == null || !datos.containsKey(campo)) return null;
  final v = datos[campo];
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) {
    final s = v.trim().toLowerCase();
    if (s == '1' || s == 'true') return true;
    if (s == '0' || s == 'false') return false;
  }
  return null;
}

/// La línea Plus sale SIEMPRE, también sin sesión, con su
/// estado: sin verificar / activo / inactivo verificado.
String lineaPlusSnapshot(EstadoFuente<Map<String, dynamic>> fuente) {
  if (!fuente.verificada) return 'Plus · Sin verificar';
  final activo = _flagSnapshotTolerante(fuente, 'plus_activo');
  if (activo == null) return 'Plus · Sin verificar';
  return activo ? 'Plus · Activo' : 'Plus · Inactivo';
}

/// Enviar/Copiar esperan mientras el Plus esté «sin verificar».
/// 1.50 (A3b-25): «sin verificar» incluye el campo plus_activo
/// AUSENTE o ilegible — antes bastaba fuente.verificada y se
/// podía enviar con el campo sin llegar, contra lo que la
/// propia línea anuncia.
bool puedeEnviarConPlus(EstadoFuente<Map<String, dynamic>> fuente) =>
    fuente.verificada &&
    _flagSnapshotTolerante(fuente, 'plus_activo') != null;

// ---------------------------------------------------------------------
// P-GES-40 · Acceso a la app: máquina de estados de la verificación
// ---------------------------------------------------------------------

/// Estado de verificación del acceso: desconocido ≠ «Activo».
enum EstadoVerificacionAcceso {
  desconocido,
  verificando,
  activo,
  inactivo,
  error
}

EstadoVerificacionAcceso estadoVerificacionDesde(
  EstadoFuente<Map<String, dynamic>> fuente,
) {
  if (fuente.conError) return EstadoVerificacionAcceso.error;
  if (!fuente.verificada) {
    return fuente.estaCargando
        ? EstadoVerificacionAcceso.verificando
        : EstadoVerificacionAcceso.desconocido;
  }
  final activo = campoSnapshot<bool>(fuente, 'activo');
  if (activo == null) return EstadoVerificacionAcceso.desconocido;
  return activo
      ? EstadoVerificacionAcceso.activo
      : EstadoVerificacionAcceso.inactivo;
}

String textoVerificacionAcceso(EstadoVerificacionAcceso e) => switch (e) {
      EstadoVerificacionAcceso.activo => 'Activo',
      EstadoVerificacionAcceso.inactivo => 'Inactivo',
      EstadoVerificacionAcceso.verificando => 'Verificando…',
      EstadoVerificacionAcceso.error => 'No se pudo verificar',
      EstadoVerificacionAcceso.desconocido => 'Sin verificar',
    };

/// Destinatario completo del modal de PIN: nombre + número
/// NORMALIZADO (canónico), antes de enviar.
String destinatarioPin(
    {required String nombre, required String telefonoCrudo}) {
  final canon = telefonoCanonico(telefonoCrudo);
  final numero = canon ?? telefonoCrudo.trim();
  return '${nombre.trim()} · $numero';
}

// NOTA (titular de decisión nº 11, SIN DECIDIR): la salida
// «cerrar sin enviar» del modal de PIN queda INTACTA a propósito
// en P-GES-40: no se añade ni se quita ninguna salida del modal.

// ---------------------------------------------------------------------
// P-GES-41 · Marcas: confirmación nombrada y orden por pendiente
// ---------------------------------------------------------------------

/// Datos que la confirmación de verificar una marca NOMBRA
/// antes de avalar: ejercicio, peso y fecha. El sello
/// «Verificada por el staff» se queda en Gestión (el staff sí
/// verifica en persona) y gana peso visual en la UI.
String textoConfirmacionMarca({
  required String ejercicio,
  required double pesoKg,
  required String fecha,
}) =>
    '¿Verificar la marca de $ejercicio · ${pesoKg.toStringAsFixed(1).replaceAll('.', ',')} kg · $fecha? '
    'Quedará con el sello «Verificada por el staff».';

/// Orden de trabajo: pendientes primero (sin verificar), luego
/// verificadas; estable dentro de cada grupo.
List<T> ordenarMarcasPorPendiente<T>(
  List<T> marcas,
  bool Function(T) verificada,
) {
  final pendientes = [
    for (final m in marcas)
      if (!verificada(m)) m
  ];
  final hechas = [
    for (final m in marcas)
      if (verificada(m)) m
  ];
  return [...pendientes, ...hechas];
}

// ---------------------------------------------------------------------
// P-GES-42 · Medidas: serie única, parseo tolerante, descartes con motivo
// ---------------------------------------------------------------------

/// Un punto de serie ya validado.
typedef PuntoSerie = ({DateTime fecha, double valor});

/// Descarte clasificado de [construirSerieMetrica].
typedef DescarteSerie = ({Object? crudo, String motivo});

/// Parser tolerante: acepta num, texto con coma decimal y
/// `DateTime`/texto ISO; rechaza NaN y no finitos SIN casts
/// que tumben el build.
double? parseNumeroTolerante(Object? v) {
  double? d;
  if (v is num) {
    d = v.toDouble();
  } else if (v is String) {
    d = double.tryParse(v.trim().replaceAll(',', '.'));
  }
  if (d == null || d.isNaN || !d.isFinite) return null;
  return d;
}

DateTime? parseFechaTolerante(Object? v) {
  if (v is DateTime) return v;
  if (v is String) {
    final s = v.trim();
    // 1.50 (A3b-32): puerta de calendario real
    // (fechaIsoEstricta) ANTES del tryParse — el tryParse a
    // secas normalizaba fechas imposibles (2026-02-31 → 3 de
    // marzo) en vez de descartarlas.
    if (fechaIsoEstricta(s) == null) return null;
    return DateTime.tryParse(s);
  }
  return null;
}

/// Serie ÚNICA de una métrica: orden cronológico con desempate
/// estable (índice original) y descartes clasificados con
/// motivo, nunca silenciosos.
({List<PuntoSerie> puntos, List<DescarteSerie> descartes})
    construirSerieMetrica(
  List<Map<String, dynamic>> filas,
  String metrica, {
  String campoFecha = 'fecha',
}) {
  final aceptados = <({int idx, PuntoSerie punto})>[];
  final descartes = <DescarteSerie>[];
  for (var i = 0; i < filas.length; i++) {
    final f = filas[i];
    final valor = parseNumeroTolerante(f[metrica]);
    if (valor == null) {
      descartes
          .add((crudo: f[metrica], motivo: 'valor no numérico o no finito'));
      continue;
    }
    final fecha = parseFechaTolerante(f[campoFecha]);
    if (fecha == null) {
      descartes.add((crudo: f[campoFecha], motivo: 'fecha ilegible'));
      continue;
    }
    aceptados.add((idx: i, punto: (fecha: fecha, valor: valor)));
  }
  aceptados.sort((a, b) {
    final c = a.punto.fecha.compareTo(b.punto.fecha);
    return c != 0 ? c : a.idx.compareTo(b.idx);
  });
  return (
    puntos: [for (final a in aceptados) a.punto],
    descartes: descartes,
  );
}

// NOTA (titular de decisión nº 17, SIN DECIDIR): guardar una
// medición SIN peso al editar queda INTACTO en P-GES-42: la
// validación vigente de mediciones no se toca en ese aspecto.

// ---------------------------------------------------------------------
// P-GES-43 · Riesgo / Por cobrar: pago válido y cubetas independientes
// ---------------------------------------------------------------------

/// Definición cerrada de pago válido para riesgo: importe
/// finito > 0 y fecha legible.
bool esPagoValidoRiesgo(Map<String, dynamic> p) {
  final monto = parseNumeroTolerante(p['monto'] ?? p['importe']);
  if (monto == null || monto <= 0) return false;
  return parseFechaTolerante(p['fecha'] ?? p['creado_en']) != null;
}

/// Días CALENDARIO de La Habana entre dos instantes (no 24 h
/// flotantes): se comparan las fechas habaneras.
/// 1.50 (A3b-24): las medianoches se construyen en UTC — con
/// medianoches LOCALES, el día DST de 23 h truncaba el
/// difference().inDays y el conteo salía un día corto.
int diasCalendarioHabana(DateTime desde, DateTime hasta) {
  final a = aHabana(desde);
  final b = aHabana(hasta);
  final da = DateTime.utc(a.year, a.month, a.day);
  final db = DateTime.utc(b.year, b.month, b.day);
  return db.difference(da).inDays;
}

/// Cubeta de Por cobrar con estado PROPIO: el total solo es
/// afirmable cuando TODAS las cubetas están verificadas.
class CubetaPorCobrar {
  final String nombre;
  final EstadoFuente<double> fuente;
  const CubetaPorCobrar(this.nombre, this.fuente);
}

double? totalPorCobrarSiCompleto(List<CubetaPorCobrar> cubetas) {
  // 20×20 T2 · H-03: el mapa va claveado por nombre E
  // índice — dos cubetas homónimas no se pisan: con el
  // nombre a secas, la segunda tapaba a la primera y el
  // resumen juzgaba «completo» un conjunto al que le
  // faltaba una cubeta por verificar, afirmando el total
  // con esa cubeta sumando cero.
  final resumen = resumenCarga({
    for (var i = 0; i < cubetas.length; i++)
      '${cubetas[i].nombre}#$i': cubetas[i].fuente,
  });
  return resumen.totalSiVerificado(
    () => cubetas.fold<double>(0, (s, c) => s + (c.fuente.valor ?? 0)),
  );
}

// ---------------------------------------------------------------------
// P-GES-44 · Papelera: confirmación honesta y lote revalidado
// ---------------------------------------------------------------------

/// Texto de la ÚNICA confirmación de papelera: todos los
/// nombres si caben; si no, conteo honesto. Los ocultos por el
/// filtro se cuentan aparte, nunca desaparecen del aviso.
String textoConfirmacionPapelera({
  required List<String> nombresVisibles,
  required int ocultosPorFiltro,
  int maxNombres = 5,
}) {
  final base = nombresVisibles.length <= maxNombres
      ? nombresVisibles.join(', ')
      : '${nombresVisibles.take(maxNombres).join(', ')} y '
          '${nombresVisibles.length - maxNombres} más';
  final ocultos = ocultosPorFiltro > 0
      ? ' Además hay $ocultosPorFiltro ocultos por el filtro.'
      : '';
  return 'Se aplicará a: $base.$ocultos';
}

/// Revalida el lote JUSTO antes de la transacción: solo pasan
/// los ids que siguen vivos en la foto fresca.
List<int> loteRevalidado({
  required List<int> idsSeleccionados,
  required Set<int> idsVivos,
}) =>
    [
      for (final id in idsSeleccionados)
        if (idsVivos.contains(id)) id
    ];

// ---------------------------------------------------------------------
// P-GES-45 · Cuentas por cobrar: identidad y consecuencia del método
// ---------------------------------------------------------------------

/// Identidad COMPLETA antes de cobrar: id válido y nombre.
/// 20×20 T3 · H-02: el id se lee con el parseo tolerante
/// del archivo — el cast directo `as num?` lanzaba si el
/// id llegaba como texto y tumbaba el cobro.
bool identidadCompletaParaCobrar(Map<String, dynamic> c) =>
    (parseNumeroTolerante(c['id']) ?? 0) > 0 &&
    '${c['nombre'] ?? ''}'.trim().isNotEmpty;

/// Consecuencia escrita del método al cobrar una deuda. El
/// efectivo cobrado por un entrenador queda pendiente de
/// entregar al dueño (CAMPO-15): se dice en el diálogo.
String consecuenciaMetodoCobro(String metodo) {
  final m = metodo.trim().toLowerCase();
  if (m == 'efectivo') {
    return 'El efectivo queda pendiente de entregar al dueño (CAMPO-15) '
        'hasta que se recoja en el arqueo.';
  }
  if (m == 'transferencia') {
    return 'La transferencia entra directa a la cuenta del gym.';
  }
  return 'Elige el método: la consecuencia depende de cómo se cobra.';
}

// ---------------------------------------------------------------------
// P-GES-46 · Congelaciones: decidir con los datos reales
// ---------------------------------------------------------------------

/// Foto para decidir una congelación SIN inventar fechas:
/// rango pedido, días a devolver y pagado_hasta actual →
/// resultante. Si falta un dato, el campo va `null` y la UI lo
/// dice, nunca fabrica hoy/hoy+6.
({
  DateTime? desde,
  DateTime? hasta,
  int? diasDevolver,
  DateTime? pagadoHastaActual,
  DateTime? pagadoHastaResultante
}) fotoDecisionCongelacion(Map<String, dynamic> solicitud) {
  final desde =
      parseFechaTolerante(solicitud['desde'] ?? solicitud['fecha_inicio']);
  final hasta =
      parseFechaTolerante(solicitud['hasta'] ?? solicitud['fecha_fin']);
  final actual = parseFechaTolerante(solicitud['pagado_hasta']);
  int? dias;
  if (desde != null && hasta != null) {
    // 1.50 (A3b-24): un rango INVERTIDO devuelve null (dato
    // ausente), no un 0 recortado indistinguible del 0
    // legítimo.
    final dc = diasCalendarioHabana(desde, hasta);
    if (dc >= 0) dias = dc + 1;
  }
  // 1.50 (A3b-24): la resultante suma días de CALENDARIO
  // (componentes), no un Duration de 24 h que el DST desplaza.
  final resultante = (actual != null && dias != null)
      ? DateTime(actual.year, actual.month, actual.day + dias,
          actual.hour, actual.minute, actual.second)
      : null;
  return (
    desde: desde,
    hasta: hasta,
    diasDevolver: dias,
    pagadoHastaActual: actual,
    pagadoHastaResultante: resultante,
  );
}

/// El botón de cierre existe TAMBIÉN con días materializados
/// = 0: cerrar no depende de que haya días que devolver.
bool puedeCerrarCongelacion({required int diasMaterializados}) =>
    diasMaterializados >= 0;

/// «Terminó ayer» solo si de verdad terminó ayer (Habana).
bool congelacionTerminoAyer(DateTime? fin, {DateTime? ahora}) {
  if (fin == null) return false;
  return diasCalendarioHabana(fin, ahora ?? ahoraHabana()) == 1;
}

// ---------------------------------------------------------------------
// P-GES-47 · Inscripción con venta: estados al abrir y método único
// ---------------------------------------------------------------------

/// Método normalizado en UN sitio para todo el flujo de
/// inscripción con venta.
///
/// 20×20 T5 · M12 H-01: fail-closed — un método desconocido
/// (incluido «mixto», prohibido por la regla de la casa:
/// efectivo O transferencia, nunca mixto) NO se devuelve
/// crudo como si fuera válido: devuelve '' (sin método) y
/// el flujo lo trata como no elegido. Antes cualquier texto
/// pasaba tal cual y las superficies que leen «no-efectivo
/// = transferencia» lo pintaban como transferencia mientras
/// la op lo guardaba crudo.
String metodoNormalizadoVenta(String? metodo) {
  final m = (metodo ?? '').trim().toLowerCase();
  if (m.startsWith('transf')) return 'transferencia';
  if (m.startsWith('efect')) return 'efectivo';
  return '';
}

/// Estados PROPIOS resueltos al abrir el flujo: permisos,
/// promo y stock, cada uno con su estado y su reintento.
class AperturaVentaInscripcion {
  final EstadoFuente<bool> permisos;
  final EstadoFuente<bool> promo;
  final EstadoFuente<int> stock;
  const AperturaVentaInscripcion({
    required this.permisos,
    required this.promo,
    required this.stock,
  });

  /// Nombres de los apoyos que fallaron (mensaje persistente
  /// con acción, no un fallo mudo tras el hecho).
  List<String> get apoyosEnError => [
        if (permisos.conError) 'permisos',
        if (promo.conError) 'promo',
        if (stock.conError) 'stock',
      ];

  bool get lista => permisos.verificada && promo.verificada && stock.verificada;
}

/// El primario del diálogo NOMBRA acción e importe.
String textoPrimarioVentaInscripcion(
        {required int importe, required String moneda}) =>
    'Vender por $importe $moneda';
