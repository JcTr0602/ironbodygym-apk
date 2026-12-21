/// Pantallas C del Panel (1.11.0): C1, C2, C3.
///
/// - C1: la pantalla de arqueo de entrega por delta se retiró
///   en la Oleada 2 (Fase 1): la puerta única es la hoja
///   «Liquidar Arqueo» del Pilar 4 con modo «Entrega
///   anticipada C1». De C1 queda aquí solo la función de
///   datos completarPendientesArqueoC1 (con su test).
/// - C2: nómina pre-calculada, SOLO LECTURA, con la definición única
///   de NominaCalc (150 por cliente que pagó el mes, dueño ×300, sin
///   comisiones salvo dosis). Aviso de vista previa + fecha/hora.
/// - C3: lista de adelantos (vista; la lógica es la de 1.8.0 y el
///   registro nuevo vive en la pantalla de Nómina, no se duplica).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../auth.dart';
import '../bloque2_resto.dart';
import '../caja_reglas.dart';
import '../invitados.dart' as invitados_svc;
import '../localdb.dart';
import '../negocio.dart';
import '../nomina_calc.dart';
import '../nomina_foto.dart';
import '../plus_reportes.dart';
import '../tiempo.dart';
import '../tipos_pago.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'mi_nomina.dart' show BarraComposicionNomina;
import 'diseno.dart';
import 'nomina.dart';
import '../errores_sync.dart';
import '../app_log.dart';

// ---------------------------------------------------------------------------
// C1
// ---------------------------------------------------------------------------

/// Completa cada tarjeta de la lista C1 con su pendiente CUP
/// del delta (pendienteDeltaC1) y su pendiente USD CANÓNICO
/// (pendienteEntregaUsd: espejo + cola + arrastre).
///
/// Autoauditoría 1.22 #1 (2026-11-03): la pieza 2 (T-03)
/// añadía a la lista a los entrenadores con pendiente solo en
/// cola con la entrada en ceros, y el `usd` de la tarjeta nunca
/// se recalculaba (el de la lista base sale de pendienteArqueo,
/// que NO mira la cola). Si lo único pendiente era una venta
/// USD aún en cola, la tarjeta decía «Pendiente: 0 CUP» y el
/// botón Liquidar caía en «Ya no hay pendiente que liquidar»:
/// el callejón sin salida que T-03 quería cerrar. El subtítulo
/// y el aviso de solo-USD leen `e['usd']`: tiene que ser el
/// canónico, para todas las entradas.
Future<void> completarPendientesArqueoC1(
    List<Map<String, dynamic>> lista) async {
  for (final e in lista) {
    final tid = LocalDb.normalizarTelegramId(e['telegram_id']);
    // DIN2-3-16 (1.49): lectura tolerante del cup de la
    // entrada sin tid — el cast duro `as double` lanzaría
    // si una fuente futura metiera un int.
    e['pendiente_c1'] = tid != null
        ? await pendienteDeltaC1(tid)
        : (e['cup'] as num?)?.toDouble() ?? 0;
    if (tid != null) {
      e['usd'] = await pendienteEntregaUsd(tid);
    }
  }
}

/// Oleada 2 (Fase 1, desviación 1): la PANTALLA C1
/// (ArqueoEntregaScreen y su diálogo de liquidar) se retiró:
/// la puerta única de liquidación vive en la hoja «Liquidar
/// Arqueo» del Pilar 4, con selector de modo cierre / entrega
/// anticipada C1 ejecutando la misma registrarEntregaEfectivo.
/// Queda arriba completarPendientesArqueoC1, función de datos
/// con su test vivo (turnos_122 T-03).

// ---------------------------------------------------------------------------
// C2
// ---------------------------------------------------------------------------

class NominaPrecalculadaScreen extends StatefulWidget {
  const NominaPrecalculadaScreen({super.key});
  @override
  State<NominaPrecalculadaScreen> createState() =>
      _NominaPrecalculadaScreenState();
}

class _NominaPrecalculadaScreenState extends State<NominaPrecalculadaScreen> {
  bool _cargando = true;
  // (136-802) triestado de carga.
  String? _errorCarga;
  // 1.50 (A5d-32): la lista usuarios_apk no se pudo decodificar
  // y la nómina sale del respaldo de cobradores del mes: puede
  // faltar un entrenador sin cobros este mes y la pantalla lo
  // DICE (antes, catch mudo y desaparición silenciosa).
  bool _rosterDegradado = false;
  String _mes = '';
  String _calculadoEn = '';

  /// 136-38 (reconciliación): la marca «calculado:» pintaba el
  /// ISO crudo en pantalla; se pinta fecha y hora legibles.
  /// Yunque 1.36 (C6-06): si la marca no se reconoce, tampoco
  /// vuelve el ISO: se pinta una marca neutra.
  String _calculadoEnLegible() {
    final c = parseFecha(_calculadoEn);
    if (c == null) return '—';
    final hh = c.hour.toString().padLeft(2, '0');
    final mm = c.minute.toString().padLeft(2, '0');
    return '${fmtFecha(_calculadoEn)} $hh:$mm';
  }
  List<Map<String, dynamic>> _porEntrenador = [];
  // P2#10: base GLOBAL (no por quién cobró): la misma para cada
  // entrenador, igual que en la pantalla de Nómina.
  int _pagaronGlobal = 0;
  double _tarifa = 0;
  double _baseGlobal = 0;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    // Lote 3 (BLOQUEANTE): solo el dueño puede abrir esta pantalla.
    if (!AuthService().isOwner) return;
    final mes = mesHabanaActual();
    try {
      // 1.23 AT-08 (auditoría total de Argón): TODOS los
      // componentes salen de la FOTO compartida del mes
      // (fotoNominaMes, la misma que consume la pantalla de
      // Nómina): tarifa, comisiones por dosis acumuladas por
      // clave con TODOS sus telegram_id, y el libro de
      // adelantos con las fotos de los meses liquidados ya
      // aplicadas (aplicarFotosLibro). Esta pantalla armaba el
      // libro por su cuenta — sin fotos de liquidación y con
      // una sola id por entrenador — y divergía de Nómina en
      // cuanto cambiaba la tarifa tras liquidar un mes.
      final foto = await fotoNominaMes(mes);
      // P2#10: base GLOBAL, no agrupada por quién cobró. Es la
      // misma definición que la pantalla de Nómina: clientes
      // únicos que pagaron el mes (NominaCalc, ya excluye Casa y
      // el vencido-dentro-del-mes) × tarifa configurable. La
      // foto no incluye el conteo por diseño: se lee de la
      // definición única, como hace la pantalla.
      final pagaron =
          await NominaCalc.clientesQuePagaronElMes(mes);
      final tarifa = foto.tarifa.toDouble();
      final baseGlobal = pagaron * tarifa;
      // Bonos por el MISMO camino que la pantalla (con la
      // migración legada de prefs aplicada).
      final bonos = await leerBonosMesConMigracion(mes);
      // Entrenadores desde usuarios_apk (rol != admin); si el meta
      // falta, respaldo con los cobradores del mes sin el dueño.
      final personas = <Map<String, dynamic>>[];
      var rosterDegradado = false;
      try {
        final raw = await LocalDb.instance.getMeta('usuarios_apk');
        if (raw != null && raw.isNotEmpty) {
          for (final u in jsonDecode(raw) as List) {
            final m = Map<String, dynamic>.from(u as Map);
            if ('${m['rol'] ?? 'entrenador'}' == 'admin') continue;
            final username = '${m['username'] ?? ''}'.toLowerCase();
            if (username.isEmpty) continue;
            personas.add({
              'username': username,
              'id': '${m['id'] ?? ''}',
              'tid': LocalDb.normalizarTelegramId(m['telegram_id']),
              'nombre': '${m['nombre'] ?? m['username'] ?? ''}',
            });
          }
        }
      } catch (e) {
        // A5d-32: el respaldo se CONSERVA y la pantalla no se
        // bloquea, pero el fallo queda en bitácora y se avisa
        // en pantalla (la nómina puede venir incompleta).
        AppLog.error('panel_caja', 'usuarios_apk_ilegible',
            d: '$e');
        rosterDegradado = true;
      }
      // 20×20 T3 · S06-79: el respaldo por cobradores
      // también es roster DEGRADADO aunque no haya
      // excepción — si el meta falta o vino vacío, la
      // lista sale de los cobros del mes y la nómina
      // puede venir incompleta igual: se marca también.
      if (personas.isEmpty) {
        rosterDegradado = true;
        final yo = AuthService().telegramId;
        final nombres = <int, String>{};
        for (final p in await LocalDb.instance.pagosDelMes(mes)) {
          final tid =
              LocalDb.normalizarTelegramId(p['telegram_user_id']);
          if (tid == null || tid == yo) continue;
          nombres[tid] ??= '${p['registrado_por'] ?? ''}';
        }
        for (final e in nombres.entries) {
          personas.add({
            'username': '',
            'id': '',
            'tid': e.key,
            'nombre': e.value.isEmpty ? 'Entrenador' : e.value,
          });
        }
      }
      final filas = <Map<String, dynamic>>[];
      for (final persona in personas) {
        final username = persona['username'] as String;
        final tid = persona['tid'] as int?;
        // 1.23 AT-08: bono, comisión y libro salen de la FOTO
        // compartida, por la CLAVE canónica de la persona (la
        // clave resuelve por username y, en el respaldo sin
        // username, por nombre — mismo criterio que la foto y
        // que la pantalla de Nómina al repartir los bonos).
        // La comisión de la foto acumula TODOS los telegram_id
        // de la clave y el libro ya trae aplicarFotosLibro:
        // un mes liquidado manda por su foto, no por la tarifa
        // viva. Sin clave (persona del respaldo por cobros que
        // no resuelve), los componentes quedan en 0 como
        // degradación visible, no con un libro paralelo.
        final claveFoto =
            NominaCalc.claveEntrenador(username) ??
                NominaCalc.claveEntrenador(
                    '${persona['nombre'] ?? ''}');
        final bono = claveFoto == null
            ? NominaCalc.bonoSoloAmbos(bonos)
            : NominaCalc.bonosPara(bonos, claveFoto);
        final comision = claveFoto == null
            ? 0.0
            : (foto.comisionDosis[claveFoto]?.total ?? 0.0);
        final libroFoto =
            claveFoto == null ? null : foto.libroMes[claveFoto];
        final adelantosMes = libroFoto?.adelantos ?? 0.0;
        final deudaEntrante = libroFoto?.deudaEntrante ?? 0.0;
        final neto = NominaCalc.totalVivo(
          base: baseGlobal,
          bono: bono,
          comision: comision,
          adelantos: adelantosMes,
          deudaEntrante: deudaEntrante,
        );
        filas.add({
          'tid': tid,
          'nombre': persona['nombre'],
          'pagaron': pagaron,
          'base': baseGlobal,
          'bono': bono,
          'comision': comision,
          'adelantos': adelantosMes,
          'deudaEntrante': deudaEntrante,
          'neto': neto,
        });
      }
      filas.sort((a, b) =>
          (b['neto'] as double).compareTo(a['neto'] as double));
      if (mounted) {
        setState(() {
          _mes = mes;
          _calculadoEn = isoHabana(ahoraHabana());
          // _calculadoEn guarda el ISO (dato); la pantalla lo
          // pinta con _calculadoEnLegible (136-38).
          _porEntrenador = filas;
          _pagaronGlobal = pagaron;
          _tarifa = tarifa;
          _baseGlobal = baseGlobal;
          _rosterDegradado = rosterDegradado;
          _errorCarga = null;
          _cargando = false;
        });
      }
    } catch (e) {
      // (136-802) el fallo se pinta, no se traga.
      if (mounted) {
        setState(() {
          _errorCarga = mensajeErrorAmable(e);
          _cargando = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Lote 3 (BLOQUEANTE): ver guarda en _cargar.
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Nómina pre-calculada'),
          body: const Center(
              child: Text('Solo el dueño ve esta pantalla.')));
    }
    return Scaffold(
      appBar: appBarIron( 'Nómina pre-calculada', acciones: [
        // (1.36 H-B4 136-859) recalcular sin salir.
        IconButton(
          tooltip: 'Recalcular',
          onPressed: _cargando
              ? null
              : () {
                  setState(() {
                    _errorCarga = null;
                    _cargando = true;
                  });
                  _cargar();
                },
          icon: const Icon(Icons.refresh_rounded),
        ),
      ]),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando nómina…')
          : _errorCarga != null
              ? EstadoError(
                  titulo: 'No se pudo cargar esta pantalla',
                  detalle: _errorCarga,
                  onReintentar: () {
                    setState(() {
                      _errorCarga = null;
                      _cargando = true;
                    });
                    _cargar();
                  },
                )
          : ListView(
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: [
                const Text(
                  'Vista previa, puede cambiar con cobros hasta el 31. '
                  'El cierre real sigue siendo el día 31. Solo lectura: '
                  'nada de lo que ves aquí modifica la nómina.',
                  style: AppTexto.secundario,
                ),
                const SizedBox(height: 8),
                // A5d-32: aviso visible de la degradación del
                // roster (el respaldo puede omitir entrenadores
                // sin cobros este mes, con base o deuda entrante).
                if (_rosterDegradado) ...[
                  Text(
                    'La lista de entrenadores no se pudo leer '
                    'completa: esta nómina sale del respaldo de '
                    'cobradores del mes y puede faltar algún '
                    'entrenador sin cobros este mes.',
                    style: AppTexto.secundario.copyWith(
                        color: AppColores.alertaTexto(context),
                        fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                ],
                Text('Mes: $_mes · calculado: ${_calculadoEnLegible()}',
                    style: AppTexto.secundario),
                const SizedBox(height: 12),
                Tarjeta(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          'Base global: $_pagaronGlobal clientes × '
                          '${fmtMonto(_tarifa)} CUP = '
                          '${fmtMonto(_baseGlobal)} CUP '
                          'por entrenador',
                          style: AppTexto.cuerpo),
                      const Text(
                          'La base ya no depende de quién cobró: '
                          'cada entrenador parte de la misma base '
                          'global del mes.',
                          style: AppTexto.secundario),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                // 1.25 T105: la nómina VISUAL por
                // entrenador (antes, siete magnitudes
                // encadenadas en una frase con el neto
                // enterrado al final): neto protagonista,
                // la cascada en filas y la barra de
                // composición de T73.
                for (final f in _porEntrenador)
                  Tarjeta(
                    child: Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment:
                              CrossAxisAlignment.end,
                          children: [
                            Expanded(
                              child: Text('${f['nombre']}',
                                  style: AppTexto.titulo),
                            ),
                            Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.end,
                              children: [
                                const Text('NETO',
                                    style: AppTexto.metadato),
                                Text(
                                  '${fmtMonto((f['neto'] as double))} CUP',
                                  style: AppTexto.metrica,
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: AppEspacio.sm),
                        _filaNominaVisual(
                            'Base (${f['pagaron']} pagaron)',
                            (f['base'] as double)),
                        if ((f['bono'] as double) != 0)
                          _filaNominaVisual(
                              '+ Bono', (f['bono'] as double)),
                        if ((f['comision'] as double) != 0)
                          _filaNominaVisual('+ Comisión dosis',
                              (f['comision'] as double)),
                        if ((f['adelantos'] as double) != 0)
                          _filaNominaVisual('− Adelantos',
                              (f['adelantos'] as double)),
                        if ((f['deudaEntrante'] as double) != 0)
                          _filaNominaVisual('− Deuda anterior',
                              (f['deudaEntrante'] as double)),
                        const SizedBox(height: AppEspacio.sm),
                        BarraComposicionNomina(
                          bruto: (f['base'] as double) +
                              (f['bono'] as double) +
                              (f['comision'] as double),
                          neto: (f['neto'] as double),
                          descuentos:
                              (f['adelantos'] as double) +
                                  (f['deudaEntrante'] as double),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }

  /// 1.25 T105: una fila de la cascada de la nómina
  /// visual (etiqueta a la izquierda, monto a la
  /// derecha, sin cortar con puntos suspensivos).
  Widget _filaNominaVisual(String etiqueta, double monto) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        children: [
          Expanded(
            child: Text(etiqueta, style: AppTexto.cuerpo),
          ),
          Text('${fmtMonto(monto)} CUP', style: AppTexto.cifraFila),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// C3
// ---------------------------------------------------------------------------

class AdelantosListaScreen extends StatefulWidget {
  const AdelantosListaScreen({super.key});
  @override
  State<AdelantosListaScreen> createState() => _AdelantosListaScreenState();
}

class _AdelantosListaScreenState extends State<AdelantosListaScreen> {
  bool _cargando = true;
  // (136-802) triestado de carga.
  String? _errorCarga;
  List<Map<String, dynamic>> _filas = [];
  String _filtroMes = 'todos';
  // DIN2-3-17 (1.49): ops de adelanto en cola que no se
  // pudieron leer (fecha ausente/corta/nula lanzaba en el
  // substring y el catch vacío las hacía desaparecer):
  // se cuentan y se avisan, no se tragan.
  int _adelantosIlegibles = 0;
  // 1.49 (A5d-10): los meses del selector y las filas
  // visibles se calculan al cargar / al cambiar el filtro,
  // no en cada build.
  List<String> _mesesAdelantos = ['todos'];
  List<Map<String, dynamic>> _visiblesAdelantos = [];

  void _recalcularFiltroAdelantos() {
    final meses = <String>{'todos'};
    for (final f in _filas) {
      meses.add('${f['mes_nomina'] ?? ''}');
    }
    meses.remove('');
    _mesesAdelantos = meses.toList();
    _visiblesAdelantos = _filtroMes == 'todos'
        ? _filas
        : _filas
            .where((f) => '${f['mes_nomina']}' == _filtroMes)
            .toList();
  }

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    // Pasada 2 de Argón (1.20): la lista completa de adelantos
    // es solo del dueño (C1/C2/C6 ya guardaban; C3 no).
    if (!AuthService().isOwner) return;
    try {
      final filas = <Map<String, dynamic>>[];
      // 1.22 T-06: uuids ya presentes en el espejo, para cruzar
      // con la cola (patrón AR-C03): sin el cruce, un adelanto
      // recién sincronizado salía DOS veces en la ventana
      // push→pull (la fila del espejo y su op aún en cola).
      final uuidsEspejo = <String>{};
      for (final a in await LocalDb.instance.allMirror('adelantos')) {
        filas.add(a);
        final u = '${a['op_uuid'] ?? ''}'.trim();
        if (u.isNotEmpty) uuidsEspejo.add(u);
      }
      // Registrar_adelanto aún en cola en este teléfono (provisional).
      // Autoauditoría 1.22 #1: pendingOpsLectura (incluye
      // 'enviada'): con pendingOps, un adelanto recién enviado
      // desaparecía de la lista en esa ventana (T-06 era solo
      // el duplicado; la ventana inversa quedaba).
      var ilegibles = 0;
      for (final op in await LocalDb.instance.pendingOpsLectura()) {
        final opUuid = '${op['op_uuid'] ?? ''}'.trim();
        if (opUuid.isNotEmpty && uuidsEspejo.contains(opUuid)) {
          continue;
        }
        try {
          final p = jsonDecode(op['payload'] as String)
              as Map<String, dynamic>;
          if (op['tipo'] == 'registrar_adelanto') {
            // DIN2-3-17: la fecha se valida ANTES del
            // substring — ausente/corta/nula ya no tumba
            // la fila en silencio: la op cuenta como
            // ilegible y se avisa (liquidar la nómina sin
            // ver un adelanto entregado paga dos veces).
            final fechaCruda = '${p['fecha'] ?? ''}';
            if (fechaCruda.length < 7) {
              ilegibles++;
              AppLog.error('panel_caja', 'adelanto_cola_ilegible',
                  d: 'op $opUuid sin fecha legible');
              continue;
            }
            filas.add({
              'id': null,
              'entrenador': p['entrenador'],
              'entrenador_nombre': p['entrenador_nombre'],
              'monto': p['monto'],
              'fecha': p['fecha'],
              'mes_nomina': fechaCruda.substring(0, 7),
              'nota': p['nota'],
              'pendiente': 1,
            });
          }
        } catch (e) {
          ilegibles++;
          AppLog.error('panel_caja', 'adelanto_cola_ilegible',
              d: '$e');
        }
      }
      _adelantosIlegibles = ilegibles;
      filas.sort((a, b) =>
          '${b['fecha']}'.compareTo('${a['fecha']}'));
      if (mounted) {
        setState(() {
          _filas = filas;
          _recalcularFiltroAdelantos();
          _errorCarga = null;
          _cargando = false;
        });
      }
    } catch (e) {
      // (136-802) el fallo se pinta, no se traga.
      if (mounted) {
        setState(() {
          _errorCarga = mensajeErrorAmable(e);
          _cargando = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Adelantos'),
          body: const Center(
              child: Text('Solo el dueño ve esta pantalla.')));
    }
    // A5d-10: meses y visibles precalculados (ver
    // _recalcularFiltroAdelantos).
    final meses = _mesesAdelantos;
    final visibles = _visiblesAdelantos;
    return Scaffold(
      appBar: appBarIron( 'Adelantos'),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando adelantos…')
          : _errorCarga != null
              ? EstadoError(
                  titulo: 'No se pudo cargar esta pantalla',
                  detalle: _errorCarga,
                  onReintentar: () {
                    setState(() {
                      _errorCarga = null;
                      _cargando = true;
                    });
                    _cargar();
                  },
                )
          : ListView.builder(
              padding: const EdgeInsets.all(AppEspacio.lg),
              // A5d-10: perezoso — las tarjetas de adelantos
              // nacen al hacer scroll, no todas en el primer
              // frame. Cabecera fija, filas y pie.
              // Integración DIN2-3-17: si hay adelantos
              // ilegibles, el aviso es el ítem 0 y desplaza
              // el resto (d = 1); sin ilegibles, d = 0 y el
              // orden es el de A5d-10.
              itemCount: (visibles.isEmpty
                      ? 5
                      : visibles.length + 5) +
                  (_adelantosIlegibles > 0 ? 1 : 0),
              itemBuilder: (context, i) {
                final d = _adelantosIlegibles > 0 ? 1 : 0;
                if (i == 0 && d == 1) {
                  // DIN2-3-17: los adelantos ilegibles se
                  // avisan ANTES de la lista — no liquidar
                  // la nómina creyendo que la lista es todo.
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '⚠️ $_adelantosIlegibles adelanto(s) en cola '
                        'no se pudieron leer (su registro está '
                        'dañado) y NO aparecen en esta lista: no '
                        'liquides la nómina sin revisarlos.',
                        style: AppTexto.cuerpo.copyWith(
                            color: AppColores.alertaTexto(context),
                            fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: AppEspacio.md),
                    ],
                  );
                }
                if (i == d) {
                  return const Text(
                    // (1.36 H-B4 136-858) consecuencia, no jerga.
                    'Solo lectura: aquí no se cambia nada. Si un '
                    'adelanto supera lo que el entrenador ganó en el '
                    'mes, el excedente se le descuenta el mes '
                    'siguiente como deuda.',
                    style: AppTexto.secundario,
                  );
                }
                if (i == d + 1) return const SizedBox(height: 8);
                if (i == d + 2) {
                  return SelectorIron<String>(
                    valor: _filtroMes,
                    tituloPanel: 'Mes',
                    opciones: [
                      for (final m in meses)
                        OpcionSelector(
                            m, m == 'todos' ? 'Todos los meses' : m)
                    ],
                    alCambiar: (v) => setState(() {
                          _filtroMes = v ?? 'todos';
                          _recalcularFiltroAdelantos();
                        }),
                  );
                }
                if (i == d + 3) return const SizedBox(height: 8);
                if (i == visibles.length + 4 + d) {
                  // 20×20 T2 · S06-85 + S06-86: el CTA va
                  // ANTES de la rama de vacío (si no, en
                  // vacío era inalcanzable: el EstadoVacio
                  // se comía también el último índice) y
                  // el push a Nómina se ESPERA: al volver
                  // se recarga la lista, para que un
                  // adelanto recién registrado no deje la
                  // foto vieja que induzca a registrarlo
                  // otra vez.
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (visibles.isEmpty) ...[
                        // 1.25 T107: vacío con el estándar
                        // EstadoVacio (icono + explicación).
                        const EstadoVacio(
                          icono: Icons.forward_rounded,
                          titulo: 'Sin adelantos en este filtro',
                          subtitulo:
                              'Cuando un entrenador reciba un adelanto '
                              'de su nómina, saldrá aquí.',
                        ),
                        const SizedBox(height: 16),
                      ] else
                        const SizedBox(height: 16),
                      TextButton(
                        onPressed: () async {
                          await Navigator.push(
                              context,
                              RutaIron(
                                  builder: (_) =>
                                      const NominaScreen()));
                          if (!mounted) return;
                          await _cargar();
                        },
                        child: const Text(
                            'Registrar un adelanto nuevo (pantalla de Nómina)'),
                      ),
                    ],
                  );
                }
                if (visibles.isEmpty) {
                  return const SizedBox.shrink();
                }
                final f = visibles[i - 4 - d];
                return Tarjeta(
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                        '${f['entrenador_nombre'] ?? f['entrenador'] ?? '—'} · '
                        // 20×20 T2 · S06-84: sin monto no
                        // se pinta «0 CUP»: se pinta «—».
                        '${(f['monto'] as num?) == null ? '—' : '${fmtMonto((f['monto'] as num).toDouble())} CUP'}',
                        style: AppTexto.cuerpo),
                    subtitle: Text(
                        '${fmtFecha('${f['fecha'] ?? ''}')} · mes nómina: '
                        '${f['mes_nomina'] ?? ''}'
                        '${f['pendiente'] == 1 ? ' · aún sin subir' : ''}'
                        '${f['nota'] != null && '${f['nota']}'.isNotEmpty ? ' · ${f['nota']}' : ''}',
                        style: AppTexto.secundario),
                  ),
                );
              },
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// C5
// ---------------------------------------------------------------------------

class IngresosPeriodoScreen extends StatefulWidget {
  /// El servicio de reportes Plus es inyectable SOLO en
  /// tests (patrón de la casa): permite colgar la RPC de
  /// confirmados y verificar que el resumen local pinta
  /// sin esperarla (H-B5-4). Null en producción.
  final PlusReportesService? servicioPlus;

  const IngresosPeriodoScreen({super.key, this.servicioPlus});
  @override
  State<IngresosPeriodoScreen> createState() =>
      _IngresosPeriodoScreenState();
}

class _IngresosPeriodoScreenState extends State<IngresosPeriodoScreen> {
  bool _cargando = true;
  // (136-802) triestado de carga.
  String? _errorCarga;
  String _preset = 'mes';
  String _desde = '';
  String _hasta = '';
  ResumenIngresos? _resumen;
  bool _plusSinDatos = false;

  /// 1.32 (H-B5-4): la línea Plus aún se está consultando
  /// al servidor; la pantalla ya pintó el resumen local.
  bool _plusConsultando = false;
  int _nPlus = 0;

  /// Guarda de generación: cambiar de rango relanza la
  /// carga y la respuesta Plus de una carga vieja no
  /// puede recomponer el resumen del rango nuevo.
  int _generacion = 0;

  @override
  void initState() {
    super.initState();
    _aplicarPreset();
  }

  void _aplicarPreset() {
    final hoy = hoyHabanaIso();
    if (_preset == 'mes') {
      _desde = '${hoy.substring(0, 7)}-01';
      _hasta = hoy;
    } else if (_preset == 'semana') {
      final h = DateTime.tryParse(hoy) ?? ahoraHabana();
      final d = h.subtract(const Duration(days: 6));
      _desde =
          '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      _hasta = hoy;
    } else if (_preset == 'quincena') {
      final h = DateTime.tryParse(hoy) ?? ahoraHabana();
      final d = h.subtract(const Duration(days: 14));
      _desde =
          '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      _hasta = hoy;
    }
    _cargar();
  }

  Future<void> _cargar() async {
    // Pasada 2 de Argón (1.20): los ingresos del gym son solo
    // del dueño (C5 no guardaba; C1/C2/C6 sí).
    if (!AuthService().isOwner) return;
    final gen = ++_generacion;
    setState(() {
      _cargando = true;
      _plusConsultando = false;
      _plusSinDatos = false;
      _nPlus = 0;
    });
    final List<FilaIngreso> filas;
    try {
      // 1.29 (Oleada 2, D-A2): lectura por consultas de
      // rango (índice en pagos, filtro SQL en las demás)
      // en vez de cargar los cuatro espejos enteros y
      // filtrar en Dart; las cifras no cambian (la
      // equivalencia la vigila un test).
      filas = await filasIngresoPeriodo(_desde, _hasta);
    } catch (e) {
      if (mounted && gen == _generacion) {
        // (136-802) el fallo se pinta, no se traga.
        setState(() {
          _errorCarga = mensajeErrorAmable(e);
          _cargando = false;
        });
      }
      return;
    }
    if (!mounted || gen != _generacion) return;
    // 1.32 (H-B5-4/B567): el resumen LOCAL se pinta ya,
    // con la línea Plus en estado «consultando»; la RPC
    // de confirmados va DETRÁS y al resolver recompone el
    // resumen sumándola. Antes, una conexión colgada
    // dejaba la pantalla en spinner eterno con el resumen
    // ya calculable en el teléfono (la clase de la ficha).
    setState(() {
      _resumen = resumenIngresos(filas, _desde, _hasta);
      _plusConsultando = true;
      _errorCarga = null;
      _cargando = false;
    });
    unawaited(_sumarPlusDetras(filas, gen));
  }

  /// La línea Plus tras el primer pintado: reportes
  /// CONFIRMADOS del servidor (el espejo local no existe),
  /// solo por transferencia. Si la RPC falla o no hay red,
  /// la línea queda marcada sin datos y NO suma al total
  /// (nunca se inventa un número).
  Future<void> _sumarPlusDetras(
      List<FilaIngreso> filasLocales, int gen) async {
    try {
      final reps =
          await (widget.servicioPlus ?? PlusReportesService())
              .confirmados();
      final filas = [...filasLocales];
      var nPlus = 0;
      for (final r in reps) {
        // Fecha del ingreso: cuando se confirmó (resueltoEn); si
        // falta, cuando se reportó (creadoEn).
        final fecha = r.resueltoEn ?? r.creadoEn;
        if (fecha == null) continue;
        final f = '${fecha.year.toString().padLeft(4, '0')}-'
            '${fecha.month.toString().padLeft(2, '0')}-'
            '${fecha.day.toString().padLeft(2, '0')}';
        filas.add(FilaIngreso('plus', 'transferencia', r.monto, f));
        // 1.50 (A5d-33): el CONTEO se filtra por el mismo rango
        // que el dinero (resumenIngresos ya filtra el importe
        // por _desde/_hasta; la fecha viene en marco Habana de
        // instanteServidorHabana): el rótulo «confirmados en el
        // rango» deja de contar confirmados de fuera del rango.
        if (f.compareTo(_desde) >= 0 && f.compareTo(_hasta) <= 0) {
          nPlus++;
        }
      }
      if (!mounted || gen != _generacion) return;
      setState(() {
        _resumen = resumenIngresos(filas, _desde, _hasta);
        _nPlus = nPlus;
        _plusSinDatos = false;
        _plusConsultando = false;
      });
    } catch (_) {
      if (!mounted || gen != _generacion) return;
      setState(() {
        _plusSinDatos = true;
        _plusConsultando = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Ingresos por período'),
          body: const Center(
              child: Text('Solo el dueño ve esta pantalla.')));
    }
    final r = _resumen;
    return Scaffold(
      appBar: appBarIron( 'Ingresos por período'),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando ingresos…')
          : _errorCarga != null
              ? EstadoError(
                  titulo: 'No se pudo cargar esta pantalla',
                  detalle: _errorCarga,
                  onReintentar: () {
                    setState(() {
                      _errorCarga = null;
                      _cargando = true;
                    });
                    _cargar();
                  },
                )
          : ListView(
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: [
                const Text(
                  'Solo transacciones reales del rango, con el monto '
                  'congelado de cada cobro. Casa nunca ingresa. Un '
                  'invitado convertido suma su pase diario en Diarios '
                  'y su completivo en Mensualidades, sin duplicar.',
                  style: AppTexto.secundario,
                ),
                const SizedBox(height: 8),
                SelectorIron<String>(
                  valor: _preset,
                  tituloPanel: 'Período',
                  opciones: const [
                    OpcionSelector('mes', 'Mes en curso'),
                    OpcionSelector('semana', 'Últimos 7 días'),
                    OpcionSelector('quincena', 'Últimos 15 días'),
                  ],
                  alCambiar: (v) {
                    setState(() => _preset = v ?? 'mes');
                    _aplicarPreset();
                  },
                ),
                Text(
                    'Del ${fmtFecha(_desde)} al ${fmtFecha(_hasta)} '
                    '(hora Habana)',
                    style: AppTexto.secundario),
                const SizedBox(height: 12),
                if (r == null)
                  // 1.25 T107: vacío con el estándar.
                  const EstadoVacio(
                    icono: Icons.insights_rounded,
                    titulo: 'Sin ingresos en este período',
                    subtitulo:
                        'Prueba con otro rango de fechas.',
                  )
                else ...[
                  Tarjeta(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 20×20 T2 · S06-83: las líneas de
                        // método en cero no se pintan en la
                        // tarjeta principal (el desglose por
                        // concepto ya lo hacía, UI136-09); el
                        // Total se queda siempre.
                        if (r.efectivo > 0)
                          Text(
                              'Efectivo: ${fmtMonto(r.efectivo)} CUP',
                              style: AppTexto.cuerpo),
                        if (r.transferencia > 0)
                          Text(
                              'Transferencia: '
                              '${fmtMonto(r.transferencia)} CUP',
                              style: AppTexto.cuerpo),
                        // 1.29 (Oleada 2, D-19): el total del
                        // período cuenta hasta su cifra al
                        // cambiar de rango (MontoAnimado), con
                        // el mismo formato final de antes.
                        MontoAnimado(
                          valor: r.total,
                          formato: (v) =>
                              'Total: ${fmtMonto(v)} CUP',
                          style: AppTexto.titulo,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text('Desglose por concepto',
                      style: AppTexto.titulo),
                  // UI136-09: los conceptos sin movimiento
                  // no pintan su tarjeta en cero (regla de
                  // Jc); «plus» se queda siempre: su tarjeta
                  // es de estado (consulta al servidor), no
                  // una fila de importe. Si todo está en
                  // cero, manda el EstadoVacio de arriba.
                  for (final c in kConceptosC5.where((c) =>
                      c == 'plus' || (r.porConcepto[c] ?? 0) != 0))
                    Tarjeta(
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                            c == 'plus'
                                ? 'Invitados Plus'
                                : '${c[0].toUpperCase()}${c.substring(1)}',
                            style: AppTexto.cuerpo),
                        trailing: Text(
                            // F2C-06 (1.48): el Plus aún sin
                            // resolver no se pinta como
                            // «0 CUP»: guion hasta que la
                            // consulta vuelva.
                            c == 'plus' &&
                                    (_plusConsultando || _plusSinDatos)
                                ? '—'
                                : '${fmtMonto(r.porConcepto[c] ?? 0)} CUP',
                            style: AppTexto.cuerpo),
                        subtitle: c == 'plus'
                            ? Text(
                                _plusConsultando
                                    ? 'Consultando los confirmados al servidor…'
                                    : _plusSinDatos
                                        ? 'Sin datos del servidor (sin conexión o sin pagos confirmados): no suma al total.'
                                        : '$_nPlus confirmados en el rango · suma a Transferencias y al Total.',
                                style: AppTexto.secundario)
                            : null,
                      ),
                    ),
                ],
              ],
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// C6
// ---------------------------------------------------------------------------

class PreciosMetodoScreen extends StatefulWidget {
  const PreciosMetodoScreen({super.key});
  @override
  State<PreciosMetodoScreen> createState() => _PreciosMetodoScreenState();
}

const _kEtiquetasPrecios = {
  'mensualidad': 'Mensualidad (efectivo)',
  'mensualidad_menores': 'Mensualidad menores',
  'transferencia': 'Mensualidad (transferencia)',
  'pago_diario': 'Pago diario',
  'pago_semanal': 'Semanal',
  'pago_quincenal': 'Quincenal',
  'precio_app_plus': 'App Plus (A++)',
  'tasa_usd': 'Tasa USD (CUP por 1 USD)',
};

class _PreciosMetodoScreenState extends State<PreciosMetodoScreen> {
  bool _cargando = true;
  // (136-802) triestado de carga.
  String? _errorCarga;
  final _ctrls = <String, TextEditingController>{};
  // 1.25 T99: autoguardado por campo — focos propios (al
  // perder el foco se guarda ese campo), último valor
  // vigente por clave y la marca «guardado» por campo.
  final _focos = <String, FocusNode>{};
  final _valores = <String, double>{};
  final _okCampo = <String>{};
  String? _guardandoCampo;
  // (1.36 H-A2 136-861) cola por clave del autoguardado: una
  // edición que llega mientras otro campo guarda NO se
  // descarta en silencio — se encola y se procesa al terminar.
  final Set<String> _colaAutoguardar = {};
  // PLUS-TOGGLES (orden de Jc 2026-11-26): interruptores de
  // venta del App Plus. Nacen con los defaults del
  // comportamiento vigente (venta y transferencia activas,
  // cripto dormido); _cargarPrecios los sustituye por los
  // ajustes guardados. _guardandoVentaPlus = la clave cuyo
  // guardado está en curso (su interruptor no acepta otro
  // toque mientras tanto).
  bool _ventaPlusActiva = true;
  bool _ventaPlusTransferencia = true;
  bool _ventaPlusCripto = false;
  String? _guardandoVentaPlus;
  // 20×20 T2 · S06-94: la introducción de reglas de la
  // pantalla va plegada tras «Cómo funciona» (la ayuda
  // no es protagonista: los campos mandan).
  bool _verIntroPrecios = false;

  @override
  void dispose() {
    // Lote 3 (MENOR): los controladores se creaban en _cargar y
    // nunca se liberaban.
    for (final c in _ctrls.values) {
      c.dispose();
    }
    for (final f in _focos.values) {
      f.dispose();
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    // 1.22 T-10: guarda de dueño también en el método (la de
    // build sola no basta si el estado se crea por otra vía).
    if (!AuthService().isOwner) return;
    // (136-802) si la lectura falla, error con reintento en
    // vez de «Cargando precios…» eterno.
    try {
      await _cargarPrecios();
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorCarga = mensajeErrorAmable(e);
          _cargando = false;
        });
      }
    }
  }

  Future<void> _cargarPrecios() async {
    final aj = await LocalDb.instance.getAjustes();
    // 1.37 (137-19, G08-05): tras el await, si la pantalla
    // ya se desmontó no se crean controladores ni nodos de
    // foco: nacerían huérfanos (su listener de autoguardado
    // apuntaría a un State muerto) y nadie los liberaría.
    if (!mounted) return;
    for (final k in kClavesPreciosC6) {
      // Yunque 4 (L2-1, clase K6-3): lector tolerante —
      // con una clave en texto (edición por bot/SQL), el
      // cast duro lanzaba TypeError y la pantalla quedaba
      // en «Cargando precios…» eterno, sin poder editar
      // ningún precio (ni la tasa que habría que corregir).
      final valor = montoAjusteTolerante(aj[k]) ?? 0;
      // Pasada 2 de Argón (1.20): liberar el controlador
      // anterior si _cargar corre más de una vez.
      _ctrls[k]?.dispose();
      _ctrls[k] = TextEditingController(text: '$valor');
      _valores[k] = valor;
      _focos[k]?.dispose();
      final foco = FocusNode();
      foco.addListener(() {
        if (!foco.hasFocus) unawaited(_autoguardar(k));
      });
      _focos[k] = foco;
    }
    // PLUS-TOGGLES: los interruptores de venta del Plus se
    // leen de los mismos ajustes (defaults de la pura si la
    // clave aún no existe).
    final ventaPlus = ventaPlusDesdeAjustes(aj);
    _ventaPlusActiva = ventaPlus.activa;
    _ventaPlusTransferencia = ventaPlus.transferencia;
    _ventaPlusCripto = ventaPlus.cripto;
    if (mounted) {
      setState(() {
        _errorCarga = null;
        _cargando = false;
      });
    }
  }

  /// 1.25 T99: autoguardado por campo. Al salir del campo
  /// (o con «Listo» en el teclado), SOLO ese precio se
  /// guarda y se sincroniza: válido y distinto del
  /// vigente. Inválido: aviso y el campo vuelve al valor
  /// que SÍ rige (nunca queda en pantalla un precio que
  /// no está guardado).
  /// DIN2-3-14 (1.49): envoltorio del autoguardado — la
  /// cola se drena en el finally de ESTA llamada, también
  /// cuando el guardado propio sale temprano (inválido o
  /// igual): antes, una clave B encolada tras una A que
  /// retornaba antes de su try/finally quedaba varada en
  /// _colaAutoguardar hasta el próximo autoguardado.
  Future<void> _autoguardar(String k) async {
    // 1.22 T-10: cambiar precios es solo del dueño, también
    // guardado en el método.
    if (!AuthService().isOwner) return;
    if (_guardandoCampo != null) {
      // (136-861) encolar por clave y avisar, no descartar.
      if (_colaAutoguardar.add(k) && mounted) {
        mostrarSnack(context,
            'Espera a que termine de guardar: tu cambio de '
            '${_kEtiquetasPrecios[k] ?? k} se guarda enseguida.',
            significado: SignificadoChip.alerta);
      }
      return;
    }
    try {
      await _autoguardarUno(k);
    } finally {
      // (136-861) drenar la cola por clave: cada edición
      // encolada se autoguarda ahora, en orden de llegada.
      if (_colaAutoguardar.isNotEmpty) {
        final siguientes = _colaAutoguardar.toList();
        _colaAutoguardar.clear();
        for (final sig in siguientes) {
          unawaited(_autoguardar(sig));
        }
      }
    }
  }

  Future<void> _autoguardarUno(String k) async {
    final ctrl = _ctrls[k];
    if (ctrl == null) return;
    final v = parsePrecioCampo(ctrl.text);
    if (v == null) {
      mostrarSnack(context, 'Precio inválido: ${_kEtiquetasPrecios[k]}', significado: SignificadoChip.alerta);
      ctrl.text = '${_valores[k] ?? ''}';
      return;
    }
    if (v == _valores[k]) return;
    // DIN2-3-15 (1.49): una variación ×3 o ÷3 contra el
    // precio vigente pide CONFIRMACIÓN expresa — un cero
    // de más (15.000 por 1.500) no rige todos los cobros
    // nuevos por un desliz al teclear. Si no confirma, el
    // campo vuelve al valor que SÍ rige.
    if (variacionPrecioGrande(anterior: _valores[k], nuevo: v)) {
      final ok = await DialogoApp.confirmar(
        context,
        titulo: 'Cambio grande de precio',
        mensaje: '${_kEtiquetasPrecios[k] ?? k} pasaría de '
            '${fmtMonto(_valores[k])} a ${fmtMonto(v)}. '
            'Es una variación muy grande: ¿seguro que no '
            'sobra o falta un dígito?',
        aceptar: 'Sí, cambiar el precio',
      );
      if (ok != true) {
        ctrl.text = '${_valores[k] ?? ''}';
        return;
      }
      if (!mounted) return;
    }
    setState(() {
      _guardandoCampo = k;
      _okCampo.remove(k);
    });
    try {
      await guardarConfigGym({k: v});
      // P-GES-26 (1.48): tras guardar se VERIFICA el valor
      // aplicado releyendo ajustes — el ✓ no promete
      // «sincronizado» por «encolado»: si lo aplicado difiere
      // de lo pedido, el campo vuelve a su valor real y el
      // aviso nombra el precio.
      final ajVerif = await LocalDb.instance.getAjustes();
      final aplicado = montoAjusteTolerante(ajVerif[k]);
      if (!valorGuardadoVerificado(
          esperado: v, leido: aplicado)) {
        ctrl.text = '${_valores[k] ?? ''}';
        if (mounted) {
          setState(() => _guardandoCampo = null);
          mostrarSnack(context,
              'No se pudo comprobar el guardado de '
              '${_kEtiquetasPrecios[k] ?? k}: el campo volvió a '
              'su valor real.',
              significado: SignificadoChip.error);
        }
        return;
      }
      // P2#16: republicar precio_app_plus a info_publica con
      // reintento durable (la cotización S2 lee el precio de
      // ahí, no del ajuste local).
      if (k == 'precio_app_plus') {
        unawaited(invitados_svc.InvitadosService()
            .guardarInfoPublicaConReintento(
                'precio_app_plus', '${v.round()}'));
      }
      _valores[k] = v;
      if (mounted) {
        setState(() {
          _guardandoCampo = null;
          _okCampo.add(k);
        });
      }
    } catch (e) {
      // P-GES-26: si el guardado falla, el campo VUELVE a su
      // valor real (antes quedaba el texto no guardado).
      ctrl.text = '${_valores[k] ?? ''}';
      if (mounted) {
        setState(() => _guardandoCampo = null);
        AppLog.error('panel_caja', 'guardar_campo_fallo', d: '$e');
        mostrarSnack(context, mensajeErrorAmable(e), significado: SignificadoChip.error);
      }
    }
  }

  /// PLUS-TOGGLES (orden de Jc 2026-11-26): un interruptor de
  /// venta del Plus se guarda como el precio — op de
  /// configuración al servidor (guardarConfigGym) +
  /// republicación directa a info_publica con reintento
  /// durable (guardarInfoPublicaConReintento), que es lo que
  /// plus_cotizar y plus_estado leen. Con la venta apagada o
  /// sin método activo, la app de Clientes no ofrece comprar
  /// y el servidor no crea cotizaciones nuevas; los Plus ya
  /// activos no se tocan. Si el guardado falla, el interruptor
  /// vuelve a su posición y se dice (patrón _togglePromo).
  Future<void> _toggleVentaPlus(String clave, bool v) async {
    if (!AuthService().isOwner) return;
    // YUNQUE 1.42 (Y-1): la guarda que impedía encender
    // el cripto se retira — Jc reabrió el pago con cripto
    // el 2026-12-02 y el interruptor es suyo, como el de
    // transferencia.
    if (_guardandoVentaPlus != null) return;
    final anterior = switch (clave) {
      'plus_venta_activa' => _ventaPlusActiva,
      'plus_venta_transferencia' => _ventaPlusTransferencia,
      _ => _ventaPlusCripto,
    };
    if (anterior == v) return;
    setState(() {
      _guardandoVentaPlus = clave;
      _fijarVentaPlus(clave, v);
    });
    try {
      await guardarConfigGym({clave: v ? 1 : 0});
      unawaited(invitados_svc.InvitadosService()
          .guardarInfoPublicaConReintento(clave, v ? '1' : '0'));
      if (mounted) {
        mostrarSnack(
            context,
            clave == 'plus_venta_activa'
                ? (v
                    ? 'Venta del App Plus activada (se sincronizará)'
                    : 'Venta del App Plus desactivada (se sincronizará)')
                : 'Método de pago del App Plus '
                    '${v ? 'activado' : 'desactivado'} (se sincronizará)',
            significado: SignificadoChip.exito);
      }
    } catch (e) {
      AppLog.error('panel_caja', 'venta_plus_toggle_fallo', d: '$e');
      if (mounted) {
        setState(() => _fijarVentaPlus(clave, anterior));
        mostrarSnack(
            context, 'No se pudo cambiar el interruptor: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _guardandoVentaPlus = null);
    }
  }

  void _fijarVentaPlus(String clave, bool v) {
    switch (clave) {
      case 'plus_venta_activa':
        _ventaPlusActiva = v;
      case 'plus_venta_transferencia':
        _ventaPlusTransferencia = v;
      default:
        _ventaPlusCripto = v;
    }
  }

  /// 20×20 T3 · S06-89: ¿hay algún precio tecleado que
  /// aún no es el vigente? (el autoguardado es por blur:
  /// salir con el campo enfocado no lo garantiza).
  bool get _hayPrecioSinGuardar {
    for (final k in _ctrls.keys) {
      if (parsePrecioCampo(_ctrls[k]!.text) != _valores[k]) {
        return true;
      }
    }
    return false;
  }

  /// 20×20 T3 · S06-89: barrera de salida con edición de
  /// precios sin guardar — guardar y salir, salir sin
  /// guardar o seguir editando; nunca se sale en silencio
  /// perdiendo lo tecleado.
  Future<void> _barreraSalidaPrecios() async {
    final accion = await showDialog<String>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Precios sin guardar',
        iconoTitulo: Icons.warning_amber_rounded,
        contenido: const Text(
            'Tienes precios editados que aún no se han '
            'guardado (cada precio se guarda al salir de '
            'su campo). ¿Qué quieres hacer?'),
        acciones: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Seguir editando')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'descartar'),
              child: const Text('Salir sin guardar',
                  style: TextStyle(color: AppColores.error))),
          BotonPrimario(
              texto: 'Guardar y salir',
              expandido: false,
              onPressed: () => Navigator.pop(ctx, 'guardar')),
        ],
      ),
    );
    if (!mounted) return;
    if (accion == 'descartar') {
      Navigator.of(context).pop();
      return;
    }
    if (accion == 'guardar') {
      FocusScope.of(context).unfocus();
      final sucias = <String>[
        for (final k in _ctrls.keys)
          if (parsePrecioCampo(_ctrls[k]!.text) != _valores[k]) k,
      ];
      for (final k in sucias) {
        await _autoguardar(k);
      }
      if (!mounted) return;
      if (!_hayPrecioSinGuardar) {
        Navigator.of(context).pop();
      } else {
        mostrarSnack(context,
            'Quedó un precio sin guardar: revisa los campos.',
            significado: SignificadoChip.alerta);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Precios por método'),
          body: const Center(
              child: Text('Solo el dueño cambia precios.')));
    }
    // 20×20 T3 · S06-89: la pantalla no se abandona con
    // un precio editado sin guardar sin pasar la barrera.
    return PopScope(
      canPop: !_hayPrecioSinGuardar,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _barreraSalidaPrecios();
      },
      child: Scaffold(
      appBar: appBarIron( 'Precios por método'),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando precios…')
          : _errorCarga != null
              ? EstadoError(
                  titulo: 'No se pudo cargar esta pantalla',
                  detalle: _errorCarga,
                  onReintentar: () {
                    setState(() {
                      _errorCarga = null;
                      _cargando = true;
                    });
                    _cargar();
                  },
                )
          : ListView(
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: [
                // S06-94: la introducción (seis líneas
                // permanentes de reglas) va plegada tras
                // «Cómo funciona», a un toque — el patrón
                // de la casa para la ayuda.
                InkWell(
                  onTap: () => setState(
                      () => _verIntroPrecios = !_verIntroPrecios),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Cómo funciona',
                          style: AppTexto.secundario.copyWith(
                              color: AppColores.naranja,
                              fontWeight: FontWeight.w600)),
                      Icon(
                          _verIntroPrecios
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 18,
                          color: AppColores.naranja),
                    ],
                  ),
                ),
                if (_verIntroPrecios) ...[
                  const SizedBox(height: 4),
                  const Text(
                    // (1.36 H-B4 136-858) consecuencia, no jerga.
                    'Estos precios se aplican a todos los cobros, en '
                    'todos los teléfonos. Cada precio se guarda al '
                    'salir de su campo (mira el ✓). Las tarifas '
                    'especiales de un cliente no se editan aquí: '
                    'tienen su pantalla en Tarifas. Lo que cambies '
                    'rige para los cobros nuevos; los ya hechos '
                    'conservan su monto.',
                    style: AppTexto.secundario,
                  ),
                ],
                const SizedBox(height: 12),
                for (final k in kClavesPreciosC6)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                    child: CampoMoneda(
                      controller: _ctrls[k]!,
                      focusNode: _focos[k],
                      etiqueta: _kEtiquetasPrecios[k],
                      moneda: 'CUP',
                      onSubmitted: (_) => _autoguardar(k),
                      onChanged: (_) =>
                          setState(() => _okCampo.remove(k)),
                      sufijo: _guardandoCampo == k
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2),
                              ),
                            )
                          : _okCampo.contains(k)
                              ? const Icon(Icons.check_circle_rounded,
                                  color: AppColores.exito, size: 20)
                              : null,
                    ),
                  ),
                const SizedBox(height: 20),
                const Divider(),
                const SizedBox(height: 8),
                // INV-RESTOS-G142 (N4): aviso VISIBLE cuando el
                // precio del Plus no está fijado en este móvil.
                // Antes la app inyectaba 1000 en silencio y el
                // hueco no se veía nunca; el servidor rechaza
                // la cotización con PLUS_NO_CONFIGURADO. Sin
                // precio inventado: se dice y se deja fijarlo
                // en el campo «App Plus (A++)» de arriba.
                if ((_valores['precio_app_plus'] ?? 0) <= 0) ...[
                  Container(
                    padding: const EdgeInsets.all(AppEspacio.md),
                    decoration: BoxDecoration(
                      color:
                          AppColores.alerta.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(AppRadio.md),
                      border: Border.all(
                          color: AppColores.alerta
                              .withValues(alpha: 0.45)),
                    ),
                    child: const Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.warning_amber_rounded,
                            size: 20, color: AppColores.alerta),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Precio del Plus sin fijar: escribe el '
                            'precio en «App Plus (A++)» — sin él, '
                            'la venta del App Plus no puede '
                            'cotizar.',
                            style: AppTexto.cuerpo,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                // PLUS-TOGGLES (orden de Jc 2026-11-26): la
                // venta del App Plus se enciende y se apaga
                // aquí, junto a su precio — sin actualizar la
                // app de Clientes.
                const Text(
                  'Venta del App Plus',
                  style: AppTexto.titulo,
                ),
                const SizedBox(height: 4),
                const Text(
                  'Con la venta apagada — o sin ningún método '
                  'activo — la app de Clientes no ofrece '
                  'comprar el App Plus y no se crean '
                  'cotizaciones nuevas. Los Plus ya activos '
                  'no se tocan: siguen hasta vencerse.',
                  style: AppTexto.secundario,
                ),
                SwitchListTile(
                  value: _ventaPlusActiva,
                  title: const Text('Venta del App Plus',
                      style: AppTexto.cuerpo),
                  subtitle: const Text(
                      'Interruptor general de la compra',
                      style: AppTexto.secundario),
                  onChanged: _guardandoVentaPlus == null
                      ? (v) => _toggleVentaPlus('plus_venta_activa', v)
                      : null,
                ),
                SwitchListTile(
                  value: _ventaPlusTransferencia,
                  title: const Text('Pago por transferencia',
                      style: AppTexto.cuerpo),
                  subtitle: const Text(
                      'El método de pago vigente del App Plus',
                      style: AppTexto.secundario),
                  // 20×20 T5 · S06-92: con la venta
                  // general apagada los métodos no se
                  // tocan (encenderlos no encendía nada
                  // y parecía que sí).
                  onChanged: (_guardandoVentaPlus == null &&
                          _ventaPlusActiva)
                      ? (v) =>
                          _toggleVentaPlus('plus_venta_transferencia', v)
                      : null,
                ),
                // YUNQUE 1.42 (Y-1): interruptor de cripto
                // VIVO, como el de transferencia — Jc reabrió
                // el pago con cripto el 2026-12-02 (la venta
                // nace encendida con Clientes 1.2) y el
                // interruptor de Administración es del dueño.
                SwitchListTile(
                  value: _ventaPlusCripto,
                  title: const Text('Pago con cripto',
                      style: AppTexto.cuerpo),
                  subtitle: const Text(
                      'El invitado paga en criptomoneda desde '
                      'su app y el Plus se activa solo al '
                      'confirmarse el pago',
                      style: AppTexto.secundario),
                  onChanged: (_guardandoVentaPlus == null &&
                          _ventaPlusActiva)
                      ? (v) => _toggleVentaPlus(
                          'plus_venta_cripto', v)
                      : null,
                ),
              ],
            ),
      ),
    );
  }
}
