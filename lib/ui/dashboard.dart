/// 📊 Dashboard: resumen del negocio de un vistazo.
///
/// Ingresos de hoy / últimos 7 días / mes, activos vs vencidos y
/// pendiente a entregar por entrenador.
library;

import 'dart:async';

import '../app_log.dart';
import '../errores_sync.dart';
import 'package:flutter/material.dart';

import '../negocio.dart';
import '../auth.dart';
import '../cliente_protegido.dart';
import '../conciliacion.dart';
import '../diferencias_caja.dart';
import '../invitados.dart';
import '../nomina_total.dart';
import '../permisos_entrenador.dart';
import '../permisos_visibilidad.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'arqueo.dart';
import 'diseno.dart';
import 'componentes.dart';
import 'hoja_accion.dart';
import 'buscar.dart';
import 'conciliacion.dart';
import 'skeleton.dart';
import 'cumpleanos.dart';
import 'diferencias_caja.dart';
import 'listas.dart';
import 'suplementos.dart';
import 'widgets.dart';
import 'detalle_pendiente.dart';
import 'invitados.dart';
import 'comparativa_entrenadores.dart';

/// La fila de utilidad del balance (1.25 T06).
///
/// Con la nómina proyectada calculada, la «Utilidad neta
/// real» la descuenta: antes la fila titular era
/// ingresos − gastos aunque la nómina saliera dos líneas
/// encima, y hacía falta una segunda fila «estimada tras
/// nómina» para la cifra verdadera. Sin nómina calculada
/// (el cálculo falló o aún no llegó), la fila se etiqueta
/// con honestidad «Utilidad antes de nómina».
({String etiqueta, double valor}) filaUtilidadBalance({
  required double ingresos,
  required double gastos,
  required double? nominaProy,
}) {
  if (nominaProy != null) {
    return (
      etiqueta: 'Utilidad neta real',
      valor: ingresos - gastos - nominaProy,
    );
  }
  return (
    etiqueta: 'Utilidad antes de nómina',
    valor: ingresos - gastos,
  );
}

/// 1.50 A7b-20 (PURO): ordenación de las filas de «Hoy
/// hay que…» por severidad, ESTABLE: dentro de la misma
/// severidad manda el orden de inserción (el `sort` de
/// Dart no es estable). Se aplica JUSTO antes de pintar,
/// tras la última inserción, para honrar F2F-26 sobre
/// TODAS las filas (antes el sort corría a mitad y las
/// filas añadidas después —vencen hoy, por comprobar,
/// diferencias, cumpleaños, stock bajo— quedaban fuera
/// del orden prometido).
List<(int, T)> ordenarFilasSeveridad<T>(List<(int, T)> filas) {
  final decoradas = [
    for (var i = 0; i < filas.length; i++) (filas[i].$1, i, filas[i].$2)
  ];
  decoradas.sort((a, b) {
    final porSeveridad = a.$1.compareTo(b.$1);
    return porSeveridad != 0 ? porSeveridad : a.$2.compareTo(b.$2);
  });
  return [for (final d in decoradas) (d.$1, d.$3)];
}

  class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  bool _cargando = true;
  bool _falloCarga = false;
  double _hoy = 0;
  double _semana = 0;
  double _mes = 0;
  double _mesAnterior = 0;
  double _proyeccion = 0;
  Map<String, double> _porMetodo = {};
  Map<String, double> _porTipo = {};
  Map<String, Map<String, dynamic>> _mejorPeor = {};
  int _activos = 0;
  int _morosos = 0;
  // 1.32 (Compuertas, fila X-1): desglose de morosos de
  // +30 días, para que «vencidos» abra la pestaña que
  // promete (ver _tabVencidos).
  int _atras30 = 0;
  int _porVencer = 0;
  double _gastosMes = 0;
  int _nuevos = 0;
  List<Map<String, dynamic>> _ranking = [];
  int _inactivos = 0;
  List<Map<String, dynamic>> _pend = [];
  List<Map<String, dynamic>> _ultimos7 = [];
  List<Map<String, dynamic>> _ultimos30 = [];
  String _periodoGrafico = '7'; // 7 | 30
  // Dashboard 1.19 (H1/Q6 Argón): urgencias del bloque superior,
  // balance y fila Plus/Casa. _nominaProy queda en null hasta que
  // el cálculo devuelve un número (nunca se muestra un neto
  // inventado); _plusVigentes null = sin dato (sin red o la
  // RPC de resumen no respondió), la fila lo omite. Su fuente
  // es invitados_resumen().plus (F12-G142), no un conteo local.
  int _vencenHoy = 0;
  int _cumpleHoy = 0;
  double? _nominaProy;
  int _casaActivas = 0;
  List<Map<String, dynamic>> _stockBajo = [];
  List<Map<String, dynamic>> _turnosOlvidados = [];
  int? _plusVigentes;
  // T4 (1.20): transferencias por transferencia sin comprobar
  // (pendientes + con problema) para el bloque «Hoy hay que…».
  int _porComprobar = 0;
  // T5 (1.20): expedientes de diferencia de caja abiertos del
  // dueño (FIN-23 de Argón: faltaba su fila en «Hoy hay que…»).
  int _diferenciasAbiertas = 0;
  // T5 (1.20): expedientes de diferencia del entrenador
  // (su vista de transparencia en «Mi panel»).
  List<Map<String, dynamic>> _misDiferencias = [];
  // (M2-BC C2) día seleccionado en el gráfico de ingresos
  // y su desglose para la burbuja (null = calculando).
  String? _diaSel;
  ({
    double efectivo,
    double transferencia,
    double diario,
    double suplementos,
    double servicios,
    // 1.50 (A3b-22): el cajón de métodos desconocidos
    // viaja en el resumen del día.
    double sinMetodoValido,
    double total,
    int movimientos,
  })? _detalleSel;

  /// 1.36 H-C3 (136-1029, GF-065): la lectura del día
  /// seleccionado falló (la burbuja lo dice, no «Calculando…»).
  bool _falloDetalleDia = false;

  // Vista por rol (v1.2): el entrenador ve solo sus propios números.
  final _auth = AuthService();
  bool get _esDueno => _auth.isOwner;

  /// 1.32 (Compuertas, fila X-1 — la D-3 del barrido de la
  /// 1.31 seguía viva): la pestaña de Listas que promete la
  /// cifra «vencidos». La cifra cuenta a TODOS los morosos
  /// (morosos()); el destino lo dicta el oráculo compartido
  /// urgenciaVencimientos (el mismo de Home): con atrasados
  /// de +30 días se abre SU pestaña (3); solo leves, la de
  /// −30 días (2). Antes ambos toques abrían siempre la 2 y
  /// los peores quedaban fuera de la vista prometida.
  int get _tabVencidos => urgenciaVencimientos(
        atrasLeve: (_morosos - _atras30).clamp(0, _morosos),
        atras30: _atras30,
      ).tabInicial;
  // Campos de la vista del entrenador.
  double _miHoy = 0;
  double _miSemana = 0;
  double _miMes = 0;
  double _miPendCup = 0;
  double _miPendUsd = 0;
  Map<String, double> _miPorMetodo = {};
  Map<String, double> _miPorTipo = {};
  Map<String, Map<String, dynamic>> _miMejorPeor = {};
  // Dashboard 1.19 (H5 Argón): «Hoy en sala» del entrenador
  // (nombres ya filtrados por protegidos). _salaCargada evita
  // mostrar el bloque vacío antes de la primera carga.
  List<String> _cumpleHoyNombres = [];
  List<String> _vencenHoyNombres = [];
  bool _salaCargada = false;

  /// 1.50 (B1b-07): hay sala que contar solo si alguna de las
  /// dos listas trae nombres; en vacío ni encabezado ni tarjeta.
  bool get _haySala =>
      _cumpleHoyNombres.isNotEmpty || _vencenHoyNombres.isNotEmpty;
  // 1.39 (G10-05, nº 84): ¿alguna carga del entrenador ha
  // completado SIN fallos de lectura? Hasta que una lo haga,
  // un fallo en «seguro» marca _falloCarga: los valores que se
  // pintan serían los iniciales en cero, no datos viejos reales.
  bool _entrenadorCargoBien = false;

  static const naranja = AppColores.naranja;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  // Versión de carga (panel 2026-10-21): una recarga nueva invalida
  // el resultado de cualquier carga anterior aún en vuelo, para que
  // datos viejos no sobrescriban datos frescos. `_cargando` solo
  // gobierna la PRIMERA carga (spinner de pantalla completa); las
  // recargas conservan los datos visibles y el scroll.
  int _versionCarga = 0;

  /// 1.50 (A7b-23): el panel lee el rol y los permisos
  /// DIRECTO en build (AuthService/PermisosEntrenador no
  /// son escuchables): si la foto de permisos aún no había
  /// cargado al montar el panel, cuando termina de cargar
  /// se repinta — antes el panel abierto no reaccionaba
  /// (p. ej. «Ver cifras» revocado o concedido con el panel
  /// a la vista quedaba como estaba hasta remontarlo).
  Future<void> _repintarAlCargarPermisos(int v) async {
    if (PermisosEntrenador().cargado) return;
    try {
      await PermisosEntrenador().cargar();
    } catch (_) {}
    if (mounted && v == _versionCarga) setState(() {});
  }

  Future<void> _cargar() async {
    final v = ++_versionCarga;
    unawaited(_repintarAlCargarPermisos(v));
    try {
      if (!_esDueno) {
        await _cargarEntrenador(v);
        return;
      }
      final mesIso = hoyHabanaIso().substring(0, 7);
      // H2 (Argón): las 17 lecturas en serie pasan a 3 esperas
      // lanzadas a la vez (ingresos / clientes / novedades del
      // dashboard); dentro de cada grupo las lecturas corren en
      // paralelo. NO se añaden consultas nuevas en serie.
      // (M2-A A11) las diez cifras de ingresos salen de UNA
      // foto de una pasada por tabla (fotoIngresosDashboard),
      // no de diez funciones que re-escaneaban los espejos.
      final fIngresos = fotoIngresosDashboard();
      final fClientes = Future.wait([
        // 1.49 (A3b-02): activos y morosos de UNA sola lectura
        // del padrón (resumenActivosMorosos, con los predicados
        // exactos de activosCount/morosos): antes cada contador
        // releía _activos() por su cuenta.
        resumenActivosMorosos(),
        // Una sola lectura particionada (ver nota en negocio.dart):
        // por vencer (sin hoy) + vencen hoy, sin 2ª consulta.
        vencimientosResumen(dias: 3),
        gastosDelMes(mesIso),
        nuevosEsteMes(),
        rankingEntrenadores(),
        inactivosCount(),
        pendientePorEntrenador(),
        // 1.32 (Compuertas, fila X-1): el desglose +30 días
        // viaja en la MISMA foto paralela (sin lecturas en
        // serie nuevas): es subconjunto exacto de morosos().
        atrasados(masDe30: true),
      ]);
      final fNovedades = Future.wait([
        // Un fallo del pre-cálculo de nómina no puede tumbar todo
        // el panel: degrada a null y se conserva el valor anterior.
        totalNetoNominaMes(mesIso).catchError((_) => null),
        cumpleanosHoyCount(),
        cuentasCasaActivasCount(),
        alertasStockBajo(),
        turnosAbiertosAyer(),
        // INV-RESTOS-G142 (F12): los Plus vigentes salen de
        // invitados_resumen().plus — la MISMA fuente que la
        // lista de invitados —, no de contar la página de
        // listar() (sobrecontaba a los convertidos con Plus).
        // resumen() degrada a null sin lanzar: la fila se
        // omite y se conserva el valor anterior.
        InvitadosService().resumen().then((r) => r?.plus),
        // T4 (1.20): transferencias por comprobar del dueño.
        // Un fallo degrada a -1 y se conserva el valor anterior.
        ConciliacionService.instance
            .conteoPorComprobar()
            .catchError((_) => -1),
        // T5 (1.20): diferencias de caja abiertas del dueño
        // (FIN-23 de Argón). Misma degradación a -1.
        DiferenciasCajaService.instance
            .conteoAbiertas()
            .catchError((_) => -1),
      ]);
      // Panel Terra B2: cada grupo se espera por separado. Un fallo
      // en un grupo ya no tumba los otros dos: el grupo que falló
      // conserva los valores anteriores y los demás se aplican.
      FotoIngresos? ing;
      List<dynamic>? cli;
      List<dynamic>? nov;
      try {
        ing = await fIngresos;
      } catch (_) {}
      try {
        cli = await fClientes;
      } catch (_) {}
      // 1.50 (A7b-18): la conversión de `cli` se hace ANTES
      // del setState y es TOLERANTE por campo (como la de
      // novedades): antes los casts estrictos cli[0..7]
      // corrían DENTRO del setState y un cast que lanzaba a
      // mitad dejaba los campos de ingresos ya mutados y los
      // de clientes a medias. Un campo con forma inesperada
      // conserva su valor anterior; los demás se aplican.
      ({
        int activos,
        int morosos,
        int porVencer,
        int vencenHoy,
        double gastosMes,
        int nuevos,
        List<Map<String, dynamic>> ranking,
        int inactivos,
        List<Map<String, dynamic>> pend,
        int atras30,
      })? cliTol;
      if (cli != null && cli.length > 7) {
        try {
          final c0 = cli[0];
          final c1 = cli[1];
          List<Map<String, dynamic>>? listaTolCli(dynamic x) {
            if (x is! List) return null;
            try {
              return [
                for (final e in x) Map<String, dynamic>.from(e as Map),
              ];
            } catch (_) {
              return null;
            }
          }

          final rankingTol = listaTolCli(cli[4]);
          final pendTol = listaTolCli(cli[6]);
          if (c0 is ({int activos, int morosos}) &&
              c1 is ({
                List<Map<String, dynamic>> porVencer,
                List<Map<String, dynamic>> vencenHoy
              }) &&
              rankingTol != null &&
              pendTol != null &&
              cli[7] is List) {
            cliTol = (
              activos: c0.activos,
              morosos: c0.morosos,
              porVencer: c1.porVencer.length,
              vencenHoy: c1.vencenHoy.length,
              gastosMes: (cli[2] as num?)?.toDouble() ?? _gastosMes,
              nuevos: (cli[3] as num?)?.toInt() ?? _nuevos,
              ranking: rankingTol,
              inactivos: (cli[5] as num?)?.toInt() ?? _inactivos,
              pend: pendTol,
              atras30: (cli[7] as List).length,
            );
          }
        } catch (_) {
          cliTol = null;
        }
      }
      if (mounted && v == _versionCarga) {
        setState(() {
          if (ing != null) {
            _hoy = ing.hoy;
            _semana = ing.semana;
            _mes = ing.mes;
            _mesAnterior = ing.mesAnterior;
            _proyeccion = ing.proyeccion;
            _porMetodo = ing.porMetodo;
            _porTipo = ing.porTipo;
            _mejorPeor = ing.mejorPeor;
            _ultimos7 = ing.ultimos7;
            _ultimos30 = ing.ultimos30;
          }
          if (cliTol != null) {
            // 1.50 (A7b-18): se aplica la foto YA convertida
            // fuera del setState; ningún cast corre aquí.
            _activos = cliTol.activos;
            _morosos = cliTol.morosos;
            // H3: la estadística sigue siendo el total 3d (sin hoy);
            // el subtítulo «N hoy» sale del mismo resumen.
            _porVencer = cliTol.porVencer;
            _vencenHoy = cliTol.vencenHoy;
            _gastosMes = cliTol.gastosMes;
            _nuevos = cliTol.nuevos;
            _ranking = cliTol.ranking;
            _inactivos = cliTol.inactivos;
            _pend = cliTol.pend;
            _atras30 = cliTol.atras30;
          }
          _cargando = false;
          // G-A-01: si AMBOS grupos vinieron null (fallo de
          // lectura en los dos), la carga falló y el banner
          // lo dice también en la vista del dueño.
          // 1.39 (G10-05, nº 84): basta que caiga CUALQUIERA de
          // los dos grupos: si falla clientes y no ingresos, el
          // panel pintaba 0 activos y 0 gastos (inflando la
          // utilidad) como si fuera verdad, sin aviso.
          // 1.50 (A7b-18): una foto de clientes que llegó
          // pero no se pudo convertir cuenta como grupo
          // caído a efectos del aviso.
          _falloCarga = ing == null || cliTol == null;
        });
      }
      // Campo 2026-11-02 (1.22): las novedades se aplican en
      // una SEGUNDA pintura. El grupo incluye la única lectura
      // de red del panel (Plus vigentes por RPC de Invitados):
      // con la conexión colgada, la primera pintura ya salió
      // con los datos locales y el panel no queda en
      // «Cargando panel…» (y la RPC de lectura ahora tiene
      // timeout en InvitadosService).
      try {
        nov = await fNovedades;
      } catch (_) {}
      if (mounted && v == _versionCarga && nov != null) {
        final novedades = nov;
        // 1.36 H-C3 (136-1028, GF-064): conversión TOLERANTE
        // índice a índice y aplicación por separado: un
        // índice con forma inesperada conserva su valor
        // anterior y NO aborta las demás novedades (antes un
        // solo cast estricto tumbaba el grupo entero y las
        // urgencias quedaban viejas).
        int? intTol(int i) =>
            novedades.length > i ? (novedades[i] as num?)?.toInt() : null;
        List<Map<String, dynamic>>? listaTol(
            int i, List<Map<String, dynamic>> anterior) {
          if (novedades.length <= i) return anterior;
          final v = novedades[i];
          if (v is! List) return anterior;
          try {
            return [
              for (final e in v)
                Map<String, dynamic>.from(e as Map),
            ];
          } catch (_) {
            return anterior;
          }
        }

        setState(() {
          // (M2-A A11) si el precálculo falló, la nómina
          // anterior NO se conserva (podía ser de otro mes y
          // la fila seguía diciendo «Utilidad neta real»):
          // null devuelve la etiqueta honesta «antes de
          // nómina» de filaUtilidadBalance.
          _nominaProy = novedades.isNotEmpty
              ? (novedades[0] as num?)?.toDouble()
              : null;
          _cumpleHoy = intTol(1) ?? _cumpleHoy;
          _casaActivas = intTol(2) ?? _casaActivas;
          _stockBajo = listaTol(3, _stockBajo) ?? _stockBajo;
          _turnosOlvidados =
              listaTol(4, _turnosOlvidados) ?? _turnosOlvidados;
          _plusVigentes = intTol(5) ?? _plusVigentes;
          final porComprobarT4 = intTol(6);
          if (porComprobarT4 != null && porComprobarT4 >= 0) {
            _porComprobar = porComprobarT4;
          }
          final diferenciasT5 = intTol(7);
          if (diferenciasT5 != null && diferenciasT5 >= 0) {
            _diferenciasAbiertas = diferenciasT5;
          }
        });
      }
      // 1.50 (A7b-19): si el grupo de novedades falló
      // entero (nov == null), el panel lo DICE con la misma
      // bandera de siempre — antes no había setState ni
      // _falloCarga nuevo y las novedades (nómina
      // proyectada, diferencias, Plus) quedaban viejas en
      // silencio como si estuvieran verificadas.
      if (mounted && v == _versionCarga && nov == null) {
        setState(() {
          _falloCarga = true;
          // 20×20 T2 · S01-62: la nómina proyectada vieja
          // tampoco se conserva cuando el grupo entero
          // falló (la misma regla A11 del fallo dentro
          // del grupo): si no, el balance seguía diciendo
          // «Utilidad neta real» descontando una nómina
          // no verificada en esta carga.
          _nominaProy = null;
        });
      }
    } catch (e) {
      // Un fallo de lectura no debe dejar el spinner eterno ni
      // borrar lo ya mostrado: se conserva el estado anterior.
      // (1.36 H-B4 136-1027) y se DICE: banner de error con
      // reintento (antes el panel quedaba en ceros mudos si
      // era la primera carga).
      AppLog.error('ui', 'dashboard_carga_fallo', d: '$e');
      if (mounted && v == _versionCarga) {
        setState(() {
          _cargando = false;
          _falloCarga = true;
        });
      }
    }
  }

  /// Carga los números propios del entrenador (dashboard por rol, v1.2).
  Future<void> _cargarEntrenador(int v) async {
    // §14 (1.20): degradación POR MÉTRICA. Antes las nueve
    // lecturas compartían un solo try: si una fallaba (p. ej.
    // pendienteEntrega), el panel entero quedaba sin cifras
    // aunque las demás estuvieran bien. Ahora cada lectura
    // conserva su valor anterior si falla (mismo patrón que
    // las diferencias T5 y los índices del panel del dueño).
    // 1.39 (G10-05, nº 84): la degradación conserva el valor
    // anterior, pero el fallo se ANOTA: si aún no hubo ninguna
    // carga buena, ese «valor anterior» es el cero inicial y
    // pintarlo sin aviso era un vacío falso («Hoy 0 CUP, nada
    // pendiente, nadie en sala» como si fuera verdad).
    var huboFalloLectura = false;
    Future<T> seguro<T>(Future<T> lectura, T anterior) async {
      try {
        return await lectura;
      } catch (_) {
        huboFalloLectura = true;
        return anterior;
      }
    }

    try {
      final tid = _auth.telegramId;
      // 1.36 H-C3 (136-1033, GF-069): las lecturas corren en
      // PARALELO (Future.wait), cada una con su seguro por
      // métrica de siempre (antes ocho esperas en serie).
      final r = await Future.wait<dynamic>([
        seguro(ingresosHoyPorEntrenador(tid), _miHoy),
        seguro(ingresosSemanaPorEntrenador(tid), _miSemana),
        seguro(cobradoMes(tid), _miMes),
        seguro(pendienteEntrega(tid), _miPendCup),
        seguro(pendienteEntregaUsd(tid), _miPendUsd),
        seguro(ingresosPorMetodoEntrenador(tid), _miPorMetodo),
        seguro(ingresosPorTipoEntrenador(tid), _miPorTipo),
        seguro(mejorPeorDiaEntrenador(tid), _miMejorPeor),
      ]);
      final hoy = r[0] as double;
      final semana = r[1] as double;
      final mes = r[2] as double;
      final pendCup = r[3] as double;
      final pendUsd = r[4] as double;
      final porMet = r[5] as Map<String, double>;
      final porTip = r[6] as Map<String, double>;
      final mp = r[7] as Map<String, Map<String, dynamic>>;
      // 1.49 (A7b-03): las diferencias y la sala nacen a
      // la vez y se esperan después — tras el Future.wait
      // principal esperaban EN SERIE y sumaban su latencia
      // a cada carga; cada una conserva su degradación de
      // siempre (la sala conserva los nombres anteriores;
      // las diferencias degradan en silencio).
      final fMisDif = () async {
        // T5 (1.20): sus expedientes de diferencia de caja
        // (degrada en silencio: un fallo no tumba el panel).
        try {
          if (tid != null) {
            return await DiferenciasCajaService.instance
                .deEntrenador(tid);
          }
        } catch (_) {}
        return _misDiferencias;
      }();
      final fSala = () async {
        // H5 (Argón): «Hoy en sala» sin montos. Los nombres
        // ya vienen filtrados: un cliente protegido NO se
        // le muestra al entrenador (misma regla que la
        // bandeja de avisos). Si la lectura de la sala
        // falla, se conservan los nombres anteriores en
        // vez de vaciar la sección.
        var nc = _cumpleHoyNombres;
        var nv = _vencenHoyNombres;
        try {
          final sala = await Future.wait([
            cumpleanosProximos(dias: 0),
            vencenHoy(),
          ]);
        final cump = <String>[];
        for (final c in sala[0]) {
          if ((c['_dias_para'] as int?) != 0) continue;
          if (esVistaProtegida(c, esDueno: false)) continue;
          // 1.38: «Hoy en sala» no nombra cuentas de prueba
          // como si fueran clientas del día.
          if (esClienteDePrueba(c)) continue;
          final n = '${c['nombre'] ?? ''}'.trim();
          if (n.isNotEmpty) cump.add(n);
        }
        nc = cump;
        final vencen = <String>[];
        for (final c in sala[1]) {
          if (esVistaProtegida(c, esDueno: false)) continue;
          if (esClienteDePrueba(c)) continue;
          final n = '${c['nombre'] ?? ''}'.trim();
          if (n.isNotEmpty) vencen.add(n);
        }
        nv = vencen;
        } catch (_) {
          // 1.50 (A7b-19): la sala ya no traga el fallo en
          // silencio: se anota como las demás métricas
          // (huboFalloLectura) y la sala NO se marca
          // cargada — «Nadie» no se pinta como vacío
          // verificado tras una lectura rota.
          huboFalloLectura = true;
          return (nc, nv, false);
        }
        return (nc, nv, true);
      }();
      final misDif = await fMisDif;
      final resSala = await fSala;
      final nombresCump = resSala.$1;
      final nombresVencen = resSala.$2;
      if (mounted && v == _versionCarga) {
        setState(() {
          _miHoy = hoy;
          _miSemana = semana;
          _miMes = mes;
          _miPendCup = pendCup;
          _miPendUsd = pendUsd;
          _miPorMetodo = porMet;
          _miPorTipo = porTip;
          _miMejorPeor = mp;
          _cumpleHoyNombres = nombresCump;
          _vencenHoyNombres = nombresVencen;
          _misDiferencias = misDif;
          // 1.50 (A7b-19): la sala solo se da por cargada
          // si su lectura corrió; con fallo conserva el
          // estado anterior (y el banner de primera carga
          // lo cuenta vía huboFalloLectura).
          if (resSala.$3) _salaCargada = true;
          _cargando = false;
          // 1.39 (G10-05, nº 84): fallo parcial en la primera
          // carga = banner con Reintentar; tras una carga buena,
          // la degradación por métrica sigue en silencio (§14).
          _falloCarga = huboFalloLectura && !_entrenadorCargoBien;
          if (!huboFalloLectura) _entrenadorCargoBien = true;
        });
      }
    } catch (_) {
      if (mounted && v == _versionCarga) {
        setState(() {
          _cargando = false;
          // 1.39 (G10-05, nº 84): la caída total tampoco es un
          // cero tranquilo si nunca hubo una carga buena.
          if (!_entrenadorCargoBien) _falloCarga = true;
        });
      }
    }
  }

  /// (M2-BC C1) Tarjeta héroe del Dashboard: la foto del
  /// Mes de un vistazo en la tarjeta grafito (B1b-04) —
  /// ingresos del mes y pendiente a entregar (B1b-03: la
  /// utilidad vive solo en la banda de balance) — con las
  /// cifras animadas de la casa. Tocarla abre el detalle
  /// de ingresos del mes (el destino que tenía el segmento
  /// «Este mes» de la banda, retirado en B1b-03).
  Widget _tarjetaHeroe() {
    var pendCup = 0.0;
    var pendUsd = 0.0;
    for (final t in _pend) {
      pendCup += (t['total'] as double?) ?? 0;
      pendUsd += (t['total_usd'] as double?) ?? 0;
    }
    return GestureDetector(
      onTap: () => _detalleIngresos('mes'),
      child: Container(
      padding: const EdgeInsets.all(AppEspacio.lg),
      decoration: BoxDecoration(
        // 1.50 (B1b-04): fuera el gradiente naranja y la sombra
        // de color — la vara de la casa es grafito plano, tarjetas
        // sin sombra y el color solo para el dato (la cifra sigue
        // en blanco/naranja de dato sobre el grafito, como en
        // _bandaBalance()).
        color: AppColores.grafitoTactico,
        borderRadius: BorderRadius.circular(AppRadio.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('ESTE MES',
              style: AppTexto.metadato.copyWith(
                  color: Colors.white70,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1)),
          const SizedBox(height: AppEspacio.xs),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // 1.36 H-C3 (136-1031, GF-067): la cifra del
              // héroe se encoge con FittedBox en vez de
              // desbordar con montos grandes.
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: MontoAnimado(
                      valor: _mes,
                      formato: fmtMonto,
                      style: AppTexto.display.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(width: 6),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text('CUP de ingresos',
                    style: AppTexto.secundario
                        .copyWith(color: Colors.white)),
              ),
            ],
          ),
          const SizedBox(height: AppEspacio.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1.50 (B1b-03): una casa por cifra — la utilidad
              // NO se repite aquí: su casa es la banda de
              // balance (_bandaBalance, justo en este scroll).
              // El héroe conserva ingresos del mes y el
              // pendiente a entregar.
              // F2F-26 (115-06): sin pendiente no hay cifra en
              // cero permanente en el héroe.
              if (pendCup > 0 || pendUsd > 0)
                Expanded(
                    // 20×20 T2 · S01-67: la moneda CON
                    // importe manda como protagonista — con
                    // CUP en cero y USD pendiente, el héroe
                    // pintaba «0» grande y relegaba el USD
                    // al sufijo; ahora el USD lleva la cifra.
                    child: pendCup > 0
                        ? _heroeCifra(
                            'Pendiente a entregar',
                            pendCup,
                            pendUsd > 0
                                ? 'CUP + ${fmtMonto(pendUsd)} USD'
                                : 'CUP')
                        : _heroeCifra(
                            'Pendiente a entregar', pendUsd, 'USD')),
            ],
          ),
          // 1.35 (UX-12): la comparativa contra el mes
          // anterior vive INTEGRADA en el héroe — deja de
          // ser una tarjeta suelta bajo los ingresos. El
          // dato y su condición son los de siempre (solo
          // con mes anterior > 0).
          if (_mesAnterior > 0) ...[
            const SizedBox(height: AppEspacio.md),
            const Divider(color: Colors.white24, height: 1),
            const SizedBox(height: 10),
            Builder(builder: (context) {
              final diff = _mes - _mesAnterior;
              final pct = diff / _mesAnterior * 100;
              final sube = diff >= 0;
              return Row(
                children: [
                  Icon(
                      sube
                          ? Icons.trending_up_rounded
                          : Icons.trending_down_rounded,
                      size: 20,
                      color: Colors.white),
                  const SizedBox(width: AppEspacio.sm),
                  Expanded(
                    child: Text(
                      sube
                          ? 'Sube ${pct.toStringAsFixed(0)}% vs mes anterior '
                              '(${fmtMonto(_mesAnterior)} CUP)'
                          : 'Baja ${pct.abs().toStringAsFixed(0)}% vs mes anterior '
                              '(${fmtMonto(_mesAnterior)} CUP)',
                      style: AppTexto.secundario
                          .copyWith(color: Colors.white),
                    ),
                  ),
                ],
              );
            }),
          ],
        ],
      ),
      ),
    );
  }

  Widget _heroeCifra(String etiqueta, double valor, String sufijo) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(etiqueta,
            style:
                AppTexto.metadato.copyWith(color: Colors.white70)),
        const SizedBox(height: 2),
        MontoAnimado(
            valor: valor,
            formato: fmtMonto,
            style: AppTexto.subtitulo.copyWith(
                color: Colors.white, fontWeight: FontWeight.bold)),
        Text(sufijo,
            style:
                AppTexto.minuscula.copyWith(color: Colors.white70)),
      ],
    );
  }

  // 1.50 (A7b-22): candado de apertura de las hojas de
  // detalle — un doble toque ya no apila dos showHojaIron
  // (la espera de la lectura dejaba la ventana abierta).
  bool _detalleEnCurso = false;

  /// Detalle de ingresos por período (v1.0.11).
  /// Muestra desglose por método de pago.
  Future<void> _detalleIngresos(String periodo) async {
    if (_detalleEnCurso) return;
    _detalleEnCurso = true;
    // 1.36 H-C3 (136-1029, GF-065): un fallo de la lectura
    // se DICE (snack amable); antes la hoja simplemente no
    // se abría y no pasaba nada visible.
    try {
      await _detalleIngresosDatos(periodo);
    } catch (e) {
      AppLog.error('ui', 'dashboard_detalle_ingresos_fallo',
          d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo cargar el detalle: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      _detalleEnCurso = false;
    }
  }

  Future<void> _detalleIngresosDatos(String periodo) async {
    final titulo = periodo == 'hoy'
        ? 'Ingresos de hoy'
        : periodo == 'semana'
            ? 'Ingresos últimos 7 días'
            : 'Ingresos del mes';
    // Partición por ORIGEN (panel 2026-10-21): cada movimiento cae
    // en UNA sola fila y las filas suman el total. Los pagos se
    // clasifican por método (todo lo que no sea exactamente
    // 'transferencia' va a Efectivo, la regla histórica); diarios y
    // suplementos tienen su fila propia y ya NO se pliegan dentro
    // de Efectivo (antes se contaban dos veces).
    final pagos = await pagosDelPeriodo(periodo);
    double efectivo = 0,
        transferencia = 0,
        diario = 0,
        suplementos = 0,
        servicios = 0;
    for (final p in pagos) {
      final m = (p['monto'] as num?)?.toDouble() ?? 0;
      switch ('${p['origen'] ?? 'pago'}') {
        case 'diario':
          diario += m;
        case 'suplemento':
          suplementos += m;
        case 'servicios':
          servicios += m;
        default:
          if ('${p['metodo']}' == 'transferencia') {
            transferencia += m;
          } else {
            efectivo += m;
          }
      }
    }
    final total =
        efectivo + transferencia + diario + suplementos + servicios;
    if (!mounted) return;
    // SL-3 (G01-5): la hoja de la casa (showHojaIron, la
    // misma de _detalleDia), no showModalBottomSheet crudo.
    // Mismo contenido y comportamiento: filas por origen,
    // total animado y conteo de movimientos.
    showHojaIron(
      context,
      titulo: titulo,
      icono: Icons.payments_rounded,
      cuerpo: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1.29 (Oleada 2, D-11): las filas de método
          // llevan su punto categórico junto a la palabra
          // (efectivo dorado, transferencia azul).
          // 20×20 T2 · S01-65: las filas de método en cero
          // no se pintan (como ya hacían Diario/Suplementos/
          // Servicios); el Total se queda siempre.
          if (efectivo > 0)
            _filaDetalle('Efectivo', efectivo,
                punto: AppColores.metodoEfectivo),
          if (transferencia > 0)
            _filaDetalle('Transferencia', transferencia,
                punto: AppColores.metodoTransferencia),
          if (diario > 0) _filaDetalle('Pago diario', diario),
          if (suplementos > 0)
            _filaDetalle('Suplementos', suplementos),
          if (servicios > 0) _filaDetalle('Servicios', servicios),
          const Divider(),
          // 1.29 (Oleada 2, D-19): el total cuenta hasta
          // su cifra (MontoAnimado) en vez de texto plano.
          _filaDetalle('Total', total, negrita: true, animado: true),
          const SizedBox(height: AppEspacio.sm),
          Text('${pagos.length} movimientos registrados',
              style: AppTexto.secundario.copyWith(
                  color: AppColores.textoSecundario(context))),
        ],
      ),
    );
  }

  Widget _filaDetalle(String etiqueta, double valor,
      {bool negrita = false, Color? punto, bool animado = false}) {
    final estiloValor = AppTexto.subtitulo.copyWith(
        color: negrita ? naranja : null, fontWeight: FontWeight.bold);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppEspacio.xs),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (punto != null) ...[
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                      color: punto, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
              ],
              Text(etiqueta, style: AppTexto.subtitulo),
            ],
          ),
          if (animado)
            MontoAnimado(
              valor: valor,
              formato: (v) => '${fmtMonto(v)} CUP',
              style: estiloValor,
            )
          else
            Text('${fmtMonto(valor)} CUP', style: estiloValor),
        ],
      ),
    );
  }

  /// Vista del entrenador (v1.2): solo sus propios números.
  /// Sin ranking, sin totales globales, sin pendiente de otros.
  Widget _buildEntrenador() {
    // Permisos 2+3 (candado de UI): can_ver_cifras apagada =
    // el panel no muestra importes. Los cobros se registran
    // igual; solo cambia lo que esta pantalla enseña.
    if (!cifrasVisibles(
      esDueno: _esDueno,
      permisosCargados: PermisosEntrenador().cargado,
      canVerCifras: PermisosEntrenador().canVerCifras,
    )) {
      return Scaffold(
        appBar: appBarIron(
          'Mi panel',
          acciones: [
            IconButton(
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _cargar,
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(AppEspacio.lg),
          children: [
            const SyncBanner(),
            const SizedBox(height: AppEspacio.sm),
            // H5 (Argón): «Hoy en sala» va POR ENCIMA del candado
            // de cifras: no son cifras, y hoy el return temprano
            // lo ocultaba todo. 1.50 (B1b-07): solo si hay sala.
            if (_salaCargada && _haySala) ...[
              const EncabezadoSeccion(titulo: 'Hoy en sala'),
              _bloqueHoyEnSala(),
              const SizedBox(height: AppEspacio.sm),
            ],
            Tarjeta(
              child: Text(
                PermisosEntrenador().cargado
                    ? 'El dueño desactivó la vista de cifras de '
                        'este panel. Tus cobros se siguen '
                        'registrando igual; pídele que active '
                        '«Ver cifras» si lo necesitas.'
                    : 'Cargando tus permisos… En cuanto se '
                        'comprueben, este panel muestra tus '
                        'cifras. Si tarda, revisa tu conexión y '
                        'toca el botón de actualizar.',
                style: AppTexto.cuerpo,
              ),
            ),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: appBarIron(
        'Mi panel',
        acciones: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _cargar,
          ),
        ],
      ),
      body: _cargando
          // (M2-BC C5) esqueleto estructural también en la
          // vista del entrenador.
          ? ListView(
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: const [
                SyncBanner(),
                SizedBox(height: AppEspacio.sm),
                SkeletonLista(items: 3),
              ],
            )
          : RefrescoIron(
              onRefresh: _cargar,
              child: ListView(
                padding: const EdgeInsets.all(AppEspacio.lg),
                children: [
                  const SyncBanner(),
                  const SizedBox(height: AppEspacio.sm),
                  // (1.36 H-B4 136-1027) la última carga
                  // falló: las cifras pueden estar viejas.
                  if (_falloCarga) ...[
                    Tarjeta(
                      child: Row(
                        children: [
                          Icon(Icons.cloud_off_rounded,
                              color: AppColores.errorTexto(context)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'No se pudo actualizar el panel: '
                              'se muestran los últimos datos '
                              'cargados.',
                              style: AppTexto.secundario,
                            ),
                          ),
                          TextButton(
                            onPressed: () => _cargar(),
                            child: const Text('Reintentar'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppEspacio.sm),
                  ],
                  // 1.50 (B1b-07): «Hoy en sala» ya no abre la
                  // vista del entrenador: baja tras «Mi pendiente
                  // a entregar» (ver más abajo).
                  const EncabezadoSeccion(titulo: 'Mis cobros'),
                  // 1.50 (B1b-09): una sola Tarjeta de 3 segmentos
                  // (como la banda de ingresos del dueño), no tres
                  // tarjetas altas cada una con su cifra en naranja.
                  Tarjeta(
                    padding: EdgeInsets.zero,
                    child: Row(
                      children: [
                        _segmentoSimple(
                            'Hoy', _miHoy, Icons.today_rounded),
                        _segmentoSimple('7 días', _miSemana,
                            Icons.date_range_rounded),
                        _segmentoSimple('Este mes', _miMes,
                            Icons.calendar_month_rounded),
                      ],
                    ),
                  ),
                  const EncabezadoSeccion(
                      titulo: 'Mi pendiente a entregar'),
                  Tarjeta(
                    // Q4 (Argón): el pendiente propio abre su
                    // desglose. (El onTap de las 3 tarjetas
                    // superiores es explícitamente no-P0: no va.)
                    onTap: _auth.telegramId == null
                        ? null
                        : () => _ir(DetallePendienteScreen(
                            trainerId: _auth.telegramId!,
                            nombre: _auth.displayName)),
                    child: Column(
                      children: [
                        // 20×20 T2 · S01-74: la fila CUP
                        // solo se pinta con importe, como la
                        // USD — en cero (y peor, con la
                        // lectura caída) afirmaba un «0 CUP»
                        // sobre el texto de «sin verificar»
                        // de abajo, que ya cubre el caso
                        // ambos-en-cero.
                        if (_miPendCup > 0)
                          _filaMonto('CUP', _miPendCup, 'CUP'),
                        if (_miPendUsd > 0) ...[
                          const Divider(height: 16),
                          _filaMonto(
                              'USD a entregar', _miPendUsd, 'USD'),
                        ],
                        if (_miPendCup <= 0 && _miPendUsd <= 0)
                          // 1.40 (ADJ-SISG-07): con la lectura
                          // caída el cero NO se afirma — la
                          // tarjeta dice «sin verificar», como
                          // manda la fórmula común del cero
                          // (qué se revisó + cero afirmado o
                          // fuente sin verificar + qué sigue).
                          Text(
                              _falloCarga
                                  // Corrección ronda 3 (Neon,
                                  // gestion-tipo-sis): la
                                  // fórmula del cero exige el
                                  // tercer término (qué sigue):
                                  // la pantalla se refresca
                                  // deslizando hacia abajo.
                                  ? 'Pendiente sin verificar: la última lectura falló. '
                                      'Desliza hacia abajo para reintentar.'
                                  : 'Nada pendiente. Todo entregado.',
                              style: AppTexto.secundario),
                      ],
                    ),
                  ),
                  // 1.50 (B1b-07): «Hoy en sala» tras «Mi
                  // pendiente»: primero sus cobros y su pendiente,
                  // después la sala. Solo si hay sala que contar.
                  if (_salaCargada && _haySala) ...[
                    const EncabezadoSeccion(titulo: 'Hoy en sala'),
                    _bloqueHoyEnSala(),
                    const SizedBox(height: AppEspacio.lg),
                  ],
                  // T5 (1.20): sus diferencias de caja, si
                  // tiene: transparencia (el expediente no
                  // descuenta nada automáticamente).
                  if (_misDiferencias.isNotEmpty) ...[
                    const EncabezadoSeccion(
                        titulo: 'Mis diferencias de caja'),
                    Tarjeta(
                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          // 1.29 (Oleada 2, D-A4): la tarjeta
                          // cortaba la lista a 5 EN SILENCIO
                          // (take(5) sin salida): del sexto
                          // expediente en adelante no existía
                          // en su vista. Ahora pinta 5 + «y N
                          // más», que lleva a la lista
                          // completa filtrada por él.
                          ListaDiferenciasResumen(
                            expedientes: _misDiferencias,
                            onVerMas: _auth.telegramId == null
                                ? null
                                : () => _ir(DiferenciasCajaScreen(
                                    soloEntrenadorTid:
                                        _auth.telegramId)),
                          ),
                          Text(
                            'El dueño abre un expediente cuando '
                            'falta dinero en una liquidación y no '
                            'es el arrastre normal. No se te '
                            'descuenta nada automáticamente.',
                            style: AppTexto.metadato.copyWith(
                                color: AppColores.textoSecundario(
                                    context)),
                          ),
                        ],
                      ),
                    ),
                  ],
                  // 1.50 (B1b-08): el desglose del entrenador
                  // hereda la lógica del dueño (_desgloses):
                  // filas en cero fuera, cortes rotulados
                  // («Por método» / «Por tipo») y la sección
                  // entera desaparece si su mes es cero.
                  if (_miMes != 0) ...[
                  const EncabezadoSeccion(
                      titulo: 'Desglose del mes'),
                  Tarjeta(
                    child: Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.start,
                      children: [
                        // S01-77: «Por método» solo con
                        // métodos; Suplementos/Servicios
                        // viven en «Por tipo» (abajo).
                        if ((_miPorMetodo['efectivo'] ?? 0) != 0 ||
                            (_miPorMetodo['transferencia'] ?? 0) != 0) ...[
                          Text('Por método',
                              style: AppTexto.secundario.copyWith(
                                  fontWeight: FontWeight.w700)),
                          if ((_miPorMetodo['efectivo'] ?? 0) != 0)
                            _filaDesglose(
                                'Efectivo',
                                _miPorMetodo['efectivo'] ?? 0,
                                _miMes),
                          if ((_miPorMetodo['transferencia'] ?? 0) != 0)
                            _filaDesglose(
                                'Transferencia',
                                _miPorMetodo['transferencia'] ?? 0,
                                _miMes),
                        ],
                        if ((_miPorTipo['mensual'] ?? 0) != 0 ||
                            (_miPorTipo['diario'] ?? 0) != 0 ||
                            (_miPorTipo['suplementos'] ?? 0) != 0 ||
                            (_miPorTipo['servicios'] ?? 0) != 0) ...[
                          const Divider(height: 16),
                          Text('Por tipo',
                              style: AppTexto.secundario.copyWith(
                                  fontWeight: FontWeight.w700)),
                          if ((_miPorTipo['mensual'] ?? 0) != 0)
                            _filaDesglose(
                                'Mensualidades',
                                _miPorTipo['mensual'] ?? 0,
                                _miMes),
                          if ((_miPorTipo['diario'] ?? 0) != 0)
                            _filaDesglose(
                                'Pago diario',
                                _miPorTipo['diario'] ?? 0,
                                _miMes),
                          // D2: el bloque por tipo también suma el mes;
                          // faltaba Suplementos (panel 2026-10-21).
                          if ((_miPorTipo['suplementos'] ?? 0) != 0)
                            _filaDesglose(
                                'Suplementos',
                                _miPorTipo['suplementos'] ?? 0,
                                _miMes),
                          // Ronda 3-9 #7: servicios del entrenador.
                          if ((_miPorTipo['servicios'] ?? 0) != 0)
                            _filaDesglose(
                                'Servicios',
                                _miPorTipo['servicios'] ?? 0,
                                _miMes),
                        ],
                        // 1.49 (A7b-17 · ALTA): el mismo
                        // acceso SEGURO que la rama del dueño
                        // (136-1030): «mejor» puede faltar o
                        // traer el monto entero — sin `!` ni
                        // cast duro, que tumbaban el build
                        // del panel del entrenador.
                        if (_miMejorPeor['mejor'] is Map) ...[
                          const SizedBox(height: AppEspacio.sm),
                          Text(
                            'Mi mejor día: ${fmtFecha('${(_miMejorPeor['mejor'] as Map)['dia'] ?? ''}')} '
                            '(${fmtMonto(((_miMejorPeor['mejor'] as Map)['monto'] as num?)?.toDouble() ?? 0)} CUP)',
                            style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(
                                        context)),
                          ),
                        ],
                      ],
                    ),
                  ),
                  ], // 1.50 (B1b-08): fin de «si _miMes != 0»
                ],
              ),
            ),
    );
  }

  /// 1.49 (A7b-08): la columna icono+título+MontoAnimado+
  /// CUP que _tarjetaSimple y _segmentoIngreso armaban
  /// cada una por su cuenta: un solo cuerpo, con los
  /// colores que cada envolvente decide.
  Widget _columnaMonto(String titulo, double valor, IconData icono,
      {required Color colorMonto, required Color colorIcono}) {
    return Column(
      children: [
        Icon(icono, color: colorIcono, size: 24),
        const SizedBox(height: AppEspacio.sm),
        Text(titulo,
            style: AppTexto.metadato
                .copyWith(color: AppColores.textoSecundario(context))),
        const SizedBox(height: 2),
        MontoAnimado(
            valor: valor,
            formato: fmtMonto,
            style: AppTexto.metrica.copyWith(color: colorMonto)),
        Text('CUP',
            // 1.36 (136-306): la unidad de la cifra
            // principal es texto operativo: no va a 11.
            style: AppTexto.etiqueta
                .copyWith(color: AppColores.textoSecundario(context))),
      ],
    );
  }

  /// 1.50 (B1b-09): segmento de la banda única de «Mis cobros»
  /// del entrenador (sustituye a las tres tarjetas simples).
  Widget _segmentoSimple(String titulo, double valor, IconData icono) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(
            vertical: AppEspacio.lg, horizontal: AppEspacio.sm),
        child: _columnaMonto(titulo, valor, icono,
            colorMonto: naranja,
            colorIcono: AppColores.textoSecundario(context)),
      ),
    );
  }

  /// Fila de monto con etiqueta para la vista del entrenador.
  Widget _filaMonto(String etiqueta, double valor, String moneda) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(etiqueta, style: AppTexto.secundario),
        Text('${fmtMonto(valor)} $moneda',
            style: AppTexto.subtitulo.copyWith(color: naranja, fontWeight: FontWeight.bold)),
      ],
    );
  }

  /// 1.35 (UX-12): la banda segmentada de ingresos — las
  /// tres cifras (hoy, 7 días, este mes) en UNA tarjeta,
  /// con «hoy» encendida (tinte y cifra en la marca) y
  /// cada segmento tocable a su detalle, como lo eran
  /// las tres tarjetas de antes. Ni un dato más, ni uno
  /// menos.
  Widget _bandaIngresos() {
    return Tarjeta(
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadio.lg),
        child: Row(
          children: [
            _segmentoIngreso('Hoy', _hoy, Icons.today_rounded,
                () => _detalleIngresos('hoy'),
                encendida: true),
            _segmentoIngreso('7 días', _semana,
                Icons.date_range_rounded,
                () => _detalleIngresos('semana')),
            // 1.50 (B1b-03): el segmento «Este mes» repetía la
            // cifra del héroe; fuera. El detalle del mes se abre
            // tocando el héroe.
          ],
        ),
      ),
    );
  }

  Widget _segmentoIngreso(String titulo, double valor,
      IconData icono, VoidCallback onTap,
      {bool encendida = false}) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Container(
          color: encendida
              ? AppColores.naranja.withValues(alpha: 0.12)
              : null,
          padding: const EdgeInsets.symmetric(
              vertical: AppEspacio.lg, horizontal: AppEspacio.sm),
          child: _columnaMonto(titulo, valor, icono,
              colorMonto: encendida
                  ? AppColores.naranja
                  : AppColores.texto(context),
              colorIcono: encendida
                  ? AppColores.naranja
                  : AppColores.textoSecundario(context)),
        ),
      ),
    );
  }

  /// Navega a una pantalla y recarga al volver (v1.0.11).
  Future<void> _ir(Widget w) async {
    await Navigator.of(context)
        .push(RutaIron(builder: (_) => w));
    if (mounted) _cargar();
  }


  /// v1.0.15: desgloses por método y tipo + proyección.
  /// D2 (panel 2026-10-21): AMBOS bloques incluyen Suplementos y
  /// usan como denominador el total del mes (_mes, de ingresosMes),
  /// así cada bloque suma exactamente la tarjeta «Este mes».
  /// Antes el denominador era ef+tr y los suplementos no tenían
  /// fila: las filas no sumaban el mes y los % salían inflados.
  /// 1.40 (ADJ-SISG-01): la banda grafito protagonista
  /// del Panel — el balance neto del mes en display
  /// naranja tabular, con la etiqueta HONESTA de
  /// [filaUtilidadBalance] (si la nómina proyectada no
  /// está calculada, la banda dice «antes de nómina»,
  /// como el desglose). La cifra es la misma que el
  /// Bloque B detalla debajo: una sola fuente.
  Widget _bandaBalance() {
    final utilidad = filaUtilidadBalance(
        ingresos: _mes, gastos: _gastosMes, nominaProy: _nominaProy);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppEspacio.lg),
      decoration: BoxDecoration(
        color: AppColores.grafitoTactico,
        borderRadius: BorderRadius.circular(AppRadio.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(utilidad.etiqueta.toUpperCase(),
              style: AppTexto.cabeceraPanel
                  .copyWith(color: AppColores.textoSobreOscuroSuave)),
          const SizedBox(height: AppEspacio.xs),
          Text('${fmtMonto(utilidad.valor)} CUP',
              style: AppTexto.display.copyWith(
                  // F2F-26 (115-25): la utilidad negativa no se
                  // pinta en el naranja de marca de la positiva.
                  color: utilidad.valor < 0
                      ? AppColores.error
                      : AppColores.naranja)),
        ],
      ),
    );
  }

  /// Dashboard 1.19 (Q2 Argón): el bloque es «Balance y desglose
  /// del mes»: Bloque A (método/tipo, lo de antes) + Bloque B
  /// (balance: brutos / gastos / nómina proyectada / utilidad
  /// neta real). El título de sección vive en el build
  /// (EncabezadoSeccion, H6); aquí ya no se repite.
  Widget _desgloses() {
    // 1.36 H-C3 (136-1030, GF-066): acceso nulo-seguro con
    // toDouble (un monto entero en el mapa tumbaba el
    // desglose con el cast implícito).
    double de(Map<String, double> m, String k) =>
        (m[k] as num?)?.toDouble() ?? 0;
    final ef = de(_porMetodo, 'efectivo');
    final tr = de(_porMetodo, 'transferencia');
    final men = de(_porTipo, 'mensual');
    final dia = de(_porTipo, 'diario');
    final supT = de(_porTipo, 'suplementos');
    final servT = de(_porTipo, 'servicios');
    final total = _mes;
    return Tarjeta(
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1.38 (DES-NE-05): los dos bloques del desglose
            // se ROTULAN («Por método» / «Por tipo») — sin
            // rótulo, «Suplementos» y «Servicios» salían dos
            // veces en la misma tarjeta sin que nada dijera
            // que eran dos cortes distintos (regla de Jc:
            // cada bloque se delimita y se diferencia de sus
            // vecinos). Y las filas en CERO no se pintan
            // (regla de filas en cero): un bloque entero en
            // cero desaparece con su rótulo.
            // 20×20 T2 · S01-77: «Por método» solo trae
            // métodos (Efectivo/Transferencia): Suplementos
            // y Servicios son TIPOS y su única casa es «Por
            // tipo» — salían con la MISMA cifra en los dos
            // cortes (supMes/servMes alimentan ambos mapas)
            // y se prestaban a doble suma.
            if (ef != 0 || tr != 0) ...[
              Text('Por método',
                  style: AppTexto.secundario
                      .copyWith(fontWeight: FontWeight.w700)),
              if (ef != 0) _filaDesglose('Efectivo', ef, total),
              if (tr != 0) _filaDesglose('Transferencia', tr, total),
            ],
            if ((ef != 0 || tr != 0) &&
                (men != 0 || dia != 0 || supT != 0 || servT != 0))
              const Divider(height: 16),
            if (men != 0 || dia != 0 || supT != 0 || servT != 0) ...[
              Text('Por tipo',
                  style: AppTexto.secundario
                      .copyWith(fontWeight: FontWeight.w700)),
              if (men != 0) _filaDesglose('Mensualidades', men, total),
              if (dia != 0) _filaDesglose('Pago diario', dia, total),
              if (supT != 0) _filaDesglose('Suplementos', supT, total),
              if (servT != 0) _filaDesglose('Servicios', servT, total),
            ],
            // Bloque B: balance (H1 Argón). Los gastos ya no son
            // una cifra que solo aparece sola: van dentro de la
            // terna junto a brutos, nómina y utilidad.
            const Divider(height: 16),
            Text('Balance',
                style:
                    AppTexto.cuerpo.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: AppEspacio.xs),
            // 1.50 (B1b-03): «Ingresos brutos» (= _mes) no se
            // repite aquí: su casa es el héroe. La utilidad
            // tampoco: su casa es _bandaBalance(), la banda que
            // abre este mismo bloque. Aquí quedan gastos y
            // nómina, que no viven en ningún otro sitio.
            _filaDetalle('Gastos', _gastosMes),
            if (_nominaProy != null) ...[
              _filaDetalle('Nómina proyectada', _nominaProy!),
              Text(
                'Proyección, no cierre: se descuenta al cerrar el mes.',
                style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context)),
              ),
            ],
            // 1.50 (B1b-03): la fila de utilidad salió de aquí
            // (su única casa es _bandaBalance, arriba).
            // Q3 (Argón): la proyección es «Ritmo de cierre
            // estimado» y NO se muestra los días 1–2 del mes: con
            // 1 día de ingreso, actual/1*díasMes proyecta 30× el
            // primer día y es puro ruido.
            if (_proyeccion > 0 && ahoraHabana().day >= 3) ...[
              const Divider(height: 16),
              Row(
                mainAxisAlignment:
                    MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Ritmo de cierre estimado',
                      style: AppTexto.secundario),
                  Text('${fmtMonto(_proyeccion.round())} CUP',
                      // 1.36 (136-296/314): importe tabular.
                      style: AppTexto.conTabulares(AppTexto.secundario.copyWith(color: naranja, fontWeight: FontWeight.bold))),
                ],
              ),
            ],
            // 1.36 H-C3 (136-1030, GF-066): «mejor» puede
            // faltar o traer el monto entero: sin `!` ni cast.
            if (_mejorPeor['mejor'] is Map) ...[
              const SizedBox(height: AppEspacio.sm),
              Text(
                'Mejor día: ${fmtFecha('${(_mejorPeor['mejor'] as Map)['dia'] ?? ''}')} '
                '(${fmtMonto(((_mejorPeor['mejor'] as Map)['monto'] as num?)?.toDouble() ?? 0)} CUP)',
                style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context)),
              ),
            ],
          ],
        ),
    );
  }

  Widget _filaDesglose(String etiqueta, double valor, double total) {
    final pct = total > 0 ? valor / total * 100 : 0.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
              child: Text(etiqueta,
                  style: AppTexto.secundario)),
          Text('${fmtMonto(valor)} CUP',
              // 1.36 (136-296/314): importe tabular.
              style: AppTexto.conTabulares(AppTexto.secundario.copyWith(fontWeight: FontWeight.bold))),
          const SizedBox(width: AppEspacio.sm),
          Text('${pct.toStringAsFixed(0)}%',
              style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context))),
        ],
      ),
    );
  }

  /// (M2-BC C2) selecciona un día del gráfico y carga su
  /// desglose para la burbuja (la hoja completa sigue en
  /// [_detalleDia]).
  Future<void> _seleccionarDia(String fecha) async {
    setState(() {
      _diaSel = fecha;
      _detalleSel = null;
      _falloDetalleDia = false;
    });
    // 1.36 H-C3 (136-1029, GF-065): si la lectura falla, la
    // burbuja lo dice con Reintentar (antes «Calculando…»
    // eterno).
    try {
      final r = await resumenIngresosDia(fecha);
      if (mounted && _diaSel == fecha) {
        setState(() => _detalleSel = r);
      }
    } catch (e) {
      AppLog.error('ui', 'dashboard_detalle_dia_fallo', d: '$e');
      if (mounted && _diaSel == fecha) {
        setState(() => _falloDetalleDia = true);
      }
    }
  }

  /// (M2-BC C2) burbuja del día tocado: total y desglose
  /// sin salir del Dashboard, con la puerta a la hoja
  /// completa de [_detalleDia].
  Widget _burbujaDia() {
    final fecha = _diaSel!;
    final d = _detalleSel;
    return Container(
      padding: const EdgeInsets.all(AppEspacio.md),
      decoration: BoxDecoration(
        color: AppColores.superficie(context),
        border: Border.all(color: AppColores.bordeTarjeta(context)),
        borderRadius: BorderRadius.circular(AppRadio.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                  child: Text(fmtFecha(fecha),
                      style: AppTexto.subtitulo)),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 18),
                tooltip: 'Cerrar detalle del día',
                onPressed: () => setState(() {
                  _diaSel = null;
                  _detalleSel = null;
                }),
              ),
            ],
          ),
          if (_falloDetalleDia && d == null) ...[
            const Text('No se pudo cargar el detalle del día',
                style: AppTexto.secundario),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => _seleccionarDia(fecha),
                child: const Text('Reintentar'),
              ),
            ),
          ] else if (d == null)
            const Text('Calculando…', style: AppTexto.secundario)
          else ...[
            Text(
              'Total: ${fmtMonto(d.total)} CUP · '
              '${d.movimientos} movimientos',
              style: AppTexto.cuerpo
                  .copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            // 20×20 T2 · S01-86: la línea-resumen del día
            // solo enumera lo que NO es cero (Efectivo,
            // Transferencia y Diario salían siempre,
            // también en 0, como si sumaran en un solo
            // corte): los cortes separados viven en el
            // «Detalle completo» de debajo.
            if (d.efectivo != 0 ||
                d.transferencia != 0 ||
                d.diario != 0 ||
                d.suplementos > 0 ||
                d.servicios > 0)
              Text(
                // F2F-27 (115-16): cada importe con su moneda, como
                // en la hoja del mismo día.
                [
                  if (d.efectivo != 0)
                    'Efectivo ${fmtMonto(d.efectivo)} CUP',
                  if (d.transferencia != 0)
                    'Transferencia ${fmtMonto(d.transferencia)} CUP',
                  if (d.diario != 0)
                    'Diario ${fmtMonto(d.diario)} CUP',
                  if (d.suplementos > 0)
                    'Suplementos ${fmtMonto(d.suplementos)} CUP',
                  if (d.servicios > 0)
                    'Servicios ${fmtMonto(d.servicios)} CUP',
                ].join(' · '),
                style: AppTexto.secundario,
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => _detalleDia(fecha),
                child: const Text('Detalle completo'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// v1.0.15: gráfico de días (7 o 30 según selector).
  /// D1 (estéticas 1.19): etiquetas legibles (11 px), día de hoy
  /// destacado en verde y mejor día en ámbar. Sin esto el monto
  /// iba en 8 px y el día en 7 px y no se leía ningún número.
  Widget _graficoDias() {
    final datos = _periodoGrafico == '30' ? _ultimos30 : _ultimos7;
    // 1.36 H-C3 (136-1031, GF-067): gráfico sin datos se
    // EXPLICA (antes un hueco vacío sin decir nada).
    if (datos.isEmpty) {
      return const EstadoVacio(
        icono: Icons.bar_chart_rounded,
        titulo: 'Sin ingresos en el período',
        subtitulo: 'Cuando haya cobros, aquí verás su gráfico.',
      );
    }
    final maxMonto = datos
        .map((e) => (e['monto'] as num).toDouble())
        .reduce((a, b) => a > b ? a : b);
    // F2F-27 (115-15): período con datos pero TODO en cero =
    // el mismo estado vacío que sin datos, no barras de 4 px
    // con montos vacíos.
    if (maxMonto <= 0) {
      return const EstadoVacio(
        icono: Icons.bar_chart_rounded,
        titulo: 'Sin ingresos en el período',
        subtitulo: 'Cuando haya cobros, aquí verás su gráfico.',
      );
    }
    final hoyIso = hoyHabanaIso();
    // V15: promedio diario del período, para la línea discreta
    // de tendencia sobre las barras.
    final prom = datos.isEmpty
        ? 0.0
        : datos
                .map((e) => (e['monto'] as num).toDouble())
                .reduce((a, b) => a + b) /
            datos.length;
    return Column(
      children: [
        Container(
      height: 150,
      padding: const EdgeInsets.all(AppEspacio.md),
      decoration: BoxDecoration(
        color: AppColores.superficie(context),
        border: Border.all(color: AppColores.bordeTarjeta(context)),
        borderRadius: BorderRadius.circular(AppRadio.md),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Stack(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
          children: datos.asMap().entries.map((e) {
            final d = e.value;
            final i = e.key;
            final monto = (d['monto'] as num).toDouble();
            final altura = maxMonto > 0
                ? (monto / maxMonto * 80).clamp(4.0, 80.0)
                : 4.0;
            final es30 = _periodoGrafico == '30';
            // En 30 días la etiqueta es el Nº de día (de la fecha),
            // solo cada 5 barras para no amontonar; en 7 días, el
            // día de semana como siempre.
            final fecha = '${d['fecha'] ?? ''}';
            final etiqueta = es30
                ? (i % 5 == 0 && fecha.length >= 10
                    ? fecha.substring(8, 10)
                    : '')
                : d['dia'] as String;
            final esHoy = fecha == hoyIso;
            final esMejor = maxMonto > 0 && monto == maxMonto;
            final colorBarra = esHoy
                ? AppColores.exito
                : esMejor
                    ? AppColores.alerta
                    : AppColores.naranja;
            // 1.30 (Oleada D6, UI130-22): la barra se
            // anuncia como botón con su detalle (día y
            // monto): era un GestureDetector sin etiqueta.
            return Semantics(
              button: true,
              label: 'Ingresos del ${fmtFecha(fecha)}: '
                  '${fmtMonto(monto)} CUP',
              child: GestureDetector(
              // v1.0.15: tocar barra muestra el detalle.
              // (M2-BC C2) ahora selecciona el día y abre la
              // burbuja con su desglose bajo el gráfico (la
              // hoja completa vive en la burbuja).
              // Corrección A1-D3: también los días en 0 son
              // tocables — su detalle (todo a cero) se puede
              // consultar igual; antes el toque estaba
              // deshabilitado y el día parecía muerto.
              onTap: () => _seleccionarDia(d['fecha'] as String),
              child: Padding(
                // F2F-27 (115-13): la diana de cada barra crece
                // (36 dp en 30 días, 48 en 7) — antes 18/44 dp.
                padding:
                    EdgeInsets.symmetric(horizontal: es30 ? 12 : 10),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (!es30 || monto > 0)
                      Text(
                        // Argón Estadísticas #8: mismo formato
                        // que el resto de montos de la app.
                        monto > 0
                            ? fmtMonto(monto)
                            : '',
                        style: AppTexto.metadato.copyWith(fontWeight: FontWeight.w700),
                      ),
                    const SizedBox(height: 2),
                    // (M2-BC C2) animación de entrada: la
                    // barra crece de 0 a su altura al aparecer
                    // (la clave por fecha+período la relanza
                    // al cambiar el selector 7/30).
                    TweenAnimationBuilder<double>(
                      // 1.36 H-C3 (136-1032, GF-068): la
                      // clave lleva el MONTO: si el dato del
                      // día cambia, la barra se re-anima a su
                      // nueva altura (antes la clave era solo
                      // fecha+período y el cambio era seco).
                      key: ValueKey(
                          'barra-$fecha-$_periodoGrafico-$monto'),
                      tween: Tween(begin: 0.0, end: 1.0),
                      duration: AppMovimiento.larga,
                      curve: AppMovimiento.curvaSuave,
                      builder: (ctx, f, _) => Container(
                        width: es30 ? 12 : 28,
                        height: altura * f,
                        decoration: BoxDecoration(
                          color: colorBarra,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppEspacio.xs),
                    Text(
                      etiqueta,
                      style: AppTexto.metadato.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
              ),
            );
              }).toList(),
            ),
            if (prom > 0 && maxMonto > 0)
              Positioned(
                left: 0,
                right: 0,
                // La base de las barras: etiqueta (≈15) + 4 de aire.
                bottom: 19 +
                    (prom / maxMonto * 80).clamp(4.0, 80.0),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                          height: 1,
                          color: AppColores.borde(context)),
                    ),
                    Container(
                      color: AppColores.superficie(context),
                      padding:
                          const EdgeInsets.symmetric(horizontal: AppEspacio.xs),
                      // F2F-27 (115-15): la media lleva su moneda.
                      child: Text('prom ${fmtMonto(prom)} CUP',
                          style: AppTexto.minuscula.copyWith(
                              color: AppColores.textoSecundario(
                                  context))),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
        ),
        // F2F-27 (115-14): leyenda de los colores de la barra
        // (verde = hoy, ámbar = mejor día, naranja = resto) —
        // el ámbar aquí NO es urgencia como en el bloque de
        // arriba y se dice.
        const SizedBox(height: AppEspacio.xs),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.square_rounded, size: 10, color: AppColores.exito),
            SizedBox(width: 4),
            Text('Hoy', style: AppTexto.minuscula),
            SizedBox(width: AppEspacio.md),
            Icon(Icons.square_rounded, size: 10, color: AppColores.alerta),
            SizedBox(width: 4),
            Text('Mejor día', style: AppTexto.minuscula),
            SizedBox(width: AppEspacio.md),
            Icon(Icons.square_rounded, size: 10, color: AppColores.naranja),
            SizedBox(width: 4),
            Text('Demás días', style: AppTexto.minuscula),
          ],
        ),
        // (M2-BC C2) la burbuja del día tocado, bajo el
        // gráfico.
        if (_diaSel != null) ...[
          const SizedBox(height: AppEspacio.sm),
          _burbujaDia(),
        ],
      ],
    );
  }

  /// v1.0.15: detalle de un día al tocar su barra.
  /// Partición real (panel 2026-10-21): diarios y suplementos ya
  /// NO se suman también dentro de Efectivo; el Total se calcula
  /// de las propias filas de la hoja (el monto de la barra puede
  /// estar viejo si hubo un sync entre la carga y el toque).
  Future<void> _detalleDia(String fechaIso) async {
    // 1.50 (A7b-22): el mismo candado de apertura que
    // _detalleIngresos (compartido: una sola hoja a la vez).
    if (_detalleEnCurso) return;
    _detalleEnCurso = true;
    // 1.50 (A7b-21): el mismo patrón que _detalleIngresos —
    // un fallo de la lectura se DICE (log + snack) en vez de
    // escapar del callback y dejar la burbuja sin cambiar.
    try {
      await _detalleDiaDatos(fechaIso);
    } catch (e) {
      AppLog.error('ui', 'dashboard_detalle_dia_hoja_fallo',
          d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo cargar el detalle: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      _detalleEnCurso = false;
    }
  }

  Future<void> _detalleDiaDatos(String fechaIso) async {
    // H2 (Argón): el cálculo vive en negocio.dart
    // (`resumenIngresosDia`); la UI solo muestra el resultado.
    final r = await resumenIngresosDia(fechaIso);
    final efectivo = r.efectivo;
    final transferencia = r.transferencia;
    final diario = r.diario;
    final suplementos = r.suplementos;
    final servicios = r.servicios;
    final n = r.movimientos;
    final total = r.total;
    if (!mounted) return;
    // 1.30 (D3, UI130-15): superficie única HojaAccion
    // (showHojaIron); el radio y el fondo los da el tema.
    showHojaIron(
      context,
      titulo: fmtFecha(fechaIso),
      icono: Icons.calendar_today_rounded,
      cuerpo: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 20×20 T2 · S01-92: mismo criterio que S01-65 en
          // el detalle del día — ninguna fila de origen en
          // cero se pinta; el Total se queda siempre.
          if (efectivo > 0) _filaDetalle('Efectivo', efectivo),
          if (transferencia > 0)
            _filaDetalle('Transferencia', transferencia),
          if (diario > 0) _filaDetalle('Pago diario', diario),
          if (suplementos > 0)
            _filaDetalle('Suplementos', suplementos),
          if (servicios > 0) _filaDetalle('Servicios', servicios),
          const Divider(),
          _filaDetalle('Total', total, negrita: true),
          const SizedBox(height: AppEspacio.sm),
          Text('$n movimientos registrados',
              style: AppTexto.secundario.copyWith(
                  color: AppColores.textoSecundario(context))),
        ],
      ),
    );
  }

  /// Tarjeta de estadística de clientes tocable (v1.0.11).
  Widget _statCliente(String valor, String etiqueta, Color? color,
      VoidCallback onTap,
      {String? subtitulo}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadio.md),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppEspacio.md, vertical: AppEspacio.sm),
        child: Column(
          children: [
            Text(valor,
                style: AppTexto.metrica.copyWith(color: color)),
            const SizedBox(height: 2),
            Text(etiqueta,
                style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context))),
            // H3 (Argón): el subtítulo «N hoy» bajo «por vencer».
            if (subtitulo != null)
              Text(subtitulo,
                  style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context))),
          ],
        ),
      ),
    );
  }

  /// Dashboard 1.19 (H1 Argón): una fila de urgencia del bloque
  /// «Hoy hay que…»: icono tintado + texto + detalle opcional +
  /// chevron solo si hay destino.
  Widget _filaUrgencia({
    required IconData icono,
    required Color color,
    required String texto,
    String? detalle,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadio.md),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppEspacio.sm),
        child: Row(
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: color.withValues(alpha: 0.15),
              child: Icon(icono, size: 18, color: color),
            ),
            const SizedBox(width: AppEspacio.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(texto,
                      style: AppTexto.cuerpo.copyWith(fontWeight: FontWeight.bold)),
                  if (detalle != null)
                    Text(detalle,
                        style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context))),
                ],
              ),
            ),
            if (onTap != null)
              Icon(Icons.chevron_right_rounded,
                  size: 20,
                  color: AppColores.textoSecundario(context)),
          ],
        ),
      ),
    );
  }

  /// SL-3 (G01-7): ¿hay algo urgente que pintar? Las MISMAS
  /// fuentes que alimentan las filas de [_bloqueHoyHayQue]:
  /// sin ninguna, ni la tarjeta ni su encabezado se pintan.
  bool get _hayUrgencias =>
      _pend.isNotEmpty ||
      _vencenHoy > 0 ||
      _cumpleHoy > 0 ||
      _porComprobar > 0 ||
      _diferenciasAbiertas > 0 ||
      _stockBajo.isNotEmpty ||
      _turnosOlvidados.isNotEmpty;

/// Dashboard 1.19 (H1 + Q1 Argón): bloque «Hoy hay que…» del
  /// dueño. El pendiente a entregar va con su multimoneda CUP+USD
  /// y abre DetallePendienteScreen (NO Arqueo genérico); vencen
  /// hoy y cumpleaños hoy abren sus pantallas; el stock bajo, el
  /// catálogo. Los turnos de ayer sin cerrar son chips sin
  /// destino (ninguna pantalla muestra el ayer). Si no hay nada,
  /// la fila honesta «Nada urgente hoy».
  Widget _bloqueHoyHayQue() {
    // F2F-26 (115-03): las filas se ordenan por SEVERIDAD
    // (error → alerta → marca → celebración), no por orden de
    // inserción: el stock bajo en error ya no queda tras los
    // cumpleaños en verde.
    final filas = <(int, Widget)>[];
    for (final t in _pend) {
      final cup = (t['total'] as double?) ?? 0;
      final usd = (t['total_usd'] as double?) ?? 0;
      final n = (t['n'] as int?) ?? 0;
      // (M2-BC B3) alerta de pendiente acumulado: si el
      // entrenador pasa el umbral de días o de monto, su
      // fila se vuelve de urgencia («lleva N días sin
      // entregar») y el toque va DIRECTO a su Arqueo, que
      // es donde se liquida.
      final dias = (t['dias_pendiente'] as int?) ?? 0;
      if (pendienteAcumuladoEnAlerta(dias: dias, cup: cup, usd: usd)) {
        filas.add((0, _filaUrgencia(
          icono: Icons.warning_amber_rounded,
          color: dias >= kDiasAlertaPendiente
              ? AppColores.error
              : AppColores.alerta,
          texto: dias > 0
              ? '${t['nombre']} lleva $dias días sin entregar'
              : 'Pendiente acumulado: ${t['nombre']}',
          // 20×20 T2 · S01-97: la parte CUP en cero no
          // se imprime (se leía «0 CUP · X USD»); el
          // detalle compone solo las monedas con importe.
          detalle: '${cup > 0 ? '${fmtMonto(cup)} CUP' : ''}'
              '${cup > 0 && usd > 0 ? ' · ' : ''}'
              '${usd > 0 ? '${fmtMonto(usd)} USD' : ''}'
              ' · $n movimientos · toca para liquidar',
          onTap: () => _ir(DetalleArqueoScreen(
              telegramId: t['id'] as int, nombre: '${t['nombre']}')),
        )));
        continue;
      }
      var det = '$n movimientos sin entregar · ${fmtMonto(cup)} CUP';
      if (usd > 0) det += ' · ${fmtMonto(usd)} USD';
      filas.add((2, _filaUrgencia(
        icono: Icons.schedule_rounded,
        color: AppColores.naranja,
        texto: 'Pendiente: ${t['nombre']}',
        detalle: det,
        onTap: () => _ir(DetallePendienteScreen(
            trainerId: t['id'] as int, nombre: '${t['nombre']}')),
      )));
    }
    if (_vencenHoy > 0) {
      filas.add((1, _filaUrgencia(
        icono: Icons.event_busy_rounded,
        color: AppColores.alerta,
        texto: 'Vencen hoy: $_vencenHoy',
        onTap: () => _ir(const ListasScreen(inicial: 0)),
      )));
    }
    if (_cumpleHoy > 0) {
      filas.add((3, _filaUrgencia(
        icono: Icons.cake_rounded,
        color: AppColores.exito,
        texto: 'Cumpleaños hoy: $_cumpleHoy',
        onTap: () => _ir(const CumpleanosScreen()),
      )));
    }
    // T4 (1.20): transferencias cobradas sin comprobar que el
    // dinero llegó a la cuenta del dueño.
    if (_porComprobar > 0) {
      filas.add((1, _filaUrgencia(
        icono: Icons.fact_check_rounded,
        color: AppColores.alerta,
        texto: 'Transferencias por comprobar: $_porComprobar',
        onTap: () => _ir(const ConciliacionScreen()),
      )));
    }
    // T5 (1.20): expedientes de diferencia de caja sin resolver
    // (FIN-23 de Argón).
    if (_diferenciasAbiertas > 0) {
      filas.add((1, _filaUrgencia(
        icono: Icons.balance_rounded,
        color: AppColores.alerta,
        texto: 'Diferencias de caja abiertas: $_diferenciasAbiertas',
        onTap: () => _ir(const DiferenciasCajaScreen()),
      )));
    }
    if (_stockBajo.isNotEmpty) {
      filas.add((0, _filaUrgencia(
        icono: Icons.inventory_2_rounded,
        color: AppColores.error,
        texto: 'Stock bajo: ${_stockBajo.length}',
        onTap: () => _ir(const SuplementosScreen()),
      )));
    }
    if (filas.isEmpty && _turnosOlvidados.isEmpty) {
      // SL-3 (G01-7, decisión de Jc): sin nada urgente la
      // tarjeta NO se pinta — la regla de que lo en cero no
      // ocupa manda sobre la vieja «fila honesta» («Nada
      // urgente hoy.» en una tarjeta entera).
      return const SizedBox.shrink();
    }
    // 1.50 A7b-20: el sort va AQUÍ, tras la última
    // inserción y justo antes de pintar.
    final filasOrdenadas = ordenarFilasSeveridad(filas);
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < filasOrdenadas.length; i++) ...[
            if (i > 0) const Divider(height: 12),
            filasOrdenadas[i].$2,
          ],
          if (_turnosOlvidados.isNotEmpty) ...[
            if (filasOrdenadas.isNotEmpty) const Divider(height: 12),
            // F2F-26 (115-08): los turnos olvidados van como FILA
            // del bloque (icono y color de alerta), no como Chip
            // muerto entre filas tocables. Siguen sin destino:
            // ninguna pantalla muestra el ayer.
            for (final a in _turnosOlvidados)
              _filaUrgencia(
                icono: Icons.schedule_rounded,
                color: AppColores.alerta,
                texto: 'Ayer sin cerrar: '
                    '${(('${a['entrenador_nombre'] ?? ''}').trim().isEmpty ? 'Sin nombre' : a['entrenador_nombre'])} '
                    '(${a['turno'] ?? ''})',
              ),
          ],
        ],
      ),
    );
  }

  /// Dashboard 1.19 (H5 Argón): «Hoy en sala» del entrenador:
  /// cumpleaños hoy + vencen hoy, SIN montos. Los nombres ya
  /// vienen filtrados por protegidos en `_cargarEntrenador`.
  /// Se muestran 3 nombres como mucho y el resto como «y N más».
  Widget _bloqueHoyEnSala() {
    String nombres(List<String> l) {
      if (l.length <= 3) return l.join(' · ');
      return '${l.take(3).join(' · ')} y ${l.length - 3} más';
    }

    // 1.50 (B1b-07): tarjeta de ceros fuera — sin cumpleaños ni
    // vencimientos no se pinta nada (antes salían dos filas
    // «Nadie»); con una sola categoría, una sola fila.
    if (_cumpleHoyNombres.isEmpty && _vencenHoyNombres.isEmpty) {
      return const SizedBox.shrink();
    }
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_cumpleHoyNombres.isNotEmpty)
            _filaUrgencia(
              icono: Icons.cake_rounded,
              color: AppColores.exito,
              texto: 'Cumpleaños hoy',
              detalle: nombres(_cumpleHoyNombres),
            ),
          if (_cumpleHoyNombres.isNotEmpty &&
              _vencenHoyNombres.isNotEmpty)
            const Divider(height: 12),
          if (_vencenHoyNombres.isNotEmpty)
            _filaUrgencia(
              icono: Icons.event_busy_rounded,
              color: AppColores.alerta,
              texto: 'Vencen hoy',
              detalle: nombres(_vencenHoyNombres),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Dashboard por rol (v1.2): el entrenador ve solo sus propios números.
    if (!_esDueno) return _buildEntrenador();
    // Argón Estadísticas #5: acotados siempre. Hoy morosos()
    // sale de los propios _activos (no puede excederlos),
    // pero si una definición cambia, un alDia negativo se
    // vería como un dato, no como un error.
    // F2F-28 (116-01): el stat y la leyenda de la barra usan LA
    // MISMA partición y el MISMO nombre («sin vencer»): fuera el
    // «al día» de 115 conviviendo con el «sin vencer» de 96.
    final alDia = segmentosBarraClientes(
            activos: _activos, porVencer: _porVencer, morosos: _morosos)
        .alDia;
    return Scaffold(
      appBar: appBarIron(
        'Panel del negocio',
        acciones: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _cargar,
          ),
        ],
      ),
      body: CruceEstados(
        // Corrección A1-D4 (auditoría 1 de la 1.28): el paso
        // esqueleto→contenido va con el fundido de la casa
        // (CruceEstados, 220 ms), como en las pantallas ya
        // migradas; el ternario directo cambiaba de golpe.
        estado: _cargando ? 'cargando' : 'contenido',
        child: _cargando
            // (M2-BC C5) esqueleto estructural en vez del
            // spinner genérico.
            ? const SkeletonDashboard()
            : RefrescoIron(
              onRefresh: _cargar,
              child: ListView(
                padding: const EdgeInsets.all(AppEspacio.lg),
                children: [
                  const SyncBanner(),
                  const SizedBox(height: AppEspacio.sm),
                  // G-A-01: espejo del banner del entrenador
                  // (H-B4): si la última carga falló, el dueño
                  // también lo sabe; antes esta vista no
                  // pintaba _falloCarga en ningún sitio.
                  if (_falloCarga) ...[
                    Tarjeta(
                      child: Row(
                        children: [
                          Icon(Icons.cloud_off_rounded,
                              color: AppColores.errorTexto(context)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'No se pudo actualizar el panel: '
                              'se muestran los últimos datos '
                              'cargados.',
                              style: AppTexto.secundario,
                            ),
                          ),
                          TextButton(
                            onPressed: () => _cargar(),
                            child: const Text('Reintentar'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppEspacio.sm),
                  ],
                  // 1.50 (B1b-01): las urgencias abren el panel,
                  // SOBRE el héroe del mes: el veredicto de campo
                  // «dinero primero» fue sobre el Mostrador, no
                  // sobre esta pantalla, y en día tranquilo el
                  // bloque en cero no pinta (SL-3), así que el
                  // héroe sigue abriendo sin coste.
                  if (_hayUrgencias) ...[
                    const EncabezadoSeccion(titulo: 'Hoy hay que…'),
                    _bloqueHoyHayQue(),
                    const SizedBox(height: AppEspacio.lg),
                  ],
                  // (M2-BC C1) la foto del mes sigue al bloque
                  // de urgencias (B1b-01).
                  _tarjetaHeroe(),
                  const SizedBox(height: AppEspacio.lg),
                  const EncabezadoSeccion(titulo: 'Ingresos'),
                  // 1.35 (UX-12): las tres cifras de ingreso
                  // pasan a UNA banda segmentada, con «hoy»
                  // encendida; cada segmento conserva su
                  // destino (el detalle del período).
                  _bandaIngresos(),
                  // 1.50 (B1b-05): el gráfico de ingresos por día
                  // ya no precede a lo accionable (Clientes y
                  // Balance): baja tras _desgloses() como cierre
                  // analítico del panel.
                  const EncabezadoSeccion(titulo: 'Clientes'),
                  Tarjeta(
                      child: Column(
                        children: [
                          // 1.50 (B1b-06): fila de 4 Expanded —
                          // el Wrap(spaceAround) podía caer 3+1 a
                          // 360 dp; la fila reparte el ancho en
                          // cuatro partes iguales siempre.
                          Row(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                  child: _statCliente(
                                      '$_activos', 'activos', null,
                                      () =>
                                          _ir(const BuscarScreen()))),
                              Expanded(
                                  child: _statCliente(
                                      '$alDia',
                                      'sin vencer',
                                      AppColores.exito,
                                      () =>
                                          _ir(const BuscarScreen()))),
                              Expanded(
                                  child: _statCliente(
                                      '$_porVencer',
                                      'por vencer',
                                      AppColores.naranja,
                                      () => _ir(const ListasScreen(
                                          inicial: 1)),
                                      // H3: total 3d con subtítulo «N hoy».
                                      // F2F-28 (116-11): «0 hoy» no se pinta.
                                      subtitulo: _vencenHoy > 0
                                          ? '$_vencenHoy hoy'
                                          : null)),
                              Expanded(
                                  child: _statCliente(
                                      '$_morosos',
                                      'vencidos',
                                      AppColores.error,
                                      () => _ir(ListasScreen(
                                          inicial: _tabVencidos)))),
                            ],
                          ),
                          const SizedBox(height: AppEspacio.md),
                          // (1.30 D4 · UI130-11) barra apilada de
                          // tres segmentos disjuntos con leyenda:
                          // la vieja pintaba todo lo no-«al día»
                          // sobre error y llamaba morosos también
                          // a los por vencer.
                          BarraClientesSegmentos(
                            activos: _activos,
                            porVencer: _porVencer,
                            morosos: _morosos,
                            onAlDia: () =>
                                _ir(const BuscarScreen()),
                            onPorVencer: () => _ir(
                                const ListasScreen(inicial: 1)),
                            onVencidos: () => _ir(
                                ListasScreen(inicial: _tabVencidos)),
                          ),
                          // v1.0.15: nuevos este mes + inactivos
                          if (_nuevos > 0 || _inactivos > 0) ...[
                            const SizedBox(height: AppEspacio.sm),
                            Container(
                              padding: const EdgeInsets.all(AppEspacio.sm),
                              decoration: BoxDecoration(
                                color: AppColores.info
                                    .withValues(alpha: 0.12),
                                borderRadius:
                                    BorderRadius.circular(AppRadio.sm),
                                border: Border.all(
                                    color: AppColores.info
                                        .withValues(alpha: 0.3)),
                              ),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceEvenly,
                                children: [
                                  if (_nuevos > 0)
                                    Text('$_nuevos nuevos',
                                        style: AppTexto.secundario.copyWith(color: AppColores.info, fontWeight: FontWeight.bold)),
                                  if (_inactivos > 0)
                                    Text('$_inactivos inactivos',
                                        style: AppTexto.secundario.copyWith(color: AppColores
                                                .textoSecundario(
                                                    context))),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                  ),
                  const SizedBox(height: AppEspacio.lg),
                  // Q2 (Argón): balance y desglose unificados.
                  const EncabezadoSeccion(
                      titulo: 'Balance y desglose del mes'),
                  // 1.40 (ADJ-SISG-01): la banda del balance
                  // neto abre el bloque.
                  _bandaBalance(),
                  const SizedBox(height: AppEspacio.md),
                  _desgloses(),
                  const SizedBox(height: AppEspacio.lg),
                  // 1.50 (B1b-05): cierre analítico — el gráfico
                  // con su selector de período (v1.0.15: 7 o 30
                  // días), tras el desglose.
                  Row(
                    children: [
                      const Expanded(
                          child: EncabezadoSeccion(
                              titulo: 'Ingresos por día')),
                      SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(
                              value: '7', label: Text('7 días')),
                          ButtonSegment(
                              value: '30', label: Text('30 días')),
                        ],
                        selected: {_periodoGrafico},
                        onSelectionChanged: (s) => setState(() {
                          _periodoGrafico = s.first;
                          // (M2-BC C2) la burbuja es del
                          // período anterior: se cierra.
                          _diaSel = null;
                          _detalleSel = null;
                        }),
                        style: SegmentedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppEspacio.sm),
                  _graficoDias(),
                  const SizedBox(height: AppEspacio.lg),
                  // Fila Plus/Casa (propuesta punto 9, solo conteos).
                  // Sin Plus (sin red o sobre el tope) solo Casa.
                  // 1.50 (B1b-12): la sección entra solo con
                  // algún conteo > 0 (antes entraba con Plus en
                  // cero, tarjeta de solo texto sin destino) y la
                  // tarjeta abre Invitados, donde viven Plus y
                  // Casa.
                  if (_casaActivas > 0 || (_plusVigentes ?? 0) > 0) ...[
                    // F2F-28 (116-07): la fila Plus/Casa va bajo su
                    // encabezado, no huérfana tras Balance.
                    const EncabezadoSeccion(titulo: 'Plus y Casa'),
                    Tarjeta(
                      onTap: () => _ir(const InvitadosScreen()),
                      child: Text(
                        [
                          if ((_plusVigentes ?? 0) > 0)
                            // 116-07: con su sustantivo.
                            'Plus vigentes: $_plusVigentes usuarios',
                          if (_casaActivas > 0)
                            'Cuentas Casa: $_casaActivas',
                        ].join(' · '),
                        style: AppTexto.secundario,
                      ),
                    ),
                    const SizedBox(height: AppEspacio.lg),
                  ],
                  // Q3 (Argón): el ranking degrada a UNA fila
                  // compacta al final, sin trofeos.
                  // 1.35 (UX-12): los dos entrenadores se
                  // COMPARAN en la portada — nombre, cifra y
                  // su barra proporcional — con los mismos
                  // datos de siempre (los dos primeros del
                  // ranking del mes).
                  // 1.50 (B1b-12): el Ranking solo con ≥2
                  // entrenadores (con uno, la barra al 1.0 no
                  // compara nada) y su tarjeta abre la comparativa.
                  if (_ranking.length >= 2) ...[
                    EncabezadoSeccion(
                        titulo: _ranking.length > 2
                            ? 'Ranking del mes (2 de ${_ranking.length})'
                            : 'Ranking del mes'),
                    Tarjeta(
                      onTap: () =>
                          _ir(const ComparativaEntrenadoresScreen()),
                      padding: const EdgeInsets.all(AppEspacio.md),
                      child: Builder(builder: (context) {
                        final dos = _ranking.take(2).toList();
                        final maximo = dos
                            .map((e) =>
                                (e['total'] as num?)?.toDouble() ??
                                0)
                            .fold<double>(0, (m, v) => v > m ? v : m);
                        return Column(
                          children: [
                            for (var i = 0; i < dos.length; i++) ...[
                              if (i > 0)
                                const SizedBox(
                                    height: AppEspacio.md),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                        '${i + 1}° ${dos[i]['nombre'] ?? ''}',
                                        style: AppTexto.cuerpo,
                                        maxLines: 1,
                                        overflow:
                                            TextOverflow.ellipsis),
                                  ),
                                  Text(
                                      '${fmtMonto((dos[i]['total'] as num?)?.toDouble() ?? 0)} CUP',
                                      style: AppTexto.cuerpo.copyWith(
                                          fontWeight:
                                              FontWeight.w700)),
                                ],
                              ),
                              const SizedBox(height: AppEspacio.xs),
                              Container(
                                height: 8,
                                decoration: BoxDecoration(
                                  color: AppColores.borde(context),
                                  borderRadius:
                                      BorderRadius.circular(4),
                                ),
                                child: FractionallySizedBox(
                                  alignment: Alignment.centerLeft,
                                  widthFactor: maximo <= 0
                                      ? 0
                                      : (((dos[i]['total'] as num?)
                                                  ?.toDouble() ??
                                              0) /
                                          maximo),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: i == 0
                                          ? AppColores.naranja
                                          : AppColores.naranja
                                              .withValues(alpha: 0.45),
                                      borderRadius:
                                          BorderRadius.circular(4),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        );
                      }),
                    ),
                    const SizedBox(height: AppEspacio.lg),
                  ],
                ],
              ),
            ),
      ),
    );
  }
}

/// (1.30 D4 · UI130-11) Partición DISJUNTA de los activos
/// para la barra de Clientes del Dashboard. El «al día» del
/// conteo de la tarjeta es activos − vencidos (incluye a
/// los por vencer, y esa cifra NO cambia); el segmento
/// verde de la barra es el resto tras quitar por vencer
/// y vencidos, como en el mockup aprobado (128 = 96 +
/// 19 por vencer + 13 vencidos). Corrección E3 (C6-02):
/// ese segmento se rotula «Sin vencer», NO «al día» — la
/// misma pantalla decía «al día» con dos cifras distintas
/// (115 en la tarjeta, 96 en la leyenda). Con las
/// acotaciones, los tres segmentos suman SIEMPRE el
/// total de activos y ninguno sale negativo aunque un
/// conteo venga desfasado.
({int alDia, int porVencer, int vencidos}) segmentosBarraClientes({
  required int activos,
  required int porVencer,
  required int morosos,
}) {
  final a = activos < 0 ? 0 : activos;
  final v = morosos.clamp(0, a);
  final p = porVencer.clamp(0, a - v);
  return (alDia: a - p - v, porVencer: p, vencidos: v);
}

/// (1.30 D4 · UI130-11) Barra apilada de tres segmentos
/// de la tarjeta de Clientes: sin vencer (verde), por vencer
/// (naranja) y vencidos (rojo). Cada segmento es tocable a
/// su lista, como ya lo son los conteos de la tarjeta.
/// 1.50 (B1b-06): sin leyenda de conteos debajo (duplicaba
/// la fila de stats). Con 0 activos, barra neutra.
class BarraClientesSegmentos extends StatelessWidget {
  final int activos;
  final int porVencer;
  final int morosos;
  final VoidCallback? onAlDia;
  final VoidCallback? onPorVencer;
  final VoidCallback? onVencidos;

  const BarraClientesSegmentos({
    super.key,
    required this.activos,
    required this.porVencer,
    required this.morosos,
    this.onAlDia,
    this.onPorVencer,
    this.onVencidos,
  });

  Widget _segmento(String clave, int conteo, Color color,
      String etiqueta, VoidCallback? alTocar) {
    return Expanded(
      flex: conteo,
      // 1.30 (Oleada D6, UI130-22): el segmento se
      // anuncia con su leyenda y su conteo (era un
      // GestureDetector sin etiqueta sobre 10 dp).
      child: Semantics(
        button: alTocar != null,
        label: '$etiqueta: $conteo',
        child: GestureDetector(
          key: ValueKey(clave),
          onTap: alTocar,
          behavior: HitTestBehavior.opaque,
          // F2F-28 (116-02): diana táctil de 48 dp con la barra
          // visible de 10 dp centrada — antes se tocaba sobre
          // los 10 dp pelados.
          child: Container(
            height: 48,
            color: Colors.transparent,
            alignment: Alignment.center,
            child: Container(height: 10, color: color),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final seg = segmentosBarraClientes(
        activos: activos,
        porVencer: porVencer,
        morosos: morosos);
    return Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadio.sm),
          child: activos <= 0
              ? Container(
                  key: const ValueKey('seg-neutra'),
                  height: 48,
                  alignment: Alignment.center,
                  child: Container(
                    height: 10,
                    color: AppColores.borde(context)
                        .withValues(alpha: 0.35),
                  ),
                )
              : Row(
                  children: [
                    if (seg.alDia > 0)
                      _segmento('seg-al-dia', seg.alDia,
                          AppColores.exito, 'Sin vencer', onAlDia),
                    if (seg.porVencer > 0)
                      _segmento('seg-por-vencer', seg.porVencer,
                          AppColores.naranja, 'Por vencer',
                          onPorVencer),
                    if (seg.vencidos > 0)
                      _segmento('seg-vencidos', seg.vencidos,
                          AppColores.error, 'Vencidos',
                          onVencidos),
                  ],
                ),
        ),
        // 1.50 (B1b-06): la leyenda de conteos salió — repetía
        // las cifras que la fila de stats de la misma tarjeta
        // ya pinta encima. El segmento conserva su etiqueta
        // semántica con el conteo (Semantics en _segmento).
      ],
    );
  }
}
