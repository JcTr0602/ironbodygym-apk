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
import 'dialogo_pago.dart';
import 'diseno.dart';
import 'ficha.dart';
import 'permisos_ui.dart';
import 'preview_cobro.dart';
import '../app_log.dart';
import '../permisos_entrenador.dart';
import '../sync.dart';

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

/// 1.50 A7c-16 (PURO): la clave de turno de una fila de
/// diarios del detalle de Mi Día. Solo mañana/tarde/noche
/// (normalizados: trim, minúsculas, «manana»→«mañana») son
/// turnos; TODO lo demás —ausente, vacío o un valor
/// legado/errata— va a la bolsa temporal «sin_turno», que
/// solo se pinta cuando existen esos importes. Antes todo
/// lo no-tarde/noche se atribuía a «mañana» en silencio e
/// inflaba ese turno, mientras turnosCerradosDelDetalle
/// IGNORA los desconocidos: dos criterios para el mismo
/// dato.
const kClaveSinTurnoMiDia = 'sin_turno';

String claveTurnoDiarioMiDia(Object? turnoCrudo) {
  final t = '${turnoCrudo ?? ''}'
      .trim()
      .toLowerCase()
      .replaceAll('manana', 'mañana');
  if (t == 'mañana' || t == 'tarde' || t == 'noche') return t;
  return kClaveSinTurnoMiDia;
}

/// 1.50 A7c-03 (PURO): ¿la carga en curso merece el
/// EstadoCargando a pantalla completa? SOLO la primera
/// carga de la pantalla; en recargas posteriores el
/// contenido se conserva con un aviso discreto de
/// actualización (la lista queda viva con indicador
/// superior al refrescar).
bool estadoCargandoPantallaCompletaMiDia({
  required bool cargando,
  required bool primeraCargaHecha,
}) =>
    cargando && !primeraCargaHecha;

/// 1.50 (P150-C, patrón A9f-03 — análogo al de
/// historial_entrenador): futuro lanzado en paralelo cuyo
/// error NUNCA queda «sin manejar»: lleva un catchError que
/// lo retiene, y al esperarlo en su punto de uso se relanza
/// igual que si se hubiera esperado directo. Sin esto, si
/// la carga sale antes por otra lectura que también cae
/// (BD rota: caen DOS lectores de `clientes` — `vencenHoy`
/// en paralelo y `mirrorPorIds` en serie), el futuro
/// hermano nunca se espera y su error queda asíncrono no
/// envuelto — la pantalla pinta el EstadoError, pero el
/// error suelto queda suelto en la zona. El comportamiento
/// de la carga no cambia: el mismo error llega al mismo
/// catch de _cargar, en el mismo orden.
class _FuturoEsperable<T> {
  _FuturoEsperable(Future<T> f) {
    _retenido = f.then<Object?>((v) => v, onError: (Object e, StackTrace st) {
      _error = e;
      _traza = st;
      return null;
    });
  }

  late final Future<Object?> _retenido;
  Object? _error;
  StackTrace? _traza;

  Future<T> esperar() async {
    final v = await _retenido;
    final e = _error;
    if (e != null) Error.throwWithStackTrace(e, _traza ?? StackTrace.current);
    return v as T;
  }
}

_FuturoEsperable<T> _esperable<T>(Future<T> f) => _FuturoEsperable<T>(f);

class MiDiaScreen extends StatefulWidget {
  const MiDiaScreen({super.key});

  @override
  State<MiDiaScreen> createState() => _MiDiaScreenState();
}

class _MiDiaScreenState extends State<MiDiaScreen>
    with WidgetsBindingObserver {
  bool _cargando = true;

  /// 1.50 A7c-03: ya hubo una carga buena en esta pantalla
  /// — desde entonces las recargas conservan el contenido
  /// (con aviso discreto de actualización) en vez de
  /// sustituirlo por el EstadoCargando a pantalla completa,
  /// que perdía scroll y expansiones.
  bool _primeraCargaHecha = false;

  // 1.50 (A7c-22): el día de La Habana con el que nació la
  // foto actual — si la app cruza la medianoche con el
  // proceso vivo, al volver a primer plano se recarga:
  // antes «Hoy» seguía siendo ayer hasta un refresco manual.
  String _diaFoto = '';
  // 1.49 (A7c-13): token de generación de carga — una
  // carga vieja y lenta NO puede sobrescribir el estado
  // de la nueva (ni sus listas, ni bajar _cargando, ni
  // borrar/marcar _falloCarga). Cada arranque de carga
  // (Hoy, Mes o Detalle) toma el token siguiente y solo
  // aplica su resultado si sigue siendo la vigente; las
  // vistas se sustituyen entre sí por el mismo token,
  // que es el single-flight efectivo de esta pantalla:
  // nunca hay dos fotos «vivas» a la vez.
  int _genCarga = 0;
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
  // F2G-22 (126-05): el desglose «por entrenador» salió de la
  // vista Hoy (duplicaba los cobros sin método ni hora).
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
    WidgetsBinding.instance.addObserver(this);
    final n = ahoraHabana();
    _mesAnio = n.year;
    _mesMes = n.month;
    _diaFoto = _hoyCorto();
    _cargar();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 1.50 (A7c-22): solo se recarga si el DÍA cambió —
    // un resumed cualquiera no toca la vista.
    if (state != AppLifecycleState.resumed) return;
    final hoy = _hoyCorto();
    if (hoy == _diaFoto) return;
    _diaFoto = hoy;
    final n = ahoraHabana();
    _mesAnio = n.year;
    _mesMes = n.month;
    _reintentarModoActual();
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
    final gen = ++_genCarga;
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    try {
      await _cargarDatos(gen);
      // SL-3 (G01-3): una carga buena retira la marca de
      // fallo (el Reintentar de EstadoError la relanza).
      if (mounted && gen == _genCarga && _falloCarga) {
        setState(() => _falloCarga = false);
      }
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      // SL-3 (G01-3): y se NOMBRA en pantalla — las listas
      // vacías tras el fallo no son «todo al día».
      if (mounted && gen == _genCarga) {
        setState(() => _falloCarga = true);
      }
    } finally {
      if (mounted && gen == _genCarga && _cargando) {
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

  /// 20×20 T4 · S01-127: guarda del cobro desde «Por
  /// cobrar hoy» — el flujo es el canónico de la casa
  /// (permiso operativo, bloqueo de Casa, diálogo de pago
  /// y preview con recibo, como en Listas y la ficha).
  bool _cobrandoPorCobrar = false;

  Future<void> _cobrarPorCobrar(Map<String, dynamic> c) async {
    if (_cobrandoPorCobrar) return;
    _cobrandoPorCobrar = true;
    try {
      if (!await permisoOperativoOkConRefresco(context,
          () => PermisosEntrenador().canCobrarPagos, 'cobrar pagos')) {
        return;
      }
      if (!mounted) return;
      if (await mostrarBloqueoCasa(context, c)) return;
      if (!mounted) return;
      final payload = await pagoDialogo(context, c);
      if (payload == null || !mounted) return;
      final resultado = await cobrarConPreviewYRecibo(
        context: context,
        nombreCliente: '${c['nombre'] ?? ''}',
        payload: payload,
      );
      if (!mounted) return;
      if (resultado == ResultadoCobro.deshecho) {
        mostrarSnack(context, 'Cobro deshecho',
            significado: SignificadoChip.exito);
      }
      if (resultado == ResultadoCobro.guardado ||
          resultado == ResultadoCobro.deshecho) {
        _cargar();
        SyncEngine.instance.push();
      }
    } finally {
      _cobrandoPorCobrar = false;
    }
  }

  Future<void> _cargarDatos(int gen) async {
    setState(() => _cargando = true);
    final hoy = _hoyCorto();
    final soloTid = _filtroEntrenador;
    // 1.49 (A7c-02): las lecturas independientes de la
    // carga NACEN a la vez aquí y se esperan en su punto
    // de uso — antes esperaban en serie una tras otra en
    // cada carga (anulados → pagos → vencen → por método
    // → diarios → sin reporte).
    final fAnulados =
        _esperable(LocalDb.instance.pagosAnuladosEnCola());
    final fVencen = _esperable(vencenHoy());
    final fPorMetodo = _esperable(cobradoHoyPorMetodo(
      soloTelegramId: soloTid,
      excluirProtegidos: !AuthService().isOwner,
      excluirPrueba: true,
    ));
    final fDiarios =
        _esperable(resumenDiarioPorTurno(hoy, soloTelegramId: soloTid));
    final fSinReporte =
        _esperable(turnosSinReporte(hoy, soloTelegramId: soloTid));
    // 1.49 (A7c-01): los pagos de hoy se leen PRIMERO y
    // los clientes se traen SOLO por sus ids (mirrorPorIds)
    // — antes se decodificaba el espejo entero de clientes
    // en cada carga para los nombres/fotos de los pagos
    // del día. Los tres mapas de abajo se alimentan solo
    // de esas filas, que son las únicas que se consultan.
    // v1.3.4 (ítem 2): columna `fecha` indexada en vez de allMirror.
    final pagosHoy = await LocalDb.instance
        .pagosDelDia(hoy, soloTelegramId: soloTid);
    final clientes = await LocalDb.instance.mirrorPorIds(
        'clientes',
        <int>{
          for (final p in pagosHoy)
            if ((p['cliente_id'] as num?) != null)
              (p['cliente_id'] as num).toInt(),
        }.toList());
    // 1.50 (A7c-14): los tres mapas normalizan el id con
    // la MISMA conversión que clientePorId ((as num?)?.toInt()):
    // antes nombres/fotos exigían `is int` y un id numérico
    // no-entero rompía la carga entera de cobros del día.
    final nombres = <int, String>{
      for (final c in clientes)
        if ((c['id'] as num?) != null)
          (c['id'] as num).toInt(): '${c['nombre'] ?? '—'}'
    };
    final fotos = <int, String?>{
      for (final c in clientes)
        if ((c['id'] as num?) != null)
          (c['id'] as num).toInt(): c['foto_storage'] as String?,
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
    final anuladosCola = await fAnulados.esperar();
    for (final p in pagosHoy) {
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
      // 20×20 T2 · S01-110: el monto ausente viaja
      // como null (sin dato), no como 0 inventado: la
      // fila lo pinta «—» y la suma de la lista lo salta.
      final monto = (p['monto'] as num?)?.toDouble();
      cobrados.add({
        // G-A-03 (1.39): el id viaja en el mapa para que la
        // fila de «Cobros realizados hoy» pueda abrir la ficha.
        'cliente_id': (p['cliente_id'] as num?)?.toInt(),
        'nombre': nombres[(p['cliente_id'] as num?)?.toInt()] ?? '—',
        'monto': monto,
        // 20×20 T2 · S01-109: método y período viajan
        // crudos (pueden faltar): inventar «efectivo» /
        // «mensual» presentaba como hecho lo que no
        // consta; la fila los nombra «sin método» /
        // «sin período» cuando faltan.
        'metodo': p['metodo']?.toString(),
        'periodo': p['periodo']?.toString(),
        'foto_storage': fotos[(p['cliente_id'] as num?)?.toInt()],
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
      return ((b['monto'] as double?) ?? 0)
          .compareTo((a['monto'] as double?) ?? 0);
    });
    // 1.49 (A7c-08): el agrupado por entrenador que aquí
    // se construía completo quedó sin ningún lector al
    // retirarse su desglose (F2G-22): fuera el mapa muerto.
    // P1#3: los protegidos no aparecen en "Por cobrar hoy" para
    // un no-dueño (esVistaProtegida ya es false para el dueño).
    final porCobrar =
        (await fVencen.esperar()).where((c) => !esVistaProtegida(c)).toList();
    // 1.39 (G10-06, nº 86): el titular sale de la vía canónica
    // pero excluyendo lo que las listas de esta pantalla ya
    // excluyen: protegidos para el no-dueño (la lista los
    // oculta y el total los sumaba, filtrando su importe) y
    // cuentas de prueba (fuera de «Por cobrar» vía vencenHoy;
    // el total las sumaba).
    final porMetodo = await fPorMetodo.esperar();
    // v1.3.2: pagos diarios por turno y turnos sin reporte.
    final diariosPorTurno = await fDiarios.esperar();
    final sinReporte = await fSinReporte.esperar();
    if (mounted && gen == _genCarga) {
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
        _diariosPorTurno = diariosPorTurno;
        _turnosSinReporte = sinReporte;
        _cargando = false;
        _primeraCargaHecha = true;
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
    final gen = ++_genCarga;
    // 1.36 H-B2 (136-635): red de seguridad como _cargar —
    // un fallo aquí dejaba el spinner eterno (la bandera
    // solo bajaba en el camino feliz).
    try {
      await _cargarMesDatos(gen);
    } catch (e) {
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (mounted && gen == _genCarga) {
        setState(() {
          _falloCarga = true;
          _cargando = false;
        _primeraCargaHecha = true;
        });
      }
    }
  }

  Future<void> _cargarMesDatos(int gen) async {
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
    if (mounted && gen == _genCarga) {
      setState(() {
        _diasMes = diasMes;
        _totalMes = totalMes;
        _cargando = false;
        _primeraCargaHecha = true;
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
    final gen = ++_genCarga;
    // 136-635: misma red que _cargarMes.
    try {
      await _cargarDiaDetalleDatos(fechaIso, gen);
    } catch (e) {
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (mounted && gen == _genCarga) {
        setState(() {
          _falloCarga = true;
          _cargando = false;
        _primeraCargaHecha = true;
        });
      }
    }
  }

  Future<void> _cargarDiaDetalleDatos(String fechaIso, int gen) async {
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
      // 1.50 A7c-16: bolsa «Sin turno» para lo desconocido
      // (con registro interno del valor recibido), en vez
      // de inflar «mañana».
      final key = claveTurnoDiarioMiDia(d['turno']);
      if (key == kClaveSinTurnoMiDia) {
        final crudo = '${d['turno'] ?? ''}'.trim();
        if (crudo.isNotEmpty) {
          AppLog.aviso('ui', 'midia_turno_desconocido',
              d: 'turno="$crudo" total=${d['total']}');
        }
        porTurno.putIfAbsent(key, () => []);
        totales.putIfAbsent(key, () => 0);
      }
      porTurno[key]!.add(d);
      totales[key] = totales[key]! +
          ((d['total'] as num?)?.toDouble() ?? 0);
    }
    // Cruzar con turnos_cierre para saber si el turno ya
    // cerró caja (136-636: filtrado por el entrenador de
    // la vista cuando la vista es de un entrenador).
    var cerrados = <String>{};
    // 1.50 (A7c-15 · ADJ-150-11 acotada): la lectura de
    // turnos_cierre ya NO va en catch vacío — el envoltorio
    // (_cargarDiaDetalle) marca _falloCarga solo si el error
    // le LLEGA, y este catch lo interceptaba en silencio:
    // un fallo dejaba `cerrados` vacío sin registro y el
    // detalle pintaba los turnos sin su sello de cerrados
    // como si se hubiera comprobado. Ahora: log + marca
    // (la bandera de carga existente, aplicada en el
    // setState de abajo).
    var falloCierres = false;
    try {
      // 1.49 (A7c-01): solo los cierres de ESTA fecha,
      // filtrados en SQL — turnosCerradosDelDetalle
      // vuelve a comprobar el prefijo sobre estas filas.
      final cierres = await LocalDb.instance
          .mirrorPorPrefijoFecha('turnos_cierre', 'fecha', fechaIso);
      cerrados = turnosCerradosDelDetalle(cierres, fechaIso, soloTid);
    } catch (e) {
      AppLog.error('ui', 'midia_turnos_cierre_fallo', d: '$e');
      falloCierres = true;
    }
    if (mounted && gen == _genCarga) {
      setState(() {
        _diariosPorTurnoDet = porTurno;
        _totalPorTurnoDet = totales;
        _turnosCerrados = cerrados;
        _cargando = false;
        _primeraCargaHecha = true;
        _falloCarga = falloCierres;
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
      body: estadoCargandoPantallaCompletaMiDia(
              cargando: _cargando,
              primeraCargaHecha: _primeraCargaHecha)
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
                // 1.50 A7c-03: recarga con contenido vivo —
                // aviso discreto de actualización arriba.
                if (_cargando)
                  const LinearProgressIndicator(minHeight: 2),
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
    const nombres = {
      'mañana': 'Mañana',
      'tarde': 'Tarde',
      'noche': 'Noche',
      // 1.50 A7c-16: la bolsa temporal de lo desconocido.
      kClaveSinTurnoMiDia: 'Sin turno',
    };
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
                          // F2G-22 (126-17): con el ChipEstado
                          // semántico de la casa, no Colors.green
                          // crudo (≈2,8:1 sobre su tinte).
                          const ChipEstado.semantico(
                              texto: 'Caja cerrada',
                              significado: SignificadoChip.exito),
                      ],
                    ),
                    subtitle: Text(
                        '${items.length == 1 ? '1 pago' : '${items.length} pagos'} · ${porQuien.keys.join(', ')}'),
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


  /// 1.49 (A7c-12): _contenidoHoy partido en sus cinco
  /// secciones — extracción mecánica, misma lista y
  /// mismo orden de pintura.
  List<Widget> _seccionHeroeHoy(double sumaLista) =>
      [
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
      // 1.50 (B1b-10): el héroe se alinea a la IZQUIERDA (antes
      // la Column centraba todo y el microtexto blanco al 85 %
      // flotaba en el centro). El color naranja NO se toca:
      // es la superficie de Mi Día, distinta al Panel (B1b-04).
      crossAxisAlignment: CrossAxisAlignment.start,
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
        // 1.50 (B1b-10): el descuadre (F2G-21) y la suma
        // incompleta (YB-TRA-08) salen del héroe a su tarjeta
        // de aviso propia (_seccionAvisoHeroeHoy): el héroe
        // presenta cifras; los avisos van en su sitio.
      ],
    ),
  ),
  const SizedBox(height: 16),
  ];

  /// 1.50 (B1b-10): tarjeta de aviso propia, tras el héroe,
  /// con el descuadre total/lista y la suma incompleta.
  List<Widget> _seccionAvisoHeroeHoy(double sumaLista) => [
        if ((_totalHoy - sumaLista).abs() > 0.009 ||
            _sumaIncompleta > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: AppEspacio.md),
            child: Tarjeta(
              color: AppColores.alerta,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // F2G-21 (126-04): la diferencia se NOMBRA.
                  // 20×20 T2 · S01-129: el texto es
                  // consciente del signo — «Incluye X de
                  // cobros aún sin reflejar» solo vale con
                  // la diferencia a favor del total; al
                  // revés, la lista suma por encima y se
                  // dice así.
                  if ((_totalHoy - sumaLista).abs() > 0.009)
                    Text(
                        _totalHoy - sumaLista > 0
                            ? 'Incluye ${fmtMonto(_totalHoy - sumaLista)} CUP '
                                'de cobros aún sin reflejar en la lista de abajo.'
                            : 'La lista de abajo suma '
                                '${fmtMonto(sumaLista - _totalHoy)} CUP '
                                'por encima del total cobrado.',
                        style: AppTexto.secundario.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w700)),
                  // Yunque B (YB-TRA-08): desglose incompleto.
                  if (_sumaIncompleta > 0)
                    Text(
                        '⚠ $_sumaIncompleta operación(es) '
                        'no se pudieron sumar: el desglose '
                        'puede estar incompleto',
                        style: AppTexto.secundario
                            .copyWith(color: Colors.white)),
                ],
              ),
            ),
          ),
      ];

  List<Widget> _seccionAvisoTurnosHoy() =>
      [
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
  const SizedBox(height: 16),
  ];

  List<Widget> _seccionPorCobrarHoy() =>
      [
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
            title: Text(
                '${c['nombre'] ?? 'Cliente sin nombre'}'),
            subtitle: Text(
                'Vence hoy · ${fmtFecha(c['pagado_hasta'] as String?)}'),
            // F2G-22 (126-10): la lista accionable
            // dice su acción: «Cobrar».
            // 20×20 T4 · S01-127: y la HACE — el rótulo
            // era un Text inerte y el toque de la fila
            // abría la ficha: la acción con consecuencia
            // lleva su verbo en un botón de verdad que
            // abre el cobro; la fila sigue abriendo la
            // ficha (G-A-03), que es otro destino y ya
            // no se disfraza de cobro.
            trailing: TextButton(
              onPressed: (c['id'] as num?)?.toInt() == null
                  ? null
                  : () => _cobrarPorCobrar(c),
              child: const Text('Cobrar',
                  style: TextStyle(
                      color: AppColores.naranja,
                      fontWeight: FontWeight.w700)),
            ),
          ),
        ),
      ),
  ];

  List<Widget> _seccionTurnosHoy() =>
      [
  // F2G-22 (126-06): tarjetas de turno SOLO con
  // datos (fuera «0 CUP / 0 pagos» fantasma) y con
  // todos los turnos que existan, también «noche».
  if (['mañana', 'tarde', 'noche'].any((t) =>
      ((_diariosPorTurno[t]?['total'] ?? 0) as num) >
          0 ||
      ((_diariosPorTurno[t]?['cantidad'] ?? 0) as num) >
          0)) ...[
  const Text('Pagos diarios por turno',
      style: AppTexto.subtitulo),
  const SizedBox(height: 8),
  Row(
    children: [
      for (final t in ['mañana', 'tarde', 'noche'].where((t) => ((_diariosPorTurno[t]?['total'] ?? 0) as num) > 0 || ((_diariosPorTurno[t]?['cantidad'] ?? 0) as num) > 0))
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
                          : t == 'tarde'
                              ? 'Tarde'
                              : 'Noche',
                      style: AppTexto
                          .secundario),
                  Text(
                    '${fmtMonto(_diariosPorTurno[t]?['total'] ?? 0)} CUP',
                    style: AppTexto.titulo,
                  ),
                  Text(
                      // F2G-22 (126-19): plural declinado.
                      '${(_diariosPorTurno[t]?['cantidad'] ?? 0).toInt() == 1 ? '1 pago' : '${(_diariosPorTurno[t]?['cantidad'] ?? 0).toInt()} pagos'}'),
                ],
              ),
            ),
          ),
        ),
    ],
  ),
  ],
  ];

  List<Widget> _seccionCobradosHoy() =>
      [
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
                // 20×20 T2 · S01-109: sin método no hay
                // icono de billete que lo afirme: icono
                // de duda.
                c['metodo'] == 'transferencia'
                    ? Icons.smartphone_rounded
                    : c['metodo'] == 'efectivo'
                        ? Icons.payments_rounded
                        : Icons.help_outline_rounded,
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
                // 20×20 T2 · S01-109: lo que falta se
                // dice («sin período» / «sin método»).
                '${(c['periodo'] as String?)?.isNotEmpty == true ? etiquetaPeriodo(c) : 'Sin período'} · '
                '${c['metodo'] == 'transferencia' ? 'Transferencia' : c['metodo'] == 'efectivo' ? 'Efectivo' : 'Sin método'}'
                '${_horaCobro(c)}'),
            trailing: Text(
              // 20×20 T2 · S01-110: sin monto, «—» (no
              // «0 CUP» inventado).
              c['monto'] == null
                  ? '—'
                  : '${fmtMonto(c['monto'])} CUP',
              style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  color: AppColores.naranja),
            ),
          ),
        ),
      ),
  const SizedBox(height: 24),
  ];

  Widget _contenidoHoy() {
    // 1.49 (A7c-05): la suma de la lista visible se
    // calcula UNA vez por build — el héroe la plegaba
    // dos veces (en su condición y en su texto) en cada
    // reconstrucción.
    final sumaLista = _cobrados.fold<double>(
        0, (a, c) => a + ((c['monto'] as double?) ?? 0));
    return ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: [
      ..._seccionHeroeHoy(sumaLista),
      ..._seccionAvisoHeroeHoy(sumaLista),
      ..._seccionAvisoTurnosHoy(),
      ..._seccionPorCobrarHoy(),
      ..._seccionTurnosHoy(),
      ..._seccionCobradosHoy(),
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
        // 1.50 (A7c-23): si el fichero desaparece o se
        // corrompe entre enCache() y la decodificación, se
        // pinta el fallback de siempre, no la caja rota.
        errorBuilder: (_, __, ___) => widget.fallback,
      ),
      ),
    );
  }
}
