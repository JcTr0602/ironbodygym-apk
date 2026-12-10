/// 📅 Día del gym: vista global del día (todos los cobros), lo que falta por
/// cobrar hoy. El cierre de turno vive solo en Mi turno.
library;

import 'package:flutter/material.dart';

import 'dart:io';

import '../cliente_protegido.dart';
import '../fotos.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../tiempo.dart';
import '../auth.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'ficha.dart';
import '../app_log.dart';

/// 1.36 H-C2 (136-636, pura): turnos cerrados del detalle
/// de Mi Día desde las filas de `turnos_cierre` de [fechaIso].
/// Con [soloTid] (vista de entrenador) solo cuentan los
/// cierres de ESE entrenador: el sello «Caja cerrada» no
/// puede venir del cierre de otro. Sin filtro (dueño)
/// cuentan todos, como antes.
Set<String> turnosCerradosDelDetalle(
    List<Map<String, dynamic>> cierres, String fechaIso, int? soloTid) {
  final cerrados = <String>{};
  for (final c in cierres) {
    if (soloTid != null &&
        LocalDb.normalizarTelegramId(c['telegram_id']) != soloTid) {
      continue;
    }
    final f = '${c['fecha'] ?? ''}';
    if (f.length >= 10 && f.substring(0, 10) == fechaIso) {
      final t = '${c['turno'] ?? ''}'
          .toLowerCase()
          .replaceAll('manana', 'mañana');
      if (t == 'mañana' || t == 'tarde' || t == 'noche') {
        cerrados.add(t);
      }
    }
  }
  return cerrados;
}

class MiDiaScreen extends StatefulWidget {
  const MiDiaScreen({super.key});

  @override
  State<MiDiaScreen> createState() => _MiDiaScreenState();
}

class _MiDiaScreenState extends State<MiDiaScreen> {
  bool _cargando = true;
  // SL-3 (G01-3): la carga principal falló. Sin esta bandera,
  // el catch solo registraba y las listas vacías pintaban
  // «Nadie vence hoy. Todo al día.»: una calma inventada
  // sobre una lectura rota. Con fallo se pinta EstadoError
  // con Reintentar; la calma solo se afirma con carga buena.
  bool _falloCarga = false;
  List<Map<String, dynamic>> _cobrados = [];
  List<Map<String, dynamic>> _porCobrar = [];
  double _totalHoy = 0;
  double _efectivo = 0;
  // Yunque B (YB-TRA-08): ops que cobradoHoyPorMetodo no
  // pudo sumar: el desglose por método se avisa incompleto.
  int _sumaIncompleta = 0;
  double _transferencia = 0;
  // v1.3.2: desglose por entrenador y turnos.
  Map<String, Map<String, dynamic>> _porEntrenador = {};
  Map<String, Map<String, double>> _diariosPorTurno = {};
  List<String> _turnosSinReporte = [];
  // v1.3.3: navegación Mes → Día → Turno.
  // _modo: 0 = Hoy (vista actual), 1 = Mes, 2 = Detalle de día.
  int _modo = 0;
  int _mesAnio = 0;
  int _mesMes = 0;
  Map<String, double> _diasMes = {};
  double _totalMes = 0;
  String? _diaDetalle;
  // Detalle del día: pagos diarios agrupados por turno.
  Map<String, List<Map<String, dynamic>>> _diariosPorTurnoDet = {};
  Map<String, double> _totalPorTurnoDet = {};
  Set<String> _turnosCerrados = {};

  @override
  void initState() {
    super.initState();
    final n = ahoraHabana();
    _mesAnio = n.year;
    _mesMes = n.month;
    _cargar();
  }

  /// v1.3.6 (Argón): telegramId del entrenador actual, o null si es el
  /// dueño (ve todo). Se normaliza para comparar contra registrado_por.
  /// 1.39 (G10-04, nº 26): si NO es el dueño y la sesión no trae
  /// telegram_id, el filtro es el centinela -1 (sin resultados),
  /// NUNCA null: los consumidores tratan null como «sin filtro»
  /// y un entrenador sin identidad veía la vista global del dueño
  /// (recaudación total, cobros de todos, cierres del mes).
  int? get _filtroEntrenador {
    final auth = AuthService();
    if (auth.isOwner) return null;
    return LocalDb.normalizarTelegramId(auth.telegramId) ?? -1;
  }

  Future<void> _cargar() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    try {
      await _cargarDatos();
      // SL-3 (G01-3): una carga buena retira la marca de
      // fallo (el Reintentar de EstadoError la relanza).
      if (mounted && _falloCarga) {
        setState(() => _falloCarga = false);
      }
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      // SL-3 (G01-3): y se NOMBRA en pantalla — las listas
      // vacías tras el fallo no son «todo al día».
      if (mounted) setState(() => _falloCarga = true);
    } finally {
      if (mounted && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  /// G-A-03 (1.39): las filas de «Cobros realizados hoy» y
  /// «Por cobrar hoy» abren la ficha del cliente (el mismo
  /// destino que usa el resto de la app); al volver, el día
  /// se recarga por si hubo un cobro dentro.
  void _abrirFicha(int id) {
    Navigator.push(
      context,
      RutaIron(builder: (_) => FichaScreen(clienteId: id)),
    ).then((_) => _cargar());
  }

  Future<void> _cargarDatos() async {
    setState(() => _cargando = true);
    final hoy = _hoyCorto();
    final soloTid = _filtroEntrenador;
    final clientes = await LocalDb.instance.allMirror('clientes');
    final nombres = <int, String>{
      for (final c in clientes)
        if (c['id'] is int) c['id'] as int: '${c['nombre'] ?? '—'}'
    };
    final fotos = <int, String?>{
      for (final c in clientes)
        if (c['id'] is int)
          c['id'] as int: c['foto_storage'] as String?,
    };
    // ARG136-04 (= fila viva 136-104): la fila entera del
    // cliente por id, para aplicar esVistaProtegida también
    // a los cobrados (abajo), no solo a «Por cobrar hoy».
    final clientePorId = <int, Map<String, dynamic>>{
      for (final c in clientes)
        if ((c['id'] as num?) != null) (c['id'] as num).toInt(): c,
    };
    final cobrados = <Map<String, dynamic>>[];
    // 1.23 (auditoría extra #6): lo anulado no es cobrado del día.
    final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
    // v1.3.4 (ítem 2): columna `fecha` indexada en vez de allMirror.
    for (final p in await LocalDb.instance.pagosDelDia(hoy, soloTelegramId: soloTid)) {
      if (esPagoAnulado(p, anuladosCola)) continue;
      // ARG136-04 (= 136-104): el cobro de un protegido no
      // entra en la lista de un no-dueño — ni su fila, ni su
      // importe en el total, ni su entrada en el agrupado
      // por entrenador (los tres derivan de esta lista).
      // Para el dueño esVistaProtegida es false por diseño.
      final cli = clientePorId[(p['cliente_id'] as num?)?.toInt()];
      if (cli != null && esVistaProtegida(cli)) continue;
      // 1.39 (G10-06, nº 86): la lista y el titular cuentan lo
      // mismo — la mensualidad de una Cuenta a la Casa no es
      // cobro (la vía canónica del total ya la excluye) y las
      // cuentas de prueba no son cobros del negocio (fuera de
      // «Por cobrar» vía vencenHoy). Las VENTAS a Casa no pasan
      // por esta lista y sí suman, como manda la rectificación
      // del 2026-11-23.
      if (cli != null && esCuentaCasa(cli)) continue;
      if (cli != null && esClienteDePrueba(cli)) continue;
      final monto = (p['monto'] as num?)?.toDouble() ?? 0;
      cobrados.add({
        // G-A-03 (1.39): el id viaja en el mapa para que la
        // fila de «Cobros realizados hoy» pueda abrir la ficha.
        'cliente_id': (p['cliente_id'] as num?)?.toInt(),
        'nombre': nombres[p['cliente_id'] as int?] ?? '—',
        'monto': monto,
        'metodo': '${p['metodo'] ?? 'efectivo'}',
        'periodo': '${p['periodo'] ?? 'mensual'}',
        'foto_storage': fotos[p['cliente_id'] as int?],
        // v1.3.2: quién cobró (viene del servidor en data).
        'registrado_por': '${p['registrado_por'] ?? '—'}',
        // F3-28: hora de registro para ordenar y mostrar.
        'creado_en': '${p['creado_en'] ?? ''}',
      });
    }
    // F3-28: orden cronológico, el cobro más reciente
    // primero (antes por monto: el orden cambiaba al cobrar
    // y no decía cuándo pasó cada cosa). Sin hora registrada,
    // desempata el monto como antes.
    cobrados.sort((a, b) {
      final c = '${b['creado_en']}'.compareTo('${a['creado_en']}');
      if (c != 0) return c;
      return (b['monto'] as double).compareTo(a['monto'] as double);
    });
    // v1.3.2: agrupar por entrenador.
    final porEntrenador = <String, Map<String, dynamic>>{};
    for (final c in cobrados) {
      final quien = c['registrado_por'] as String;
      final g = porEntrenador.putIfAbsent(
          quien, () => {'total': 0.0, 'items': <Map<String, dynamic>>[]});
      g['total'] = (g['total'] as double) + (c['monto'] as double);
      (g['items'] as List<Map<String, dynamic>>).add(c);
    }
    // P1#3: los protegidos no aparecen en "Por cobrar hoy" para
    // un no-dueño (esVistaProtegida ya es false para el dueño).
    final porCobrar =
        (await vencenHoy()).where((c) => !esVistaProtegida(c)).toList();
    // 1.39 (G10-06, nº 86): el titular sale de la vía canónica
    // pero excluyendo lo que las listas de esta pantalla ya
    // excluyen: protegidos para el no-dueño (la lista los
    // oculta y el total los sumaba, filtrando su importe) y
    // cuentas de prueba (fuera de «Por cobrar» vía vencenHoy;
    // el total las sumaba).
    final porMetodo = await cobradoHoyPorMetodo(
      soloTelegramId: soloTid,
      excluirProtegidos: !AuthService().isOwner,
      excluirPrueba: true,
    );
    // v1.3.2: pagos diarios por turno y turnos sin reporte.
    final diariosPorTurno = await resumenDiarioPorTurno(hoy, soloTelegramId: soloTid);
    final sinReporte = await turnosSinReporte(hoy, soloTelegramId: soloTid);
    if (mounted) {
      setState(() {
        _cobrados = cobrados;
        _porCobrar = porCobrar;
        // 1.37 (137-08, ADJ-22 F16): el titular «Cobrado hoy»
        // es la suma de su propio desglose (espejo + cola, vía
        // cobradoHoyPorMetodo). Antes salía solo del bucle
        // espejo de pagosDelDia y con un cobro en cola quedaba
        // por debajo del desglose hasta que sincronizaba.
        _totalHoy = (porMetodo['efectivo'] ?? 0) +
            (porMetodo['transferencia'] ?? 0);
        _efectivo = porMetodo['efectivo'] ?? 0;
        _transferencia = porMetodo['transferencia'] ?? 0;
        _sumaIncompleta = noCalculadasCaja;
        _porEntrenador = porEntrenador;
        _diariosPorTurno = diariosPorTurno;
        _turnosSinReporte = sinReporte;
        _cargando = false;
      });
    }
  }

  String _hoyCorto() {
    final n = ahoraHabana();
    return '${n.year.toString().padLeft(4, '0')}-'
        '${n.month.toString().padLeft(2, '0')}-'
        '${n.day.toString().padLeft(2, '0')}';
  }

  /// v1.3.3: carga el resumen mensual para la vista por mes.
  /// v1.3.3 (Argón): si es el mes actual, fusionar los pagos optimistas de
  /// hoy (diariosDeHoy, incluye ops_queue) para que el total del día en la
  /// lista coincida con el detalle.
  /// 1.34 Campo 2 (P-7): el gesto de Mi Día con la regla
  /// de Jc — fresco (≤10 min) solo relee lo local; viejo
  /// baja primero el alcance del día (pagos, diarios,
  /// ventas, adelantos) y luego relee. Sin avisos, como
  /// siempre en esta pantalla.
  Future<void> _refrescarMiDia(
      Future<void> Function() releer) async {
    try {
      await refrescoScopeIron('arqueo');
    } catch (_) {
      // Sin red: se relee lo local igualmente.
    }
    await releer();
  }

  Future<void> _cargarMes() async {
    // 1.36 H-B2 (136-635): red de seguridad como _cargar —
    // un fallo aquí dejaba el spinner eterno (la bandera
    // solo bajaba en el camino feliz).
    try {
      await _cargarMesDatos();
    } catch (e) {
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (mounted) {
        setState(() {
          _falloCarga = true;
          _cargando = false;
        });
      }
    }
  }

  Future<void> _cargarMesDatos() async {
    setState(() => _cargando = true);
    // v1.3.6: filtro por entrenador (null = dueño, ve todo).
    final soloTid = _filtroEntrenador;
    final res = await resumenMensualDiarios(_mesAnio, _mesMes,
        soloTelegramId: soloTid);
    final diasMes = Map<String, double>.from(res['porDia'] as Map? ?? {});
    var totalMes = (res['total'] as num?)?.toDouble() ?? 0;
    final ahora = ahoraHabana();
    if (_mesAnio == ahora.year && _mesMes == ahora.month) {
      final hoyIso = _hoyCorto();
      final hoy = await diariosDeHoy(soloTelegramId: soloTid);
      var totalHoy = 0.0;
      for (final d in hoy) {
        totalHoy += (d['total'] as num?)?.toDouble() ?? 0;
      }
      final anterior = diasMes[hoyIso] ?? 0;
      diasMes[hoyIso] = totalHoy;
      totalMes = totalMes - anterior + totalHoy;
    }
    if (mounted) {
      setState(() {
        _diasMes = diasMes;
        _totalMes = totalMes;
        _cargando = false;
        _falloCarga = false;
      });
    }
  }

  /// v1.3.3: carga el detalle de un día (desglose por turno).
  /// Usa el campo explícito `turno`, NUNCA la hora del pago.
  /// Para hoy incluye los pagos optimistas en cola (diariosDeHoy).
  /// F2G-21 (126-01): el reintento de ESTA vista — Hoy carga
  /// Hoy, Mes carga Mes y el Detalle recarga su día.
  void _reintentarModoActual() {
    if (_modo == 1) {
      _cargarMes();
    } else if (_modo == 2 && _diaDetalle != null) {
      _cargarDiaDetalle(_diaDetalle!);
    } else {
      _cargar();
    }
  }

  Future<void> _cargarDiaDetalle(String fechaIso) async {
    // 136-635: misma red que _cargarMes.
    try {
      await _cargarDiaDetalleDatos(fechaIso);
    } catch (e) {
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (mounted) {
        setState(() {
          _falloCarga = true;
          _cargando = false;
        });
      }
    }
  }

  Future<void> _cargarDiaDetalleDatos(String fechaIso) async {
    setState(() {
      _cargando = true;
      _diaDetalle = fechaIso;
    });
    final esHoy = fechaIso == _hoyCorto();
    // v1.3.6: filtro por entrenador (null = dueño, ve todo).
    final soloTid = _filtroEntrenador;
    final datos = esHoy
        ? await diariosDeHoy(soloTelegramId: soloTid)
        : await diariosDeFecha(fechaIso, soloTelegramId: soloTid);
    // Agrupar por turno explícito.
    final porTurno = <String, List<Map<String, dynamic>>>{
      'mañana': [],
      'tarde': [],
      'noche': [],
    };
    final totales = <String, double>{'mañana': 0, 'tarde': 0, 'noche': 0};
    for (final d in datos) {
      final t = '${d['turno'] ?? 'mañana'}'
          .toLowerCase()
          .replaceAll('manana', 'mañana');
      final key = t == 'tarde' ? 'tarde' : t == 'noche' ? 'noche' : 'mañana';
      porTurno[key]!.add(d);
      totales[key] = totales[key]! +
          ((d['total'] as num?)?.toDouble() ?? 0);
    }
    // Cruzar con turnos_cierre para saber si el turno ya
    // cerró caja (136-636: filtrado por el entrenador de
    // la vista cuando la vista es de un entrenador).
    var cerrados = <String>{};
    try {
      final cierres = await LocalDb.instance.allMirror('turnos_cierre');
      cerrados = turnosCerradosDelDetalle(cierres, fechaIso, soloTid);
    } catch (_) {}
    if (mounted) {
      setState(() {
        _diariosPorTurnoDet = porTurno;
        _totalPorTurnoDet = totales;
        _turnosCerrados = cerrados;
        _cargando = false;
        _falloCarga = false;
      });
    }
  }

  String _nombreMes(int mes) {
    const nombres = [
      '', 'Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio',
      'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre', 'Diciembre'
    ];
    return (mes >= 1 && mes <= 12) ? nombres[mes] : '';
  }

  void _cambiarMes(int delta) {
    var m = _mesMes + delta;
    var a = _mesAnio;
    while (m < 1) {
      m += 12;
      a--;
    }
    while (m > 12) {
      m -= 12;
      a++;
    }
    setState(() {
      _mesMes = m;
      _mesAnio = a;
    });
    _cargarMes();
  }

  /// Días del mes seleccionado con su ISO.
  List<DateTime> _diasDelMes() {
    final ultimo = DateTime(_mesAnio, _mesMes + 1, 0).day;
    return [
      for (var d = 1; d <= ultimo; d++) DateTime(_mesAnio, _mesMes, d)
    ];
  }

  String _isoDe(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  String _nombreDiaCorto(int weekday) {
    const n = ['', 'lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
    return (weekday >= 1 && weekday <= 7) ? n[weekday] : '';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // 1.36 H-B2 (136-635): AppBar de la casa (appBarIron)
      // y título del día con el mes en letra.
      appBar: appBarIron(
        context,
        _modo == 2 && _diaDetalle != null
            ? 'Día ${int.parse(_diaDetalle!.substring(8, 10))} de '
                '${_nombreMes(int.parse(_diaDetalle!.substring(5, 7))).toLowerCase()}'
            : 'Día del gym',
        leading: _modo == 2
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () {
                  setState(() => _modo = 1);
                  _cargarMes();
                },
              )
            : null,
        acciones: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            // F2G-21 (126-03): el gesto de refresco lleva
            // tooltip, como en Pagaron Mes.
            tooltip: 'Actualizar',
            onPressed: _reintentarModoActual,
          ),
        ],
      ),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando mi día…')
          : _falloCarga
              ? EstadoError(
                  titulo: 'No se pudo cargar tu día',
                  detalle: 'La lectura de este teléfono falló: '
                      'los cobros y vencimientos de hoy no se '
                      'pudieron comprobar, así que no se afirma '
                      'que todo esté al día.',
                  // F2G-21 (126-01): reintentar reintenta lo
                  // que falló (Mes o Detalle), no siempre Hoy.
                  onReintentar: _reintentarModoActual,
                )
              : Column(
              children: [
                // v1.3.3: selector Hoy / Mes.
                // DES-PR-09 (aprobada por Jc 2026-11-21):
                // en el detalle de día (modo 2) el selector
                // se oculta — ahí no cambia nada sin salir
                // del detalle; en Hoy/Mes se queda.
                if (_modo != 2)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
                  child: SegmentedButton<int>(
                    // 1.36 H-B2 (136-637): sin check.
                    showSelectedIcon: false,
                                      style: ButtonStyle(
                    // F2G-13: suelo táctil de 48 dp en la llamada.
                    minimumSize:
                        WidgetStateProperty.all(const Size(0, 48)),
                  ),
                  segments: const [
                      ButtonSegment(
                          value: 0,
                          label: Text('Hoy'),
                          icon: Icon(Icons.today_rounded, size: 18)),
                      ButtonSegment(
                          value: 1,
                          label: Text('Por mes'),
                          icon: Icon(Icons.calendar_month_rounded,
                              size: 18)),
                    ],
                    selected: {_modo == 2 ? 1 : _modo},
                    onSelectionChanged: (s) {
                      final v = s.first;
                      setState(() => _modo = v);
                      if (v == 1) {
                        _cargarMes();
                      } else {
                        _cargar();
                      }
                    },
                  ),
                ),
                // 136-157 (reconciliación): fuera la píldora de
                // sync propia de esta pantalla (v1.10.0) — el
                // estado de sync se dice UNA sola vez en toda
                // la app, con el icono de cabecera (regla de
                // Jc); esta era una segunda voz siempre visible.
                Expanded(
                  // 136-637: el cambio de vista cruza.
                  child: AnimatedSwitcher(
                    duration: AppMovimiento.resuelta(
                        context, AppMovimiento.media),
                    child: KeyedSubtree(
                      key: ValueKey('$_modo|$_diaDetalle'),
                      child: _modo == 1
                          ? _vistaMes()
                          : _modo == 2
                              ? _vistaDiaDetalle()
                              : _vistaHoy(),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  /// v1.3.3: vista mensual — selector de mes + lista de días con totales.
  Widget _vistaMes() {
    return RefrescoIron(
      onRefresh: () => _refrescarMiDia(_cargarMes),
      child: ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          // Selector de mes.
          Tarjeta(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left_rounded),
                  onPressed: () => _cambiarMes(-1),
                ),
                Text(
                  '${_nombreMes(_mesMes)} $_mesAnio',
                  style: AppTexto.subtitulo,
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right_rounded),
                  onPressed: () => _cambiarMes(1),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Tarjeta(
            color: AppColores.naranja,
            padding: const EdgeInsets.all(AppEspacio.lg),
            // 1.25 T31: esta cifra cuenta SOLO los pagos
            // diarios (resumenMensualDiarios) y se dice en la
            // propia tarjeta: el «Cobrado hoy» de la otra
            // vista cuenta TODOS los cobros, y sin la
            // etiqueta el mes parecía menor que la suma de
            // sus días justo en la pantalla de cuadrar caja.
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Total del mes',
                        style: AppTexto.secundario.copyWith(
                            color: Colors.white
                                .withValues(alpha: 0.85))),
                    Text('${fmtMonto(_totalMes)} CUP',
                        style: AppTexto.tituloPagina.copyWith(color: Colors.white)),
                  ],
                ),
                const SizedBox(height: 4),
                Text('Solo pagos diarios de este mes',
                    style: AppTexto.minuscula.copyWith(
                        color: Colors.white
                            .withValues(alpha: 0.85))),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const Text('Días del mes', style: AppTexto.subtitulo),
          const SizedBox(height: 8),
          for (final d in _diasDelMes())
            Builder(builder: (context) {
              final iso = _isoDe(d);
              final total = _diasMes[iso] ?? 0;
              final esHoy = iso == _hoyCorto();
              // Solo mostrar días con movimiento o el día actual.
              if (total == 0 && !esHoy) {
                return const SizedBox.shrink();
              }
              return Padding(
                padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                child: Tarjeta(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: esHoy
                          ? AppColores.naranja
                          : AppColores.naranja
                              .withValues(alpha: 0.15),
                      child: Text(
                        '${d.day}',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: esHoy
                              ? Colors.white
                              : AppColores.naranja,
                        ),
                      ),
                    ),
                    title: Text(
                        '${_nombreDiaCorto(d.weekday)} ${d.day} de ${_nombreMes(d.month)}'
                        '${esHoy ? ' (hoy)' : ''}'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${fmtMonto(total)} CUP',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(width: 4),
                        Icon(Icons.chevron_right_rounded,
                            color:
                                AppColores.textoSecundario(context)),
                      ],
                    ),
                    onTap: () {
                      setState(() => _modo = 2);
                      _cargarDiaDetalle(iso);
                    },
                  ),
                ),
              );
            }),
          if (_diasMes.isEmpty)
            Tarjeta(
              child: Text(
                'Sin pagos diarios este mes.',
                textAlign: TextAlign.center,
                style: AppTexto.secundario.copyWith(
                    color:
                        AppColores.textoSecundario(context)),
              ),
            ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  /// v1.3.3: detalle de un día — desglose por turno explícito.
  Widget _vistaDiaDetalle() {
    // 1.25 T119 (F3-18): el canon de franjas solo conoce
    // mañana y tarde (franjaDeInstante): la «noche» era una
    // tarjeta fija casi siempre vacía. Ahora las tarjetas
    // salen de lo que el día TRAE: mañana y tarde siempre (son
    // las franjas del gym), y cualquier otra clave guardada
    // (p. ej. «noche» en datos viejos) solo si tiene pagos o
    // cierre — nunca se esconde un dato, nunca se pinta una
    // tarjeta fantasma.
    final turnos = <String>[
      'mañana',
      'tarde',
      for (final t in _diariosPorTurnoDet.keys)
        if (t != 'mañana' &&
            t != 'tarde' &&
            ((_diariosPorTurnoDet[t] ?? []).isNotEmpty ||
                _turnosCerrados.contains(t)))
          t,
    ];
    const nombres = {'mañana': 'Mañana', 'tarde': 'Tarde', 'noche': 'Noche'};
    return RefrescoIron(
      onRefresh: () =>
          _refrescarMiDia(() => _cargarDiaDetalle(_diaDetalle!)),
      child: ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          for (final t in turnos)
            Builder(builder: (context) {
              final items = _diariosPorTurnoDet[t] ?? [];
              final total = _totalPorTurnoDet[t] ?? 0;
              final cerrado = _turnosCerrados.contains(t);
              // Agrupar por quién reportó.
              final porQuien = <String, List<Map<String, dynamic>>>{};
              for (final d in items) {
                final q =
                    '${d['registrado_por_nombre'] ?? '—'}';
                porQuien.putIfAbsent(q, () => []).add(d);
              }
              return Padding(
                padding: const EdgeInsets.only(bottom: AppEspacio.md),
                child: Tarjeta(
                  child: ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    initiallyExpanded: items.isNotEmpty,
                    leading: Icon(
                      t == 'mañana'
                          ? Icons.wb_sunny_rounded
                          : t == 'tarde'
                              ? Icons.wb_twilight_rounded
                              : Icons.nightlight_rounded,
                      color: AppColores.textoSecundario(context),
                    ),
                    title: Row(
                      children: [
                        Text(nombres[t] ?? t,
                            style: const TextStyle(
                                fontWeight: FontWeight.w600)),
                        const SizedBox(width: 8),
                        if (cerrado)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: AppEspacio.sm, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.green
                                  .withValues(alpha: 0.15),
                              borderRadius:
                                  BorderRadius.circular(AppRadio.md),
                            ),
                            child: Text('Caja cerrada',
                                style: AppTexto.metadato.copyWith(color: Colors.green, fontWeight: FontWeight.w600)),
                          ),
                      ],
                    ),
                    subtitle: Text(
                        '${items.length} pagos · ${porQuien.keys.join(', ')}'),
                    trailing: Text(
                      '${fmtMonto(total)} CUP',
                      style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: AppColores.naranja),
                    ),
                    children: [
                      if (items.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(
                              vertical: AppEspacio.sm),
                          child: Text('Sin pagos en este turno.',
                              style: AppTexto.secundario),
                        )
                      else
                        for (final q in porQuien.entries) ...[
                          Padding(
                            padding: const EdgeInsets.only(
                                top: AppEspacio.sm, bottom: AppEspacio.xs),
                            child: Row(
                              children: [
                                const Icon(Icons.person_outline_rounded,
                                    size: 16,
                                    color: Colors.grey),
                                const SizedBox(width: 4),
                                Text('Reportó: ${q.key}',
                                    style: AppTexto.secundario.copyWith(fontWeight: FontWeight.w600)),
                              ],
                            ),
                          ),
                          for (final d in q.value)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                  '${(d['cantidad'] as num?)?.toInt() ?? 0} pagos diarios'
                                  '${(d['es_optimista'] == true) ? ' ⏳' : ''}'),
                              subtitle: Text(
                                  '${d['hora'] ?? ''} ${d['nota'] ?? ''}'
                                      .trim()),
                              trailing: Text(
                                  '${fmtMonto((d['total'] as num?)?.toDouble() ?? 0)} CUP'),
                            ),
                        ],
                    ],
                  ),
                ),
              );
            }),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  /// Vista original del día actual (Hoy).
  Widget _vistaHoy() {
    return RefrescoIron(
      onRefresh: () => _refrescarMiDia(_cargar),
      child: _contenidoHoy(),
    );
  }

  /// F3-28: « · 10:24» con la hora Habana del registro, o
  /// vacío si el cobro no trae marca temporal.
  String _horaCobro(Map<String, dynamic> c) {
    final ts = DateTime.tryParse('${c['creado_en'] ?? ''}');
    if (ts == null) return '';
    final h = aHabana(ts);
    final hh = h.hour.toString().padLeft(2, '0');
    final mm = h.minute.toString().padLeft(2, '0');
    return ' · $hh:$mm';
  }

  Widget _contenidoHoy() {
    return ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: [
                  // F3-28: sin SyncBanner aquí — el estado
                  // de sync se dice una sola vez en la app,
                  // con el icono de cabecera (136-157 retiró
                  // también la píldora que esta pantalla
                  // llevaba); dos indicadores a la vez
                  // sobraban.
                  Tarjeta(
                    color: AppColores.naranja,
                    padding: const EdgeInsets.all(AppEspacio.lg),
                    child: Column(
                      children: [
                        Text('Cobrado hoy',
                            style: AppTexto.secundario.copyWith(
                                color: Colors.white.withValues(
                                    alpha: 0.85))),
                        // 1.36 H-B2 (136-640): el total de
                        // la cabecera de marca cuenta hasta
                        // su valor.
                        MontoAnimado(
                          valor: _totalHoy,
                          formato: (v) => '${fmtMonto(v)} CUP',
                          style: AppTexto.display.copyWith(
                              color: Colors.white),
                        ),
                        const SizedBox(height: 4),
                        // F3-18: los dos montos van
                        // etiquetados (antes «$X · $Y» sin
                        // decir cuál era efectivo).
                        Text(
                            // F2G-21 (126-18): métodos deletreados,
                            // como la lista los nombra.
                            '${_cobrados.length} cobros · '
                            'Efectivo ${fmtMonto(_efectivo)} · '
                            'Transferencia ${fmtMonto(_transferencia)}',
                            style: AppTexto.minuscula.copyWith(
                                color: Colors.white.withValues(
                                    alpha: 0.85))),
                        // F2G-21 (126-04): si el total canónico y
                        // la lista visible no coinciden (cobros
                        // en cola aún sin reflejar), la diferencia
                        // se NOMBRA en el héroe, no se esconde.
                        if ((_totalHoy -
                                    _cobrados.fold<double>(
                                        0,
                                        (a, c) =>
                                            a +
                                            (c['monto'] as double)))
                                .abs() >
                            0.009)
                          Text(
                              'Incluye ${fmtMonto(_totalHoy - _cobrados.fold<double>(0, (a, c) => a + (c['monto'] as double)))} CUP '
                              'de cobros aún sin reflejar en la lista de abajo.',
                              style: AppTexto.minuscula.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700)),
                        // 1.25 T31: el hoy cuenta TODOS los
                        // cobros (no solo los diarios): se
                        // dice aquí, espejo de la etiqueta del
                        // «Total del mes».
                        Text(
                            'Todos los cobros de hoy, '
                            'no solo los diarios',
                            style: AppTexto.minuscula.copyWith(
                                color: Colors.white.withValues(
                                    alpha: 0.85))),
                        // Yunque B (YB-TRA-08): desglose
                        // incompleto, avisado en la misma
                        // tarjeta que presenta las cifras.
                        if (_sumaIncompleta > 0)
                          Text(
                              '⚠ $_sumaIncompleta operación(es) '
                              'no se pudieron sumar: el desglose '
                              'puede estar incompleto',
                              style: AppTexto.minuscula.copyWith(
                                  color: Colors.white)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  // v1.3.2: aviso de turnos sin reporte de caja.
                  if (_turnosSinReporte.isNotEmpty)
                    Padding(
                      padding:
                          const EdgeInsets.only(bottom: AppEspacio.md),
                      child: Tarjeta(
                        color: AppColores.alerta,
                        child: Row(
                          children: [
                            const Icon(Icons.warning_amber_rounded,
                                color: Colors.white),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Sin reporte de caja: turno ${_turnosSinReporte.join(' y ')}.',
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight:
                                        FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  // v1.3.2: pagos diarios por turno.
                  const Text('Pagos diarios por turno',
                      style: AppTexto.subtitulo),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (final t in ['mañana', 'tarde'])
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(
                                right: t == 'mañana'
                                    ? 8
                                    : 0),
                            child: Tarjeta(
                              child: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  Text(
                                      t == 'mañana'
                                          ? 'Mañana'
                                          : 'Tarde',
                                      style: AppTexto
                                          .secundario),
                                  Text(
                                    '${fmtMonto(_diariosPorTurno[t]?['total'] ?? 0)} CUP',
                                    style: AppTexto.titulo,
                                  ),
                                  Text(
                                      '${(_diariosPorTurno[t]?['cantidad'] ?? 0).toInt()} pagos'),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  // v1.3.2: cobrado por entrenador.
                  const Text('Cobrado por entrenador',
                      style: AppTexto.subtitulo),
                  const SizedBox(height: 8),
                  if (_porEntrenador.isEmpty)
                    Tarjeta(
                      child: Text(
                          'Sin cobros por entrenador hoy.',
                          textAlign: TextAlign.center,
                          style: AppTexto.secundario.copyWith(
                              color: AppColores
                                  .textoSecundario(context))),
                    )
                  else
                    for (final e
                        in _porEntrenador.entries)
                      Padding(
                        padding:
                            const EdgeInsets.only(bottom: AppEspacio.sm),
                        child: Tarjeta(
                          child: ExpansionTile(
                            tilePadding: EdgeInsets.zero,
                            title: Text(
                              e.key,
                              style: const TextStyle(
                                  fontWeight:
                                      FontWeight.w600),
                            ),
                            // 1.36 H-B2 (136-638): el desglose
                            // se anuncia colapsado tras su
                            // «ver detalle».
                            subtitle: Text(
                              '${(e.value['items'] as List).length} cobros · ver detalle',
                              style: AppTexto.metadato,
                            ),
                            trailing: Text(
                              '${fmtMonto(e.value['total'] as double)} CUP',
                              style: const TextStyle(
                                  fontWeight:
                                      FontWeight.bold,
                                  color:
                                      AppColores.naranja),
                            ),
                            children: [
                              for (final c in (e.value['items']
                                      as List<
                                          Map<String,
                                              dynamic>>))
                                ListTile(
                                  dense: true,
                                  contentPadding:
                                      EdgeInsets.zero,
                                  title: Text(
                                      '${c['nombre']}'),
                                  subtitle: Text(
                                      etiquetaPeriodo(
                                          c)),
                                  trailing: Text(
                                      '${fmtMonto(c['monto'])} CUP'),
                                ),
                            ],
                          ),
                        ),
                      ),
                  const SizedBox(height: 16),
                  const Text('Cobros realizados hoy',
                      style: AppTexto.subtitulo),
                  const SizedBox(height: 8),
                  if (_cobrados.isEmpty)
                    Tarjeta(
                      child: Text(
                          'Aún no hay cobros registrados hoy.',
                          textAlign: TextAlign.center,
                          style: AppTexto.secundario.copyWith(
                              color: AppColores
                                  .textoSecundario(context))),
                    )
                  else
                    for (final c in _cobrados)
                      Padding(
                        padding:
                            const EdgeInsets.only(bottom: AppEspacio.sm),
                        child: Tarjeta(
                          padding: EdgeInsets.zero,
                          child: ListTile(
                            // G-A-03 (1.39): la fila abre la
                            // ficha; sin id conocido, sin destino.
                            onTap: (c['cliente_id'] as num?)
                                        ?.toInt() ==
                                    null
                                ? null
                                : () => _abrirFicha(
                                    (c['cliente_id'] as num).toInt()),
                            leading: _FotoMini(
                              fotoStorage:
                                  c['foto_storage'] as String?,
                              fallback: Icon(
                                (c['metodo'] as String) ==
                                        'transferencia'
                                    ? Icons.smartphone_rounded
                                    : Icons.payments_rounded,
                                size: 22,
                                color: AppColores.textoSecundario(context),
                              ),
                            ),
                            title: Text('${c['nombre']}'),
                            subtitle: Text(
                                // F3-28: período · método · hora
                                // siempre en texto (antes el
                                // método solo se veía en el icono
                                // cuando la fila no tenía foto, y
                                // la hora no se veía nunca).
                                '${etiquetaPeriodo(c)} · '
                                '${c['metodo'] == 'transferencia' ? 'Transferencia' : 'Efectivo'}'
                                '${_horaCobro(c)}'),
                            trailing: Text(
                              '${fmtMonto(c['monto'])} CUP',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: AppColores.naranja),
                            ),
                          ),
                        ),
                      ),
                  const SizedBox(height: 16),
                  Text(
                      'Por cobrar hoy (${_porCobrar.length})',
                      style: AppTexto.subtitulo),
                  const SizedBox(height: 8),
                  if (_porCobrar.isEmpty)
                    // 1.36 H-B2 (136-640): el vacío con el
                    // componente de la casa.
                    const EstadoVacio(
                      icono: Icons.check_circle_rounded,
                      titulo: 'Nadie vence hoy',
                      subtitulo: 'Todo al día.',
                    )
                  else
                    for (final c in _porCobrar)
                      Padding(
                        padding:
                            const EdgeInsets.only(bottom: AppEspacio.sm),
                        child: Tarjeta(
                          padding: EdgeInsets.zero,
                          child: ListTile(
                            // G-A-03 (1.39): la fila abre la
                            // ficha (la fila de vencenHoy trae
                            // su id de cliente).
                            onTap: (c['id'] as num?)?.toInt() == null
                                ? null
                                : () => _abrirFicha(
                                    (c['id'] as num).toInt()),
                            leading: _FotoMini(
                              fotoStorage:
                                  c['foto_storage'] as String?,
                              fallback: const Icon(
                                  Icons.warning_amber_rounded,
                                  color: AppColores.alerta),
                            ),
                            title:
                                Text('${c['nombre'] ?? '—'}'),
                            subtitle: Text(
                                'Vence hoy · ${fmtFecha(c['pagado_hasta'] as String?)}'),
                          ),
                        ),
                      ),
                  const SizedBox(height: 24),
      ],
    );
  }
}

/// Miniatura de foto del cliente (v1.0.13).
class _FotoMini extends StatefulWidget {
  final String? fotoStorage;
  final Widget fallback;
  const _FotoMini({required this.fotoStorage, required this.fallback});

  @override
  State<_FotoMini> createState() => _FotoMiniState();
}

class _FotoMiniState extends State<_FotoMini> {
  File? _foto;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void didUpdateWidget(covariant _FotoMini oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fotoStorage != widget.fotoStorage) {
      setState(() => _foto = null);
      _cargar();
    }
  }

  Future<void> _cargar() async {
    final rutaObjetivo = widget.fotoStorage;
    final f = await FotoCache.instance.enCache(rutaObjetivo);
    if (mounted && widget.fotoStorage == rutaObjetivo) {
      setState(() => _foto = f);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_foto == null) return widget.fallback;
    // 1.36 H-B2 (136-638): la miniatura se anuncia como
    // foto del cliente.
    return Semantics(
      image: true,
      label: 'Foto del cliente',
      child: ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: Image.file(
        _foto!,
        width: 40,
        height: 40,
        fit: BoxFit.cover,
        // 1.34 Campo 2 (P-1): width/height de layout no
        // acotan la decodificación; cacheWidth sí.
        cacheWidth:
            (80 * MediaQuery.devicePixelRatioOf(context)).round(),
      ),
      ),
    );
  }
}
