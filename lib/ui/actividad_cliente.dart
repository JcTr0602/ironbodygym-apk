/// 1.29 (Oleada 8, FB-23 · Auditoría Total): sección
/// «Actividad en la app de clientes» dentro de Auditoría.
///
/// SOLO dueño: con otra sesión la sección ni se pinta (la
/// misma compuerta que la Auditoría actual) — y aunque se
/// pintara, la RPC deniega en el servidor.
///
/// Flujo (el del plan §9): selector de PERSONA (los clientes
/// del espejo local, sin red) y de RANGO (todo / 30 días /
/// 7 días) → primero se pinta lo que haya en la CACHÉ local
/// de esa persona con su fecha («último descargado el…») →
/// la RPC enriquece en segundo plano (timeout de 12 s) y al
/// aterrizar reemplaza la foto y la guarda en caché → sin
/// conexión, la banda dice honestamente que lo mostrado es
/// lo último descargado y cuándo; si nunca se descargó, se
/// dice que no hay nada que mostrar sin conexión.
///
/// La caché es de consulta, no un espejo (P-08): acotada a
/// 200 filas por persona y 20 personas, y se purga al
/// cerrar sesión (LocalDb.purgaAlCerrarSesion).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../actividad_cliente.dart';
import '../auth.dart';
import '../localdb.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'skeleton.dart';
import '../app_log.dart';

/// Un cliente elegible del selector: id + nombre del espejo
/// local (puro, testeable).
typedef ClienteElegibleFb23 = ({int id, String nombre});

/// Clientes del espejo ordenados por nombre (el selector no
/// necesita red: el padrón ya vive en el teléfono). Los
/// eliminados no se ofrecen (su actividad ya no se consulta
/// desde aquí). Puro.
List<ClienteElegibleFb23> clientesElegiblesFb23(
    List<Map<String, dynamic>> espejo) {
  final lista = <ClienteElegibleFb23>[
    for (final c in espejo)
      if (c['id'] is num && !LocalDb.esEliminadoDe(c))
        (
          id: (c['id'] as num).toInt(),
          nombre: '${c['nombre'] ?? ''}'.trim().isEmpty
              ? 'Cliente ${(c['id'] as num).toInt()}'
              : '${c['nombre']}'.trim(),
        ),
  ];
  lista.sort((a, b) =>
      a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase()));
  return lista;
}

/// Rangos de la consulta. `dias == null` = sin rango (todo
/// lo que la RPC devuelva hasta el tope de 200).
enum RangoFb23 {
  todo(null, 'Todo'),
  dias30(30, 'Últimos 30 días'),
  dias7(7, 'Últimos 7 días');

  final int? dias;
  final String etiqueta;
  const RangoFb23(this.dias, this.etiqueta);
}

/// Instantes del rango elegido, calculados en UTC desde el
/// instante actual (la aritmética de días es de instantes:
/// inmune al cambio de horario de Cuba). Función pura.
({DateTime? desde, DateTime? hasta}) rangoFb23(RangoFb23 rango,
    {required DateTime ahoraUtc}) {
  final d = rango.dias;
  if (d == null) return (desde: null, hasta: null);
  return (desde: ahoraUtc.subtract(Duration(days: d)), hasta: null);
}

/// Texto honesto de la banda sin conexión cuando hay caché:
/// «sin conexión: mostrando lo último descargado el …» con
/// la fecha del volcado EN HORA DE LA HABANA. Función pura.
String textoSinConexionFb23(DateTime descargadoEnUtc) {
  final h = aHabana(descargadoEnUtc);
  String dos(int n) => n.toString().padLeft(2, '0');
  return 'Sin conexión: mostrando lo último descargado el '
      '${h.day}/${h.month}/${h.year} a las '
      '${dos(h.hour)}:${dos(h.minute)}';
}

/// Sección embebible en la pantalla de Auditoría (al final
/// del registro local: no bloquea ni sustituye nada de lo
/// que ya hay).
class SeccionActividadAppClientes extends StatefulWidget {
  final ActividadClienteService? servicio;

  /// 1.30 (Oleada 10, FICHA-08): cliente fijo — la
  /// sección nace consultando a ESTA persona y no pinta
  /// selector (la abre la ficha del cliente). Null = la
  /// sección de Auditoría de siempre, con su lista.
  final int? clienteIdFijo;

  const SeccionActividadAppClientes(
      {super.key, this.servicio, this.clienteIdFijo});

  @override
  State<SeccionActividadAppClientes> createState() =>
      _SeccionActividadAppClientesState();
}

class _SeccionActividadAppClientesState
    extends State<SeccionActividadAppClientes> {
  late final ActividadClienteService _servicio =
      widget.servicio ?? ActividadClienteService();

  List<ClienteElegibleFb23> _clientes = [];
  int? _clienteId;
  RangoFb23 _rango = RangoFb23.todo;
  List<ActividadCliente> _filas = [];
  DateTime? _descargadoEn;
  bool _desdeCache = false;
  bool _sinConexion = false;
  // 1.50 (A3b-30): filas omitidas por ilegibles en la
  // última consulta viva — señal visible, no silencio.
  int _omitidas = 0;

  /// 1.36 H-B1 (136-319): el servidor RESPONDIÓ y rechazó
  /// (PostgrestException) no es «sin conexión»: la banda
  /// lo dice neutro, sin atribuir la causa a la red.
  bool _errorServidor = false;

  /// 1.39 (G1-06, nº76 del consolidado): la CARGA DE LA LISTA
  /// de personas falló (lectura del espejo) — sin esta bandera
  /// el fallo se pintaba como «Sin clientes en este teléfono
  /// todavía», un vacío falso.
  bool _errorLista = false;
  bool _cargandoLista = true;
  bool _consultando = false;
  int _generacion = 0;

  @override
  void initState() {
    super.initState();
    final fijo = widget.clienteIdFijo;
    if (fijo != null) {
      // FICHA-08: no hay lista que cargar; la persona se
      // elige sola al primer frame (pinta la caché y
      // enriquece con la RPC, igual que al elegir a mano).
      _cargandoLista = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _elegir(fijo);
      });
    } else {
      _cargarClientes();
    }
  }

  Future<void> _cargarClientes() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si la lectura del espejo lanza
    // (spinner eterno: la clase de la ficha 2026-11-02).
    try {
      await _cargarClientesDatos();
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      // 1.39 (G1-06): y se DECLARA en pantalla con Reintentar
      // (bandera _errorLista), no como «sin clientes».
      if (mounted) setState(() => _errorLista = true);
    } finally {
      if (mounted && _cargandoLista) {
        setState(() => _cargandoLista = false);
      }
    }
  }

  Future<void> _cargarClientesDatos() async {
    final espejo = await LocalDb.instance.allMirror('clientes');
    if (!mounted) return;
    setState(() {
      _clientes = clientesElegiblesFb23(espejo);
      _errorLista = false;
      _cargandoLista = false;
    });
  }

  /// 1.49 (A6c-17): el tramo caché→RPC de _elegir y
  /// _cambiarRango, UNA sola vez (antes duplicado en
  /// ambos): pinta la caché del rango si la hay y después
  /// consulta en segundo plano, con la guarda de
  /// generación de siempre.
  Future<void> _pintarCacheYConsultar(
      int gen, int id, String rangoClave) async {
    // 1.50 (A6c-30): la caché se lee en su PROPIO try — su
    // fallo ya no se lleva la consulta fresca por delante
    // (antes un error de disco dejaba el selector sin RPC
    // y sin mensaje).
    CacheActividadCliente? cache;
    try {
      cache = await _servicio.leerCache(id, rangoClave: rangoClave);
    } catch (e) {
      AppLog.error('actividad', 'leer_cache_fallo', d: '$e');
    }
    if (!mounted || gen != _generacion) return;
    if (cache != null) {
      setState(() {
        _filas = cache!.filas;
        _descargadoEn = cache.descargadoEn;
        _desdeCache = true;
      });
    }
    await _consultar(gen);
  }

  /// 1.49 (A6c-17): el botón Reintentar de los avisos, una
  /// sola construcción (antes copiado en cada aviso).
  Widget _botonReintentar(VoidCallback alPulsar) => TextButton(
        onPressed: alPulsar,
        child: const Text('Reintentar'),
      );

  void _reintentarConsulta() {
    if (_clienteId != null) {
      _consultar(++_generacion);
    }
  }

  /// Elige persona: pinta primero la caché (si la hay) y
  /// después enriquece con la RPC en segundo plano.
  Future<void> _elegir(int? id) async {
    final gen = ++_generacion;
    setState(() {
      _clienteId = id;
      _filas = [];
      // 20×20 T3 · S01-204: las omitidas de la persona
      // ANTERIOR no se heredan — el contador se pone a
      // cero al elegir (antes una persona heredaba el
      // «N filas llegaron…» de la consulta de otra).
      _omitidas = 0;
      _descargadoEn = null;
      _desdeCache = false;
      _sinConexion = false;
      // 1.39 (G1-06): el error de servidor de la persona
      // ANTERIOR no se hereda a la nueva.
      _errorServidor = false;
    });
    if (id == null) return;
    await _pintarCacheYConsultar(gen, id, _rango.name);
  }

  Future<void> _consultar(int gen) async {
    final id = _clienteId;
    if (id == null) return;
    setState(() => _consultando = true);
    final r = rangoFb23(_rango, ahoraUtc: ahoraUtcReal());
    try {
      final filas = await _servicio.consultar(ActividadClienteParams(
        clienteId: id,
        desde: r.desde,
        hasta: r.hasta,
      ));
      if (!mounted || gen != _generacion) return;
      final ahora = ahoraUtcReal();
      // 1.50 (A6c-31): los datos se PINTAN primero y la
      // caché se guarda después, en su propio try — antes
      // un fallo de escritura caía en el catch de la RPC y
      // rotulaba «sin conexión» con los datos buenos en la
      // mano.
      setState(() {
        _filas = filas;
        _omitidas = _servicio.ultimasOmitidas;
        _descargadoEn = ahora;
        _desdeCache = false;
        _sinConexion = false;
        _errorServidor = false;
        _consultando = false;
      });
      try {
        await _servicio.guardarCache(id, filas, ahora,
            rangoClave: _rango.name);
      } catch (e) {
        AppLog.error('actividad', 'guardar_cache_fallo', d: '$e');
      }
    } catch (e) {
      if (!mounted || gen != _generacion) return;
      setState(() {
        // 136-319: se CLASIFICA antes de rotular — si el
        // servidor respondió (Postgrest), no es la red.
        // Sin red: si hay foto cacheada se queda pintada y
        // la banda lo dice con su fecha; si nunca se
        // descargó, no hay nada que mostrar y también se
        // dice. Error ≠ vacío.
        _errorServidor = e is PostgrestException;
        _sinConexion = !_errorServidor;
        _consultando = false;
      });
    }
  }

  Future<void> _cambiarRango(RangoFb23 r) async {
    if (r == _rango) return;
    // G-A-12 (1.39): el cambio de rango sigue el MISMO
    // camino que _elegir — antes solo consultaba, y si la
    // consulta fallaba quedaban pintadas las filas del
    // rango ANTERIOR bajo la banda con la fecha de descarga
    // vieja (una foto de otro rango afirmando ser de este).
    // Ahora: se limpia, se pinta la caché DEL RANGO NUEVO
    // si la hay, y después se consulta; sin caché y con
    // fallo, la pantalla queda vacía con la banda honesta.
    final gen = ++_generacion;
    setState(() {
      _rango = r;
      _filas = [];
      _descargadoEn = null;
      _desdeCache = false;
      _sinConexion = false;
      // 1.39 (G1-06): tampoco se hereda al cambiar de rango.
      _errorServidor = false;
    });
    final id = _clienteId;
    if (id == null) return;
    await _pintarCacheYConsultar(gen, id, r.name);
  }

  /// DES-PR-12 (aprobada por Jc 2026-11-21): el rango
  /// deja de ser una fila permanente de ChoiceChip sobre
  /// el contenido — va plegado tras el botón «Rango: X»
  /// con su hoja, como los filtros de Auditoría. El
  /// estado se sigue leyendo de un vistazo en el botón.
  Widget _botonRango() {
    return Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        icon: const Icon(Icons.date_range_rounded, size: 18),
        label: Text('Rango: ${_rango.etiqueta}'),
        onPressed: () async {
          final elegido = await showModalBottomSheet<RangoFb23>(
            context: context,
            builder: (ctx) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final r in RangoFb23.values)
                    ListTile(
                      title: Text(r.etiqueta),
                      trailing: r == _rango
                          ? const Icon(Icons.check_rounded,
                              color: AppColores.naranja)
                          : null,
                      onTap: () => Navigator.of(ctx).pop(r),
                    ),
                ],
              ),
            ),
          );
          // ARGON-RESTO-C (C6): guarda mounted tras la
          // hoja — si la pantalla se desmontó mientras la
          // hoja estaba abierta, _cambiarRango haría
          // setState sobre un State muerto.
          if (elegido != null && context.mounted) {
            await _cambiarRango(elegido);
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // La misma compuerta que la Auditoría actual: sin
    // sesión de dueño, la sección ni se pinta.
    bool esDueno = false;
    try {
      esDueno = AuthService().isOwner;
    } catch (_) {
      esDueno = false;
    }
    if (!esDueno) return const SizedBox.shrink();

    return Tarjeta(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Actividad en la app de clientes',
              style: AppTexto.titulo),
          const SizedBox(height: AppEspacio.xs),
          const Text(
            'Lo que el servidor tiene registrado de la app de '
            'clientes: activaciones, sesiones subidas y vales '
            'de Premios. Los avisos de acceso (PIN) no dejan '
            'rastro durable por diseño y no aparecen aquí.',
            style: AppTexto.secundario,
          ),
          const SizedBox(height: AppEspacio.md),
          // 1.30 (Oleada 10, FICHA-08): con cliente fijo
          // no hay selector de persona — solo el rango
          // (DES-PR-12: plegado en su botón).
          if (widget.clienteIdFijo != null)
            _botonRango()
          else if (_cargandoLista)
            const SkeletonLista(items: 1)
          else if (_errorLista)
            // 1.39 (G1-06): la lista no se pudo leer — se dice
            // y se ofrece reintentar; no es «sin clientes».
            AvisoEstado(
              tipo: TipoAviso.error,
              texto: 'No se pudo cargar la lista de clientes '
                  'de este teléfono. Inténtalo de nuevo.',
              acciones: [
                _botonReintentar(_cargarClientes),
              ],
            )
          else if (_clientes.isEmpty)
            const Text(
              'Sin clientes en este teléfono todavía: '
              'sincroniza para poder consultar.',
              style: AppTexto.secundario,
            )
          else ...[
            SelectorIronForm<int>(
              valorInicial: _clienteId,
              etiqueta: 'Persona',
              opciones: [
                for (final c in _clientes)
                  OpcionSelector(c.id, c.nombre),
              ],
              alCambiar: _elegir,
            ),
            const SizedBox(height: AppEspacio.sm),
            _botonRango(),
          ],
          if (_clienteId != null) ...[
            const SizedBox(height: AppEspacio.md),
            if (_errorServidor)
              AvisoEstado(
                tipo: TipoAviso.error,
                texto: 'No se pudo actualizar la actividad. '
                    'Inténtalo de nuevo.',
                // 1.36 H-C3 (136-1006, GF-040): el aviso de
                // fallo ofrece Reintentar en el propio aviso.
                acciones: [
                  _botonReintentar(_reintentarConsulta),
                ],
              )
            else if (_sinConexion && _descargadoEn != null)
              AvisoEstado(
                tipo: TipoAviso.aviso,
                texto: textoSinConexionFb23(_descargadoEn!),
                // 1.39 (G1-06): los estados sin conexión también
                // ofrecen Reintentar (antes solo el de servidor).
                acciones: [
                  _botonReintentar(_reintentarConsulta),
                ],
              )
            else if (_sinConexion)
              AvisoEstado(
                tipo: TipoAviso.aviso,
                texto: 'Sin conexión y sin nada descargado '
                    'todavía de esta persona: no hay actividad '
                    'que mostrar.',
                acciones: [
                  _botonReintentar(_reintentarConsulta),
                ],
              )
            else if (_omitidas > 0)
              AvisoEstado(
                tipo: TipoAviso.aviso,
                texto: '$_omitidas '
                    '${_omitidas == 1 ? 'fila llegó' : 'filas llegaron'} '
                    'ilegibles y se omitieron: esta actividad '
                    'puede estar incompleta.',
              )
            else if (_consultando && _filas.isEmpty)
              const SkeletonLista(items: 2)
            else if (_desdeCache && _descargadoEn != null)
              Text(
                'Mostrando lo último descargado el '
                '${fmtFechaHabana(_descargadoEn!)}…',
                style: AppTexto.secundario,
              ),
            if (_consultando && _filas.isNotEmpty)
              // 1.36 H-C3 (136-1001, GF-035): al cambiar de
              // rango se ROTULA «Actualizando rango» (las
              // filas previas se atenúan abajo).
              const Padding(
                padding: EdgeInsets.only(top: AppEspacio.sm),
                child: Row(
                  children: [
                    Expanded(
                        child: LinearProgressIndicator(minHeight: 2)),
                    SizedBox(width: AppEspacio.sm),
                    Text('Actualizando rango…',
                        style: AppTexto.secundario),
                  ],
                ),
              ),
            const SizedBox(height: AppEspacio.sm),
            // 1.39 (G1-06): el vacío solo se afirma SIN error
            // de servidor — con _errorServidor, bajo el aviso de
            // fallo se pintaba además «Sin actividad registrada»,
            // un vacío falso sobre datos que no llegaron.
            if (!_consultando &&
                !_sinConexion &&
                !_errorServidor &&
                _filas.isEmpty)
              Text(
                _desdeCache
                    ? 'La última descarga de esta persona no '
                        'trajo actividad.'
                    : 'Sin actividad registrada de esta '
                        'persona en el servidor.',
                style: AppTexto.secundario,
              )
            else
              // 1.36 H-C3 (136-1001/1006, GF-035/GF-040):
              // filas previas ATENUADAS mientras se consulta
              // el rango nuevo, y separadores consistentes
              // entre filas.
              Opacity(
                opacity: _consultando ? 0.5 : 1,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < _filas.length; i++) ...[
                      if (i > 0) const Divider(height: 1),
                      _fila(_filas[i]),
                    ],
                  ],
                ),
              ),
            // 1.48 (F2A-05): el tope de 200 filas se ANUNCIA
            // cuando se alcanza — la lista no parece
            // completa si el servidor cortó en el tope.
            if (_filas.length >= 200)
              const Padding(
                padding: EdgeInsets.only(top: AppEspacio.sm),
                child: Text(
                  'Se muestran las 200 actividades más '
                  'recientes de esta persona.',
                  style: AppTexto.secundario,
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _fila(ActividadCliente f) {
    final detalle = detalleActividadCliente(f);
    final icono = switch (f.fuente) {
      'sesion' => Icons.fitness_center_rounded,
      'vale' => Icons.emoji_events_rounded,
      _ => Icons.phone_android_rounded,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppEspacio.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icono,
              size: 20, color: AppColores.textoSecundario(context)),
          const SizedBox(width: AppEspacio.md),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tituloActividadCliente(f),
                    style: AppTexto.cuerpo
                        .copyWith(fontWeight: FontWeight.w500)),
                if (detalle.isNotEmpty)
                  Text(detalle, style: AppTexto.secundario),
                Text(
                  fmtFechaHabana(f.creadoEn),
                  style: AppTexto.secundario,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 1.32 (Oleada 2, Fase 1 — desviación 3): la pantalla
/// completa ActividadAppClientesScreen se retiró: cero
/// llamadores en lib/ y test/ (grep probado al retirarla).
/// Su propio comentario la describía como una reserva «para
/// un acceso directo si un día se quiere»; la sección
/// (SeccionActividadAppClientes) sigue viva dentro de
/// Auditoría y la vista por cliente es la de abajo.

/// 1.30 (Oleada 10, FICHA-08): la actividad en la app de
/// UN cliente, abierta desde su ficha: la misma sección
/// de Auditoría con el cliente fijo (sin selector). El
/// nombre va arriba para que se sepa de quién se mira.
class ActividadAppPorClienteScreen extends StatelessWidget {
  final int clienteId;
  final String nombreCliente;
  final ActividadClienteService? servicio;

  const ActividadAppPorClienteScreen({
    super.key,
    required this.clienteId,
    required this.nombreCliente,
    this.servicio,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron( 'Actividad en la app'),
      body: ListView(
        padding: const EdgeInsets.all(AppEspacio.md),
        children: [
          Text(nombreCliente, style: AppTexto.titulo),
          const SizedBox(height: AppEspacio.sm),
          SeccionActividadAppClientes(
            clienteIdFijo: clienteId,
            servicio: servicio,
          ),
        ],
      ),
    );
  }
}
