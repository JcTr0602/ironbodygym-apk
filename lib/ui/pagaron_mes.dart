/// ✅ Pagaron este mes (v1.6.0, retoque pedido por Jc).
/// El LISTADO exacto detrás de la cifra «Pagaron el mes» de Home y
/// del KPI «Pagos este mes» del panel: los clientes que forman la
/// base del mes vigente. La fuente es [NominaCalc.idsQuePagaronElMes]
/// — el MISMO conjunto (misma función) que produce la cifra, así que
/// la lista y el número nunca pueden discrepar: deduplica por
/// cliente sobre el espejo `pagos` y aplica la excepción del mes en
/// curso (quien vence dentro del propio mes no entra en su base).
/// Sin filtro por entrenador a propósito: la cifra de Home es global
/// y esta lista la refleja tal cual.
library;

import 'dart:io';

import 'package:flutter/material.dart';

import '../auth.dart';
import '../cliente_protegido.dart';
import '../fotos.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../nomina_calc.dart';
import '../sync.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'ficha.dart';
import 'listas.dart' show coincideBusquedaListas;
import 'skeleton.dart';
import '../app_log.dart';

class PagaronMesScreen extends StatefulWidget {
  /// 1.41 (G41): mes a mostrar (prefijo AAAA-MM). Sin él,
  /// el mes en curso, como siempre. La banda de Nómina la
  /// abre EN el mes que está mirando el dueño.
  final String? pref;

  const PagaronMesScreen({super.key, this.pref});

  @override
  State<PagaronMesScreen> createState() => _PagaronMesScreenState();
}

class _PagaronMesScreenState extends State<PagaronMesScreen> {
  bool _cargando = true;
  // 1.36 H-B2 (136-624): el fallo de carga se declara.
  bool _errorCarga = false;
  // 1.36 H-B2 (136-627): guarda del botón de actualizar.
  bool _actualizando = false;
  List<Map<String, dynamic>> _filas = [];
  // 1.25 T118 (F2-17): buscador de la lista.
  // 1.41 (G41, FR-06): la línea de base (conteo × tarifa)
  // SALE de esta pantalla — vive como subtítulo-puerta en
  // la banda de Nómina, su pantalla madre; aquí ya no se
  // lee la tarifa.
  final _qCtrl = TextEditingController();
  String _q = '';

  /// 1.50 (B4b-05): controlador de la lista — al buscar o
  /// limpiar, la lista vuelve arriba (antes te quedabas
  /// desplazado en mitad de una lista ya filtrada).
  final _scrollCtrl = ScrollController();

  void _alCambiarBusqueda(String v) {
    setState(() => _q = v);
    if (_scrollCtrl.hasClients) _scrollCtrl.jumpTo(0);
  }

  /// El mes mostrado: el pedido o el en curso.
  String get _pref => widget.pref ?? NominaCalc.prefMesActual();

  bool get _esMesActual => _pref == NominaCalc.prefMesActual();

  /// «Noviembre de 2026» para el título en mes pasado.
  String get _mesTitulo {
    final n = nombreMesDePref(_pref);
    return n.isEmpty ? n : '${n[0].toUpperCase()}${n.substring(1)}';
  }

  @override
  void dispose() {
    _qCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  // 1.49 (A6c-13): _visibles se memoiza (antes el getter
  // refiltraba toda la lista en CADA acceso y el
  // itemBuilder lo toca dos veces por fila —itemCount y
  // la fila—: O(N^2) con búsqueda activa).
  List<Map<String, dynamic>>? _filasMemoVisibles;
  String? _qMemoVisibles;
  List<Map<String, dynamic>>? _visiblesMemo;

  List<Map<String, dynamic>> get _visibles {
    if (identical(_filasMemoVisibles, _filas) &&
        _qMemoVisibles == _q &&
        _visiblesMemo != null) {
      return _visiblesMemo!;
    }
    final q = _q.trim().toLowerCase();
    // 1.50 (B4b-04): la búsqueda casa como en el resto de
    // la app (F-TOK): tokens sin tildes en cualquier orden
    // vía el núcleo común de Listas — antes era subcadena
    // literal de la frase completa y «perez juan» o «jose»
    // no encontraban a «Juan Pérez» ni a «José».
    final res = q.isEmpty
        ? _filas
        : _filas.where((c) => coincideBusquedaListas(c, _q)).toList();
    _filasMemoVisibles = _filas;
    _qMemoVisibles = _q;
    _visiblesMemo = res;
    return res;
  }

  /// 1.23 (H-04, Argón): total canónico de la cifra de Home
  /// (ids ANTES de ocultar protegidos a un no-dueño). El título
  /// usa ESTE número — el mismo que ve en Home y en su nómina —
  /// y al pie de la lista se explica la diferencia, para que
  /// el entrenador no sospeche de su base ni deduzca cuántos
  /// protegidos hay contando filas.
  int _totalCanonico = 0;

  /// 1.50 (B4b-09, MATIZADA): filas que el título cuenta
  /// y la lista no muestra (protegidos para el no-dueño y,
  /// para el entrenador, también los sin datos): la nota
  /// de reconciliación sale de este conteo, no de restar
  /// longitudes (los marcadores del dueño SÍ se muestran
  /// y no deben descuadrarla).
  int _ocultosNota = 0;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  /// El ⟳ sincroniza el alcance de pagos y luego relee la lista local.
  Future<void> _actualizar() async {
    if (_actualizando) return;
    setState(() => _actualizando = true);
    try {
      // 1.23.1 (bug de campo 2026-11-04): se usa el resultado
      // detallado: si el ciclo NO corrió (otra sincronización en
      // curso o sin sesión) o corrió con error, no se anuncia
      // «Lista actualizada» — mismo engaño que en Buscar.
      // 1.34 Campo 2 (P-7): regla de Jc (fresco = solo
      // local) y la bajada parcial se anuncia (T-3).
      final r = await refrescoScopeIron('pagos');
      await _cargar();
      if (!mounted) return;
      if (r == null) {
        mostrarSnack(context, 'Lista actualizada', significado: SignificadoChip.exito);
        return;
      }
      if (!r.corrio) {
        mostrarSnack(
            context,
            r.motivo == SyncMotivoNoCorrio.sinSesion
                ? 'Sin sesión activa para sincronizar'
                : 'Ya hay una sincronización en curso',
            significado: SignificadoChip.alerta);
        return;
      }
      if (r.error) {
        mostrarSnack(context, 'Sin conexión: mostrando datos locales',
            significado: SignificadoChip.alerta);
        return;
      }
      if (r.parcial) {
        mostrarSnack(context,
            'Bajada parcial: ${r.fallidas} filas no bajaron; mostrando lo que hay',
            significado: SignificadoChip.alerta);
        return;
      }
      mostrarSnack(context, 'Lista actualizada', significado: SignificadoChip.exito);
    } catch (_) {
      await _cargar();
      if (!mounted) return;
      mostrarSnack(context, 'Sin conexión: mostrando datos locales', significado: SignificadoChip.alerta);
    } finally {
      if (mounted) setState(() => _actualizando = false);
    }
  }

  Future<void> _cargar() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    try {
      await _cargarDatos();
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (mounted) setState(() => _errorCarga = true);
    } finally {
      if (mounted && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos() async {
    // La lista sale del conjunto de NominaCalc (la cifra), no de una
    // consulta paralela: ids primero y datos del espejo después.
    final ids = await NominaCalc.idsQuePagaronElMes(_pref);
    final datos =
        await LocalDb.instance.mirrorPorIds('clientes', ids);
    final porId = <int, Map<String, dynamic>>{
      for (final c in datos) (c['id'] as num).toInt(): c,
    };
    // Cliente protegido (H3, mismo criterio que Pagos Realizados):
    // para un no-dueño la fila se omite entera — la presencia ya
    // revela que pagó este mes. Sin fila en el espejo no se puede
    // saber si es protegido y el marcador se conserva. El conteo
    // visible puede quedar por debajo de la cifra global de Home
    // en tantos protegidos como haya.
    final idsVisibles = ids.where((id) {
      final c = porId[id];
      return c == null || !esVistaProtegida(c);
    }).toList();
    final lista = <Map<String, dynamic>>[
      for (final id in idsVisibles)
        if (porId[id] != null)
          {
            'id': id,
            'nombre': '${porId[id]!['nombre'] ?? 'Cliente $id'}',
            'pagado_hasta': porId[id]!['pagado_hasta'],
            'foto_local': porId[id]!['foto_local'],
            'foto_storage': porId[id]!['foto_storage'],
            // 1.49 (A6c-24): la clave 'sin_datos' sale —
            // su única asignación era la constante false
            // y toda la rama sinDatos de la fila era
            // inalcanzable (código muerto demostrable).
          }
    ];
    // 1.50 (B4b-09, MATIZADA): los ids sin fila en el
    // espejo (pago registrado, datos aún sin descargar)
    // se omitían en silencio para todos. Matiz de
    // privacidad: el DUEÑO ve una fila marcadora por cada
    // uno (sabe que el pago cuenta y qué falta); el
    // entrenador los sigue omitiendo (y la nota de
    // reconciliación los sigue contando como ocultos).
    final esDuenoCarga = AuthService().isOwner;
    if (esDuenoCarga) {
      for (final id in idsVisibles) {
        if (porId[id] == null) {
          lista.add({
            'id': id,
            'nombre': '',
            'pagado_hasta': null,
            'foto_local': null,
            'foto_storage': null,
            'sin_datos': true,
          });
        }
      }
    }
    lista.sort(compararPorNombre);
    if (mounted) {
      setState(() {
        _filas = lista;
        _totalCanonico = ids.length;
        // 20×20 T2 · S05-104: los ocultos se cuentan
        // sobre la lista FINAL: `reales` se capturaba
        // ANTES de añadir los marcadores sin_datos del
        // dueño y la nota los contaba como «no se
        // muestran aquí» cuando el dueño SÍ los ve como
        // fila marcadora — la nota no reconciliaba.
        _ocultosNota = ids.length - lista.length;
        _cargando = false;
        _errorCarga = false;
      });
    }
  }

  /// 1.25 T118 (F2-17): chip de vencimiento cercano de una
  /// fila («Vence hoy», «Vence en N días», «Venció hace N
  /// días»); sin chip si faltan más de 7 días o no hay fecha.
  Widget _chipVencePronto(String? pagadoHasta) {
    // F2G-23 (126-15): en un mes pasado no hay chip de presente
    // («Vence hoy» calculado contra hoy en una vista histórica).
    if (!_esMesActual) return const SizedBox.shrink();
    final d = diasRestantes(pagadoHasta);
    if (d == null || d > 7) return const SizedBox.shrink();
    final (texto, color) = d < 0
        ? ('Venció hace ${-d} día${d == -1 ? '' : 's'}', AppColores.error)
        : d == 0
            ? ('Vence hoy', AppColores.error)
            : (
                'Vence en $d día${d == 1 ? '' : 's'}',
                AppColores.alertaOscuro
              );
    // 1.36 H-B2 (136-627): el chip de vencimiento es el
    // ChipEstado semántico de la casa, no un Container a
    // mano con su propio color.
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: ChipEstado.semantico(
        texto: texto,
        significado:
            color == AppColores.error ? SignificadoChip.error : SignificadoChip.alerta,
        icono: Icons.schedule_rounded,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // B1 (Jc, 2026-10-24, para la nómina de octubre): la lista ya NO
    // es solo del dueño. El entrenador la ve para verificar su base
    // (cada cliente que pagó = 150 CUP), en SOLO LECTURA: sin dueño
    // no hay chevron ni navegación a la ficha desde aquí (la ficha
    // sigue alcanzable por sus rutas habituales, sin cambio).
    // La lista en sí no tiene ninguna acción de edición.
    final esDueno = AuthService().isOwner;
    return Scaffold(
      appBar: appBarIron(
        _cargando
            ? (_esMesActual
                ? 'Pagaron este mes'
                : 'Pagaron en $_mesTitulo')
            : (_esMesActual
                ? 'Pagaron este mes ($_totalCanonico)'
                : 'Pagaron en $_mesTitulo ($_totalCanonico)'),
        acciones: [
          IconButton(
            icon: _actualizando
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh_rounded),
            tooltip: 'Actualizar (bajar cambios)',
            onPressed: _actualizando ? null : _actualizar,
          ),
        ],
      ),
      body: Column(
        children: [
          // UI136-02: sin SyncBanner propio — el estado de sync
          // se dice una sola vez, en el marco (Regla 6).
          // 1.25 T118 (F2-17): buscador y, para el dueño, la
          // base de nómina que esta lista forma (antes la
          // cifra vivía solo en el título y la base de
          // 150 CUP por cliente no se decía en la pantalla).
          // 1.50 (B4b-03): el hueco del buscador se reserva
          // TAMBIÉN cargando (antes la lista saltaba al
          // aparecer el campo): mientras carga, su silueta
          // de 52 dp ocupa el sitio; el campo real nace con
          // radio 20 y 52 dp, la forma de la casa.
          if (_cargando)
            const Padding(
              padding: EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
              child: SizedBox(
                key: ValueKey('pagaron-buscador-hueco'),
                height: 52,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius:
                        BorderRadius.all(Radius.circular(20)),
                    color: Colors.transparent,
                  ),
                ),
              ),
            ),
          if (!_cargando && _filas.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
              child: SizedBox(
                height: 52,
                child: TextField(
                  controller: _qCtrl,
                  onChanged: _alCambiarBusqueda,
                  decoration: InputDecoration(
                    hintText: 'Buscar cliente…',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _q.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close_rounded),
                            tooltip: 'Limpiar búsqueda',
                            onPressed: () {
                              _qCtrl.clear();
                              setState(() => _q = '');
                            },
                          ),
                    border: const OutlineInputBorder(
                        borderRadius:
                            BorderRadius.all(Radius.circular(20))),
                    isDense: true,
                  ),
                ),
              ),
            ),
          ],
          // 1.50 (B4b-10): línea persistente de conteo
          // junto al buscador — «X visibles de Y» se ve
          // siempre (con hueco reservado también sin
          // buscador: cargando o lista vacía), no solo en
          // el título. Y = filas de esta pantalla; el
          // canónico del título puede ser mayor (ocultos).
          if (!_cargando)
            Padding(
              key: const ValueKey('pagaron-linea-visibles'),
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                    _q.trim().isEmpty
                        ? '${_filas.length} en la lista'
                        : '${_visibles.length} visibles de ${_filas.length}',
                    style: AppTexto.metadato),
              ),
            )
          else
            const SizedBox(
                key: ValueKey('pagaron-linea-visibles-hueco'),
                height: 24),
          // 1.50 (B4b-12): si una recarga falla con filas ya
          // en pantalla, el error NO se traga: franja
          // persistente sobre la lista (la base vieja no se
          // lee como fresca) y el reintento pasa por
          // _actualizar (sincroniza y relee), no por _cargar.
          if (!_cargando && _errorCarga && _filas.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
              child: AvisoEstado(
                key: const ValueKey('pagaron-franja-error'),
                tipo: TipoAviso.error,
                texto: 'No se pudo actualizar la lista',
                detalle:
                    'Estás viendo los datos anteriores, no los de ahora.',
                acciones: [
                  TextButton(
                    onPressed: _actualizando ? null : _actualizar,
                    style:
                        TextButton.styleFrom(foregroundColor: Colors.white),
                    child: const Text('Reintentar'),
                  ),
                ],
              ),
            ),
          Expanded(
            child: _cargando
                ? const SkeletonPagaronMes()
                : _errorCarga && _filas.isEmpty
                    ? EstadoError(
                        titulo: 'No se pudo cargar la lista',
                        // 1.50 (B4b-12): el reintento del
                        // error vacío también sincroniza
                        // (_actualizar), no solo relee local.
                        onReintentar: _actualizar,
                      )
                    : _filas.isEmpty
                    ? RefrescoIron(
                        onRefresh: _actualizar,
                        child: ListView(children: [
                          EstadoVacio(
                              icono: Icons.payments_rounded,
                              titulo: _esMesActual
                                  ? 'Nadie ha pagado este mes'
                                  : 'Nadie pagó ese mes',
                              // 1.50 (B4b-11): el vacío
                              // anuncia las salidas que SÍ
                              // existen — el mes pasado ya
                              // no queda mudo (subtítulo
                              // null) y el actual nombra el
                              // gesto de bajar y el ⟳.
                              subtitulo: _esMesActual
                                  ? 'Los clientes que paguen aparecerán aquí. '
                                      'Puedes bajar la lista para actualizar '
                                      'o tocar el botón de actualizar de '
                                      'arriba.'
                                  : 'Ese mes no registró pagos en esta '
                                      'lista. Puedes bajar la lista para '
                                      'actualizarla.'),
                        ]),
                      )
                    : _visibles.isEmpty
                        ? RefrescoIron(
                            onRefresh: _actualizar,
                            child: ListView(children: [
                              EstadoVacio(
                                  icono: Icons.search_off_rounded,
                                  titulo: 'Sin resultados',
                                  subtitulo:
                                      'Nadie de la lista coincide con «${_q.trim()}»',
                                  // 1.50 (B4b-06): el vacío
                                  // trae su propia salida —
                                  // limpiar la búsqueda sin
                                  // subir al campo.
                                  textoAccion: 'Limpiar búsqueda',
                                  onAccion: () {
                                    _qCtrl.clear();
                                    _alCambiarBusqueda('');
                                  }),
                            ]),
                          )
                        : RefrescoIron(
                        onRefresh: _actualizar,
                        // 1.50 (B4b-07): lista SEPARADA —
                        // divisor de la casa a 68 dp entre
                        // filas (antes las filas se pegaban
                        // sin ritmo) y la fecha en
                        // secundario, no en metadato.
                        child: ListView.separated(
                          controller: _scrollCtrl,
                          separatorBuilder: (_, __) => Divider(
                              height: 1,
                              indent: 68,
                              color: AppColores.borde(context)),
                          // H-04: si hay protegidos ocultos, la
                          // última fila es la nota que reconcilia
                          // el título (canónico) con las filas
                          // (solo sin búsqueda activa).
                          itemCount: _visibles.length +
                              // F2G-23 (126-12): la nota que
                              // reconcilia título y filas NO
                              // desaparece al buscar.
                              // 1.50 (B4b-09): el conteo de
                              // ocultos viene de la carga
                              // (_ocultosNota), no de restar
                              // longitudes de _filas (que ya
                              // incluye los marcadores).
                              (_ocultosNota > 0 ? 1 : 0),
                          itemBuilder: (ctx, i) {
                            if (i == _visibles.length) {
                              return Padding(
                                padding: const EdgeInsets.all(
                                    AppEspacio.lg),
                                child: Text(
                                  '+ $_ocultosNota '
                                  'que no se muestran aquí (privacidad '
                                  'reservada o datos aún sin descargar) '
                                  'y sí cuentan en tu base de nómina.',
                                  style: AppTexto.secundario,
                                  textAlign: TextAlign.center,
                                ),
                              );
                            }
                            final c = _visibles[i];
                            // 1.50 (B4b-09): la fila
                            // marcadora del dueño para un
                            // pago sin datos descargados —
                            // la rama sin_datos vuelve, pero
                            // ALCANZABLE: la carga la crea
                            // solo para el dueño.
                            if (c['sin_datos'] == true) {
                              return ListTile(
                                key: ValueKey('sin-datos-${c['id']}'),
                                leading: const CircleAvatar(
                                  child: Icon(
                                      Icons.cloud_off_rounded),
                                ),
                                title: const Text(
                                    'Pago registrado · datos aún '
                                    'sin descargar'),
                                subtitle: Text(
                                    'Cliente #${c['id']} · cuenta '
                                    'en tu base de nómina'),
                              );
                            }
                            return ListTile(
                              // 1.50 (B4b-08): clave estable
                              // por cliente — sin ella, el
                              // reciclaje mezclaba fotos y
                              // estados entre filas.
                              key: ValueKey(c['id']),
                              leading: ClienteAvatarThumb(
                                      fotoLocal:
                                          c['foto_local'] as String?,
                                      fotoStorage:
                                          c['foto_storage'] as String?,
                                      nombre: '${c['nombre'] ?? ''}',
                                    ),
                              title: Text('${c['nombre']}'),
                              subtitle: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Pagado hasta: '
                                            '${fmtFecha(c['pagado_hasta'] as String?)}',
                                    style: AppTexto.secundario,
                                  ),
                                  // F2-17: aviso de vencimiento
                                  // cercano — la lista ya trae
                                  // pagado_hasta y no se usaba
                                  // para priorizar.
                                  _chipVencePronto(
                                        c['pagado_hasta'] as String?),
                                ],
                              ),
                              // 1.50 (B4b-13, MATIZADA): la
                              // solo-lectura del entrenador se
                              // SEÑALA (ojo + tooltip), sin
                              // tocar el comportamiento.
                              trailing: !esDueno
                                  ? const Tooltip(
                                      message: 'Solo lectura',
                                      child: Icon(
                                          Icons.visibility_outlined),
                                    )
                                  : const Icon(
                                      Icons.chevron_right_rounded),
                              onTap: !esDueno
                                  ? null
                                  : () => Navigator.of(context)
                                      .push(RutaIron(
                                        builder: (_) => FichaScreen(
                                            clienteId: c['id'] as int),
                                      )).then((_) => _cargar()),
                            );
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}

/// Avatar con miniatura de foto (15/25: mudado desde la pantalla
/// eliminada PagosRealizadosScreen, su único uso que quedaba).
/// v1.2.8 (Paso 4/E2): StatefulWidget dedicado en vez de
/// FutureBuilder directo en el itemBuilder (evita recrear futures
/// en cada scroll).
class ClienteAvatarThumb extends StatefulWidget {
  final String? fotoStorage;
  final String? fotoLocal;

  /// UI136-10: el nombre del cliente — sin foto, el respaldo
  /// es SU inicial, no un icono fijo.
  final String nombre;
  const ClienteAvatarThumb(
      {super.key, this.fotoStorage, this.fotoLocal, this.nombre = ''});

  @override
  State<ClienteAvatarThumb> createState() => _ClienteAvatarThumbState();
}

class _ClienteAvatarThumbState extends State<ClienteAvatarThumb> {
  File? _archivo;
  bool _cargandoFoto = true;
  // 1.36 H-B2 (136-626): generación de la carga — un
  // reciclaje rápido de la fila no deja que la foto de la
  // fila ANTERIOR aterrice sobre esta.
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void didUpdateWidget(ClienteAvatarThumb old) {
    super.didUpdateWidget(old);
    if (old.fotoStorage != widget.fotoStorage ||
        old.fotoLocal != widget.fotoLocal) {
      // Corrección Gemini ronda 2: resetear antes de cargar para no
      // mostrar la foto del cliente anterior durante el I/O.
      setState(() {
        _archivo = null;
        _cargandoFoto = true;
      });
      _cargar();
    }
  }

  Future<void> _cargar() async {
    final gen = ++_gen;
    File? f;
    try {
      if (widget.fotoLocal != null && widget.fotoLocal!.isNotEmpty) {
        final lf = File(widget.fotoLocal!);
        if (await lf.exists()) f = lf;
      }
      // P-3: resolución de lista (la hermana ligera vale).
      f ??= await FotoCache.instance.enCacheParaLista(widget.fotoStorage);
    } catch (_) {
      // 136-626: un fallo de caché/disco deja el marcador
      // neutro, no un error async sin dueño.
      f = null;
    }
    if (mounted && gen == _gen) {
      setState(() {
        _archivo = f;
        _cargandoFoto = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // 1.36 H-B2 (136-627): mientras la foto carga, círculo
    // neutro (el ✓ de «pagó» solo sale con la carga
    // resuelta sin foto).
    if (_cargandoFoto) {
      // 1.50 (B4b-08): durante la carga ya se conoce el
      // nombre: la inicial manda desde el primer frame,
      // no la silueta gris de persona (que además salía
      // distinta de la fila resuelta sin foto).
      final n = widget.nombre.trim();
      if (n.isNotEmpty) {
        return CircleAvatar(
          backgroundColor: AppColores.exito.withValues(alpha: 0.15),
          child: Text(
            n[0].toUpperCase(),
            style: AppTexto.etiqueta.copyWith(
                color: AppColores.exitoOscuro,
                fontWeight: FontWeight.bold),
          ),
        );
      }
      return CircleAvatar(
        backgroundColor: AppColores.superficieHundida(context),
        child: Icon(Icons.person_outline_rounded,
            color: AppColores.textoSecundario(context)),
      );
    }
    if (_archivo != null) {
      // 1.34 Campo 2 (P-1): avatar de 40 dp — la foto se
      // decodifica acotada (providerFotoAcotada), no entera.
      return CircleAvatar(
        backgroundImage: providerFotoAcotada(FileImage(_archivo!),
            ancho: (80 * MediaQuery.devicePixelRatioOf(context)).round()),
        backgroundColor: Colors.transparent,
      );
    }
    // UI136-10: sin foto, la inicial del cliente sobre el
    // tinte de éxito (antes un ✓ fijo para todos: el avatar
    // es la foto y la letra solo es el respaldo). La rama
    // de iconos proponía aquí la silueta de persona sobre
    // tinte naranja porque su base no recibía el nombre;
    // con el nombre disponible manda la inicial (regla de
    // Jc) y la insignia suelta desaparece en ambas formas.
    final nombre = widget.nombre.trim();
    return CircleAvatar(
      backgroundColor: AppColores.exito.withValues(alpha: 0.15),
      child: Text(
        nombre.isEmpty ? '?' : nombre[0].toUpperCase(),
        style: AppTexto.etiqueta.copyWith(
            color: AppColores.exitoOscuro,
            fontWeight: FontWeight.bold),
      ),
    );
  }
}
