import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'adelantos.dart';
import 'app_log.dart';
import 'localdb.dart';
import 'negocio.dart';
import 'nomina_foto.dart';
import 'tiempo.dart';
import 'ultimo_sync.dart';

/// 1.23 (W2): cierre de mes guiado.
///
/// Una ruta paso a paso para cerrar el mes, que GUÍA y
/// VERIFICA con las acciones que ya existen — no mueve dinero
/// por su cuenta: cada paso lo confirma el dueño en su
/// pantalla de siempre, y este asistente solo comprueba el
/// resultado.
///
/// Pasos (el orden es el del diseño):
/// 0. Sincronización (blindaje de Argón: Paso 0): nada
///    pendiente de subir en ESTE teléfono y ningún teléfono
///    del staff en turno atrasado (la medida W5). Cerrar el
///    mes con trabajo sin sincronizar es cerrar sobre datos
///    incompletos.
/// 1. Nómina revisada (manual): el dueño confirma que revisó
///    la nómina del mes en su pantalla.
/// 2. Liquidaciones (auto): la nómina del mes está liquidada
///    para TODOS los entrenadores de la foto.
/// 3. Arqueo (auto): ningún entrenador tiene efectivo cobrado
///    sin pasar por una liquidación de caja.
/// 4. Pendiente a entregar (auto): cero en CUP y USD por
///    entrenador.
/// 5. Respaldo exportado (manual): el dueño confirma que
///    exportó el respaldo desde Ajustes.
///
/// El progreso (confirmaciones manuales y el cierre) se
/// guarda por mes en la meta `cierre_mes_<YYYY-MM>`: si la
/// app se cierra a mitad de ruta, al volver cada paso está
/// como quedó. Los pasos automáticos NO se guardan: se
/// evalúan en vivo cada vez (su verdad es la BD, no la meta).
/// 1.36 H-B3 (136-815): el estado de un paso con nombre —
/// la UI pinta su chip con los tokens de la casa según
/// este enum, no según dos bools sueltos.
enum EstadoPasoCierre { verificado, pendiente, bloqueado, noVerificable }

/// 1.36 H-B3 (136-815): nombres acotados para los
/// detalles: 'A, B, C y 2 más' en vez del join sin límite
/// que desbordaba la tarjeta. PURO.
String resumenNombres(List<String> nombres, {int max = 3}) {
  if (nombres.length <= max) return nombres.join(', ');
  final visibles = nombres.take(max).join(', ');
  return '$visibles y ${nombres.length - max} más';
}

class PasoCierreMes {
  final String id;
  final String titulo;
  final String detalle;
  final bool verificado;

  /// Manual = lo confirma el dueño con un toque (no hay señal
  /// automática honesta); auto = se lee de los datos.
  final bool esManual;

  /// 1.36 H-B3 (136-815): TODOS los bloqueos del paso, uno
  /// por línea — el detalle resume, pero la tarjeta puede
  /// desplegar la lista completa (antes solo se veía el
  /// primer motivo).
  final List<String> bloqueos;

  /// 1.36 H-B3 (136-815): cuándo confirmó el dueño un paso
  /// manual (estaba guardado en la meta y no se exponía).
  final DateTime? confirmadoEn;

  /// 1.36 H-B3 (136-815): el paso no se pudo COMPROBAR
  /// (lectura fallida o entrenador sin identificador): no
  /// es «pendiente», es «no verificable».
  final bool noVerificable;

  /// 1.36 H-B3 (136-815): id de la pantalla que resuelve
  /// el paso (la ruta vive en el modelo, no solo en la UI).
  final String? destinoId;

  const PasoCierreMes({
    required this.id,
    required this.titulo,
    required this.detalle,
    required this.verificado,
    required this.esManual,
    this.bloqueos = const [],
    this.confirmadoEn,
    this.noVerificable = false,
    this.destinoId,
  });

  EstadoPasoCierre get estadoPaso {
    // 20×20 T5 · M09 C-02: «no verificable» manda sobre
    // «verificado» — un paso contradictorio (verificado y
    // no comprobable a la vez) NO se pinta verde; antes la
    // precedencia era al revés y el verde tapaba el aviso.
    if (noVerificable) return EstadoPasoCierre.noVerificable;
    if (verificado) return EstadoPasoCierre.verificado;
    if (esManual) return EstadoPasoCierre.pendiente;
    return EstadoPasoCierre.bloqueado;
  }
}

class EstadoCierreMes {
  final String pref; // YYYY-MM
  final List<PasoCierreMes> pasos;
  final DateTime? cerradoEn;

  /// 1.36 H-C2 (136-813): la meta trae un `cerradoEn`
  /// pero NO es una fecha legible: la constancia existe
  /// y está corrupta — no es lo mismo que «mes abierto»
  /// y la UI lo dice en vez de ofrecer cerrar otra vez.
  final bool constanciaInvalida;

  const EstadoCierreMes({
    required this.pref,
    required this.pasos,
    required this.cerradoEn,
    this.constanciaInvalida = false,
  });

  // 20×20 T5 · M09 C-01: la lista vacía NO es «listo» —
  // every() sobre [] daba true y un cierre sin pasos se
  // firmaba solo (hoy la evaluación construye siempre 6
  // pasos; esto es endurecimiento del contrato).
  bool get listo => pasos.isNotEmpty && pasos.every((p) => p.verificado);
  int get verificados => pasos.where((p) => p.verificado).length;

  /// DIN2-3-12 (1.49): el mes se cerró (hay constancia)
  /// pero la re-evaluación en vivo dice que un paso YA no
  /// verifica — llegó una op con fecha del mes cerrado y
  /// movió el pendiente tras la firma. La constancia no
  /// se reescribe sola, pero tampoco puede seguir
  /// diciéndose «cerrado y cuadrado»: queda INVALIDADA
  /// a la vista.
  bool get constanciaInvalidada =>
      cerradoEn != null && pasos.any((p) => !p.verificado);
}

/// F3B-44: el motivo del bloqueo del cierre, en una frase
/// para leerla SOBRE el botón deshabilitado: el primer
/// paso sin verificar y su primer bloqueo (o su detalle si
/// no trae bloqueos). '' si el mes está listo.
String motivoBloqueoCierre(EstadoCierreMes e) {
  for (final p in e.pasos) {
    if (p.verificado) continue;
    final porque = p.bloqueos.isNotEmpty ? p.bloqueos.first : p.detalle;
    return 'Aún no se puede cerrar: falta «${p.titulo}». $porque';
  }
  return '';
}

/// 1.36 H-C2 (136-814): el paso cuya comprobación FALLÓ
/// al leer sus datos: no verificado y «no verificable»,
/// con su motivo — la evaluación devuelve el resultado
/// por paso en vez de tumbar el cierre entero.
PasoCierreMes pasoNoComprobadoCierre(String id, String titulo,
        {bool esManual = false, String? destinoId}) =>
    PasoCierreMes(
      id: id,
      titulo: titulo,
      detalle: 'No se pudo comprobar este paso: la lectura '
          'de sus datos falló. Reintenta la evaluación.',
      verificado: false,
      esManual: esManual,
      bloqueos: const ['La comprobación de este paso falló'],
      noVerificable: true,
      destinoId: destinoId,
    );

/// El mes que se cierra por defecto: el anterior al actual
/// (el cierre se hace en los primeros días del mes siguiente).
String prefMesAnterior([DateTime? ahora]) {
  final h = ahora ?? ahoraHabana();
  final prev = DateTime(h.year, h.month - 1);
  return '${prev.year}-${prev.month.toString().padLeft(2, '0')}';
}

String _claveMeta(String pref) => 'cierre_mes_$pref';

Future<Map<String, dynamic>> _progreso(String pref,
    {DatabaseExecutor? txn}) async {
  final txt =
      await LocalDb.instance.getMeta(_claveMeta(pref), txn: txn);
  if (txt == null || txt.isEmpty) return {};
  try {
    final j = jsonDecode(txt);
    return j is Map ? Map<String, dynamic>.from(j) : {};
  } catch (e) {
    // 1.50 A5a-35: el JSON corrupto ya no se traga en
    // silencio — queda bitácora y una COPIA del texto roto
    // en su propia clave, para poder rastrear qué se perdió
    // (el mes puede «reaparecer abierto» sin explicación).
    AppLog.error('cierre_mes', 'progreso_corrupto', d: '$pref: $e');
    try {
      await LocalDb.instance.setMeta(
          '${_claveMeta(pref)}_corrupto', txt,
          executor: txn);
    } catch (_) {}
    return {};
  }
}

Future<void> _guardarProgreso(
    String pref, Map<String, dynamic> p,
    {DatabaseExecutor? executor}) async {
  await LocalDb.instance
      .setMeta(_claveMeta(pref), jsonEncode(p), executor: executor);
}

/// DIN2-3-23 (1.49): las escrituras del progreso son
/// lectura-modificación-escritura; dos en vuelo a la vez
/// (confirmar un paso y cerrar el mes) se pisaban la
/// constancia. Se serializan en una cadena: cada acción
/// espera a la anterior, falle o no.
Future<void> _colaProgreso = Future<void>.value();

Future<T> _enSerieProgreso<T>(Future<T> Function() accion) {
  final r = _colaProgreso.then((_) => accion());
  _colaProgreso = r.then((_) {}, onError: (_) {});
  return r;
}

/// Lectura tolerante del mapa de pasos manuales del progreso:
/// si el dato guardado viene con un tipo inesperado (p. ej.
/// una lista o un texto, escribible por fuera de la app), se
/// degrada a «sin pasos confirmados» en vez de lanzar con el
/// cast duro `as Map?` (corrección A1-D2: el cast dejaba la
/// pantalla de cierre en «cargando» para siempre).
Map<String, dynamic> _manualesDe(Map<String, dynamic> progreso) {
  final crudo = progreso['manuales'];
  if (crudo is Map) return Map<String, dynamic>.from(crudo);
  return <String, dynamic>{};
}

/// 20×20 T5 · M09 C-04: huella de los datos de dinero del
/// mes (pagos y pagos diarios con fecha del mes: conteo,
/// suma de secuencias de sync y de ids). Un pago tardío
/// con fecha del mes — o una edición/anulación de uno —
/// mueve la huella y la confirmación manual de la nómina
/// deja de valer: hay que revisar y confirmar de nuevo.
Future<String> huellaDatosNominaMes(String pref) async {
  final d = await LocalDb.instance.db;
  final partes = <String>[];
  for (final tabla in const ['pagos', 'pagos_diarios']) {
    final r = await d.rawQuery(
        'SELECT COUNT(*) AS c, COALESCE(SUM(sync_seq), 0) AS s, '
        'COALESCE(SUM(id), 0) AS i FROM $tabla '
        'WHERE fecha LIKE ?',
        ['$pref%']);
    partes.add('$tabla:${r.first['c']}/${r.first['s']}/${r.first['i']}');
  }
  return partes.join('|');
}

/// Confirmación manual de un paso (nomina / respaldo).
Future<void> confirmarPasoCierreMes(String pref, String pasoId) =>
    _enSerieProgreso(() async {
      // M09 C-04: la confirmación de la NÓMINA guarda la
      // huella de los datos del mes al confirmar; la
      // evaluación la revalida (un pago tardío la invalida).
      String? huella;
      if (pasoId == 'nomina') {
        try {
          huella = await huellaDatosNominaMes(pref);
        } catch (e) {
          AppLog.error('cierre_mes', 'huella_confirmar_fallo',
              d: '$e');
        }
      }
      // 1.50 A5a-35: lectura-modificación-escritura dentro
      // de una transacción SQLite (la serie en memoria de
      // DIN2-3-23 no protege frente a otros escritores).
      final db = await LocalDb.instance.db;
      await db.transaction((txn) async {
        final p = await _progreso(pref, txn: txn);
        final manuales = _manualesDe(p);
        manuales[pasoId] = isoHabana(ahoraHabana());
        if (huella != null) manuales['nomina_huella'] = huella;
        p['manuales'] = manuales;
        await _guardarProgreso(pref, p, executor: txn);
      });
    });

/// 20×20 T5 · M09 C-03: DESHACER la confirmación manual
/// de un paso — un toque erróneo ya no queda verde hasta
/// el cierre: la confirmación (y su huella) se retira y el
/// paso vuelve a pendiente.
Future<void> desconfirmarPasoCierreMes(String pref, String pasoId) =>
    _enSerieProgreso(() async {
      final db = await LocalDb.instance.db;
      await db.transaction((txn) async {
        final p = await _progreso(pref, txn: txn);
        final manuales = _manualesDe(p);
        manuales.remove(pasoId);
        if (pasoId == 'nomina') manuales.remove('nomina_huella');
        p['manuales'] = manuales;
        await _guardarProgreso(pref, p, executor: txn);
      });
    });

/// Marca el mes como cerrado. REEVALÚA el estado en el
/// momento de cerrar (delta del panel del Bloque 6): si algún
/// paso dejó de estar verificado desde que se pintó la
/// pantalla, el cierre se RECHAZA (false) y no se escribe
/// ninguna constancia falsa.
Future<bool> marcarMesCerrado(String pref) =>
    _enSerieProgreso(() async {
      final estado = await evaluarCierreMes(pref);
      if (!estado.listo) return false;
      // 1.50 A5a-35: RMW en transacción, como la confirmación.
      final db = await LocalDb.instance.db;
      await db.transaction((txn) async {
        final p = await _progreso(pref, txn: txn);
        p['cerradoEn'] = isoHabana(ahoraHabana());
        await _guardarProgreso(pref, p, executor: txn);
      });
      // 20×20 T5 · M09 C-05: REVALIDACIÓN tras escribir —
      // la evaluación de arriba corre fuera de la
      // transacción y una op externa (un pago del mes) pudo
      // invalidar un paso entre evaluar y escribir: si la
      // re-evaluación ya no da listo, la constancia se
      // RETIRA y el cierre se rechaza (false), nunca queda
      // una constancia falsa firmada.
      final revalidado = await evaluarCierreMes(pref);
      if (!revalidado.listo) {
        await db.transaction((txn) async {
          final p = await _progreso(pref, txn: txn);
          p.remove('cerradoEn');
          await _guardarProgreso(pref, p, executor: txn);
        });
        AppLog.error('cierre_mes', 'cierre_revalidacion_fallo',
            d: '$pref: un paso dejó de verificar tras escribir');
        return false;
      }
      return true;
    });

/// Evalúa el estado completo del cierre de [pref] en vivo.
Future<EstadoCierreMes> evaluarCierreMes(String pref) async {
  final db = LocalDb.instance;
  final progreso = await _progreso(pref);
  final manuales = _manualesDe(progreso);
  // 1.36 H-C2 (136-813): una confirmación manual solo
  // vale si su sello es una FECHA ISO parseable — un
  // valor corrupto o de otro tipo no confirma nada.
  bool manualOk(String id) {
    final v = manuales[id];
    return v is String && DateTime.tryParse(v) != null;
  }

  // 20×20 T5 · M09 C-04: la confirmación de la nómina se
  // REVALIDA contra la huella guardada al confirmar: si
  // los datos del mes se movieron desde entonces (un pago
  // tardío con fecha del mes, una edición), la
  // confirmación ya no vale y el paso vuelve a pendiente
  // (sin sello a la vista). Las confirmaciones anteriores
  // a esta huella (sin 'nomina_huella' guardada) se
  // respetan: no hay base contra la que revalidarlas.
  var nominaOk = manualOk('nomina');
  if (nominaOk && manuales['nomina_huella'] is String) {
    try {
      nominaOk =
          await huellaDatosNominaMes(pref) == manuales['nomina_huella'];
    } catch (e) {
      AppLog.error('cierre_mes', 'huella_nomina_fallo', d: '$e');
      nominaOk = false;
    }
  }

  // --- Paso 0: sincronización (cola local + teléfonos W5) ---
  // Delta del panel del Bloque 6: este pre-check cierra un
  // mes, así que la lectura de teléfonos NO degrada a verde:
  // si no se puede COMPROBAR que ningún teléfono en turno
  // está atrasado (o sin registro), el paso queda sin
  // verificar. Fail-closed, como manda un cierre.
  late PasoCierreMes pasoSync;
  try {
    final pendientes = await db.countPendingOps();
    var atrasados = 0;
    var sinRegistroEnTurno = 0;
    var registroInvalidoEnTurno = 0;
    var telefonosVerificables = true;
    try {
      final evaluados = await evaluarTelefonosSync();
      // DIN2-3-11 (1.49): lista VACÍA no es «nadie
      // atrasado»: es «no se pudo comprobar a nadie» —
      // con cero teléfonos evaluados el paso quedaba
      // verificado sin haber mirado un solo teléfono.
      if (evaluados.isEmpty) telefonosVerificables = false;
      for (final t in evaluados) {
        if (t.estado == EstadoSyncTelefono.atrasado) atrasados++;
        if (t.enTurno && t.estado == EstadoSyncTelefono.sinRegistro) {
          sinRegistroEnTurno++;
        }
        // 1.51 (A1-24·d): un registro presente pero corrupto
        // tampoco deja COMPROBAR la sync de ese teléfono en
        // turno: fail-closed, como el sin registro — el cierre
        // no se firma sobre un dato dañado.
        if (t.enTurno &&
            t.estado == EstadoSyncTelefono.registroInvalido) {
          registroInvalidoEnTurno++;
        }
      }
    } catch (e) {
      telefonosVerificables = false;
      AppLog.error('cierre_mes', 'paso0_lectura_fallo', d: '$e');
    }
      pasoSync = PasoCierreMes(
      id: 'sync',
      titulo: 'Sincronización al día',
      detalle: pendientes > 0
          ? 'Este teléfono tiene $pendientes operaciones sin '
              'subir. Sincroniza antes de cerrar: el mes se cierra '
              'sobre los datos completos.'
          : !telefonosVerificables
              ? 'No se pudo COMPROBAR la sincronización de los '
                  'teléfonos del staff. Sincroniza y reintenta: '
                  'el cierre no se firma a ciegas.'
              : atrasados > 0
                  ? 'Hay $atrasados '
                      '${atrasados == 1 ? 'teléfono' : 'teléfonos'} en '
                      'turno atrasados sin sincronizar: su trabajo '
                      'puede no haber llegado al servidor todavía.'
                  : sinRegistroEnTurno > 0
                      ? 'Hay $sinRegistroEnTurno '
                          '${sinRegistroEnTurno == 1 ? 'teléfono' : 'teléfonos'} '
                          'EN TURNO sin ninguna sincronización '
                          'registrada: no se puede cerrar sin '
                          'saber si su trabajo llegó.'
                      : registroInvalidoEnTurno > 0
                          ? 'Hay $registroInvalidoEnTurno '
                              '${registroInvalidoEnTurno == 1 ? 'teléfono' : 'teléfonos'} '
                              'EN TURNO con el registro de '
                              'sincronización no válido: no se '
                              'puede cerrar sin saber si su '
                              'trabajo llegó.'
                          : 'Nada pendiente de subir y ningún '
                          'teléfono en turno atrasado.',
      verificado: pendientes == 0 &&
          telefonosVerificables &&
          atrasados == 0 &&
          sinRegistroEnTurno == 0 &&
          registroInvalidoEnTurno == 0,
      esManual: false,
      // 1.36 H-B3 (136-815): la checklist completa y el
      // estado «no verificable» cuando la lectura falló.
      bloqueos: [
        if (pendientes > 0)
          '$pendientes operaciones sin subir en este teléfono',
        if (!telefonosVerificables)
          'No se pudo comprobar la sincronización de los teléfonos',
        if (atrasados > 0)
          '$atrasados ${atrasados == 1 ? 'teléfono' : 'teléfonos'} '
              'en turno atrasados',
        if (sinRegistroEnTurno > 0)
          '$sinRegistroEnTurno '
              '${sinRegistroEnTurno == 1 ? 'teléfono' : 'teléfonos'} en '
              'turno sin registro de sync',
        if (registroInvalidoEnTurno > 0)
          '$registroInvalidoEnTurno '
              '${registroInvalidoEnTurno == 1 ? 'teléfono' : 'teléfonos'} en '
              'turno con registro de sync no válido',
      ],
      noVerificable: !telefonosVerificables,
      destinoId: 'sync',
    );
  } catch (e) {
    AppLog.error('cierre_mes', 'paso_sync_fallo', d: '$e');
    pasoSync = pasoNoComprobadoCierre('sync',
        'Sincronización al día', destinoId: 'sync');
  }

  // --- Foto de nómina del mes (pasos 1 a 4) ---

  // 1.36 H-B3 (136-815): la hora de confirmación de los
  // pasos manuales sale de la meta (estaba guardada y no
  // se exponía en el modelo).
  DateTime? confirmadoDe(String id) {
    final v = manuales[id];
    return v is String ? DateTime.tryParse(v) : null;
  }

  final pasoNomina = PasoCierreMes(
    id: 'nomina',
    titulo: 'Nómina revisada',
    detalle: 'Revisa la nómina de este mes en su pantalla '
        '(clientes que pagaron el mes × tarifa, más '
        'comisiones, menos adelantos) y confirma aquí que '
        'cuadra.',
    verificado: nominaOk,
    esManual: true,
    // C-04: con la confirmación invalidada por la huella,
    // el sello tampoco se enseña (volver a confirmar pone
    // sello y huella nuevos).
    confirmadoEn: nominaOk ? confirmadoDe('nomina') : null,
    destinoId: 'nomina',
  );


  late PasoCierreMes pasoLiquidaciones;
  var personas =
      <String, ({String id, int? telegramId, String nombre})>{};
  var fotoOk = true;
  try {
    final foto = await fotoNominaMes(pref);
    personas = foto.personas;
      // 20×20 T5 · M08-03: el paso distingue el estado
      // real — «solo en cola en este teléfono» NO es una
      // nómina liquidada confirmada, y el cierre no la
      // pinta como tal.
      final faltanLiquidar = <String>[
      for (final e in personas.entries)
        if (foto.liquidadas[e.key] ==
            EstadoLiquidacionNomina.noLiquidada)
          e.value.nombre,
    ];
      final pendientesConfirmar = <String>[
      for (final e in personas.entries)
        if (foto.liquidadas[e.key] ==
            EstadoLiquidacionNomina.pendienteSync)
          e.value.nombre,
    ];
      pasoLiquidaciones = PasoCierreMes(
      id: 'liquidaciones',
      titulo: 'Nóminas liquidadas',
      detalle: personas.isEmpty
          ? 'Sin datos de entrenadores para este mes.'
          : faltanLiquidar.isNotEmpty
              // 1.36 H-B3 (136-815): nombres acotados.
              ? 'Falta liquidar a: ${resumenNombres(faltanLiquidar)}.'
              : pendientesConfirmar.isNotEmpty
                  ? 'La liquidación de '
                      '${resumenNombres(pendientesConfirmar)} solo '
                      'consta en este teléfono: falta que se '
                      'confirme al sincronizar.'
                  : 'Todos los entrenadores tienen su nómina de '
                      'este mes liquidada y confirmada.',
      verificado: personas.isNotEmpty &&
          faltanLiquidar.isEmpty &&
          pendientesConfirmar.isEmpty,
      esManual: false,
      bloqueos: [
        // 20×20 T5 · M09 D-03: sin personas, el paso no es
        // un bloqueo mudo: queda NO VERIFICABLE con su
        // motivo nombrado (como el paso de sync sin
        // teléfonos, DIN2-3-11).
        if (personas.isEmpty)
          'Sin datos de entrenadores para este mes: no se puede comprobar',
        for (final n in faltanLiquidar) 'Falta liquidar a $n',
        for (final n in pendientesConfirmar)
          '$n: liquidación solo marcada en este teléfono '
              '(pendiente de sincronizar)',
      ],
      noVerificable: personas.isEmpty,
      // corr139-dinero nº67 (G5-03): el paso lleva a Nómina,
      // donde SÍ se liquida — 'liquidaciones' resolvía a un
      // historial de solo lectura (puerta muerta del cierre).
      destinoId: 'nomina',
    );
  } catch (e) {
    fotoOk = false;
    AppLog.error('cierre_mes', 'paso_foto_fallo', d: '$e');
    pasoLiquidaciones = pasoNoComprobadoCierre(
        'liquidaciones', 'Nóminas liquidadas',
        // corr139-dinero nº67 (G5-03): también a Nómina.
        destinoId: 'nomina');
  }

  late PasoCierreMes pasoArqueo;
  late PasoCierreMes pasoEntrega;
  if (!fotoOk) {
    pasoArqueo = pasoNoComprobadoCierre('arqueo', 'Arqueo de caja',
        destinoId: 'arqueo');
    pasoEntrega = pasoNoComprobadoCierre(
        'entrega', 'Pendiente a entregar en cero',
        destinoId: 'entrega');
  } else {
    try {
    // --- Arqueo y pendiente a entregar por entrenador ---
    // Delta del panel: un entrenador SIN telegramId no se puede
    // verificar (pendienteArqueo/Entrega se indexan por él):
    // omitirlo daba verde regalado. Sin identificador = paso
    // bloqueado con su nombre.
    var arqueoPendiente = <String>[];
    var entregaPendiente = <String>[];
    var sinTelegram = <String>[];
    // 20×20 T5 · M09 D-02: el importe por entrenador y
    // moneda viaja con el nombre — el paso dice QUIÉN debe,
    // CUÁNTO y en QUÉ moneda (antes el bucle calculaba
    // arq.cup/usd y los pendientes y los descartaba).
    var arqueoImportes = <String, String>{};
    var entregaImportes = <String, String>{};
    var sobreEntregaImportes = <String, String>{};
    String importeTxt(double cup, double usd) => [
          if (cup > 0.01) '${fmtMonto(cup)} CUP',
          if (usd > 0.01) '${fmtMonto(usd)} USD',
        ].join(' + ');
    // DIN2-3-10 (1.49): sobre-entregas — el saldo CRUDO
    // del arqueo en negativo (el canónico lo esconde con
    // su suelo 0): entregó MÁS de lo cobrado y ese exceso
    // compensaría en silencio un faltante posterior.
    var sobreEntrega = <String>[];
    for (final e in personas.entries) {
      final tid = e.value.telegramId;
      if (tid == null) {
        sinTelegram.add(e.value.nombre);
        continue;
      }
      // (M2-A A8/A11) los ids liquidados se decodifican UNA vez
      // por entrenador y se comparten entre las tres lecturas
      // (antes cada una re-decodificaba todas las liquidaciones,
      // y el libro C1 otra vez por dentro). La comparación
      // contra cero lleva la tolerancia de la casa (0.01): un
      // residuo de redondeo de 0.005 bloqueaba el cierre para
      // siempre, sin ninguna cifra visible que lo explicara.
      final cubiertos = await idsLiquidados(tid);
      // 1.49 (A5a-07): con los ids ya compartidos, las tres
      // lecturas son independientes: se lanzan juntas en vez
      // de esperarse en serie por persona.
      final arqF = pendienteArqueo(tid, cubiertosPre: cubiertos);
      final entF = pendienteEntrega(tid, cubiertosPre: cubiertos);
      final entUsdF = pendienteEntregaUsd(tid, cubiertosPre: cubiertos);
      final arq = await arqF;
      if (arq.cup > 0.01 || arq.usd > 0.01) {
        arqueoPendiente.add(e.value.nombre);
        arqueoImportes[e.value.nombre] =
            importeTxt(arq.cup, arq.usd);
      }
      // DIN2-3-10: la pata negativa se lee del saldo
      // CRUDO y bloquea el paso de arqueo con su nombre.
      final crudo =
          await saldoArqueoCrudo(tid, cubiertosPre: cubiertos);
      if (crudo.cup < -0.01 || crudo.usd < -0.01) {
        sobreEntrega.add(e.value.nombre);
        sobreEntregaImportes[e.value.nombre] = importeTxt(
            crudo.cup < -0.01 ? -crudo.cup : 0,
            crudo.usd < -0.01 ? -crudo.usd : 0);
      }
      final ent = await entF;
      final entUsd = await entUsdF;
      if (ent > 0.01 || entUsd > 0.01) {
        entregaPendiente.add(e.value.nombre);
        entregaImportes[e.value.nombre] =
            importeTxt(ent, entUsd);
      }
    }
    // 1.49 (A5a-13): los pasos de arqueo y de entrega se
    // construían por duplicado con la misma estructura (mismos
    // operandos: personas/sinTelegram/pendientes; mismo
    // verificado y mismos bloqueos por nombre). Una sola
    // factoría local con los textos de cada paso pasados
    // verbatim: el resultado es idéntico campo a campo.
    PasoCierreMes pasoPorEntrenadores({
      required String id,
      required String titulo,
      required List<String> pendientes,
      required String detalleSinVerificar,
      required String detalleOk,
      required String detallePendientes,
      required String sufijoBloqueoPendiente,
      // Integración DIN2-3-10: bloqueos y condición de
      // verificado EXTRA propios de un solo paso (la
      // sobre-entrega solo bloquea el arqueo, no la entrega).
      List<String> bloqueosExtra = const [],
      bool verificadoExtra = true,
      // 20×20 T5 · M09 D-02: importe por nombre para los
      // bloqueos (cuánto y en qué moneda).
      Map<String, String> importes = const {},
      // 20×20 T5 · M09 D-01: detalle cuando lo ÚNICO que
      // bloquea es la condición extra (sobre-entrega): sin
      // él, el detalle decía «todo pasó por liquidación»
      // con el paso bloqueado.
      String? detalleBloqueoExtra,
    }) {
      return PasoCierreMes(
        id: id,
        titulo: titulo,
        detalle: personas.isEmpty
            ? 'Sin datos de entrenadores para este mes.'
            : sinTelegram.isNotEmpty
                ? detalleSinVerificar
                : pendientes.isNotEmpty
                    ? detallePendientes
                    : (!verificadoExtra && detalleBloqueoExtra != null)
                        ? detalleBloqueoExtra
                        : detalleOk,
        verificado: personas.isNotEmpty &&
            pendientes.isEmpty &&
            verificadoExtra &&
            sinTelegram.isEmpty,
        esManual: false,
        bloqueos: [
          // M09 D-03: sin personas, motivo nombrado también
          // en los pasos de la factoría.
          if (personas.isEmpty)
            'Sin datos de entrenadores para este mes: no se puede comprobar',
          for (final n in sinTelegram)
            '$n: sin identificador de Telegram (no verificable)',
          for (final n in pendientes)
            importes[n] != null
                ? '$n: $sufijoBloqueoPendiente (${importes[n]})'
                : '$n: $sufijoBloqueoPendiente',
          ...bloqueosExtra,
        ],
        // M09 D-03: sin datos de entrenadores, el paso es
        // NO VERIFICABLE (con motivo), no un bloqueo mudo.
        noVerificable: sinTelegram.isNotEmpty || personas.isEmpty,
        destinoId: id,
      );
    }

      pasoArqueo = pasoPorEntrenadores(
      id: 'arqueo',
      titulo: 'Arqueo de caja',
      pendientes: arqueoPendiente,
      detalleSinVerificar: 'No se puede verificar el arqueo de: '
          '${resumenNombres(sinTelegram)} (su usuario no trae '
          'identificador de Telegram).',
      detalleOk: 'Todo el efectivo cobrado ya pasó por una '
          'liquidación de caja.',
      detallePendientes: 'Efectivo sin liquidar de: '
          '${resumenNombres(arqueoPendiente)}. Haz el '
          'arqueo con cada uno.',
      sufijoBloqueoPendiente:
          'efectivo sin pasar por liquidación de caja',
      importes: arqueoImportes,
      // M09 D-01: con SOLO sobre-entrega, el detalle nombra
      // la sobre-entrega (no el «todo pasó» de detalleOk).
      detalleBloqueoExtra: 'Hay sobre-entrega sin explicar '
          'de: ${resumenNombres(sobreEntrega)}. Entregaron '
          'más efectivo del cobrado: revísala antes de '
          'cerrar.',
      // DIN2-3-10: la sobre-entrega bloquea SOLO este paso.
      bloqueosExtra: [
        for (final n in sobreEntrega)
          sobreEntregaImportes[n] != null
              ? '$n: entregó MÁS de lo cobrado '
                  '(${sobreEntregaImportes[n]}) (sobre-entrega '
                  'sin explicar): revísala antes de cerrar'
              : '$n: entregó MÁS de lo cobrado (sobre-entrega '
                  'sin explicar): revísala antes de cerrar',
      ],
      verificadoExtra: sobreEntrega.isEmpty,
    );
      pasoEntrega = pasoPorEntrenadores(
      id: 'entrega',
      titulo: 'Pendiente a entregar en cero',
      pendientes: entregaPendiente,
      detalleSinVerificar: 'No se puede verificar la entrega de: '
          '${resumenNombres(sinTelegram)} (su usuario no trae '
          'identificador de Telegram).',
      detalleOk: 'Ningún entrenador te debe efectivo por '
          'entregar.',
      detallePendientes: 'Aún te deben entregar: '
          '${resumenNombres(entregaPendiente)}. Confirma '
          'la entrega con cada uno.',
      sufijoBloqueoPendiente: 'aún debe entregar efectivo',
      importes: entregaImportes,
    );
    } catch (e) {
      AppLog.error('cierre_mes', 'paso_arqueo_fallo', d: '$e');
      pasoArqueo = pasoNoComprobadoCierre('arqueo', 'Arqueo de caja',
          destinoId: 'arqueo');
      pasoEntrega = pasoNoComprobadoCierre(
          'entrega', 'Pendiente a entregar en cero',
          destinoId: 'entrega');
    }
  }

  final pasoRespaldo = PasoCierreMes(
    id: 'respaldo',
    titulo: 'Respaldo exportado',
    detalle: 'Exporta el respaldo de la base desde Ajustes '
        '(solo tú puedes) y confirma aquí que quedó guardado '
        'fuera del teléfono.',
    verificado: manualOk('respaldo'),
    esManual: true,
    confirmadoEn: confirmadoDe('respaldo'),
    destinoId: 'respaldo',
  );

  // (M2-A A8) lectura tolerante: un cerradoEn corrupto (no
  // texto) tumbaba la evaluación entera con el cast duro.
  final cerradoCrudo = progreso['cerradoEn'];
  final cerradoTxt = cerradoCrudo is String ? cerradoCrudo : null;
  return EstadoCierreMes(
    pref: pref,
    pasos: [
      pasoSync,
      pasoNomina,
      pasoLiquidaciones,
      pasoArqueo,
      pasoEntrega,
      pasoRespaldo,
    ],
    cerradoEn:
        cerradoTxt == null ? null : DateTime.tryParse(cerradoTxt),
    // 136-813: sello presente pero ilegible = constancia
    // corrupta, distinguible del mes abierto.
    constanciaInvalida: cerradoTxt != null &&
        DateTime.tryParse(cerradoTxt) == null,
  );
}
