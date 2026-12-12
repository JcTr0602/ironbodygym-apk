/// Bandeja de congelaciones (Congelación 0.5, M2 — SOLO dueño).
///
/// Lista las solicitudes del espejo `cliente_congelaciones`
/// (refresca con la RPC admin_listar_congelaciones, que trae
/// el pagado_hasta ACTUAL de cada cliente). El motivo ÍNTEGRO
/// se lee en la tarjeta ANTES de decidir: puede traer datos
/// de salud y por eso esta bandeja jamás baja al teléfono de
/// un entrenador (RLS + manifiesto + espejo prohibido).
///
/// Aprobar confirma o ajusta las fechas y muestra los días
/// en vivo; si el rango rompe alguna regla, el servidor lo
/// devuelve SIN aplicar y la UI ofrece el acto expreso
/// «Aprobar como excepción del dueño» (queda auditado).
/// Rechazar admite un motivo opcional que el cliente lee.
library;

import 'package:flutter/material.dart';

import '../auth.dart';
import '../clientes_cli.dart';
import '../congelaciones_gestion.dart';
import '../errores_sync.dart';
import '../localdb.dart';
import '../app_log.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'ficha.dart';
import 'fila_congelacion.dart';
import 'skeleton.dart';

String _fmtF(DateTime? d) {
  if (d == null) return '—';
  final dd = d.day.toString().padLeft(2, '0');
  final mm = d.month.toString().padLeft(2, '0');
  return '$dd/$mm/${d.year}';
}

String _fmtIso(String? iso) {
  if (iso == null || iso.length < 10) return '—';
  final d = DateTime.tryParse(iso.substring(0, 10));
  return _fmtF(d);
}

String _haceCuando(String? creadoEn) {
  if (creadoEn == null) return '';
  final t = DateTime.tryParse(creadoEn);
  if (t == null) return '';
  // Yunque B (YB-CLI-06 / YB-FLU-05): antes se convertía el
  // instante del servidor a la zona DEL DISPOSITIVO
  // (toLocal) y se restaba de ahoraHabana(): con el teléfono
  // en otra zona, el «Pedida hace X» salía corrido por la
  // diferencia. Patrón de la casa: aHabana() sobre el
  // instante, como en hace().
  final dif = ahoraHabana().difference(t.isUtc ? aHabana(t) : t);
  // (1.36 H-B4 136-876) futuro/reloj corrido: «recién».
  if (dif.isNegative || dif.inMinutes < 1) return 'recién';
  if (dif.inMinutes < 60) return 'hace ${dif.inMinutes} min';
  if (dif.inHours < 24) return 'hace ${dif.inHours} h';
  return 'hace ${dif.inDays} d';
}

class CongelacionesScreen extends StatefulWidget {
  const CongelacionesScreen({super.key});
  @override
  State<CongelacionesScreen> createState() => _CongelacionesScreenState();
}

class _CongelacionesScreenState extends State<CongelacionesScreen> {
  bool _cargando = true;
  // (1.36 H-B4 136-877) id de la solicitud en curso: el
  // spinner vive solo en SU tarjeta.
  // (1.39 corr G9-06, dentro del nº36) CONJUNTO de ids en
  // curso, no un solo id: con dos solicitudes en vuelo,
  // el finally de la primera ya no «libera» visualmente
  // a la segunda, y el candado se toma ANTES de abrir el
  // diálogo (ver _aprobar/_rechazar/_cerrar).
  final Set<String> _actuandoIds = {};
  String? _errorRemoto;
  List<CongelacionGestion> _lista = [];
  // 1.50 (A6c-21 · ADJ-150-11 acotada): el mapa se REEMPLAZA
  // en cada lectura exitosa (antes solo crecía: un
  // pagado_hasta desaparecido del espejo se enseñaba de
  // respaldo toda la sesión). Ante un fallo se conserva el
  // respaldo, marcado antiguo.
  Map<int, String> _phPorCliente = {};
  bool _phRespaldoAntiguo = false;
  // (1.39 corr G9-05 / nº53) contador de secuencia de
  // cargas: una respuesta lenta de una carga vieja ya no
  // pisa el estado que una acción (aprobar/cerrar) acaba
  // de refrescar.
  int _seqCarga = 0;

  @override
  void initState() {
    super.initState();
    // (1.39 corr G9-03 / nº27) PRIVACIDAD: comprobar el
    // rol ANTES de cargar. Sin sesión del dueño no se lee
    // el espejo ni se llama la RPC admin_listar_* — el
    // motivo (posible dato de salud) ni siquiera entra en
    // memoria en el teléfono de un entrenador. El build
    // sigue ocultando la vista (defensa en profundidad).
    if (AuthService().isOwner) {
      _cargar();
    } else {
      _cargando = false;
    }
  }

  bool _tomarActuando(String id) {
    if (_actuandoIds.contains(id)) return false;
    if (mounted) {
      setState(() => _actuandoIds.add(id));
    } else {
      _actuandoIds.add(id);
    }
    return true;
  }

  void _soltarActuando(String id) {
    if (mounted) {
      setState(() => _actuandoIds.remove(id));
    } else {
      _actuandoIds.remove(id);
    }
  }

  /// 1.36 H-C2 (136-874): el espejo local no trajo
  /// datos en la última carga — el vacío se dice
  /// distinto de «no hay solicitudes».
  bool _sinDatosLocales = false;

  Future<void> _cargar() async {
    // (1.39 corr G9-03 / nº27) la guarda también aquí:
    // ningún llamante (Recargar, refresco, post-acción)
    // carga datos sin sesión del dueño.
    if (!AuthService().isOwner) return;
    // (1.39 corr G9-05 / nº53) esta carga invalida a
    // todas las anteriores aún en vuelo.
    final seq = ++_seqCarga;
    bool vigente() => mounted && seq == _seqCarga;
    // (1.39 corr G9-05 / nº53) «Recargar» CON señal de
    // carga y error LIMPIO: se sube _cargando y se borra
    // el error anterior al empezar, no al terminar.
    if (mounted) {
      setState(() {
        _cargando = true;
        _errorRemoto = null;
      });
    }
    // Pinta primero con el espejo local (offline-first) y
    // refresca después con la RPC enriquecida.
    // 1.36 H-C2 (136-874): try/catch/finally — una
    // lectura que LANZA (no que devuelve fallo) ya no
    // deja el esqueleto eterno: la carga baja siempre.
    try {
      final espejo = await CongelacionesService.instance.leerEspejo();
      if (!vigente()) return;
      _sinDatosLocales = !espejo.ok || espejo.datos.isEmpty;
      if (espejo.ok) {
        setState(() {
          _lista = espejo.datos;
          _cargando = false;
        });
      }
      await _enriquecerClientes(seq);
      if (!vigente()) return;
      final remoto = await CongelacionesService.instance.listarRemoto();
      if (!vigente()) return;
      if (remoto.ok) {
        setState(() {
          _lista = remoto.datos;
          _errorRemoto = null;
          _cargando = false;
        });
      } else {
        setState(() {
          _errorRemoto = remoto.error;
          _cargando = false;
        });
      }
    } catch (e) {
      if (vigente()) {
        setState(() {
          // (1.39 corr G9-05) asignación, no ??=: el
          // mensaje viejo no sobrevive a una recarga.
          _errorRemoto =
              'No se pudo cargar: ${mensajeErrorAmable(e)}';
        });
      }
    } finally {
      if (vigente() && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _enriquecerClientes(int seq) async {
    try {
      // 1.49 (A6c-08): solo los clientes de la lista en
      // pantalla (antes allMirror('clientes') ENTERO por
      // carga, para rellenar el mismo mapa de respaldo).
      final ids = <int>{
        for (final c in _lista) c.clienteId,
      };
      final filas =
          await LocalDb.instance.mirrorPorIds('clientes', ids.toList());
      if (!mounted || seq != _seqCarga) return;
      // 1.50 (A6c-21): lectura exitosa = mapa NUEVO, sin
      // claves fantasma de lecturas anteriores.
      final nuevo = <int, String>{};
      for (final f in filas) {
        final id = (f['id'] as num?)?.toInt();
        final ph = f['pagado_hasta'] as String?;
        if (id != null && ph != null) nuevo[id] = ph;
      }
      setState(() {
        _phPorCliente = nuevo;
        _phRespaldoAntiguo = false;
      });
    } catch (_) {
      // 1.50 (A6c-21): ante el fallo se conserva el respaldo
      // y se marca antiguo (no se afirma como fresco).
      if (mounted && seq == _seqCarga) {
        setState(() => _phRespaldoAntiguo = true);
      }
    }
  }

  void _snack(String texto,
      {SignificadoChip significado = SignificadoChip.neutral}) {
    if (!mounted) return;
    // F2F-24 (114-12): el snack lleva su significado (éxito,
    // error…), como en Congelados — no todo suena igual.
    mostrarSnack(context, texto, significado: significado);
  }

  String? _phDe(CongelacionGestion c) =>
      c.clientePagadoHasta ?? _phPorCliente[c.clienteId];

  Future<void> _aprobar(CongelacionGestion c) async {
    if (!AuthService().isOwner) {
      _snack('Solo el dueño puede aprobar congelaciones.');
      return;
    }
    // (1.39 corr G9-06, dentro del nº36) candado ANTES
    // del diálogo: el doble toque ya no apila dos
    // diálogos de la misma solicitud.
    if (!_tomarActuando(c.id)) return;
    try {
      final rango = await showDialog<({DateTime desde, DateTime hasta})>(
        context: context,
        builder: (ctx) => _DialogoAprobarCongelacion(congelacion: c),
      );
      if (rango == null || !mounted) return;
      await _resolver(c,
          aprobar: true, desde: rango.desde, hasta: rango.hasta);
    } finally {
      _soltarActuando(c.id);
    }
  }

  Future<void> _rechazar(CongelacionGestion c) async {
    if (!AuthService().isOwner) {
      _snack('Solo el dueño puede rechazar congelaciones.');
      return;
    }
    if (!_tomarActuando(c.id)) return;
    try {
      final motivo = await showDialog<String>(
        context: context,
        builder: (ctx) => const _DialogoRechazarCongelacion(),
      );
      if (motivo == null || !mounted) return;
      await _resolver(c,
          aprobar: false,
          motivoResolucion: motivo.isEmpty ? null : motivo);
    } finally {
      _soltarActuando(c.id);
    }
  }

  Future<void> _resolver(
    CongelacionGestion c, {
    required bool aprobar,
    DateTime? desde,
    DateTime? hasta,
    String? motivoResolucion,
    bool forzarExcepcion = false,
  }) async {
    // El candado lo tomaron _aprobar/_rechazar ANTES del
    // diálogo y lo sueltan en su finally (también cubre
    // esta recursión de la excepción del dueño).
    try {
      final res = await CongelacionesService.instance.resolver(
        id: c.id,
        aprobar: aprobar,
        desde: desde,
        hasta: hasta,
        motivoResolucion: motivoResolucion,
        forzarExcepcion: forzarExcepcion,
      );
      if (!mounted) return;
      if (res['ok'] == true) {
        if (res['ya_resuelta'] == true) {
          final estadoReal = '${res['estado'] ?? ''}';
          _snack('Esta solicitud ya estaba resuelta '
              '(${estadoReal == 'aprobada' ? 'aprobada' : 'rechazada'}) '
              'en otro dispositivo.');
        } else if (aprobar) {
          final dias = res['dias_a_extender'];
          final nota = res['excepcion_dueno'] == true
              ? ' (excepción del dueño)'
              : '';
          final fin = _fmtIso('${res['hasta'] ?? ''}');
          _snack(
              dias != null
                  ? 'Congelación aprobada$nota: se devolverán $dias días '
                      'al terminar (hasta el $fin). Los días se aplican '
                      'solos al sincronizar.'
                  : 'Congelación aprobada$nota.',
              significado: SignificadoChip.exito);
        } else {
          _snack('Solicitud rechazada.',
              significado: SignificadoChip.exito);
        }
        await _cargar();
      } else {
        final rotas = (res['reglas_rotas'] as List?)
                ?.map((e) => '$e')
                .toList() ??
            const <String>[];
        if (aprobar && rotas.isNotEmpty && !forzarExcepcion) {
          final confirma = await showDialog<bool>(
            context: context,
            builder: (ctx) => _DialogoExcepcion(reglasRotas: rotas),
          );
          if (confirma == true && mounted) {
            await _resolver(c,
                aprobar: true,
                desde: desde,
                hasta: hasta,
                forzarExcepcion: true);
          }
        } else {
          // P-01: el error del servidor no se pinta crudo;
          // el detalle queda en bitácora y a pantalla va
          // la rama amable única de la capa de servicio.
          AppLog.error('congelaciones', 'resolver_rechazado_servidor',
              d: '${res['error'] ?? ''}');
          _snack(mensajeResolverCongelacionFallido(res['error']),
              significado: SignificadoChip.error);
        }
      }
    } catch (e) {
      AppLog.error('congelaciones', 'resolver_fallo', d: '$e');
      _snack('No se pudo resolver: ${mensajeErrorAmable(e)}',
          significado: SignificadoChip.error);
    }
  }

  Future<void> _cerrar(CongelacionGestion c) async {
    // (1.36 H-B4 136-875) la misma guarda de dueño de
    // _aprobar/_rechazar, ANTES del diálogo y del servicio.
    if (!AuthService().isOwner) {
      _snack('Solo el dueño puede cerrar congelaciones.');
      return;
    }
    // (1.39 corr G9-06, dentro del nº36) candado antes
    // del diálogo, como en aprobar/rechazar.
    if (!_tomarActuando(c.id)) return;
    try {
    final nombre = AuthService().displayName;
    final confirma = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Cerrar la congelación ahora',
        iconoTitulo: Icons.ac_unit_rounded,
        contenido: Text(
          // P-GES-46: prohibido afirmar «terminó ayer» cuando
          // no es el caso: la frase sale de la fecha real.
          'La congelación de ${c.clienteNombre ?? 'el cliente'} '
          '${congelacionTerminoAyer(c.hastaEfectivo ?? c.hasta) ? 'terminó ayer: los días congelados hasta ayer se le devuelven ' : 'se cierra ahora con los datos reales de su rango: los días que correspondan se le devuelven '}'
          'al sincronizar y desde hoy su mensualidad corre '
          'normal. Si aún no había empezado, se cancela con 0 '
          'días. Queda registrado que la cerraste tú.',
        ),
        acciones: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Volver'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cerrar ahora'),
          ),
        ],
      ),
    );
    if (confirma != true || !mounted) return;
    try {
      final res = await CongelacionesService.instance
          .cerrar(id: c.id, cerradoPorNombre: nombre);
      if (!mounted) return;
      if (res['ok'] == true) {
        _snack(res['ya_cerrada'] == true
            ? 'La congelación ya estaba cerrada.'
            : 'Congelación cerrada.');
        // P-GES-46: la recarga tras cerrar va en su PROPIO try:
        // un fallo de recarga no se anuncia como fallo de cierre.
        try {
          await _cargar();
        } catch (e) {
          AppLog.error('congelaciones', 'recarga_tras_cerrar_fallo',
              d: '$e');
          if (mounted) {
            _snack('Cerrada, pero no se pudo recargar la lista.');
          }
        }
      } else {
        // P-01: igual que en _resolver — detalle a la
        // bitácora, rama amable única a pantalla.
        AppLog.error('congelaciones', 'cerrar_rechazado_servidor',
            d: '${res['error'] ?? ''}');
        _snack(mensajeCerrarCongelacionFallido(res['error']),
            significado: SignificadoChip.error);
      }
    } catch (e) {
      AppLog.error('congelaciones', 'cerrar_fallo', d: '$e');
      _snack('No se pudo cerrar: ${mensajeErrorAmable(e)}',
          significado: SignificadoChip.error);
    }
    } finally {
      _soltarActuando(c.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Defensa en profundidad (P2#9): aunque un entrenador
    // llegara por el buscador, la bandeja es solo del dueño.
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Congelaciones'),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Las solicitudes de congelación solo las ve el '
              'dueño: el motivo puede traer datos de salud del '
              'cliente.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }
    final hoy = ahoraHabana();
    // (1.39 corr G9-01 / nº35) partición por VIGENCIA
    // REAL: una aprobada materializada, cerrada o con el
    // fin efectivo pasado va a Historial (sin «Cerrar
    // ahora»); «Aprobadas» solo guarda las cerrables.
    final partida = partirCongelacionesBandeja(_lista, hoy);
    final pendientes = partida.pendientes;
    final aprobadas = partida.aprobadas;
    final historial = partida.historial;
    // 1.49 (A6c-09): la lista de constructores se arma una
    // vez por build (son cierres baratos; el widget de cada
    // fila solo nace cuando el ListView.builder lo pide).
    final items =
        _itemsCongelaciones(pendientes, aprobadas, historial, hoy);
    return Scaffold(
      appBar: appBarIron( 'Congelaciones'),
      // 1.50 (A6c-36): el esqueleto solo tapa en la PRIMERA
      // carga (sin lista que enseñar), patrón de
      // congelados.dart — un refresco con datos pintados ya
      // no desmonta la bandeja entera.
      body: _cargando && _lista.isEmpty
          // 1.35 (UI-09): esqueleto con la forma de la
          // pantalla, no spinner en pantalla vacía.
          ? const SkeletonLista(items: 4)
          : RefrescoIron(
              onRefresh: _cargar,
              // 1.49 (A6c-09): ListView.builder con
              // constructores diferidos — antes TODAS las
              // tarjetas (pendientes + aprobadas + un
              // historial que crece sin cota) se construían
              // en cada build aunque no se vieran. El orden,
              // el contenido y el padding son los de siempre;
              // solo se construye lo que entra en pantalla.
              child: ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: items.length,
                itemBuilder: (context, i) => items[i](context),
              ),
            ),
    );
  }

  /// 1.49 (A6c-09): los ítems de la bandeja como
  /// constructores diferidos, en el orden y con el contenido
  /// que antes salían de los children del ListView (tarjeta
  /// sin conexión, vacío, secciones y sus filas).
  List<Widget Function(BuildContext)> _itemsCongelaciones(
    List<CongelacionGestion> pendientes,
    List<CongelacionGestion> aprobadas,
    List<CongelacionGestion> historial,
    DateTime hoy,
  ) {
    return [
      // (1.39 corr G9-05 / nº53) estados EXCLUYENTES: si no
      // hay NADA local que mostrar, la tarjeta «se muestra
      // lo último sincronizado» es falsa — el vacío de abajo
      // ya dice «No hay copia local». La tarjeta solo sale
      // cuando hay lista (lo último sincronizado) que enseñar.
      if (_errorRemoto != null &&
          !(_lista.isEmpty && _sinDatosLocales))
        (_) => Card(
              child: ListTile(
                leading: const Icon(Icons.cloud_off_rounded),
                title: const Text(
                    'Sin conexión con el servidor: se muestra '
                    'lo último sincronizado.'),
                // P-01: _errorRemoto ya llega SANEADO de
                // listarRemoto()/parsearRespuestaListar (rama
                // amable o mensajeErrorAmable), nunca la
                // excepción ni el código crudos.
                subtitle: Text(_errorRemoto!),
              ),
            ),
      if (_lista.isEmpty)
        // (1.36 H-B4 136-876) vacío de la casa. 136-874: sin
        // datos LOCALES y sin remoto, el vacío no afirma «no
        // hay solicitudes»: dice que no se sabe.
        (_) => EstadoVacio(
              icono: Icons.ac_unit_rounded,
              titulo: _sinDatosLocales && _errorRemoto != null
                  ? 'Sin datos en este teléfono'
                  : 'Sin solicitudes',
              subtitulo: _sinDatosLocales && _errorRemoto != null
                  ? 'No hay copia local y el servidor no '
                      'respondió. Recarga cuando haya conexión.'
                  : 'Cuando un cliente pida congelar su '
                      'mensualidad desde su app, aparecerá aquí.',
              textoAccion: 'Recargar',
              onAccion: _cargar,
            ),
      if (pendientes.isNotEmpty) ...[
        (_) => _tituloSeccion('Pendientes (${pendientes.length})'),
        for (final c in pendientes)
          (_) => _TarjetaCongelacion(
                congelacion: c,
                hoy: hoy,
                phActual: _phDe(c),
                actuando: _actuandoIds.contains(c.id),
                onAprobar: () => _aprobar(c),
                onRechazar: () => _rechazar(c),
                onCerrar: null,
              ),
      ],
      if (aprobadas.isNotEmpty) ...[
        (_) => _tituloSeccion('Aprobadas (${aprobadas.length})'),
        for (final c in aprobadas)
          (_) => _TarjetaCongelacion(
                congelacion: c,
                hoy: hoy,
                phActual: _phDe(c),
                actuando: _actuandoIds.contains(c.id),
                onAprobar: null,
                onRechazar: null,
                onCerrar: () => _cerrar(c),
              ),
      ],
      if (historial.isNotEmpty) ...[
        (_) => _tituloSeccion('Historial'),
        // F3B-47: el historial usa la plantilla compartida
        // FilaCongelacion de 64 dp (ver _filaHistorialCongelacion).
        for (final c in historial)
          (ctx) => _filaHistorialCongelacion(ctx, c, hoy),
      ],
    ];
  }

  /// F3B-47: una fila del historial en la plantilla
  /// compartida, con el rango anunciado y su conteo de
  /// días (el anuncio sale del rango EFECTIVO, como en la
  /// tarjeta de decisión: G9-07).
  Widget _filaHistorialCongelacion(
      BuildContext context, CongelacionGestion c, DateTime hoy) {
    final ini = c.inicioAnunciado;
    final fin = c.finAnunciado;
    final dias =
        (ini != null && fin != null) ? diasRangoCongelacion(ini, fin) : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: FilaCongelacion(
        nombre: c.clienteNombre ?? 'Cliente ${c.clienteId}',
        subtitulo: 'Estado: ${c.etiquetaEstado(hoy)}'
            ' · ${_fmtF(ini)} → ${_fmtF(fin)}'
            '${dias != null ? ' · $dias días' : ''}',
        onTap: () => Navigator.push(
          context,
          RutaIron(builder: (_) => FichaScreen(clienteId: c.clienteId)),
        ),
      ),
    );
  }

  Widget _tituloSeccion(String texto) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
        child: Text(texto, style: AppTexto.subtitulo),
      );
}

class _TarjetaCongelacion extends StatelessWidget {
  final CongelacionGestion congelacion;
  final DateTime hoy;
  final String? phActual;
  final bool actuando;
  final VoidCallback? onAprobar;
  final VoidCallback? onRechazar;
  final VoidCallback? onCerrar;

  const _TarjetaCongelacion({
    required this.congelacion,
    required this.hoy,
    required this.phActual,
    required this.actuando,
    required this.onAprobar,
    required this.onRechazar,
    required this.onCerrar,
  });

  @override
  Widget build(BuildContext context) {
    final c = congelacion;
    // (1.39 corr G9-07 / nº102) el anuncio sale del rango
    // EFECTIVO en las aprobadas: una pausa pedida de 20
    // días y cerrada a los 4 anuncia 4 días y sus fechas
    // reales, no el rango original completo.
    final iniAn = c.inicioAnunciado;
    final finAn = c.finAnunciado;
    final dias = (iniAn != null && finAn != null)
        ? diasRangoCongelacion(iniAn, finAn)
        : null;
    final hace = _haceCuando(c.creadoEn);
    // (1.36 H-B4 136-876) Tarjeta y tokens de la casa.
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Tarjeta(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.ac_unit_rounded, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    c.clienteNombre ?? 'Cliente ${c.clienteId}',
                    style: AppTexto.titulo,
                  ),
                ),
                if (dias != null)
                  ChipEstado.semantico(
                    // F2F-24 (114-09): singular correcto.
                    texto: dias == 1 ? '1 día' : '$dias días',
                    significado: SignificadoChip.neutral,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${_fmtF(iniAn)} → ${_fmtF(finAn)}'
              '${phActual != null ? ' · Vence actualmente: ${_fmtIso(phActual)}' : ''}'
              '${hace.isNotEmpty ? ' · Pedida $hace' : ''}',
              style: AppTexto.secundario,
            ),
            const SizedBox(height: 2),
            Text(
              'Estado: ${c.etiquetaEstado(hoy)}'
              '${c.excepcionDueno ? ' · Excepción del dueño' : ''}'
              '${c.materializada ? ' · +${c.diasMaterializados} días aplicados' : ''}',
              style: AppTexto.secundario,
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColores.alerta.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(AppRadio.sm),
                border: Border.all(
                    color: AppColores.alerta.withValues(alpha: 0.45)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    etiquetaCategoriaCongelacion(c.motivoCategoria),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  // El motivo ÍNTEGRO, antes de decidir (M2).
                  Text(c.motivo),
                ],
              ),
            ),
            if (c.estado == 'rechazada' &&
                (c.motivoResolucion ?? '').isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('Motivo del rechazo: ${c.motivoResolucion}'),
            ],
            if (c.cerradoPorNombre != null) ...[
              const SizedBox(height: 6),
              Text('Cerrada por ${c.cerradoPorNombre} '
                  'el ${_fmtIso(c.cerradoEn)}'),
            ],
            if (onAprobar != null || onCerrar != null) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (actuando)
                    const Padding(
                      padding: EdgeInsets.only(right: 12),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  if (onRechazar != null)
                    TextButton(
                      onPressed: actuando ? null : onRechazar,
                      child: const Text('Rechazar'),
                    ),
                  if (onAprobar != null)
                    FilledButton(
                      onPressed: actuando ? null : onAprobar,
                      child: const Text('Aprobar'),
                    ),
                  if (onCerrar != null)
                    FilledButton.tonal(
                      // 1.37 (HOME-D2): tonal de verdad.
                      style: AppTema.estiloBotonTonal(context),
                      onPressed: actuando ? null : onCerrar,
                      child: const Text('Cerrar ahora'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DialogoAprobarCongelacion extends StatefulWidget {
  final CongelacionGestion congelacion;
  const _DialogoAprobarCongelacion({required this.congelacion});
  @override
  State<_DialogoAprobarCongelacion> createState() =>
      _DialogoAprobarCongelacionState();
}

class _DialogoAprobarCongelacionState
    extends State<_DialogoAprobarCongelacion> {
  late DateTime _desde;
  late DateTime _hasta;

  @override
  void initState() {
    super.initState();
    final hoy = ahoraHabana();
    _desde = widget.congelacion.desde ?? hoy;
    _hasta = widget.congelacion.hasta ??
        hoy.add(const Duration(days: 6));
  }

  Future<void> _elegir(bool esDesde) async {
    final actual = esDesde ? _desde : _hasta;
    final f = await showDatePicker(
      context: context,
      initialDate: actual,
      firstDate: DateTime(actual.year - 1),
      lastDate: DateTime(actual.year + 1, 12, 31),
    );
    if (f == null) return;
    setState(() {
      if (esDesde) {
        _desde = f;
      } else {
        _hasta = f;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final valida = !_hasta.isBefore(_desde);
    final dias = valida ? diasRangoCongelacion(_desde, _hasta) : 0;
    final fuera = dias < 7 || dias > 30;
    return DialogoApp(
      titulo: 'Aprobar congelación',
      iconoTitulo: Icons.ac_unit_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Confirma o ajusta las fechas de la congelación de '
            '${widget.congelacion.clienteNombre ?? 'el cliente'}. '
            'Al terminar, su mensualidad se extiende sola por '
            'los días congelados.',
          ),
          const SizedBox(height: 12),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Desde'),
            trailing: TextButton(
              onPressed: () => _elegir(true),
              child: Text(_fmtF(_desde)),
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Hasta'),
            trailing: TextButton(
              onPressed: () => _elegir(false),
              child: Text(_fmtF(_hasta)),
            ),
          ),
          Text(
            valida ? '$dias días de congelación' : 'Rango inválido',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              // F2F-24 (114-16): token de error de la casa, no
              // Colors.red duro (~3,7:1 sobre claro).
              color: fuera ? AppColores.errorTexto(context) : null,
            ),
          ),
          if (fuera && valida)
            Text(
              'Fuera de las reglas (7–30 días): al aprobar, el '
              'servidor lo señalará y podrás confirmarlo como '
              'excepción del dueño.',
              style: TextStyle(color: AppColores.errorTexto(context)),
            ),
        ],
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: valida
              ? () => Navigator.pop(
                  context, (desde: _desde, hasta: _hasta))
              : null,
          child: const Text('Aprobar'),
        ),
      ],
    );
  }
}

class _DialogoRechazarCongelacion extends StatefulWidget {
  const _DialogoRechazarCongelacion();
  @override
  State<_DialogoRechazarCongelacion> createState() =>
      _DialogoRechazarCongelacionState();
}

class _DialogoRechazarCongelacionState
    extends State<_DialogoRechazarCongelacion> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Rechazar la solicitud',
      iconoTitulo: Icons.ac_unit_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'El cliente verá «Rechazada» y este motivo si lo '
            'escribes (opcional). Podrá pedir de nuevo dentro '
            'de 7 días.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ctrl,
            maxLines: 3,
            // (1.36 H-B4 136-877) tope con contador.
            maxLength: 200,
            // 1.49 (A6c-22): sin onChanged con setState por
            // tecla — no pintaba nada: la vista previa de
            // abajo ya escucha el controlador
            // (ValueListenableBuilder) y el resto del
            // dialogo no depende del texto.
            decoration: const InputDecoration(
              labelText: 'Motivo (opcional)',
              border: OutlineInputBorder(),
            ),
          ),
          // (1.36 H-B4 136-877) así lo leerá el cliente.
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _ctrl,
            builder: (_, v, __) => Text(
              v.text.trim().isEmpty
                  ? 'El cliente verá: «Rechazada» (sin motivo).'
                  : 'El cliente verá: «Rechazada — ${v.text.trim()}»',
              style: AppTexto.secundario,
            ),
          ),
        ],
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, _ctrl.text.trim()),
          child: const Text('Rechazar'),
        ),
      ],
    );
  }
}

class _DialogoExcepcion extends StatelessWidget {
  final List<String> reglasRotas;
  const _DialogoExcepcion({required this.reglasRotas});

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Fuera de reglas',
      iconoTitulo: Icons.warning_amber_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Este rango rompe las reglas de la casa:'),
          const SizedBox(height: 8),
          for (final r in reglasRotas) Text('• $r'),
          const SizedBox(height: 8),
          const Text(
            'Como dueño puedes aprobarlo como EXCEPCIÓN: queda '
            'registrado en la solicitud y los días cuentan en '
            'el cupo del cliente igual que una normal.',
          ),
        ],
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Aprobar como excepción'),
        ),
      ],
    );
  }
}
