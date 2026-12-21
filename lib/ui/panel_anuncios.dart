import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../anuncios_admin.dart';
import '../auth.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../tiempo.dart';
import '../version_aviso.dart';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';

import 'app_bar.dart';
import 'componentes.dart';
import 'detalle_anuncio.dart';
import 'diseno.dart';
import 'imagen_anuncio.dart';
import 'markdown_anuncios.dart';
import 'publicador_cache.dart';

/// 1.50 (A10-14·l): timeout del cálculo de alcance —
/// largo y configurable (20–30 s): la estimación no es
/// crítica, pero tampoco puede colgar el editor para
/// siempre.
const Duration kTimeoutAlcanceAnuncio = Duration(seconds: 25);

/// Corrección A2-D3 (auditorías 1.28): parseo tolerante
/// de la ventana de un anuncio. El modelo ya entra
/// saneado por parseAnunciosAdmin, pero un AnuncioAdmin
/// armado a mano (o de una versión vieja) con un ISO
/// ilegible no puede tumbar la pantalla con un
/// DateTime.parse duro: degrada a «sin ventana».
DateTime? _habanaDeIso(String? iso) {
  if (iso == null) return null;
  final f = DateTime.tryParse(iso);
  return f == null ? null : aHabana(f);
}

/// CORR-GINT C-17 (G-INT-12): el payload de la RPC
/// admin_anuncio_guardar, extraído de _guardarReal como
/// función pura para poder fijarlo por test: los
/// parámetros extendidos — p_enviar_push entre ellos —
/// viajan SOLO dentro del bloque de
/// [DatosAnuncio.usaCamposNuevos]; sin campos nuevos el
/// payload es exactamente el de siempre (la firma vieja
/// de la RPC sigue existiendo en servidores sin
/// desplegar y un parámetro de más la haría
/// irreconocible, PGRST202).
Map<String, dynamic> payloadGuardarAnuncio(DatosAnuncio d) {
  return {
    'p_id': d.id,
    'p_titulo': d.titulo,
    'p_cuerpo_md': d.cuerpoMd,
    'p_audiencia': d.audiencia,
    'p_cliente_ids': d.clienteIds,
    'p_descartable': d.descartable,
    'p_desde': d.desdeHabana == null ? null : isoHabana(d.desdeHabana!),
    'p_hasta': d.hastaHabana == null ? null : isoHabana(d.hastaHabana!),
    'p_activo': d.activo,
    // VER-6: la audiencia por versión (con 'todas' la
    // versión va null: el servidor la guarda en null).
    'p_audiencia_version_modo': d.audienciaVersionModo,
    'p_audiencia_version': d.audienciaVersionModo == 'todas'
        ? null
        : d.audienciaVersion,
    // ANUNCIOS J-01/J-02/J-04/J-07: parámetros
    // extendidos SOLO si el formulario usa alguna
    // opción nueva (contrato SQL final,
    // impl_tmp/SQL.md §3). Con el SQL sin
    // desplegar, PostgREST no encuentra la función
    // con esa firma (PGRST202) y se traduce a
    // SERVIDOR_SIN_SOPORTE en vez de fingir un
    // fallo de conexión. RECONCILIA: el contrato
    // usa p_imagen_path (path en el bucket; '' =
    // limpiar la foto — aquí solo se manda cuando
    // el formulario trae path, y NULL conserva).
    // ANUNCIOS P1 (2026-12-01): p_cta_mensaje YA
    // existe — el servidor lo persiste (columna
    // cta_mensaje) y la app de Clientes lo usa como
    // texto prellenado al abrir wa.me, en vez de
    // componer el suyo. Viaja en este mismo bloque
    // extendido: sin el SQL desplegado degrada a
    // SERVIDOR_SIN_SOPORTE como el resto. El tipo
    // CTA viaja en el vocabulario del contrato
    // (ruta_interna|url_https|whatsapp).
    if (d.usaCamposNuevos) ...{
      'p_fijado': d.fijado,
      'p_categoria': d.categoria,
      'p_cta_tipo': ctaTipoServidorDesdeEditor(d.ctaTipo),
      'p_cta_texto': d.ctaTexto,
      'p_cta_destino': d.ctaDestino,
      'p_cta_mensaje': d.ctaMensaje,
      'p_imagen_path': d.imagenPath,
      'p_republicar': d.republicar,
      // G1 (push): el interruptor «Enviar aviso al
      // teléfono» viaja SIEMPRE dentro del bloque
      // extendido (con false el servidor no encola:
      // el parámetro tiene DEFAULT false y la
      // semántica es de la firma nueva completa).
      'p_enviar_push': d.enviarPush,
    },
  };
}

/// 1.28 (M5, ítem fijo — Pieza G del diseño de
/// Anuncios): compositor «Anuncio a clientes» del
/// Panel (módulo «Clientes e invitados»). Crea, edita,
/// retira y borra los anuncios que la app de Clientes
/// muestra en su pantalla principal (visor de la 0.18).
///
/// Todo va por las RPC admin_anuncio_* de Supabase: la
/// guarda es_dueno() vive en el servidor y la app la
/// traduce, no la sustituye. Son operaciones de RED:
/// sin conexión la pantalla lo dice y no finge guardar
/// nada (los anuncios NO se encolan como ops: un
/// anuncio «guardado» offline llegaría tarde y mal).
/// La tarjeta de cada anuncio pinta el cuerpo con el
/// mismo MarkdownBody que verán los clientes.
/// Cargadores inyectables para los tests.
///
/// 1.32 (Oleada 2, Fase 3 — Publicador Unificado): con
/// [embebida] la pantalla es el segmento «Anuncio de
/// portada» del Publicador (sin Scaffold ni FAB: la
/// cabecera y el selector los pone la pantalla madre) y
/// el arranque pinta primero la COPIA LOCAL guardada
/// (Compuerta 3: 0 ms con sello de copia) mientras la
/// red revalida detrás con su timeout de 12 s
/// (Compuerta 4). La copia jamás se disfraza de fresca:
/// si la revalidación falla, la lista queda con el
/// sello «Sin conexión · copia de las HH:MM»; sin
/// copia, el fallo se declara como error, como siempre.
class PanelAnunciosScreen extends StatefulWidget {
  final Future<Map<String, dynamic>> Function()? cargarAnuncios;

  /// ANUNCIOS RECONCILIA P-16 (contrato SQL final):
  /// carga con el filtro del servidor de
  /// admin_anuncios_listar ('activos'|'historico').
  /// Null = la real; en tests, si solo se inyecta
  /// [cargarAnuncios], el cambio de filtro reusa esa
  /// costura (la lista inyectada ya viene filtrada por
  /// el propio test).
  final Future<Map<String, dynamic>> Function(String filtro)?
      cargarAnunciosConFiltro;
  final Future<Map<String, dynamic>> Function(DatosAnuncio datos)?
      guardarAnuncio;
  final Future<Map<String, dynamic>> Function(int id)? borrarAnuncio;
  final Future<List<({int id, String nombre})>> Function()?
      buscarClientes;

  /// ANUNCIOS P-04: estimador de alcance del editor.
  /// Null = el real (RPC de conteo del carril SQL tras
  /// adaptador fino: si la RPC no existe en el servidor,
  /// devuelve null y el editor no muestra alcance).
  final Future<AlcanceAnuncio?> Function(DatosAnuncio datos)?
      estimarAlcance;

  /// ANUNCIOS J-07: adaptadores de la foto del anuncio.
  /// Null = los reales de imagen_anuncio.dart (bucket
  /// «espera contrato SQL»).
  final Future<String?> Function(Uint8List bytes, String ext)?
      subirImagenAnuncio;
  final Future<void> Function(String url)? borrarImagenAnuncio;

  /// ANUNCIOS J-03: productos con stock para el borrador
  /// de «Anunciar llegada». Null = el real (espejo local
  /// de suplementos).
  final Future<List<({String nombre, String precioTexto})>>
      Function()? cargarSuplementosAnuncio;

  /// Se monta dentro del Publicador Unificado.
  final bool embebida;

  /// Costuras de la copia local (tests); null = las
  /// reales de publicador_cache sobre preferencias.
  final Future<CopiaAnuncios?> Function()? leerCopia;
  final Future<void> Function(Map<String, dynamic> json)?
      guardarCopia;

  const PanelAnunciosScreen({
    super.key,
    this.cargarAnuncios,
    this.cargarAnunciosConFiltro,
    this.guardarAnuncio,
    this.borrarAnuncio,
    this.buscarClientes,
    this.estimarAlcance,
    this.subirImagenAnuncio,
    this.borrarImagenAnuncio,
    this.cargarSuplementosAnuncio,
    this.embebida = false,
    this.leerCopia,
    this.guardarCopia,
  });

  @override
  State<PanelAnunciosScreen> createState() =>
      _PanelAnunciosScreenState();
}

class _PanelAnunciosScreenState extends State<PanelAnunciosScreen> {
  bool _cargando = true;
  bool _falloCarga = false;
  // 1.36 H-C2 (136-970): el «resolviendo» es POR
  // TARJETA (antes un bool único apagaba los botones de
  // TODAS mientras una sola resolvía).
  final Set<int> _resolviendoIds = {};
  bool _editando = false;
  List<AnuncioAdmin> _anuncios = const [];
  // ANUNCIOS P-16: filtro del panel (Activos / Histórico)
  // y guarda de generación de _cargar.
  bool _verHistorico = false;
  int _genCarga = 0;

  /// RECONCILIA P-16 (contrato SQL final): el filtro
  /// que se pide al servidor en admin_anuncios_listar
  /// (p_filtro): 'activos' al abrir (la vista por
  /// defecto del panel) y 'historico' al tocar el chip.
  /// El servidor acota esos dos filtros a 200 por
  /// defecto; el corte local por estado/expiración de
  /// P-16 sigue aplicando sobre lo bajado.
  String _filtroServidor = 'activos';

  /// 1.32 (Fase 3, Compuerta 3): la copia local pintada
  /// al abrir. [_horaCopia] != null = lo pintado salió
  /// de la copia; [_copiaSinRevalidar] = la red aún no
  /// ha confirmado esos datos (el sello se enseña);
  /// [_revalidando] = la confirmación está en curso
  /// (el sello dice «actualizando…»; si la red falla,
  /// pasa a «Sin conexión · copia de las HH:MM»).
  DateTime? _horaCopia;
  bool _copiaSinRevalidar = false;
  // P-GES-67: caché de la última lista buena por vista
  // (activos/histórico): cambiar de vista pinta al
  // instante la anterior conocida y revalida detrás, sin
  // perder lo que se estaba mirando.
  final Map<String, List<AnuncioAdmin>> _cacheVistas = {};
  bool _revalidando = false;

  @override
  void initState() {
    super.initState();
    if (AuthService().isOwner) _arrancar();
  }

  /// Arranque en dos tiempos (Compuertas 3 y 4): la
  /// copia local pinta primero, sin esperar red; la
  /// red revalida detrás. Sin copia, el arranque es el
  /// de siempre (spinner → lista o error declarado).
  Future<void> _arrancar() async {
    try {
      final copia = await (widget.leerCopia ??
          () => leerCopiaAnuncios(AuthService().telegramId))();
      if (copia != null && mounted) {
        setState(() {
          _anuncios = parseAnunciosAdmin(copia.json);
          _cargando = false;
          _horaCopia = copia.hora;
          _copiaSinRevalidar = true;
          _revalidando = true;
        });
      }
    } catch (_) {
      // La copia nunca es un punto de fallo: sin ella,
      // la carga de red de siempre.
    }
    await _cargar(desdeArranque: true);
  }

  /// Persiste la copia tras una carga verificada. Sin
  /// await en el llamador y sin lanzar jamás: perder
  /// la copia no es un error de la pantalla.
  Future<void> _persistirCopia(Map<String, dynamic> json) async {
    try {
      await (widget.guardarCopia ??
          (j) => guardarCopiaAnuncios(
              AuthService().telegramId, j))(json);
    } catch (_) {}
  }

  Future<Map<String, dynamic>> _cargarReal() =>
      _cargarRealConFiltro(_filtroServidor);

  /// RECONCILIA P-16: admin_anuncios_listar(p_filtro,
  /// p_limite) del contrato SQL final. Contra un
  /// servidor SIN el SQL (firma vieja sin parámetros),
  /// PostgREST responde PGRST202: se reintenta SIN
  /// parámetros (el comportamiento de siempre) y el
  /// corte local separa las vistas — degradación sin
  /// romper el panel en campo.
  Future<Map<String, dynamic>> _cargarRealConFiltro(
      String filtro) async {
    try {
      final res = await Supabase.instance.client
          .rpc('admin_anuncios_listar',
              params: {'p_filtro': filtro, 'p_limite': null})
          .timeout(const Duration(seconds: 12));
      if (res is Map) return Map<String, dynamic>.from(res);
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202') rethrow;
      final res = await Supabase.instance.client
          .rpc('admin_anuncios_listar')
          .timeout(const Duration(seconds: 12));
      if (res is Map) return Map<String, dynamic>.from(res);
    }
    // Una respuesta que no es un mapa es un fallo, no
    // «sin anuncios» (misma regla que Premios/Comunidad).
    throw StateError(
        'admin_anuncios_listar: respuesta no es un mapa');
  }

  /// La carga que usa _cargar: la costura con filtro si
  /// está inyectada; si no, la inyectada simple (tests) o
  /// la real con el filtro vigente.
  Future<Map<String, dynamic>> _cargarSegunCostura() {
    final conFiltro = widget.cargarAnunciosConFiltro;
    if (conFiltro != null) return conFiltro(_filtroServidor);
    final simple = widget.cargarAnuncios;
    if (simple != null) return simple();
    return _cargarReal();
  }

  /// Cambio de vista Activos/Histórico: fija el filtro
  /// del servidor y recarga pidiéndolo (la guarda de
  /// generación de _cargar descarta respuestas viejas).
  void _recargarConFiltro(String filtro) {
    _filtroServidor = filtro;
    setState(() => _verHistorico = filtro == 'historico');
    // P-GES-67: si esta vista ya tuvo una lista buena, se
    // pinta AL INSTANTE y la recarga revalida detrás
    // (cambio de vista sin perder la anterior).
    final cacheada = _cacheVistas[filtro];
    if (cacheada != null) {
      setState(() {
        _anuncios = cacheada;
        _cargando = false;
        _falloCarga = false;
      });
      unawaited(_cargar(conservarLista: true));
      return;
    }
    unawaited(_cargar());
  }

  Future<Map<String, dynamic>> _guardarReal(DatosAnuncio d) async {
    try {
      final res = await Supabase.instance.client.rpc(
        'admin_anuncio_guardar',
        // C-17: el payload vive en la función pura
        // payloadGuardarAnuncio (fijada por test).
        params: payloadGuardarAnuncio(d),
      ).timeout(const Duration(seconds: 12));
      if (res is Map) return Map<String, dynamic>.from(res);
      // A10-15·l (SOL): una respuesta que no es un mapa es
      // un FALLO, no un éxito vacío — devolver {} dejaba a
      // _guardarVerificado fuera de su comprobación
      // post-fallo y la fila local quedaba sin respaldo en
      // el servidor creyéndose guardada (la misma regla
      // que _cargarRealConFiltro ya aplica al listar).
      throw StateError(
          'admin_anuncio_guardar: respuesta no es un mapa');
    } on PostgrestException catch (e) {
      if (d.usaCamposNuevos && e.code == 'PGRST202') {
        return {'ok': false, 'error': 'SERVIDOR_SIN_SOPORTE'};
      }
      rethrow;
    }
  }

  /// ANUNCIOS P-04 — adaptador fino del alcance:
  /// «espera contrato SQL» (impl_tmp/SQL.md). Llama a la
  /// RPC de conteo admin_anuncio_alcance; CUALQUIER
  /// fallo (la RPC aún no existe, sin red) devuelve
  /// null: el editor no muestra el alcance y no se
  /// rompe nada.
  Future<AlcanceAnuncio?> _estimarAlcanceReal(DatosAnuncio d) async {
    try {
      // 1.50 (A10-14·l): timeout LARGO y configurable
      // (kTimeoutAlcanceAnuncio, 25 s). Antes no había
      // ninguno a propósito (un Timer de timeout quedaba
      // pendiente en tests fake-async sin la costura del
      // estimador) y el resquicio real era peor: si la RPC
      // nunca volvía, _calculandoAlcance quedaba en true
      // para siempre en producción. El timeout vive SOLO
      // en este estimador real — los tests con estimador
      // inyectado no lo crean — y al vencer NO se traga
      // como «sin alcance»: sube como TimeoutException
      // para que el editor conserve el alcance previo y
      // ofrezca reintentar (ver _actualizarAlcance).
      final res = await Supabase.instance.client.rpc(
        'admin_anuncio_alcance',
        params: {
          'p_audiencia': d.audiencia,
          'p_cliente_ids': d.clienteIds,
          'p_audiencia_version_modo': d.audienciaVersionModo,
          'p_audiencia_version': d.audienciaVersionModo == 'todas'
              ? null
              : d.audienciaVersion,
        },
      ).timeout(kTimeoutAlcanceAnuncio);
      return parseAlcanceAnuncio(res);
    } on TimeoutException {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> _borrarReal(int id) async {
    final res = await Supabase.instance.client.rpc(
      'admin_anuncio_borrar',
      params: {'p_id': id},
    ).timeout(const Duration(seconds: 12));
    if (res is Map) return Map<String, dynamic>.from(res);
    // A10-15·l: no-Map también es fallo al borrar (el
    // llamador ya lo captura y avisa «no se aplicó»).
    throw StateError(
        'admin_anuncio_borrar: respuesta no es un mapa');
  }

  /// ANUNCIOS J-03: los suplementos con stock del espejo
  /// local, para el borrador de llegada.
  Future<List<({String nombre, String precioTexto})>>
      _suplementosReal() async {
    final filas = await LocalDb.instance.allMirror('suplementos');
    final out = <({String nombre, String precioTexto})>[];
    for (final s in filas) {
      final stock = (s['stock'] as num?)?.toInt() ?? 0;
      if (stock <= 0) continue;
      final precio = (s['precio_oficial'] as num?)?.toDouble() ??
          (s['precio'] as num?)?.toDouble() ??
          0;
      final moneda = LocalDb.monedaDe(s);
      final precioTexto = precio == precio.roundToDouble()
          ? '${precio.toInt()} $moneda'
          : '${precio.toStringAsFixed(2)} $moneda';
      out.add((
        nombre: '${s['nombre'] ?? 'Suplemento'}',
        precioTexto: precioTexto,
      ));
    }
    out.sort((a, b) => a.nombre.compareTo(b.nombre));
    return out;
  }

  /// ANUNCIOS J-03 (decisión de Jc: borrador en 1 toque):
  /// elige los productos que llegaron y abre el editor
  /// PRELLENADO como BORRADOR (no publicado, ventana de
  /// 7 días, botón a la Vitrina). NADA se publica hasta
  /// que el dueño confirma y guarda en el editor.
  ///
  /// DECISIÓN DE CARRIL (con evidencia): el botón vive
  /// en el Panel de Anuncios y no en la ficha del
  /// suplemento — el editor y su guardado verificado
  /// son privados de esta pantalla; el flujo de
  /// entradas (ajuste de stock en detalle_suplemento)
  /// no tiene acceso a ellos sin duplicar la ruta de
  /// guardado RPC.
  Future<void> _anunciarLlegada() async {
    if (_editando) return;
    final elegidos = await showDialog<
        List<({String nombre, String precioTexto})>>(
      context: context,
      builder: (_) => _DialogoAnunciarLlegada(
        cargar: widget.cargarSuplementosAnuncio ?? _suplementosReal,
      ),
    );
    if (elegidos == null || elegidos.isEmpty || !mounted) return;
    final cuerpo = StringBuffer(
        'Ya llegó mercancía nueva al gym:\n');
    for (final p in elegidos) {
      cuerpo.writeln('\n- **${p.nombre}** — ${p.precioTexto}');
    }
    cuerpo.write('\nPasa por la Vitrina de la app o por '
        'el gym y reserva el tuyo: el stock es limitado.');
    final borrador = DatosAnuncio(
      id: null,
      titulo: '¡Llegó mercancía nueva!',
      cuerpoMd: cuerpo.toString(),
      audiencia: 'todos',
      clienteIds: const [],
      descartable: true,
      desdeHabana: null,
      hastaHabana: ahoraHabana().add(const Duration(days: 7)),
      // Borrador: nace NO publicado; el dueño confirma.
      activo: false,
      ctaTipo: 'pantalla',
      ctaTexto: 'Ver en la Vitrina',
      ctaDestino: 'vitrina',
    );
    _editando = true;
    try {
      final hecho = await showDialog<bool>(
        context: context,
        builder: (_) => _DialogoEditorAnuncio(
          inicial: null,
          borrador: borrador,
          buscarClientes: widget.buscarClientes ?? _buscarReal,
          guardar: _guardarVerificado,
          estimarAlcance:
              widget.estimarAlcance ?? _estimarAlcanceReal,
          subirImagen:
              widget.subirImagenAnuncio ?? subirImagenAnuncioReal,
        ),
      );
      if (hecho == true && mounted) {
        mostrarSnack(context, 'Anuncio guardado',
            significado: SignificadoChip.exito);
        // A10-22·l: recarga conservando la lista visible
        // (crear/editar/borrar usan conservarLista, como el
        // resto de la pantalla; sin ella la lista se perdía
        // tras el spinner y un fallo la dejaba en error).
        await _cargar(conservarLista: true);
      }
    } finally {
      _editando = false;
    }
  }

  /// Los clientes elegibles para la audiencia
  /// «específicos»: el espejo local, sin eliminados
  /// (los ids son los de la ficha, los mismos que la
  /// app de Clientes resuelve por su token).
  Future<List<({int id, String nombre})>> _buscarReal() async {
    final filas = await listaClientes('');
    final out = <({int id, String nombre})>[];
    for (final m in filas) {
      if (esClienteEliminado(m)) continue;
      // 1.39 (Argón M6, nota menor): las cuentas de prueba
      // de Jc tampoco son audiencia de un anuncio real —
      // el selector usa el mismo criterio de las bandejas.
      if (esClienteDePrueba(m)) continue;
      final id = (m['id'] as num?)?.toInt() ??
          int.tryParse('${m['id'] ?? ''}');
      if (id == null) continue;
      out.add((id: id, nombre: '${m['nombre'] ?? 'Cliente'}'));
    }
    out.sort((a, b) => a.nombre.compareTo(b.nombre));
    return out;
  }

  /// [desdeArranque] con copia pintada: la revalidación
  /// NO vuelve al spinner (la copia ya está en pantalla)
  /// y un fallo NO se declara error — la copia se queda
  /// con su sello «Sin conexión». En cualquier otro
  /// caso, el comportamiento es el histórico: spinner y
  /// error declarado (error ≠ vacío, jamás).
  Future<void> _cargar(
      {bool desdeArranque = false, bool conservarLista = false}) async {
    // ANUNCIOS P-16 (adjudicación AN-11c): guarda de
    // generación — si otra carga más nueva ya aterrizó,
    // esta respuesta vieja se descarta y no la pisa.
    final gen = ++_genCarga;
    final filtroPedido = _filtroServidor;
    final conCopia =
        (desdeArranque && _horaCopia != null) || conservarLista;
    if (conCopia) {
      setState(() => _revalidando = true);
    } else {
      setState(() {
        _cargando = true;
        _falloCarga = false;
      });
    }
    void fallo() {
      _cargando = false;
      _revalidando = false;
      if (conCopia) {
        _copiaSinRevalidar = true;
      } else {
        _falloCarga = true;
      }
    }

    try {
      final json = await _cargarSegunCostura();
      if (!mounted || gen != _genCarga) return;
      if (json['ok'] != true) {
        setState(fallo);
        return;
      }
      unawaited(_persistirCopia(json));
      setState(() {
        _anuncios = parseAnunciosAdmin(json);
        // P-GES-67: la lista buena queda en la caché de
        // su vista para el próximo cambio.
        _cacheVistas[filtroPedido] = _anuncios;
        _cargando = false;
        _revalidando = false;
        _copiaSinRevalidar = false;
        _horaCopia = null;
      });
    } catch (_) {
      if (mounted && gen == _genCarga) setState(fallo);
    }
  }

  /// Corrección A4-D4 (auditorías 1.28): guardar con
  /// comprobación tras un fallo de transporte. Una
  /// excepción de la RPC puede ser un timeout con la
  /// escritura YA aplicada en el servidor (la respuesta
  /// se perdió en la red): afirmar «no se guardó»
  /// empujaba al dueño a crear el anuncio OTRA vez y
  /// quedaban dos publicados. Ante la excepción se
  /// recarga la lista y se comprueba:
  /// - el guardado SÍ aterrizó → se devuelve ok (el
  ///   flujo sigue como un éxito normal);
  /// - la lista cargó y el guardado NO está → se
  ///   relanza la excepción (el «no se guardó» del
  ///   llamador ya es cierto);
  /// - ni la comprobación pudo cargar → se devuelve el
  ///   código SIN_CONFIRMAR: el aviso dice la verdad
  ///   (no se sabe; revisa la lista antes de repetir).
  Future<Map<String, dynamic>> _guardarVerificado(
      DatosAnuncio d) async {
    try {
      return await (widget.guardarAnuncio ?? _guardarReal)(d);
    } catch (_) {
      final List<AnuncioAdmin> lista;
      try {
        final json =
            await (widget.cargarAnuncios ?? _cargarReal)();
        if (json['ok'] != true) {
          return {'ok': false, 'error': 'SIN_CONFIRMAR'};
        }
        lista = parseAnunciosAdmin(json);
      } catch (_) {
        return {'ok': false, 'error': 'SIN_CONFIRMAR'};
      }
      if (_guardadoReflejado(lista, d)) return {'ok': true};
      // P-GES-67: la prueba de reflejo no puede quedarse
      // en la vista vigente — un anuncio guardado como
      // borrador (inactivo) NO sale en el filtro «activos»
      // (que el servidor además acota a 200), y uno activo
      // puede quedar más allá del corte de 200 del
      // histórico. Sin esta segunda mirada, un guardado
      // que SÍ aterrizó se declaraba «no se guardó» y el
      // dueño lo creaba otra vez. Solo en la vía real (sin
      // costuras de test inyectadas).
      if (widget.cargarAnuncios == null &&
          widget.cargarAnunciosConFiltro == null) {
        try {
          final otroFiltro =
              _filtroServidor == 'activos' ? 'historico' : 'activos';
          final json2 = await _cargarRealConFiltro(otroFiltro);
          if (json2['ok'] == true &&
              _guardadoReflejado(parseAnunciosAdmin(json2), d)) {
            return {'ok': true};
          }
        } catch (_) {
          // La segunda mirada tampoco pudo: manda el
          // desenlace de la primera (rethrow de abajo).
        }
      }
      rethrow;
    }
  }

  /// ¿La lista recién cargada ya refleja el guardado
  /// [d]? En una edición: la fila con su id trae TODOS
  /// los campos nuevos. En una creación: hay un anuncio
  /// con TODOS los campos iguales cuyo id NO estaba en
  /// la lista que la pantalla tenía (un duplicado
  /// idéntico preexistente no cuenta como prueba: la
  /// prueba es que apareció uno nuevo).
  /// 1.39 (Argón M6-05): la comparación campo a campo
  /// vive en [anuncioReflejaGuardado] — antes la edición
  /// solo miraba cuerpo+activo y un cambio de audiencia,
  /// destinatarios o ventana que no aterrizó se
  /// declaraba «guardado» en falso.
  bool _guardadoReflejado(List<AnuncioAdmin> lista, DatosAnuncio d) {
    final desdeIso =
        d.desdeHabana == null ? null : isoHabana(d.desdeHabana!);
    final hastaIso =
        d.hastaHabana == null ? null : isoHabana(d.hastaHabana!);
    bool refleja(AnuncioAdmin a) => anuncioReflejaGuardado(
          actual: a,
          enviado: d,
          desdeIsoEnviado: desdeIso,
          hastaIsoEnviado: hastaIso,
        );
    if (d.id != null) {
      for (final a in lista) {
        if (a.id == d.id) return refleja(a);
      }
      return false;
    }
    final previos = {for (final a in _anuncios) a.id};
    return lista.any((a) => !previos.contains(a.id) && refleja(a));
  }

  /// [comoCopia] (ANUNCIOS J-08, «Duplicar»): el editor
  /// se abre prellenado con el anuncio pero guarda como
  /// uno NUEVO (sin publicar nada hasta que el dueño
  /// guarda).
  Future<void> _editar(AnuncioAdmin? inicial,
      {bool comoCopia = false}) async {
    if (_editando) return;
    _editando = true;
    try {
      // ANUNCIOS J-01: el otro fijado (máximo 1), si lo
      // hay y no es el que se está editando.
      AnuncioAdmin? otroFijado;
      for (final x in _anuncios) {
        if (x.fijado && x.id != inicial?.id) {
          otroFijado = x;
          break;
        }
      }
      final hecho = await showDialog<bool>(
        context: context,
        builder: (_) => _DialogoEditorAnuncio(
          inicial: inicial,
          buscarClientes: widget.buscarClientes ?? _buscarReal,
          guardar: _guardarVerificado,
          estimarAlcance:
              widget.estimarAlcance ?? _estimarAlcanceReal,
          otroFijadoTitulo: otroFijado == null
              ? null
              : (otroFijado.titulo ?? 'Sin título'),
          subirImagen:
              widget.subirImagenAnuncio ?? subirImagenAnuncioReal,
          esCopia: comoCopia,
        ),
      );
      if (hecho == true && mounted) {
        mostrarSnack(context, 'Anuncio guardado',
            significado: SignificadoChip.exito);
        await _cargar(conservarLista: true);
      }
    } finally {
      _editando = false;
    }
  }

  /// Retirar (activo=false) o reactivar un anuncio sin
  /// abrir el editor: viaja por la misma RPC de guardado
  /// con la foto completa del anuncio.
  Future<void> _alternarActivo(AnuncioAdmin a) async {
    if (_resolviendoIds.contains(a.id)) return;
    // ANUNCIOS P-02: con la ventana guardada ilegible,
    // alternar la pisaría con null en silencio. Se
    // bloquea con aviso: se corrige desde el editor.
    if (_ventanaIlegible(a)) {
      _avisar('La ventana de este anuncio tiene una fecha '
          'no válida: edítalo para corregirla antes de '
          '${a.activo ? 'retirarlo' : 'reactivarlo'}.');
      return;
    }
    setState(() => _resolviendoIds.add(a.id));
    // A10-21·l: foto de la generación y el filtro al
    // arrancar — si una recarga o un cambio de vista mandó
    // mientras el guardado volaba, el reflejo optimista NO
    // se aplica sobre la lista nueva (pisaría el toggle o
    // resetearía el filtro vigente): se recarga y manda la
    // foto fresca.
    final genAlAlternar = _genCarga;
    final filtroAlAlternar = _filtroServidor;
    try {
      final res =
          await _guardarVerificado(_datosDe(a, activo: !a.activo));
      if (!mounted) return;
      if (res['ok'] == true) {
        if (genAlAlternar != _genCarga ||
            filtroAlAlternar != _filtroServidor) {
          unawaited(_cargar(conservarLista: true));
          mostrarSnack(
              context,
              !a.activo ? 'Anuncio publicado' : 'Anuncio retirado',
              significado: SignificadoChip.exito);
          return;
        }
        setState(() {
          _anuncios = [
            for (final x in _anuncios)
              if (x.id == a.id) x.conActivo(!a.activo) else x,
          ];
        });
        // ANUNCIOS P-02: la copia local del panel también
        // se actualiza (antes quedaba con el estado
        // anterior hasta la próxima revalidación).
        unawaited(
            _persistirCopia(jsonListaAnunciosAdmin(_anuncios)));
        mostrarSnack(
            context,
            !a.activo ? 'Anuncio publicado' : 'Anuncio retirado',
            significado: SignificadoChip.exito);
      } else {
        _avisar(mensajeErrorAnuncio(res['error']?.toString()));
      }
    } catch (_) {
      if (mounted) {
        _avisar('Sin conexión: el cambio no se aplicó.');
      }
    } finally {
      if (mounted) setState(() => _resolviendoIds.remove(a.id));
    }
  }

  Future<void> _borrar(AnuncioAdmin a) async {
    if (_resolviendoIds.contains(a.id)) return;
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Borrar anuncio',
      mensaje: 'Se borra el anuncio'
          '${a.titulo != null ? ' «${a.titulo}»' : ''} '
          'del servidor. No se puede deshacer (retirarlo '
          'sí es reversible).',
      aceptar: 'Borrar',
      peligro: true,
    );
    if (!ok || !mounted) return;
    setState(() => _resolviendoIds.add(a.id));
    try {
      final res =
          await (widget.borrarAnuncio ?? _borrarReal)(a.id);
      if (!mounted) return;
      if (res['ok'] == true) {
        mostrarSnack(context, 'Anuncio borrado',
            significado: SignificadoChip.exito);
        // ANUNCIOS J-07: si el anuncio tenía foto, se
        // intenta borrar también el objeto del bucket
        // (el adaptador traga sus propios fallos).
        // YUNQUE 1.40 (B-1): un anuncio DUPLICADO comparte
        // el mismo objeto que su original — si otro
        // anuncio de la lista lo sigue referenciando, el
        // objeto NO se borra: el superviviente quedaría
        // con su imagen_path colgando y sin foto.
        // A10-20·l + ADJ-150-11 (ACOTADA): la comprobación
        // consulta el CONJUNTO COMPLETO, no solo la vista
        // activa: la vista vigente + las vistas cacheadas +
        // (en la vía real) la otra vista cargada del
        // servidor. Si la otra vista no se puede consultar,
        // la imagen NO se borra (queda huérfana, que es el
        // desenlace seguro, antes que dejar sin foto a un
        // duplicado superviviente).
        if (a.imagenPath != null) {
          final rutasConjunto = <String?>[
            for (final x in _anuncios)
              if (x.id != a.id) x.imagenPath,
            for (final vista in _cacheVistas.values)
              for (final x in vista)
                if (x.id != a.id) x.imagenPath,
          ];
          var conjuntoCompleto = true;
          if (widget.cargarAnuncios == null &&
              widget.cargarAnunciosConFiltro == null) {
            try {
              final otroFiltro =
                  _filtroServidor == 'activos' ? 'historico' : 'activos';
              final jsonOtro =
                  await _cargarRealConFiltro(otroFiltro);
              if (jsonOtro['ok'] == true) {
                rutasConjunto.addAll(parseAnunciosAdmin(jsonOtro)
                    .where((x) => x.id != a.id)
                    .map((x) => x.imagenPath));
              } else {
                conjuntoCompleto = false;
              }
            } catch (_) {
              conjuntoCompleto = false;
            }
          }
          if (conjuntoCompleto &&
              !imagenAnuncioCompartida(rutasConjunto, a.imagenPath!)) {
            unawaited((widget.borrarImagenAnuncio ??
                borrarImagenAnuncioReal)(a.imagenPath!));
          }
        }
        await _cargar(conservarLista: true);
      } else {
        _avisar(mensajeErrorAnuncio(res['error']?.toString()));
      }
    } catch (_) {
      if (mounted) {
        _avisar('Sin conexión: el anuncio no se borró.');
      }
    } finally {
      if (mounted) setState(() => _resolviendoIds.remove(a.id));
    }
  }

  DatosAnuncio _datosDe(AnuncioAdmin a, {required bool activo}) {
    return DatosAnuncio(
      id: a.id,
      titulo: a.titulo,
      cuerpoMd: a.cuerpoMd,
      audiencia: a.audiencia,
      clienteIds: a.clienteIds,
      descartable: a.descartable,
      desdeHabana: _habanaDeIso(a.desde),
      hastaHabana: _habanaDeIso(a.hasta),
      activo: activo,
      // ANUNCIOS P-02 (adjudicación AN-01, ALTA): el
      // filtro por versión TAMBIÉN viaja. Sin esto,
      // Retirar/Reactivar re-guardaba el anuncio con el
      // modelo por defecto ('todas'/null) y la RPC
      // sobrescribía el filtro en la fila: un aviso
      // «solo versiones antiguas» pasaba a llegar a
      // TODOS mientras el panel seguía mostrando el
      // filtro viejo (conActivo sí lo conservaba).
      audienciaVersionModo: a.audienciaVersionModo,
      audienciaVersion: a.audienciaVersion,
      // ANUNCIOS J-01/J-02/J-07: Retirar/Reactivar tampoco
      // pisa los campos nuevos que la fila ya trae.
      fijado: a.fijado,
      categoria: a.categoria,
      ctaTipo: a.ctaTipo,
      ctaTexto: a.ctaTexto,
      ctaDestino: a.ctaDestino,
      ctaMensaje: a.ctaMensaje,
      imagenPath: a.imagenPath,
    );
  }

  /// ANUNCIOS P-02: ¿la ventana guardada es ilegible?
  /// Alternar con una ventana corrupta la pisaría con
  /// null en silencio (_habanaDeIso degrada a null):
  /// se bloquea y se avisa, como hace el editor.
  bool _ventanaIlegible(AnuncioAdmin a) =>
      (a.desde != null && _habanaDeIso(a.desde) == null) ||
      (a.hasta != null && _habanaDeIso(a.hasta) == null);

  void _avisar(String texto) {
    mostrarSnack(context, texto,
        significado: SignificadoChip.error);
  }

  String _ventanaTexto(AnuncioAdmin a) {
    String? fmt(String iso) {
      final h = _habanaDeIso(iso);
      if (h == null) return null;
      return fechaHoraCortaAnuncio(h);
    }

    if (a.desde == null && a.hasta == null) {
      return 'Sin ventana: visible hasta retirarlo';
    }
    final d = a.desde == null ? null : fmt(a.desde!);
    final h = a.hasta == null ? null : fmt(a.hasta!);
    if ((a.desde != null && d == null) ||
        (a.hasta != null && h == null)) {
      // Corrección A2-D3: una ventana ilegible se DICE,
      // no tumba la tarjeta (y el anuncio sigue pudiendo
      // editarse o borrarse).
      return 'Ventana con una fecha no válida: '
          'edítalo para corregirla';
    }
    if (d != null && h != null) return 'Del $d al $h';
    if (d != null) return 'Desde el $d';
    return 'Hasta el $h';
  }

  @override
  Widget build(BuildContext context) {
    // Guarda defensiva de dueño (patrón de Comunidad y
    // Premios): la tarjeta solo vive en el Panel y la
    // RPC exige es_dueno() en el servidor.
    if (!AuthService().isOwner) {
      if (widget.embebida) {
        return const Center(
            child: Text('Solo el dueño publica anuncios.'));
      }
      return Scaffold(
        appBar: appBarIron( 'Anuncio a clientes'),
        body: const Center(
            child:
                Text('Solo el dueño publica anuncios.')),
      );
    }
    if (widget.embebida) {
      // Segmento del Publicador: la cabecera la pone la
      // pantalla madre; el «Nuevo anuncio» del FAB vive
      // aquí como botón de la fila superior.
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                AppEspacio.md, AppEspacio.lg, 0),
            child: Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                // F2E-22: crear no se apaga porque UNA
                // tarjeta esté resolviendo (la guarda es
                // por-tarjeta, como el propio código decide).
                onPressed: () => _editar(null),
                icon: const Icon(Icons.campaign_rounded,
                    size: 18),
                label: const Text('Nuevo anuncio'),
              ),
            ),
          ),
          Expanded(child: _cuerpo()),
        ],
      );
    }
    return Scaffold(
      appBar: appBarIron( 'Anuncio a clientes'),
      body: _cuerpo(),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _editar(null),
        icon: const Icon(Icons.campaign_rounded),
        label: const Text('Nuevo anuncio'),
      ),
    );
  }

  Widget _cuerpo() {
    if (_cargando) {
      return const EstadoCargando(texto: 'Cargando anuncios…');
    }
    if (_falloCarga) {
      return EstadoVacio(
        icono: Icons.cloud_off_rounded,
        titulo: 'No se pudieron cargar los anuncios.',
        subtitulo: 'Los anuncios viven en el servidor: '
            'hace falta conexión.',
        textoAccion: 'Reintentar',
        onAccion: _cargar,
      );
    }
    // ANUNCIOS P-16: el listado se construye con
    // ListView.builder (antes ListView(children:) armaba
    // TODAS las tarjetas con su MarkdownBody de golpe) y
    // el filtro Activos / Histórico separa lo vigente de
    // lo retirado o expirado.
    final ahora = ahoraUtcReal();
    bool esHistorico(AnuncioAdmin a) =>
        !a.activo || a.estadoEn(ahora) == 'expirado';
    final visibles = [
      for (final a in _anuncios)
        if (esHistorico(a) == _verHistorico) a,
    ];
    return RefrescoIron(
      onRefresh: _cargar,
      child: ListView.builder(
        padding: const EdgeInsets.all(AppEspacio.lg),
        itemCount: visibles.length + 2,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1.32 (Fase 3): el sello de la copia —
                // solo mientras lo pintado es la copia sin
                // revalidar; con el dato fresco desaparece.
                if (_copiaSinRevalidar && _horaCopia != null) ...[
                  SelloCopiaPublicador(
                    hora: _horaCopia!,
                    actualizando: _revalidando,
                  ),
                  const SizedBox(height: 12),
                ],
                // F2E-22: la entrada ordena — filtro y
                // primer anuncio antes que la explicación
                // permanente; los chips con 48 dp de toque.
                Row(
                  children: [
                    SizedBox(
                      height: 48,
                      child: ChoiceChip(
                        label: const Text('Activos'),
                        selected: !_verHistorico,
                        onSelected: (_) =>
                            _recargarConFiltro('activos'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 48,
                      child: ChoiceChip(
                        label: const Text('Histórico'),
                        selected: _verHistorico,
                        onSelected: (_) =>
                            _recargarConFiltro('historico'),
                      ),
                    ),
                    const Spacer(),
                    // ANUNCIOS J-03: borrador de llegada en
                    // 1 toque (abre el editor prellenado, sin
                    // publicar nada por sí solo).
                    OutlinedButton.icon(
                      onPressed: _anunciarLlegada,
                      icon: const Icon(Icons.inventory_2_rounded,
                          size: 18),
                      label: const Text('Anunciar llegada'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                // F2E-22: con copia sin revalidar manda el
                // sello; la explicación permanente no repite
                // el mismo hecho de frescura.
                if (!_copiaSinRevalidar)
                  const Text(
                    'El anuncio aparece en la pantalla '
                    'principal de la app de Clientes, tal como '
                    'se ve en cada tarjeta. Se guarda en el '
                    'servidor al momento: sin conexión no se '
                    'puede crear ni cambiar.',
                    style: AppTexto.secundario,
                  ),
                const SizedBox(height: 12),
                if (visibles.isEmpty)
                  EstadoVacio(
                    icono: Icons.campaign_rounded,
                    titulo: _anuncios.isEmpty
                        ? 'Sin anuncios todavía.'
                        : (_verHistorico
                            ? 'Sin anuncios en el histórico.'
                            : 'Sin anuncios activos.'),
                    subtitulo: _anuncios.isEmpty
                        ? 'Crea el primero con «Nuevo '
                            'anuncio»: mantenimiento, novedades, '
                            'avisos del gym.'
                        : (_verHistorico
                            ? 'Aquí caen los retirados y los '
                                'que ya expiraron.'
                            : 'Los retirados y expirados están '
                                'en «Histórico».'),
                    textoAccion: _anuncios.isEmpty
                        ? null
                        : (_verHistorico
                            ? 'Ver activos'
                            : 'Ver histórico'),
                    onAccion: _anuncios.isEmpty
                        ? null
                        : () => _recargarConFiltro(
                            _verHistorico ? 'activos' : 'historico'),
                  ),
              ],
            );
          }
          if (i == visibles.length + 1) {
            return const SizedBox(height: 64);
          }
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _tarjetaAnuncio(visibles[i - 1]),
          );
        },
      ),
    );
  }

  Widget _tarjetaAnuncio(AnuncioAdmin a) {
    // P-GES-67: la fila pinta la FASE CERRADA del anuncio
    // (faseDeAnuncio, con su palabra), no la cadena cruda
    // de estadoEn interpretada aquí.
    final fase = faseDeAnuncio(a, ahoraUtcReal());
    final (chipTexto, chipSignificado) = switch (fase) {
      FaseAnuncio.visible => (fase.palabra, SignificadoChip.exito),
      // ANUNCIOS P-19: ventana corrupta = alerta, no verde.
      FaseAnuncio.ventanaInvalida =>
        (fase.palabra, SignificadoChip.alerta),
      FaseAnuncio.programado => (fase.palabra, SignificadoChip.alerta),
      FaseAnuncio.expirado => (fase.palabra, SignificadoChip.neutral),
      FaseAnuncio.retirado => (fase.palabra, SignificadoChip.error),
    };
    return Tarjeta(
      // 1.48 (F3B-38): tocar el anuncio abre su detalle
      // en la hoja única de la casa. Los botones de la
      // tarjeta (Borrar, Retirar, Duplicar, Editar)
      // conservan su toque propio: el gesto de la
      // tarjeta solo manda fuera de ellos.
      onTap: () => mostrarDetalleAnuncioHoja(
        context,
        detalleDeAnuncioAdmin(a, ventanaTexto: _ventanaTexto(a)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.campaign_rounded,
                  color: AppColores.naranja, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(a.titulo ?? 'Sin título',
                    style: AppTexto.subtitulo),
              ),
              ChipEstado.semantico(
                  texto: chipTexto, significado: chipSignificado),
            ],
          ),
          // ANUNCIOS J-01: fijado y categoría en la tarjeta.
          if (a.fijado || a.categoria != null) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              children: [
                if (a.fijado)
                  ChipEstado.semantico(
                      texto: 'Fijado',
                      significado: SignificadoChip.info),
                if (a.categoria != null)
                  ChipEstado.semantico(
                    texto: etiquetaCategoriaAnuncio(a.categoria),
                    significado: switch (a.categoria) {
                      'oferta' => SignificadoChip.exito,
                      'urgente' => SignificadoChip.error,
                      _ => SignificadoChip.info,
                    },
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          // ANUNCIOS P-10/P-06: el cuerpo TAL como lo
          // verán los clientes — hoja equivalente a la de
          // Clientes, barra de la banda, imágenes bajo
          // control y enlaces tocables validados.
          CuerpoAnuncioGestion(titulo: null, cuerpoMd: a.cuerpoMd),
          // ANUNCIOS J-07: la foto controlada, en su
          // hueco fijo de la tarjeta (la URL se construye
          // desde el path del bucket).
          if (a.imagenPath != null) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadio.md),
              child: SizedBox(
                height: 160,
                width: double.infinity,
                child: Image.network(
                  urlPublicaImagenAnuncioGestion(a.imagenPath)!,
                  fit: BoxFit.cover,
                  loadingBuilder: (context, child, progreso) =>
                      progreso == null
                          ? child
                          : Container(
                              color: Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHighest,
                              alignment: Alignment.center,
                              child:
                                  const CircularProgressIndicator(),
                            ),
                  errorBuilder: (context, error, stack) => Container(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    alignment: Alignment.center,
                    child: const Text(
                        // F2E-22: el error no diagnostica
                        // la causa que no conoce.
                        'La foto no cargó',
                        style: AppTexto.secundario),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          // ANUNCIOS J-02: el botón del anuncio, tal como
          // lo verá el cliente (en el panel no navega).
          if (a.ctaTipo != null && a.ctaTexto != null) ...[
            Align(
              alignment: Alignment.centerLeft,
              // F2E-22: la vista del botón se pinta como
              // el botón real (no en gris de deshabilitado)
              // y con el icono de su destino verdadero —
              // una pantalla interna no lleva icono de
              // enlace externo.
              child: IgnorePointer(
                child: OutlinedButton.icon(
                  onPressed: () {},
                  icon: Icon(iconoCtaAnuncio(a.ctaTipo), size: 18),
                  label: Text(a.ctaTexto!),
                ),
              ),
            ),
            const SizedBox(height: 4),
          ],
          Text(
            '${a.audienciaTexto} · '
            '${a.descartable ? 'El cliente puede descartarlo' : 'El cliente no puede descartarlo'}',
            style: AppTexto.secundario,
          ),
          Text(_ventanaTexto(a), style: AppTexto.secundario),
          // ANUNCIOS J-05 (contrato SQL final): conteos
          // agregados de la revisión actual, del mapa
          // `acuses` de listar; SOLO si el servidor los
          // expone (sin el SQL, no se pinta nada:
          // degradación limpia).
          if (a.vistoClientes != null ||
              a.vistoInvitados != null ||
              a.descartadoClientes != null ||
              a.descartadoInvitados != null)
            Text(
              'Visto por ${a.vistoClientes ?? '—'} clientes · '
              '${a.vistoInvitados ?? '—'} invitados · '
              'descartado por '
              '${(a.descartadoClientes ?? 0) + (a.descartadoInvitados ?? 0)}'
              // P-GES-67: en «específicos» el denominador
              // es la lista elegida y la fila lo nombra.
              '${a.audiencia == 'especificos' ? ' · de ${a.clienteIds.length} destinatarios' : ''}',
              style: AppTexto.secundario,
            ),
          if (fase == FaseAnuncio.ventanaInvalida) ...[
            const SizedBox(height: 6),
            Row(children: [
              Icon(Icons.warning_amber_rounded,
                  size: 18, color: AppColores.alertaOscuro),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'La ventana de fechas no es válida: corrige '
                  'las fechas en «Editar» para poder retirar '
                  'o reactivar.',
                  style: AppTexto.secundario
                      .copyWith(color: AppColores.alertaOscuro),
                ),
              ),
            ]),
          ],
          const SizedBox(height: 6),
          // Wrap y no Row: con «Duplicar» (J-08) la fila
          // de acciones desbordaba 108 px en viewports
          // estrechos (lo cazó yunque_132_o2f3); el Wrap
          // la parte en dos líneas si no cabe.
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              if (_resolviendoIds.contains(a.id)) ...[
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 6),
                const Text('Resolviendo…',
                    style: AppTexto.secundario),
              ],
              // F2E-22: «Borrar» con etiqueta, señal de
              // peligro y sitio estable (ya no un icono
              // suelto pegado a «Retirar»).
              TextButton.icon(
                icon: const Icon(Icons.delete_outline_rounded,
                    size: 20),
                label: const Text('Borrar'),
                style: TextButton.styleFrom(
                    foregroundColor: AppColores.errorTexto(context)),
                onPressed: _resolviendoIds.contains(a.id)
                    ? null
                    : () => _borrar(a),
              ),
              TextButton(
                onPressed: _resolviendoIds.contains(a.id) ||
                        fase == FaseAnuncio.ventanaInvalida
                    ? null
                    : () => _alternarActivo(a),
                child: Text(a.activo ? 'Retirar' : 'Reactivar'),
              ),
              // ANUNCIOS J-08: duplicar como copia nueva.
              TextButton(
                onPressed: _resolviendoIds.contains(a.id)
                    ? null
                    : () => _editar(a, comoCopia: true),
                child: const Text('Duplicar'),
              ),
              FilledButton.icon(
                onPressed: _resolviendoIds.contains(a.id)
                    ? null
                    : () => _editar(a),
                icon: const Icon(Icons.edit_rounded, size: 18),
                label: const Text('Editar'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Editor de un anuncio (nuevo o existente).
/// StatefulWidget con dispose (regla de la casa). La
/// vista previa usa el mismo MarkdownBody que la app
/// de Clientes: lo que se ve aquí es lo que verán.
class _DialogoEditorAnuncio extends StatefulWidget {
  final AnuncioAdmin? inicial;
  final Future<List<({int id, String nombre})>> Function()
      buscarClientes;
  final Future<Map<String, dynamic>> Function(DatosAnuncio datos)
      guardar;

  /// ANUNCIOS P-04: estimador de alcance (null = el
  /// editor no muestra alcance; p. ej. en tests sin
  /// costura o si el panel no lo inyecta).
  final Future<AlcanceAnuncio?> Function(DatosAnuncio datos)?
      estimarAlcance;

  /// ANUNCIOS J-01: título del OTRO anuncio hoy fijado
  /// (máximo 1), para avisar que fijar este se lo quita.
  final String? otroFijadoTitulo;

  /// ANUNCIOS J-07: adaptador de subida de la foto
  /// (bytes ya comprimidos + extensión) ⇒ URL o null.
  final Future<String?> Function(Uint8List bytes, String ext)?
      subirImagen;

  /// ANUNCIOS J-08: el editor abre como copia nueva de
  /// [inicial] (Duplicar): prellenado pero guarda sin id.
  final bool esCopia;

  /// ANUNCIOS J-03: borrador prellenado (anunciar
  /// llegada): siembra el formulario cuando [inicial]
  /// es null.
  final DatosAnuncio? borrador;

  const _DialogoEditorAnuncio({
    required this.inicial,
    required this.buscarClientes,
    required this.guardar,
    this.estimarAlcance,
    this.otroFijadoTitulo,
    this.subirImagen,
    this.esCopia = false,
    this.borrador,
  });

  @override
  State<_DialogoEditorAnuncio> createState() =>
      _DialogoEditorAnuncioState();
}

/// F2E-24: nombre comprensible de cada pantalla destino
/// del botón (la ruta interna es un código, no una
/// etiqueta para el dueño).
String _nombrePantallaCta(String ruta) => switch (ruta) {
      'inicio' => 'Inicio',
      'vitrina' => 'Vitrina',
      'entrenar' => 'Entrenar',
      'plan' => 'Mi plan',
      'progreso' => 'Mi progreso',
      'comunidad' => 'Comunidad',
      'gympedia' => 'GymPedia',
      'suplementos' => 'Suplementos',
      _ => ruta,
    };

class _DialogoEditorAnuncioState extends State<_DialogoEditorAnuncio> {
  late final TextEditingController _tituloCtrl;
  late final TextEditingController _cuerpoCtrl;
  final _busquedaCtrl = TextEditingController();
  late String _audiencia;
  // VER-6: el filtro por versión del anuncio.
  late String _versionModo;
  late final TextEditingController _versionCtrl;
  late bool _descartable;
  late bool _activo;
  // ANUNCIOS J-01: fijado (máx 1) y categoría.
  late bool _fijado;
  late String? _categoria;
  // ANUNCIOS J-04: volver a mostrar a quienes ya lo
  // cerraron (apagado por defecto; solo al editar).
  bool _republicar = false;
  // G1 (push): «Enviar aviso al teléfono» — apagado por
  // defecto SIEMPRE (no se siembra del anuncio: es la
  // orden de este guardado, no un campo guardado). El
  // servidor solo empuja si el guardado publica.
  bool _enviarPush = false;
  // ANUNCIOS J-07: la foto del anuncio — path dentro
  // del bucket ya subido (del anuncio editado) o bytes
  // pendientes de subir.
  String? _imagenPath;
  Uint8List? _imagenPendiente;
  String _imagenPendienteExt = 'webp';
  // ANUNCIOS J-02: el botón CTA opcional.
  late bool _ctaActivo;
  late String _ctaTipo;
  late final TextEditingController _ctaTextoCtrl;
  late final TextEditingController _ctaDestinoCtrl;
  late final TextEditingController _ctaMensajeCtrl;
  late bool _vistaPrevia;
  DateTime? _desde;
  DateTime? _hasta;
  bool _ventanaInvalida = false;
  final Set<int> _elegidos = {};
  List<({int id, String nombre})> _clientes = const [];
  // A10-01·l (OPT): nombres plegados e ids de la lista,
  // calculados UNA vez al cargar los clientes — antes
  // cada build (cada tecla en título/cuerpo/versión/
  // buscador) replegaba el nombre de TODOS los clientes
  // y reconstruía el conjunto de ids desde cero.
  Map<int, String> _nombresPlegados = const {};
  Set<int> _idsClientes = const {};
  bool _cargandoClientes = false;
  // 1.36 H-C2 (136-970): la carga de la audiencia falló
  // (distinguible de «no hay clientes»).
  bool _errorClientes = false;
  String? _error;
  // P-GES-67: errores JUNTO A CADA CAMPO (texto y
  // audiencia), además del error general de siempre.
  String? _errorCuerpo;
  String? _errorAudiencia;
  bool _guardando = false;
  // ANUNCIOS P-17: la ventana elegida ya venció y el
  // aviso previo a guardar ya se mostró (segundo toque
  // = confirmación).
  bool _avisoVentanaVencidaConfirmado = false;
  // ANUNCIOS P-04: el alcance estimado vigente (null =
  // sin dato que mostrar) y su guarda de generación.
  AlcanceAnuncio? _alcance;
  // A10-14·l: el último cálculo VENCIÓ (timeout): el
  // alcance previo se conserva y se ofrece reintentar.
  bool _alcanceSinActualizar = false;
  // F2E-23: mientras recalcula, el número anterior se
  // marca obsoleto en vez de lucir vigente.
  bool _calculandoAlcance = false;
  int _genAlcance = 0;

  @override
  void initState() {
    super.initState();
    final a = widget.inicial;
    // ANUNCIOS J-03: sin anuncio inicial, el borrador
    // (si lo hay) siembra el formulario.
    final b = a == null ? widget.borrador : null;
    _tituloCtrl =
        TextEditingController(text: a?.titulo ?? b?.titulo ?? '');
    _cuerpoCtrl =
        TextEditingController(text: a?.cuerpoMd ?? b?.cuerpoMd ?? '');
    _audiencia = a?.audiencia ?? b?.audiencia ?? 'todos';
    _versionModo =
        a?.audienciaVersionModo ?? b?.audienciaVersionModo ?? 'todas';
    _versionCtrl = TextEditingController(
        text: a?.audienciaVersion ?? b?.audienciaVersion ?? '');
    _descartable = a?.descartable ?? b?.descartable ?? true;
    _activo = a?.activo ?? b?.activo ?? true;
    _fijado = a?.fijado ?? b?.fijado ?? false;
    _categoria = a?.categoria ?? b?.categoria;
    _ctaActivo = (a?.ctaTipo ?? b?.ctaTipo) != null;
    _ctaTipo = a?.ctaTipo ?? b?.ctaTipo ?? 'pantalla';
    _ctaTextoCtrl =
        TextEditingController(text: a?.ctaTexto ?? b?.ctaTexto ?? '');
    _ctaDestinoCtrl = TextEditingController(
        text: a?.ctaDestino ?? b?.ctaDestino ?? '');
    _ctaMensajeCtrl = TextEditingController(
        text: a?.ctaMensaje ?? b?.ctaMensaje ?? '');
    _imagenPath = a?.imagenPath ?? b?.imagenPath;
    _vistaPrevia = false;
    _desde = _habanaDeIso(a?.desde) ?? b?.desdeHabana;
    _hasta = _habanaDeIso(a?.hasta) ?? b?.hastaHabana;
    // (1.36 H-B4 136-968) una ventana guardada con fecha
    // NO válida no se pierde en silencio al abrir el
    // editor (quedaría «sin ventana» y al guardar se
    // publicaría así): se marca y guardar se bloquea
    // hasta corregirla o quitarla.
    _ventanaInvalida = (a?.desde != null && _desde == null) ||
        (a?.hasta != null && _hasta == null);
    if (_ventanaInvalida) {
      _error = 'La ventana guardada tiene una fecha no '
          'válida. Elige las fechas de nuevo o quítalas '
          'antes de guardar.';
    }
    if (a != null) _elegidos.addAll(a.clienteIds);
    if (_audiencia == 'especificos') _cargarClientes();
    // ANUNCIOS P-04: primer cálculo de alcance.
    unawaited(_actualizarAlcance());
  }

  @override
  void dispose() {
    _tituloCtrl.dispose();
    _cuerpoCtrl.dispose();
    _busquedaCtrl.dispose();
    _versionCtrl.dispose();
    _ctaTextoCtrl.dispose();
    _ctaDestinoCtrl.dispose();
    _ctaMensajeCtrl.dispose();
    super.dispose();
  }

  Future<void> _cargarClientes() async {
    if (_cargandoClientes || _clientes.isNotEmpty) return;
    setState(() => _cargandoClientes = true);
    try {
      final lista = await widget.buscarClientes();
      if (mounted) {
        setState(() {
          _clientes = lista;
          // A10-01·l: el plegado y el conjunto de ids se
          // derivan aquí, una sola vez por carga.
          _nombresPlegados = {
            for (final c in lista) c.id: plegarTextoBusqueda(c.nombre),
          };
          _idsClientes = {for (final c in lista) c.id};
          _cargandoClientes = false;
          _errorClientes = false;
        });
      }
    } catch (_) {
      // 1.36 H-C2 (136-970): el fallo de la audiencia NO
      // es una lista vacía: queda marcado y la UI lo
      // dice con reintento.
      if (mounted) {
        setState(() {
          _cargandoClientes = false;
          _errorClientes = true;
        });
      }
    }
  }

  /// La foto actual del formulario como DatosAnuncio
  /// (la usan _enviar y el estimador de alcance P-04).
  /// ¿Es una edición de un anuncio existente (no una
  /// creación ni una copia de Duplicar)?
  bool get _esEdicion => widget.inicial != null && !widget.esCopia;

  DatosAnuncio _datosDelFormulario() {
    final titulo = _tituloCtrl.text.trim();
    return DatosAnuncio(
      // ANUNCIOS J-08: la copia guarda SIN id (nace nueva).
      id: widget.esCopia ? null : widget.inicial?.id,
      titulo: titulo.isEmpty ? null : titulo,
      cuerpoMd: _cuerpoCtrl.text,
      audiencia: _audiencia,
      clienteIds:
          _audiencia == 'especificos' ? _elegidos.toList() : const [],
      descartable: _descartable,
      desdeHabana: _desde,
      hastaHabana: _hasta,
      activo: _activo,
      audienciaVersionModo: _versionModo,
      audienciaVersion: _versionModo == 'todas'
          ? null
          : _versionCtrl.text.trim().split('+').first.trim(),
      fijado: _fijado,
      categoria: _categoria,
      // ANUNCIOS J-02: el CTA solo viaja si está activo.
      ctaTipo: _ctaActivo ? _ctaTipo : null,
      ctaTexto: _ctaActivo ? _ctaTextoCtrl.text.trim() : null,
      ctaDestino: _ctaActivo ? _ctaDestinoCtrl.text.trim() : null,
      ctaMensaje: (_ctaActivo &&
              _ctaTipo == 'whatsapp' &&
              _ctaMensajeCtrl.text.trim().isNotEmpty)
          ? _ctaMensajeCtrl.text.trim()
          : null,
      // ANUNCIOS J-04: viaja como parámetro nuevo
      // (p_republicar, «espera contrato SQL»); sin el
      // SQL desplegado el guardado degrada vía
      // usaCamposNuevos/SERVIDOR_SIN_SOPORTE si se activa.
      republicar: _republicar,
      // G1 (push): la orden de empujar de este guardado.
      // G-INT-12: forzada a false al editar sin
      // republicar (la UI además deshabilita el
      // interruptor en ese estado): un guardado que no
      // publica no puede pedir empuje.
      enviarPush: _enviarPush && (!_esEdicion || _republicar),
      // ANUNCIOS J-07: la foto (path ya subido o el que
      // _enviar acaba de subir).
      imagenPath: _imagenPath,
    );
  }

  /// ANUNCIOS J-07: elige UNA foto, la comprime al
  /// presupuesto (≤960 px, ≤150 KB) y la deja pendiente
  /// de subir al guardar.
  Future<void> _elegirImagen() async {
    try {
      final elegida = await ImagePicker()
          .pickImage(source: ImageSource.gallery);
      if (elegida == null) return;
      final crudos = await elegida.readAsBytes();
      final comprimida = await comprimirImagenAnuncio(crudos);
      if (!mounted) return;
      if (comprimida == null) {
        setState(() => _error =
            'No se pudo preparar esa imagen (¿está dañada?).');
        return;
      }
      setState(() {
        _imagenPendiente = comprimida.bytes;
        _imagenPendienteExt = comprimida.ext;
        _error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() =>
            _error = 'No se pudo leer la imagen elegida.');
      }
    }
  }

  /// ANUNCIOS P-04: pide el alcance estimado con la
  /// audiencia/versión actuales. Sin estimador o sin
  /// respuesta (la RPC aún no existe) no se muestra
  /// nada. Guarda de generación: una respuesta vieja no
  /// pisa a la nueva.
  Future<void> _actualizarAlcance() async {
    final estimador = widget.estimarAlcance;
    if (estimador == null) return;
    final gen = ++_genAlcance;
    if (mounted) setState(() => _calculandoAlcance = true);
    try {
      final alcance = await estimador(_datosDelFormulario());
      if (mounted && gen == _genAlcance) {
        setState(() {
          _alcance = alcance;
          _alcanceSinActualizar = false;
          _calculandoAlcance = false;
        });
      }
    } on TimeoutException {
      // A10-14·l: al vencer el timeout se CONSERVA el
      // alcance previo (nunca se pone a cero ni se borra)
      // y se ofrece un reintento discreto.
      if (mounted && gen == _genAlcance) {
        setState(() {
          _alcanceSinActualizar = true;
          _calculandoAlcance = false;
        });
      }
    } catch (_) {
      if (mounted && gen == _genAlcance) {
        setState(() {
          _alcance = null;
          _calculandoAlcance = false;
        });
      }
    }
  }

  Future<void> _elegirFecha(bool esDesde) async {
    final actual = esDesde ? _desde : _hasta;
    final hoy = ahoraHabana();
    final fecha = await showDatePicker(
      context: context,
      initialDate: actual ?? hoy,
      firstDate: DateTime(2025),
      // ANUNCIOS P-17 (adjudicación AH-11): lastDate
      // relativo (hoy + 2 años), no 2031 escrito a mano.
      lastDate: DateTime(hoy.year + 2, hoy.month, hoy.day),
    );
    if (fecha == null || !mounted) return;
    final hora = await showTimePicker(
      context: context,
      initialTime: actual != null
          ? TimeOfDay(hour: actual.hour, minute: actual.minute)
          : const TimeOfDay(hour: 8, minute: 0),
    );
    if (hora == null || !mounted) return;
    setState(() {
      _avisoVentanaVencidaConfirmado = false;
      final valor =
          DateTime(fecha.year, fecha.month, fecha.day, hora.hour, hora.minute);
      if (esDesde) {
        _desde = valor;
      } else {
        _hasta = valor;
      }
      // (1.36 H-B4 136-968) corregida la fecha, se libera.
      if (_ventanaInvalida &&
          (widget.inicial?.desde == null || _desde != null) &&
          (widget.inicial?.hasta == null || _hasta != null)) {
        _ventanaInvalida = false;
        _error = null;
      }
    });
  }

  /// ANUNCIOS P-17 (adjudicación AN-11d): «Quitar» una
  /// fecha libera _ventanaInvalida cuando la ventana
  /// guardada era ilegible: quitar descarta la ventana
  /// entera (el lado corrupto no tiene fecha que
  /// conservar) y el editor vuelve a poder guardar.
  void _quitarFecha(bool esDesde) {
    setState(() {
      _avisoVentanaVencidaConfirmado = false;
      if (_ventanaInvalida) {
        _ventanaInvalida = false;
        _desde = null;
        _hasta = null;
        _error = null;
        return;
      }
      if (esDesde) {
        _desde = null;
      } else {
        _hasta = null;
      }
    });
  }

  String _fechaTexto(DateTime? v) {
    if (v == null) return 'Sin fecha';
    return fechaHoraCortaAnuncio(v);
  }

  Future<void> _enviar() async {
    // A10-17·l: _guardando también es barrera a la entrada
    // (no solo deshabilita el botón): un segundo envío del
    // mismo anuncio no arranca.
    if (_guardando) return;
    final cuerpo = _cuerpoCtrl.text;
    String? error;
    if (_ventanaInvalida) {
      // (1.36 H-B4 136-968) bloquea: no se publica sin
      // ventana lo que la tenía inválida.
      error = 'La ventana guardada tiene una fecha no '
          'válida. Elige las fechas de nuevo o quítalas '
          'antes de guardar.';
    } else if (_tituloCtrl.text.trim().length > 120) {
      // ANUNCIOS P-08 (adjudicación AH-07): el servidor
      // TRUNCA el título a 120 en silencio (corte a media
      // palabra); el editor lo valida con mensaje propio
      // en vez de prometer «hasta 120» sin cumplirlo.
      error = 'El título no puede pasar de 120 caracteres';
    } else if (cuerpo.trim().isEmpty) {
      error = 'Escribe el texto del anuncio.';
    } else if (cuerpo.length > 4000) {
      error = 'El texto no puede pasar de 4000 caracteres.';
    } else if (_audiencia == 'especificos' && _elegidos.isEmpty) {
      error = 'Elige al menos un cliente para este anuncio.';
    } else if (!const {'todos', 'clientes', 'invitados', 'especificos'}
        .contains(_audiencia)) {
      // 20×20 T3 · M17-04: el anuncio cargó sin audiencia
      // reconocida — guardar exige elegirla a mano; no
      // se convierte a «todos» en silencio.
      error = 'Elige quién ve este anuncio.';
    } else if (_versionModo != 'todas' &&
        !esVersionJuzgable(_versionCtrl.text.trim())) {
      // VER-6: el filtro por versión exige una versión
      // válida (la misma regla que valida el servidor).
      error = 'Escribe la versión del filtro (algo como '
          '1.0 o 0.12.0) o elige «Sin filtro de versión».';
    } else if (_desde != null &&
        _hasta != null &&
        !_hasta!.isAfter(_desde!)) {
      error = 'La fecha «hasta» debe ser posterior a «desde».';
    } else if (_ctaActivo) {
      // ANUNCIOS J-02: el botón se valida antes de
      // guardar (https / número / ruta conocida).
      error = errorCtaAnuncio(
        tipo: _ctaTipo,
        texto: _ctaTextoCtrl.text,
        destino: _ctaDestinoCtrl.text,
        mensaje: _ctaMensajeCtrl.text,
      );
    }
    if (error != null) {
      // P-GES-67: el error también va junto a su campo.
      setState(() {
        _error = error;
        _errorCuerpo =
            (cuerpo.trim().isEmpty || cuerpo.length > 4000)
                ? error
                : null;
        _errorAudiencia =
            ((_audiencia == 'especificos' && _elegidos.isEmpty) ||
                    !const {
                      'todos',
                      'clientes',
                      'invitados',
                      'especificos'
                    }.contains(_audiencia))
                ? error
                : null;
      });
      return;
    }
    setState(() {
      _errorCuerpo = null;
      _errorAudiencia = null;
    });
    // ANUNCIOS P-17 (adjudicación AH-11): una ventana que
    // YA venció avisa ANTES de guardar (antes se guardaba
    // en silencio y el chip decía «Expirado» después).
    // El primer toque avisa; el segundo confirma.
    if (_hasta != null &&
        _hasta!.isBefore(ahoraHabana()) &&
        !_avisoVentanaVencidaConfirmado) {
      setState(() {
        _avisoVentanaVencidaConfirmado = true;
        _error = 'La ventana elegida ya venció: el anuncio '
            'quedará expirado al guardar. Pulsa «Guardar '
            'anuncio» otra vez si es lo que quieres.';
      });
      return;
    }
    setState(() {
      _guardando = true;
      _error = null;
    });
    // 1.50 (A10-16·l): SNAPSHOT INMUTABLE al pulsar
    // guardar. Desde aquí, el guardado trabaja SOLO con
    // esta instantánea (y con la foto pendiente capturada
    // en variables locales): lo que el usuario edite en
    // el formulario durante la subida de la imagen o la
    // llamada NO entra en este guardado. La cancelación
    // explícita antes del commit (volver/cancelar con
    // _guardando aún en false) aborta sin tocar nada; una
    // vez empezado el commit, el PopScope bloquea la
    // salida y se completa UNA sola vez, avisando del
    // resultado (éxito = pop true; fallo = error visible).
    var snapshot = _datosDelFormulario();
    final imagenPendienteSnapshot = _imagenPendiente;
    final imagenPendienteExtSnapshot = _imagenPendienteExt;
    try {
      // ANUNCIOS J-07: la foto pendiente se sube ANTES de
      // guardar; si la subida no es posible (bucket aún
      // no creado — «espera contrato SQL» — o sin red),
      // se dice y NO se guarda el anuncio sin su foto en
      // silencio.
      if (imagenPendienteSnapshot != null) {
        final subir = widget.subirImagen;
        final path = subir == null
            ? null
            : await subir(
                imagenPendienteSnapshot, imagenPendienteExtSnapshot);
        if (!mounted) return;
        if (path == null) {
          setState(() {
            _guardando = false;
            _error = 'No se pudo subir la imagen del '
                'anuncio. Revisa la conexión e inténtalo '
                'de nuevo, o quita la imagen para guardar '
                'sin foto.';
          });
          return;
        }
        _imagenPath = path;
        _imagenPendiente = null;
        snapshot = snapshot.conImagenPath(path);
      }
      final res = await widget.guardar(snapshot);
      if (!mounted) return;
      if (res['ok'] == true) {
        Navigator.pop(context, true);
        return;
      }
      setState(() {
        _guardando = false;
        _error = mensajeErrorAnuncio(res['error']?.toString());
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _guardando = false;
          _error = 'Sin conexión con el servidor: el '
              'anuncio no se guardó.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // ANUNCIOS P-16: búsqueda insensible a tildes y
    // mayúsculas (plegarTextoBusqueda en ambos lados).
    final q = plegarTextoBusqueda(_busquedaCtrl.text.trim());
    // A10-01·l: el filtro usa los nombres YA plegados al
    // cargar (sin replegar la lista entera por build).
    final clientesVisibles = q.isEmpty
        ? _clientes
        : _clientes
            .where((c) => (_nombresPlegados[c.id] ?? '').contains(q))
            .toList();
    // ANUNCIOS P-16 (adjudicación AN-10.3): destinatarios
    // fantasma — IDs elegidos que ya no están en la lista
    // de clientes (eliminados o de prueba): se muestran
    // como chips eliminables para que el contador y lo
    // visible coincidan y se puedan desmarcar.
    // A10-01·l: el conjunto de ids también viene
    // precalculado de la carga, no se reconstruye aquí.
    final fantasmas = (_clientes.isNotEmpty && !_cargandoClientes)
        ? _elegidos.where((id) => !_idsClientes.contains(id)).toList()
        : const <int>[];
    // P-GES-67: durante el guardado la salida está
    // bloqueada (PopScope: ni atrás ni cancelar) — el
    // guardado verificado no se abandona a medias.
    return PopScope(
      canPop: !_guardando,
      child: DialogoApp(
      titulo: widget.esCopia
          ? 'Nuevo anuncio (copia)'
          : (widget.inicial == null
              ? 'Nuevo anuncio'
              : 'Editar anuncio'),
      iconoTitulo: Icons.campaign_rounded,
      contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ANUNCIOS J-08: plantillas locales editables
            // al crear (o duplicar): rellenan título y
            // texto; el dueño los ajusta antes de guardar.
            if (widget.inicial == null || widget.esCopia) ...[
              const Text('Plantillas', style: AppTexto.cuerpo),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final p in plantillasAnuncio)
                    ActionChip(
                      label: Text(p.nombre),
                      onPressed: () async {
                        // F2E-23: una plantilla no destruye
                        // un borrador tecleado sin preguntar.
                        if (_tituloCtrl.text.trim().isNotEmpty ||
                            _cuerpoCtrl.text.trim().isNotEmpty) {
                          final ok = await DialogoApp.confirmar(
                            context,
                            titulo: '¿Usar la plantilla '
                                '«${p.nombre}»?',
                            mensaje: 'Sustituirá el título y el '
                                'texto que ya escribiste en '
                                'este borrador.',
                            aceptar: 'Usar la plantilla',
                            icono: Icons.description_rounded,
                          );
                          if (!ok || !mounted) return;
                        }
                        setState(() {
                          _tituloCtrl.text = p.titulo;
                          _cuerpoCtrl.text = p.cuerpo;
                        });
                      },
                    ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            CampoTexto(
              controller: _tituloCtrl,
              etiqueta: 'Título (opcional, hasta 120 caracteres)',
              onChanged: (_) => setState(() {}),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Text('${_tituloCtrl.text.length} / 120',
                  style: AppTexto.secundario),
            ),
            const SizedBox(height: 8),
            CampoTexto(
              controller: _cuerpoCtrl,
              // F2E-23: fuera el tecnicismo «Markdown»
              // sin ayuda — la ayuda va bajo el campo.
              etiqueta: 'Texto del anuncio',
              maxLineas: 6,
              onChanged: (_) => setState(() {}),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Text('${_cuerpoCtrl.text.length} / 4000',
                  style: AppTexto.secundario),
            ),
            const Text(
              'Puedes dar formato: **negrita** y listas '
              'con «- » al empezar la línea.',
              style: AppTexto.secundario,
            ),
            // P-GES-67: el error del texto, junto al campo.
            if (_errorCuerpo != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(_errorCuerpo!,
                    style: AppTexto.secundario
                        .copyWith(color: AppColores.errorTexto(context))),
              ),
            // ANUNCIOS J-10: avisos NO bloqueantes sobre
            // el contenido (tablas / imágenes por enlace),
            // visibles antes de guardar; publicar sigue
            // siendo decisión del dueño.
            for (final aviso
                in avisosContenidoAnuncio(_cuerpoCtrl.text))
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.warning_amber_rounded,
                        size: 16,
                        color: AppColores.alertaOscuro),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        aviso,
                        style: AppTexto.secundario.copyWith(
                            color: AppColores.alertaOscuro),
                      ),
                    ),
                  ],
                ),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Vista previa'),
              subtitle: const Text(
                  'Así lo verán en la app de Clientes'),
              value: _vistaPrevia,
              onChanged: (v) => setState(() => _vistaPrevia = v),
            ),
            if (_vistaPrevia)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(AppEspacio.md),
                  // ANUNCIOS P-10: previa FIEL — título,
                  // barra de la banda, la hoja de la casa y
                  // enlaces que se pueden tocar para
                  // probarlos (validación http/https).
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CuerpoAnuncioGestion(
                        titulo: _tituloCtrl.text.trim().isEmpty
                            ? null
                            : _tituloCtrl.text.trim(),
                        cuerpoMd: _cuerpoCtrl.text.isEmpty
                            ? '_(sin texto todavía)_'
                            : _cuerpoCtrl.text,
                      ),
                      // F2E-23: la previa incluye la foto y
                      // el botón, tal como saldrán.
                      if (_imagenPendiente != null) ...[
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius:
                              BorderRadius.circular(AppRadio.md),
                          child: Image.memory(_imagenPendiente!,
                              height: 120,
                              width: double.infinity,
                              fit: BoxFit.cover),
                        ),
                      ] else if (_imagenPath != null) ...[
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius:
                              BorderRadius.circular(AppRadio.md),
                          child: Image.network(
                              urlPublicaImagenAnuncioGestion(
                                  _imagenPath)!,
                              height: 120,
                              width: double.infinity,
                              fit: BoxFit.cover),
                        ),
                      ],
                      if (_ctaActivo &&
                          _ctaTextoCtrl.text.trim().isNotEmpty) ...[
                        const SizedBox(height: 8),
                        IgnorePointer(
                          child: OutlinedButton.icon(
                            onPressed: () {},
                            icon: Icon(iconoCtaAnuncio(_ctaTipo),
                                size: 18),
                            label: Text(_ctaTextoCtrl.text.trim()),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 4),
            const Text('¿Quién lo ve?', style: AppTexto.cuerpo),
            RadioGroup<String>(
              groupValue: _audiencia,
              onChanged: (v) {
                if (v == null) return;
                setState(() => _audiencia = v);
                if (v == 'especificos') _cargarClientes();
                unawaited(_actualizarAlcance());
              },
              child: const Column(
                children: [
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    value: 'todos',
                    title: Text('Todos (clientes e invitados)'),
                  ),
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    value: 'clientes',
                    title: Text('Solo clientes'),
                  ),
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    value: 'invitados',
                    title: Text('Solo invitados'),
                  ),
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    value: 'especificos',
                    title: Text('Solo algunos clientes'),
                  ),
                ],
              ),
            ),
            // P-GES-67: el error de audiencia, junto a su
            // sección.
            if (_errorAudiencia != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(_errorAudiencia!,
                    style: AppTexto.secundario
                        .copyWith(color: AppColores.errorTexto(context))),
              ),
            // VER-6: el filtro por versión registrada —
            // el anuncio solo llega a quienes la app ya
            // reportó con esa versión (exacta) o por
            // debajo (menor que). Sin versión registrada,
            // solo llegan los anuncios sin filtro.
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 4),
            const Text('¿Y según su versión de la app?',
                style: AppTexto.cuerpo),
            RadioGroup<String>(
              groupValue: _versionModo,
              onChanged: (v) {
                if (v == null) return;
                setState(() => _versionModo = v);
                unawaited(_actualizarAlcance());
              },
              child: const Column(
                children: [
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    value: 'todas',
                    title: Text('Sin filtro de versión'),
                  ),
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    value: 'exacta',
                    title: Text('Solo esa versión exacta'),
                  ),
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    value: 'menor',
                    title: Text('Solo versiones anteriores a…'),
                  ),
                  // ANUNCIOS P-03: «mayor o igual» — si el
                  // servidor aún no lo acepta, la RPC
                  // devuelve MODO_VERSION_INVALIDO y el
                  // editor lo traduce con mensajeErrorAnuncio
                  // (degradación honesta, sin fingir guardado).
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    value: 'mayor_o_igual',
                    title: Text('Esa versión o posteriores'),
                  ),
                ],
              ),
            ),
            if (_versionModo != 'todas') ...[
              CampoTexto(
                controller: _versionCtrl,
                etiqueta: 'Versión (p. ej. 0.12.0)',
                onChanged: (_) {
                  setState(() {});
                  unawaited(_actualizarAlcance());
                },
              ),
              // ANUNCIOS P-17: la ayuda dice el modo
              // elegido (antes decía «esa versión» también
              // en modo menor).
              Text(
                'Solo lo reciben quienes tengan registrada '
                '${switch (_versionModo) {
                  'menor' => 'una versión anterior a esa',
                  'mayor_o_igual' => 'esa versión o una posterior',
                  _ => 'esa versión',
                }}; quien no tenga versión '
                'registrada solo recibe los anuncios sin '
                'filtro.',
                style: AppTexto.secundario,
              ),
            ],
            // ANUNCIOS P-04: el alcance estimado, antes de
            // guardar. Sin RPC en el servidor, _alcance es
            // null y esta línea simplemente no existe.
            if (_calculandoAlcance) ...[
              const SizedBox(height: 4),
              const Text(
                'Calculando el alcance…',
                style: AppTexto.secundario,
              ),
            ],
            // A10-14·l: reintento discreto tras el timeout,
            // con el alcance previo conservado debajo.
            if (_alcanceSinActualizar && !_calculandoAlcance) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'No se pudo actualizar el alcance '
                      '(se conserva el anterior).',
                      style: AppTexto.secundario,
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        unawaited(_actualizarAlcance()),
                    child: const Text('Reintentar'),
                  ),
                ],
              ),
            ],
            if (_alcance != null && !_calculandoAlcance) ...[
              const SizedBox(height: 4),
              Text(
                // P-GES-67: conteos CON denominador («X de
                // T») cuando el servidor lo expone.
                'Alcance estimado: lo verían '
                '${AlcanceAnuncio.conDenominador(_alcance!.clientes, _alcance!.totalClientes)} clientes e '
                '${AlcanceAnuncio.conDenominador(_alcance!.invitados, _alcance!.totalInvitados)} invitados'
                '${_versionModo != 'todas' ? ' · ${_alcance!.sinVersion} quedan fuera por no tener versión registrada' : ''}.',
                style: AppTexto.secundario,
              ),
            ],
            if (_audiencia == 'especificos') ...[
              CampoTexto(
                controller: _busquedaCtrl,
                etiqueta: 'Buscar cliente',
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 4),
              Text(
                _elegidos.isEmpty
                    ? 'Ningún cliente elegido todavía'
                    : '${_elegidos.length} '
                        '${_elegidos.length == 1 ? 'cliente elegido' : 'clientes elegidos'}',
                style: AppTexto.secundario,
              ),
              if (clientesVisibles.isEmpty &&
                  _clientes.isNotEmpty &&
                  !_cargandoClientes)
                const Padding(
                  padding: EdgeInsets.all(AppEspacio.md),
                  child: Text(
                    'Ningún cliente coincide con esa búsqueda.',
                    style: AppTexto.secundario,
                    textAlign: TextAlign.center,
                  ),
                )
              else if (_cargandoClientes)
                const Padding(
                  padding: EdgeInsets.all(AppEspacio.md),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_errorClientes && _clientes.isEmpty)
                // 136-970: fallo de audiencia con
                // reintento, no lista vacía muda.
                Padding(
                  padding: const EdgeInsets.all(AppEspacio.md),
                  child: Column(
                    children: [
                      const Text(
                        'No se pudo cargar la lista de clientes.',
                        style: AppTexto.secundario,
                        textAlign: TextAlign.center,
                      ),
                      TextButton(
                        onPressed: _cargarClientes,
                        child: const Text('Reintentar'),
                      ),
                    ],
                  ),
                )
              else ...[
                // ANUNCIOS P-16: los destinatarios que ya
                // no están en la lista, como chips
                // eliminables (antes quedaban contados en
                // «N clientes elegidos» sin fila visible
                // ni forma de desmarcarlos).
                if (fantasmas.isNotEmpty) ...[
                  const Text(
                    'Elegidos que ya no están en la lista:',
                    style: AppTexto.secundario,
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final id in fantasmas)
                        Chip(
                          label: Text('Cliente #$id (ya no está en la lista)'),
                          onDeleted: () => setState(() {
                            _elegidos.remove(id);
                            unawaited(_actualizarAlcance());
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                ],
                // P-GES-67: el selector pinta TODAS las
                // coincidencias, sin el corte de 50 (un
                // cliente más allá del 50 era inalcanzable
                // sin refinar la búsqueda, y la fila no lo
                // decía como límite sino como resto). La
                // búsqueda sigue refinando. (El ListView
                // anidado sigue sin poder vivir aquí: el
                // scroll de DialogoApp pide intrínsecos.)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 300),
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final c in clientesVisibles)
                          CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(c.nombre),
                        value: _elegidos.contains(c.id),
                        onChanged: (v) {
                          setState(() {
                            if (v == true) {
                              _elegidos.add(c.id);
                            } else {
                              _elegidos.remove(c.id);
                            }
                          });
                          unawaited(_actualizarAlcance());
                        },
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('El cliente puede descartarlo'),
              // 1.40 (ADJ-SISG-10): subtítulo de
              // consecuencias, como el de «Publicado» —
              // antes este interruptor era el único sin
              // explicar qué pasa al apagarlo.
              subtitle: const Text(
                  'Apagado = el aviso no se puede quitar '
                  'de su pantalla'),
              value: _descartable,
              onChanged: (v) => setState(() => _descartable = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Publicado'),
              subtitle: const Text(
                  'Apagado = retirado (no lo ve nadie)'),
              value: _activo,
              onChanged: (v) => setState(() => _activo = v),
            ),
            // ANUNCIOS J-01: fijado (máximo 1) y categoría.
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Fijado arriba'),
              subtitle: const Text(
                  'Queda primero en la portada, por encima '
                  'de los más nuevos (solo puede haber uno)'),
              value: _fijado,
              onChanged: (v) => setState(() => _fijado = v),
            ),
            if (_fijado && widget.otroFijadoTitulo != null)
              Text(
                'Hay otro anuncio fijado '
                '(«${widget.otroFijadoTitulo}»): al guardar, '
                'el fijado pasa a ser este y aquel lo pierde.',
                style: AppTexto.secundario
                    .copyWith(color: AppColores.alertaOscuro),
              ),
            // G1 (push): desacoplado de la categoría y del
            // fijado — la categoría es presentación; el
            // empuje es una decisión de ruido. Solo empuja
            // si este guardado publica (nuevo o «volver a
            // mostrar»): el subtítulo lo dice tal cual.
            // G-INT-12: al EDITAR sin «volver a mostrar»,
            // el interruptor queda DESHABILITADO y forzado
            // a apagado — encendido ahí no empujaba nada
            // (el servidor solo encola al publicar) y el
            // dueño creía haber avisado. En creación sigue
            // libre: el INSERT siempre publica.
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Enviar aviso al teléfono'),
              subtitle: Text(_esEdicion && !_republicar
                  ? 'Al editar, solo empuja si activas '
                      '«Volver a mostrar a quienes ya lo '
                      'cerraron» en este mismo editor'
                  : 'Al publicar (nuevo o «volver a '
                      'mostrar»), llega además como '
                      'notificación al teléfono de su '
                      'audiencia'),
              // F2E-24: el interruptor pinta el valor real
              // que lleva el formulario; si está
              // deshabilitado es porque esta edición no
              // publicará (el subtítulo lo dice), no porque
              // el valor sea otro.
              value: _enviarPush,
              // 1.50 (A10-18·l): el interruptor SOLO marca la
              // intención — el push sale únicamente con el
              // guardado explícito («Guardar anuncio», que
              // es la confirmación) y viaja dentro del
              // snapshot de ese guardado. Mientras se envía
              // (_guardando), el interruptor queda BLOQUEADO
              // para que la intención no cambie a mitad del
              // envío.
              onChanged: _guardando || (_esEdicion && !_republicar)
                  ? null
                  : (v) => setState(() => _enviarPush = v),
            ),
            const SizedBox(height: 4),
            const Text('Categoría', style: AppTexto.cuerpo),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (valor, etiqueta) in const [
                  (null, 'Sin categoría'),
                  ('aviso', 'Aviso'),
                  ('oferta', 'Oferta'),
                  ('urgente', 'Urgente'),
                ])
                  SizedBox(
                    height: 48,
                    child: ChoiceChip(
                      label: Text(etiqueta),
                      selected: _categoria == valor,
                      onSelected: (_) =>
                          setState(() => _categoria = valor),
                    ),
                  ),
              ],
            ),
            // ANUNCIOS J-02: botón CTA opcional del anuncio.
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Lleva un botón'),
              subtitle: const Text(
                  'Un botón bajo el texto: lleva a una '
                  'pantalla de la app, a un WhatsApp o a una web'),
              value: _ctaActivo,
              onChanged: (v) => setState(() => _ctaActivo = v),
            ),
            if (_ctaActivo) ...[
              // F2E-24: el bloque del botón se agrupa como
              // hijo de su interruptor (borde de marca a la
              // izquierda) y cada grupo lleva su encabezado.
              Container(
                decoration: BoxDecoration(
                  border: Border(
                    left: BorderSide(
                        color: AppColores.naranja, width: 2),
                  ),
                ),
                padding: const EdgeInsets.only(left: AppEspacio.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
              CampoTexto(
                controller: _ctaTextoCtrl,
                etiqueta: 'Texto del botón (p. ej. Ver en la Vitrina)',
              ),
              const SizedBox(height: 8),
              const Text('Tipo de botón', style: AppTexto.cuerpo),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (valor, etiqueta) in const [
                    ('pantalla', 'Pantalla de la app'),
                    ('whatsapp', 'WhatsApp'),
                    ('web', 'Web'),
                  ])
                    SizedBox(
                      height: 48,
                      child: ChoiceChip(
                        label: Text(etiqueta),
                        selected: _ctaTipo == valor,
                        onSelected: (_) =>
                            setState(() => _ctaTipo = valor),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              const Text('Destino', style: AppTexto.cuerpo),
              const SizedBox(height: 4),
              if (_ctaTipo == 'pantalla') ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final ruta in rutasCtaAnuncio)
                      SizedBox(
                        height: 48,
                        child: ChoiceChip(
                          // F2E-24: la pantalla se elige
                          // por su nombre comprensible; la
                          // ruta interna no se enseña.
                          label: Text(_nombrePantallaCta(ruta)),
                          selected:
                              _ctaDestinoCtrl.text.trim() == ruta,
                          onSelected: (_) => setState(() =>
                              _ctaDestinoCtrl.text = ruta),
                        ),
                      ),
                  ],
                ),
                if (_ctaDestinoCtrl.text.trim().isNotEmpty)
                  Text(
                    'Destino elegido: '
                    '${_nombrePantallaCta(_ctaDestinoCtrl.text.trim())}',
                    style: AppTexto.secundario,
                  ),
              ]
              else
                CampoTexto(
                  controller: _ctaDestinoCtrl,
                  etiqueta: _ctaTipo == 'web'
                      ? 'Enlace (https://…)'
                      : 'Número de WhatsApp (con código de país)',
                  onChanged: (_) => setState(() {}),
                ),
              if (_ctaTipo == 'whatsapp') ...[
                const SizedBox(height: 8),
                CampoTexto(
                  controller: _ctaMensajeCtrl,
                  etiqueta: 'Mensaje prellenado (opcional)',
                ),
              ],
                  ],
                ),
              ),
            ],
            // ANUNCIOS J-07: UNA foto controlada, con su
            // hueco fijo y opción de quitarla.
            const SizedBox(height: 8),
            const Text('Foto del anuncio (opcional)',
                style: AppTexto.cuerpo),
            const SizedBox(height: 4),
            if (_imagenPendiente != null || _imagenPath != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadio.md),
                child: SizedBox(
                  height: 160,
                  width: double.infinity,
                  child: _imagenPendiente != null
                      ? Image.memory(_imagenPendiente!,
                          fit: BoxFit.cover)
                      : Image.network(
                          urlPublicaImagenAnuncioGestion(_imagenPath)!,
                          fit: BoxFit.cover,
                          errorBuilder: (context, error, stack) => Container(
                                color: Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerHighest,
                                alignment: Alignment.center,
                                child: const Text(
                                    'La foto no cargó',
                                    style: AppTexto.secundario),
                              )),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => setState(() {
                    _imagenPendiente = null;
                    _imagenPath = null;
                  }),
                  child: const Text('Quitar foto'),
                ),
              ),
            ] else
              // F2E-25: el hueco de la foto existe también
              // sin foto — mismo tamaño y sitio que con
              // foto: el formulario no salta.
              Container(
                height: 160,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .surfaceContainerHighest,
                  borderRadius:
                      BorderRadius.circular(AppRadio.md),
                ),
                alignment: Alignment.center,
                child: OutlinedButton.icon(
                  onPressed: _guardando ? null : _elegirImagen,
                  icon: const Icon(Icons.image_rounded, size: 18),
                  label: const Text('Añadir foto'),
                ),
              ),
            const Text(
              'La foto se recorta a este tamaño, como la '
              'verá el cliente. Se reduce sola a 960 px de '
              'ancho y 150 KB como máximo, para que pese '
              'poco en su teléfono.',
              style: AppTexto.secundario,
            ),
            const SizedBox(height: 4),
            const Text('Vigencia (hora de La Habana)',
                style: AppTexto.cuerpo),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                    child: Text('Desde: ${_fechaTexto(_desde)}',
                        style: AppTexto.cuerpo)),
                TextButton(
                  onPressed: () => _elegirFecha(true),
                  child: const Text('Elegir fecha de inicio'),
                ),
                if (_desde != null)
                  TextButton(
                    onPressed: () => _quitarFecha(true),
                    style: TextButton.styleFrom(
                        foregroundColor:
                            AppColores.errorTexto(context)),
                    child: const Text('Quitar'),
                  ),
              ],
            ),
            Row(
              children: [
                Expanded(
                    child: Text('Hasta: ${_fechaTexto(_hasta)}',
                        style: AppTexto.cuerpo)),
                TextButton(
                  onPressed: () => _elegirFecha(false),
                  child: const Text('Elegir fecha de fin'),
                ),
                if (_hasta != null)
                  TextButton(
                    onPressed: () => _quitarFecha(false),
                    style: TextButton.styleFrom(
                        foregroundColor:
                            AppColores.errorTexto(context)),
                    child: const Text('Quitar'),
                  ),
              ],
            ),
            Text(
              _desde == null && _hasta == null
                  ? 'Sin fechas: se publica al guardar y no '
                      'expira solo.'
                  : 'Con fechas: el anuncio solo se ve '
                      'dentro de esa ventana.',
              style: AppTexto.secundario,
            ),
            if (_ventanaInvalida) ...[
              const SizedBox(height: 4),
              Text(
                'La ventana no es válida: la fecha de fin '
                'es anterior a la de inicio. Corrige las '
                'fechas o quita la ventana para poder '
                'guardar.',
                style: AppTexto.cuerpo
                    .copyWith(color: AppColores.errorTexto(context)),
              ),
            ],
            // ANUNCIOS P1 (adjudicación 2026-11-30): la
            // nota heredada P-17 («Editar un anuncio lo
            // re-publica…») se eliminó: afirmaba lo
            // contrario del interruptor J-04 apagado.
            // Manda el interruptor.
            // ANUNCIOS J-04: el dueño decide por edición
            // si el anuncio vuelve a quienes lo cerraron.
            // APAGADO por defecto. (Con el comportamiento
            // histórico del servidor, toda edición ya
            // re-publicaba; el interruptor manda el
            // parámetro nuevo p_republicar — «espera
            // contrato SQL»: el estado del editor se
            // conserva aunque el servidor aún no lo lea.)
            if (_esEdicion)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                    'Volver a mostrar a quienes ya lo cerraron'),
                subtitle: const Text(
                    'Apagado = quien lo cerró no lo vuelve '
                    'a ver por esta edición'),
                value: _republicar,
                onChanged: (v) => setState(() => _republicar = v),
              ),
            // (1.36 H-B4 136-968) salida explícita: quitar
            // la ventana inválida y publicar sin ventana.
            if (_ventanaInvalida)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() {
                    _ventanaInvalida = false;
                    _desde = null;
                    _hasta = null;
                    _error = null;
                  }),
                  child: const Text('Quitar la ventana inválida'),
                ),
              ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!,
                  style: AppTexto.secundario
                      .copyWith(color: AppColores.errorTexto(context))),
            ],
          ],
        ),
      acciones: [
        TextButton(
            onPressed:
                _guardando ? null : () => Navigator.pop(context, false),
            child: const Text('Cancelar')),
        ElevatedButton(
          onPressed: _guardando ? null : _enviar,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColores.naranja,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadio.md),
            ),
          ),
          child: Text(_guardando ? 'Guardando…' : 'Guardar anuncio'),
        ),
      ],
      ),
    );
  }
}

/// ANUNCIOS J-03: selector de productos que llegaron,
/// para armar el borrador de «Anunciar llegada».
/// Devuelve los elegidos; null/vacío = cancelar.
class _DialogoAnunciarLlegada extends StatefulWidget {
  final Future<List<({String nombre, String precioTexto})>>
      Function() cargar;

  const _DialogoAnunciarLlegada({required this.cargar});

  @override
  State<_DialogoAnunciarLlegada> createState() =>
      _DialogoAnunciarLlegadaState();
}

class _DialogoAnunciarLlegadaState
    extends State<_DialogoAnunciarLlegada> {
  List<({String nombre, String precioTexto})> _productos =
      const [];
  final Set<int> _elegidos = {};
  bool _cargando = true;
  bool _fallo = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final lista = await widget.cargar();
      if (mounted) {
        setState(() {
          _productos = lista;
          _cargando = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _cargando = false;
          _fallo = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Anunciar llegada',
      iconoTitulo: Icons.inventory_2_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // F2E-26: la advertencia manda sobre la lista
          // (y sin «BORRADOR» gritado).
          const AvisoEstado(
            tipo: TipoAviso.info,
            texto: 'Nada se publica hasta que lo revises: '
                'esto solo prepara un borrador con los '
                'productos y sus precios.',
          ),
          const SizedBox(height: 8),
          const Text(
            'Elige lo que llegó.',
            style: AppTexto.cuerpo,
          ),
          const SizedBox(height: 8),
          if (_cargando)
            const Padding(
              padding: EdgeInsets.all(AppEspacio.md),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(width: AppEspacio.md),
                  Text('Cargando productos…',
                      style: AppTexto.cuerpo),
                ],
              ),
            )
          else if (_fallo)
            Column(
              children: [
                const Text(
                  'No se pudo leer el inventario de suplementos.',
                  style: AppTexto.secundario,
                  textAlign: TextAlign.center,
                ),
                TextButton(
                  onPressed: () {
                    setState(() {
                      _fallo = false;
                      _cargando = true;
                    });
                    _cargar();
                  },
                  child: const Text('Reintentar'),
                ),
              ],
            )
          else if (_productos.isEmpty)
            const Text(
              'No hay suplementos con stock ahora mismo. '
              'Cuando entre mercancía, vuelve a abrir '
              'este selector.',
              style: AppTexto.secundario,
            )
          else
            // F2E-26: lista con cota y scroll propio,
            // filas de 48 dp y el precio con el peso del
            // dato que decide.
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (var i = 0; i < _productos.length; i++)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Row(
                          children: [
                            Expanded(
                                child: Text(_productos[i].nombre)),
                            Text(_productos[i].precioTexto,
                                style: AppTexto.subtitulo),
                          ],
                        ),
                        value: _elegidos.contains(i),
                        onChanged: (v) => setState(() {
                          if (v == true) {
                            _elegidos.add(i);
                          } else {
                            _elegidos.remove(i);
                          }
                        }),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context, null),
          child: const Text('Cancelar'),
        ),
        ElevatedButton(
          onPressed: _elegidos.isEmpty
              ? null
              : () => Navigator.pop(context, [
                    // F2E-26: el borrador sale en el orden
                    // visual de la lista, no en el de toque.
                    for (final i in _elegidos.toList()..sort())
                      _productos[i],
                  ]),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColores.naranja,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadio.md),
            ),
          ),
          child: Text(_elegidos.isEmpty
              ? 'Preparar anuncio'
              : 'Preparar anuncio con ${_elegidos.length} '
                  '${_elegidos.length == 1 ? 'producto' : 'productos'}'),
        ),
      ],
    );
  }
}
