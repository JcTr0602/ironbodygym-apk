/// 👥 Historial por entrenador (solo dueño).
/// Muestra por cada entrenador: total cobrado en el mes, nº de pagos,
/// nº de inscripciones y pendiente actual por entregar.
library;

import 'package:flutter/material.dart';

import '../auth.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'comparativa_entrenadores.dart';
import 'detalle_entrenador.dart';
import 'diseno.dart';
import 'widgets.dart';
import 'skeleton.dart';
import '../app_log.dart';
import '../entrenador_identidad.dart';

/// Yunque 4 (L5-3): agregación «cobrado del mes por
/// entrenador» de esta pantalla, pura para poder fijarla
/// con test. Aplica los dos saltos del detalle
/// (detalle_entrenador): pago anulado (marca en el JSON u
/// anulación viva en cola) y Cuenta a la Casa fuera — la
/// lista y el detalle deben ser la misma cifra.
({Map<String, double> cobrado, Map<String, int> numPagos,
    Map<String, String> nombres})
    agregarCobradoPorEntrenador(
  List<Map<String, dynamic>> pagos,
  Set<int> anuladosEnCola,
  Set<int> cuentasCasa, {
  List<Map<String, dynamic>> diarios = const [],
  String? prefijoMes,
  Map<String, int> tidPorNombre = const {},
  Map<int, String> nombresCanon = const {},
  // 1.50 A9f-16: cuentas de prueba — sus pagos salen del
  // cobrado vía pagoExcluidoDetalle, como en el detalle.
  Set<int> cuentasPrueba = const {},
}) {
  final cobrado = <String, double>{};
  final numPagos = <String, int>{};
  final nombres = <String, String>{};
  void suma(Map<String, dynamic> fila, double monto) {
    // 1.39 G8-02 (consolidado nº12): agrupar por IDENTIDAD
    // (claveIdentidadEntrenador, el patrón T86 de la
    // comparativa), no por el nombre en texto: dos tocayos
    // ya no se mezclan y «Gabriel»/«gabriel » ya no parten
    // a la misma persona en dos.
    final clave =
        claveIdentidadEntrenador(fila, tidPorNombre: tidPorNombre);
    final tid = clave.startsWith('tid:')
        ? int.tryParse(clave.substring(4))
        : null;
    nombres[clave] = (tid != null ? nombresCanon[tid] : null) ??
        nombreEntrenadorDeFila(fila);
    cobrado[clave] = (cobrado[clave] ?? 0) + monto;
    numPagos[clave] = (numPagos[clave] ?? 0) + 1;
  }

  for (final p in pagos) {
    if (esPagoAnulado(p, anuladosEnCola)) continue;
    final cidCasa = (p['cliente_id'] as num?)?.toInt();
    if (cidCasa != null && cuentasCasa.contains(cidCasa)) continue;
    // 1.50 A9f-16: cortesías/promos y cuentas de prueba
    // fuera del cobrado (la misma exclusión del detalle;
    // cambia los totales de ESTE informe, no la nómina).
    if (pagoExcluidoDetalle(p, cuentasPrueba: cuentasPrueba)) {
      continue;
    }
    suma(p, (p['monto'] as num?)?.toDouble() ?? 0);
  }
  // 1.39 G8-02: los pagos DIARIOS del mes también son
  // cobrado del entrenador (el detalle del mismo mes los
  // suma; sin este bucle la tarjeta y el detalle diferían).
  if (prefijoMes != null) {
    for (final d in diarios) {
      if (mesHabanaDe(d['fecha']) != prefijoMes) continue;
      // 1.50 A9f-16: la misma exclusión en los diarios.
      if (pagoExcluidoDetalle(d, cuentasPrueba: cuentasPrueba)) {
        continue;
      }
      suma(
        {...d, 'telegram_user_id': d['registrado_por']},
        (d['total'] as num?)?.toDouble() ?? 0,
      );
    }
  }
  return (cobrado: cobrado, numPagos: numPagos, nombres: nombres);
}

/// 1.39 G8-02: clave de identidad para un NOMBRE suelto (las
/// listas por nombre de inscripciones/pendiente se unen al
/// cobrado por esta vía: ID si el nombre resuelve a uno).
String claveIdentidadPorNombre(
  String nombre, {
  Map<String, int> tidPorNombre = const {},
}) {
  final tid = tidPorNombre[nombre.trim().toLowerCase()];
  if (tid != null) return 'tid:$tid';
  return 'nom:${nombre.trim().toLowerCase()}';
}

/// F02-PB (z14_turnos-2): decisión PURA de publicar un
/// cambio de `_falloCarga`: solo si la generación de ESTA
/// carga sigue siendo la vigente al terminar. Un fallo
/// tardío de otro mes no tapa un mes que cargó bien, ni un
/// éxito tardío limpia el error de un mes que falló.
bool debePublicarFalloCarga({
  required int genEstaCarga,
  required int genVigente,
}) =>
    genEstaCarga == genVigente;

/// 1.50 (P150-C, patrón A9f-03): futuro lanzado en paralelo
/// cuyo error NUNCA queda «sin manejar»: lleva un catchError
/// que lo retiene, y al esperarlo en su punto de uso se
/// relanza igual que si se hubiera esperado directo. Sin
/// esto, si la carga sale antes por otra lectura que también
/// cae (BD rota: caen DOS lectores de la misma tabla), el
/// futuro hermano nunca se espera y su error queda asíncrono
/// no envuelto — la pantalla pinta el EstadoError, pero el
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

class HistorialEntrenadorScreen extends StatefulWidget {
  const HistorialEntrenadorScreen({super.key});
  @override
  State<HistorialEntrenadorScreen> createState() =>
      _HistorialEntrenadorScreenState();
}

class _HistorialEntrenadorScreenState
    extends State<HistorialEntrenadorScreen> {
  bool _cargando = true;
  // SL-X2 (G12-1, 3ª superficie): la carga falló — la
  // pantalla pinta EstadoError con Reintentar, no el
  // «Sin actividad» de un mes vacío (un fallo no es un
  // dato). Mismo patrón que SL-11 en Mi Turno y el
  // calendario.
  bool _falloCarga = false;
  // F2G-06 (120-09): guarda anti-doble-toque de la tarjeta.
  bool _abriendoDetalle = false;
  // Hy4 G#36: generación de carga — una carga vieja que
  // termina después que la del mes nuevo NO publica
  // (enseñaba las cifras del mes anterior bajo el título
  // del nuevo).
  int _genCarga = 0;
  List<Map<String, dynamic>> _datos = [];
  // 1.25 T119 (F3-17): selector de mes (antes solo el mes
  // actual, a diferencia de la Comparativa). El pendiente por
  // entregar es una foto de HOY: solo se mezcla en el mes en
  // curso.
  late DateTime _mesSel = DateTime(
      ahoraHabana().year, ahoraHabana().month);
  // Cobros/inscripciones sin entrenador identificado: se
  // cuentan como aviso de datos, no como una persona más.
  int _sinIdentificarPagos = 0;
  double _sinIdentificarMonto = 0;
  int _sinIdentificarInsc = 0;

  bool get _esMesActual {
    final n = ahoraHabana();
    return _mesSel.year == n.year && _mesSel.month == n.month;
  }

  String get _prefSel =>
      '${_mesSel.year.toString().padLeft(4, '0')}-'
      '${_mesSel.month.toString().padLeft(2, '0')}';

  void _cambiarMes(int delta) {
    setState(() {
      _mesSel = DateTime(_mesSel.year, _mesSel.month + delta);
      _cargando = true;
    });
    _cargar();
  }

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    // F02-PB (z14_turnos-2): la generación de ESTA carga.
    // _cargarDatos incrementa _genCarga como primer paso
    // síncrono al ser llamado (sin await entre esta captura
    // y esa llamada), así que su generación es la previa + 1;
    // al terminar, solo publica _falloCarga si ninguna carga
    // más nueva la ha superado.
    final genEstaCarga = _genCarga + 1;
    try {
      await _cargarDatos();
      // SL-X2 (G12-1): una recarga buena limpia la bandera
      // (solo si esta carga sigue vigente: F02-PB).
      if (mounted &&
          _falloCarga &&
          debePublicarFalloCarga(
              genEstaCarga: genEstaCarga, genVigente: _genCarga)) {
        setState(() => _falloCarga = false);
      }
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      // SL-X2 (G12-1): y además se DICE en pantalla con
      // EstadoError — antes _datos quedaba [] y la
      // pantalla pintaba «Sin actividad» como si el mes
      // estuviera vacío de verdad. F02-PB: solo si esta
      // carga sigue vigente.
      if (mounted &&
          debePublicarFalloCarga(
              genEstaCarga: genEstaCarga, genVigente: _genCarga)) {
        setState(() => _falloCarga = true);
      }
    } finally {
      // (1.36 H-B4 136-869) solo la generación vigente baja
      // la bandera.
      if (mounted && _cargando && genEstaCarga == _genCarga) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos() async {
    final gen = ++_genCarga;
    final pref = _prefSel;

    // Pagos del mes agrupados por entrenador (por IDENTIDAD
    // desde G8-02), con los saltos del detalle (L5-3).
    // 1.49 (A9f-03): las lecturas independientes se lanzan
    // JUNTAS (antes en serie) y los diarios se leen por la
    // VENTANA del mes (columna fecha ±1 día) en vez del
    // espejo entero: el filtro fino por mes Habana del
    // agregador descarta lo de fuera, como con allMirror.
    final fAnulados =
        _esperable(LocalDb.instance.pagosAnuladosEnCola());
    final fCasas = _esperable(LocalDb.instance.idsCuentasCasa());
    final fCanon = _esperable(nombresCanonEntrenadores());
    final fPagos = _esperable(LocalDb.instance.pagosDelMes(pref));
    final fDiarios =
        _esperable(LocalDb.instance.pagosDiariosVentanaMes(pref));
    // 1.50 A9f-16: ids de cuentas de prueba (238/239/241 y
    // las que marque esClienteDePrueba) para la exclusión.
    final fClientes = _esperable(LocalDb.instance.allMirror('clientes'));
    final anuladosCola = await fAnulados.esperar();
    final casas = await fCasas.esperar();
    final canon = await fCanon.esperar();
    final tidPorNombre = <String, int>{
      for (final e in canon.entries)
        e.value.trim().toLowerCase(): e.key,
    };
    // v1.3.4 (ítem 2): columna `fecha` indexada en vez de allMirror.
    final cuentasPrueba = <int>{
      for (final c in await fClientes.esperar())
        if (esClienteDePrueba(c)) (c['id'] as num?)?.toInt() ?? -1,
    }..remove(-1);
    final agg = agregarCobradoPorEntrenador(
      await fPagos.esperar(),
      anuladosCola,
      casas,
      diarios: await fDiarios.esperar(),
      prefijoMes: pref,
      tidPorNombre: tidPorNombre,
      nombresCanon: canon,
      cuentasPrueba: cuentasPrueba,
    );
    final cobrado = agg.cobrado;
    final numPagos = agg.numPagos;
    final nombrePorClave = {...agg.nombres};

    // Inscripciones del mes por entrenador (llegan por
    // nombre: se unen por su clave de identidad).
    final insc = await inscripcionesPorEntrenador(prefMes: pref);
    final inscMap = <String, int>{};
    for (final e in insc) {
      final clave = claveIdentidadPorNombre('${e['nombre']}',
          tidPorNombre: tidPorNombre);
      inscMap[clave] = (e['cantidad'] as int);
      nombrePorClave.putIfAbsent(clave, () => '${e['nombre']}');
    }

    // Pendiente por entregar por entrenador: es la foto de
    // HOY — solo tiene sentido en el mes en curso.
    final pendMap = <String, double>{};
    if (_esMesActual) {
      for (final e in await pendientePorEntrenador()) {
        final clave = claveIdentidadPorNombre('${e['nombre']}',
            tidPorNombre: tidPorNombre);
        pendMap[clave] = (e['total'] as double);
        nombrePorClave.putIfAbsent(clave, () => '${e['nombre']}');
      }
    }

    // F3-17: «Desconocido» no es una persona: sus cobros e
    // inscripciones se apartan y se cuentan como aviso.
    const claveSinId = 'nom:desconocido';
    final sinPagos = numPagos.remove(claveSinId) ?? 0;
    final sinMonto = cobrado.remove(claveSinId) ?? 0.0;
    final sinInsc = inscMap.remove(claveSinId) ?? 0;

    // Unir por clave de identidad.
    final claves = <String>{
      ...cobrado.keys,
      ...inscMap.keys,
      ...pendMap.keys,
    };
    final datos = claves.map((clave) {
      return {
        // F2G-06 (120-01): la clave de la agregación (tid:/nom:)
        // viaja con la fila; la navegación NO re-resuelve por nombre.
        'clave': clave,
        'nombre': nombrePorClave[clave] ?? clave,
        'cobrado': cobrado[clave] ?? 0.0,
        'pagos': numPagos[clave] ?? 0,
        'inscripciones': inscMap[clave] ?? 0,
        'pendiente': pendMap[clave] ?? 0.0,
      };
    }).toList();
    // 20×20 T2 · S08-97: en el mes ACTUAL manda el
    // pendiente (lo que hay que recoger hoy), con el
    // cobrado de desempate: ordenar solo por cobrado
    // enterraba a un entrenador con mucho pendiente.
    // En meses pasados manda el cobrado de siempre (el
    // pendiente es de hoy, no de la foto).
    datos.sort((a, b) {
      if (_esMesActual) {
        final porPend = ((b['pendiente'] as double))
            .compareTo(a['pendiente'] as double);
        if (porPend != 0) return porPend;
      }
      return ((b['cobrado'] as double))
          .compareTo(a['cobrado'] as double);
    });

    // Hy4 G#36: si el mes cambió mientras esta carga
    // leía, su resultado ya no es el de la pantalla.
    if (mounted && gen == _genCarga) {
      setState(() {
        _datos = datos;
        _sinIdentificarPagos = sinPagos;
        _sinIdentificarMonto = sinMonto;
        _sinIdentificarInsc = sinInsc;
        _cargando = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Argón P1#8: pantalla solo dueño.
    if (!AuthService().isOwner) {
      return pantallaSoloDueno(
        appBar: appBarIron( 'Historial por entrenador'),
        subtitulo:
            'Solo el dueño puede ver el historial por entrenador.',
      );
    }
    const meses = [
      '', 'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
      'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'
    ];
    return Scaffold(
      appBar: appBarIron(
        'Historial por entrenador',
        acciones: [
          // F7 (1.20): comparativa lado a lado del mes.
          IconButton(
            tooltip: 'Comparativa del mes',
            icon: const Icon(Icons.compare_arrows_rounded),
            onPressed: () => Navigator.push(
              context,
              RutaIron(
                builder: (_) => ComparativaEntrenadoresScreen(
                    mesInicial: _mesSel),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          const SyncBanner(),
          // F3-17: selector de mes como el de la Comparativa.
          Padding(
            padding: const EdgeInsets.all(AppEspacio.md),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left_rounded),
                  tooltip: 'Mes anterior',
                  onPressed: () => _cambiarMes(-1),
                ),
                Expanded(
                  child: Text(
                    'Resumen de ${meses[_mesSel.month]} ${_mesSel.year}',
                    style: AppTexto.titulo,
                    textAlign: TextAlign.center,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right_rounded),
                  tooltip: 'Mes siguiente',
                  onPressed: _esMesActual ? null : () => _cambiarMes(1),
                ),
              ],
            ),
          ),
          // F2G-06 (120-07): el «Resumen» SUMA el mes.
          // 1.50 (A9f-15): el resumen solo se pinta con el
          // mes YA cargado y sin fallo — durante la carga
          // del mes nuevo (o tras su fallo) _datos aún es
          // el mes anterior y sus totales quedaban bajo el
          // título del nuevo como si fueran suyos.
          // 20×20 T2 · S08-95: el resumen también nace
          // si SOLO hay importes sin identificar (antes la
          // tarjeta desaparecía y ese dinero no aparecía
          // en ningún total) y lleva su línea «Sin
          // identificar»: los totales de arriba pliegan
          // solo _datos y sin la línea no reconciliaban.
          if ((_datos.isNotEmpty ||
                  _sinIdentificarMonto > 0 ||
                  _sinIdentificarPagos > 0 ||
                  _sinIdentificarInsc > 0) &&
              !_cargando &&
              !_falloCarga)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.md, 0, AppEspacio.md, AppEspacio.sm),
              child: Tarjeta(
                padding: const EdgeInsets.all(AppEspacio.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_datos.isNotEmpty)
                      // 20×20 T2 · S08-94: «Cobrado» es la
                      // cifra protagonista (flex 2) y las
                      // columnas en cero no nacen (Pagos /
                      // Inscritos a 0 ocupaban su tercio y
                      // dejaban el importe en ~74–98 dp);
                      // «Pendiente» ya nacía gateada.
                      Row(
                        children: [
                          Expanded(
                              flex: 2,
                              child: _metrica(
                                  'Cobrado',
                                  '${fmtMonto(_datos.fold<double>(0, (a, d) => a + (d['cobrado'] as double)))} CUP',
                                  destacada: true)),
                          if (_datos.fold<int>(
                                  0, (a, d) => a + (d['pagos'] as int)) >
                              0)
                            Expanded(
                                child: _metrica('Pagos',
                                    '${_datos.fold<int>(0, (a, d) => a + (d['pagos'] as int))}')),
                          if (_datos.fold<int>(0,
                                  (a, d) =>
                                      a + (d['inscripciones'] as int)) >
                              0)
                            Expanded(
                                child: _metrica('Inscritos',
                                    '${_datos.fold<int>(0, (a, d) => a + (d['inscripciones'] as int))}')),
                          if (_esMesActual &&
                              _datos.fold<double>(
                                      0,
                                      (a, d) =>
                                          a +
                                          (d['pendiente'] as double)) >
                                  0)
                            Expanded(
                                child: _metrica(
                                    'Pendiente',
                                    '${fmtMonto(_datos.fold<double>(0, (a, d) => a + (d['pendiente'] as double)))} CUP')),
                        ],
                      ),
                    if (_sinIdentificarMonto > 0 ||
                        _sinIdentificarPagos > 0 ||
                        _sinIdentificarInsc > 0) ...[
                      if (_datos.isNotEmpty)
                        const SizedBox(height: AppEspacio.sm),
                      Text(
                        'Sin identificar: '
                        '${fmtMonto(_sinIdentificarMonto)} CUP'
                        '${_sinIdentificarPagos > 0 ? ' · $_sinIdentificarPagos cobros' : ''}'
                        '${_sinIdentificarInsc > 0 ? ' · $_sinIdentificarInsc inscripciones' : ''}'
                        ' (no incluidos en los totales de arriba)',
                        style: AppTexto.secundario,
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          if (!_esMesActual)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.md, 0, AppEspacio.md, AppEspacio.sm),
              child: Text(
                'Foto de ${meses[_mesSel.month]} de ${_mesSel.year}: '
                'el pendiente por entregar es de hoy y no se muestra aquí.',
                style: AppTexto.secundario,
                textAlign: TextAlign.center,
              ),
            ),
          Expanded(
            child: _cargando
                // (1.36 H-B4 136-872) esqueleto de lista al cargar.
                ? const SkeletonLista()
                : _falloCarga
                    // SL-X2 (G12-1): el fallo se dice, con
                    // salida — nunca como «Sin actividad».
                    ? EstadoError(
                        titulo: 'No se pudo cargar',
                        detalle:
                            'La lectura del historial falló en este teléfono. Tus datos no se han perdido: reinténtalo.',
                        onReintentar: _cargar,
                      )
                    : _datos.isEmpty && _sinIdentificarPagos == 0 &&
                        _sinIdentificarInsc == 0
                    // F3-26: vacío del sistema (antes texto plano).
                    ? RefrescoIron(
                        onRefresh: _cargar,
                        child: ListView(children: const [
                          EstadoVacio(
                              icono: Icons.people_rounded,
                              titulo: 'Sin actividad',
                              subtitulo:
                                  'Nadie cobró ni inscribió en este mes.'),
                        ]),
                      )
                    : _datos.isEmpty
                        // (1.36 H-B4 136-872) el estado sin
                        // identificar también se puede refrescar.
                        ? RefrescoIron(
                            onRefresh: _cargar,
                            child: ListView(children: [
                              _notaSinIdentificar(context),
                            ]),
                          )
                        : RefrescoIron(
                        onRefresh: _cargar,
                        child: ListView.builder(
                          itemCount: _datos.length +
                              ((_sinIdentificarPagos > 0 ||
                                      _sinIdentificarInsc > 0)
                                  ? 1
                                  : 0),
                          itemBuilder: (ctx, i) {
                            // F2G-06 (120-13): el aviso va ARRIBA,
                            // antes de las tarjetas, no al final.
                            final hayNota = _sinIdentificarPagos > 0 ||
                                _sinIdentificarInsc > 0;
                            if (hayNota && i == 0) {
                              return _notaSinIdentificar(context);
                            }
                            final d = _datos[hayNota ? i - 1 : i];
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: AppEspacio.md, vertical: 6),
                              child: Tarjeta(
                                padding:
                                    const EdgeInsets.all(AppEspacio.md),
                                onTap: () async {
                                  // F2G-06 (120-09): guarda
                                  // anti-doble-toque.
                                  if (_abriendoDetalle) return;
                                  _abriendoDetalle = true;
                                  // F2G-06 (120-01): el id sale de
                                  // la CLAVE de la agregación
                                  // (tid:…), nunca re-resuelto por
                                  // nombre (dos tocayos, un detalle).
                                  // 1.50 (A9f-18): la guarda se
                                  // libera en finally — si la
                                  // resolución del id lanzaba, la
                                  // guarda quedaba en true y la
                                  // navegación moría hasta
                                  // recrear la pantalla.
                                  int? tid;
                                  try {
                                    final clave =
                                        '${d['clave'] ?? ''}';
                                    tid = clave.startsWith('tid:')
                                        ? int.tryParse(
                                            clave.substring(4))
                                        : await telegramIdDeEntrenador(
                                            '${d['nombre']}');
                                  } catch (e) {
                                    AppLog.error('ui',
                                        'historial_abrir_detalle_fallo',
                                        d: '$e');
                                    return;
                                  } finally {
                                    _abriendoDetalle = false;
                                  }
                                  if (!context.mounted) return;
                                  Navigator.of(context).push(
                                    RutaIron(
                                      builder: (_) =>
                                          DetalleEntrenadorScreen(
                                              nombre: '${d['nombre']}',
                                              telegramId: tid),
                                    ),
                                  );
                                },
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${d['nombre']}',
                                      style: AppTexto.titulo,
                                    ),
                                    const SizedBox(height: 8),
                                    // F2G-06 (120-03/04): columnas
                                    // FIJAS comparables entre tarjetas
                                    // y «Cobrado» como cifra que manda.
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                            child: _metrica('Cobrado',
                                                '${fmtMonto(d['cobrado'] as double)} CUP',
                                                destacada: true)),
                                        Expanded(
                                            child: _metrica('Pagos',
                                                '${d['pagos']}')),
                                        Expanded(
                                            child: _metrica('Inscritos',
                                                '${d['inscripciones']}')),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    // F2G-06 (120-05/06): el pendiente
                                    // solo se pinta si es > 0 (un cero
                                    // no se celebra en verde) y con
                                    // peso de cifra accionable.
                                    if (_esMesActual &&
                                        (d['pendiente'] as double) > 0)
                                    Row(
                                      children: [
                                        Text('Pendiente por entregar: ',
                                            style: AppTexto.secundario
                                                .copyWith(
                                                    color: AppColores
                                                        .textoSecundario(
                                                            context))),
                                        Text(
                                          '${fmtMonto(d['pendiente'] as double)} CUP',
                                          style: AppTexto.subtitulo.copyWith(color: AppColores.errorTexto(context), fontWeight: FontWeight.bold),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }

  /// F3-17: aviso de datos sin entrenador identificado (antes
  /// era una tarjeta-persona «Desconocido» que abría un
  /// detalle vacío).
  Widget _notaSinIdentificar(BuildContext context) {
    final partes = <String>[
      if (_sinIdentificarPagos > 0)
        '$_sinIdentificarPagos cobro${_sinIdentificarPagos == 1 ? '' : 's'} '
            'por ${fmtMonto(_sinIdentificarMonto)} CUP',
      if (_sinIdentificarInsc > 0)
        '$_sinIdentificarInsc inscripci${_sinIdentificarInsc == 1 ? 'ón' : 'ones'}',
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.md, vertical: 6),
      child: Tarjeta(
        color: AppColores.alerta.withValues(alpha: 0.10),
        child: Row(
          children: [
            const Icon(Icons.warning_amber_rounded,
                color: AppColores.alertaOscuro),
            const SizedBox(width: AppEspacio.sm),
            Expanded(
              child: Text(
                'Hay registros sin entrenador identificado: '
                '${partes.join(' · ')}. No pertenecen a ninguna '
                'persona: se cobraron sin anotar quién los hizo.',
                style: AppTexto.secundario,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _metrica(String etiqueta, String valor,
      {bool destacada = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(etiqueta,
            style: AppTexto.minuscula.copyWith(
                color:
                    AppColores.textoSecundario(context))),
        Text(valor,
            style: (destacada ? AppTexto.subtitulo : AppTexto.cuerpo)
                .copyWith(fontWeight: FontWeight.bold)),
      ],
    );
  }
}
