/// Registro de pagos diarios del turno (ej. 200 CUP por turno).
/// Muestra los turnos ya registrados hoy para evitar duplicados.
///
/// v1.0.13: botón rápido +1, nota opcional, total del día, deshacer,
/// editar/eliminar registros.
library;

import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../auth.dart';
import '../caja_reglas.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../permisos_entrenador.dart';
import '../tipos_pago.dart';
import '../sync.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'permisos_ui.dart';
import 'reporte_mensual_diarios.dart';
import '../app_log.dart';

/// ¿Puede este usuario editar/anular un registro de pago diario?
/// PURO. Dueño: todo. Entrenador: solo lo suyo. Sin autor conocido
/// o sin identidad propia: no (fail-closed). Terra lote-4 MEDIO: el
/// gate debe cubrir también la rama optimista (cancelar de la cola),
/// no solo los registros sincronizados; y no puede depender del
/// filtro de la lista.
bool puedeEditarRegistroDiario({
  required bool esDueno,
  required int? yo,
  required int? autor,
}) =>
    esDueno || (yo != null && autor == yo);

class PagoDiarioScreen extends StatefulWidget {
  const PagoDiarioScreen({super.key});
  @override
  State<PagoDiarioScreen> createState() => _PagoDiarioScreenState();
}

class _PagoDiarioScreenState extends State<PagoDiarioScreen> {
  String _turno = 'mañana';
  // 20×20 T3 · S05-16: turnos cuyo aviso de duplicado
  // ya salió (y se confirmó) en esta sesión.
  final Set<String> _duplicadoAvisado = {};
  int _cantidad = 1;

  /// 1.25 T68: marca visual breve tras registrar (el
  /// check que entra en la tarjeta de acción).
  bool _recienRegistrado = false;
  bool _guardando = false;

  /// 20×20 T2 · S05-24: la nota del pago diario es
  /// ocasional — su campo va plegado tras «Añadir nota»
  /// en vez de ocupar un campo permanente del registro.
  bool _notaAbierta = false;
  // 1.24 Bloque 5 (ítem 6 del panel): controlador de la barra
  // Deshacer viva — muere con su pantalla, como en Servicios.
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>?
      _ctrlDeshacer;
  bool _editandoRegistro = false;
  // P-GES-29 (1.48): el precio NUNCA nace en 200 — nace SIN
  // precio y «Registrar» queda deshabilitado hasta cargar la
  // tarifa vigente de ajustes (hoy 500). Sin tarifa legible, la
  // pantalla lo dice y no cobra con un importe inventado.
  double _precio = 0;
  bool _tarifaCargada = false;
  String? _errorTarifa;
  List<Map<String, dynamic>> _hoy = [];
  final _notaCtrl = TextEditingController();

  // v1.0.15: modo reporte
  bool _modoReporte = false;
  DateTime _fechaReporte = ahoraHabana();
  List<Map<String, dynamic>> _reporteDatos = [];
  Map<String, Map<String, double>> _reporteTurnos = {};
  List<Map<String, dynamic>> _ultimos7 = [];
  bool _cargandoReporte = false;
  // 1.36 H-B2 (136-618/623): el fallo del reporte se declara
  // y la recarga conserva lo ya pintado.
  bool _errorReporte = false;
  bool _reporteYaCargado = false;
  // 1.39 G-A-23: la lista de hoy también declara su
  // fallo (antes _cargarHoy no tenía red: la excepción
  // quedaba sin dueño y el día se pintaba en cero).
  bool _errorHoy = false;
  Timer? _timerSello;

  @override
  void dispose() {
    _timerSello?.cancel();
    // 1.24 Bloque 5: la barra Deshacer muere con su pantalla
    // (antes flotaba sobre Home hasta agotar sus 4 s).
    _ctrlDeshacer?.close();
    _notaCtrl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // v1.3.1: turno por defecto según la hora del día.
    _turno = ahoraHabana().hour >= 12 ? 'tarde' : 'mañana';
    // 20×20 T3 · S05-20: la elección de turno de HOY se
    // recuerda — al reentrar, manda lo último elegido
    // hoy sobre la derivación por hora (la derivación
    // queda para el día nuevo o sin elección previa).
    _restaurarTurnoRecordado();
    _cargarTarifaDiario();
    _cargarHoy();
  }

  Future<void> _restaurarTurnoRecordado() async {
    try {
      final fecha =
          await LocalDb.instance.getMeta('pago_diario_turno_fecha');
      if (fecha != hoyHabanaIso()) return;
      final t =
          await LocalDb.instance.getMeta('pago_diario_turno');
      if (!mounted) return;
      if (t == 'mañana' || t == 'tarde') {
        setState(() => _turno = t!);
      }
    } catch (_) {}
  }

  Future<void> _recordarTurno(String t) async {
    try {
      await LocalDb.instance
          .setMeta('pago_diario_turno', t);
      await LocalDb.instance
          .setMeta('pago_diario_turno_fecha', hoyHabanaIso());
    } catch (_) {}
  }

  /// 1.50 B3-19: la carga de la tarifa del pago diario,
  /// extraída del initState — con nombre propio y
  /// REINTENTABLE: si la lectura fallaba, la pantalla se
  /// quedaba en un «Cargando tarifa…» eterno (y enseñando
  /// «0 CUP por turno») sin ninguna salida en la pantalla.
  Future<void> _cargarTarifaDiario() async {
    try {
      final aj = await LocalDb.instance.getAjustes();
      if (!mounted) return;
      // Yunque 3 (K6-3): lector tolerante A2-D2.
      // P-GES-29: sin ajuste legible NO hay precio de reserva:
      // la tarifa queda sin cargar y Registrar deshabilitado.
      final monto = montoAjusteTolerante(aj['pago_diario']);
      setState(() {
        if (pagoDiarioListo(monto)) {
          _precio = monto!;
          _tarifaCargada = true;
          _errorTarifa = null;
        } else {
          _errorTarifa =
              'No se pudo cargar la tarifa del pago diario. '
              'Reintenta antes de registrar.';
        }
      });
    } catch (e) {
      // P-GES-29: el fallo de lectura se DICE, no se cobra a 200.
      AppLog.error('pago_diario', 'tarifa_fallo', d: '$e');
      if (mounted) {
        setState(() => _errorTarifa =
            'No se pudo cargar la tarifa del pago diario. '
            'Reintenta antes de registrar.');
      }
    }
  }

  Future<void> _cargarHoy() async {
    // (Yunque R2-X1) + 1.39 G-A-23: mismo patrón que
    // _cargarReporte — el fallo queda en bitácora y se
    // declara en la lista de hoy; antes esta lectura no
    // tenía red y la excepción quedaba sin dueño.
    try {
      // Argón lote 4 MEDIO: sin filtro, el entrenador veía los diarios
      // de todos y podía editarlos (ver _editarRegistro). El dueño ve
      // todo; el entrenador, solo lo suyo.
      // Terra lote-4: si el entrenador no tiene telegram_id, null era
      // "sin filtro" (veía TODOS). Con -1 no ve ninguno (fail-closed).
      final h = await diariosDeHoy(
          soloTelegramId: AuthService().isOwner
              ? null
              : (AuthService().telegramId ?? -1));
      if (mounted) {
        setState(() {
          _hoy = h;
          _errorHoy = false;
        });
      }
    } catch (e) {
      AppLog.error('ui', 'pago_diario_hoy_fallo', d: '$e');
      if (mounted) setState(() => _errorHoy = true);
    }
  }

  /// v1.0.15: carga los datos del reporte para la fecha seleccionada.
  Future<void> _cargarReporte() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    // 1.50 A5b-28: la generación que ESTA petición crea en
    // _cargarReporteDatos es la siguiente a la vigente al
    // entrar; el catch/finally solo tocan el estado si esa
    // generación sigue siendo la vigente — antes la petición
    // vieja apagaba el spinner (y marcaba error) de la nueva.
    final miGen = _genReporte + 1;
    try {
      await _cargarReporteDatos();
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      // 136-618: y se DECLARA en la vista del reporte.
      if (mounted && _genReporte == miGen) {
        setState(() => _errorReporte = true);
      }
    } finally {
      if (mounted && _genReporte == miGen && _cargandoReporte) {
        setState(() => _cargandoReporte = false);
      }
    }
  }

  // 1.36 H-C2 (136-617): token de petición del reporte —
  // cambios rápidos de fecha no dejan que la respuesta
  // vieja pise la vigente.
  int _genReporte = 0;


  /// 1.49 (A5b-12): el diálogo «¿Eliminar?» del diario se
  /// construía dos veces casi idéntico (registro pendiente y
  /// registro ya creado); solo cambia el texto del contenido.
  Future<bool> _confirmarEliminarDiario(String contenido) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: '¿Eliminar?',
        iconoTitulo: Icons.delete_outline_rounded,
        contenido: Text(contenido),
        acciones: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppColores.error),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Eliminar')),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _cargarReporteDatos() async {
    final gen = ++_genReporte;
    setState(() => _cargandoReporte = true);
    final iso =
        '${_fechaReporte.year.toString().padLeft(4, '0')}-'
        '${_fechaReporte.month.toString().padLeft(2, '0')}-'
        '${_fechaReporte.day.toString().padLeft(2, '0')}';
    // 1.49 (A5b-04): las tres lecturas del reporte son
    // independientes y se esperan EN PARALELO (antes en serie:
    // el reporte tardaba la suma de las tres).
    final (datos, turnos, ult7) = await (
      diariosDeFecha(iso),
      resumenDiarioPorTurno(iso),
      totalesDiariosUltimos(7),
    ).wait;
    if (mounted && gen == _genReporte) {
      setState(() {
        _reporteDatos = datos;
        _reporteTurnos = turnos;
        _ultimos7 = ult7;
        _cargandoReporte = false;
        _errorReporte = false;
        _reporteYaCargado = true;
      });
    }
  }

  Future<void> _elegirFecha() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _fechaReporte,
      firstDate: DateTime(2024),
      lastDate: ahoraHabana(),
    );
    if (picked != null) {
      setState(() => _fechaReporte = picked);
      _cargarReporte();
    }
  }

  /// Total cobrado hoy en pagos diarios.
  double get _totalHoy {
    double t = 0;
    for (final d in _hoy) {
      t += (d['total'] as num?)?.toDouble() ?? 0;
    }
    return t;
  }

  /// Guarda un pago diario. Devuelve el op_uuid para poder deshacer,
  /// o null si el usuario declinó el aviso de duplicado.
  Future<String?> _guardarOp(
      {required int cantidad, String? nota}) async {
    // Argón lote 4 MEDIO: la cabecera promete evitar duplicados pero
    // nada advertía al registrar otro lote del mismo turno/día. Se
    // avisa (no se bloquea: un segundo lote puede ser legítimo) y
    // solo se encola si el usuario confirma. Sin autor = optimista
    // propio (la cola es del propio teléfono).
    final yo = AuthService().telegramId;
    final ya = _hoy.any((r) {
      if ('${r['turno'] ?? ''}' != _turno) return false;
      final autor = LocalDb.normalizarTelegramId(r['registrado_por']);
      return autor == null || autor == yo;
    });
    // 20×20 T3 · S05-16: el aviso de duplicado sale UNA
    // vez por turno en la sesión — tras confirmar
    // «Registrar otro», los siguientes registros del
    // mismo turno ya no reabren el modal (la decisión
    // del grupo: un solo aviso).
    if (ya && mounted && !_duplicadoAvisado.contains(_turno)) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => DialogoApp(
          titulo: 'Turno ya registrado',
          iconoTitulo: Icons.warning_amber_rounded,
          contenido: Text(
              'El turno $_turno ya tiene un pago registrado hoy. '
              '¿Registrar otro pago para el mismo turno?'),
          acciones: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancelar')),
            ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColores.naranja,
                  foregroundColor: AppColores.sobreMarca,
                ),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Registrar otro')),
          ],
        ),
      );
      if (ok != true) return null;
      _duplicadoAvisado.add(_turno);
    }
    final uuid = const Uuid().v4();
    // 1.50 B3-20: la op nace RETENIDA 15 s (la misma
    // retención del cobro de mensualidad, no una copia
    // literal de su mecanismo: queueOp con retenerHastaIso
    // + el empuje programado al vencer) — el push inmediato
    // de _trasGuardar ganaba la carrera al «Deshacer» del
    // snack (4 s) si la red respondía rápido, y el pago
    // diario salía antes de poder deshacerlo.
    await LocalDb.instance.queueOp(
      opUuid: uuid,
      tipo: 'pago_diario',
      retenerHastaIso:
          isoHabana(ahoraHabana().add(const Duration(seconds: 15))),
      payload: {
        // v1.4.0 (Argón §8): fecha de negocio en hora de La Habana,
        // nunca DateTime.now() crudo en payloads.
        'fecha': hoyHabanaIso(),
        // v1.2.7: timestamp para deduplicar pagos idénticos (fix Gemini).
        'creado_en': isoHabana(ahoraHabana()),
        'turno': _turno,
        'cantidad': cantidad,
        // v1.3.1: total calculado + registrado_por para deduplicación.
        'total': cantidad * _precio,
        // Fase A 2026-10-25 (A1): la UI de diarios es solo
        // efectivo; el método va explícito para que el espejo y
        // el pendiente puedan filtrarlo (antes no viajaba y el
        // pendiente sumaba cualquier diario sin distinguir).
        'metodo': 'efectivo',
        'registrado_por': AuthService().telegramId,
        if (nota != null && nota.isNotEmpty) 'nota': nota,
      },
    );
    // Al vencer la retención, el empuje programado la
    // recoge aunque nadie vuelva a tocar la pantalla.
    SyncEngine.instance.arrancarSegundoPlanoSiToca();
    unawaited(SyncEngine.instance.programarEmpujeAlVencerRetencion());
    return uuid;
  }

  Future<void> _trasGuardar(String? uuid, int cantidad) async {
    // 1.25 T68: micro-animación de confirmación en la
    // tarjeta (además del snack y la vibración).
    if (mounted) {
      setState(() => _recienRegistrado = true);
      // 1.36 H-B2 (136-622): UN temporizador reiniciable —
      // guardados seguidos no apilan Future.delayed que
      // apaguen el sello antes de tiempo.
      _timerSello?.cancel();
      _timerSello = Timer(const Duration(milliseconds: 1400), () {
        if (mounted) setState(() => _recienRegistrado = false);
      });
    }
    // 20×20 T5 · S05-19: la recarga se ESPERA (y los dos
    // llamadores la esperan a su vez): el chequeo de
    // duplicados de _guardarOp lee _hoy, y sin este await
    // juzgaba sobre la lista de antes del guardado.
    await _cargarHoy();
    SyncEngine.instance.push();
    // v1.2.6 (Gemini): confirmación háptica al cobrar.
    vibrarConfirmacion();
    if (!mounted) return;
    // Gramática de avisos (1.23): por el helper único, que
    // reemplaza la barra anterior en vez de encolarla.
    // 1.24 Bloque 5: con controlador (patrón de Servicios) para
    // cerrarla en dispose — el Deshacer muere con su pantalla.
    // SL-X1 (G10-12): variante con cuenta atrás del helper
    // central — los segundos que quedan para deshacer se ven
    // en la propia barra; duración y acción intactas.
    _ctrlDeshacer = mostrarSnackControladoConCuentaAtrasEnMessenger(
        ScaffoldMessenger.of(context), cantidad == 1 ? '1 pago guardado' : '$cantidad pagos guardados',
        significado: SignificadoChip.exito,
        // v1.2.7 (A3): se descarta solo a los 4s, no obliga a interactuar.
        duracion: const Duration(seconds: 4),
        accion: uuid == null ? null : 'Deshacer',
        alAccion: uuid == null ? null : () => _deshacer(uuid));
  }

  /// Deshace un pago recién guardado (lo elimina de la cola si no subió).
  /// v1.2.7 (A2): si ya se subió, avisa que no se puede deshacer localmente.
  Future<void> _deshacer(String uuid) async {
    final ok = await LocalDb.instance.cancelOp(uuid);
    _cargarHoy();
    if (!mounted) return;
    mostrarSnack(
        context,
        ok
            ? 'Registro deshecho'
            : 'Ya se envió al servidor, no se puede deshacer',
        significado:
            ok ? SignificadoChip.exito : SignificadoChip.alerta,
        duracion: const Duration(seconds: 3));
  }

  /// 1.39 (G-G-02): defensa de esta pantalla con sesión
  /// del banco. El pase diario NO va atado a ningún
  /// cliente: no existe un «cliente de prueba» que lo
  /// ampare, así que la guarda gemela de la de pago.dart
  /// aquí es por sesión — aviso honesto y no se encola
  /// nada. La barrera del servidor queda detrás, como
  /// siempre.
  bool _sinPasesPorSesionBanco() {
    if (!AuthService().esSesionBanco) return false;
    mostrarSnack(
        context,
        'Cuenta de prueba: los pases diarios no se '
        'registran desde esta cuenta (no van atados a '
        'un cliente de prueba).',
        significado: SignificadoChip.alerta);
    return true;
  }

  Future<void> _guardar() async {
    if (_guardando) return;
    // P-GES-29: sin tarifa vigente cargada no se registra nada.
    if (!pagoDiarioListo(_tarifaCargada ? _precio : null)) {
      mostrarSnack(context,
          'La tarifa del pago diario aún no cargó; no se registró.',
          significado: SignificadoChip.alerta);
      return;
    }
    // 1.36 H-B2 (136-615): la guarda sube ANTES de la
    // comprobación de permiso: durante ese await el botón
    // ya está deshabilitado y un segundo toque no pasa.
    setState(() => _guardando = true);
    // 1.50 A5b-21: TODO el flujo (banco, permiso y escritura)
    // va dentro del try/catch/finally — antes la fase de
    // permiso quedaba fuera: si lanzaba, _guardando quedaba
    // en true para siempre (pantalla muerta) y la escritura
    // fallaba sin snack ni log.
    try {
      // 1.39 (G-G-02): con sesión del banco no se registra.
      if (_sinPasesPorSesionBanco()) return;
      // 1.24 Bloque 3: el pago diario cuelga de can_cobrar_pagos
      // en el servidor; sin la clave, aviso al tocar y no se
      // encola una op condenada a rebotar.
      if (!await permisoOperativoOkConRefresco(
          context,
          () => PermisosEntrenador().canCobrarPagos,
          'cobrar pagos')) {
        return;
      }
      final cantGuardada = _cantidad;
      final uuid = await _guardarOp(
        cantidad: cantGuardada,
        nota: _notaCtrl.text.trim().isEmpty
            ? null
            : _notaCtrl.text.trim(),
      );
      if (uuid == null) return;
      _notaCtrl.clear();
      setState(() => _cantidad = 1);
      await _trasGuardar(uuid, cantGuardada);
    } catch (e) {
      AppLog.error('ui', 'pago_diario_guardar_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo registrar el pago diario: inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  /// Botón rápido: registra la cantidad elegida de un
  /// toque (S05-17: la misma cantidad que el camino
  /// completo, no un 1 fijo).
  Future<void> _rapido() async {
    if (_guardando) return;
    // 1.50 A5b-14: el atajo pasa por la MISMA guarda de
    // tarifa que el camino largo — en arranque en frío,
    // antes de cargar ajustes, encolaba un pago diario a
    // 0 CUP que contaminaba totales y pendientes.
    if (!pagoDiarioListo(_tarifaCargada ? _precio : null)) {
      mostrarSnack(context,
          'La tarifa del pago diario aún no cargó; no se registró.',
          significado: SignificadoChip.alerta);
      return;
    }
    // 136-615: la guarda sube antes de la comprobación,
    // como en _guardar.
    setState(() => _guardando = true);
    // 1.50 A5b-21: como en _guardar, todo el flujo dentro de
    // try/catch/finally (permiso incluido).
    try {
      // 1.39 (G-G-02): el atajo pasa por la MISMA guarda
      // del banco que el camino largo (como ya hace con el
      // permiso, SL-4 · G10-1).
      if (_sinPasesPorSesionBanco()) return;
      // SL-4 · G10-1 🚩: el atajo pasa por la MISMA comprobación
      // de permiso que el camino largo (_guardar): sin ella, un
      // entrenador sin can_cobrar_pagos veía «1 pago guardado»
      // y la op rebotaba después en el servidor.
      if (!await permisoOperativoOkConRefresco(
          context,
          () => PermisosEntrenador().canCobrarPagos,
          'cobrar pagos')) {
        return;
      }
      // 1.23 (Delta Argón 5ª#7): el botón rápido también lleva
      // la nota escrita — antes llamaba _guardarOp SIN nota y
      // la nota del usuario se perdía en silencio en el camino
      // más usado. Se consume y se limpia igual que en _guardar.
      // 20×20 T5 · S05-17: el atajo registra LA CANTIDAD
      // ELEGIDA (_cantidad), como el camino completo — antes
      // fijaba 1 y la cantidad tecleada se ignoraba en el
      // camino más usado.
      final cantRapida = _cantidad;
      final uuid = await _guardarOp(
        cantidad: cantRapida,
        nota: _notaCtrl.text.trim().isEmpty
            ? null
            : _notaCtrl.text.trim(),
      );
      if (uuid == null) return;
      _notaCtrl.clear();
      setState(() => _cantidad = 1);
      await _trasGuardar(uuid, cantRapida);
    } catch (e) {
      AppLog.error('ui', 'pago_diario_rapido_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo registrar el pago diario: inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  /// Editar o eliminar un registro del día.
  Future<void> _editarRegistro(Map<String, dynamic> d) async {
    // Argón lote 4 MEDIO: sin guardia de reentrada, dos toques
    // abrían dos diálogos y podían encolar dos ops.
    if (_editandoRegistro) return;
    setState(() => _editandoRegistro = true);
    try {
      await _editarRegistroAhora(d);
    } finally {
      if (mounted) setState(() => _editandoRegistro = false);
    }
  }

  Future<void> _editarRegistroAhora(Map<String, dynamic> d) async {
    final id = d['id'] as int?;
    final opUuid = d['op_uuid'] as String?;
    // Terra lote-4 MEDIO: el gate va ANTES de separar la rama
    // optimista. Antes, cancelar un pendiente (id == null) llegaba
    // a cancelOp sin comprobar autoría; la lista filtrada no
    // sustituye un gate en la operación destructiva.
    final yo = AuthService().telegramId;
    final autor = LocalDb.normalizarTelegramId(d['registrado_por']);
    if (!puedeEditarRegistroDiario(
        esDueno: AuthService().isOwner, yo: yo, autor: autor)) {
      if (!mounted) return;
      mostrarSnack(context, 'Solo puedes editar tus propios registros.', significado: SignificadoChip.alerta);
      return;
    }
    // v1.3.1: si es optimista (sin id), solo permite eliminar de la cola.
    if (id == null) {
      if (opUuid == null) return;
      final ok = await _confirmarEliminarDiario(
          'Se eliminará este registro pendiente (aún no sincronizado).');
      if (ok) {
        final cancelado = await LocalDb.instance.cancelOp(opUuid);
        _cargarHoy();
        if (mounted) {
          mostrarSnack(context, cancelado
                  ? 'Registro eliminado'
                  : 'Ya se envió al servidor, espera a que sincronice');
        }
      }
      return;
    }
    // (El gate de autoría ya se aplicó arriba, antes de la rama
    // optimista; no se duplica aquí.)
    // 1.25 T117 (F1-95): el diálogo es un StatefulWidget propio
    // que posee sus controladores y enseña el total resultante
    // mientras se teclea (con el precio unitario DEL REGISTRO,
    // la misma fuente que usa el guardado). Devuelve los textos
    // ya capturados en el pop: nada se lee tras el dispose.
    final cantD = (d['cantidad'] as num?)?.toDouble() ?? 1;
    final totalD = (d['total'] as num?)?.toDouble() ?? 0;
    final unitarioD =
        (cantD > 0 && totalD > 0) ? totalD / cantD : _precio;
    // 20×20 T3 · S05-28: si la confirmación de eliminar se
    // cancela, el editor REABRE con lo tecleado — antes el
    // diálogo ya había cerrado y la cantidad/nota escritas
    // se perdían por un «no» a otra pregunta.
    var cantIni = '${d['cantidad'] ?? 1}';
    var notaIni = '${d['nota'] ?? ''}';
    late ({String accion, String cant, String nota}) res;
    while (true) {
      final r = await showDialog<
          ({String accion, String cant, String nota})>(
        context: context,
        builder: (ctx) => _DialogoEditarDiario(
          cantidadIni: cantIni,
          notaIni: notaIni,
          precioUnitario: unitarioD,
          turno: '${d['turno'] ?? ''}',
        ),
      );
      if (r == null || !mounted) return;
      res = r;
      if (res.accion != 'eliminar') break;
      final okConf = await _confirmarEliminarDiario(
          'Se eliminará este registro de pago diario.');
      if (!mounted) return;
      if (okConf) break;
      cantIni = res.cant;
      notaIni = res.nota;
    }
    final accion = res.accion;
    final cantTexto = res.cant;
    final notaTexto = res.nota;

    if (accion == 'eliminar') {
      // v1.3.1: borrado optimista local.
      // Autoauditoría 1.22 #2 (D2-05): borrado del espejo + op
      // en UNA transacción (antes dos awaits sueltos: un cierre
      // entre ambos dejaba el registro borrado localmente sin
      // que el servidor se enterara jamás).
      final connDel = await LocalDb.instance.db;
      await connDel.transaction((txn) async {
        await LocalDb.instance
            .deleteMirror('pagos_diarios', id, txn: txn);
        await LocalDb.instance.queueOp(
          opUuid: const Uuid().v4(),
          tipo: 'anular_pago_diario',
          payload: {'pago_diario_id': id},
          txn: txn,
        );
      });
      _cargarHoy();
      SyncEngine.instance.push();
      if (!mounted) return;
      mostrarSnack(context, 'Registro eliminado', significado: SignificadoChip.exito);
      return;
    }

    // Guardar edición
    final cantidad = int.tryParse(cantTexto) ?? 0;
    if (cantidad < 1) {
      if (!mounted) return;
      mostrarSnack(context, 'La cantidad debe ser al menos 1', significado: SignificadoChip.alerta);
      return;
    }
    // v1.3.1: actualización optimista local.
    // Argón Dinero #10: el total se recalcula con el precio
    // UNITARIO DEL PROPIO REGISTRO (total/cantidad guardados),
    // no con la tarifa vigente: si el precio del diario subió
    // entre el registro y la edición, editar solo la cantidad
    // revaluaba cobros viejos a precio nuevo en espejo y
    // servidor.
    // Autoauditoría 1.22 #2 (D2-05): si la fila YA NO está en
    // el espejo (anulada en otro teléfono, pull que la borró),
    // NO se edita: antes se caía al precio VIGENTE (_precio) y
    // se encolaba una edición con total recalculado a precio
    // nuevo contra un registro que este teléfono no tiene.
    // (M2-A A12) lectura, cómputo y escritura DENTRO de la
    // misma transacción: antes la fila se leía FUERA y su JSON
    // entero se reescribía dentro — un sync que aterrizaba
    // entre la lectura y la escritura pisaba el `entregado`
    // fresco con la copia vieja y el diario ya entregado
    // «resucitaba» como pendiente.
    final db = await LocalDb.instance.db;
    var editado = false;
    await db.transaction((txn) async {
      final rows = await txn.query('pagos_diarios',
          columns: ['data'], where: 'id = ?', whereArgs: [id],
          limit: 1);
      if (rows.isEmpty) return;
      final previa = Map<String, dynamic>.from(
          jsonDecode(rows.first['data'] as String) as Map);
      final cantVieja = (previa['cantidad'] as num?)?.toDouble() ?? 0;
      final totalViejo = (previa['total'] as num?)?.toDouble() ?? 0;
      var precioUnitario = _precio;
      if (cantVieja > 0 && totalViejo > 0) {
        precioUnitario = totalViejo / cantVieja;
      }
      final data = previa;
      data['cantidad'] = cantidad;
      data['total'] = cantidad * precioUnitario;
      data['nota'] = notaTexto;
      await txn.update('pagos_diarios', {'data': jsonEncode(data)},
          where: 'id = ?', whereArgs: [id]);
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'editar_pago_diario',
        payload: {
          'pago_diario_id': id,
          'cantidad': cantidad,
          'nota': notaTexto,
          // Argón lote 4 MEDIO: el espejo local ya actualizaba total
          // pero el payload no lo llevaba; si la tarifa cambió o el
          // servidor no recalcula igual, espejo y servidor divergen.
          'total': cantidad * precioUnitario,
        },
        txn: txn,
      );
      editado = true;
    });
    if (!editado) {
      if (!mounted) return;
      mostrarSnack(context,
          'Ese registro ya no está en este teléfono; no se editó',
          significado: SignificadoChip.alerta);
      _cargarHoy();
      return;
    }
    _cargarHoy();
    SyncEngine.instance.push();
    if (!mounted) return;
    mostrarSnack(context, 'Registro actualizado', significado: SignificadoChip.exito);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron(
        'Pago diario',
        acciones: [
          // v1.0.15: alternar entre registrar y reporte
          // Argón PASADA 2 MEDIO: el reporte muestra totales globales
          // y filas de todos; solo el dueño lo abre. Sin botón, el
          // modo reporte es inalcanzable (este es el único sitio que
          // pone _modoReporte en true).
          if (AuthService().isOwner)
            TextButton.icon(
              icon: Icon(
                  _modoReporte ? Icons.edit_rounded : Icons.bar_chart_rounded),
              label: Text(_modoReporte ? 'Registrar' : 'Reporte'),
              onPressed: () {
                setState(() => _modoReporte = !_modoReporte);
                if (_modoReporte) _cargarReporte();
              },
            ),
        ],
      ),
      body: Column(
        children: [
          // UI136-02: sin SyncBanner propio — el estado de sync
          // se dice una sola vez, en el marco (Regla 6).
          Expanded(
            // 1.36 H-B2 (136-622): el cambio de modo cruza,
            // no salta.
            child: AnimatedSwitcher(
              duration: AppMovimiento.resuelta(
                  context, AppMovimiento.media),
              child: KeyedSubtree(
                key: ValueKey(_modoReporte),
                child: _modoReporte
                    ? _vistaReporte()
                    : _vistaRegistro(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 1.36 H-B2 (136-623): edición directa de la cantidad
  /// del stepper (teclear en vez de pulsar + N veces).
  Future<void> _editarCantidadDirecta() async {
    // 1.49 (A5b-22): el diálogo es un StatefulWidget DUEÑO de
    // su controlador (patrón de la casa, como
    // _DialogoEditarDiario): antes el controlador se creaba
    // aquí y se disponía nada más resolver el showDialog, con
    // la animación de salida aún reconstruyendo el campo
    // («usado tras dispose»). El comportamiento visible es el
    // mismo: mismo título, campo y resultado.
    final n = await showDialog<int>(
      context: context,
      builder: (ctx) =>
          _DialogoCantidadDirecta(inicial: '$_cantidad'),
    );
    if (n != null && n >= 1 && mounted) {
      setState(() => _cantidad = n);
    }
  }

  /// v1.0.15: vista de registro (la original).
  Widget _vistaRegistro() {
    return ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: [
                // 1.25 T117 (F1-98 + F1-92): la tarifa abre la
                // vista DENTRO de su tarjeta (antes era una
                // línea huérfana sin encabezado) y el método va
                // a la vista: el pago diario entra SIEMPRE en
                // efectivo y eso no se decía en ningún sitio.
                Tarjeta(
                  child: Row(
                    children: [
                      const Icon(Icons.bolt_rounded,
                          color: AppColores.naranja),
                      const SizedBox(width: AppEspacio.sm),
                      Expanded(
                        child: Text(
                          // 1.50 B3-19: sin tarifa cargada la
                          // cabecera no enseña «0 CUP por
                          // turno» como si fuera el precio:
                          // dice que está cargando o que falló.
                          _tarifaCargada
                              ? 'Pago diario · '
                                  '${fmtMonto(_precio)} CUP por turno'
                              : _errorTarifa != null
                                  ? 'Pago diario · sin tarifa cargada'
                                  : 'Pago diario · cargando tarifa…',
                          style: AppTexto.cuerpo,
                        ),
                      ),
                      // 1.50 B3-19: el reintento de la tarifa,
                      // en la propia cabecera que la anuncia.
                      // 20×20 T3 · S05-22: con RÓTULO, no un
                      // icono suelto — la salida del error
                      // de tarifa se lee, no se adivina.
                      if (_errorTarifa != null)
                        TextButton.icon(
                          icon: const Icon(Icons.refresh_rounded,
                              size: 18),
                          label: const Text('Reintentar'),
                          onPressed: _cargarTarifaDiario,
                        ),
                      const ChipEstado.semantico(
                        texto: 'Efectivo',
                        significado: SignificadoChip.neutral,
                        icono: Icons.payments_rounded,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                // 1.25 T68: UNA sola tarjeta de acción —
                // turno segmentado, contador grande, nota
                // y el botón con el total (T23) viven
                // juntos; nada del registro queda suelto.
                Tarjeta(
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.stretch,
                    children: [
                      const Text('Turno',
                          style: AppTexto.etiqueta),
                      const SizedBox(height: AppEspacio.sm),
                      SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(
                              value: 'mañana',
                              icon: Icon(Icons.wb_sunny_rounded,
                                  size: 18),
                              label: Text('Mañana')),
                          ButtonSegment(
                              value: 'tarde',
                              icon: Icon(Icons.wb_twilight_rounded,
                                  size: 18),
                              label: Text('Tarde')),
                        ],
                        selected: {_turno},
                        onSelectionChanged: (sel) {
                          setState(() => _turno = sel.first);
                          // S05-20: la elección se recuerda.
                          _recordarTurno(sel.first);
                        },
                        showSelectedIcon: false,
                      ),
                      const SizedBox(height: AppEspacio.md),
                      const Text('Cantidad',
                          style: AppTexto.etiqueta),
                      Row(
                        mainAxisAlignment:
                            MainAxisAlignment.center,
                        children: [
                          IconButton(
                            iconSize: 34,
                            icon: const Icon(Icons
                                .remove_circle_outline_rounded),
                            onPressed: _cantidad > 1
                                ? () =>
                                    setState(() => _cantidad--)
                                : null,
                          ),
                          // 1.36 H-B2 (136-623): tocar la
                          // cifra la edita directamente.
                          SizedBox(
                            width: 72,
                            child: InkWell(
                              onTap: _editarCantidadDirecta,
                              child: Text('$_cantidad',
                                  textAlign: TextAlign.center,
                                  style: AppTexto.displayPequeno),
                            ),
                          ),
                          IconButton(
                            iconSize: 34,
                            icon: const Icon(
                                Icons.add_circle_rounded),
                            color: AppColores.naranja,
                            onPressed: () =>
                                setState(() => _cantidad++),
                          ),
                        ],
                      ),
                      // S05-24: plegada hasta que se pide.
                      if (_notaAbierta)
                        CampoTexto(
                          controller: _notaCtrl,
                          etiqueta: 'Nota (opcional)',
                          hint: 'Ej: grupo de 3',
                          icono: Icons.note_rounded,
                        )
                      else
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            icon: const Icon(Icons.note_add_rounded,
                                size: 18),
                            label: const Text('Añadir nota'),
                            onPressed: () =>
                                setState(() => _notaAbierta = true),
                          ),
                        ),
                      const SizedBox(height: AppEspacio.md),
                      // 1.25 T23: UN solo botón principal,
                      // con la cantidad y el total DENTRO
                      // de su rótulo.
                      if (_errorTarifa != null)
                        Padding(
                          padding: const EdgeInsets.only(
                              bottom: AppEspacio.sm),
                          child: Text(_errorTarifa!,
                              style: AppTexto.metadato.copyWith(
                                  color: AppColores.errorTexto(
                                      context))),
                        ),
                      BotonPrimario(
                        // 20×20 T3 · S05-22: con la tarifa en
                        // ERROR el rótulo lo dice («Sin
                        // tarifa») — «Cargando tarifa…» es
                        // solo para la carga en curso.
                        texto: _tarifaCargada
                            ? 'Registrar $_cantidad · ${fmtMonto(_precio * _cantidad)} CUP'
                            : _errorTarifa != null
                                ? 'Sin tarifa cargada'
                                : 'Cargando tarifa…',
                        icono: Icons.flash_on_rounded,
                        // P-GES-29: deshabilitado hasta que la
                        // tarifa vigente esté cargada.
                        onPressed: (_guardando || !_tarifaCargada)
                            ? null
                            : _guardar,
                      ),
                      if (_cantidad > 1)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            // 1.50 A5b-14: sin tarifa cargada,
                            // el atajo también queda apagado.
                            onPressed: (_guardando || !_tarifaCargada)
                                ? null
                                : _rapido,
                            // SL-4 · G10-10: el rótulo dice su
                            // hecho («Registrar 1 día»); «Cobro
                            // parcial» queda solo para saldar
                            // parte de un fiado.
                            // 20×20 T3 · S05-26: «Registrar
                            // SOLO 1 día» — el «solo» lo
                            // separa del registro completo
                            // del botón principal.
                            child: const Text('Registrar solo 1 día'),
                          ),
                        ),
                      // 1.25 T68: el check de confirmación
                      // entra y sale dentro de la tarjeta.
                      AnimatedSwitcher(
                        // UI136-07: por la guarda de «Reducir
                        // movimiento».
                        duration: AppMovimiento.resuelta(
                            context, AppMovimiento.larga),
                        child: _recienRegistrado
                            ? Padding(
                                key: const ValueKey('ok'),
                                padding: const EdgeInsets.only(
                                    top: AppEspacio.sm),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.check_circle_rounded,
                                        size: 18,
                                        color: AppColores.exito),
                                    const SizedBox(
                                        width: AppEspacio.xs),
                                    Text('Registrado',
                                        style: AppTexto.secundario
                                            .copyWith(
                                                color:
                                                    AppColores.exito,
                                                fontWeight:
                                                    FontWeight.w700)),
                                  ],
                                ),
                              )
                            : const SizedBox.shrink(
                                key: ValueKey('vacio')),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                const Divider(),
                Row(
                  mainAxisAlignment:
                      MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Registrados hoy:',
                        style: AppTexto.subtitulo),
                    Text('${fmtMonto(_totalHoy)} CUP',
                        style: AppTexto.subtitulo.copyWith(
                            color: AppColores.naranja)),
                  ],
                ),
                const SizedBox(height: 8),
                // 1.39 G-A-23: con la lectura de hoy fallida
                // se pinta el error con reintento, no el
                // vacío «Nada registrado hoy» sobre un fallo.
                if (_errorHoy)
                  EstadoError(
                    titulo: 'No se pudieron cargar los de hoy',
                    onReintentar: _cargarHoy,
                  ),
                // F1-94: vacío con el componente común y su
                // acción siguiente, no un texto suelto.
                if (!_errorHoy && _hoy.isEmpty)
                  const EstadoVacio(
                    icono: Icons.bolt_rounded,
                    titulo: 'Nada registrado hoy todavía',
                    subtitulo:
                        'Registra el primer pago diario con el '
                        'botón de arriba.',
                  ),
                if (!_errorHoy)
                for (final d in _hoy)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                    child: Tarjeta(
                      padding: EdgeInsets.zero,
                      child: ListTile(
                        dense: true,
                        leading: ChipEstado.libre(
                          texto: d['turno'] == 'mañana'
                              ? 'Mañana'
                              : 'Tarde',
                          color: AppColores.naranja,
                        ),
                        title: Text(
                            '${d['cantidad']} pago${d['cantidad'] == 1 ? '' : 's'} — ${fmtMonto(d['total'])} CUP'),
                        // 136-618: el join filtra los vacíos
                        // (antes salía « · » colgando).
                        subtitle: Text([
                          if ((d['nota'] as String?)
                                  ?.isNotEmpty ==
                              true)
                            '${d['nota']}',
                          '${d['registrado_por_nombre'] ?? ''}',
                        ].where((t) => t.isNotEmpty).join(' · ')),
                        // 1.36 H-B2 (136-623): el registro
                        // aún sin id se dice «Pendiente» y
                        // lleva su acción de eliminar (el
                        // editor de un sin-id solo ofrece
                        // eliminar de la cola).
                        trailing: d['id'] == null
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const ChipEstado.semantico(
                                    texto: 'Pendiente',
                                    significado:
                                        SignificadoChip.alerta,
                                    icono: Icons.schedule_rounded,
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 20),
                                    tooltip: 'Eliminar pendiente',
                                    onPressed: () =>
                                        _editarRegistro(d),
                                  ),
                                ],
                              )
                            : const Icon(Icons.edit_rounded,
                                size: 20),
                        onTap: () => _editarRegistro(d),
                      ),
                    ),
                  ),
              ],
            );
  }

  /// v1.0.15: vista de reporte por fecha y turno.
  Widget _vistaReporte() {
    final man = _reporteTurnos['mañana'];
    final tar = _reporteTurnos['tarde'];
    final cantMan = (man?['cantidad'] ?? 0).toInt();
    final totMan = man?['total'] ?? 0;
    final cantTar = (tar?['cantidad'] ?? 0).toInt();
    final totTar = tar?['total'] ?? 0;
    final total = totMan + totTar;

    // Comparativa: ayer y promedio 7 días
    double ayerTotal = 0;
    double prom7 = 0;
    if (_ultimos7.length >= 2) {
      ayerTotal =
          (_ultimos7[_ultimos7.length - 2]['total'] as num)
              .toDouble();
    }
    if (_ultimos7.isNotEmpty) {
      double suma = 0;
      for (final d in _ultimos7) {
        suma += (d['total'] as num).toDouble();
      }
      prom7 = suma / _ultimos7.length;
    }

    // 1.36 H-B2 (136-618): fallo sin datos → error con
    // reintento, no un reporte vacío fingido.
    if (!_cargandoReporte && _errorReporte && !_reporteYaCargado) {
      return EstadoError(
        titulo: 'No se pudo cargar el reporte',
        onReintentar: _cargarReporte,
      );
    }
    // 1.36 H-B2 (136-623): la recarga conserva la lista y
    // enseña una franja de progreso; el EstadoCargando a
    // pantalla completa solo es la PRIMERA carga.
    if (_cargandoReporte && !_reporteYaCargado) {
      return const EstadoCargando(texto: 'Cargando pago diario…');
    }
    return ListView(
            padding: const EdgeInsets.all(AppEspacio.lg),
            children: [
              if (_cargandoReporte)
                const Padding(
                  padding: EdgeInsets.only(bottom: AppEspacio.sm),
                  child: LinearProgressIndicator(),
                ),
              // v1.3.2: acceso al resumen mensual.
              Padding(
                padding:
                    const EdgeInsets.only(bottom: AppEspacio.md),
                child: OutlinedButton.icon(
                  icon: const Icon(
                      Icons.calendar_month_rounded),
                  label: const Text(
                      'Ver resumen mensual'),
                  onPressed: () =>
                      Navigator.push(
                    context,
                    RutaIron(
                      builder: (_) =>
                          const ReporteMensualDiariosScreen(),
                    ),
                  ),
                ),
              ),
              // Selector de fecha
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left_rounded),
                    // 1.36 H-C2 (136-617): el selector de
                    // fecha nace en 2024 (firstDate): el
                    // chevron no retrocede más allá.
                    onPressed: _fechaReporte
                                .toIso8601String()
                                .substring(0, 10) ==
                            '2024-01-01'
                        ? null
                        : () {
                            setState(() {
                              _fechaReporte = _fechaReporte.subtract(
                                  const Duration(days: 1));
                            });
                            _cargarReporte();
                          },
                  ),
                  Expanded(
                    child: InkWell(
                      onTap: _elegirFecha,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            vertical: AppEspacio.md),
                        decoration: BoxDecoration(
                          border: Border.all(
                              color: AppColores.borde(context)),
                          borderRadius:
                              BorderRadius.circular(AppRadio.md),
                        ),
                        child: Text(
                          fmtFecha(_fechaReporte.toIso8601String().substring(0, 10)),
                          textAlign: TextAlign.center,
                          style: AppTexto.titulo,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right_rounded),
                    onPressed: _fechaReporte
                            .toIso8601String()
                            .substring(0, 10) ==
                        hoyHabanaIso()
                        ? null
                        : () {
                            setState(() {
                              _fechaReporte =
                                  _fechaReporte.add(
                                      const Duration(days: 1));
                            });
                            _cargarReporte();
                          },
                  ),
                ],
              ),
              const SizedBox(height: 16),
              // 1.48 (F2A-17): el cero se pinta o se oculta
              // con UN criterio — la tarjeta «Total 0 CUP»
              // no vive junto a bloques que sí se ocultan en
              // cero: sin pagos en el día, no hay tarjeta de
              // total (031).
              if (cantMan + cantTar > 0) ...[
                // Total del día
                Tarjeta(
                  color: AppColores.naranja,
                  child: Column(
                    children: [
                      Text(
                        '${fmtMonto(total)} CUP',
                        style: AppTexto.metrica.copyWith(
                            color: Colors.white),
                      ),
                      Text(
                        '${cantMan + cantTar} pagos en el día',
                        style: const TextStyle(
                            color: Colors.white70),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              // Desglose por turno. SL-4 · G10-8 (regla de
              // Jc: lo que está en cero no se pinta): la
              // tarjeta de un turno sin cobros no aparece.
              // 20×20 T2 · S05-33: con UN solo turno, su
              // tarjeta repetía el monto y el conteo de la
              // tarjeta Total de arriba: el desglose solo
              // nace cuando hay dos turnos que comparar.
              if (cantMan > 0 && cantTar > 0) ...[
                Row(
                  children: [
                    if (cantMan > 0)
                      Expanded(
                          child: _tarjetaTurno('Mañana',
                              cantMan, totMan)),
                    if (cantMan > 0 && cantTar > 0)
                      const SizedBox(width: 8),
                    if (cantTar > 0)
                      Expanded(
                          child: _tarjetaTurno(
                              'Tarde', cantTar, totTar)),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              // Comparativas
              if (ayerTotal > 0 || prom7 > 0)
                Tarjeta(
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,
                    children: [
                      // 136-618: la comparativa es de HOY
                      // (ayer/promedio se calculan contra
                      // hoy); si se mira otro día, se dice.
                      Text(
                          _fechaReporte
                                      .toIso8601String()
                                      .substring(0, 10) ==
                                  hoyHabanaIso()
                              ? 'Comparativa'
                              : 'Comparativa (de hoy)',
                          style: AppTexto.subtitulo),
                      const SizedBox(height: 4),
                      if (ayerTotal > 0)
                        Text(
                            'Ayer: ${fmtMonto(ayerTotal)} CUP'),
                      if (prom7 > 0)
                        Text(
                            'Promedio 7 días: ${fmtMonto(prom7)} CUP/día'),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              // Mini-gráfico 7 días
              if (_ultimos7.isNotEmpty) ...[
                const Text('Últimos 7 días',
                    style: AppTexto.subtitulo),
                const SizedBox(height: 8),
                Container(
                  height: 100,
                  padding: const EdgeInsets.all(AppEspacio.sm),
                  decoration: BoxDecoration(
                    color: AppColores.superficie(context),
                    border: Border.all(
                        color: AppColores.bordeTarjeta(context)),
                    borderRadius: BorderRadius.circular(AppRadio.md),
                  ),
                  child: Row(
                    crossAxisAlignment:
                        CrossAxisAlignment.end,
                    mainAxisAlignment:
                        MainAxisAlignment.spaceAround,
                    children: _ultimos7.map((d) {
                      final m =
                          (d['total'] as num).toDouble();
                      final maxM = _ultimos7
                          .map((e) =>
                              (e['total'] as num).toDouble())
                          .reduce(
                              (a, b) => a > b ? a : b);
                      // 136-618: un día en cero NO pinta
                      // barra (altura 0, no el mínimo falso
                      // de 4) y la barra dice su día y monto.
                      final h = m <= 0
                          ? 0.0
                          : (maxM > 0
                              ? (m / maxM * 60).clamp(4.0, 60.0)
                              : 4.0);
                      return Tooltip(
                        message:
                            '${d['fecha']}: ${fmtMonto(m)} CUP',
                        child: Semantics(
                          label:
                              '${d['fecha']}: ${fmtMonto(m)} CUP',
                          child: Column(
                        mainAxisAlignment:
                            MainAxisAlignment.end,
                        children: [
                          Container(
                            width: 24,
                            height: h,
                            decoration: BoxDecoration(
                              color: AppColores.naranja,
                              borderRadius:
                                  BorderRadius.circular(4),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            (d['fecha'] as String)
                                .substring(8, 10),
                            style:
                                AppTexto.minuscula,
                          ),
                        ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              // Detalle de registros
              const Text('Registros del día',
                  style: AppTexto.subtitulo),
              const SizedBox(height: 8),
              if (_reporteDatos.isEmpty)
                const EstadoVacio(
                  icono: Icons.calendar_month_rounded,
                  titulo: 'Sin registros este día',
                  subtitulo: 'Prueba con otro día del calendario.',
                ),
              for (final d in _reporteDatos)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                  child: Tarjeta(
                    padding: EdgeInsets.zero,
                    child: ListTile(
                      dense: true,
                      leading: ChipEstado.libre(
                        texto: d['turno'] == 'mañana'
                            ? 'Mañana'
                            : 'Tarde',
                        color: AppColores.naranja,
                      ),
                    title: Text(
                        '${d['cantidad']} pago${d['cantidad'] == 1 ? '' : 's'} — ${fmtMonto(d['total'])} CUP'),
                    subtitle: Text([
                      if ((d['nota'] as String?)
                              ?.isNotEmpty ==
                          true)
                        '${d['nota']}',
                      '${d['registrado_por_nombre'] ?? ''}',
                      if ((d['creado'] as String?)
                              ?.isNotEmpty ==
                          true)
                        (d['creado'] as String).length >= 16 ? (d['creado'] as String).substring(11, 16) : '',
                    ]
                        .where((s) => s.isNotEmpty)
                        .join(' · ')),
                    // 1.25 T117 (F1-98): estas filas tienen la
                    // misma cara que las editables de
                    // «Registrados hoy» pero aquí no se editan:
                    // se dice, no se adivina tocándolas.
                    trailing: Text('solo lectura',
                        style: AppTexto.minuscula.copyWith(
                            color:
                                AppColores.textoSecundario(context))),
                    ),
                  ),
                ),
            ],
          );
  }

  Widget _tarjetaTurno(String titulo, int cantidad, double total) {
    return Tarjeta(
      padding: const EdgeInsets.all(AppEspacio.md),
      child: Column(
        children: [
          Text(titulo,
              style: AppTexto.cuerpo),
          const SizedBox(height: 4),
          Text(fmtMonto(total),
              style: AppTexto.titulo.copyWith(color: AppColores.naranja)),
          Text('$cantidad pagos',
              style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context))),
        ],
      ),
    );
  }
}

/// 1.25 T117 (F1-95): diálogo de edición del pago diario como
/// StatefulWidget propio: posee y dispone sus controladores
/// (patrón de la casa) y enseña el total resultante MIENTRAS se
/// teclea la cantidad — antes se editaba dinero a ciegas, con
/// solo «Cantidad» y «Nota». Muestra también el turno y el
/// precio por pago DEL REGISTRO (no la tarifa vigente).
/// Devuelve los textos ya capturados al hacer pop.

/// 1.49 (A5b-22): diálogo de edición directa de la cantidad,
/// dueño de su controlador (lo dispone en dispose(), tras la
/// animación de salida, no al resolver el showDialog).
class _DialogoCantidadDirecta extends StatefulWidget {
  const _DialogoCantidadDirecta({required this.inicial});

  final String inicial;

  @override
  State<_DialogoCantidadDirecta> createState() =>
      _DialogoCantidadDirectaState();
}

class _DialogoCantidadDirectaState
    extends State<_DialogoCantidadDirecta> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.inicial);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Cantidad de pagos',
      contenido: CampoTexto(
        controller: _ctrl,
        etiqueta: 'Cantidad',
        teclado: TextInputType.number,
      ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        ElevatedButton(
            onPressed: () => Navigator.pop(
                context, int.tryParse(_ctrl.text.trim())),
            child: const Text('Fijar')),
      ],
    );
  }
}

class _DialogoEditarDiario extends StatefulWidget {
  final String cantidadIni;
  final String notaIni;
  final double precioUnitario;
  final String turno;

  const _DialogoEditarDiario({
    required this.cantidadIni,
    required this.notaIni,
    required this.precioUnitario,
    required this.turno,
  });

  @override
  State<_DialogoEditarDiario> createState() =>
      _DialogoEditarDiarioState();
}

class _DialogoEditarDiarioState extends State<_DialogoEditarDiario> {
  late final TextEditingController _cantCtrl;
  late final TextEditingController _notaCtrl;

  @override
  void initState() {
    super.initState();
    _cantCtrl = TextEditingController(text: widget.cantidadIni);
    _notaCtrl = TextEditingController(text: widget.notaIni);
  }

  @override
  void dispose() {
    _cantCtrl.dispose();
    _notaCtrl.dispose();
    super.dispose();
  }

  ({String accion, String cant, String nota}) _salida(String accion) =>
      (accion: accion, cant: _cantCtrl.text.trim(), nota: _notaCtrl.text.trim());

  @override
  Widget build(BuildContext context) {
    final n = int.tryParse(_cantCtrl.text.trim()) ?? 0;
    return DialogoApp(
      titulo: 'Editar pago diario',
      iconoTitulo: Icons.edit_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.turno.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                  'Turno: ${widget.turno == 'mañana' ? 'Mañana' : 'Tarde'}',
                  style: AppTexto.secundario),
            ),
          // 1.36 H-B2 (136-618/623): campos del kit y
          // validación EN LÍNEA: cantidad inválida se dice
          // bajo el campo y «Guardar» queda deshabilitado.
          CampoTexto(
            controller: _cantCtrl,
            etiqueta: 'Cantidad',
            teclado: TextInputType.number,
            errorText: n <= 0
                ? 'Escribe una cantidad mayor que cero.'
                : null,
            onChanged: (_) => setState(() {}),
          ),
          CampoTexto(
            controller: _notaCtrl,
            etiqueta: 'Nota',
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Precio por pago: ${fmtMonto(widget.precioUnitario)} CUP'
              ' · Nuevo total: ${fmtMonto(widget.precioUnitario * n)} CUP',
              style: AppTexto.cuerpo,
            ),
          ),
        ],
      ),
      acciones: [
        TextButton(
          onPressed: () =>
              Navigator.pop(context, _salida('eliminar')),
          child: const Text('Eliminar',
              style: TextStyle(color: AppColores.error)),
        ),
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        ElevatedButton(
            onPressed: n <= 0
                ? null
                : () => Navigator.pop(context, _salida('guardar')),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColores.naranja,
              foregroundColor: AppColores.sobreMarca,
            ),
            child: const Text('Guardar')),
      ],
    );
  }
}
