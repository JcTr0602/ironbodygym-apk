/// Centro de Sincronización (1.32, O2F2S — M2/M3 del
/// diseño de detalle de sync, plano G-75..G-79).
///
/// La pantalla que por fin responde «¿sincronizó de
/// verdad?» con la foto del DIARIO de corridas (M1):
/// estado en vivo, avisos de la vigilancia (M4), cobertura
/// por tabla («en el teléfono: X», con el «total
/// publicado» del servidor SOLO cuando existe y etiquetado
/// como tal) e historial de corridas con su detalle.
///
/// Offline-first estricto: todo pinta desde local (diario,
/// metas, espejos) sin ninguna RPC con await antes de
/// pintar; la única red que toca esta pantalla es el botón
/// «Sincronizar ahora», que es la acción misma.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../auth.dart';
import '../diario_sync.dart';
import '../errores_sync.dart';
import '../sync.dart';
import '../tiempo.dart';
import '../vigilancia_sync.dart';
import 'admin_secciones.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'cola.dart';
import 'salud_sync_screen.dart';
import 'skeleton.dart';

/// Tipos de corrida en lenguaje llano.
String etiquetaTipoCorrida(String tipo) => switch (tipo) {
      TipoCorrida.completa => 'Sincronización completa',
      TipoCorrida.soloPush => 'Solo subida',
      TipoCorrida.soloPull => 'Solo bajada',
      TipoCorrida.bajadaCompleta => 'Bajada completa',
      TipoCorrida.scope => 'Sincronización parcial',
      _ => tipo,
    };

String etiquetaOrigenCorrida(String origen) => switch (origen) {
      OrigenCorrida.manual => 'manual',
      OrigenCorrida.automatica => 'automática',
      OrigenCorrida.instalacion => 'instalación',
      OrigenCorrida.trasPush => 'tras la subida',
      _ => origen,
    };

String etiquetaEstadoCorrida(String estado) => switch (estado) {
      EstadoCorrida.completa => 'Completa',
      EstadoCorrida.parcial => 'Parcial',
      EstadoCorrida.fallida => 'Falló',
      EstadoCorrida.cortada => 'Cortada',
      EstadoCorrida.enCurso => 'En curso',
      _ => estado,
    };

Color colorEstadoCorrida(String estado, BuildContext context) =>
    switch (estado) {
      EstadoCorrida.completa => AppColores.exito,
      EstadoCorrida.parcial => AppColores.alerta,
      EstadoCorrida.fallida || EstadoCorrida.cortada => AppColores.error,
      _ => AppColores.info,
    };

/// HH:mm del dd/MM en hora de La Habana (epoch en segundos).
String horaCorridaHabana(int epochSeg) {
  final h = aHabana(DateTime.fromMillisecondsSinceEpoch(epochSeg * 1000));
  String p(int n) => n.toString().padLeft(2, '0');
  return '${p(h.hour)}:${p(h.minute)} del ${p(h.day)}/${p(h.month)}';
}

String duracionCorrida(int? ms) {
  if (ms == null) return '—';
  if (ms < 1000) return '$ms ms';
  final s = ms ~/ 1000;
  if (s < 60) return '$s s';
  return '${s ~/ 60} min ${p2(s % 60)} s';
}

String p2(int n) => n.toString().padLeft(2, '0');

class CentroSyncScreen extends StatefulWidget {
  const CentroSyncScreen({super.key});

  @override
  State<CentroSyncScreen> createState() => _CentroSyncScreenState();
}

/// 1.39 (G15-07, pata de puertas): las puertas de
/// herramientas del Centro que un no-dueño puede ver.
/// «Salud» y «Taller del espejo» son pantallas solo del
/// dueño (ellas mismas se autoprotegen con «Solo el
/// dueño»): enseñarlas a un entrenador era crear puertas
/// muertas. PURA.
List<String> puertasHerramientasSync({required bool esDueno}) => [
      if (esDueno) 'Salud',
      if (esDueno) 'Taller del espejo',
      'Bajada completa',
      'Cola',
    ];

class _CentroSyncScreenState extends State<CentroSyncScreen> {
  bool _cargando = true;
  // 1.39 (G15-07): rol de la sesión para las puertas.
  bool _esDueno = false;
  // 1.36 H-C2 (136-894): una corrida manual en curso —
  // el botón se apaga mientras corre.
  bool _sincronizando = false;
  List<CorridaSync> _corridas = [];
  List<AvisoSync> _avisos = [];
  // SYNC-12 (1.35): null por tabla = «sin leer», no 0.
  Map<String, int?> _locales = {};
  // Yunque 4 (L4-1): lecturas de _cargar que fallaron;
  // >0 obliga a declarar la foto parcial (ver _cargar).
  int _lecturasFallidas = 0;
  // 1.50 (B7-06): los NOMBRES de las fuentes que fallaron
  // — el diagnóstico no se queda en un contador: el fallo
  // de sync se nombra por fuente (la vara de Jc).
  List<String> _fuentesFallidas = [];
  Map<String, int?>? _publicados;
  List<String> _tablasRol = [];

  // P-GES-13 (1.48): carga single-flight con generación y
  // último dato bueno POR FUENTE: una recarga que falla en
  // una fuente conserva su foto anterior (con su hora en
  // _horaFoto) y lo declara en la sección «Necesita
  // atención», en vez de sustituirla por un vacío.
  Future<void>? _cargaEnVuelo;
  int _generacionCarga = 0;
  DateTime? _horaFoto;

  @override
  void initState() {
    super.initState();
    _cargar();
    // A8 se alimenta de la meta que verificarReloj escribe:
    // se refresca tras pintar y los avisos se re-evalúan.
    // 1.49 (A1-02·d): la re-evaluación espera a que la carga
    // inicial TERMINE (single-flight: await _cargar() no
    // dispara otra). Antes corría concurrente con ella: la
    // vigilancia se evaluaba dos veces a la vez y el bloque
    // independiente podía pisar _avisos con una foto anterior
    // a la del reloj, o al revés, según quién acabara último.
    unawaited(() async {
      try {
        await _cargar();
        await SyncEngine.instance.verificarReloj();
        final nuevos = await evaluarVigilanciaSync();
        if (mounted) setState(() => _avisos = nuevos);
      } catch (_) {}
    }());
  }

  Future<void> _cargar() {
    // Single-flight: las llamadas concurrentes (initState,
    // pull-to-refresh, reintentos) comparten UNA carga.
    return _cargaEnVuelo ??= _cargarInterno().whenComplete(() {
      _cargaEnVuelo = null;
    });
  }

  Future<void> _cargarInterno() async {
    final generacion = ++_generacionCarga;
    // 1.50 (A1-12·d): isAdmin va protegido como isOwner —
    // un getter de auth que lanza (arranque sin Supabase,
    // tests aislados: el caso que _esAdminSeguro documenta
    // en el motor) no puede tumbar la carga entera.
    var esAdmin = false;
    try {
      esAdmin = AuthService().isAdmin;
    } catch (_) {
      esAdmin = false;
    }
    try {
      _esDueno = AuthService().isOwner;
    } catch (_) {
      _esDueno = false;
    }
    final tablas = SyncEngine.tablasEspejoActivasParaRol(esAdmin);
    var corridas = <CorridaSync>[];
    var locales = <String, int?>{};
    Map<String, int?>? publicados;
    var avisos = <AvisoSync>[];
    // Yunque 4 (L4-1, espejo de R4-M3-1 de Reparar): una
    // lectura fallida NO es un vacío — se cuenta y la
    // pantalla lo declara en vez de afirmar «no hay
    // corridas» o «0 en el teléfono» sobre un fallo de BD.
    var fallidas = 0;
    // 1.50 (B7-06): cada catch nombra su fuente.
    var fuentesFallidas = <String>[];
    // P-GES-13: por fuente — si la lectura falla, se
    // conserva el último dato bueno de ESA fuente.
    // 1.49 (A1-02·d): las cuatro fuentes son independientes:
    // se lanzan a la vez y se espera cada una (antes iban en
    // serie y la pantalla tardaba la suma de las cuatro).
    // Cada una conserva su try/catch y su último dato bueno.
    Future<List<CorridaSync>> leerCorridas() async {
      try {
        return await DiarioSync.instance.historial(limite: 30);
      } catch (_) {
        fallidas++;
        fuentesFallidas.add('el historial de corridas');
        return _corridas;
      }
    }

    Future<Map<String, int?>> leerLocales() async {
      try {
        return await DiarioSync.instance.conteosLocales(tablas);
      } catch (_) {
        fallidas++;
        fuentesFallidas.add('los conteos del teléfono');
        return _locales;
      }
    }

    Future<Map<String, int?>?> leerPublicados() async {
      try {
        return await DiarioSync.instance.conteosPublicados();
      } catch (_) {
        fallidas++;
        fuentesFallidas.add('los totales del servidor');
        return _publicados;
      }
    }

    Future<List<AvisoSync>> leerAvisos() async {
      try {
        return await evaluarVigilanciaSync();
      } catch (_) {
        fallidas++;
        fuentesFallidas.add('los avisos');
        return _avisos;
      }
    }

    final fCorridas = leerCorridas();
    final fLocales = leerLocales();
    final fPublicados = leerPublicados();
    final fAvisos = leerAvisos();
    corridas = await fCorridas;
    locales = await fLocales;
    publicados = await fPublicados;
    avisos = await fAvisos;
    if (!mounted || generacion != _generacionCarga) return;
    setState(() {
      _corridas = corridas;
      _locales = locales;
      _publicados = publicados;
      _avisos = avisos;
      _tablasRol = tablas;
      _lecturasFallidas = fallidas;
      _fuentesFallidas = fuentesFallidas;
      // 1.50 (A1-13·d): la hora de la foto solo avanza si
      // la foto es NUEVA y completa — con lecturas fallidas
      // las fuentes conservadas son la foto anterior y su
      // hora es la que debe seguir diciendo el texto (el
      // dueño no puede fiarse de conteos viejos creyéndolos
      // de ahora).
      if (fallidas == 0) _horaFoto = ahoraHabana();
      _cargando = false;
    });
  }

  /// P-GES-13 (1.48): sección «Necesita atención» — el
  /// fallo PRIMERO, nombrado por fuente, con su acción
  /// según el rol (el dueño va a Salud/Reparar; el
  /// entrenador, a su Cola). La foto conserva su hora.
  Widget _seccionNecesitaAtencion() {
    final primero = _avisos.isEmpty ? null : _avisos.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Necesita atención', style: AppTexto.subtitulo),
        const SizedBox(height: 8),
        if (_lecturasFallidas > 0)
          // 1.50 (A1-08·d): la advertencia completa vive
          // UNA sola vez, arriba (antes de los botones);
          // aquí queda solo su acción — el único
          // «Reintentar» de lecturas parciales de la
          // pantalla (antes la tarjeta se repetía entera
          // en las dos secciones, con dos botones).
          Tarjeta(
            padding: const EdgeInsets.all(AppEspacio.md),
            // 1.50 (B7-12): columna texto → acción (el Row
            // estrangulaba el texto contra el botón a 360 dp).
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.error_outline_rounded,
                        color: AppColores.errorTexto(context)),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Lecturas parciales en el diario de '
                        'sincronización (detalle arriba).',
                        style: AppTexto.cuerpo,
                      ),
                    ),
                  ],
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: _cargar,
                    style:
                        TextButton.styleFrom(minimumSize: const Size(0, 48)),
                    child: const Text('Reintentar'),
                  ),
                ),
              ],
            ),
          ),
        if (primero != null)
          Tarjeta(
            padding: const EdgeInsets.all(AppEspacio.md),
            // 1.50 (B7-12): columna texto → acción.
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.warning_amber_rounded,
                        color: AppColores.alerta),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${primero.titulo}: ${primero.detalle}',
                        style: AppTexto.cuerpo,
                      ),
                    ),
                  ],
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => _abrirDestinoAviso(primero),
                    style:
                        TextButton.styleFrom(minimumSize: const Size(0, 48)),
                    child: Text(_esDueno ? 'Revisar' : 'Ver mi cola'),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _avisoLecturasFallidas() {
    // (1.36 H-B4 136-896) la misma severidad que Reparar da
    // a una lectura fallida: error, con reintento.
    // UI136-14: la tarjeta de la casa, no Card crudo.
    // 1.40 (ADJ-SISG-04): el patrón único de fallo parcial —
    // la tarjeta de la casa con BORDE de error y el
    // «Reintentar» a 48 dp (el tema deja TextButton en 44).
    return Tarjeta(
      padding: const EdgeInsets.all(AppEspacio.md),
      colorBorde: AppColores.error,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded,
              color: AppColores.errorTexto(context)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'No se pudo leer el diario completo: lo que '
              'falta puede existir. Las cifras de abajo '
              'son parciales.'
              // 1.50 (B7-06): la fuente fallida se NOMBRA.
              '${_fuentesFallidas.isEmpty ? '' : ' Falló: '
                  '${_fuentesFallidas.join(', ')}.'}'
              // 1.50 (B7-01): si la PRIMERA lectura falló no
              // hay foto buena que conservar y se dice tal
              // cual — antes la hora pintada era la del
              // fracaso (frescura falsa); desde A1-13·d la
              // hora solo avanza con foto completa, y aquí
              // el nulo se nombra en vez de callarse.
              '${_horaFoto == null ? ' Todavía no hay una foto '
                  'buena: la primera lectura falló.' : ' Se conserva la '
                  'última foto buena de las '
                  '${p2(_horaFoto!.hour)}:${p2(_horaFoto!.minute)}.'}',
              style: AppTexto.cuerpo,
            ),
          ),
        ],
      ),
    );
  }

  /// 1.35 (SP-10): «Sincronizar ahora» significa lo mismo
  /// aquí que en la Cola: forzado de verdad (cancela el
  /// backoff de reintentos) y, al volver, el resumen del
  /// desenlace de ESTA corrida. Antes este botón corría
  /// sin forzar y en silencio: el mismo gesto producía
  /// dos resultados distintos según la pantalla desde la
  /// que se tocara.
  void _sincronizarAhora() {
    // 136-894: guarda síncrona — un segundo toque
    // mientras corre no lanza otra corrida.
    if (_sincronizando) return;
    setState(() => _sincronizando = true);
    unawaited(() async {
      SyncResultado? res;
      try {
        res = await SyncEngine.instance.run(forzar: true);
      } catch (_) {
        res = null;
      }
      if (!mounted) return;
      // 1.50 (A1-12·d): la recarga va en try/finally — si
      // _cargar() lanzara, el reseteo de _sincronizando
      // corre igual (antes quedaba puesto y el botón
      // «Sincronizar ahora» moría hasta reentrar).
      try {
        await _cargar();
      } catch (_) {
      } finally {
        if (mounted) setState(() => _sincronizando = false);
      }
      if (mounted) await _mostrarResumenSync(res);
    }());
  }

  /// El resumen de desenlace, con el mismo veredicto que
  /// enseña la Cola (SyncResultado.resumenCorto y sus
  /// conteos): si el ciclo no corrió, jamás se dice éxito.
  Future<void> _mostrarResumenSync(SyncResultado? res) async {
    if (!mounted) return;
    if (res == null || !res.corrio) {
      final enCurso =
          res != null && res.motivoNoCorrio == SyncMotivoNoCorrio.enCurso;
      await showDialog(
        context: context,
        builder: (ctx) => DialogoApp(
          titulo:
              enCurso ? 'Sincronización en curso' : 'No se pudo sincronizar',
          iconoTitulo: Icons.sync_rounded,
          contenido: Text(
            enCurso
                ? 'Ya hay una sincronización en curso en este '
                    'teléfono. Espera unos segundos y vuelve a '
                    'intentarlo.'
                : res == null
                    ? 'La sincronización no se pudo completar. '
                        'Inténtalo de nuevo.'
                    : 'No hay una sesión activa para sincronizar. '
                        'Entra de nuevo e inténtalo.',
            style: AppTexto.cuerpo.copyWith(height: 1.4),
          ),
          acciones: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Entendido'),
            ),
          ],
        ),
      );
      return;
    }
    final error = res.error;
    await showDialog(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: res.resumenCorto,
        iconoTitulo: error != null && error.isNotEmpty
            ? Icons.error_outline_rounded
            : Icons.sync_rounded,
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _filaResumenSync(Icons.upload_rounded, 'Subidos', '${res.subidos}'),
            const SizedBox(height: 8),
            _filaResumenSync(
                Icons.download_rounded, 'Bajados', '${res.bajados}'),
            if (res.reactivadas > 0) ...[
              const SizedBox(height: 12),
              Text(
                'Se reintentaron ${res.reactivadas} operaciones '
                'que estaban atascadas.',
                style: AppTexto.secundario,
              ),
            ],
            if (error != null && error.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                error,
                style: AppTexto.secundario
                    .copyWith(color: AppColores.errorTexto(context)),
              ),
            ],
            if (res.pendientesRestantes > 0 ||
                res.trabajoFueraCola > 0 ||
                res.conteoIndeterminado) ...[
              const SizedBox(height: 12),
              Text(res.textoPendientes, style: AppTexto.secundario),
            ],
            if (res.subidos == 0 &&
                res.bajados == 0 &&
                res.pendientesRestantes == 0 &&
                res.trabajoFueraCola == 0 &&
                !res.conteoIndeterminado &&
                (error == null || error.isEmpty))
              const Padding(
                padding: EdgeInsets.only(top: AppEspacio.md),
                child: Text(
                  'Todo estaba al día: no había nada nuevo que '
                  'subir ni bajar.',
                  style: AppTexto.secundario,
                ),
              ),
          ],
        ),
        acciones: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Entendido'),
          ),
        ],
      ),
    );
  }

  Widget _filaResumenSync(IconData icono, String etiqueta, String valor) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          children: [
            Icon(icono,
                size: 20,
                color: Theme.of(context).colorScheme.onSurfaceVariant),
            const SizedBox(width: 8),
            Text(etiqueta, style: AppTexto.titulo),
          ],
        ),
        Text(valor, style: AppTexto.titulo),
      ],
    );
  }

  void _ir(Widget pantalla) {
    Navigator.of(context).push(RutaIron(builder: (_) => pantalla));
  }

  /// F2E-14: tocar un aviso abre una ventana con su
  /// explicación y sus detalles (regla de la casa para
  /// avisos/notificaciones) — antes la fila navegaba
  /// directo o no hacía nada, con el detalle fundido en
  /// el subtítulo. Desde la ventana se va al destino,
  /// si el aviso lo trae.
  Future<void> _mostrarAviso(AvisoSync aviso) async {
    final ir = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: aviso.titulo,
        iconoTitulo: aviso.severidad == SeveridadAvisoSync.info
            ? Icons.info_rounded
            : Icons.warning_amber_rounded,
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(aviso.detalle, style: AppTexto.cuerpo),
            if (aviso.tabla != null) ...[
              const SizedBox(height: AppEspacio.sm),
              Text('Tabla: ${aviso.tabla}',
                  style: AppTexto.secundario),
            ],
          ],
        ),
        acciones: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Entendido')),
          if (_destinoReal(aviso.destino))
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Ver dónde se resuelve')),
        ],
      ),
    );
    if (ir == true && mounted) _abrirDestinoAviso(aviso);
  }

  void _abrirDestinoAviso(AvisoSync aviso) {
    switch (aviso.destino) {
      case 'salud':
        _ir(const SaludSyncScreen());
      case 'bajada':
        _ir(const BajadaCompletaScreen());
      case 'cola':
        // (1.36 H-B4 136-895) navegar a la Cola de forma
        // explícita, sin asumir desde dónde se abrió el Centro.
        _ir(const ColaScreen());
      default:
        break;
    }
  }

  /// (1.36 H-B4 136-895) destinos que de verdad navegan.
  bool _destinoReal(String? destino) =>
      destino == 'salud' || destino == 'bajada' || destino == 'cola';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron( 'Centro de sincronización'),
      body: _cargando
          ? const Padding(
              padding: EdgeInsets.all(AppEspacio.lg),
              child: SkeletonCentroSync())
          : RefrescoIron(
              onRefresh: _cargar,
              child: ListView(
                padding: const EdgeInsets.all(AppEspacio.lg),
                children: [
                  _tarjetaEnVivo(),
                  // F2E-13: la advertencia de cifras
                  // parciales va ANTES del botón genérico —
                  // no se actúa sobre datos que aún no se
                  // sabe si son completos.
                  if (_lecturasFallidas > 0) ...[
                    const SizedBox(height: 16),
                    _avisoLecturasFallidas(),
                  ],
                  // (1.36 H-B4 136-896) «Sincronizar ahora»
                  // junto al veredicto, no al final.
                  const SizedBox(height: 12),
                  // 1.50 (B7-10): sin conexión el botón se
                  // apaga Y dice lo mismo que la tarjeta en
                  // vivo («Sin conexión»), no solo se apaga.
                  Builder(builder: (context) {
                    final enLinea =
                        SyncEngine.instance.currentStatus.enLinea;
                    final sinConexion = enLinea == false;
                    return BotonPrimario(
                      texto: _sincronizando
                          ? 'Sincronizando…'
                          : sinConexion
                              ? 'Sin conexión'
                              : 'Sincronizar ahora',
                      icono: Icons.sync_rounded,
                      onPressed: (_sincronizando || sinConexion)
                          ? null
                          : _sincronizarAhora,
                    );
                  }),
                  if (_lecturasFallidas > 0 || _avisos.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    _seccionNecesitaAtencion(),
                  ],
                  // 1.50 (B7-02): la sección «Avisos» solo si
                  // queda algo tras el primero (que ya vive en
                  // «Necesita atención»).
                  if (_avisos.length > 1) ...[
                    const SizedBox(height: 16),
                    _seccionAvisos(),
                  ],
                  const SizedBox(height: 16),
                  // F2E-13: el orden pintado es el
                  // declarado — veredicto → avisos →
                  // historial → detalle técnico → puertas
                  // (antes el detalle técnico precedía al
                  // historial y las herramientas quedaban
                  // tras hasta 30 tarjetas).
                  _seccionHistorial(),
                  const SizedBox(height: 16),
                  _seccionDetalleTecnico(),
                  const SizedBox(height: 16),
                  _seccionPuertas(),
                ],
              ),
            ),
    );
  }

  /// En vivo: la fase del motor (stream) y, si el diario
  /// tiene una corrida abierta, su tabla/página en curso.
  /// 1.34 Campo 2 (P-4): vive en un widget con State propio
  /// (_TarjetaEnVivoSync): el futuro de la corrida en curso
  /// se crea en su State al cambiar la fase/el detalle, no
  /// dentro del builder en cada emisión del motor.
  Widget _tarjetaEnVivo() => const _TarjetaEnVivoSync();

  Widget _seccionAvisos() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Avisos', style: AppTexto.subtitulo),
        const SizedBox(height: 8),
        // 1.50 (B7-02): un fallo = una tarjeta — el primer
        // aviso ya se pinta en «Necesita atención» (arriba,
        // antes del botón, F2E-13); aquí van los demás, no
        // el primero otra vez con otra redacción.
        ..._avisos.skip(1).map((a) {
          final color = switch (a.severidad) {
            SeveridadAvisoSync.alta => AppColores.error,
            SeveridadAvisoSync.media => AppColores.alerta,
            SeveridadAvisoSync.info => AppColores.info,
          };
          return Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.sm),
              child: Tarjeta(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    leading: Icon(
                      a.severidad == SeveridadAvisoSync.info
                          ? Icons.info_rounded
                          : a.severidad == SeveridadAvisoSync.alta
                              ? Icons.error_rounded
                              : Icons.warning_amber_rounded,
                      color: color,
                    ),
                    title: Text(a.titulo),
                    subtitle: Text(a.detalle),
                    // F2E-14: TODA fila de aviso es tocable
                    // y abre su ventana de detalle (la
                    // navegación, si la hay, va dentro).
                    trailing:
                        const Icon(Icons.chevron_right_rounded),
                    onTap: () => _mostrarAviso(a),
                  )));
        }),
      ],
    );
  }

  /// SYNC-12 (1.35): el texto de una fila de cobertura con
  /// los neutros del triestado — un conteo local que no se
  /// pudo leer se declara «sin leer» (nunca un 0 inventado)
  /// y un total publicado ausente deja la fila sin
  /// denominador (nunca «X de 0»).
  String _textoCobertura(String t) {
    final local = _locales[t];
    if (local == null) return 'sin leer';
    final pub = _publicados == null
        ? null
        : (_publicados![t] ?? _publicados!['sync_$t']);
    if (pub != null) return '$local de $pub (total publicado)';
    return '$local en el teléfono';
  }

  /// Cobertura: «en el teléfono: X» por tabla del rol; el
  /// denominador SOLO si el servidor publica conteos, y
  /// etiquetado «total publicado» (H-5/H-6 de la
  /// adjudicación: jamás un «de Y» inventado).
  ///
  /// 1.35 (UI-19): la cobertura por tabla es el detalle
  /// técnico del Centro: baja a la sección plegable
  /// «Detalle técnico» (cerrada al entrar). El primer
  /// nivel de la pantalla es el veredicto de mostrador,
  /// los avisos y el historial en palabras llanas.
  Widget _seccionDetalleTecnico() {
    return Tarjeta(
      padding: EdgeInsets.zero,
      child: ExpansionTile(
        title: const Text('Detalle técnico', style: AppTexto.subtitulo),
        subtitle: const Text('Conteos por tabla en este teléfono'),
        childrenPadding: const EdgeInsets.fromLTRB(
            AppEspacio.lg, 0, AppEspacio.lg, AppEspacio.lg),
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                // F2E-14: `_publicados == null` también
                // ocurre por FALLO de lectura — no se
                // afirma que el servidor no publica lo que
                // no se pudo leer.
                _publicados == null
                    ? _lecturasFallidas > 0
                        ? 'No se pudieron leer los totales del '
                            'servidor: se muestra solo lo que '
                            'hay en el teléfono.'
                        : 'El servidor aún no publica los totales por '
                            'tabla: se muestra solo lo que hay en el '
                            'teléfono.'
                    : 'El «total publicado» es el conteo que el '
                        'servidor declara por tabla.',
                style: AppTexto.minuscula
                    .copyWith(color: AppColores.textoSecundario(context)),
              ),
              const SizedBox(height: 8),
              for (final t in _tablasRol)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          SyncEngine.nombreAmigableTabla(t),
                          style: AppTexto.cuerpo,
                        ),
                      ),
                      Text(
                        _textoCobertura(t),
                        style: AppTexto.cuerpo.copyWith(
                            color: AppColores.textoSecundario(context)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _seccionHistorial() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Historial de sincronizaciones', style: AppTexto.subtitulo),
        const SizedBox(height: 8),
        if (_corridas.isEmpty)
          // 1.50 (B7-09): el vacío del historial habla el
          // lenguaje único de la casa (EstadoVacio de sección),
          // no un Text suelto con su TextButton — y sigue sin
          // afirmar el vacío cuando la lectura falló (L4-1).
          EstadoVacio(
            sinMarco: true,
            icono: Icons.sync_rounded,
            titulo: _lecturasFallidas > 0
                ? 'No se pudo leer el historial del diario.'
                : 'Todavía no hay corridas registradas en el diario.',
            textoAccion: 'Revisar de nuevo',
            onAccion: _cargar,
          )
        else
          ..._corridas.map((c) {
            final flechas = [
              if (c.subidos > 0) '↑ ${c.subidos}',
              if (c.bajados > 0) '↓ ${c.bajados}',
              if (c.fotosSubidas > 0) 'fotos ${c.fotosSubidas}',
            ].join(' · ');
            return Padding(
                padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                child: Tarjeta(
                    padding: EdgeInsets.zero,
                    child: ListTile(
                      leading: Icon(Icons.sync_rounded,
                          color: colorEstadoCorrida(c.estado, context)),
                      title: Text('${etiquetaTipoCorrida(c.tipo)} · '
                          '${etiquetaEstadoCorrida(c.estado)}'),
                      subtitle: Text(
                        '${horaCorridaHabana(c.inicioEpoch)} · '
                        '${duracionCorrida(c.duracionMs)} · '
                        '${etiquetaOrigenCorrida(c.origen)}'
                        '${flechas.isEmpty ? '' : ' · $flechas'}'
                        '${c.motivoNoSello != null ? '\n${c.motivoNoSello}' : ''}',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _ir(DetalleCorridaSyncScreen(corrida: c)),
                    )));
          }),
      ],
    );
  }

  Widget _seccionPuertas() {
    // F2E-14: cada puerta lleva su subtítulo llano (qué
    // es, en palabras de mostrador) y su texto con
    // elipsis declarada: a 360 dp «Taller del espejo» no
    // se corta a mitad ni parte la fila en dos alturas.
    Widget puerta(IconData icono, String texto, String subtitulo,
        VoidCallback onTap) {
      return Expanded(
        child: OutlinedButton.icon(
          icon: Icon(icono, size: 18),
          label: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(texto,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(subtitulo,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTexto.metadato),
            ],
          ),
          onPressed: onTap,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Herramientas', style: AppTexto.subtitulo),
        const SizedBox(height: 8),
        // 1.39 (G15-07): «Salud»/«Taller» solo existen para
        // el dueño; sin la fila, su espacio se colapsa.
        if (puertasHerramientasSync(esDueno: _esDueno).contains('Salud')) ...[
          Row(
            children: [
              puerta(Icons.health_and_safety_rounded, 'Salud',
                  'Cómo está la sincronización',
                  () => _ir(const SaludSyncScreen())),
              const SizedBox(width: 8),
              puerta(Icons.build_rounded, 'Taller del espejo',
                  'Reparar el espejo local',
                  () => _ir(const SeccionDiagnosticoScreen())),
            ],
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            puerta(Icons.download_rounded, 'Bajada completa',
                'Traer todo del servidor',
                () => _ir(const BajadaCompletaScreen())),
            const SizedBox(width: 8),
            puerta(Icons.list_alt_rounded, 'Cola',
                'Lo que falta por subir',
                () => _ir(const ColaScreen())),
          ],
        ),
      ],
    );
  }
}

/// 1.35 (corrección E3, C2-01): ¿la fase del motor es una
/// corrida EN CURSO? `error` NO corre: es el desenlace de
/// una corrida que ya falló — contarlo como «corriendo»
/// pintaba «Sincronizando ahora…» sobre la sync muerta y
/// dejaba la rama de error del veredicto inalcanzable.
/// PURA, misma lectura que `estadoSyncCabecera`.
bool faseSyncEnCurso(SyncPhase fase) =>
    fase == SyncPhase.uploading ||
    fase == SyncPhase.downloading ||
    fase == SyncPhase.photos;

/// 1.35 (UI-19): el veredicto del Centro en lenguaje de
/// mostrador — UNA frase que responde «¿estoy al día?»
/// sin saber qué es una corrida ni una cola. PURA.
/// El orden manda: lo que se puede ACCIONAR va primero
/// (faltan por subir), el fallo después; «sin verificar»
/// (hayNovedades null: la lectura de novedades no se ha
/// hecho o falló) NUNCA afirma «al día» (corrección E3,
/// C2-02): sin lectura válida el veredicto dice que no se
/// pudo comprobar, en neutro.
String resumenMostradorSync({
  required bool corriendo,
  required int pendientes,
  required bool? enLinea,
  required bool hayError,
  required bool? hayNovedades,
  // Yunque Exhaustivo 1.35 (S-01): el error de corrida
  // PERSISTIDO (avisoSyncCorto de la foto, p. ej. tras un
  // reinicio con sesion_invalida) también es un fallo
  // conocido, aunque la fase ya sea idle y lastError de
  // memoria sea null. Comparte la rama de error con
  // [hayError] y va tras hayNovedades==true y antes de
  // hayNovedades==null — el mismo orden que
  // varianteBannerDe: el error conocido manda sobre el
  // «sin verificar», pero no sobre pendientes, novedades
  // ni la falta de conexión, que van antes.
  bool avisoPersistido = false,
  // 1.36 (136-142, E-01; absorbe a D-11): el trabajo fuera
  // de la cola de subida (de la foto del motor). Con esta
  // cifra > 0 el veredicto NO es «Todo al día»: va tras los
  // pendientes de la cola (lo accionable primero) y antes
  // del resto de ramas tranquilas.
  // 1.39 (GD-02): [fueraCola] son ahora SOLO los FALLOS
  // (revisión, rechazadas sin reconocer, errores) y su
  // texto pierde la jerga «fuera de la cola»; lo rutinario
  // (fotos y comprobantes pendientes) llega aparte en
  // [fueraColaRutinarios] y suma a la voz de «por subir»,
  // que es lo que es: trabajo normal esperando su turno.
  int fueraCola = 0,
  int fueraColaRutinarios = 0,
}) {
  if (corriendo) return 'Sincronizando ahora…';
  final porSubir = pendientes + fueraColaRutinarios;
  if (porSubir > 0) {
    return porSubir == 1 ? 'Falta 1 por subir' : 'Faltan $porSubir por subir';
  }
  if (fueraCola > 0) {
    return fueraCola == 1
        ? 'Queda 1 por atender'
        : 'Quedan $fueraCola por atender';
  }
  // 1.36 (136-892): prioridad DOCUMENTADA de las ramas —
  // pendientes → sin conexión → novedades → error. El orden
  // anterior ponía hayError antes que la conexión y las
  // novedades: un fallo VIEJO (p. ej. el de anoche) tapaba el
  // «Sin conexión» de ahora y el «Hay novedades» real, y el
  // Mostrador mandaba a «Sincronizar ahora» contra un muro.
  // El error (de memoria o persistido, S-01) manda solo
  // sobre el «sin verificar» de hayNovedades==null, como en
  // varianteBannerDe.
  if (enLinea == false) {
    return 'Sin conexión: todo se subirá solo cuando vuelva';
  }
  if (hayNovedades == true) {
    return 'Hay novedades por bajar del servidor';
  }
  if (hayError || avisoPersistido) {
    return 'La última sincronización falló: toca '
        '«Sincronizar ahora»';
  }
  if (hayNovedades == null) {
    return 'Sin verificar: aún no se ha podido comprobar';
  }
  return 'Todo al día';
}

/// Detalle de UNA corrida del diario (M3): por tabla —
/// vistas, nuevas, sin cambio, eliminadas y fallidas — y
/// las ops que subieron con su desenlace.
class DetalleCorridaSyncScreen extends StatefulWidget {
  final CorridaSync corrida;
  const DetalleCorridaSyncScreen({super.key, required this.corrida});

  @override
  State<DetalleCorridaSyncScreen> createState() =>
      _DetalleCorridaSyncScreenState();
}

class _DetalleCorridaSyncScreenState extends State<DetalleCorridaSyncScreen> {
  bool _cargando = true;
  List<CorridaTablaSync> _tablas = [];
  List<CorridaOpSync> _ops = [];
  // Yunque 4 (L4-1): lecturas fallidas de este detalle;
  // con alguna, el vacío no se atribuye a la corrida.
  int _lecturasFallidas = 0;
  // 1.50 (B7-06): qué fuente del detalle falló, nombrada.
  bool _falloTablas = false;
  bool _falloOps = false;

  // 1.50 (A1-14·d): la garantía P-GES-13 llega POR FIN al
  // detalle (la 1.49 retiró los campos fantasma que la
  // fingían): single-flight y generación de verdad, y una
  // lectura fallida CONSERVA el desglose visible de su
  // fuente en vez de borrarlo a listas vacías.
  Future<void>? _cargaEnVueloDetalle;
  int _generacionDetalle = 0;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() {
    return _cargaEnVueloDetalle ??= _cargarDetalle().whenComplete(() {
      _cargaEnVueloDetalle = null;
    });
  }

  Future<void> _cargarDetalle() async {
    final generacion = ++_generacionDetalle;
    var tablas = _tablas;
    var ops = _ops;
    var fallidas = 0;
    var falloTablas = false;
    var falloOps = false;
    try {
      tablas = await DiarioSync.instance.tablasDe(widget.corrida.id);
    } catch (_) {
      fallidas++;
      falloTablas = true;
    }
    try {
      ops = await DiarioSync.instance.opsDe(widget.corrida.id);
    } catch (_) {
      fallidas++;
      falloOps = true;
    }
    if (!mounted || generacion != _generacionDetalle) return;
    setState(() {
      _tablas = tablas;
      _ops = ops;
      _lecturasFallidas = fallidas;
      _falloTablas = falloTablas;
      _falloOps = falloOps;
      _cargando = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.corrida;
    // 1.49 (A1-03·d): el detalle de la corrida se
    // construye con ListView.builder: cada constructor
    // SOLO se invoca cuando su tarjeta va a entrar en
    // pantalla. Antes, los spreads ansiosos de _tablas
    // y _ops creaban cientos de tarjetas antes del
    // primer frame en una corrida grande. Contenido,
    // orden y textos idénticos.
    final constructores = <Widget Function()>[
      () => Tarjeta(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${etiquetaTipoCorrida(c.tipo)} · '
                        '${etiquetaEstadoCorrida(c.estado)}',
                        style: AppTexto.subtitulo,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${horaCorridaHabana(c.inicioEpoch)} · '
                        'duró ${duracionCorrida(c.duracionMs)} · '
                        'origen ${etiquetaOrigenCorrida(c.origen)}',
                        style: AppTexto.cuerpo,
                      ),
                      Text(
                        'Aplicadas en esta corrida: '
                        '↑ ${c.subidos} subidas · ↓ ${c.bajados} '
                        'bajadas'
                        '${c.fotosSubidas > 0 ? ' · ${c.fotosSubidas} fotos' : ''}'
                        '${c.comprobantesSubidos > 0 ? ' · ${c.comprobantesSubidos} comprobantes' : ''}',
                        style: AppTexto.cuerpo,
                      ),
                      if (c.motivoNoSello != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          c.motivoNoSello!,
                          style:
                              AppTexto.cuerpo.copyWith(
                                  color: AppColores.errorTexto(context)),
                        ),
                      ],
                      if (c.errorDetalle != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          // Yunque 1.34 (C3-3): el errorDetalle
                          // del Diario es FORENSE (SYNC-04): si
                          // parece excepción cruda se traduce
                          // con el traductor de la casa, como ya
                          // hace detalle(); jamás verbatim.
                          pareceTextoTecnicoCrudo(c.errorDetalle!)
                              ? describirErrorCorrida(c.errorDetalle!)
                              : c.errorDetalle!,
                          style: AppTexto.minuscula.copyWith(
                              color: AppColores.textoSecundario(context)),
                        ),
                      ],
                    ],
                  ),
                ),
      // 1.50 (B7-03): el error del Detalle va SEGUNDO, tras
      // la cabecera — antes cerraba la lista, enterrado tras
      // tablas y operaciones. (La conservación del desglose
      // bueno y el single-flight llegaron en A1-14·d.)
      if (_lecturasFallidas > 0) ...[
        () => const SizedBox(height: 16),
                  // 1.40 (ADJ-SISG-04): el fallo parcial del
                  // detalle deja de ser un texto suelto —
                  // tarjeta de la casa con borde de error y
                  // «Reintentar» de 48 dp, como el Centro.
        () => Tarjeta(
                    padding: const EdgeInsets.all(AppEspacio.md),
                    colorBorde: AppColores.error,
                    // 1.50 (B7-12): columna texto → acción.
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.error_outline_rounded,
                                color: AppColores.errorTexto(context)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'No se pudo leer el desglose '
                                'completo de esta corrida: lo que '
                                'falta puede existir.'
                                // 1.50 (B7-06): la fuente, nombrada.
                                '${_falloTablas || _falloOps ? ' Falló: '
                                    '${[
                                      if (_falloTablas) 'el desglose por tabla',
                                      if (_falloOps) 'las operaciones subidas',
                                    ].join(' y ')}.' : ''}',
                                style: AppTexto.cuerpo,
                              ),
                            ),
                          ],
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: _cargar,
                            style: TextButton.styleFrom(
                                minimumSize: const Size(0, 48)),
                            child: const Text('Reintentar'),
                          ),
                        ),
                      ],
                    ),
                  ),
      ],
      if (_tablas.isNotEmpty) ...[
        () => const SizedBox(height: 16),
        () => const Text('Por tabla', style: AppTexto.subtitulo),
        () => const SizedBox(height: 8),
        for (final t in _tablas)
          () {
                    final partes = [
                      if (t.recibidas > 0) '${t.recibidas} vistas',
                      if (t.aplicadas > 0) '${t.aplicadas} nuevas',
                      if (t.sinCambio > 0) '${t.sinCambio} sin cambio',
                      if (t.tumbas > 0) '${t.tumbas} eliminadas',
                      if (t.fallidas > 0) '${t.fallidas} fallidas',
                    ].join(' · ');
                    return Padding(
                        padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                        child: Tarjeta(
                            padding: EdgeInsets.zero,
                            child: ListTile(
                              title:
                                  Text(SyncEngine.nombreAmigableTabla(t.tabla)),
                              subtitle: Text(
                                  partes.isEmpty ? 'Sin movimientos' : partes),
                              trailing: Text(
                                t.estado,
                                style: AppTexto.minuscula.copyWith(
                                    color: colorEstadoCorrida(
                                        t.estado == EstadoTablaDiario.fallida
                                            ? EstadoCorrida.fallida
                                            : t.estado == EstadoTablaDiario.ok
                                                ? EstadoCorrida.completa
                                                : EstadoCorrida.parcial,
                                        context)),
                              ),
                            )));
          },
      ],
      if (_ops.isNotEmpty) ...[
        () => const SizedBox(height: 16),
        () => const Text('Operaciones subidas', style: AppTexto.subtitulo),
        () => const SizedBox(height: 8),
        for (final op in _ops)
          () => Padding(
                      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
                      child: Tarjeta(
                          padding: EdgeInsets.zero,
                          child: ListTile(
                            title: Text(op.resumen ?? op.tipo),
                            // Yunque 1.36 exhaustivo (EA-3b): el
                            // motivo de la op pasa por el mismo
                            // filtro que el errorDetalle de al
                            // lado: lo técnico crudo se traduce,
                            // el motivo de negocio pasa tal cual.
                            subtitle: op.motivo != null
                                ? Text(pareceTextoTecnicoCrudo(op.motivo!)
                                    ? describirErrorCorrida(op.motivo!)
                                    : op.motivo!)
                                : null,
                            trailing: Text(
                              op.resultado,
                              style: AppTexto.minuscula.copyWith(
                                  color: op.resultado == 'aplicada'
                                      ? AppColores.exito
                                      : op.resultado == 'rechazada'
                                          ? AppColores.error
                                          : AppColores.alerta),
                            ),
                          ))),
      ],
      if (_tablas.isEmpty && _ops.isEmpty && _lecturasFallidas == 0)
        // 1.50 (B7-09): el vacío del Detalle, en el lenguaje
        // único (EstadoVacio de sección), no un Text suelto.
        () => const EstadoVacio(
              sinMarco: true,
              icono: Icons.sync_rounded,
              titulo: 'Esta corrida no dejó desglose '
                  '(chequeo sin movimientos).',
            ),
    ];
    return Scaffold(
      appBar: appBarIron( 'Detalle de la corrida'),
      body: _cargando
          ? const Padding(
              padding: EdgeInsets.all(AppEspacio.lg),
              child: SkeletonDetalleCorridaSync())
          : ListView.builder(
              padding: const EdgeInsets.all(AppEspacio.lg),
              itemCount: constructores.length,
              itemBuilder: (context, i) => constructores[i](),
            ),
    );
  }
}

/// 1.34 Campo 2 (P-4): tarjeta «en vivo» del Centro de
/// Sincronización con State propio. Antes era un método de
/// la pantalla cuyo StreamBuilder creaba el futuro de la
/// corrida en curso DENTRO del builder: cada una de las
/// ~45 emisiones de una corrida relanzaba la consulta al
/// diario. Ahora el futuro vive en este State y solo se
/// renueva cuando cambian la fase o el detalle del motor
/// (que es cuando la tabla/página en curso puede cambiar).
class _TarjetaEnVivoSync extends StatefulWidget {
  const _TarjetaEnVivoSync();

  @override
  State<_TarjetaEnVivoSync> createState() => _TarjetaEnVivoSyncState();
}

class _TarjetaEnVivoSyncState extends State<_TarjetaEnVivoSync> {
  late SyncStatus _st;
  late Future<CorridaSync?> _futuraCorrida;
  StreamSubscription<SyncStatus>? _sub;

  @override
  void initState() {
    super.initState();
    _st = SyncEngine.instance.currentStatus;
    _futuraCorrida = DiarioSync.instance.corridaEnCurso();
    _sub = SyncEngine.instance.statusStream.listen((s) {
      if (!mounted) return;
      final cambia = s.phase != _st.phase || s.detalle != _st.detalle;
      setState(() => _st = s);
      if (cambia) {
        _futuraCorrida = DiarioSync.instance.corridaEnCurso();
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final st = _st;
    // E3 (C2-01): `error` no es «corriendo» y SÍ es error
    // aunque la foto no traiga texto de error.
    final corriendo = faseSyncEnCurso(st.phase);
    final enError = st.lastError != null || st.phase == SyncPhase.error;
    // Yunque Exhaustivo 1.35 (S-01): el error PERSISTIDO
    // (avisoSyncCorto) se pinta como error SOLO cuando su
    // rama es la que manda en el veredicto (no corriendo,
    // sin pendientes, con línea no descartada y sin
    // novedades por bajar que vayan antes); en otro caso
    // mandan el icono/color de la rama ganadora.
    // (1.36 H-B4 136-893) un aviso vacío o de solo espacios
    // NO pinta la tarjeta como error.
    final hayAvisoPersistido = (st.avisoSyncCorto?.trim() ?? '').isNotEmpty;
    // SYNC-1 B-06 (pata 3): el aviso de presupuesto agotado
    // NO es un fallo: la corrida se detuvo porque se acabó
    // su presupuesto de tiempo, no porque algo se rompiera.
    // Pintarlo como error (rojo, «falló») mentía; es ámbar
    // de atención y no manda como error persistido.
    final avisoPresupuesto =
        hayAvisoPersistido && st.avisoSyncCodigo == 'presupuesto_agotado';
    final avisoPersistidoManda = hayAvisoPersistido &&
        !avisoPresupuesto &&
        !corriendo &&
        st.pending == 0 &&
        st.enLinea != false &&
        st.hayNovedades != true;
    // 1.36 (136-142): el trabajo fuera de la cola también
    // pinta el icono de problema, nunca el check verde.
    // 1.39 (GD-02): el rojo es solo de los FALLOS fuera de
    // la cola; lo rutinario pendiente (fotos/comprobantes)
    // cae en la rama ámbar de GD-01, no en esta.
    final enErrorVisible =
        enError || avisoPersistidoManda || st.fueraColaFallos > 0;
    // E3 (C2-02): el veredicto «Sin verificar» se pinta en
    // neutro, nunca con el check verde de «al día».
    // S-01: con aviso persistido mandando, el veredicto es
    // el de error, no el de «sin verificar».
    final sinVerificar = !corriendo &&
        !enError &&
        !avisoPersistidoManda &&
        !avisoPresupuesto &&
        st.pending == 0 &&
        st.enLinea != false &&
        st.hayNovedades == null;
    // 1.39 (GD-01): rama ÁMBAR — con pendientes, sin
    // conexión o con novedades por bajar, el icono era el
    // check VERDE de «al día» mientras el texto decía
    // «Faltan N por subir», «Sin conexión…» o «Hay
    // novedades por bajar»: señal engañosa en la tarjeta
    // que el dueño abre para fiarse. El verde queda solo
    // para el reposo verificado.
    final enAmbar = !corriendo &&
        !enErrorVisible &&
        !sinVerificar &&
        (st.pending > 0 ||
            // SYNC-1 B-06 (pata 1): lo rutinario fuera de la
            // cola (fotos/comprobantes esperando turno) SUMA
            // en el titular («Faltan N por subir», vía
            // resumenMostradorSync) pero no pintaba: la
            // tarjeta salía con el check VERDE de «al día»
            // diciendo que falta por subir. Ámbar, como su
            // texto. (El verde implícito de caída lo exige
            // ahora en 0 por la misma vía.)
            st.fueraColaRutinarios > 0 ||
            // SYNC-1 B-06 (pata 3): la parada por
            // presupuesto es ámbar, no el rojo de error.
            avisoPresupuesto ||
            st.enLinea == false ||
            st.hayNovedades == true);
    final iconoAmbar = st.enLinea == false
        ? Icons.cloud_off_rounded
        : st.hayNovedades == true
            ? Icons.cloud_download_rounded
            : Icons.schedule_rounded;
    // 1.35 (UI-19): el titular de la tarjeta es el
    // veredicto en lenguaje de mostrador; el detalle de
    // la fase queda debajo, como hasta ahora.
    final veredicto = resumenMostradorSync(
      corriendo: corriendo,
      pendientes: st.pending,
      enLinea: st.enLinea,
      hayError: enError,
      hayNovedades: st.hayNovedades,
      // SYNC-1 B-06 (pata 3): el titular tampoco dice
      // «falló» de una parada por presupuesto.
      avisoPersistido: hayAvisoPersistido && !avisoPresupuesto,
      // 1.39 (GD-02): fallos y rutinarios, separados.
      fueraCola: st.fueraColaFallos,
      fueraColaRutinarios: st.fueraColaRutinarios,
    );
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                corriendo
                    ? Icons.sync_rounded
                    : enErrorVisible
                        ? Icons.error_outline_rounded
                        : sinVerificar
                            ? Icons.help_outline_rounded
                            : enAmbar
                                ? iconoAmbar
                                : Icons.check_circle_rounded,
                color: corriendo
                    ? AppColores.info
                    : enErrorVisible
                        ? AppColores.error
                        : sinVerificar
                            // (1.36 H-B4 136-896) «sin
                            // verificar» en neutro.
                            ? AppColores.textoSecundario(context)
                            : enAmbar
                                // 1.39 (GD-01): ámbar de
                                // atención, no verde.
                                ? AppColores.alerta
                                : AppColores.exito,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  veredicto,
                  // F2E-13: el veredicto manda — rol
                  // tipográfico por encima de los
                  // encabezados de sección (subtitulo).
                  style: AppTexto.titulo,
                ),
              ),
            ],
          ),
          if (st.detalle != null && st.detalle!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(st.detalle!,
                style: AppTexto.cuerpo
                    .copyWith(color: AppColores.textoSecundario(context))),
          ],
          // 1.38 (auditoría de diseño, DES-BU-02): en
          // reposo el veredicto YA dice la cifra («Faltan
          // N por subir», resumenMostradorSync): la línea
          // «N por subir» de debajo la repetía palabra por
          // palabra en la misma tarjeta. Solo se pinta
          // corriendo, cuando el veredicto es
          // «Sincronizando ahora…» y la cifra no va en él
          // (regla 6 de Jc: el estado se dice una vez).
          if (st.pending > 0 && corriendo) ...[
            const SizedBox(height: 6),
            Text(
              '${st.pending} por subir',
              style: AppTexto.cuerpo,
            ),
          ],
          FutureBuilder<CorridaSync?>(
            future: _futuraCorrida,
            builder: (context, s2) {
              // 1.50 (B7-11): esperando, error y «sin corrida»
              // ya no pintan lo mismo (nada): la espera se
              // dice en fino y el error de lectura se nombra —
              // el silencio solo queda para «no hay corrida»,
              // que es un hecho, no un fallo.
              if (s2.connectionState == ConnectionState.waiting) {
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Leyendo la corrida en curso…',
                    style: AppTexto.minuscula.copyWith(
                        color: AppColores.textoSecundario(context)),
                  ),
                );
              }
              if (s2.hasError) {
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'No se pudo leer la corrida en curso.',
                    style: AppTexto.minuscula.copyWith(
                        color: AppColores.errorTexto(context)),
                  ),
                );
              }
              final c = s2.data;
              if (c == null) return const SizedBox.shrink();
              final donde = c.tablaActual == null
                  ? ''
                  : ' · ${SyncEngine.nombreAmigableTabla(c.tablaActual!)}'
                      '${c.paginaActual != null ? ' (página ${c.paginaActual})' : ''}';
              return Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Corrida en curso: ${etiquetaTipoCorrida(c.tipo)}$donde',
                  style: AppTexto.minuscula
                      .copyWith(color: AppColores.textoSecundario(context)),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
