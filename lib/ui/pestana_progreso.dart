// lib/ui/pestana_progreso.dart
// v1.3.9 Sprint 2 (#3 + #13): pestaña de progreso con mediciones.
// Gráfico de peso + lista + formulario de registro.
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../app_log.dart';
import '../auth.dart';
import '../errores_sync.dart';
import '../mediciones_cliente.dart';
import '../tiempo.dart';
import '../permisos_entrenador.dart';
import 'app_bar.dart';
import 'editor_plan_nutricional.dart';
import 'grafico_peso.dart';
import 'grafico_metrica.dart';
import 'componentes.dart';
import 'dialogo_medicion.dart';
import 'diseno.dart';

/// 1.28 (M4-A12): número tolerante para el modelo — un
/// número como texto no tumba la pestaña.
double? _numTol(dynamic v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim().replaceAll(',', '.'));
  return null;
}

class Medicion {
  final int id;
  // 1.28 (M4-A12/R1M4-M16): el id CRUDO de la medición. Las
  // filas nacidas de la vía de ops llevan un UUID por
  // medicion_id y el `int.tryParse` de la reconstrucción
  // offline lo dejaba en 0.
  // 1.32 (H-RPC-2): OJO al contrato real — ese UUID es la
  // identidad de la VÍA DE OPS, no la de las RPC de staff:
  // guardar_medicion_staff/eliminar_medicion declaran
  // p_medicion_id BIGINT y la tabla viva
  // (sync_progreso_mediciones) ni siquiera tiene columna
  // medicion_id; su identidad es la columna `id`. Enviar el
  // UUID a la RPC rebotaba con 400 disfrazado de «revisa la
  // conexión». Para las RPC manda [idServidor]; el UUID solo
  // sirve para localizar la op pendiente local.
  final String? idCrudo;
  final String clienteId;
  // 1.28 (M4-A12/R1M4-B19): nullable — una medición sin peso
  // (solo cintura, p. ej.) se pintaba «0.0 kg» inventado.
  final double? pesoKg;
  final double? grasaPct;
  final double? pechoCm;
  final double? cinturaCm;
  final double? caderaCm;
  final double? brazoCm;
  final double? musloCm;
  final String? notas;
  final String registradoPor;
  final DateTime createdAt;

  Medicion({
    required this.id,
    this.idCrudo,
    required this.clienteId,
    required this.pesoKg,
    this.grasaPct,
    this.pechoCm,
    this.cinturaCm,
    this.caderaCm,
    this.brazoCm,
    this.musloCm,
    this.notas,
    required this.registradoPor,
    required this.createdAt,
  });

  /// 1.32 (H-RPC-2): el id NUMÉRICO de servidor de la medición
  /// (la identidad que aceptan guardar_medicion_staff y
  /// eliminar_medicion, `p_medicion_id bigint`), o null si la
  /// fila solo tiene identidad local (UUID de la vía de ops):
  /// en ese caso NO se llama a la RPC con id — se edita/borra
  /// por la vía de ops. El entero del modelo manda; el crudo
  /// solo vale si también es numérico.
  int? get idServidor =>
      id > 0 ? id : int.tryParse((idCrudo ?? '').trim());

  factory Medicion.fromJson(Map<String, dynamic> j) {
    return Medicion(
      // 1.50 (A6c-27): el id se parsea POR TIPO — el cast
      // `(j['id'] as num?)` lanzaba TypeError con un id en
      // String ANTES de llegar al int.tryParse pensado para
      // ese caso, y una fila abortaba toda la lista RPC.
      id: (j['id'] is num
              ? (j['id'] as num).toInt()
              : int.tryParse('${j['id'] ?? ''}')) ??
          0,
      idCrudo: (j['medicion_id'] is String &&
              (j['medicion_id'] as String).isNotEmpty)
          ? j['medicion_id'] as String
          : (j['id'] is String && (j['id'] as String).isNotEmpty)
              ? j['id'] as String
              : null,
      clienteId: '${j['cliente_id'] ?? ''}',
      pesoKg: _numTol(j['peso_kg']),
      grasaPct: _numTol(j['grasa_pct']),
      pechoCm: _numTol(j['pecho_cm']),
      cinturaCm: _numTol(j['cintura_cm']),
      caderaCm: _numTol(j['cadera_cm']),
      brazoCm: _numTol(j['brazo_cm']),
      // La clave canónica es muslo_cm; 'pierna_cm' solo es lectura
      // defensiva por si un origen futuro la renombra (nunca se
      // escribe: el RPC sigue recibiendo p_muslo_cm).
      musloCm: _numTol(j['muslo_cm'] ?? j['pierna_cm']),
      notas: j['notas']?.toString(),
      registradoPor: '${j['registrado_por'] ?? ''}',
      // Autoauditoría 1.22 #2 (D-1): el respaldo NO puede ser
      // «ahora»: una medición con created_at corrupto se volvía
      // la más reciente (orden descendente) y, peor, EDITABLE
      // dentro de la ventana de 24 h. Respaldo neutro (época):
      // queda la última y fuera de la ventana de edición.
      createdAt: DateTime.tryParse('${j['created_at'] ?? ''}') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

/// (1.36 H-A2 136-565) Fusión de la lista RPC con las
/// mediciones locales PENDIENTES (nacidas por la vía de ops,
/// espejado=false): la RPC aún no las conoce y sustituir la
/// lista entera por la suya las hacía desaparecer de la
/// pestaña hasta que bajaban al espejo. Se deduplica por
/// identidad (idCrudo —UUID de la vía de ops o id de servidor
/// en texto— o, sin crudo, el id numérico) y el conjunto sale
/// ordenado por creado_en descendente, como ambas fuentes.
/// PURO.
List<Medicion> fusionarMedicionesRpcConPendientes(
    List<Medicion> rpc, List<Medicion> pendientesLocales) {
  String clave(Medicion m) =>
      (m.idCrudo != null && m.idCrudo!.isNotEmpty)
          ? m.idCrudo!
          : '${m.id}';
  final clavesRpc = rpc.map(clave).toSet();
  final fusion = <Medicion>[
    ...rpc,
    for (final m in pendientesLocales)
      if (!clavesRpc.contains(clave(m))) m,
  ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  return fusion;
}

/// 1.36 H-B2 (136-566): formato decimal de la casa en esta
/// pestaña: un decimal con COMA (como la tarjeta de Medidas).
// 1.49 (A6c-16): la definición vive en grafico_metrica
// (fmtMedidaUnDecimal), compartida con medidas_cliente.
String _fmt1(double v) => fmtMedidaUnDecimal(v);


/// 1.50 (B2b-14) PURO: titular de una medición por la
/// PRIMERA métrica presente, con su unidad — una fila
/// sin peso ya no se titula «Sin peso registrado» si
/// trae cintura o grasa. Sin ninguna métrica, lo dice.
String tituloMedicionProgreso(Medicion m) {
  final presentes = <(double, String, String)>[
    if (m.pesoKg != null) (m.pesoKg!, 'kg', 'Peso'),
    if (m.cinturaCm != null) (m.cinturaCm!, 'cm', 'Cintura'),
    if (m.brazoCm != null) (m.brazoCm!, 'cm', 'Brazo'),
    if (m.musloCm != null) (m.musloCm!, 'cm', 'Muslo'),
    if (m.pechoCm != null) (m.pechoCm!, 'cm', 'Pecho'),
    if (m.caderaCm != null) (m.caderaCm!, 'cm', 'Cadera'),
    if (m.grasaPct != null) (m.grasaPct!, '%', 'Grasa corporal'),
  ];
  if (presentes.isEmpty) return 'Medición sin medidas';
  final (v, u, n) = presentes.first;
  return m.pesoKg != null ? '${_fmt1(v)} $u' : '$n ${_fmt1(v)} $u';
}

/// 1.50 (B2b-14) PURO: ¿trae alguna métrica? Sin ninguna,
/// la fila del historial no es tocable (no hay detalle).
bool medicionTieneMetricas(Medicion m) =>
    m.pesoKg != null ||
    m.cinturaCm != null ||
    m.brazoCm != null ||
    m.musloCm != null ||
    m.pechoCm != null ||
    m.caderaCm != null ||
    m.grasaPct != null;

/// 20×20 T3 · S03-170 + S03-175 PURO: la fila es tocable
/// si trae métricas O notas — una «Medición sin medidas»
/// con notas ya no es un registro fantasma intocable, y
/// la nota truncada de la fila siempre se puede abrir
/// entera en el detalle.
bool medicionEsTocable(Medicion m) =>
    medicionTieneMetricas(m) ||
    (m.notas != null && m.notas!.isNotEmpty);

class PestanaProgreso extends StatefulWidget {
  final String clienteId;
  final String nombreCliente;

  const PestanaProgreso({
    super.key,
    required this.clienteId,
    required this.nombreCliente,
  });

  @override
  State<PestanaProgreso> createState() => _PestanaProgresoState();
}

class _PestanaProgresoState extends State<PestanaProgreso> {
  List<Medicion> _mediciones = [];
  bool _cargando = true;

  // 1.50 (A6c-28): token de generación de _cargar — una RPC
  // lenta (hasta 12 s) que termina tras un pull-to-refresh o
  // un guardado NO pisa los datos de la carga más reciente.
  int _cargaGen = 0;
  // F2G-26: la lista de mediciones pagina de 20 en 20 con
  // «Ver más» — fuera el corte silencioso a 20.
  int _visiblesProgreso = 20;
  String? _error;
  // 1.28 (M4-A12): diálogos de medición en curso — dos
  // toques apilaban dos formularios/confirmaciones.
  bool _dialogoMedicionAbierto = false;
  // 1.36 H-B2 (136-568/570): el refresco falló con datos
  // locales pintados (aviso discreto) y la fuente vigente
  // (clave de transición local→RPC).
  bool _avisoSinConexion = false;
  // G-A-09 (1.39): el refresco falló SIN ser de red (el
  // servidor respondió y rechazó, o respuesta malformada):
  // el aviso discreto lo dice neutro, sin afirmar «sin
  // conexión». Clasificación única: esErrorDeRed.
  bool _avisoFalloRefresco = false;
  String _fuente = 'local';
  // 1.48 (F3B-37): la métrica elegida en el selector de
  // tarjetas-resumen ('peso' por defecto, la de siempre).
  String _metricaSel = 'peso';

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  /// Reconstruye el modelo del RPC desde las filas planas
  /// del espejo local (medidas: peso_kg, grasa_pct, ...;
  /// fecha_medicion). Era el cuerpo del respaldo del catch.
  List<Medicion> _desdeEspejoLocal(
      List<Map<String, dynamic>> locales) {
    return locales.map((r) {
      final m = (r['medidas'] as Map?) ?? {};
      return Medicion.fromJson({
        // 1.28 (M4-A12): el medicion_id viaja CRUDO
        // (puede ser UUID de la vía de ops): el modelo
        // lo conserva en idCrudo; el int queda solo como
        // respaldo de orden. 1.32 (H-RPC-2): ese UUID
        // localiza la op pendiente para editar/borrar por
        // la vía de ops — a las RPC de staff solo va el id
        // numérico de servidor (Medicion.idServidor).
        'id': int.tryParse('${r['medicion_id'] ?? ''}') ?? 0,
        'medicion_id': '${r['medicion_id'] ?? ''}',
        'cliente_id': widget.clienteId,
        'peso_kg': m['peso_kg'],
        'grasa_pct': m['grasa_pct'],
        'pecho_cm': m['pecho_cm'],
        'cintura_cm': m['cintura_cm'],
        'cadera_cm': m['cadera_cm'],
        'brazo_cm': m['brazo_cm'],
        'muslo_cm': m['muslo_cm'],
        'notas': null,
        // 1.39 (Argón M2-16b): la fila del espejo SÍ trae
        // quién registró; fijarlo a '' borraba el autor
        // en la vía local (la vía RPC sí lo conservaba).
        'registrado_por': '${r['registrado_por'] ?? ''}',
        // 1.23 AT-03: created_at = el instante real de
        // creación (creada_ts de la op / created_at del
        // espejo) si viene; la fecha plana solo como
        // último recurso de filas viejas sin instante.
        'created_at': ('${r['creado_en'] ?? ''}'.isNotEmpty)
            ? r['creado_en']
            : r['fecha_medicion'],
      });
    }).toList();
  }

  Future<void> _cargar() async {
    // G-A-10 (1.39): la guarda de permiso va ANTES de
    // consultar nada — patrón de ficha_acceso.dart. Sin
    // permiso no se lee el espejo ni se llama a
    // listar_mediciones_cliente; _buildBody sigue pintando
    // el aviso de sin permiso.
    if (!PermisosEntrenador().canViewProgress &&
        !AuthService().isOwner) {
      if (mounted) setState(() => _cargando = false);
      return;
    }
    // 1.50 (A6c-28): esta carga es la vigente desde ya; las
    // anteriores que aún vuelen se descartan al aterrizar.
    final gen = ++_cargaGen;
    bool vigente() => mounted && gen == _cargaGen;
    // Yunque B (YB-CLI-12): offline-first, como la ficha —
    // se pinta PRIMERO con el espejo local y la RPC
    // enriquece en segundo plano (con su timeout de 12 s).
    // Antes la pestaña esperaba la RPC y el espejo solo
    // entraba si esta FALLABA: sin conexión, «Cargando
    // progreso…» hasta 12 s con las mediciones ya en el
    // teléfono (la lección de la ficha del 2026-11-02).
    final cid = int.tryParse(widget.clienteId);
    var pintoLocal = false;
    // (136-565) las filas locales crudas se conservan: al llegar
    // la RPC, sus pendientes (espejado=false) se fusionan.
    var localesCrudas = <Map<String, dynamic>>[];
    try {
      final locales = cid == null
          ? <Map<String, dynamic>>[]
          : await medicionesClienteLocal(cid);
      localesCrudas = locales;
      if (vigente() && locales.isNotEmpty) {
        setState(() {
          _mediciones = _desdeEspejoLocal(locales);
          _cargando = false;
          _error = null;
          _fuente = 'local';
          pintoLocal = true;
        });
      }
    } catch (_) {
      // Espejo ilegible: no bloquea; la RPC sigue su curso.
    }
    if (!pintoLocal && vigente()) {
      setState(() {
        _cargando = true;
        _error = null;
      });
    }
    try {
      final res = await Supabase.instance.client
          .rpc(
            'listar_mediciones_cliente',
            params: {'p_cliente_id': widget.clienteId},
          )
          .timeout(const Duration(seconds: 12));
      final lista = ((res as List?) ?? [])
          .map((e) =>
              Medicion.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      if (vigente()) {
        setState(() {
          // (136-565) la RPC no pisa las pendientes locales.
          final pendientes = _desdeEspejoLocal([
            for (final r in localesCrudas)
              if (r['espejado'] == false) r,
          ]);
          _mediciones =
              fusionarMedicionesRpcConPendientes(lista, pendientes);
          _cargando = false;
          _error = null;
          _avisoSinConexion = false;
          _avisoFalloRefresco = false;
          _fuente = 'rpc';
        });
      }
    } catch (e) {
      if (pintoLocal) {
        // Lo pintado manda: se queda el espejo.
        // 136-568: el fallo ya no va SOLO a la bitácora: un
        // aviso discreto dice que lo pintado es lo guardado.
        // G-A-09: el aviso se CLASIFICA con esErrorDeRed —
        // solo red/timeout dice «Sin conexión»; el resto,
        // neutro.
        AppLog.error('progreso', 'refresco_fallo', d: '$e');
        if (vigente()) {
          setState(() {
            _avisoSinConexion = esErrorDeRed(e);
            _avisoFalloRefresco = !_avisoSinConexion;
          });
        }
        return;
      }
      AppLog.error('progreso', 'cargar_fallo', d: '$e');
      if (vigente()) {
        setState(() {
          // G-A-09: sin datos locales, el rótulo también se
          // clasifica; el neutro no afirma conexión.
          _error = esErrorDeRed(e)
              ? 'Sin conexión y sin mediciones guardadas '
                  'en este teléfono.'
              : 'No se pudieron cargar las mediciones y no '
                  'hay mediciones guardadas en este teléfono.';
          _cargando = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron( 'Progreso: ${widget.nombreCliente}'),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    // Verificar permiso de visualización
    if (!PermisosEntrenador().canViewProgress &&
        !AuthService().isOwner) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppEspacio.xxl),
          child: Text(
            'No tienes permisos para visualizar el progreso.',
            textAlign: TextAlign.center,
            style: AppTexto.secundario.copyWith(
                color: AppColores.textoSecundario(context)),
          ),
        ),
      );
    }

    if (_cargando) {
      return const EstadoCargando(texto: 'Cargando progreso…');
    }

    if (_error != null) {
      // F6-06: antes se pintaba la excepción de PostgREST
      // íntegra; ahora EstadoError en claro con Reintentar.
      return EstadoError(
        titulo: 'No se pudo cargar el progreso',
        detalle: _error,
        onReintentar: _cargar,
      );
    }

    // 1.36 H-B2 (136-570): el paso local→RPC cruza con
    // fundido por clave de fuente en vez de parpadear.
    final piezasProgreso = _piezasProgreso(context);
    return RefrescoIron(
      onRefresh: _cargar,
      child: AnimatedSwitcher(
        duration: AppMovimiento.resuelta(context, AppMovimiento.corta),
        // 1.49 (A6c-03): ListView.builder con constructores
        // por pieza — antes TODAS las tarjetas de medición
        // visibles (20, 40, 60… sin tope al ir pulsando
        // «Ver más») se construían en cada build aunque la
        // pantalla enseñara seis. El contenido, el orden y
        // la paginación de 20 en 20 son los de siempre; cada
        // pieza nace solo cuando entra en el viewport.
        child: ListView.builder(
        key: ValueKey(_fuente),
        padding: const EdgeInsets.all(AppEspacio.lg),
        itemCount: piezasProgreso.length,
        itemBuilder: (context, i) => piezasProgreso[i](),
        ),
      ),
    );
  }

  /// Las piezas de la pestaña como constructores perezosos
  /// (A6c-03): la lista se compone igual que antes, pero
  /// cada widget se construye solo al pedírselo el
  /// ListView.builder.
  List<Widget Function()> _piezasProgreso(BuildContext context) {
    return [
          if (_avisoSinConexion || _avisoFalloRefresco)
            () => Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.md),
              // 1.50 (B2b-13): el aviso sin conexión es un
              // AvisoEstado de la casa — con su icono y su
              // «Reintentar» → _cargar — no un Text suelto
              // en secundario sin salida.
              child: AvisoEstado(
                tipo: TipoAviso.aviso,
                icono: Icons.cloud_off_rounded,
                texto: _avisoSinConexion
                    ? 'Sin conexión: datos guardados en este teléfono'
                    : 'No se pudo actualizar: datos guardados en '
                        'este teléfono',
                acciones: [
                  TextButton.icon(
                    onPressed: _cargar,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Reintentar'),
                  ),
                ],
              ),
            ),
          // F2G-26: «Registrar medición» va ARRIBA, antes del
          // Plan y de los gráficos — es la acción de la pestaña.
          // 1.50 (B2b-12): SIEMPRE visible con permiso, también
          // sin mediciones — la primera vez ya no depende del
          // botón del vacío.
          if (PermisosEntrenador().canRecordMeasurements ||
              AuthService().isOwner) ...[
            () => SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                icon: const Icon(Icons.add_rounded),
                label: const Text('Registrar medición'),
                onPressed: () =>
                    _mostrarFormulario(context, null),
              ),
            ),
            () => const SizedBox(height: 16),
          ],

          // 1.48 (F3B-37): la métrica en dos capas (ver
          // _bloqueMetricas).
          for (final w in _bloqueMetricas()) () => w,

          // Lista de mediciones
          if (_mediciones.isEmpty)
            () => const EstadoVacio(
              icono: Icons.monitor_weight_rounded,
              titulo: 'Sin mediciones registradas',
              subtitulo: 'Registra la primera medición para '
                  'empezar a ver la evolución del peso.',
              // 1.50 (B2b-12): sin acción propia — el botón
              // «Registrar medición» ya es permanente arriba.
            )
          else ...[
            for (final m in _mediciones.take(_visiblesProgreso))
              () => _buildMedicionCard(m),
            // F2G-26: paginación real — «Ver más» trae las
            // siguientes 20 en vez de un corte contado en una nota.
            if (_mediciones.length > _visiblesProgreso) ...[
              () => Padding(
                padding: const EdgeInsets.only(top: AppEspacio.sm),
                child: Text(
                  'Mostrando las $_visiblesProgreso más recientes de '
                  '${_mediciones.length} mediciones.',
                  textAlign: TextAlign.center,
                  style: AppTexto.metadato.copyWith(
                      color: AppColores.textoSecundario(context)),
                ),
              ),
              () => SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: () => setState(
                      () => _visiblesProgreso += 20),
                  child: const Text('Ver más mediciones'),
                ),
              ),
            ],
          ],
          // 1.50 (B2b-12): el Plan Nutricional cierra la
          // pestaña (ya no abre antes que las métricas) y
          // con la Tarjeta de la casa, no Card/ListTile crudo.
          () => const SizedBox(height: 16),
          () => Tarjeta(
            onTap: () {
              Navigator.push(
                context,
                RutaIron(
                  builder: (_) => EditorPlanNutricional(
                    clienteId: widget.clienteId,
                    nombreCliente: widget.nombreCliente,
                  ),
                ),
              );
            },
            child: Row(
              children: [
                const Icon(Icons.restaurant_menu_rounded,
                    color: AppColores.exito),
                const SizedBox(width: AppEspacio.md),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Plan Nutricional',
                          style: AppTexto.subtitulo),
                      Text('Ver o editar el plan del cliente',
                          style: AppTexto.secundario),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded,
                    color: AppColores.textoSecundario(context)),
              ],
            ),
          ),
    ];
  }

  /// 1.48 (F3B-37): el bloque de métricas — el selector
  /// de tarjetas-resumen y el gráfico de la elegida.
  /// Cada tarjeta dice nombre, último valor y su fecha;
  /// tocarla cambia el gráfico de debajo (la misma
  /// GraficoMetricaGestion de siempre, con su cabecera
  /// de último valor/fecha desde 1 punto y su «Datos
  /// (n)»). Si la elegida ya no tiene datos (una edición
  /// la vació), manda la primera con datos.
  // 1.49 (A6c-02): las 4 series se memoizan por identidad
  // de las mediciones (antes se reconstruían enteras en
  // cada build aunque solo una se grafica; las tarjetas
  // del selector solo necesitan su último punto).
  List<Medicion>? _medicionesMemoSeries;
  List<({String id, String nombre, String unidad, List<PuntoSerie> serie})>?
      _seriesMemoProgreso;

  List<({String id, String nombre, String unidad, List<PuntoSerie> serie})>
      _seriesProgreso() {
    if (identical(_medicionesMemoSeries, _mediciones) &&
        _seriesMemoProgreso != null) {
      return _seriesMemoProgreso!;
    }
    final series =
        <({String id, String nombre, String unidad, List<PuntoSerie> serie})>[
      (
        id: 'peso',
        nombre: 'Peso',
        unidad: 'kg',
        serie: puntosPesoValidos(_mediciones),
      ),
      (
        id: 'cintura',
        nombre: 'Cintura',
        unidad: 'cm',
        serie: serieMetricaOpcional(_mediciones, (m) => m.cinturaCm),
      ),
      (
        id: 'brazo',
        nombre: 'Brazo',
        unidad: 'cm',
        serie: serieMetricaOpcional(_mediciones, (m) => m.brazoCm),
      ),
      (
        id: 'muslo',
        nombre: 'Muslo',
        unidad: 'cm',
        serie: serieMetricaOpcional(_mediciones, (m) => m.musloCm),
      ),
      // 1.50 (B2b-11): Progreso ABSORBE el gráfico entero
      // de la ficha: pecho, cadera y grasa también tienen
      // serie aquí — era la condición para recortar la
      // tarjeta de Medidas a resumen+puerta sin perder
      // ninguna evolución.
      (
        id: 'pecho',
        nombre: 'Pecho',
        unidad: 'cm',
        serie: serieMetricaOpcional(_mediciones, (m) => m.pechoCm),
      ),
      (
        id: 'cadera',
        nombre: 'Cadera',
        unidad: 'cm',
        serie: serieMetricaOpcional(_mediciones, (m) => m.caderaCm),
      ),
      (
        id: 'grasa',
        nombre: 'Grasa corporal',
        unidad: '%',
        serie: serieMetricaOpcional(_mediciones, (m) => m.grasaPct),
      ),
    ];
    _medicionesMemoSeries = _mediciones;
    _seriesMemoProgreso = series;
    return series;
  }

  List<Widget> _bloqueMetricas() {
    final metricas = _seriesProgreso();
    final conDatos = [
      for (final m in metricas)
        if (m.serie.isNotEmpty) m,
    ];
    if (conDatos.isEmpty) return const [];
    final sel = conDatos.firstWhere(
      (m) => m.id == _metricaSel,
      orElse: () => conDatos.first,
    );
    return [
      LayoutBuilder(
        builder: (context, cons) {
          final ancho =
              (cons.maxWidth - AppEspacio.sm) / 2;
          return Wrap(
            spacing: AppEspacio.sm,
            runSpacing: AppEspacio.sm,
            children: [
              for (final m in conDatos)
                _tarjetaResumenMetrica(m, sel, ancho),
            ],
          );
        },
      ),
      const SizedBox(height: 16),
      GraficoMetricaGestion(
        key: ValueKey('grafico-${sel.id}'),
        titulo: 'Evolución de ${sel.nombre.toLowerCase()}',
        unidad: sel.unidad,
        puntos: sel.serie,
      ),
      const SizedBox(height: 16),
    ];
  }

  /// 1.49 (A6c-02): la tarjeta-resumen de una métrica,
  /// extraída de _bloqueMetricas para pedir el último
  /// punto UNA vez (antes ultimoPuntoSerie —que ordena la
  /// serie— se llamaba dos veces por tarjeta: valor y
  /// fecha). Mismo contenido y misma tarjeta.
  Widget _tarjetaResumenMetrica(
      ({String id, String nombre, String unidad, List<PuntoSerie> serie}) m,
      ({String id, String nombre, String unidad, List<PuntoSerie> serie}) sel,
      double ancho) {
    final ultimo = ultimoPuntoSerie(m.serie)!;
    return SizedBox(
      width: ancho,
      child: Tarjeta(
        key: ValueKey('metrica-${m.id}'),
        onTap: () => setState(() => _metricaSel = m.id),
        colorBorde: m.id == sel.id ? AppColores.naranja : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(m.nombre, style: AppTexto.subtitulo),
                ),
                if (m.id == sel.id)
                  const Icon(Icons.check_circle_rounded,
                      size: 18, color: AppColores.naranja),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${_fmt1(ultimo.valor)} '
              '${m.unidad}',
              style: AppTexto.titulo,
            ),
            Text(
              fmtFechaHabana(ultimo.fecha),
              style: AppTexto.metadato.copyWith(
                  color: AppColores.textoSecundario(context)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMedicionCard(Medicion m) {
    // 1.23 AT-03: la ventana de 24 h se mide entre INSTANTES
    // (ahora UTC real contra el created_at llevado a UTC):
    // con DateTime.now() del dispositivo y un created_at
    // reconstruido desde la fecha plana, la ventana se cerraba
    // horas antes de tiempo (o se abría de más, según la zona
    // del teléfono).
    // 1.28 (M4-A12/R1M4-B21): la ventana exige diferencia
    // NO negativa — un created_at FUTURO (reloj corrido)
    // daba diferencia negativa < 24 y la fila quedaba
    // editable «para siempre» para el entrenador.
    final difHorasVentana =
        ahoraUtcReal().difference(m.createdAt.toUtc()).inHours;
    final puedeEditar = AuthService().isOwner ||
        (PermisosEntrenador().canRecordMeasurements &&
            difHorasVentana >= 0 &&
            difHorasVentana < 24);

    return Card(
      margin: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: ListTile(
        title: Text(
          // 1.50 (B2b-14): titular por la primera métrica
          // presente, con unidad.
          tituloMedicionProgreso(m),
          style: AppTexto.titulo,
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${fmtFechaHabana(m.createdAt)} • Por: ${m.registradoPor}',
              style: AppTexto.metadato,
            ),
            // 1.25 T123 (F6-21): las notas ya venían en el
            // modelo y solo se veían abriendo el detalle.
            if (m.notas != null && m.notas!.isNotEmpty)
              Text(
                m.notas!,
                style: AppTexto.secundario,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            // 1.50 (B2b-14): TODAS las métricas presentes,
            // con su unidad (grasa, pecho y cadera también:
            // existían en el modelo y nunca se pintaban).
            if (m.cinturaCm != null ||
                m.brazoCm != null ||
                m.musloCm != null ||
                m.pechoCm != null ||
                m.caderaCm != null ||
                m.grasaPct != null)
              Text(
                [
                  if (m.cinturaCm != null)
                    'Cintura ${_fmt1(m.cinturaCm!)} cm',
                  if (m.brazoCm != null)
                    'Brazo ${_fmt1(m.brazoCm!)} cm',
                  if (m.musloCm != null)
                    'Muslo ${_fmt1(m.musloCm!)} cm',
                  if (m.pechoCm != null)
                    'Pecho ${_fmt1(m.pechoCm!)} cm',
                  if (m.caderaCm != null)
                    'Cadera ${_fmt1(m.caderaCm!)} cm',
                  if (m.grasaPct != null)
                    'Grasa ${_fmt1(m.grasaPct!)} %',
                ].join(' · '),
                style: AppTexto.metadato,
              ),
          ],
        ),
        trailing: puedeEditar
            ? PopupMenuButton<String>(
                popUpAnimationStyle: estiloAparicionMenuDe(context),
                onSelected: (v) {
                  if (v == 'editar') {
                    _mostrarFormulario(context, m);
                  } else if (v == 'eliminar') {
                    _confirmarEliminar(m);
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                      value: 'editar',
                      child: Text('Editar')),
                  const PopupMenuItem(
                      value: 'eliminar',
                      child: Text('Eliminar',
                          style:
                              TextStyle(color: AppColores.error))),
                ],
              )
            : null,
        // 1.50 (B2b-14): sin ninguna métrica no hay detalle
        // que ver: la fila no es tocable.
        // S03-170/175: con NOTAS sí hay detalle (fecha,
        // autor y la nota entera): la fila es tocable.
        onTap: medicionEsTocable(m) ? () => _verDetalle(m) : null,
      ),
    );
  }

  void _verDetalle(Medicion m) {
    // F6-08: DialogoApp compartido (antes AlertDialog crudo).
    showDialog(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: tituloMedicionProgreso(m),
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                'Fecha: ${fmtFechaHabana(m.createdAt)}'),
            Text('Registrado por: ${m.registradoPor}'),
            // 1.50 (B2b-14): el detalle es COMPLETO — toda
            // métrica no nula, no solo las 4 del formulario.
            if (m.pesoKg != null)
              Text('Peso: ${_fmt1(m.pesoKg!)} kg'),
            if (m.cinturaCm != null)
              Text(
                  'Cintura: ${_fmt1(m.cinturaCm!)} cm'),
            if (m.brazoCm != null)
              Text(
                  'Brazo: ${_fmt1(m.brazoCm!)} cm'),
            if (m.musloCm != null)
              Text(
                  'Muslo: ${_fmt1(m.musloCm!)} cm'),
            if (m.pechoCm != null)
              Text('Pecho: ${_fmt1(m.pechoCm!)} cm'),
            if (m.caderaCm != null)
              Text(
                  'Cadera: ${_fmt1(m.caderaCm!)} cm'),
            if (m.grasaPct != null)
              Text(
                  'Grasa corporal: ${_fmt1(m.grasaPct!)} %'),
            if (m.notas != null && m.notas!.isNotEmpty)
              Text('Notas: ${m.notas}'),
          ],
        ),
        acciones: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }

  Future<void> _mostrarFormulario(
      BuildContext context, Medicion? existente) async {
    if (_dialogoMedicionAbierto) return;
    _dialogoMedicionAbierto = true;
    try {
      await _mostrarFormularioFlujo(context, existente);
    } finally {
      _dialogoMedicionAbierto = false;
    }
  }

  Future<void> _mostrarFormularioFlujo(
      BuildContext context, Medicion? existente) async {
    // v1.4.0 (Paso 3, diseño de Argón): el formulario solo muestra
    // Peso, Cintura, Brazo y Muslo. % grasa, pecho y cadera quedan
    // en la BD: al EDITAR se reenvían los valores previos de la
    // medición (el RPC es de reemplazo completo y no puede cambiar
    // de firma); al CREAR van en null, como hasta ahora.
    // 1.29 (Oleada 4, barrido): el formulario vive en un
    // StatefulWidget dueño de sus controladores
    // (_DialogoMedicion). Antes se creaban aquí y se
    // disponían nada más resolver el showDialog, con la
    // animación de salida aún reconstruyendo los campos:
    // el «used after being disposed» que Jc cazó en campo
    // en «Registrar medida» (el FIX 2 anterior solo evitaba
    // perder los valores, no el uso tras el dispose).
    // 1.50 (B2b-11): el diálogo es el UNIFICADO de la casa
    // (dialogo_medicion.dart), el mismo que usa la tarjeta
    // de Medidas de la ficha, con los valores del existente
    // precargados.
    // 20×20 T3 · S03-176 + S03-185: el formulario enseña
    // las SIETE métricas — pecho, cadera y grasa ya no
    // viajan ocultos al editar: se ven, se corrigen, se
    // vacían y pasan por validarMedicion como las demás.
    // 20×20 T3 · S03-177: el peso se exige al CREAR o si
    // la fila ya lo trae; editar una histórica sin peso
    // ya no obliga a inventarlo.
    final exigePesoEste =
        existente == null || existente.pesoKg != null;
    final valores = await showDialog<ResultadoDialogoMedicion>(
      context: context,
      builder: (_) => DialogoMedicionUnificado(
        titulo: existente == null ? 'Nueva medición' : 'Editar medición',
        campos: kMetricasMedicion.keys.toList(),
        iniciales: {
          if (existente?.pesoKg != null) 'peso_kg': existente!.pesoKg!,
          if (existente?.cinturaCm != null)
            'cintura_cm': existente!.cinturaCm!,
          if (existente?.brazoCm != null) 'brazo_cm': existente!.brazoCm!,
          if (existente?.musloCm != null) 'muslo_cm': existente!.musloCm!,
          if (existente?.pechoCm != null) 'pecho_cm': existente!.pechoCm!,
          if (existente?.caderaCm != null)
            'cadera_cm': existente!.caderaCm!,
          if (existente?.grasaPct != null)
            'grasa_pct': existente!.grasaPct!,
        },
        exigePeso: exigePesoEste,
        conNotas: true,
        notasIniciales: existente?.notas ?? '',
      ),
    );
    if (valores == null || !mounted) return;
    final notasStr = valores.notas;

    // El diálogo unificado ya parseó y validó peso y rangos
    // dentro (B2b-11): el flujo recibe doubles. La guarda de
    // peso queda como red defensiva cuando el peso se
    // exigía, no como validación.
    final peso = valores.medidas['peso_kg'];
    final cintura = valores.medidas['cintura_cm'];
    final brazo = valores.medidas['brazo_cm'];
    final muslo = valores.medidas['muslo_cm'];
    if (exigePesoEste && peso == null) {
      if (mounted) {
        mostrarSnack(context, 'El peso es requerido', significado: SignificadoChip.alerta);
      }
      return;
    }
    // 1.28 (M4-A12/R1M4-M17): el formulario aplica los
    // RANGOS cerrados de la casa (kMetricasMedicion) antes
    // de llamar a la RPC.
    // S03-176/185: el mapa es el del diálogo ENTERO (las
    // 7 métricas visibles), sin reenvío oculto.
    final medidasForm = Map<String, double>.from(valores.medidas);
    final errorRango = validarMedicion(medidasForm);
    if (errorRango != null) {
      if (mounted) {
        mostrarSnack(context, errorRango,
            significado: SignificadoChip.alerta);
      }
      return;
    }

    // 1.32 (H-RPC-2): editar una medición que solo tiene
    // identidad local (UUID de la vía de ops) NO va a la RPC
    // de staff: p_medicion_id es bigint y el UUID rebotaba
    // con 400 disfrazado de fallo de conexión. Va por la vía
    // de ops: si su op aún está pendiente en este teléfono se
    // cancela y se encola la corregida (la fila nunca salió);
    // si ya se sincronizó, la corrección entra como fila
    // nueva — el modelo de mediciones es inmutable: una
    // corrección es una fila posterior.
    if (existente != null && existente.idServidor == null) {
      final cidOps = int.tryParse(widget.clienteId);
      if (cidOps == null) {
        if (mounted) {
          mostrarSnack(context,
              'No se pudo guardar la medición.',
              significado: SignificadoChip.error);
        }
        return;
      }
      // 1.50 (A6c-26): cancelación + alta ATÓMICAS (antes:
      // cancelar y luego registrar en awaits sueltos — si el
      // registro fallaba, la única copia local ya murió).
      bool eraPendiente;
      try {
        eraPendiente = await reemplazarMedicionPendiente(
          clienteId: cidOps,
          medicionIdAnterior: existente.idCrudo ?? '',
          // S03-176/185: sin reenvío oculto — el mapa
          // del formulario ya trae las siete métricas
          // tal como quedaron a la vista.
          medidas: medidasForm,
        );
      } catch (e) {
        AppLog.error('progreso', 'guardar_medicion_ops_fallo',
            d: '$e');
        if (mounted) {
          mostrarSnack(context,
              'No se pudo guardar la medición: ${mensajeErrorAmable(e)}',
              significado: SignificadoChip.error);
        }
        return;
      }
      if (mounted) {
        mostrarSnack(
            context,
            eraPendiente
                ? 'Medición actualizada'
                : 'La medición ya estaba sincronizada: la '
                    'corrección quedó registrada como una '
                    'medición nueva.',
            significado: SignificadoChip.exito);
        _cargar();
      }
      return;
    }

    try {
      await Supabase.instance.client
          .rpc('guardar_medicion_staff', params: {
        'p_cliente_id': widget.clienteId,
        'p_peso_kg': peso,
        // S03-176/185: pecho, cadera y grasa salen del
        // formulario VISIBLE (valores.medidas), no de un
        // reenvío oculto del existente.
        'p_grasa_pct': valores.medidas['grasa_pct'],
        'p_pecho_cm': valores.medidas['pecho_cm'],
        'p_cintura_cm': cintura,
        'p_cadera_cm': valores.medidas['cadera_cm'],
        'p_brazo_cm': brazo,
        'p_muslo_cm': muslo,
        'p_notas': notasStr.trim().isEmpty ? null : notasStr.trim(),
        // 1.32 (H-RPC-2): SOLO el id numérico de servidor
        // (idServidor), null al crear. El UUID de la vía de
        // ops jamás viaja aquí: la RPC declara bigint y la
        // tabla viva no tiene columna medicion_id (el
        // comentario de la 1.28 afirmaba el contrato al
        // revés y el UUID rebotaba con 400).
        'p_medicion_id': existente?.idServidor,
          })
          // 1.24 Bloque 4: timeout de escritura (12 s).
          .timeout(const Duration(seconds: 12));
      if (mounted) {
        mostrarSnack(context, 'Medición guardada', significado: SignificadoChip.exito);
        _cargar();
      }
    } catch (e) {
      AppLog.error('progreso', 'guardar_medicion_fallo', d: '$e');
      if (mounted) {
        // 1.39 (Argón M2-16b): el error amable de la casa,
        // como en la vía de ops — antes TODO fallo de la
        // RPC (también un 400 de permiso/validación) se
        // atribuía a «la conexión».
        mostrarSnack(context,
            'No se pudo guardar la medición: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    }
  }

  Future<void> _confirmarEliminar(Medicion m) async {
    if (_dialogoMedicionAbierto) return;
    _dialogoMedicionAbierto = true;
    try {
      await _confirmarEliminarFlujo(m);
    } finally {
      _dialogoMedicionAbierto = false;
    }
  }

  Future<void> _confirmarEliminarFlujo(Medicion m) async {
    // F6-08: confirmación compartida (antes AlertDialog
    // crudo con el botón en Colors.red).
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Eliminar medición',
      // 20×20 T3 · S03-184: la medición se identifica
      // por su FECHA siempre (y el peso cuando lo hay) —
      // antes, sin peso, el mensaje no identificaba cuál
      // se borraba pese a ser irreversible.
      mensaje: 'Se elimina la medición del '
          '${fmtFechaHabana(m.createdAt)}'
          '${m.pesoKg == null ? '' : ' (${_fmt1(m.pesoKg!)} kg)'}. '
          'No se puede deshacer.',
      aceptar: 'Eliminar',
      peligro: true,
    );
    if (!ok || !mounted) return;
    // 1.32 (H-RPC-2): borrar una medición que solo tiene
    // identidad local (UUID de la vía de ops) tampoco va a la
    // RPC (bigint): si su op aún está pendiente aquí, se
    // cancela y la fila desaparece; si ya se sincronizó, aquí
    // aún no tiene su número de servidor y se dice con
    // claridad en vez de disparar una RPC condenada al 400 —
    // con conexión, la lista se repone desde el servidor ya
    // con el id numérico y el borrado sale por la RPC.
    if (m.idServidor == null) {
      final cancelada =
          await cancelarMedicionPendienteSiExiste(m.idCrudo ?? '');
      if (mounted) {
        if (cancelada) {
          mostrarSnack(context, 'Medición eliminada',
              significado: SignificadoChip.exito);
          _cargar();
        } else {
          mostrarSnack(context,
              'Esta medición ya está en el servidor y en este '
              'teléfono aún no tiene su número: conéctate, '
              'actualiza la lista y vuelve a intentarlo.',
              significado: SignificadoChip.alerta);
        }
      }
      return;
    }
    try {
      // 1.32 (B1-H7): la RPC devuelve un BOOLEAN (¿borró de
      // verdad?): un false significa «ya no estaba» (otra
      // sesión la borró) y no puede anunciarse como si se
      // hubiera borrado ahora — la lista se recarga igual
      // para que la fila desaparezca de pantalla.
      final res = await Supabase.instance.client
          .rpc('eliminar_medicion', params: {
            // 1.32 (H-RPC-2): solo el id numérico de servidor.
            'p_medicion_id': m.idServidor,
          })
          // 1.24 Bloque 4: timeout de escritura (12 s).
          .timeout(const Duration(seconds: 12));
      if (mounted) {
        if (res == true) {
          mostrarSnack(context, 'Medición eliminada',
              significado: SignificadoChip.exito);
        } else {
          mostrarSnack(context,
              'Esa medición ya no estaba en el servidor',
              significado: SignificadoChip.alerta);
        }
        _cargar();
      }
    } catch (e) {
      AppLog.error('progreso', 'eliminar_medicion_fallo', d: '$e');
      if (mounted) {
        // 1.39 (Argón M2-16b): idem guardar — error
        // amable, no «la conexión» para todo.
        mostrarSnack(context,
            'No se pudo eliminar la medición: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    }
  }
}

/// 1.29 (Oleada 4, barrido de diálogos): formulario de
/// medición como StatefulWidget DUEÑO de sus cinco
/// controladores, dispuestos en dispose() — el patrón de la
/// casa. Devuelve los textos tecleados por Navigator.pop;
/// cancelar devuelve null. El parseo, los rangos y la RPC
/// siguen en la pestaña, como siempre.
