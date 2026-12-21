/// F7 (1.20): comparativa de entrenadores del mes, lado a
/// lado — quién cobró más, vendió más o dio más dosis.
/// Solo dueño. Los datos salen de
/// [comparativaEntrenadores] (espejos locales, sin red) y
/// tocar el nombre de un entrenador abre su detalle.
library;

import 'package:flutter/material.dart';

import '../auth.dart';
import '../negocio.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'avatar_entrenador.dart';
import 'componentes.dart';
import 'detalle_entrenador.dart';
import 'diseno.dart';
import '../app_log.dart';

/// F3B-45: fracción de la barra de un entrenador respecto
/// al líder (el de mayor total). Sin líder positivo no hay
/// barra (0).
double fraccionDelLider(num total, num lider) {
  if (lider <= 0) return 0;
  final f = total / lider;
  return f.clamp(0, 1).toDouble();
}

/// F3B-45: texto del delta contra el mes anterior, o null
/// si no hay base (sin fila anterior o base en cero) o el
/// cambio es cero: un delta sin base no se inventa.
String? textoDeltaComparativa(num actual, num? anterior) {
  if (anterior == null || anterior == 0) return null;
  final d = actual - anterior;
  if (d == 0) return null;
  final signo = d > 0 ? '+' : '−';
  return '$signo${fmtMonto(d.abs())} CUP vs mes anterior';
}

/// F3B-45: las fechas explícitas del período comparado
/// («1 de diciembre – 31 de diciembre de 2026»).
String rangoPeriodoComparativa(DateTime mes) {
  const meses = [
    'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
    'julio', 'agosto', 'septiembre', 'octubre', 'noviembre',
    'diciembre',
  ];
  final ultimo = DateTime(mes.year, mes.month + 1, 0).day;
  return '1 de ${meses[mes.month - 1]} – $ultimo de '
      '${meses[mes.month - 1]} de ${mes.year}';
}

class ComparativaEntrenadoresScreen extends StatefulWidget {
  // F2G-07 (120-08): el mes desde el que se llega (Historial);
  // sin él, el mes en curso, como siempre.
  final DateTime? mesInicial;
  const ComparativaEntrenadoresScreen({super.key, this.mesInicial});

  @override
  State<ComparativaEntrenadoresScreen> createState() =>
      _ComparativaEntrenadoresScreenState();
}

class _ComparativaEntrenadoresScreenState
    extends State<ComparativaEntrenadoresScreen> {
  static const _meses = [
    'Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio',
    'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre',
    'Diciembre',
  ];

  late DateTime _mes;
  bool _cargando = true;
  // Hy4 G#37: generación de carga — al mover el mes dos
  // veces seguidas, la carga del mes intermedio podía
  // terminar última y dejar sus filas bajo el título del
  // mes nuevo.
  int _genCarga = 0;
  List<Map<String, dynamic>> _filas = [];
  // F3B-45: totales del mes anterior por nombre, para el
  // delta (solo se pinta con base anterior y cambio ≠ 0).
  Map<String, num> _totalesMesAnterior = {};
  // 1.36 H-B3 (136-734): el fallo de carga se VE y se puede
  // reintentar (antes quedaban las filas del mes anterior o
  // un falso «Sin comparativa»).
  bool _errorCarga = false;
  // 1.36 H-B3 (136-738): perfiles elegidos para la tabla
  // (índices en _filas; vacío = los 3 con más actividad).
  final Set<int> _elegidos = {};
  // G-A-29 (1.39): centinela de «selección tocada». Sin
  // tocar, el conjunto vacío significa «los 3 con más»;
  // una vez que el dueño desmarca a mano, el conjunto
  // vacío es una elección EXPLÍCITA (tabla vacía), no la
  // vuelta al top 3 — antes desmarcar el último perfil
  // resucitaba los 3 como si nadie hubiera tocado nada.
  bool _seleccionTocada = false;

  @override
  void initState() {
    super.initState();
    final n = widget.mesInicial ?? ahoraHabana();
    _mes = DateTime(n.year, n.month);
    _cargar();
  }

  String get _prefijo =>
      '${_mes.year.toString().padLeft(4, '0')}-'
      '${_mes.month.toString().padLeft(2, '0')}';

  Future<void> _cargar() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    // 1.50 (A9f-14): el catch/finally TAMBIÉN miran la
    // generación — el éxito de _cargarDatos ya lo hacía:
    // un fallo tardío del mes viejo limpiaba _filas y
    // encendía _errorCarga sobre el mes nuevo ya cargado.
    // _cargarDatos se invoca SIN await primero: su
    // incremento de generación es síncrono, así que la
    // generación de esta carga se lee ya fijada.
    final futura = _cargarDatos();
    final gen = _genCarga;
    try {
      await futura;
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      // 1.36 H-B3 (136-734): la recarga fallida LIMPIA las
      // filas (no quedan las del período anterior bajo el
      // mes nuevo) y pinta EstadoError con reintento.
      if (mounted && gen == _genCarga) {
        setState(() {
          _filas = [];
          _errorCarga = true;
        });
      }
    } finally {
      if (mounted && gen == _genCarga && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos() async {
    final gen = ++_genCarga;
    setState(() {
      _cargando = true;
      _errorCarga = false;
    });
    // 1.49 (A9f-05): el mes y el anterior se leen EN
    // PARALELO (antes en serie: dos barridos completos uno
    // tras otro en cada cambio de mes).
    final prev = DateTime(_mes.year, _mes.month - 1);
    final prefPrev =
        '${prev.year.toString().padLeft(4, '0')}-'
        '${prev.month.toString().padLeft(2, '0')}';
    final futFilas = comparativaEntrenadores(_prefijo);
    // F3B-45: la base del delta es el mes anterior; si su
    // lectura falla, la comparativa vive igual sin deltas:
    // su futuro ya nace degradado a null si falla.
    final futPrev = () async {
      try {
        return await comparativaEntrenadores(prefPrev);
      } catch (_) {
        return null;
      }
    }();
    final filas = await futFilas;
    final filasPrev = await futPrev;
    final anteriores = <String, num>{
      if (filasPrev != null)
        for (final f in filasPrev)
          '${f['nombre']}': (f['total_cup'] as num?) ?? 0,
    };
    if (!mounted || gen != _genCarga) return;
    setState(() {
      _totalesMesAnterior = anteriores;
      _filas = filas;
      _elegidos.clear();
      // G-A-29: una carga nueva (otro mes) vuelve a la
      // lectura por defecto «los 3 con más».
      _seleccionTocada = false;
      _cargando = false;
    });
  }

  void _moverMes(int delta) {
    setState(() => _mes = DateTime(_mes.year, _mes.month + delta));
    _cargar();
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      // FIN-07 de Argón (1.20): mismo patrón visual que
      // conciliación y diferencias para el bloqueo de rol.
      return pantallaSoloDueno(
        appBar: appBarIron( 'Comparativa de entrenadores'),
        subtitulo: 'La comparativa es solo del dueño.',
      );
    }
    final n = ahoraHabana();
    final esMesActual = _mes.year == n.year && _mes.month == n.month;
    return Scaffold(
      appBar: appBarIron( 'Comparativa de entrenadores'),
      body: ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Mes anterior',
                icon: const Icon(Icons.chevron_left_rounded),
                onPressed: () => _moverMes(-1),
              ),
              Expanded(
                child: Text(
                  '${_meses[_mes.month - 1]} ${_mes.year}',
                  textAlign: TextAlign.center,
                  style: AppTexto.titulo,
                ),
              ),
              IconButton(
                tooltip: 'Mes siguiente',
                icon: const Icon(Icons.chevron_right_rounded),
                onPressed: esMesActual ? null : () => _moverMes(1),
              ),
            ],
          ),
          // F3B-45: el período se dice con FECHAS, no solo
          // con el nombre del mes.
          Text(
            rangoPeriodoComparativa(_mes),
            textAlign: TextAlign.center,
            style: AppTexto.secundario.copyWith(
                color: AppColores.textoSecundario(context)),
          ),
          const SizedBox(height: AppEspacio.md),
          if (_cargando)
            const EstadoCargando()
          else if (_errorCarga)
            EstadoError(
              titulo: 'No se pudo cargar la comparativa',
              // F2F-22 (113-14): los datos se leen del espejo local —
                  // el error no es de conexión.
                  detalle: 'Los datos se leen de este teléfono. '
                      'Vuelve a intentarlo.',
              onReintentar: _cargar,
            )
          else if (_filas.length < 2)
            const EstadoVacio(
              icono: Icons.group_rounded,
              titulo: 'Sin comparativa este mes',
              subtitulo: 'Hacen falta al menos dos entrenadores '
                  'con actividad registrada en el mes.',
            )
          else ...[
            _ranking(),
            const SizedBox(height: AppEspacio.md),
            _tabla(),
          ],
          const SizedBox(height: AppEspacio.md),
          const Text(
            'La Casa cuenta como dosis dadas, no como dinero. '
            'Las ventas anuladas no cuentan y los reversos '
            'restan.',
            style: AppTexto.secundario,
          ),
        ],
      ),
    );
  }

  /// F3B-45: el ranking del período — puesto, avatar,
  /// nombre, barra proporcional al líder e importe exacto
  /// a la derecha; delta solo con base anterior y cambio
  /// distinto de cero. Todo a cero = sin barras (la
  /// sección no se pinta).
  // 1.49 (A9f-05): el orden del ranking se memoriza por
  // identidad de la lista cargada (antes _ranking()
  // re-ordenaba en CADA build).
  List<Map<String, dynamic>>? _rankingCache;
  List<Map<String, dynamic>>? _rankingCacheDe;

  List<Map<String, dynamic>> _filasOrdenadas() {
    final cache = _rankingCache;
    if (cache != null && identical(_rankingCacheDe, _filas)) {
      return cache;
    }
    final ordenadas = [..._filas]..sort((a, b) =>
        ((b['total_cup'] as num?) ?? 0)
            .compareTo((a['total_cup'] as num?) ?? 0));
    _rankingCache = ordenadas;
    _rankingCacheDe = _filas;
    return ordenadas;
  }

  /// El renglón del delta de UNA fila del ranking: el
  /// texto se calcula una sola vez (A9f-05).
  Widget _deltaRanking(Map<String, dynamic> fila) {
    final texto = textoDeltaComparativa(
        (fila['total_cup'] as num?) ?? 0,
        _totalesMesAnterior['${fila['nombre']}']);
    if (texto == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(
        texto,
        style: AppTexto.minuscula.copyWith(
            color: AppColores.textoSecundario(context)),
      ),
    );
  }

  Widget _ranking() {
    // 20×20 T2 · S07-29: el ranking excluye los totales
    // en CERO (barra vacía y «0 CUP» bajo un líder
    // positivo): un ranking es de quien movió algo; los
    // negativos se conservan (reversos reales).
    final ordenadas = _filasOrdenadas()
        .where((f) => ((f['total_cup'] as num?) ?? 0) != 0)
        .toList();
    final lider =
        ordenadas.isEmpty ? 0 : ((ordenadas.first['total_cup'] as num?) ?? 0);
    if (lider <= 0) return const SizedBox.shrink();
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Total movido en el período',
              style: AppTexto.etiqueta),
          const SizedBox(height: AppEspacio.sm),
          for (var i = 0; i < ordenadas.length; i++) ...[
            if (i > 0) const SizedBox(height: AppEspacio.sm),
            Row(
              children: [
                SizedBox(
                  width: 22,
                  child: Text('${i + 1}.',
                      style: AppTexto.cuerpo
                          .copyWith(fontWeight: FontWeight.bold)),
                ),
                AvatarEntrenador(
                    nombre: '${ordenadas[i]['nombre']}', tamano: 30),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${ordenadas[i]['nombre']}',
                          style: AppTexto.cuerpo,
                          overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius:
                            BorderRadius.circular(AppRadio.chip),
                        child: LinearProgressIndicator(
                          value: fraccionDelLider(
                              (ordenadas[i]['total_cup'] as num?) ?? 0,
                              lider),
                          minHeight: 8,
                          color: AppColores.naranja,
                          backgroundColor:
                              AppColores.superficieElevada(context),
                        ),
                      ),
                      // 1.49 (A9f-05): el delta se calcula
                      // UNA vez por fila dentro de
                      // _deltaRanking (antes dos llamadas a
                      // textoDeltaComparativa por build).
                      _deltaRanking(ordenadas[i]),
                    ],
                  ),
                ),
                const SizedBox(width: AppEspacio.sm),
                Text(
                  '${fmtMonto(ordenadas[i]['total_cup'])} CUP',
                  style: AppTexto.cuerpo.copyWith(
                    fontWeight: FontWeight.bold,
                    fontFeatures: const [
                      FontFeature.tabularFigures()
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _tabla() {
    // 1.36 H-B3 (136-738): las columnas son las ELEGIDAS
    // (hasta 3); sin elección mandan los 3 con más actividad.
    // G-A-29 (1.39): «sin elección» solo vale si la selección
    // nunca se tocó; tocada y vacía = cero columnas a
    // propósito (la tabla lo dice, no resucita el top 3).
    final cols = !_seleccionTocada
        ? _filas.take(3).toList()
        : [
            for (final i in _elegidos.toList()..sort())
              if (i >= 0 && i < _filas.length) _filas[i],
          ];
    final hayUsd =
        cols.any((f) => ((f['ventas_usd'] as num?) ?? 0) > 0);
    return Tarjeta(
      child: Column(
        children: [
          // FIN-07 de Argón (1.20): la tabla muestra hasta 3
          // columnas (ordenadas por total); si hay más perfiles
          // con actividad, se avisa en vez de ocultarlos.
          // 1.36 H-B3 (136-738): y se pueden ELEGIR con los
          // chips (antes el resto de perfiles no tenía forma
          // de verse).
          if (_filas.length > 3)
            // 20×20 T2 · S07-27: el selector de perfiles va
            // PLEGADO — el Wrap de chips permanente empujaba
            // la tabla, que es la protagonista; el título del
            // pliegue dice quién está en la tabla ahora y los
            // chips viven dentro, con su misma lógica.
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              title: Text(
                'Perfiles en la tabla: '
                '${cols.isEmpty ? 'ninguno' : cols.map((f) => '${f['nombre']}').join(', ')}',
                style: AppTexto.secundario,
              ),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Elige hasta 3 perfiles de ${_filas.length} '
                    'con actividad (sin elegir: los 3 con más).',
                    style: AppTexto.metadato,
                  ),
                ),
                const SizedBox(height: AppEspacio.xs),
                Wrap(
              spacing: AppEspacio.xs,
              runSpacing: AppEspacio.xs,
              children: [
                for (var i = 0; i < _filas.length; i++)
                  FilterChip(
                    label: Text('${_filas[i]['nombre']}'),
                    selected: !_seleccionTocada
                        ? i < 3
                        : _elegidos.contains(i),
                    onSelected: (sel) {
                      setState(() {
                        // G-A-29: el primer toque materializa
                        // el top 3 implícito y marca la
                        // selección como tocada; desde ahí el
                        // conjunto vacío manda como elección.
                        if (!_seleccionTocada) {
                          _seleccionTocada = true;
                          _elegidos.addAll([0, 1, 2]);
                        }
                        if (sel) {
                          if (_elegidos.length >= 3) {
                            // F2F-22 (113-05): sustituir un perfil
                            // se AVISA con su nombre, no sale en
                            // silencio.
                            final fuera = _elegidos.first;
                            _elegidos.remove(fuera);
                            mostrarSnack(
                              context,
                              'Se quitó a ${_filas[fuera]['nombre']} '
                              'para hacer sitio (máximo 3 perfiles).',
                            );
                          }
                          _elegidos.add(i);
                        } else {
                          _elegidos.remove(i);
                        }
                      });
                    },
                  ),
              ],
            ),
                const SizedBox(height: AppEspacio.sm),
              ],
            ),
          // G-A-29: selección tocada y vacía = tabla vacía
          // con su texto (los chips del pliegue siguen vivos
          // para volver a elegir).
          if (cols.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: AppEspacio.md),
              child: Text(
                'Sin perfiles elegidos: despliega «Perfiles '
                'en la tabla» y toca un nombre para ver su '
                'comparativa.',
                style: AppTexto.cuerpo,
              ),
            )
          else ...[
          // Cabecera: nombre de cada entrenador (tocable →
          // su detalle).
          Row(
            children: [
              const Expanded(flex: 3, child: SizedBox()),
              for (final f in cols)
                Expanded(
                  flex: 2,
                  child: InkWell(
                    // 1.36 H-B3 (136-738): la cabecera ES un
                    // botón y lo anuncia (antes nombre/avatar
                    // eran tocables sin affordance).
                    customBorder: const StadiumBorder(),
                    onTap: () => Navigator.push(
                      context,
                      RutaIron(
                        builder: (_) => DetalleEntrenadorScreen(
                            nombre: '${f['nombre']}',
                            telegramId:
                                (f['telegram_id'] as num?)
                                    ?.toInt()),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          vertical: AppEspacio.sm),
                      // 1.25 T83: cara antes que nombre —
                      // el avatar del entrenador abre su
                      // columna.
                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.end,
                        children: [
                          AvatarEntrenador(
                              nombre: '${f['nombre']}',
                              tamano: 30),
                          const SizedBox(height: 2),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  '${f['nombre']}',
                                  textAlign: TextAlign.right,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTexto.subtitulo.copyWith(
                                      color: AppColores
                                          .textoNaranja(context)),
                                ),
                              ),
                              Icon(Icons.chevron_right_rounded,
                                  size: 16,
                                  color: AppColores.textoNaranja(
                                      context)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const Divider(height: 1),
          _filaMetrica('Cobros', cols,
              (f) => '${f['cobros_n']} pagos',
              claveCero: 'cobros_n'),
          _filaMetrica('Cobrado', cols,
              (f) => '${fmtMonto(f['cobros_monto'])} CUP',
              clave: 'cobros_monto', claveCero: 'cobros_monto'),
          _filaMetrica('Ventas', cols,
              (f) => '${f['ventas_n']} ventas',
              claveCero: 'ventas_n'),
          _filaMetrica('Vendido (CUP)', cols,
              (f) => '${fmtMonto(f['ventas_cup'])} CUP',
              clave: 'ventas_cup', claveCero: 'ventas_cup'),
          if (hayUsd)
            _filaMetrica('Vendido (USD)', cols,
                (f) => '${fmtMonto(f['ventas_usd'])} USD',
                clave: 'ventas_usd'),
          _filaMetrica('Dosis y servicios', cols,
              (f) => '${f['dosis_n']}',
              claveCero: 'dosis_n'),
          _filaMetrica('En dosis', cols,
              (f) => '${fmtMonto(f['dosis_monto'])} CUP',
              clave: 'dosis_monto', claveCero: 'dosis_monto'),
          _filaMetrica('Inscripciones', cols,
              (f) => '${f['inscripciones']}',
              claveCero: 'inscripciones'),
          // 20×20 T2 · S07-34: «Total movido» y su Divider
          // no se pintan si todos los totales son 0.
          if (cols.any(
              (f) => ((f['total_cup'] as num?) ?? 0) != 0)) ...[
            const Divider(height: 1),
            _filaMetrica('Total movido', cols,
                (f) => '${fmtMonto(f['total_cup'])} CUP',
                clave: 'total_cup', destacada: true),
          ],
          ],
        ],
      ),
    );
  }

  /// Una fila de la tabla: etiqueta a la izquierda y un
  /// valor por entrenador; el mayor de la fila (con clave
  /// numérica) va en negrita.
  Widget _filaMetrica(
    String etiqueta,
    List<Map<String, dynamic>> cols,
    String Function(Map<String, dynamic>) texto, {
    String? clave,
    bool destacada = false,
    // 20×20 T2 · S07-28: clave cuyo valor en TODAS las
    // columnas es 0 → la fila de métrica no se pinta.
    String? claveCero,
  }) {
    if (claveCero != null &&
        cols.every((f) => ((f[claveCero] as num?) ?? 0) == 0)) {
      return const SizedBox.shrink();
    }
    num? mayor;
    if (clave != null) {
      for (final f in cols) {
        final v = (f[clave] as num?) ?? 0;
        if (mayor == null || v > mayor) mayor = v;
      }
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppEspacio.sm),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Text(etiqueta,
                style: destacada
                    ? AppTexto.cuerpo
                        .copyWith(fontWeight: FontWeight.bold)
                    : AppTexto.cuerpo),
          ),
          for (final f in cols)
            Expanded(
              flex: 2,
              // F2F-22 (113-01): la cifra NO se corta con ellipsis
              // (un importe elidido no dice cuánto es): se encoge
              // entera con FittedBox, como manda la pieza.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                texto(f),
                textAlign: TextAlign.right,
                style: AppTexto.cuerpo.copyWith(
                  fontWeight: (clave != null &&
                          mayor != null &&
                          mayor > 0 &&
                          ((f[clave] as num?) ?? 0) == mayor)
                      ? FontWeight.bold
                      : destacada
                          ? FontWeight.bold
                          : FontWeight.normal,
                  fontFeatures: const [
                    FontFeature.tabularFigures()
                  ],
                ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
