/// Vista previa de la App de Clientes (v1.3.9, F6; rediseño por
/// pestañas en v1.4.4). Solo dueño. Muestra lo mismo que ve el cliente
/// en su app, vía el RPC `preview_datos_cliente` (cero efectos
/// secundarios). Estética cliente: naranja de marca
/// #E8821A / grafito #121214 (1.35, UI-18: antes un
/// naranja viejo #FF6B00 que no era el de la marca).
/// Solo lectura: las acciones (comprar por WhatsApp) se muestran
/// deshabilitadas (condición 5 del veredicto de Argón, 2026-10-21).
library;

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../app_log.dart';
import '../auth.dart';
import '../config.dart';
import '../errores_sync.dart' show mensajeErrorAmable;
import '../negocio.dart' show clientePorId, esCuentaCasa, fmtMonto;
import 'diseno.dart';
import 'horario_gym.dart';

/// Resultado del semáforo de membresía (espejo de la lógica de
/// inicio_screen.dart de la app de Clientes, v0.5.2).
class SemaforoVistaPrevia {
  final String titulo;
  final String subtitulo;
  final String badge;
  final Color color;
  const SemaforoVistaPrevia({
    required this.titulo,
    required this.subtitulo,
    required this.badge,
    required this.color,
  });
}

/// Evalúa el estado de la membresía contra la fecha del SERVIDOR
/// (meta.fecha_servidor_cuba de la RPC), nunca contra el reloj local.
/// Réplica fiel de `_evaluarVencimiento` de Clientes.
SemaforoVistaPrevia semaforoVistaPrevia(
    String? pagadoHasta, String? fechaServidor,
    {bool esCasa = false}) {
  // 1.36 (136-263): el semáforo consume los tokens de la
  // casa — antes duplicaba los semánticos con otros
  // valores (#EF5350/#FFB300/#66BB6A) y podía divergir
  // del semáforo real.
  const rojo = AppColores.error;
  const ambar = AppColores.alerta;
  const verde = AppColores.exito;
  // 1.28 (M4-A10/R1M4-M6): la Cuenta a la Casa NO vence —
  // la app de Clientes real la respeta y esta vista previa
  // enseñaba «MEMBRESÍA VENCIDA» o «SIN FECHA REGISTRADA»
  // de un cliente de la casa. Dorado, como en el resto de
  // la casa.
  if (esCasa) {
    return const SemaforoVistaPrevia(
      titulo: 'CUENTA A LA CASA',
      subtitulo: 'Cliente de la casa: su mensualidad no vence.',
      badge: 'Casa',
      color: AppColores.casaIcono,
    );
  }
  if (pagadoHasta == null || pagadoHasta.trim().isEmpty) {
    return const SemaforoVistaPrevia(
      titulo: 'SIN FECHA REGISTRADA',
      subtitulo: 'Consulta en recepción el estado actual de tu cuota.',
      badge: 'Pendiente',
      color: ambar,
    );
  }
  final parsed = DateTime.tryParse(pagadoHasta.trim());
  if (parsed == null) {
    // Argón Clientes #11: una fecha ILEGIBLE no es «Activo»
    // (en el resto de la app una fecha no parseable cuenta
    // como vencido/pendiente). Verde aquí mentía al cliente.
    return SemaforoVistaPrevia(
      titulo: 'VENCE: $pagadoHasta',
      subtitulo: 'Verifica tu fecha de renovación en recepción.',
      badge: 'Pendiente',
      color: ambar,
    );
  }
  final hoyParsed = DateTime.tryParse(fechaServidor?.trim() ?? '');
  // Panel de código (unánime): NUNCA caer al reloj del teléfono. Sin
  // fecha válida del servidor, el estado no se puede verificar.
  if (hoyParsed == null) {
    return const SemaforoVistaPrevia(
      titulo: 'ESTADO SIN VERIFICAR',
      subtitulo: 'No se pudo obtener la fecha del servidor.',
      badge: 'Pendiente',
      color: ambar,
    );
  }
  final ref = hoyParsed;
  final hoyUtc = DateTime.utc(ref.year, ref.month, ref.day);
  final fechaVencUtc = DateTime.utc(parsed.year, parsed.month, parsed.day);
  final diasRestantes = fechaVencUtc.difference(hoyUtc).inDays;
  if (diasRestantes < 0) {
    final diasVencido = diasRestantes.abs();
    return SemaforoVistaPrevia(
      titulo: 'MENSUALIDAD VENCIDA',
      subtitulo:
          'Tu cuota venció hace $diasVencido ${diasVencido == 1 ? "día" : "días"}. '
          'Renueva en recepción.',
      badge: 'Vencido',
      color: rojo,
    );
  } else if (diasRestantes <= 5) {
    return SemaforoVistaPrevia(
      titulo: diasRestantes == 0 ? 'VENCE HOY' : 'PRÓXIMO A VENCER',
      subtitulo: diasRestantes == 0
          ? 'Hoy es el último día cubierto por tu pago actual.'
          : 'Quedan $diasRestantes ${diasRestantes == 1 ? "día" : "días"} de vigencia en tu mensualidad.',
      badge: diasRestantes == 0
          ? 'Hoy'
          : '$diasRestantes ${diasRestantes == 1 ? "día" : "días"}',
      // Espejo del pedido de Jc (2026-10-21): vence hoy = rojo
      // también en la app de clientes.
      color: diasRestantes == 0 ? rojo : ambar,
    );
  }
  return SemaforoVistaPrevia(
    titulo: 'CUOTA AL DÍA',
    subtitulo:
        'Tienes $diasRestantes días activos disponibles para entrenar.',
    badge: '+$diasRestantes días',
    color: verde,
  );
}

/// Texto tolerante a tipos (panel de código): el JSON de la RPC puede
/// traer num/objetos donde se espera String; nunca lanzar por un cast.
String? textoSeguro(Object? v) => v?.toString();

/// Mapa tolerante a tipos: cualquier cosa que no sea Map → mapa vacío.
Map<String, dynamic> mapaSeguro(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

/// 1.48 (F2A-13): el dinero de la vista previa usa el
/// formato ÚNICO de la casa (fmtMonto: miles con «.» y
/// decimales con «,») — la previa tenía su propio formato
/// sin agrupar («2000», «35.5») y un valor no numérico se
/// pintaba tal cual como si fuera dinero. Un valor
/// ausente o no numérico se lee «—», nunca como cifra.
String formatoMonto(Object? v) => fmtMonto(v);

/// 'YYYY-MM-DD' → 'DD/MM/YYYY' (si no parsea, devuelve el texto tal cual).
String fechaHumana(Object? v) {
  if (v == null) return '—';
  final s = '$v'.trim();
  if (s.isEmpty) return '—';
  final p = DateTime.tryParse(s);
  if (p == null) return s;
  String dos(int x) => x.toString().padLeft(2, '0');
  return '${dos(p.day)}/${dos(p.month)}/${p.year}';
}

/// SL-2 G03-8: traductor del estado del espejo para la
/// vista previa. Una clave desconocida (la que el servidor
/// añada mañana) NO se pinta cruda: se lee «Sin verificar».
String etiquetaEstadoVistaPrevia(Object? estado) => switch ('$estado') {
      'activo' => 'Activo',
      'congelado' => 'Congelado',
      'inactivo' => 'Inactivo',
      _ => 'Sin verificar',
    };

class VistaPreviaClienteScreen extends StatefulWidget {
  final int clienteId;
  final String nombreCliente;
  const VistaPreviaClienteScreen({
    super.key,
    required this.clienteId,
    required this.nombreCliente,
  });
  @override
  State<VistaPreviaClienteScreen> createState() =>
      _VistaPreviaClienteScreenState();
}

class _VistaPreviaClienteScreenState
    extends State<VistaPreviaClienteScreen>
    with SingleTickerProviderStateMixin {
  Map<String, dynamic>? _datos;
  bool _cargando = true;
  String? _error;

  // 1.50 (A6d-29): número de secuencia de _cargar — una
  // respuesta (o el horario en paralelo) de una carga
  // superada por un reintento no pisa la vigente.
  int _seqCarga = 0;
  // 1.28 (M4-A10): foto LOCAL del cliente (espejo) para la
  // primera pintura y para saber si es Cuenta a la Casa sin
  // depender de que la RPC lo traiga.
  Map<String, dynamic>? _clienteLocal;
  // Argón P1#13: horario canónico (no texto fijo): se carga junto a
  // los datos; mientras tanto se muestra el texto anterior.
  String? _horarioCanonico;
  late final TabController _tabs;

  // Colores de la app de clientes.
  // 1.35 (UI-18): el naranja de marca, desde el token.
  static const _naranja = AppColores.naranja;
  // 1.35 (UX-07): la superficie espejo habla los
  // tokens de la plantilla (antes literales propios
  // #121214/#1E1E20 fuera de la fundación).
  static const _grafito = AppColores.pizarra;
  static const _colorTarjeta = AppColores.grafitoTactico;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 5, vsync: this);
    _leerEspejoLocal();
    _cargar();
  }

  /// 1.28 (M4-A10/R1M4-B3): lectura local inmediata — la
  /// vista previa pintaba SOLO un spinner hasta que la RPC
  /// volvía (hasta 12 s sin red para ver un nombre que el
  /// teléfono ya tiene). El espejo da la primera pintura; la
  /// RPC la sustituye al llegar.
  Future<void> _leerEspejoLocal() async {
    try {
      final c = await clientePorId(widget.clienteId);
      if (c != null && mounted) {
        setState(() => _clienteLocal = c);
      }
    } catch (_) {}
  }

  /// ¿Cuenta a la Casa? 1.36 H-B1 (136-484): si la RPC
  /// trae la clave `cuenta_casa`, MANDA ella — aunque valga
  /// false (un false del servidor no lo puede tapar un
  /// espejo local viejo en true); el espejo solo decide si
  /// la clave está AUSENTE.
  bool get _esCasa {
    if (_cliente.containsKey('cuenta_casa')) {
      final v = _cliente['cuenta_casa'];
      return v == true || v == 1;
    }
    final local = _clienteLocal;
    return local != null && esCuentaCasa(local);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    // Autoauditoría 1.22 #2 (P-2): la pantalla se declara
    // «Solo dueño» en su cabecera pero NO tenía guarda alguna:
    // el botón de la ficha se muestra a todos y cualquier
    // sesión que llegara aquí invocaba el RPC de vista previa.
    // Guarda fail-closed en el método (patrón ficha_acceso).
    if (!AuthService().isOwner) {
      setState(() {
        _error = 'Solo el dueño puede ver la vista previa '
            'de la app del cliente.';
        _cargando = false;
      });
      return;
    }
    final seq = ++_seqCarga;
    bool vigente() => mounted && seq == _seqCarga;
    setState(() {
      _cargando = true;
      _error = null;

    });
    // Horario canónico en paralelo al RPC (caché local primero).
    cargarHorarioCanonico().then((dias) {
      final texto = textoHorarioCanonico(dias);
      // 1.50 (A6d-29): el horario también respeta la
      // secuencia — el de una carga muerta no se pinta.
      if (texto.isNotEmpty && vigente()) {
        setState(() => _horarioCanonico = texto);
      }
    }).catchError((_) {});
    try {
      // Autoauditoría 1.22 #2: lectura con timeout (12 s): sin
      // tope, una conexión colgada dejaba la vista previa en
      // «cargando» eterno (un cuelgue no es un error).
      final res = await Supabase.instance.client
          .rpc('preview_datos_cliente', params: {
            'p_cliente_id': widget.clienteId,
          })
          .timeout(const Duration(seconds: 12));
      final data = Map<String, dynamic>.from(res as Map);
      // 1.36 H-C1 (136-489): el status se normaliza con
      // textoSeguro antes de comparar — un "200" textual
      // de la RPC ya no se trata como fallo.
      if ((textoSeguro(data['status']) ?? '').trim() != '200') {
        throw '${data['error'] ?? 'Error desconocido'}';
      }
      if (vigente()) {
        setState(() {
          _datos = data;
          _cargando = false;
        });
      }
    } catch (e) {
      if (vigente()) {
        setState(() {
          // 1.25 T20: mensaje en sencillo + reintento.
          // SL-2 G03-8: la excepción cruda NO se pinta ni
          // como detalle: el texto sale del traductor
          // amable de la casa, que solo afirma «sin
          // conexión» cuando la causa es de red.
          _error = mensajeErrorAmable(e,
              enTimeout:
                  'Sin respuesta del servidor al pedir la vista previa.');
          _cargando = false;
        });
      }
    }
  }

  // 1.49 (A6d-06): _cliente/_meta/_lista se memoizan por
  // identidad de _datos (antes cada lectura del getter
  // COPIABA el mapa o la lista, y un build los lee
  // decenas de veces).
  Map<String, dynamic>? _datosMemoVista;
  Map<String, dynamic>? _clienteMemoVista;
  Map<String, dynamic>? _metaMemoVista;
  final Map<String, List<Map<String, dynamic>>> _listasMemoVista = {};

  void _sincronizarMemosVista() {
    if (!identical(_datosMemoVista, _datos)) {
      _datosMemoVista = _datos;
      _clienteMemoVista = null;
      _metaMemoVista = null;
      _listasMemoVista.clear();
    }
  }

  Map<String, dynamic> get _cliente {
    _sincronizarMemosVista();
    return _clienteMemoVista ??= mapaSeguro(_datos?['cliente']);
  }

  Map<String, dynamic> get _meta {
    _sincronizarMemosVista();
    return _metaMemoVista ??= mapaSeguro(_datos?['meta']);
  }

  // 1.50 (A6d-28): la lista nace SANEADA al cargar —
  // List<Map<String, dynamic>> con mapaSeguro por elemento
  // y los no-mapa descartados con registro. Antes build
  // indexaba elementos dynamic crudos fuera del try de
  // _cargar: un elemento corrupto tumbaba la pestaña al
  // pintarla, sin pasar por el error de carga.
  List<Map<String, dynamic>> _lista(String clave) {
    _sincronizarMemosVista();
    return _listasMemoVista.putIfAbsent(clave, () {
      final v = _datos?[clave];
      if (v is! List) return const [];
      final saneada = <Map<String, dynamic>>[];
      var descartados = 0;
      for (final e in v) {
        if (e is Map) {
          saneada.add(mapaSeguro(e));
        } else {
          descartados++;
        }
      }
      if (descartados > 0) {
        AppLog.error('vista_previa', 'lista_elementos_descartados',
            d: '$clave: $descartados');
      }
      return saneada;
    });
  }
  int? _total(String clave) {
    final v = _datos?[clave];
    return v is num ? v.toInt() : null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _grafito,
      appBar: AppBar(
        // DES-PR-10 (aprobada por Jc 2026-11-21): el
        // título es fijo («Vista previa») y el nombre va
        // como subtítulo — con nombres largos el título
        // compuesto se cortaba y no se leía ni el rótulo.
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Vista previa'),
            Text(widget.nombreCliente,
                style: const TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w400),
                overflow: TextOverflow.ellipsis),
          ],
        ),
        backgroundColor: _grafito,
        foregroundColor: Colors.white,
        // F3B-08 (1.48): la barra de pestañas ya NO vive
        // en el AppBar de Gestión: es la barra del CLIENTE
        // y va DENTRO del marco, fija a su pie (ver el
        // marco en el body). El AppBar se queda solo con
        // el título de la pantalla de gestión.
      ),
      body: Column(
        children: [
          // 1.25 T117 (F1-76): la franja solo vive en la
          // pestaña Inicio; antes ocupaba alto en las 5
          // pestañas repitiendo lo que el título ya dice.
          AnimatedBuilder(
            animation: _tabs,
            builder: (context, _) => _tabs.index == 0
                ? Container(
                    width: double.infinity,
                    // 1.36 H-C1 (136-491): la franja va en
                    // GRAFITO con texto blanco (el blanco
                    // sobre naranja daba ~2,8:1; sobre
                    // grafito el par cumple como el resto
                    // de la pantalla espejo).
                    color: _grafito,
                    padding: const EdgeInsets.symmetric(
                        vertical: AppEspacio.sm,
                        horizontal: AppEspacio.lg),
                    child: Text(
                      'VISTA PREVIA — lo que ve el cliente en su app',
                      style: AppTexto.metadato.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w600),
                      textAlign: TextAlign.center,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          // 1.25 T62: el contenido vive dentro de una
          // silueta de teléfono (marco, notch y sombra):
          // de un vistazo se distingue «esto es el
          // teléfono del cliente» de la app de gestión.
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(AppEspacio.md),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(36),
                  border: Border.all(
                      color: Colors.white24, width: 3),
                  boxShadow: const [
                    BoxShadow(
                        color: Colors.black54,
                        blurRadius: 18,
                        offset: Offset(0, 6)),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(33),
                  child: Column(
                    children: [
                      // F3B-08 (1.48): el marco se reduce a
                      // CABECERA — la pastilla del notch y
                      // nada más: el contenido de cada
                      // pestaña hace scroll DENTRO del marco
                      // (Expanded central) y la barra de
                      // pestañas del cliente queda FIJA al
                      // pie del marco, sin esconderse al
                      // bajar (antes vivía en el AppBar de
                      // Gestión, fuera del teléfono).
                      Container(
                        color: _grafito,
                        padding: const EdgeInsets.only(
                            top: AppEspacio.sm,
                            bottom: AppEspacio.xs),
                        alignment: Alignment.center,
                        child: Container(
                          width: 96,
                          height: 18,
                          decoration: BoxDecoration(
                            color: Colors.black,
                            borderRadius:
                                BorderRadius.circular(9),
                          ),
                        ),
                      ),
                      Expanded(
                        child: _contenidoTelefono(),
                      ),
                      if (!_cargando && _error == null)
                        Container(
                          color: _grafito,
                          child: TabBar(
                            controller: _tabs,
                            isScrollable: true,
                            tabAlignment: TabAlignment.start,
                            // Yunque 2.34 (F-1): el indicador
                            // viene del tabBarTheme de la
                            // marca; las etiquetas se quedan
                            // aquí porque esta barra vive
                            // sobre grafito (superficie
                            // propia de la vista previa).
                            // Yunque 4 (L3-2): también la
                            // ACTIVA — la del tema se
                            // resuelve por brillo y en tema
                            // claro cae a naranjaTexto
                            // (3,73:1 sobre este grafito
                            // fijo); sobre grafito manda el
                            // naranja de marca local (6,81:1).
                            labelColor: _naranja,
                            unselectedLabelColor: Colors.white70,
                            tabs: const [
                              Tab(text: 'Inicio'),
                              Tab(text: 'Pagos'),
                              Tab(text: 'Suplementos'),
                              Tab(text: 'Plan'),
                              Tab(text: 'Progreso'),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 1.49 (A6d-04): las pestañas pasan de ListView(children:)
  /// a ListView.builder sobre la misma lista de hijos — el
  /// contenido, el orden y el padding son idénticos; lo que
  /// se difiere es la inflación y el layout de las filas
  /// fuera de pantalla (antes las 5 pestañas construían y
  /// medían todas sus tarjetas al abrir la vista previa).
  Widget _lv(List<Widget> hijos) => ListView.builder(
        padding: const EdgeInsets.all(AppEspacio.lg),
        itemCount: hijos.length,
        itemBuilder: (_, i) => hijos[i],
      );

  Widget _contenidoTelefono() {
    // 1.28 (M4-A10/R1M4-B3): con la foto local ya leída, la
    // primera pintura enseña el nombre (y la Casa, que no
    // necesita fecha del servidor) mientras la RPC resuelve;
    // sin foto local, el spinner de siempre.
    if (_cargando && _clienteLocal != null) {
      final semaforo = semaforoVistaPrevia(null, null, esCasa: _esCasa);
      return ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          Text(
              '${_clienteLocal!['nombre'] ?? widget.nombreCliente}',
              style: AppTexto.titulo.copyWith(color: Colors.white)),
          const SizedBox(height: AppEspacio.md),
          if (_esCasa)
            Container(
              padding: const EdgeInsets.all(AppEspacio.md),
              decoration: BoxDecoration(
                color: semaforo.color.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(AppRadio.md),
                border: Border.all(color: semaforo.color),
              ),
              child: Text(
                '${semaforo.titulo} · ${semaforo.subtitulo}',
                style: const TextStyle(color: Colors.white70),
              ),
            )
          else
            const Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      color: _naranja, strokeWidth: 2),
                ),
                SizedBox(width: AppEspacio.sm),
                Text('Verificando el estado con el servidor…',
                    style: TextStyle(color: Colors.white54)),
              ],
            ),
        ],
      );
    }
    return _cargando
                ? const Center(
                    child: CircularProgressIndicator(color: _naranja))
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(AppEspacio.xl),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                  Icons.cloud_off_rounded,
                                  size: 44,
                                  color: Colors.white38),
                              const SizedBox(
                                  height: AppEspacio.md),
                              Text(_error!,
                                  style: const TextStyle(
                                      color: Colors.white70),
                                  textAlign: TextAlign.center),
                              // SL-2 G03-8: el detalle crudo de
                              // la excepción NO se pinta (queda
                              // solo el mensaje amable de _error).
                              const SizedBox(
                                  height: AppEspacio.lg),
                              // 1.36 H-B1 (136-498): la
                              // denegación del dueño no se
                              // «reintenta» — ofrece Volver.
                              if (_error!
                                  .startsWith('Solo el dueño'))
                                OutlinedButton.icon(
                                  icon: const Icon(
                                      Icons.arrow_back_rounded,
                                      size: 18),
                                  label: const Text('Volver'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: _naranja,
                                    side: const BorderSide(
                                        color: _naranja),
                                  ),
                                  onPressed: () =>
                                      Navigator.of(context)
                                          .maybePop(),
                                )
                              else
                                OutlinedButton.icon(
                                  icon: const Icon(
                                      Icons.refresh_rounded,
                                      size: 18),
                                  label: const Text('Reintentar'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: _naranja,
                                    side: const BorderSide(
                                        color: _naranja),
                                  ),
                                  onPressed: _cargar,
                                ),
                            ],
                          ),
                        ),
                      )
                    : TabBarView(
                        controller: _tabs,
                        children: [
                          _tabInicio(),
                          _tabPagos(),
                          _tabSuplementos(),
                          _tabPlan(),
                          _tabProgreso(),
                        ],
                      );
  }

  // ---------------- Inicio ----------------

  Widget _tabInicio() {
    final c = _cliente;
    final nombre = '${c['nombre'] ?? widget.nombreCliente}';
    final plan = '${c['plan'] ?? ''}'.trim();
    final semaforo = semaforoVistaPrevia(
      textoSeguro(c['pagado_hasta']),
      textoSeguro(_meta['fecha_servidor_cuba']),
      esCasa: _esCasa,
    );
    final turno = mapaSeguro(_meta['entrenador_turno']);
    final abierto = _meta['gimnasio_abierto_horario'] == true;
    final totalPagos = _total('total_pagos') ?? _lista('historial_pagos').length;
    final totalCompras =
        _total('total_compras') ?? _lista('historial_compras').length;
    final totalMed = _total('total_mediciones') ??
        _lista('progreso_mediciones').length;
    final totalMarcas =
        _total('total_registros_marcas') ?? _registrosMarcas().length;

    return _lv([
        _tarjeta([
          Row(
            children: [
              _foto(textoSeguro(c['foto_storage']),
                  size: 64, nombre: nombre, circular: true),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(nombre,
                        style: AppTexto.titulo.copyWith(color: Colors.white)),
                    if (plan.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      _chip('Plan: $plan', _naranja),
                    ],
                    const SizedBox(height: 4),
                    Text('Estado: ${etiquetaEstadoVistaPrevia(c['estado'])}',
                        style: AppTexto.secundario.copyWith(color: Colors.white70)),
                  ],
                ),
              ),
            ],
          ),
        ]),
        // Semáforo de membresía (espejo de Clientes).
        Container(
          margin: const EdgeInsets.only(bottom: AppEspacio.sm),
          padding: const EdgeInsets.all(AppEspacio.md),
          decoration: BoxDecoration(
            color: semaforo.color.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(AppRadio.md),
            border: Border.all(
                color: semaforo.color.withValues(alpha: 0.55)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(semaforo.titulo,
                        style: AppTexto.titulo.copyWith(color: semaforo.color)),
                    const SizedBox(height: 2),
                    Text(semaforo.subtitulo,
                        style: AppTexto.secundario.copyWith(color: Colors.white70)),
                  ],
                ),
              ),
              _chip(semaforo.badge, semaforo.color),
            ],
          ),
        ),
        // 1.25 T117 (F1-76): los umbrales de aviso no coinciden
        // a propósito (la app del cliente avisa a los 5 días y
        // Gestión a los 7): se dice en la propia vista para que
        // la diferencia no se lea como un error.
        Padding(
          padding: const EdgeInsets.only(bottom: AppEspacio.sm),
          child: Text(
              'Nota: en la app del cliente el aviso de vencimiento '
              'sale a los 5 días; en Gestión, a los 7.',
              style:
                  // 1.36 H-B1 (136-448): white38 → white54.
                  AppTexto.metadato.copyWith(color: Colors.white54)),
        ),
        // Entrenador de turno: abierto por horario ≠ entrenador asignado.
        _tarjeta([
          Text('ENTRENADOR DE TURNO HOY',
              style: AppTexto.metadato.copyWith(color: _naranja, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          // 1.36 H-C1 (136-487): la rama «asignado» se
          // elige por el NOMBRE no vacío, no por el mapa:
          // un turno sin nombre ya no se pinta como
          // asignado con un «—».
          if (turno.isNotEmpty &&
              '${turno['entrenador_nombre'] ?? ''}'.trim().isNotEmpty) ...[
            Text('${turno['entrenador_nombre'] ?? '—'}',
                style: AppTexto.titulo.copyWith(color: Colors.white, fontWeight: FontWeight.w600)),
            Text(
                'Turno: ${_turnoLegible(turno['turno'])}'
                '${(turno['hora_apertura'] ?? '').toString().isNotEmpty ? ' · desde ${turno['hora_apertura']}' : ''}',
                style: AppTexto.secundario.copyWith(color: Colors.white70)),
          ] else if (abierto)
            const Text('Sin entrenador asignado',
                style: TextStyle(color: Colors.white))
          else
            const Text('Gimnasio cerrado por horario',
                style: TextStyle(color: Colors.white)),
          const SizedBox(height: 4),
          Text(
              // 1.25 T117 (F1-70): si el horario canónico no
              // cargó, el de respaldo se marca «sin confirmar»:
              // no es el horario verificado del gym.
              'Horario: ${_horarioCanonico ?? 'L–V 6:00–12:00 y 14:00–20:00 · Sáb 7:00–12:00 · Dom cerrado (sin confirmar)'}',
              style: AppTexto.metadato.copyWith(color: Colors.white54)),
        ]),
        // Resumen rápido.
        _tituloSeccion('Resumen rápido'),
        _tarjeta([
          _fila('Pagos registrados', '$totalPagos'),
          _fila('Compras de suplementos', '$totalCompras'),
          _fila('Mediciones de progreso', '$totalMed'),
          _fila('Registros de marcas', '$totalMarcas'),
        ]),
      ]);
  }

  String _turnoLegible(Object? t) {
    // 1.36 H-B1 (136-486): coincidencias EXPLÍCITAS —
    // el prefijo suelto de dos letras leía «Mañana» en
    // «martes» o «semana».
    final s = '${t ?? ''}'.toLowerCase();
    if (s.contains('tarde')) return 'Tarde';
    if (s.contains('mañana') ||
        s.contains('manana') ||
        s.contains('matutino')) {
      return 'Mañana';
    }
    return s.isEmpty ? '—' : '$t';
  }

  // ---------------- Pagos ----------------

  Widget _tabPagos() {
    final pagos = _lista('historial_pagos');
    final total = _total('total_pagos');
    return _lv([
        _tarjeta([
          _fila('Mensualidad',
              '${formatoMonto(_cliente['monto_mensualidad'])} CUP',
              destacado: true),
          _fila('Pagado hasta', fechaHumana(_cliente['pagado_hasta'])),
        ]),
        _tituloSeccion('Historial de pagos'),
        if (total != null && total > pagos.length)
          _rotuloCorte(pagos.length, total),
        if (pagos.isEmpty)
          _vacioOscuro(Icons.receipt_long_rounded,
              'Sin pagos registrados',
              'En su app, esta lista saldría vacía.')
        else
          for (final p in pagos)
            _tarjeta([
              Text(
                  '${fechaHumana(p['fecha'])} · ${formatoMonto(p['monto'])} CUP',
                  style: const TextStyle(color: Colors.white)),
              Text(
                  [p['periodo'], p['metodo']]
                      .where((x) => '${x ?? ''}'.isNotEmpty)
                      .join(' · '),
                  style: AppTexto.secundario.copyWith(color: Colors.white70)),
            ]),
      ]);
  }

  // ---------------- Suplementos ----------------

  Widget _tabSuplementos() {
    final catalogo = _lista('catalogo_suplementos');
    final compras = _lista('historial_compras');
    final totalCompras = _total('total_compras');
    final nombresPorId = <int, String>{
      for (final s in catalogo)
        if (s['id'] is num) (s['id'] as num).toInt(): '${s['nombre'] ?? ''}',
    };
    return _lv([
        _tituloSeccion('Catálogo (${catalogo.length})'),
        Padding(
          padding: EdgeInsets.only(bottom: AppEspacio.sm),
          // 1.36 H-B1 (136-500): el rótulo dice lo que
          // SÍ pasa al tocar, no lo que no pasa.
          child: Text(
              'Al tocar un botón se explica qué hace en su app',
              style: AppTexto.metadato.copyWith(color: Colors.white54)),
        ),
        for (final s in catalogo)
          _tarjeta([
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _foto(textoSeguro(s['foto_storage']),
                    size: 64, nombre: '${s['nombre'] ?? ''}'),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text('${s['nombre'] ?? ''}',
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600)),
                          ),
                          _chipDisponibilidad(
                              '${s['disponibilidad'] ?? ''}'),
                        ],
                      ),
                      if ('${s['descripcion'] ?? ''}'.isNotEmpty)
                        Text('${s['descripcion']}',
                            style: AppTexto.secundario.copyWith(color: Colors.white70)),
                      if (_presentacion(s) != null)
                        Text(_presentacion(s)!,
                            style: AppTexto.secundario.copyWith(color: Colors.white70)),
                      Text(
                          'Precio oficial: \$${formatoMonto(s['precio_oficial'])}',
                          style: const TextStyle(
                              color: _naranja,
                              fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // Condición 5: visible por fidelidad. F15 (1.20):
            // ya no es un botón MUERTO — al tocarlo explica
            // qué hace en la app del cliente; la vista previa
            // no envía WhatsApp reales desde el teléfono del
            // dueño.
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _explicarCompraWhatsApp(s),
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                label: const Text('Comprar por WhatsApp'),
                // 1.36 H-C1 (136-495): lado y frente
                // fijados como el «Reintentar» de la misma
                // pantalla — sobre la tarjeta oscura no
                // depende del tema de Gestión.
                style: OutlinedButton.styleFrom(
                  foregroundColor: _naranja,
                  side: const BorderSide(color: _naranja),
                ),
              ),
            ),
          ]),
        const SizedBox(height: 8),
        _tituloSeccion('Compras del cliente'),
        if (totalCompras != null && totalCompras > compras.length)
          _rotuloCorte(compras.length, totalCompras),
        if (compras.isEmpty)
          _vacioOscuro(Icons.shopping_bag_rounded,
              'Sin compras registradas',
              'En su app, esta lista saldría vacía.')
        else
          for (final vc in compras)
            _tarjeta([
              Text(
                  '${fechaHumana(vc['fecha'])} · ${formatoMonto(vc['cantidad'])}x · ${formatoMonto(vc['precio'])} ${vc['moneda'] ?? ''}',
                  style: const TextStyle(color: Colors.white)),
              if (nombresPorId[vc['suplemento_id']] != null)
                Text(nombresPorId[vc['suplemento_id']]!,
                    style: AppTexto.secundario.copyWith(color: Colors.white70)),
            ]),
      ]);
  }

  /// F15: qué hace «Comprar por WhatsApp» en la app del
  /// cliente (en esta vista previa no se envía nada).
  void _explicarCompraWhatsApp(Map<dynamic, dynamic> s) {
    showDialog<void>(
      context: context,
      // 1.36 H-B1 (136-492): el diálogo hereda el tema
      // OSCURO de la vista previa (la app del cliente es
      // oscura), no el tema claro de Gestión.
      builder: (ctx) => Theme(
        data: ThemeData(
          brightness: Brightness.dark,
          colorScheme: const ColorScheme.dark(
            primary: _naranja,
            surface: Color(0xFF1E1E1E),
          ),
        ),
        child: AlertDialog(
        title: const Text('Vista previa'),
        content: Text(
            'En la app del cliente, este botón abre su WhatsApp '
            'con el pedido ya escrito al número del gym '
            '(58191577):\n\n'
            '«Hola, quiero comprar: ${s['nombre'] ?? 'este producto'} '
            '(\$${formatoMonto(s['precio_oficial'])})»\n\n'
            'Aquí es solo una muestra: no se envía ningún mensaje.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Entendido'),
            ),
          ],
        ),
      ),
    );
  }

  String? _presentacion(Map<dynamic, dynamic> s) {
    final partes = <String>[];
    final pv = s['peso_valor'];
    final pu = '${s['peso_unidad'] ?? ''}'.trim();
    if (pv != null) {
      partes.add(pu.isEmpty ? formatoMonto(pv) : '${formatoMonto(pv)} $pu');
    }
    final sv = s['servicios_estandar'];
    if (sv != null) partes.add('${formatoMonto(sv)} servicios');
    return partes.isEmpty ? null : partes.join(' · ');
  }

  // ---------------- Plan ----------------

  Widget _tabPlan() {
    final planCrudo = _datos?['plan_nutricional'];
    final plan = planCrudo == null ? null : mapaSeguro(planCrudo);
    // 1.36 H-B1 (136-488): un mapa VACÍO también es
    // «sin plan» (antes pintaba la tarjeta con «—»).
    if (plan == null || plan.isEmpty) {
      return Center(
        child: _vacioOscuro(Icons.restaurant_menu_rounded,
            'Sin plan asignado',
            'En su app, aquí iría su plan nutricional.'),
      );
    }
    final detalle = '${plan['detalle'] ?? ''}';
    return _lv([
        _tarjeta([
          Text('Objetivo: ${plan['objetivo'] ?? '—'}',
              style: const TextStyle(
                  color: Colors.white, fontWeight: FontWeight.w600)),
          // 1.25 T117 (F1-71): fecha legible, no el ISO crudo.
          Text('Actualizado: ${fechaHumana(plan['actualizado_en'])}',
              style: AppTexto.secundario.copyWith(color: Colors.white70)),
        ]),
        if (detalle.isNotEmpty)
          _tarjeta([
            MarkdownBody(
              data: detalle,
              styleSheet: MarkdownStyleSheet(
                p: AppTexto.cuerpo.copyWith(
                    color: Colors.white70, height: 1.4),
                h1: AppTexto.tituloPagina.copyWith(color: Colors.white),
                h2: AppTexto.titulo.copyWith(color: Colors.white),
                h3: AppTexto.titulo.copyWith(color: Colors.white),
                strong: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold),
                listBullet: const TextStyle(color: Colors.white70),
                // 1.36 H-B1 (136-501): los enlaces del
                // plan no navegan en la vista previa —
                // se pintan como texto normal, sin prometer
                // un toque que no lleva a ningún sitio.
                a: AppTexto.cuerpo.copyWith(color: Colors.white70),
                // 1.36 H-C1 (136-493): citas y código
                // también en tokens espejo (antes caían a
                // los defaults del tema de Gestión).
                blockquote: AppTexto.cuerpo.copyWith(
                    color: Colors.white70,
                    fontStyle: FontStyle.italic),
                blockquoteDecoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.06),
                  border: const Border(
                      left: BorderSide(color: _naranja, width: 3)),
                ),
                code: AppTexto.metadato.copyWith(
                    color: Colors.white,
                    backgroundColor:
                        Colors.white.withValues(alpha: 0.10)),
              ),
            ),
          ]),
      ]);
  }

  // ---------------- Progreso ----------------

  List<dynamic> _registrosMarcas() {
    final m = mapaSeguro(_datos?['marcas']);
    final regs = m['registros'];
    return regs is List ? List<dynamic>.from(regs) : const [];
  }

  Widget _tabProgreso() {
    final mediciones = _lista('progreso_mediciones');
    final totalMed = _total('total_mediciones');
    final marcas = mapaSeguro(_datos?['marcas']);
    final recordsCrudos = marcas['records'];
    final records = recordsCrudos is List
        ? List<dynamic>.from(recordsCrudos)
        : const <dynamic>[];
    final registros = _registrosMarcas();
    final totalReg = _total('total_registros_marcas');
    return _lv([
        _tituloSeccion('Mediciones'),
        if (totalMed != null && totalMed > mediciones.length)
          _rotuloCorte(mediciones.length, totalMed),
        if (mediciones.isEmpty)
          _vacioOscuro(Icons.monitor_weight_rounded,
              'Sin mediciones registradas',
              'En su app, esta lista saldría vacía.')
        else ...[
          _tarjetaMedicion(mediciones.first,
              destacada: true,
              anterior:
                  mediciones.length > 1 ? mediciones[1] : null),
          // 1.25 T63: la tendencia de peso y grasa tras
          // la destacada — «¿va mejorando?» se responde
          // con la línea, sin restar de cabeza.
          _tarjetaTendencia(mediciones),
          for (final m in mediciones.skip(1)) _tarjetaMedicion(m),
        ],
        const SizedBox(height: 8),
        _tituloSeccion('Marcas — récords'),
        if (records.isEmpty)
          _vacioOscuro(Icons.emoji_events_rounded,
              'Sin marcas registradas',
              'En su app, esta lista saldría vacía.')
        else
          for (final r in records)
            _tarjeta([
              Row(
                children: [
                  // 1.36 H-C1 (136-494): blanco fijo de la
                  // pantalla espejo, como el resto (el
                  // textoSecundario del tema de Gestión
                  // salía gris sobre el grafito).
                  const Icon(Icons.emoji_events_rounded,
                      color: Colors.white70, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                        '${r['ejercicio_nombre'] ?? 'Ejercicio #${r['ejercicio_id'] ?? '—'}'}',
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600)),
                  ),
                  Text('${formatoMonto(r['peso'])} kg',
                      style: const TextStyle(
                          color: _naranja, fontWeight: FontWeight.bold)),
                ],
              ),
              Text(fechaHumana(r['fecha']),
                  style: AppTexto.secundario.copyWith(color: Colors.white70)),
            ]),
        if (registros.isNotEmpty) ...[
          const SizedBox(height: 8),
          _tituloSeccion('Historial de marcas'),
          if (totalReg != null && totalReg > registros.length)
            _rotuloCorte(registros.length, totalReg),
          for (final r in registros)
            _tarjeta([
              Text(
                  '${r['ejercicio_nombre'] ?? 'Ejercicio #${r['ejercicio_id'] ?? '—'}'} · ${formatoMonto(r['peso'])} kg',
                  style: const TextStyle(color: Colors.white)),
              Text(fechaHumana(r['fecha']),
                  style: AppTexto.secundario.copyWith(color: Colors.white70)),
            ]),
        ],
      ]);
  }

  /// 1.25 T63: tarjeta de tendencia con las líneas de
  /// peso y grasa en orden cronológico y la variación
  /// total de la serie visible. Sin color bueno/malo.
  Widget _tarjetaTendencia(List<Map<String, dynamic>> mediciones) {
    // 1.49 (A6d-06): cada serie de tendencia se calcula
    // UNA vez (antes hasta 4: hayPeso/hayGrasa y otra vez
    // dentro de cada linea).
    final seriePeso = serieTendenciaVistaPrevia(mediciones, 'peso_kg');
    final serieGrasa =
        serieTendenciaVistaPrevia(mediciones, 'grasa_pct');
    Widget linea(String nombre, String clave, String unidad) {
      final serie = clave == 'peso_kg' ? seriePeso : serieGrasa;
      if (serie.length < 2) return const SizedBox.shrink();
      final d = serie.last - serie.first;
      return Padding(
        padding: const EdgeInsets.only(top: AppEspacio.sm),
        child: Row(
          children: [
            SizedBox(
              width: 92,
              child: Text(
                  '$nombre\n'
                  '${formatoMonto(serie.first)} → '
                  '${formatoMonto(serie.last)} $unidad',
                  style: AppTexto.secundario
                      .copyWith(color: Colors.white70)),
            ),
            Expanded(
              child: SizedBox(
                height: 34,
                child: CustomPaint(
                  painter: _SparkPainter(serie),
                  size: Size.infinite,
                ),
              ),
            ),
            const SizedBox(width: AppEspacio.sm),
            Text(
                d == 0
                    ? 'sin cambio'
                    : '${d > 0 ? '▲' : '▼'} ${formatoMonto(d.abs())}',
                style: AppTexto.secundario.copyWith(color: _naranja)),
          ],
        ),
      );
    }

    final hayPeso = seriePeso.length >= 2;
    final hayGrasa = serieGrasa.length >= 2;
    if (!hayPeso && !hayGrasa) return const SizedBox.shrink();
    return _tarjeta([
      const Text('Tendencia',
          style: TextStyle(
              color: Colors.white, fontWeight: FontWeight.bold)),
      if (hayPeso) linea('Peso', 'peso_kg', 'kg'),
      if (hayGrasa) linea('Grasa', 'grasa_pct', '%'),
    ]);
  }

  Widget _tarjetaMedicion(dynamic m,
      {bool destacada = false, dynamic anterior}) {
    final medidas = <String>[
      if (m['peso_kg'] != null) 'Peso ${formatoMonto(m['peso_kg'])} kg',
      if (m['grasa_pct'] != null) 'Grasa ${formatoMonto(m['grasa_pct'])} %',
      if (m['pecho_cm'] != null) 'Pecho ${formatoMonto(m['pecho_cm'])} cm',
      if (m['brazo_cm'] != null) 'Brazo ${formatoMonto(m['brazo_cm'])} cm',
      if (m['cintura_cm'] != null)
        'Cintura ${formatoMonto(m['cintura_cm'])} cm',
      if (m['cadera_cm'] != null)
        'Cadera ${formatoMonto(m['cadera_cm'])} cm',
      if (m['muslo_cm'] != null) 'Muslo ${formatoMonto(m['muslo_cm'])} cm',
    ];
    // 1.25 T117 (F1-75): en la medición destacada, el cambio
    // desde la anterior (peso, grasa, cintura) con flecha; sin
    // color de bueno/malo: si subió o bajó es bueno depende
    // del objetivo del cliente, que esta vista no conoce.
    final deltas = <String>[];
    if (destacada && anterior != null) {
      void delta(String clave, String nombre, String unidad) {
        final a = m[clave], b = anterior[clave];
        if (a is num && b is num) {
          final d = a.toDouble() - b.toDouble();
          if (d != 0) {
            deltas.add('$nombre ${d > 0 ? '▲' : '▼'} '
                '${formatoMonto(d.abs())} $unidad');
          }
        }
      }

      delta('peso_kg', 'Peso', 'kg');
      delta('grasa_pct', 'Grasa', '%');
      delta('cintura_cm', 'Cintura', 'cm');
    }
    return _tarjeta([
      Row(
        children: [
          Expanded(
            child: Text(fechaHumana(m['fecha']),
                style: TextStyle(
                    color: Colors.white,
                    fontWeight:
                        destacada ? FontWeight.bold : FontWeight.normal)),
          ),
          if (destacada) _chip('Última', _naranja),
        ],
      ),
      if (medidas.isNotEmpty)
        Text(medidas.join(' · '),
            style:
                AppTexto.secundario.copyWith(color: Colors.white70)),
      if (deltas.isNotEmpty)
        Text('Desde la anterior: ${deltas.join(' · ')}',
            style: AppTexto.secundario.copyWith(color: _naranja)),
      if ('${m['notas'] ?? ''}'.isNotEmpty)
        Text('${m['notas']}',
            style:
                AppTexto.secundario.copyWith(color: Colors.white54)),
    ]);
  }

  // ---------------- Piezas comunes ----------------

  Widget _rotuloCorte(int mostrados, int total) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Text('Mostrando últimos $mostrados de $total',
          style: AppTexto.metadato.copyWith(color: Colors.white54)),
    );
  }

  Widget _foto(String? ref,
      {required double size,
      required String nombre,
      bool circular = false}) {
    final radio = circular ? size / 2 : 12.0;
    Widget fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: _naranja.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(radio),
      ),
      alignment: Alignment.center,
      child: Text(_iniciales(nombre),
          style: TextStyle(
              color: _naranja,
              fontWeight: FontWeight.bold,
              fontSize: size * 0.36)),
    );
    if (ref == null || ref.isEmpty) return fallback;
    // Panel de código: URL vía el SDK de Storage (codifica la ruta;
    // la concatenación manual rompía con espacios/#/? en el nombre).
    final ruta = ref.startsWith('/') ? ref.substring(1) : ref;
    final url = Supabase.instance.client.storage
        .from(AppConfig.bucketFotos)
        .getPublicUrl(ruta);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radio),
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        // 1.49 (A6d-05): la foto se pinta a [size] dp (64 en
        // el catálogo y la cabecera): decodificar a ese ancho
        // físico, no a la resolución original del archivo.
        cacheWidth:
            (size * MediaQuery.devicePixelRatioOf(context)).round(),
        errorBuilder: (_, __, ___) => fallback,
        loadingBuilder: (context, child, progress) =>
            progress == null ? child : fallback,
      ),
    );
  }

  String _iniciales(String nombre) {
    final partes = nombre.trim().split(RegExp(r'\s+'));
    if (partes.isEmpty || partes.first.isEmpty) return 'IB';
    if (partes.length == 1) return partes.first[0].toUpperCase();
    return '${partes[0][0]}${partes[1][0]}'.toUpperCase();
  }

  Widget _tituloSeccion(String t) {
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.xs, bottom: AppEspacio.sm),
      child: Text(t,
          style: AppTexto.titulo.copyWith(color: _naranja)),
    );
  }

  Widget _tarjeta(List<Widget> hijos) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppEspacio.sm),
      padding: const EdgeInsets.all(AppEspacio.md),
      decoration: BoxDecoration(
        color: _colorTarjeta,
        borderRadius: BorderRadius.circular(AppRadio.md),
        border:
            Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: hijos,
      ),
    );
  }

  // 1.25 T117 (F1-73): vacío propio de esta pantalla espejo —
  // icono, título y subtítulo en su lenguaje oscuro. El
  // EstadoVacio de Gestión pertenece al tema de Gestión y
  // aquí rompería la fidelidad con la app del cliente.
  Widget _vacioOscuro(
      IconData icono, String titulo, String subtitulo) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppEspacio.lg),
      child: Column(
        children: [
          Icon(icono, size: 36, color: Colors.white24),
          const SizedBox(height: AppEspacio.sm),
          Text(titulo,
              style: const TextStyle(
                  color: Colors.white70,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(subtitulo,
              style:
                  // 1.36 H-B1 (136-448): white38 → white54.
                  AppTexto.metadato.copyWith(color: Colors.white54),
              textAlign: TextAlign.center),
        ],
      ),
    );
  }

  Widget _fila(String etiqueta, String valor, {bool destacado = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Text('$etiqueta: ',
              style:
                  AppTexto.cuerpo.copyWith(color: Colors.white70)),
          Expanded(
            child: Text(valor,
                style: AppTexto.cuerpo.copyWith(color: destacado ? _naranja : Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Widget _chip(String texto, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppEspacio.sm, vertical: AppEspacio.xs),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(AppRadio.md),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(texto, style: AppTexto.metadato.copyWith(color: color)),
    );
  }

  Widget _chipDisponibilidad(String disp) {
    // 1.25 T117 (F1-72): sin texto no hay pastilla (antes la
    // cadena vacía caía en el «resto» rojo y pintaba una
    // pastilla vacía en rojo); el color se mapea por
    // contenido, no por igualdad exacta con dos frases.
    final t = disp.trim().toLowerCase();
    if (t.isEmpty) return const SizedBox.shrink();
    // 1.36 H-B1 (136-485): la NEGACIÓN manda — «no
    // disponible» contiene «dispon» y salía VERDE.
    // 20×20 T2 · S03-226: la negación no cubría
    // «indisponible» ni «sin disponibilidad»: ambas
    // contienen «dispon» y caían en VERDE, afirmando al
    // cliente una disponibilidad que el texto niega.
    final negado = t.contains('no dispon') ||
        t.contains('indispon') ||
        t.contains('sin dispon') ||
        t.contains('sin stock') ||
        t.contains('no hay');
    final color = (negado || t.contains('agot'))
        ? Colors.red
        : (t.contains('últim') || t.contains('ultim'))
            ? Colors.amber
            : t.contains('dispon')
                ? Colors.green
                : Colors.white54;
    return _chip(disp, color);
  }
}


/// 1.25 T63: los valores de [clave] de las mediciones en
/// orden CRONOLÓGICO (la vista las trae recientes
/// primero), solo los numéricos presentes.
List<double> serieTendenciaVistaPrevia(
    List<Map<String, dynamic>> mediciones, String clave) {
  final valores = <double>[];
  for (final m in mediciones.reversed) {
    // 1.50 (A6d-28): la lista ya viene saneada de _lista;
    // fuera el cast `(m as Map)` en caliente.
    final v = m[clave];
    if (v is num) valores.add(v.toDouble());
  }
  return valores;
}

/// 1.25 T63: línea de tendencia mínima — puntos unidos,
/// primero y último resaltados.
class _SparkPainter extends CustomPainter {
  final List<double> serie;
  const _SparkPainter(this.serie);

  @override
  void paint(Canvas canvas, Size size) {
    if (serie.length < 2) return;
    var min = serie.first, max = serie.first;
    for (final v in serie) {
      if (v < min) min = v;
      if (v > max) max = v;
    }
    final rango = (max - min) == 0 ? 1.0 : (max - min);
    Offset punto(int i) => Offset(
          size.width * i / (serie.length - 1),
          size.height -
              4 -
              (serie[i] - min) / rango * (size.height - 8),
        );
    final trazo = Paint()
      ..color = AppColores.naranja
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke;
    final camino = Path()..moveTo(punto(0).dx, punto(0).dy);
    for (var i = 1; i < serie.length; i++) {
      camino.lineTo(punto(i).dx, punto(i).dy);
    }
    canvas.drawPath(camino, trazo);
    final puntoPint = Paint()..color = Colors.white;
    for (var i = 0; i < serie.length; i++) {
      canvas.drawCircle(punto(i), i == serie.length - 1 ? 3 : 1.8,
          i == serie.length - 1
              ? (Paint()..color = AppColores.naranja)
              : puntoPint);
    }
  }

  @override
  bool shouldRepaint(_SparkPainter old) => old.serie != serie;
}
