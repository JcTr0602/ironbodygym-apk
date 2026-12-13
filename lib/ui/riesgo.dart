/// Clientes en riesgo (solo dueño): inactivos que antes pagaban
/// puntual, para recuperarlos.
///
/// Criterio: estado='inactivo', al menos 3 pagos históricos y último
/// pago hace más de 60 días. Muestra nombre, último pago y total
/// pagado históricamente.
library;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../anuncios_admin.dart' show plegarTextoBusqueda;
import '../auth.dart';
import '../errores_sync.dart';
import '../cliente_protegido.dart';
import '../localdb.dart';
import '../secuencia_recarga.dart';
import '../negocio.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'ficha.dart';
import 'diseno.dart';
import 'widgets.dart';
import '../app_log.dart';

/// 1.38 (DES-PR-01): etiqueta del orden activo de la lista
/// de riesgo — el resumen que lleva el ÚNICO botón de orden
/// junto al buscador (antes dos ChoiceChip permanentes
/// «Por días»/«Por total» competían con el buscador en la
/// misma fila y a 360 dp lo dejaban en ~120 dp: la regla de
/// la casa manda lo ocasional PLEGADO tras un botón que
/// resume su estado). PURO.
/// Nota de alcance (136-889): el orden por TOTAL es el
/// orden de carga de la propia lista (la consulta ya viene
/// ordenada por total descendente y [_visibles] no la
/// reordena); solo el orden por días reordena en memoria.
String etiquetaOrdenRiesgo(bool porDias) =>
    porDias ? 'Por días' : 'Por total';

/// A10-31·o (SOL): ¿la fila coincide con la búsqueda?
/// Ambos lados se PLIEGAN (minúsculas y sin tildes, el
/// plegado de la casa): con toLowerCase a secas, buscar
/// «jose» no encontraba a «José» ni «JOSE» a «José» —
/// falsos negativos del padrón. El teléfono se compara
/// tal cual (dígitos). PURO.
bool filaRiesgoCoincide(FilaRiesgo r, String consulta) {
  final q = plegarTextoBusqueda(consulta.trim());
  if (q.isEmpty) return true;
  return plegarTextoBusqueda(r.nombre).contains(q) ||
      r.telefono.contains(consulta.trim());
}

/// 1.39 (G11-11): ¿este pago CUENTA para el riesgo? Los
/// ANULADOS no: un inactivo cuyos pagos fueron anulados no
/// es «recuperable» con n_pagos/total falsos. PURO.
bool pagoCuentaParaRiesgo(Map<String, dynamic> p) {
  if (p['anulado'] == 1 || p['anulado'] == true) return false;
  if (p['anulada'] == 1 || p['anulada'] == true) return false;
  final estado = '${p['estado'] ?? ''}'.trim().toLowerCase();
  if (estado == 'anulado' || estado == 'anulada') return false;
  return true;
}

/// Los pagos válidos de un cliente para la pantalla de
/// riesgo (sin anulados). PURO.
List<Map<String, dynamic>> pagosValidosParaRiesgo(
        List<Map<String, dynamic>> pagos) =>
    pagos.where(pagoCuentaParaRiesgo).toList();

/// A10-17·o: la fila de riesgo viaja TIPADA desde
/// _clientesEnRiesgo (antes un mapa de claves sueltas que
/// la UI volvía a castear en cada interpolación).
class FilaRiesgo {
  final int id;
  final String wa;
  final String telefono;
  final String nombre;
  final String ultimoPago;
  final int haceDias;
  final int nPagos;
  final double total;
  const FilaRiesgo({
    required this.id,
    required this.wa,
    required this.telefono,
    required this.nombre,
    required this.ultimoPago,
    required this.haceDias,
    required this.nPagos,
    required this.total,
  });
}

class RiesgoScreen extends StatefulWidget {
  const RiesgoScreen({super.key});

  @override
  State<RiesgoScreen> createState() => _RiesgoScreenState();
}

class _RiesgoScreenState extends State<RiesgoScreen> {
  List<FilaRiesgo> _riesgo = [];
  // (1.36 H-B4 136-889) búsqueda y orden de la lista.
  String _busqueda = '';
  bool _ordenPorDias = false;
  // F2G-30: controlador del buscador para poder limpiarlo
  // desde el vacío de búsqueda.
  final _busquedaCtrl = TextEditingController();

  @override
  void dispose() {
    _busquedaCtrl.dispose();
    super.dispose();
  }

  List<FilaRiesgo> get _visibles {
    final base = _busqueda.trim().isEmpty
        ? [..._riesgo]
        : _riesgo
            .where((r) => filaRiesgoCoincide(r, _busqueda))
            .toList();
    if (_ordenPorDias) {
      base.sort((a, b) => b.haceDias.compareTo(a.haceDias));
    }
    return base;
  }
  bool _cargando = true;
  // (136-802) triestado de carga con EstadoError y reintento.
  String? _errorCarga;

  @override
  void initState() {
    super.initState();
    // (1.36 H-B4 136-888) sin dueño ni se carga: la bandera
    // baja para que el build pinte su guarda, no un spinner.
    if (AuthService().isOwner) {
      _cargar();
    } else {
      _cargando = false;
    }
  }

  // A10-29·o (1.50): en Riesgo manda la ÚLTIMA petición
  // válida — las pasadas anteriores se descartan y
  // _cargando se mantiene hasta que termina la última.
  final TokenRecarga _tokenCarga = TokenRecarga();

  Future<void> _cargar() async {
    final token = _tokenCarga.siguiente();
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    try {
      await _cargarDatos(token);
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (mounted && _tokenCarga.esVigente(token)) {
        setState(() => _errorCarga = mensajeErrorAmable(e));
      }
    } finally {
      // A10-29·o: una pasada obsoleta no baja la bandera de
      // la última petición en curso.
      if (mounted && _cargando && _tokenCarga.esVigente(token)) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos(int token) async {
    setState(() => _cargando = true);
    final datos = await _clientesEnRiesgo();
    // A10-29·o: el resultado de una pasada que ya no es la
    // última se descarta entero.
    if (mounted && _tokenCarga.esVigente(token)) {
      setState(() {
        _riesgo = datos;
        _errorCarga = null;
        _cargando = false;
      });
    }
  }

  /// Inactivos con 3+ pagos cuyo último pago fue hace más de 60 días.
  Future<List<FilaRiesgo>> _clientesEnRiesgo() async {
    final clientes = await LocalDb.instance.allMirror('clientes');
    final hoy = ahoraHabana();
    // 1.49 (A10-02·o): primero se filtran los candidatos y
    // sus pagos se traen en UNA consulta agrupada, no en
    // un await por cliente (N+1 sobre disco antes de
    // pintar la primera fila). Los criterios de abajo no
    // cambian: pagosPorClientes devuelve por cliente lo
    // mismo que pagosPorCliente.
    final candidatos = <Map<String, dynamic>>[];
    final idsCandidatos = <int>[];
    for (final c in clientes) {
      if (c['estado'] != 'inactivo') continue;
      // P2#8-parte: la cabecera dice solo dueño; fuera protegidos
      // para un no-dueño.
      if (esVistaProtegida(c)) continue;
      // 1.39 (G11-11): las cuentas de prueba (238/239/241 y
      // rangos de teléfono de banco) no son clientes en
      // riesgo recuperables.
      if (esClienteDePrueba(c)) continue;
      final cid = c['id'] as int?;
      if (cid == null) continue;
      candidatos.add(c);
      idsCandidatos.add(cid);
    }
    final pagosPorId =
        await LocalDb.instance.pagosPorClientes(idsCandidatos);
    final res = <FilaRiesgo>[];
    for (final c in candidatos) {
      final cid = c['id'] as int;
      // v1.3.4 (ítem 2): columna `cliente_id` indexada en vez de
      // allMirror + filtro en Dart.
      // 1.39 (G11-11): sin pagos ANULADOS en el conteo ni en
      // el total.
      final hp = pagosValidosParaRiesgo(pagosPorId[cid] ?? const []);
      if (hp.length < 3) continue;
      hp.sort(
          (a, b) => '${b['fecha']}'.compareTo('${a['fecha']}'));
      final ultimoStr = '${hp.first['fecha'] ?? ''}';
      if (ultimoStr.length < 10) continue;
      final fUlt =
          DateTime.tryParse(ultimoStr.substring(0, 10));
      if (fUlt == null) continue;
      final haceDias = hoy.difference(fUlt).inDays;
      if (haceDias <= 60) continue;
      final total = hp.fold<double>(
          0, (t, p) => t + ((p['monto'] as num?)?.toDouble() ?? 0));
      // 1.25 T39: la fila conserva el id y el teléfono wa.me
      // (antes se leían del espejo y se tiraban: la lista de
      // trabajo no dejaba trabajar — ni ficha, ni escribir).
      var wa = normalizarTelefonoWaMe('${c['movil'] ?? ''}');
      if (wa.isEmpty) {
        wa = normalizarTelefonoWaMe('${c['telefono'] ?? ''}');
      }
      res.add(FilaRiesgo(
        id: cid,
        wa: wa,
        // (1.36 H-B4 136-889) la búsqueda también es por teléfono.
        telefono: '${c['telefono'] ?? ''} ${c['movil'] ?? ''}',
        nombre: '${c['nombre'] ?? '—'}',
        ultimoPago: ultimoStr.substring(0, 10),
        haceDias: haceDias,
        nPagos: hp.length,
        total: total,
      ));
    }
    // Los que más pagaron primero (más valiosos de recuperar).
    res.sort((a, b) => b.total.compareTo(a.total));
    return res;
  }

  @override
  Widget build(BuildContext context) {
    // P2#8-parte: guarda de dueño en build (la cabecera promete
    // "solo dueño" pero no había guarda).
    if (!AuthService().isOwner) {
      return Scaffold(
          appBar: appBarIron( 'Clientes en riesgo'),
          body: const EstadoVacio(
              icono: Icons.lock_rounded,
              titulo: 'Solo el dueño',
              subtitulo: 'Solo el dueño ve esta pantalla.'));
    }
    // A10-01·o: los visibles se calculan UNA vez por build
    // (antes el getter re-filtraba y re-ordenaba en el
    // isEmpty, en el itemCount y en cada fila).
    final visibles = _visibles;
    return Scaffold(
      appBar: appBarIron(
        'Clientes en riesgo',
        acciones: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            // (1.36 H-B4 136-891) tooltip del refresco.
            tooltip: 'Actualizar',
            onPressed: _cargar,
          ),
        ],
      ),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando clientes en riesgo…')
          : _errorCarga != null
              ? EstadoError(
                  titulo: 'No se pudieron cargar los clientes en riesgo',
                  detalle: _errorCarga,
                  onReintentar: () {
                    setState(() {
                      _errorCarga = null;
                      _cargando = true;
                    });
                    _cargar();
                  },
                )
              : Column(
              children: [
                const SyncBanner(),
                // (1.36 H-B4 136-889) buscar y ordenar.
                if (_riesgo.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(AppEspacio.md,
                        AppEspacio.sm, AppEspacio.md, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: CampoTexto(
                            controller: _busquedaCtrl,
                            etiqueta: 'Buscar por nombre o teléfono',
                            icono: Icons.search_rounded,
                            onChanged: (v) =>
                                setState(() => _busqueda = v),
                          ),
                        ),
                        const SizedBox(width: AppEspacio.sm),
                        // 1.38 (DES-PR-01): el orden va PLEGADO
                        // en un solo botón que resume su estado
                        // («Orden: Por total ▾»); el buscador
                        // recupera el ancho de la fila.
                        PopupMenuButton<bool>(
                          key: const ValueKey('riesgo-orden'),
                          tooltip: 'Ordenar la lista',
                          initialValue: _ordenPorDias,
                          onSelected: (v) =>
                              setState(() => _ordenPorDias = v),
                          itemBuilder: (ctx) => [
                            const PopupMenuItem(
                              value: false,
                              child:
                                  Text('Por total, de mayor a menor'),
                            ),
                            const PopupMenuItem(
                              value: true,
                              child: Text('Por días, de más a menos'),
                            ),
                          ],
                          child: Chip(
                            avatar: const Icon(
                                Icons.swap_vert_rounded, size: 18),
                            label: Text(
                                // F2G-30: el botón de orden dice
                                // también la dirección.
                                'Orden: ${etiquetaOrdenRiesgo(_ordenPorDias)}'
                                '${_ordenPorDias ? ', de más a menos' : ', de mayor a menor'}'),
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                      ],
                    ),
                  ),
                Expanded(
                  child: _riesgo.isEmpty
                      ? EstadoVacio(
                          // F2G-30: el vacío total es una BUENA
                          // noticia y trae su salida.
                          icono: Icons.check_circle_rounded,
                          titulo: 'Nadie está en riesgo',
                          subtitulo: 'Buena noticia: ningún cliente '
                              'lleva más de 60 días sin pagar. Aquí '
                              'aparecerían los inactivos con 3+ pagos '
                              'en esa situación.',
                          textoAccion: 'Volver',
                          onAccion: () =>
                              Navigator.of(context).maybePop(),
                        )
                      : visibles.isEmpty
                          ? EstadoVacio(
                              icono: Icons.search_off_rounded,
                              titulo: 'Sin resultados',
                              subtitulo: 'Sin resultados para '
                                  '«${_busqueda.trim()}» en la lista '
                                  'de riesgo.',
                              textoAccion: 'Limpiar búsqueda',
                              onAccion: () {
                                _busquedaCtrl.clear();
                                setState(() => _busqueda = '');
                              },
                            )
                      : RefrescoIron(
                          onRefresh: _cargar,
                          child: ListView.builder(
                            padding: const EdgeInsets.symmetric(
                                horizontal: AppEspacio.md,
                                vertical: AppEspacio.sm),
                            itemCount: visibles.length,
                            itemBuilder: (ctx, i) {
                              final r = visibles[i];
                              return Padding(
                                padding: const EdgeInsets.only(
                                    bottom: AppEspacio.sm),
                                child: Tarjeta(
                                  padding: EdgeInsets.zero,
                                  child: ListTile(
                                    leading: const CircleAvatar(
                                      backgroundColor:
                                          AppColores.naranja,
                                      child: Icon(
                                          Icons.warning_amber_rounded,
                                          color: Colors.white,
                                          size: 22),
                                    ),
                                    // 1.25 T39: tocar abre la
                                    // ficha (desde ahí se cobra
                                    // y se escribe); el botón
                                    // wa.me va directo a
                                    // recuperar al cliente.
                                    onTap: () {
                                      final cid = r.id;
                                      Navigator.of(context).push(
                                          RutaIron(
                                              builder: (_) =>
                                                  FichaScreen(
                                                      clienteId:
                                                          cid)));
                                    },
                                    trailing:
                                        r.wa.isEmpty
                                            ? null
                                            : TextButton.icon(
                                                // F2G-30: WhatsApp como
                                                // en Recordatorios — con
                                                // su texto, el mensaje
                                                // de la casa precargado
                                                // y error si no abre.
                                                icon: const Icon(
                                                    Icons.chat_rounded,
                                                    size: 18),
                                                label: const Text(
                                                    'WhatsApp'),
                                                onPressed: () async {
                                                  final nombre =
                                                      r.nombre
                                                          .split(' ')
                                                          .first;
                                                  final mensaje =
                                                      Uri.encodeComponent(
                                                          'Hola $nombre, te escribimos de Iron Body Gym: hace un tiempo que no entrenas con nosotros y queremos saber cómo estás. ¡Te esperamos!');
                                                  final url = Uri.parse(
                                                      'https://wa.me/${r.wa}?text=$mensaje');
                                                  final abierto =
                                                      await launchUrl(url,
                                                          mode: LaunchMode
                                                              .externalApplication);
                                                  if (!abierto &&
                                                      ctx.mounted) {
                                                    mostrarSnack(
                                                        ctx,
                                                        'No se pudo abrir WhatsApp en este teléfono.',
                                                        significado:
                                                            SignificadoChip
                                                                .error);
                                                  }
                                                },
                                              ),
                                    title: Text(
                                      r.nombre,
                                      style: AppTexto.subtitulo,
                                    ),
                                    subtitle: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment
                                              .start,
                                      children: [
                                        Text(
                                            'Último pago: ${fmtFecha(r.ultimoPago)} '
                                            '(hace ${r.haceDias} días)'),
                                        // F2G-30: la cifra con su
                                        // token propio, separada del
                                        // conteo de pagos.
                                        Text(
                                            'Total histórico: '
                                            '${fmtMonto(r.total)} CUP',
                                            style: AppTexto.conTabulares(
                                                AppTexto.cuerpo.copyWith(
                                                    fontWeight:
                                                        FontWeight.w700))),
                                        Text(
                                            '${r.nPagos} pagos · '
                                            'último hace ${r.haceDias} días',
                                            style: AppTexto.metadato),
                                      ],
                                    ),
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
}
