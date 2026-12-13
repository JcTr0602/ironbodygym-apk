/// Plantillas de mensajes G1 (Bloque 2 NÚCLEO, 1.10.0, Argón
/// AMARILLO ajuste 6).
///
/// Lista, creación, edición, vista previa y envío por WhatsApp.
/// El render usa SOLO la lista blanca (ver plantilla_mensaje.dart):
/// motivo, otorgado_por, notas y comparativas jamás salen.
/// Antes de enviar, si la sync lleva > 2 h o hay ops en cola, se
/// muestra el aviso no bloqueante (no impide enviar).
library;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth.dart';
import '../cliente_protegido.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../plantilla_mensaje.dart';
import '../precio_cobro.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import '../app_log.dart';

class PlantillasScreen extends StatefulWidget {
  const PlantillasScreen({super.key});
  @override
  State<PlantillasScreen> createState() => _PlantillasScreenState();
}

class _PlantillasScreenState extends State<PlantillasScreen> {
  var _cargando = true;
  List<Map<String, dynamic>> _plantillas = [];

  /// Titular nº 5 DECIDIDO (P-GES-63): envían dueño +
  /// entrenadores; solo lectura solo mira.
  bool get _puedeEnviar => puedeEnviarPlantillas(
        haySesion: AuthService().session != null,
        esSoloLectura: AuthService().esSoloLectura,
      );

  @override
  void initState() {
    super.initState();
    _cargar();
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
    } finally {
      if (mounted && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos() async {
    final lista = await listarPlantillas();
    if (!mounted) return;
    setState(() {
      _plantillas = lista;
      _cargando = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron( 'Plantillas de mensajes'),
      floatingActionButton: AuthService().isOwner
          ? FloatingActionButton.extended(
              onPressed: () async {
                await _editarPlantilla(context, null);
                _cargar();
              },
              icon: const Icon(Icons.add_rounded),
              label: const Text('Nueva plantilla'),
            )
          : null,
      // 1.23 B7+T7: cruce por tipo de estado y vacío compartido.
      body: CruceEstados(
        estado: _cargando
            ? 'cargando'
            : _plantillas.isEmpty
                ? 'vacio'
                : 'contenido',
        child: _cargando
            ? const EstadoCargando(texto: 'Cargando plantillas…')
            : _plantillas.isEmpty
                ? const EstadoVacio(
                    icono: Icons.message_rounded,
                    titulo: 'Sin plantillas.',
                    subtitulo: 'Crea la primera con el botón +.')
                : RefrescoIron(
                  onRefresh: _cargar,
                  child: ListView(
                    padding: const EdgeInsets.all(AppEspacio.lg),
                    children: [
                      const Text(
                        // 1.25 T42: también vale la sintaxis
                        // simple de Campañas ({nombre}).
                        'Variables permitidas: {{nombre}}, '
                        '{{fecha_vencimiento}}, {{monto_a_pagar_vigente}}, '
                        '{{dias_restantes}}, {{folio_recibo}} '
                        '(también vale {nombre}, como en Campañas). '
                        'Cualquier otra variable queda sin sustituir.',
                        style: AppTexto.secundario,
                      ),
                      const SizedBox(height: 12),
                      for (final p in _plantillas)
                        Card(
                          child: ListTile(
                            leading: Icon(Icons.message_rounded,
                                color: AppColores.textoSecundario(context)),
                            title: Text('${p['nombre']}'),
                            subtitle: Text('${p['cuerpo']}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis),
                            onTap: () => _vistaPrevia(p),
                            trailing: AuthService().isOwner
                                ? PopupMenuButton<String>(
                                    popUpAnimationStyle: estiloAparicionMenuDe(context),
                                    onSelected: (v) async {
                                      if (v == 'editar') {
                                        await _editarPlantilla(
                                            context, p);
                                        _cargar();
                                      } else if (v == 'eliminar') {
                                        // SL-10 G04-7: una
                                        // plantilla compartida
                                        // no se borra de un
                                        // toque: confirmación
                                        // estándar de la casa.
                                        final ok =
                                            await DialogoApp.confirmar(
                                          context,
                                          titulo:
                                              '¿Eliminar la plantilla?',
                                          mensaje:
                                              '«${p['nombre']}» dejará de estar disponible en todos los dispositivos del negocio.',
                                          aceptar: 'Eliminar',
                                          peligro: true,
                                        );
                                        if (!ok || !mounted) return;
                                        await eliminarPlantilla(
                                            '${p['id']}');
                                        _cargar();
                                      }
                                    },
                                    itemBuilder: (_) => const [
                                      PopupMenuItem(
                                          value: 'editar',
                                          child: Text('Editar')),
                                      PopupMenuItem(
                                          value: 'eliminar',
                                          child: Text('Eliminar')),
                                    ],
                                  )
                                : null,
                          ),
                        ),
                    ],
                  ),
                ),
        ),
    );
  }

  Future<void> _editarPlantilla(
      BuildContext context, Map<String, dynamic>? p) async {
    // P-GES-63: el editor es una pantalla COMPLETA que
    // valida DENTRO (errores junto a cada campo) y conserva
    // lo tecleado hasta guardar; el diálogo modal anterior
    // validaba fuera, al volver, y el texto se perdía.
    final datos =
        await Navigator.of(context).push<({String nombre, String cuerpo})>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _EditorPlantillaScreen(plantilla: p),
      ),
    );
    if (datos == null || !context.mounted) return;
    if (p == null) {
      await crearPlantilla(datos.nombre.trim(), datos.cuerpo.trim());
    } else {
      await editarPlantilla(
          '${p['id']}', datos.nombre.trim(), datos.cuerpo.trim());
    }
  }

  /// Vista previa con datos de ejemplo + aviso de frescura real.
  /// P-GES-63: la previa compone EXACTAMENTE el texto que
  /// saldría (con la línea de cierre de la casa, vía
  /// textoFinalEnvioPlantilla) y el monto de ejemplo es
  /// 4.000 CUP ETIQUETADO como ejemplo (antes fijaba
  /// «2000 CUP» sin decir que era un ejemplo, y la previa
  /// no enseñaba la línea que el envío sí añadía).
  Future<void> _vistaPrevia(Map<String, dynamic> p) async {
    final ejemplo = {
      'nombre': 'Ejemplo Pérez',
      'fecha_vencimiento': '20/11/2026',
      'monto_a_pagar_vigente': '4000 CUP',
      'dias_restantes': '5',
      'folio_recibo': '—',
    };
    final render = renderPlantilla('${p['cuerpo']}', ejemplo);
    final textoPrevia =
        textoFinalEnvioPlantilla(render.texto, lineaMensajeAutomatico);
    final aviso = await _avisoReal();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Vista previa: ${p['nombre']}',
        iconoTitulo: Icons.preview_rounded,
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Datos de ejemplo: el monto (4.000 CUP) '
                'y las fechas no son de ningún cliente.',
                style: AppTexto.secundario),
            const SizedBox(height: AppEspacio.sm),
            Text(textoPrevia),
            if (render.bloqueadas.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.sm),
                child: Text(
                  'Variables NO permitidas (quedaron sin sustituir): '
                  '${render.bloqueadas.map((b) => '{{$b}}').join(', ')}',
                  style: TextStyle(color: AppColores.errorTexto(context)),
                ),
              ),
            if (aviso != null)
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.sm),
                child: Text(aviso,
                    style: TextStyle(color: AppColores.alertaTexto(context))),
              ),
            if (!_puedeEnviar)
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.sm),
                child: Text(
                  AuthService().esSoloLectura
                      ? 'Tu cuenta es de solo lectura: puedes ver '
                          'las plantillas, no enviarlas.'
                      : 'Sin sesión resuelta no se puede enviar.',
                  style: AppTexto.secundario,
                ),
              ),
          ],
        ),
        acciones: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cerrar')),
          if (_puedeEnviar)
            FilledButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await _enviarACliente(p);
                },
                child: const Text('Enviar a un cliente')),
        ],
      ),
    );
  }

  Future<String?> _avisoReal() async {
    try {
      final ts = await LocalDb.instance.getMeta('ultimo_pull_ts');
      final pendientes = await LocalDb.instance.countPendingOps();
      return avisoFrescura(
          ultimoPullIso: ts,
          opsPendientes: pendientes,
          ahora: ahoraHabana());
    } catch (_) {
      // G-A-56: si la frescura no se puede comprobar, el
      // diálogo lo dice — antes el fallo devolvía null y el
      // envío salía sin aviso alguno.
      return 'No se pudo comprobar la frescura de los datos; '
          'pueden no estar al día.';
    }
  }

  /// Enviar: elige cliente, renderiza con SUS datos y abre wa.me.
  /// No registra nada (como el teléfono tocable de la ficha).
  /// P-GES-63: la confirmación enseña cliente, teléfono
  /// destino, periodo y método ELEGIBLES — cambiarlos
  /// recalcula el monto con el motor de precios (antes se
  /// forzaba periodo 'mensual' + metodo 'efectivo': una
  /// transferencia de 5.000 salía como 4.000) — y los
  /// bloqueos verdaderos (variables no permitidas,
  /// {{folio_recibo}}) IMPIDEN el envío por esta vía.
  Future<void> _enviarACliente(Map<String, dynamic> p) async {
    if (!_puedeEnviar) {
      mostrarSnack(context,
          'Tu cuenta no puede enviar plantillas (solo lectura).',
          significado: SignificadoChip.alerta);
      return;
    }
    // 1.50 (A10-18·j): TODO el envío va envuelto — un
    // fallo a mitad (lista de clientes, diálogos, apertura)
    // ya no escapa en silencio: UN único aviso breve y
    // bitácora SIN el contenido del mensaje ni datos del
    // cliente (solo el tipo de fallo), y SIN reenvío
    // automático.
    try {
      await _enviarAClienteInterno(p);
    } catch (e) {
      AppLog.error('plantillas', 'enviar_cliente_fallo',
          d: '${e.runtimeType}');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo completar el envío. Inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
    }
  }

  Future<void> _enviarAClienteInterno(Map<String, dynamic> p) async {
    final todos = await listaClientes('');
    final cliente = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => _DialogoElegirClientePlantilla(todos: todos),
    );
    if (cliente == null || !mounted) return;
    final ph = '${cliente['pagado_hasta'] ?? ''}';
    var dias = '—';
    // Yunque B (YB-CLI-08): días contados en UTC vía
    // fechaIsoEstricta — con medianoches locales, la variable
    // {dias} del mensaje salía con un día de desfase al
    // cruzar el cambio de hora.
    final hastaD = fechaIsoEstricta(ph);
    final hoyD = fechaIsoEstricta(hoyHabanaIso());
    int? diasVenc;
    if (hastaD != null && hoyD != null) {
      diasVenc = hastaD.difference(hoyD).inDays;
      dias = diasVenc < 0 ? '0' : '$diasVenc';
    }
    final aviso = await _avisoReal();
    if (!mounted) return;
    final textoEnvio = await showDialog<String>(
      context: context,
      builder: (ctx) => _DialogoConfirmarEnvioPlantilla(
        plantilla: p,
        cliente: cliente,
        diasRestantes: dias,
        diasVenc: diasVenc,
        avisoFrescura: aviso,
      ),
    );
    if (textoEnvio == null || !mounted) return;
    // 1.32 (D-5, familia teléfono efectivo): la plantilla va
    // al teléfono EFECTIVO (movil primero), no al crudo.
    final tel = telefonoEfectivoWa(cliente);
    if (tel.isEmpty) {
      mostrarSnack(context, 'El cliente no tiene un teléfono válido.', significado: SignificadoChip.alerta);
      return;
    }
    final url = Uri.parse(
        'https://wa.me/$tel?text=${Uri.encodeComponent(textoEnvio)}');
    // 1.39 G3-05: launchUrl puede devolver false SIN lanzar:
    // WhatsApp no abrió y hay que decirlo (antes el false se
    // ignoraba y el envío parecía hecho). Esta vía no registra
    // estado, así que no hay marca que revertir: solo el aviso.
    bool abrio;
    try {
      abrio = await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      abrio = false;
    }
    if (!abrio) {
      // A10-18·j: también queda en bitácora (sin contenido
      // del mensaje), con el mismo único aviso breve.
      AppLog.error('plantillas', 'enviar_cliente_fallo',
          d: 'whatsapp_no_abrio');
      if (!mounted) return;
      mostrarSnack(context, 'No se pudo abrir WhatsApp.', significado: SignificadoChip.error);
    }
  }
}

/// P-GES-63: editor de plantilla a PANTALLA COMPLETA.
/// Valida DENTRO (el error va junto a su campo y Guardar
/// queda deshabilitado hasta que todo vale) y conserva lo
/// tecleado hasta guardar o cancelar — el diálogo modal
/// anterior validaba al volver y el texto se perdía. Las
/// variables salen de la única fuente [kVariablesPlantilla].
/// Devuelve los textos al guardar o null si se cancela.
class _EditorPlantillaScreen extends StatefulWidget {
  final Map<String, dynamic>? plantilla;
  const _EditorPlantillaScreen({required this.plantilla});

  @override
  State<_EditorPlantillaScreen> createState() =>
      _EditorPlantillaScreenState();
}

class _EditorPlantillaScreenState extends State<_EditorPlantillaScreen> {
  late final TextEditingController _nombreCtrl;
  late final TextEditingController _cuerpoCtrl;

  @override
  void initState() {
    super.initState();
    final p = widget.plantilla;
    _nombreCtrl = TextEditingController(text: '${p?['nombre'] ?? ''}');
    _cuerpoCtrl = TextEditingController(text: '${p?['cuerpo'] ?? ''}');
  }

  @override
  void dispose() {
    _nombreCtrl.dispose();
    _cuerpoCtrl.dispose();
    super.dispose();
  }

  bool get _nombreOk => _nombreCtrl.text.trim().isNotEmpty;
  bool get _cuerpoOk => _cuerpoCtrl.text.trim().isNotEmpty;

  /// Variables del cuerpo que NO están en la lista blanca:
  /// se avisan en vivo bajo el campo (quedarán literales).
  List<String> get _variablesFuera {
    final r = renderPlantilla(_cuerpoCtrl.text, const {});
    return r.bloqueadas;
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.plantilla;
    return Scaffold(
      appBar: appBarIron(
          p == null ? 'Nueva plantilla' : 'Editar plantilla'),
      body: ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          TextField(
            controller: _nombreCtrl,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'Nombre',
              border: const OutlineInputBorder(),
              errorText: _nombreOk ? null : 'El nombre es obligatorio.',
            ),
          ),
          const SizedBox(height: AppEspacio.md),
          TextField(
            controller: _cuerpoCtrl,
            onChanged: (_) => setState(() {}),
            maxLines: 10,
            decoration: InputDecoration(
              labelText: 'Texto (usa {{variable}})',
              border: const OutlineInputBorder(),
              errorText: _cuerpoOk ? null : 'El texto es obligatorio.',
            ),
          ),
          if (_cuerpoOk && _variablesFuera.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppEspacio.sm),
              child: Text(
                'Ojo: ${_variablesFuera.map((v) => '{{$v}}').join(', ')} '
                'no está en las variables permitidas y quedará '
                'sin sustituir en el mensaje.',
                style: TextStyle(color: AppColores.alertaTexto(context)),
              ),
            ),
          const SizedBox(height: AppEspacio.sm),
          Wrap(
            spacing: 6,
            children: [
              for (final v in kVariablesPlantilla)
                ActionChip(
                  label: Text('{{$v}}'),
                  onPressed: () {
                    final t = _cuerpoCtrl.text;
                    _cuerpoCtrl.text = '$t {{$v}}';
                    setState(() {});
                  },
                ),
            ],
          ),
          const SizedBox(height: AppEspacio.xl),
          FilledButton(
            onPressed: (_nombreOk && _cuerpoOk)
                ? () => Navigator.pop(context,
                    (nombre: _nombreCtrl.text, cuerpo: _cuerpoCtrl.text))
                : null,
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
  }
}

/// P-GES-63: confirmación de envío de una plantilla a un
/// cliente. Enseña cliente, teléfono destino, periodo y
/// método ELEGIBLES: al cambiarlos, el monto se recalcula
/// con el motor (precioCobroParaCliente) y el texto se
/// recompone — la confirmación pinta exactamente lo que
/// saldrá. Los bloqueos (bloqueosEnvioPlantilla) apagan el
/// botón de enviar. Devuelve el texto final o null.
class _DialogoConfirmarEnvioPlantilla extends StatefulWidget {
  final Map<String, dynamic> plantilla;
  final Map<String, dynamic> cliente;
  final String diasRestantes;
  final int? diasVenc;
  final String? avisoFrescura;
  const _DialogoConfirmarEnvioPlantilla({
    required this.plantilla,
    required this.cliente,
    required this.diasRestantes,
    required this.diasVenc,
    required this.avisoFrescura,
  });

  @override
  State<_DialogoConfirmarEnvioPlantilla> createState() =>
      _DialogoConfirmarEnvioPlantillaState();
}

class _DialogoConfirmarEnvioPlantillaState
    extends State<_DialogoConfirmarEnvioPlantilla> {
  String _periodo = 'mensual';
  String _metodo = 'efectivo';
  PrecioCobro? _precio;
  String? _errorPrecio;
  bool _calculando = true;
  // A10-17·j: generación del recálculo de precio — una
  // respuesta tardía de un periodo/método anterior no
  // puede pisar el precio vigente.
  int _genPrecio = 0;

  @override
  void initState() {
    super.initState();
    _recalcular();
  }

  Future<void> _recalcular() async {
    final gen = ++_genPrecio;
    final periodo = _periodo;
    final metodo = _metodo;
    setState(() {
      _calculando = true;
      _errorPrecio = null;
    });
    try {
      final precio = await precioCobroParaCliente(
          cliente: widget.cliente, periodo: periodo, metodo: metodo);
      if (!mounted || gen != _genPrecio) return;
      setState(() {
        _precio = precio;
        _calculando = false;
      });
    } catch (e) {
      if (!mounted || gen != _genPrecio) return;
      setState(() {
        _precio = null;
        _errorPrecio = '$e';
        _calculando = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cliente = widget.cliente;
    final cuerpo = '${widget.plantilla['cuerpo']}';
    final ph = '${cliente['pagado_hasta'] ?? ''}';
    final tel = telefonoEfectivoWa(cliente);
    final datos = {
      'nombre': '${cliente['nombre'] ?? ''}',
      'fecha_vencimiento':
          ph.length >= 10 ? fmtFecha(ph.substring(0, 10)) : '—',
      'monto_a_pagar_vigente':
          _precio == null ? '…' : '${fmtMonto(_precio!.monto)} CUP',
      'dias_restantes': widget.diasRestantes,
      'folio_recibo': '—',
    };
    final render = renderPlantilla(cuerpo, datos);
    final bloqueos =
        bloqueosEnvioPlantilla(render: render, cuerpo: cuerpo);
    final textoFinal =
        textoFinalEnvioPlantilla(render.texto, lineaMensajeAutomatico);
    final puedeEnviar = !_calculando &&
        _precio != null &&
        bloqueos.isEmpty &&
        tel.isNotEmpty;
    return DialogoApp(
      titulo: 'Enviar a ${cliente['nombre']}',
      iconoTitulo: Icons.send_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Cliente: ${cliente['nombre']}',
              style: AppTexto.cuerpo),
          Text(
              tel.isEmpty
                  ? 'Destino: sin teléfono válido'
                  : 'Destino (WhatsApp): ${telefonoEfectivoLocal(cliente)}',
              style: AppTexto.cuerpo),
          const SizedBox(height: AppEspacio.sm),
          Row(
            children: [
              Expanded(
                child: SelectorIron<String>(
                  valor: _periodo,
                  tituloPanel: 'Periodo',
                  opciones: const [
                    OpcionSelector('mensual', 'Mensualidad'),
                    OpcionSelector('semanal', 'Semanal'),
                    OpcionSelector('quincenal', 'Quincenal'),
                  ],
                  alCambiar: (v) {
                    if (v == null || v == _periodo) return;
                    _periodo = v;
                    _recalcular();
                  },
                ),
              ),
              const SizedBox(width: AppEspacio.sm),
              Expanded(
                child: SelectorIron<String>(
                  valor: _metodo,
                  tituloPanel: 'Método',
                  opciones: const [
                    OpcionSelector('efectivo', 'Efectivo'),
                    OpcionSelector('transferencia', 'Transferencia'),
                  ],
                  alCambiar: (v) {
                    if (v == null || v == _metodo) return;
                    _metodo = v;
                    _recalcular();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: AppEspacio.sm),
          if (_calculando)
            const Text('Calculando el monto…',
                style: AppTexto.secundario)
          else if (_errorPrecio != null)
            Text(_errorPrecio!,
                style: TextStyle(color: AppColores.errorTexto(context)))
          else
            Text(textoFinal),
          for (final b in bloqueos)
            Padding(
              padding: const EdgeInsets.only(top: AppEspacio.sm),
              child: Text('No se puede enviar: $b',
                  style: TextStyle(color: AppColores.errorTexto(context))),
            ),
          if (widget.diasVenc != null &&
              widget.diasVenc! < 0 &&
              cuerpo.contains('{{dias_restantes}}'))
            Padding(
              padding: const EdgeInsets.only(top: AppEspacio.sm),
              child: Text(
                'Este cliente está vencido hace ${-widget.diasVenc!} '
                '${-widget.diasVenc! == 1 ? 'día' : 'días'}: '
                '«días restantes» saldrá como 0.',
                style: TextStyle(color: AppColores.alertaTexto(context)),
              ),
            ),
          if (widget.avisoFrescura != null)
            Padding(
              padding: const EdgeInsets.only(top: AppEspacio.sm),
              child: Text(widget.avisoFrescura!,
                  style: TextStyle(color: AppColores.alertaTexto(context))),
            ),
        ],
      ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        FilledButton(
            onPressed:
                puedeEnviar ? () => Navigator.pop(context, textoFinal) : null,
            child: const Text('Abrir WhatsApp')),
      ],
    );
  }
}

/// 1.30 (Oleada 7, clase B): selector de cliente para enviar
/// la plantilla, como StatefulWidget propio: posee y dispone
/// el controlador del filtro (antes se creaba en el llamador
/// y nunca se liberaba). Devuelve el cliente elegido o null.
class _DialogoElegirClientePlantilla extends StatefulWidget {
  final List<Map<String, dynamic>> todos;
  const _DialogoElegirClientePlantilla({required this.todos});

  @override
  State<_DialogoElegirClientePlantilla> createState() =>
      _DialogoElegirClientePlantillaState();
}

class _DialogoElegirClientePlantillaState
    extends State<_DialogoElegirClientePlantilla> {
  final _filtro = TextEditingController();

  /// A10-02·j: los no-protegidos se calculan UNA vez (la
  /// lista de origen no cambia durante el diálogo); el
  /// filtro por nombre se deriva de esa lista cacheada.
  late final List<Map<String, dynamic>> _sinProtegidos =
      widget.todos.where((c) => !esVistaProtegida(c)).toList();

  @override
  void dispose() {
    _filtro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _filtro.text.trim().toLowerCase();
    // P2#8-parte: el filtro de protegidos va AQUÍ, en el
    // diálogo de envío, no dentro de buscarClientes (que es
    // compartida). El diálogo muestra además el teléfono, así
    // que un protegido no debe llegar a esta lista.
    final visibles = q.isEmpty
        ? _sinProtegidos
        : _sinProtegidos
            .where((c) =>
                '${c['nombre'] ?? ''}'.toLowerCase().contains(q))
            .toList();
    return DialogoApp(
      titulo: 'Elegir cliente',
      iconoTitulo: Icons.person_rounded,
      contenido: SizedBox(
        width: double.maxFinite,
        height: 380,
        child: Column(
          children: [
            TextField(
              controller: _filtro,
              decoration: const InputDecoration(
                  hintText: 'Filtrar por nombre',
                  border: OutlineInputBorder()),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: visibles.length,
                itemBuilder: (_, i) {
                  final c = visibles[i];
                  return ListTile(
                    dense: true,
                    title: Text('${c['nombre'] ?? ''}'),
                    // 1.32 (Yunque, Y-2): el subtítulo enseña
                    // el teléfono EFECTIVO (al que saldrá el
                    // mensaje), no el campo crudo — en los
                    // migrados el crudo trae el carnet
                    // (regla FB-01) y el selector mentía.
                    subtitle: Text(telefonoEfectivoLocal(c)),
                    onTap: () => Navigator.pop(context, c),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context, null),
            child: const Text('Cancelar')),
      ],
    );
  }
}
